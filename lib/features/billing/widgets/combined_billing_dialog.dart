import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import 'package:restaurant_pos_system/core/constants/app_assets.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/core/constants/currency_constants.dart';
import 'package:restaurant_pos_system/core/utils/haptic_helper.dart';
import 'package:restaurant_pos_system/core/utils/snackbar_helper.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/data/models/bill_details_response.dart'
    as bill_details;
import 'package:restaurant_pos_system/data/models/bill_generation_models.dart';
import 'package:restaurant_pos_system/data/remote/api_service.dart';
import 'package:restaurant_pos_system/features/billing/providers/billing_provider.dart';
import 'package:restaurant_pos_system/features/billing/providers/tax_provider.dart';
import 'package:restaurant_pos_system/features/billing/widgets/bill_pdf_viewer_dialog.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/table_provider.dart';
import 'package:restaurant_pos_system/features/day_end/providers/day_end_provider.dart';
import 'package:restaurant_pos_system/features/order_taking/providers/animated_cart_provider.dart';
import 'package:restaurant_pos_system/shared/services/pdf_service.dart';

/// Multi-table & customer combined billing dialog powered by
/// `Order/getOrdersForBilling` and `Order/getOrdersForBillingByCustName`.
class CombinedBillingDialog extends StatefulWidget {
  const CombinedBillingDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.textPrimary.withValues(alpha: 0.42),
      builder: (_) => const CombinedBillingDialog(),
    );
  }

  @override
  State<CombinedBillingDialog> createState() => _CombinedBillingDialogState();
}

class _CombinedBillingDialogState extends State<CombinedBillingDialog> {
  int _modeIndex = 0; // 0 = By Tables, 1 = By Customer Mobile
  final Set<String> _selectedTableIds = {};
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _discountController = TextEditingController();
  bool _payNow = false;
  bool _isLoadingLines = false;
  bool _isCreatingBill = false;
  List<Map<String, dynamic>> _unbilledLines = [];
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<BillingProvider>().loadPaymentModes();
      context.read<TaxProvider>().initializeTaxData();
    });
  }

  @override
  void dispose() {
    _phoneController.dispose();
    _discountController.dispose();
    super.dispose();
  }

  int get _discountPercent =>
      (int.tryParse(_discountController.text.trim()) ?? 0).clamp(0, 100);

  double _asDouble(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0.0;
  }

  Future<void> _fetchLines() async {
    setState(() {
      _isLoadingLines = true;
      _statusMessage = null;
      _unbilledLines = [];
    });

    try {
      List<Map<String, dynamic>>? rows;
      if (_modeIndex == 0) {
        if (_selectedTableIds.isEmpty) {
          setState(() {
            _isLoadingLines = false;
            _statusMessage = 'Select at least one occupied table.';
          });
          return;
        }
        rows = await ApiService.getOrdersForBilling(
          channelIds: _selectedTableIds.toList(),
          onlyUnbilled: true,
        );
      } else {
        final phone = _phoneController.text.trim();
        if (phone.length < 7) {
          setState(() {
            _isLoadingLines = false;
            _statusMessage = 'Enter customer mobile number (7+ digits).';
          });
          return;
        }
        rows = await ApiService.getOrdersForBillingByCustName(
          custMobileNo: phone,
          isBilled: 0,
        );
      }

      if (!mounted) return;
      final list = rows ?? [];
      setState(() {
        _unbilledLines = list;
        if (list.isEmpty) {
          _statusMessage = 'No unbilled lines found.';
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() => _statusMessage = 'Error loading lines: $e');
      }
    } finally {
      if (mounted) setState(() => _isLoadingLines = false);
    }
  }

  double get _rawSubtotal {
    double sum = 0.0;
    for (final row in _unbilledLines) {
      final lineTotal = _asDouble(row['totPrice']);
      if (lineTotal > 0) {
        sum += lineTotal;
      } else {
        final unit = _asDouble(row['itemPrice']);
        final qty = _asDouble(row['productQty']);
        sum += unit * (qty > 0 ? qty : 1);
      }
    }
    return sum;
  }

  Future<void> _createCombinedBill() async {
    if (DayEndProvider.maybeOf(context)?.isDayClosed == true) {
      AppSnackBar.showError(context, DayEndProvider.dayClosedRefusalMessage);
      return;
    }

    final dishIds =
        _unbilledLines
            .where((row) {
              final parent = (row['parentOrderDetailId'] ?? '').toString().trim();
              final lineType = (row['lineType'] ?? 'Item').toString().trim().toLowerCase();
              return parent.isEmpty && lineType == 'item';
            })
            .map((row) => (row['orderDetailId'] ?? '').toString().trim())
            .where((id) => id.isNotEmpty)
            .toList();

    final itemList =
        dishIds.isNotEmpty
            ? dishIds.join(',')
            : _unbilledLines
                .map((row) => (row['orderDetailId'] ?? '').toString().trim())
                .where((id) => id.isNotEmpty)
                .join(',');

    if (itemList.isEmpty) {
      AppSnackBar.showWarning(context, 'No billable item IDs found.');
      return;
    }

    final outletId = HiveService.getOutletId();
    if (outletId == null || outletId <= 0) {
      AppSnackBar.showError(context, 'Outlet ID not configured.');
      return;
    }

    final billingProvider = context.read<BillingProvider>();
    final taxProvider = context.read<TaxProvider>();
    final tableProvider = context.read<TableProvider>();

    final subtotal = _rawSubtotal;
    final discAmt = subtotal * (_discountPercent / 100.0);
    final taxable = (subtotal - discAmt).clamp(0.0, subtotal);
    final gstAmt = billingProvider.calculateGST(
      taxable,
      taxProvider.totalGstPercentage,
    );
    final total = billingProvider.calculateTotal(taxable, gstAmt);

    final paymentModeId = billingProvider.selectedPaymentMode?.paymentModeId ?? 1;
    final paidAmount = _payNow ? total : 0.0;
    final paymentDetails =
        _payNow
            ? [
              PaymentDetail(
                paymentAmount: total,
                modeId: paymentModeId,
                refId: '',
                cardNo: '',
                returnAmt: 0,
              ).toJson(),
            ]
            : <Map<String, dynamic>>[];

    String customerId = '00000000-0000-0000-0000-000000000000';
    String firstName = '';
    String lastName = '';
    final phone = _phoneController.text.trim();
    if (phone.length >= 7) {
      final custResp = await ApiService.getCustomerByMobileNo(contactNo: phone);
      final c = custResp?.data;
      if (custResp?.isSuccess == true && c != null && c.customerId.isNotEmpty) {
        customerId = c.customerId;
        firstName = c.customerFirstName;
        lastName = c.customerLastName;
      }
    }

    setState(() => _isCreatingBill = true);
    try {
      final req = CreateBillRequest(
        customerFirstName: firstName,
        customerLastName: lastName,
        contactNo: phone,
        paidAmount: double.parse(paidAmount.toStringAsFixed(2)),
        paymentModeId: paymentModeId,
        discountPercBillHd: _discountPercent,
        customerIdUI: customerId,
        itemList: itemList,
        splDisPer: 0,
        splDisReason: '',
        outletId: outletId,
        billPrefix: 'BL',
        paymentDetails: paymentDetails,
      );

      final res = await ApiService.createBill(request: req);
      if (!mounted) return;
      if (res == null || !res.isSuccess || (res.data?.billId ?? '').isEmpty) {
        final msg = res?.message.trim() ?? '';
        DayEndProvider.maybeOf(context)?.markDayClosedFromRefusal(msg);
        AppSnackBar.showError(
          context,
          msg.isNotEmpty ? msg : 'Could not create combined bill.',
        );
        return;
      }

      final billId = res.data!.billId;
      final generatedBillNo = res.data!.generatedBillNo;
      final submittedReceiptPayments =
          _payNow
              ? [
                bill_details.PaymentDetail(
                  paymentMode:
                      billingProvider.selectedPaymentMode?.modeName ??
                      switch (paymentModeId) {
                        1 => 'Cash',
                        2 => 'Card',
                        3 => 'UPI',
                        _ => 'Payment',
                      },
                  paymentAmount: double.parse(paidAmount.toStringAsFixed(2)),
                  returnAmt: 0,
                ),
              ]
              : const <bill_details.PaymentDetail>[];
      if (submittedReceiptPayments.isNotEmpty) {
        await HiveService.recordBillPayments(
          billId,
          submittedReceiptPayments.map((p) => p.toJson()).toList(),
        );
      }
      await tableProvider.refreshTables(silent: true);

      final detailResp = await ApiService.getBillDetailByBillId(billId: billId);
      final billData = detailResp?.data;
      if (billData != null) {
        final pdfItems =
            billData.billOrderDt
                .map(
                  (o) => CartItem(
                    id: o.orderId,
                    name: o.itemName,
                    price: o.effectiveUnitPrice,
                    quantity: o.orderQty.round() > 0 ? o.orderQty.round() : 1,
                    tableId: '',
                    tableName:
                        billData.orderChanelDt.isNotEmpty
                            ? billData.orderChanelDt
                                .map((c) => c.channelName)
                                .join(', ')
                            : 'Combined',
                    sizeName: o.sizeName,
                    orderDetailId: o.orderDetailId,
                    parentOrderDetailId: o.parentOrderDetailId,
                    lineType: o.lineType ?? 'Item',
                  ),
                )
                .toList();
        final serverSub =
            billData.effectiveSubtotalAmount > 0.004
                ? billData.effectiveSubtotalAmount
                : subtotal;
        final serverTotal =
            billData.billHeadDt.effectivePayableAmount > 0.004
                ? billData.billHeadDt.effectivePayableAmount
                : total;
        final serverGst =
            (serverTotal - serverSub) > 0.004
                ? (serverTotal - serverSub)
                : gstAmt;
        final bytes = await PDFService.generateThermalBill(
          items: pdfItems,
          tableId: 'combined',
          tableName: 'Combined Bill',
          orderNumber: generatedBillNo.isNotEmpty ? generatedBillNo : billId,
          orderTime: DateTime.now(),
          subtotal: serverSub,
          gstAmount: serverGst,
          total: serverTotal,
          companyName: billData.companyDt.companyName,
          companyAddress: billData.companyDt.companyAddress,
          companyPhone: billData.companyDt.contactNo,
          companyGstNo: billData.companyDt.gstNo,
          billNo: billData.billHeadDt.billNo,
          customerName: billData.billHeadDt.customerName,
          customerPhone: billData.billHeadDt.custMobNo,
          discountAmount:
              billData.billHeadDt.discountAmnt + billData.billHeadDt.specDisAmt,
          payments:
              billData.paymentDetail.isNotEmpty
                  ? billData.paymentDetail
                  : submittedReceiptPayments,
        );
        if (!mounted) return;
        Navigator.of(context).pop();
        await showDialog(
          context: context,
          builder:
              (_) => BillPDFViewerDialog(
                pdfBytes: bytes,
                orderNumber:
                    generatedBillNo.isNotEmpty ? generatedBillNo : billId,
                fileName: 'Combined_$generatedBillNo.pdf',
              ),
        );
      } else {
        if (!mounted) return;
        Navigator.of(context).pop();
        AppSnackBar.showSuccess(
          context,
          'Combined bill ${generatedBillNo.isNotEmpty ? generatedBillNo : ''} created!',
        );
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(context, 'Failed to create bill: $e');
      }
    } finally {
      if (mounted) setState(() => _isCreatingBill = false);
    }
  }

  void _switchMode(int nextIndex) {
    if (_modeIndex == nextIndex) return;
    HapticHelper.triggerFeedback();
    FocusScope.of(context).unfocus();
    setState(() {
      _modeIndex = nextIndex;
      _unbilledLines = [];
      _statusMessage = null;
    });
  }

  Widget _buildModeSegment({
    required int index,
    required Widget icon,
    required String label,
    bool centerText = false,
  }) {
    final selected = _modeIndex == index;
    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _switchMode(index),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            constraints: const BoxConstraints(minHeight: 54),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            decoration: BoxDecoration(
              gradient:
                  selected
                      ? const LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [AppColors.primary, AppColors.primaryDark],
                      )
                      : null,
              borderRadius: BorderRadius.circular(14),
              boxShadow:
                  selected
                      ? [
                        BoxShadow(
                          color: AppColors.primaryDark.withValues(alpha: 0.24),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ]
                      : null,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (selected) ...[
                  const Icon(
                    Icons.check_rounded,
                    size: 15,
                    color: AppColors.textOnDark,
                  ),
                  const SizedBox(width: 4),
                ],
                icon,
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: centerText ? TextAlign.center : TextAlign.left,
                    style: TextStyle(
                      fontSize: 12.8,
                      height: 1.15,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      color:
                          selected
                              ? AppColors.textOnDark
                              : AppColors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTableSelectionCard({
    required String name,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              constraints: const BoxConstraints(minHeight: 58),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color:
                    selected
                        ? AppColors.primary.withValues(alpha: 0.08)
                        : AppColors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: selected ? AppColors.primary : AppColors.border,
                  width: selected ? 1.5 : 1.2,
                ),
                boxShadow:
                    selected
                        ? [
                          BoxShadow(
                            color: AppColors.primary.withValues(alpha: 0.12),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ]
                        : null,
              ),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color:
                          selected
                              ? AppColors.primary.withValues(alpha: 0.14)
                              : AppColors.backgroundStart,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.table_restaurant_rounded,
                      size: 19,
                      color:
                          selected ? AppColors.primaryDark : AppColors.textHint,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (selected)
          Positioned(
            top: -6,
            right: -6,
            child: Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: AppColors.primaryDark,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.surface, width: 1.8),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primaryDark.withValues(alpha: 0.25),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: const Icon(
                Icons.check_rounded,
                size: 13,
                color: AppColors.textOnDark,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPrimaryActionButton({
    required VoidCallback? onPressed,
    required bool isLoading,
    required IconData icon,
    required String label,
    List<Color>? gradientColors,
    Color? shadowColor,
  }) {
    final disabled = onPressed == null;
    final colors =
        gradientColors ?? const [AppColors.primary, AppColors.primaryDark];
    final effectiveShadow = shadowColor ?? AppColors.primaryDark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors:
              disabled
                  ? [
                    colors.first.withValues(alpha: 0.65),
                    colors.last.withValues(alpha: 0.65),
                  ]
                  : colors,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow:
            disabled
                ? null
                : [
                  BoxShadow(
                    color: effectiveShadow.withValues(alpha: 0.28),
                    blurRadius: 14,
                    offset: const Offset(0, 5),
                  ),
                ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onPressed,
          child: SizedBox(
            height: 52,
            child: Center(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (isLoading)
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: AppColors.textOnDark,
                      ),
                    )
                  else
                    Icon(icon, size: 20, color: AppColors.textOnDark),
                  const SizedBox(width: 9),
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textOnDark,
                      letterSpacing: 0.1,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tables =
        context
            .watch<TableProvider>()
            .tables
            .where((t) => t.hasActiveOrders)
            .toList();
    final billingProvider = context.watch<BillingProvider>();
    final taxProvider = context.watch<TaxProvider>();
    final subtotal = _rawSubtotal;
    final discAmt = subtotal * (_discountPercent / 100.0);
    final taxable = (subtotal - discAmt).clamp(0.0, subtotal);
    final gstAmt = billingProvider.calculateGST(
      taxable,
      taxProvider.totalGstPercentage,
    );
    final total = billingProvider.calculateTotal(taxable, gstAmt);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final bottomSafePadding =
        bottomInset > 0 ? 0.0 : MediaQuery.viewPaddingOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.90;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 480, maxHeight: maxHeight),
          child: Container(
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [AppColors.surface, AppColors.cardBackground],
              ),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(28),
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.textPrimary.withValues(alpha: 0.16),
                  blurRadius: 28,
                  offset: const Offset(0, -6),
                ),
              ],
            ),
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                22,
                12,
                22,
                16 + bottomSafePadding,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Drag handle
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.border,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  // Hero SVG illustration
                  SizedBox(
                    height: 144,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder:
                          (child, animation) => FadeTransition(
                            opacity: animation,
                            child: ScaleTransition(
                              scale: Tween<double>(
                                begin: 0.96,
                                end: 1.0,
                              ).animate(animation),
                              child: child,
                            ),
                          ),
                      child: SvgPicture.asset(
                        _modeIndex == 0
                            ? AppAssets.tableIllustration
                            : AppAssets.customerMobileIllustration,
                        key: ValueKey<int>(_modeIndex),
                        height: 144,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  // Title & subtitle
                  const Text(
                    'Combine / Customer Bill',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                      letterSpacing: -0.4,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Fetch unbilled items by table(s) or customer mobile.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textSecondary,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 20),
                  // Segmented toggle
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: AppColors.cardBackground,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppColors.border, width: 1.2),
                    ),
                    child: Row(
                      children: [
                        _buildModeSegment(
                          index: 0,
                          icon: Icon(
                            Icons.table_restaurant_rounded,
                            size: 20,
                            color:
                                _modeIndex == 0
                                    ? AppColors.textOnDark
                                    : AppColors.textSecondary,
                          ),
                          label: 'By Tables',
                          centerText: true,
                        ),
                        const SizedBox(width: 4),
                        _buildModeSegment(
                          index: 1,
                          icon: SvgPicture.asset(
                            AppAssets.mobilePhoneIcon,
                            width: 19,
                            height: 19,
                            colorFilter: ColorFilter.mode(
                              _modeIndex == 1
                                  ? AppColors.textOnDark
                                  : AppColors.textSecondary,
                              BlendMode.srcIn,
                            ),
                          ),
                          label: 'By Customer\nMobile',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  // Mode-specific section
                  if (_modeIndex == 0) ...[
                    const Row(
                      children: [
                        Icon(
                          Icons.table_restaurant_rounded,
                          size: 19,
                          color: AppColors.primary,
                        ),
                        SizedBox(width: 8),
                        Text(
                          'Select Table(s)',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (tables.isEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.cardBackground,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: const Row(
                          children: [
                            Icon(
                              Icons.info_outline_rounded,
                              size: 18,
                              color: AppColors.textHint,
                            ),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'No tables with open orders right now.',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      LayoutBuilder(
                        builder: (context, constraints) {
                          const spacing = 12.0;
                          final cardWidth =
                              (constraints.maxWidth - spacing) / 2;
                          return Wrap(
                            spacing: spacing,
                            runSpacing: spacing,
                            children:
                                tables.map((t) {
                                  final selected = _selectedTableIds.contains(
                                    t.id,
                                  );
                                  return SizedBox(
                                    width: cardWidth,
                                    child: _buildTableSelectionCard(
                                      name: t.name,
                                      selected: selected,
                                      onTap: () {
                                        HapticHelper.triggerFeedback();
                                        setState(() {
                                          if (selected) {
                                            _selectedTableIds.remove(t.id);
                                          } else {
                                            _selectedTableIds.add(t.id);
                                          }
                                        });
                                      },
                                    ),
                                  );
                                }).toList(),
                          );
                        },
                      ),
                  ] else ...[
                    Row(
                      children: [
                        SvgPicture.asset(
                          AppAssets.mobilePhoneIcon,
                          width: 19,
                          height: 19,
                          colorFilter: const ColorFilter.mode(
                            AppColors.primary,
                            BlendMode.srcIn,
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          'Customer Mobile Number',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _phoneController,
                      keyboardType: TextInputType.phone,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) {
                        if (!_isLoadingLines) _fetchLines();
                      },
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: AppColors.surface,
                        hintText: 'Enter customer mobile number',
                        hintStyle: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: AppColors.textHint,
                        ),
                        prefixIcon: const Icon(
                          Icons.phone_rounded,
                          size: 20,
                          color: AppColors.primaryLight,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 15,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(
                            color: AppColors.border,
                            width: 1.2,
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(
                            color: AppColors.primary,
                            width: 1.6,
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 22),
                  _buildPrimaryActionButton(
                    onPressed: _isLoadingLines ? null : _fetchLines,
                    isLoading: _isLoadingLines,
                    icon: Icons.search_rounded,
                    label: 'Fetch Unbilled Items',
                  ),
                  if (_statusMessage != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.cardBackground,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.info_outline_rounded,
                            size: 16,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _statusMessage!,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_unbilledLines.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Container(
                      constraints: const BoxConstraints(maxHeight: 200),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.receipt_long_rounded,
                                size: 16,
                                color: AppColors.primary,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Unbilled Items (${_unbilledLines.length})',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          const Divider(height: 1, color: AppColors.borderLight),
                          const SizedBox(height: 6),
                          Flexible(
                            child: ListView.builder(
                              shrinkWrap: true,
                              itemCount: _unbilledLines.length,
                              itemBuilder: (_, index) {
                                final line = _unbilledLines[index];
                                final name =
                                    (line['productName'] ?? 'Item').toString();
                                final qty =
                                    _asDouble(line['productQty']).round();
                                final isAddOn =
                                    (line['parentOrderDetailId'] ?? '')
                                        .toString()
                                        .trim()
                                        .isNotEmpty;
                                final channelName =
                                    (line['channelName'] ?? '').toString();
                                return Padding(
                                  padding: EdgeInsets.only(
                                    left: isAddOn ? 14 : 0,
                                    top: 4,
                                    bottom: 4,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '${qty > 0 ? qty : 1}x $name',
                                          style: TextStyle(
                                            fontSize: isAddOn ? 12 : 13,
                                            fontWeight:
                                                isAddOn
                                                    ? FontWeight.w500
                                                    : FontWeight.w600,
                                            color:
                                                isAddOn
                                                    ? AppColors.textSecondary
                                                    : AppColors.textPrimary,
                                          ),
                                        ),
                                      ),
                                      if (channelName.isNotEmpty)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: AppColors.backgroundStart,
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                          ),
                                          child: Text(
                                            channelName,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                              color: AppColors.textSecondary,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _discountController,
                            keyboardType: TextInputType.number,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                            decoration: InputDecoration(
                              filled: true,
                              fillColor: AppColors.surface,
                              labelText: 'Bill Disc %',
                              labelStyle: const TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 13,
                              ),
                              isDense: true,
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(
                                  color: AppColors.border,
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(
                                  color: AppColors.primary,
                                  width: 1.5,
                                ),
                              ),
                            ),
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: SwitchListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              activeThumbColor: AppColors.primary,
                              title: const Text(
                                'Pay Now',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              value: _payNow,
                              onChanged: (v) {
                                HapticHelper.triggerFeedback();
                                setState(() => _payNow = v);
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: AppColors.primary.withValues(alpha: 0.2),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Estimated Total',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Subtotal ${subtotal.toCurrency()} · Tax ${gstAmt.toCurrency()}',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            total.toCurrency(),
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primaryDark,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    _buildPrimaryActionButton(
                      onPressed: _isCreatingBill ? null : _createCombinedBill,
                      isLoading: _isCreatingBill,
                      icon: Icons.receipt_long_rounded,
                      label: 'Create Combined Bill',
                      gradientColors: const [
                        AppColors.success,
                        AppColors.success,
                      ],
                      shadowColor: AppColors.success,
                    ),
                  ],
                  const SizedBox(height: 8),
                  Center(
                    child: TextButton(
                      onPressed:
                          _isCreatingBill
                              ? null
                              : () => Navigator.of(context).pop(),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.primaryDark,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 10,
                        ),
                      ),
                      child: const Text(
                        'Close',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
