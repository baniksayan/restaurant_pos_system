import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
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
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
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

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Text('Combine / Customer Bill'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('By Tables')),
                  ButtonSegment(value: 1, label: Text('By Customer Mobile')),
                ],
                selected: {_modeIndex},
                onSelectionChanged: (s) {
                  setState(() {
                    _modeIndex = s.first;
                    _unbilledLines = [];
                    _statusMessage = null;
                  });
                },
              ),
              const SizedBox(height: 12),
              if (_modeIndex == 0) ...[
                if (tables.isEmpty)
                  const Text(
                    'No tables with open orders right now.',
                    style: TextStyle(color: AppColors.textSecondary),
                  )
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children:
                        tables.map((t) {
                          final selected = _selectedTableIds.contains(t.id);
                          return FilterChip(
                            label: Text(t.name),
                            selected: selected,
                            onSelected: (v) {
                              setState(() {
                                if (v) {
                                  _selectedTableIds.add(t.id);
                                } else {
                                  _selectedTableIds.remove(t.id);
                                }
                              });
                            },
                          );
                        }).toList(),
                  ),
              ] else ...[
                TextField(
                  controller: _phoneController,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'Customer Mobile Number',
                    hintText: 'e.g. 9876543210',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              ElevatedButton.icon(
                onPressed: _isLoadingLines ? null : _fetchLines,
                icon:
                    _isLoadingLines
                        ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                        : const Icon(Icons.search_rounded, size: 18),
                label: const Text('Fetch Unbilled Items'),
              ),
              if (_statusMessage != null) ...[
                const SizedBox(height: 10),
                Text(
                  _statusMessage!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
              if (_unbilledLines.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  constraints: const BoxConstraints(maxHeight: 190),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _unbilledLines.length,
                    itemBuilder: (_, index) {
                      final line = _unbilledLines[index];
                      final name = (line['productName'] ?? 'Item').toString();
                      final qty = _asDouble(line['productQty']).round();
                      final isAddOn =
                          (line['parentOrderDetailId'] ?? '').toString().trim().isNotEmpty;
                      return Padding(
                        padding: EdgeInsets.only(
                          left: isAddOn ? 14 : 0,
                          top: 3,
                          bottom: 3,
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
                                ),
                              ),
                            ),
                            Text(
                              (line['channelName'] ?? '').toString(),
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _discountController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Bill Disc %',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SwitchListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Pay Now',
                          style: TextStyle(fontSize: 12.5),
                        ),
                        value: _payNow,
                        onChanged: (v) {
                          HapticHelper.triggerFeedback();
                          setState(() => _payNow = v);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Estimated Total: ${total.toCurrency()} (Subtotal ${subtotal.toCurrency()}, Tax ${gstAmt.toCurrency()})',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isCreatingBill ? null : () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        if (_unbilledLines.isNotEmpty)
          ElevatedButton(
            onPressed: _isCreatingBill ? null : _createCombinedBill,
            child:
                _isCreatingBill
                    ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                    : const Text('Create Combined Bill'),
          ),
      ],
    );
  }
}
