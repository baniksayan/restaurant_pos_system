import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/core/constants/app_strings.dart';
import 'package:restaurant_pos_system/core/constants/currency_constants.dart';
import 'package:restaurant_pos_system/core/utils/date_time_formatter.dart';
import 'package:restaurant_pos_system/core/utils/guid_helper.dart';
import 'package:restaurant_pos_system/core/utils/snackbar_helper.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/data/models/bill_details_response.dart';
import 'package:restaurant_pos_system/data/models/order_detail_api_response_model.dart';
import 'package:restaurant_pos_system/data/models/pending_bill.dart';
import 'package:restaurant_pos_system/data/remote/api_service.dart';
import 'package:restaurant_pos_system/features/billing/widgets/bill_pdf_viewer_dialog.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/table_provider.dart';
import 'package:restaurant_pos_system/features/order_taking/providers/animated_cart_provider.dart';
import 'package:restaurant_pos_system/features/order_taking/views/cart_view.dart';
import 'package:restaurant_pos_system/features/order_taking/widgets/edit_item_dialog.dart';
import 'package:restaurant_pos_system/features/payment/views/payment_view.dart';
import 'package:restaurant_pos_system/shared/services/pdf_service.dart';
import 'package:restaurant_pos_system/shared/widgets/layout/premium_refresh_indicator.dart';
import 'package:restaurant_pos_system/features/billing/utils/bill_item_merger.dart';
import '../models/order_management_model.dart';

class OrderDetailView extends StatefulWidget {
  final OrderItem order;
  final bool enableInitialLoad;
  final OrderDetailApiResponseModel? initialDetailModel;
  final BillDetailsData? initialBillDetails;
  final List<PendingBill>? initialBills;
  final List<PaymentDetail>? initialPayments;

  const OrderDetailView({
    super.key,
    required this.order,
    this.enableInitialLoad = true,
    this.initialDetailModel,
    this.initialBillDetails,
    this.initialBills,
    this.initialPayments,
  });

  @override
  State<OrderDetailView> createState() => _OrderDetailViewState();
}

class _OrderDetailViewState extends State<OrderDetailView>
    with SingleTickerProviderStateMixin {
  // API-backed state
  bool _loading = true;
  String? _error;
  OrderDetailApiResponseModel? _detailModel;

  bool _isBilled = false;
  bool _isKOTGenerated = true;

  // Track if cart has been loaded to prevent duplicates
  bool _cartLoaded = false;

  // Real bill data for accurate tax, discount, company header
  BillDetailsData? _billDetails;
  bool _loadingBillDetails = false;
  List<PaymentDetail> _paymentDetails = [];

  // Associated bills (for split bills)
  List<PendingBill> _bills = [];
  bool _loadingBills = false;
  String? _printingBillId;
  bool _loadingPdf = false;

  // Shimmer skeleton animation
  late AnimationController _shimmerController;
  late Animation<double> _shimmerAnimation;

  // Derived financial values
  double get _subtotal {
    if (_billDetails != null) {
      if (_billDetails!.billHeadDt.billAmountExclTax > 0) {
        return _billDetails!.billHeadDt.billAmountExclTax;
      }
      return _billDetails!.billHeadDt.amountAfterDisc;
    }
    if (_detailModel?.data != null &&
        _detailModel!.data!.isNotEmpty &&
        _detailModel!.data!.first.orderDetailList != null) {
      final list = _detailModel!.data!.first.orderDetailList!;
      double s = 0.0;
      for (final d in list) {
        if (d.isCancelled) continue;
        s += (d.totPrice ?? 0).toDouble();
      }
      return s;
    }
    return widget.order.totalAmount;
  }

  double get _gstAmount {
    if (_billDetails == null) return 0.0;
    final gst =
        _billDetails!.billHeadDt.effectivePayableAmount -
        _billDetails!.billHeadDt.amountAfterDisc;
    return gst > 0 ? gst : 0.0;
  }

  String get _gstLabel {
    if (_billDetails == null || _billDetails!.taxInf.isEmpty) return 'GST';
    final totalPct = _billDetails!.taxInf.fold<double>(
      0,
      (sum, t) => sum + t.taxPercentage,
    );
    final pctStr =
        totalPct % 1 == 0
            ? totalPct.toStringAsFixed(0)
            : totalPct.toStringAsFixed(1);
    return 'GST ($pctStr%)';
  }

  double get _serviceCharge => 0.0;

  double get _discount {
    if (_billDetails != null) {
      return _billDetails!.billHeadDt.discountAmnt +
          _billDetails!.billHeadDt.specDisAmt;
    }
    return 0.0;
  }

  double get _grandTotal {
    if (_billDetails != null &&
        _billDetails!.billHeadDt.effectivePayableAmount > 0.004) {
      return _billDetails!.billHeadDt.effectivePayableAmount;
    }
    return _subtotal + _gstAmount + _serviceCharge - _discount;
  }

  String get _createdOnString {
    if (_detailModel?.data != null &&
        _detailModel!.data!.isNotEmpty &&
        _detailModel!.data!.first.orderDetailList != null &&
        _detailModel!.data!.first.orderDetailList!.isNotEmpty) {
      final d = _detailModel!.data!.first.orderDetailList!.first.createdOn;
      if (d != null && d.isNotEmpty) return d;
    }
    return DateTimeFormatter.formatDateTime(widget.order.orderTime);
  }

  String? get _kotNo {
    if (_detailModel?.data != null &&
        _detailModel!.data!.isNotEmpty &&
        _detailModel!.data!.first.orderDetailList != null &&
        _detailModel!.data!.first.orderDetailList!.isNotEmpty) {
      return _detailModel!.data!.first.orderDetailList!.first.kotNo;
    }
    return null;
  }

  String? get _orderNo {
    if (_detailModel?.data != null && _detailModel!.data!.isNotEmpty) {
      final no = _detailModel!.data!.first.orderNo;
      if (no != null && no.isNotEmpty) return no;
    }
    return widget.order.orderNo;
  }

  static bool _isFormattedBillNumber(String value) {
    final v = value.trim();
    return v.isNotEmpty && (v.contains('/') || RegExp(r'[a-zA-Z]').hasMatch(v));
  }

  String? get _billNo {
    final candidates = <String>[];

    // 1. Loaded bill details
    final headNo = _billDetails?.billHeadDt.billNo.trim() ?? '';
    if (headNo.isNotEmpty && headNo.toLowerCase() != 'null') {
      candidates.add(headNo);
    }
    // 2. Associated bills from reprint API
    for (final b in _bills) {
      final bNo = b.billNo.trim();
      if (bNo.isNotEmpty && bNo.toLowerCase() != 'null') {
        candidates.add(bNo);
      }
    }
    // 3. Generated bill number string from API detail model
    if (_detailModel?.data != null && _detailModel!.data!.isNotEmpty) {
      final gen = _detailModel!.data!.first.generatedBillNo?.trim() ?? '';
      if (gen.isNotEmpty && gen.toLowerCase() != 'null') {
        candidates.add(gen);
      }
    }

    // Always prefer complete formatted bill numbers (e.g. BL/UR/26-27/00008)
    // over bare sequence numbers (e.g. "8").
    for (final c in candidates) {
      if (_isFormattedBillNumber(c)) return c;
    }

    if (candidates.isNotEmpty) {
      final raw = candidates.first;
      final orderNum = _orderNo ?? widget.order.orderNo;
      if (orderNum != null && orderNum.isNotEmpty && orderNum.contains('/')) {
        final parts = orderNum.split('/');
        if (parts.length >= 4) {
          final outletCode = parts[1];
          final dateCode = parts[2];
          final seq = raw.padLeft(5, '0');
          return 'BL/$outletCode/$dateCode/$seq';
        }
      }
      return raw;
    }

    if (_detailModel?.data != null && _detailModel!.data!.isNotEmpty) {
      final raw = _detailModel!.data!.first.billNo;
      if (raw != null && raw > 0) {
        final orderNum = _orderNo ?? widget.order.orderNo;
        if (orderNum != null && orderNum.isNotEmpty && orderNum.contains('/')) {
          final parts = orderNum.split('/');
          if (parts.length >= 4) {
            final outletCode = parts[1];
            final dateCode = parts[2];
            final seq = raw.toString().padLeft(5, '0');
            return 'BL/$outletCode/$dateCode/$seq';
          }
        }
        return '#${raw.toString().padLeft(4, '0')}';
      }
    }
    return null;
  }

  String? get _billId {
    if (_detailModel?.data != null && _detailModel!.data!.isNotEmpty) {
      final id = _detailModel!.data!.first.billId;
      if (id != null && id.isNotEmpty) return id;
    }
    if (_bills.isNotEmpty) {
      final id = _bills.first.billId;
      if (id.isNotEmpty) return id;
    }
    return null;
  }

  bool get _isActuallyBilled {
    if (_isActuallyPaid) return true;
    if (_bills.isNotEmpty) return true;
    if (_billDetails != null) return true;
    if (_detailModel?.data != null && _detailModel!.data!.isNotEmpty) {
      return _detailModel!.data!.first.isBilled ?? false;
    }
    return _isBilled;
  }

  bool get _isActuallyPaid {
    final effectiveId =
        (_orderNo != null && _orderNo!.isNotEmpty)
            ? _orderNo!
            : widget.order.orderId;
    if (HiveService.isOrderSettled(effectiveId) ||
        HiveService.isOrderSettled(widget.order.orderId)) {
      return true;
    }
    if (_bills.isNotEmpty && _bills.every((b) => b.isFullyPaid)) {
      return true;
    }
    final allPayments =
        _paymentDetails.isNotEmpty
            ? _paymentDetails
            : (_billDetails?.paymentDetail ?? const <PaymentDetail>[]);
    if (allPayments.isNotEmpty) {
      final payable =
          _billDetails?.billHeadDt.effectivePayableAmount ??
          widget.order.totalAmount;
      if (payable > 0) {
        final totalPaid = allPayments.fold<double>(
          0.0,
          (sum, p) => sum + p.paymentAmount,
        );
        if (CurrencyConstants.isAmountSettled(total: payable, paid: totalPaid)) {
          return true;
        }
      }
    }
    if (_detailModel?.data != null && _detailModel!.data!.isNotEmpty) {
      if (_detailModel!.data!.first.isPaid == true) return true;
    }
    if (widget.order.status == OrderStatusType.completed) {
      return true;
    }
    return false;
  }

  double get _totalPaidAmount {
    final allPayments =
        _paymentDetails.isNotEmpty
            ? _paymentDetails
            : (_billDetails?.paymentDetail ?? const <PaymentDetail>[]);
    if (allPayments.isNotEmpty) {
      return allPayments.fold<double>(0.0, (sum, p) => sum + p.paymentAmount);
    }
    if (_bills.isNotEmpty) {
      return _bills.fold<double>(0.0, (sum, b) => sum + b.effectivePaidAmount);
    }
    final bid = _billId;
    if (bid != null && GuidHelper.isValid(bid)) {
      return HiveService.getRecordedPaidAmount(bid);
    }
    return 0.0;
  }

  bool get _isPartiallyPaid {
    if (!_isActuallyBilled || _isActuallyPaid) return false;
    if (_bills.any((b) => b.isPartiallyPaid)) return true;
    return _totalPaidAmount > 0.004;
  }

  String? get _channelName {
    if (_detailModel?.data != null && _detailModel!.data!.isNotEmpty) {
      return _detailModel!.data!.first.channelName;
    }
    return null;
  }

  String _formatTableName(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '';
    String cleaned = raw.trim();
    cleaned = cleaned.replaceAll(
      RegExp(r'Table Orders\s*-\s*', caseSensitive: false),
      '',
    );
    cleaned = cleaned.replaceAll(
      RegExp(r'\b(table\s*)+', caseSensitive: false),
      '',
    );
    cleaned = cleaned.trim();
    if (cleaned.isEmpty) return 'Dine-In';
    return 'Table $cleaned';
  }

  String _formatChannelLabel() {
    if (widget.order.orderType == 'Table Orders' ||
        (widget.order.tableNumber != null &&
            widget.order.tableNumber!.trim().isNotEmpty)) {
      final fromChannel = _formatTableName(_channelName);
      if (fromChannel.isNotEmpty) return fromChannel;
      final fromOrder = _formatTableName(widget.order.tableNumber);
      if (fromOrder.isNotEmpty) return fromOrder;
      return 'Dine-In';
    }
    if (widget.order.orderType == 'Phone Orders') {
      return 'Phone';
    }
    return 'Takeaway';
  }

  String get _resolvedChannelTableValue {
    if (widget.order.orderType == 'Table Orders' ||
        (widget.order.tableNumber != null &&
            widget.order.tableNumber!.trim().isNotEmpty)) {
      return 'Dine-In';
    }
    return _formatChannelLabel();
  }

  static const String _legacyHardcodedWaiterId =
      'cceb307f-2f01-4e0e-8f28-e07ba8e941ac';

  static bool _isValidName(String? name) {
    if (name == null) return false;
    final trimmed = name.trim().toLowerCase();
    return trimmed.isNotEmpty &&
        trimmed != 'null' &&
        trimmed != 'n/a' &&
        trimmed != 'staff';
  }

  String? get _waiterName {
    final detailWaiterId =
        _detailModel?.data != null && _detailModel!.data!.isNotEmpty
            ? (_detailModel!.data!.first.waiterId ?? '').trim()
            : '';
    final effectiveWaiterId =
        detailWaiterId.isNotEmpty
            ? detailWaiterId
            : (widget.order.waiterId ?? '').trim();
    final loggedInUserId = (HiveService.getUserId() ?? '').trim();
    final loggedInUser = HiveService.getUserFullName()?.trim();

    if (effectiveWaiterId.toLowerCase() == _legacyHardcodedWaiterId &&
        loggedInUserId.isNotEmpty &&
        loggedInUserId.toLowerCase() != _legacyHardcodedWaiterId &&
        _isValidName(loggedInUser)) {
      return loggedInUser;
    }

    if (_detailModel?.data != null && _detailModel!.data!.isNotEmpty) {
      final name = _detailModel!.data!.first.waiterName?.trim();
      if (_isValidName(name)) return name;
    }
    if (_isValidName(widget.order.waiterName)) {
      return widget.order.waiterName!.trim();
    }
    if (_billDetails != null &&
        _billDetails!.billOrderDt.isNotEmpty &&
        _isValidName(_billDetails!.billOrderDt.first.waiterName)) {
      return _billDetails!.billOrderDt.first.waiterName.trim();
    }
    if (_isValidName(_billDetails?.billHeadDt.billCreatedBy)) {
      return _billDetails!.billHeadDt.billCreatedBy.trim();
    }
    if (_isValidName(loggedInUser)) {
      return loggedInUser;
    }
    return null;
  }

  String? get _fullOrderStatus {
    if (_detailModel?.data != null && _detailModel!.data!.isNotEmpty) {
      return _detailModel!.data!.first.fullOrderStatus;
    }
    return null;
  }

  String get _displayStatusText {
    final bool isPaid = _isActuallyBilled && _isActuallyPaid;
    final bool isPartial = _isActuallyBilled && _isPartiallyPaid;
    final bool isUnpaidBill = _isActuallyBilled && !_isActuallyPaid && !isPartial;

    if (isPaid || widget.order.status == OrderStatusType.completed) {
      return 'Completed';
    }
    if (isPartial) {
      return 'Partially Paid';
    }
    if (isUnpaidBill) {
      return 'Payment Pending';
    }
    if (widget.order.status == OrderStatusType.delivered) {
      return 'Delivered';
    }
    if (widget.order.status == OrderStatusType.ready) {
      return 'Ready';
    }
    if (widget.order.status == OrderStatusType.preparing) {
      return 'Preparing';
    }
    if (widget.order.status == OrderStatusType.cancelled) {
      return 'Cancelled';
    }

    if (_fullOrderStatus != null &&
        _fullOrderStatus!.trim().isNotEmpty &&
        _fullOrderStatus!.trim().toLowerCase() != 'order placed') {
      return _fullOrderStatus!;
    }

    return _formatStatus(widget.order.status);
  }

  List<String> get _paymentModesList {
    final Set<String> modes = {};

    void addRawModes(String raw) {
      for (final token in raw.split(RegExp(r'[,+/|&]'))) {
        final mode = _cleanPaymentModeName(token);
        if (mode.isNotEmpty) modes.add(mode);
      }
    }

    // 1. From Order/GetPaymentDtByBillId (contains full split payment rows)
    for (final p in _paymentDetails) {
      if (p.paymentAmount > 0.004 || _paymentDetails.length == 1) {
        addRawModes(p.paymentMode);
      }
    }

    // 2. From loaded bill details (GetBillDetailByBillId)
    if (_billDetails != null && _billDetails!.paymentDetail.isNotEmpty) {
      for (final p in _billDetails!.paymentDetail) {
        if (p.paymentAmount > 0.004 ||
            _billDetails!.paymentDetail.length == 1) {
          addRawModes(p.paymentMode);
        }
      }
    }

    // 3. From detail model
    if (_detailModel?.data != null && _detailModel!.data!.isNotEmpty) {
      final raw = _detailModel!.data!.first.paymentModes;
      if (raw != null && raw.isNotEmpty) {
        for (final m in raw) {
          addRawModes(m);
        }
      }
    }

    // Sort deterministically: Cash, UPI, Card, then others
    const priority = {'Cash': 0, 'UPI': 1, 'Card': 2};
    final sorted =
        modes.toList()
          ..sort((a, b) => (priority[a] ?? 99).compareTo(priority[b] ?? 99));
    return sorted;
  }

  static String _cleanPaymentModeName(String raw) {
    final lower = raw.trim().toLowerCase();
    if (lower.contains('cash')) return 'Cash';
    if (lower.contains('upi') ||
        lower.contains('qr') ||
        lower.contains('gpay') ||
        lower.contains('phonepe') ||
        lower.contains('paytm')) {
      return 'UPI';
    }
    if (lower.contains('card') ||
        lower.contains('pos') ||
        lower.contains('debit') ||
        lower.contains('credit')) {
      return 'Card';
    }
    if (raw.trim().isNotEmpty) {
      return raw.trim()[0].toUpperCase() + raw.trim().substring(1);
    }
    return '';
  }

  String? get _instructions {
    if (_detailModel?.data != null &&
        _detailModel!.data!.isNotEmpty &&
        _detailModel!.data!.first.orderDetailList != null &&
        _detailModel!.data!.first.orderDetailList!.isNotEmpty) {
      return _detailModel!.data!.first.orderDetailList!.first.instruction ?? '';
    }
    return '';
  }

  @override
  void initState() {
    super.initState();
    _isBilled =
        widget.order.status == OrderStatusType.completed ||
        widget.order.status == OrderStatusType.delivered;
    _isKOTGenerated =
        widget.order.status.index >= OrderStatusType.accepted.index;

    // Multi-stop shimmer skeleton animation
    _shimmerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();

    _shimmerAnimation = Tween<double>(begin: -1.0, end: 2.0).animate(
      CurvedAnimation(parent: _shimmerController, curve: Curves.easeInOutSine),
    );

    // Initial load
    if (widget.initialDetailModel != null) {
      _detailModel = widget.initialDetailModel;
      _loading = false;
    }
    if (widget.initialBillDetails != null) {
      _billDetails = widget.initialBillDetails;
    }
    if (widget.initialBills != null) {
      _bills = List<PendingBill>.from(widget.initialBills!);
    }
    if (widget.initialPayments != null) {
      _paymentDetails = List<PaymentDetail>.from(widget.initialPayments!);
    }

    if (widget.enableInitialLoad) {
      _loadOrderDetail();
    } else {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _shimmerController.dispose();
    _cartLoaded = false;
    super.dispose();
  }

  Future<void> _loadOrderDetail() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final token = HiveService.getAuthToken();
    final orderId = widget.order.orderId;

    if (token.isEmpty || orderId.isEmpty) {
      setState(() {
        _error = 'Missing token or Order No.';
        _loading = false;
      });
      return;
    }

    try {
      final resp = await ApiService.getOrderDetailById(
        token: token,
        orderId: orderId,
      );

      if (resp != null &&
          resp.isSuccess == true &&
          resp.data != null &&
          resp.data!.isNotEmpty) {
        setState(() {
          _detailModel = resp;
          _loading = false;
        });

        unawaited(_loadBillDetailsIfNeeded());
        unawaited(_loadAllBills());
      } else {
        setState(() {
          _error = resp?.message ?? 'No details found';
          _loading = false;
        });
      }
    } catch (e) {
      setState(() {
        _error = 'Failed to load order details: $e';
        _loading = false;
      });
    }
  }

  Future<void> _loadBillDetailsIfNeeded() async {
    final billId = _billId;
    if (billId == null || billId.isEmpty || _loadingBillDetails) {
      return;
    }

    setState(() => _loadingBillDetails = true);
    try {
      final futures = await Future.wait([
        _billDetails == null
            ? ApiService.getBillDetailByBillId(billId: billId)
            : Future.value(null),
        ApiService.getPaymentsForBill(billId: billId),
      ]);
      if (!mounted) return;
      final response = futures[0] as BillDetailsResponse?;
      final payments = futures[1] as List<PaymentDetail>?;
      if (payments != null && payments.isNotEmpty) {
        await HiveService.syncBillPaymentsFromServer(
          billId,
          payments.map((p) => p.toJson()).toList(),
        );
      }
      if (!mounted) return;
      setState(() {
        if (response?.isSuccess == true && response?.data != null) {
          _billDetails = response!.data;
        }
        if (payments != null && payments.isNotEmpty) {
          _paymentDetails = payments;
        } else if (response?.data?.paymentDetail.isNotEmpty == true) {
          _paymentDetails = response!.data!.paymentDetail;
        } else {
          final cached = HiveService.getRecordedBillPayments(billId);
          if (cached.isNotEmpty) {
            _paymentDetails =
                cached.map(PaymentDetail.fromJson).toList();
          }
        }
      });
    } catch (e) {
      debugPrint('[OrderDetailView] Error loading bill details: $e');
    } finally {
      if (mounted) setState(() => _loadingBillDetails = false);
    }
  }

  Future<void> _loadAllBills() async {
    final orderNo = _orderNo;
    final orderId = widget.order.orderId;
    if ((orderNo == null || orderNo.isEmpty) && orderId.isEmpty) return;
    if (_loadingBills) return;

    final outletId = HiveService.getOutletId();
    if (outletId == null || outletId <= 0) return;

    setState(() => _loadingBills = true);
    try {
      final day = widget.order.orderTime;
      final from = DateTime(
        day.year,
        day.month,
        day.day,
      ).subtract(const Duration(days: 1));
      final now = DateTime.now();
      final to = DateTime(now.year, now.month, now.day, 23, 59, 59);
      final bills = await ApiService.getBillsForReprint(
        outletId: outletId,
        from: from,
        to: to,
      );
      if (!mounted || bills == null) return;
      final matched =
          bills
              .where(
                (b) =>
                    (orderNo != null &&
                        orderNo.isNotEmpty &&
                        b.orderNo.trim().toLowerCase() ==
                            orderNo.trim().toLowerCase()) ||
                    b.orderNo.trim().toLowerCase() ==
                        orderId.trim().toLowerCase() ||
                    (_billId != null &&
                        GuidHelper.areEqual(b.billId, _billId!)) ||
                    (_billNo != null &&
                        b.billNo.trim().isNotEmpty &&
                        b.billNo.trim().toLowerCase() ==
                            _billNo!.trim().toLowerCase()),
              )
              .toList()
            ..sort(
              (a, b) => (b.billDate ?? DateTime(0)).compareTo(
                a.billDate ?? DateTime(0),
              ),
            );
      setState(() => _bills = matched);

      // If _billDetails not loaded yet and we have matched bills, load bill details
      if ((_billDetails == null || _paymentDetails.isEmpty) &&
          matched.isNotEmpty) {
        unawaited(_loadBillDetailsIfNeeded());
      }
    } catch (e) {
      debugPrint('[OrderDetailView] Error loading bills: $e');
    } finally {
      if (mounted) setState(() => _loadingBills = false);
    }
  }

  Future<void> _printBill(PendingBill bill) async {
    setState(() => _printingBillId = bill.billId);
    try {
      final response = await ApiService.getBillDetailByBillId(
        billId: bill.billId,
      );
      final billData = response?.data;
      if (!mounted) return;
      if (response?.isSuccess != true || billData == null) {
        AppSnackBar.showError(context, 'Could not load this bill right now.');
        return;
      }

      String gstLabel = 'GST';
      if (billData.taxInf.isNotEmpty) {
        final totalPct = billData.taxInf.fold<double>(
          0,
          (sum, t) => sum + t.taxPercentage,
        );
        gstLabel =
            'GST (${totalPct % 1 == 0 ? totalPct.toStringAsFixed(0) : totalPct.toStringAsFixed(1)}%)';
      }
      final gstAmount =
          billData.billHeadDt.effectivePayableAmount -
          billData.billHeadDt.amountAfterDisc;

      final items =
          billData.billOrderDt
              .map(
                (o) => CartItem(
                  id: o.orderId,
                  name: o.itemName,
                  price: o.effectiveUnitPrice,
                  quantity: o.orderQty.round() > 0 ? o.orderQty.round() : 1,
                  tableId: '',
                  tableName: '',
                  uom: o.uom.isNotEmpty ? o.uom : null,
                  sizeName: o.sizeName,
                  orderDetailId: o.orderDetailId,
                  parentOrderDetailId: o.parentOrderDetailId,
                  lineType:
                      (o.lineType != null && o.lineType!.trim().isNotEmpty)
                          ? o.lineType!.trim()
                          : 'Item',
                ),
              )
              .toList();

      final discountAmount =
          billData.billHeadDt.discountAmnt + billData.billHeadDt.specDisAmt;

      final billTimestamp = billData.billHeadDt.resolveEffectiveBillDate(
        billId: bill.billId,
        orderNo: bill.orderNo,
        fallback: bill.billDate ?? widget.order.orderTime,
      );

      final effectiveSubtotal =
          billData.effectiveSubtotalAmount > 0.004
              ? billData.effectiveSubtotalAmount
              : bill.amount;
      final serverPayable = billData.billHeadDt.effectivePayableAmount;
      final effectiveTotal =
          serverPayable > 0.004 ? serverPayable : bill.amount;
      final resolvedGst =
          (effectiveTotal - effectiveSubtotal) > 0.004
              ? (effectiveTotal - effectiveSubtotal)
              : (gstAmount > 0 ? gstAmount : 0.0);

      final hiveCustomerName =
          HiveService.getCustomerName(bill.billId) ??
          (bill.billNo.isNotEmpty
              ? HiveService.getCustomerName(bill.billNo)
              : null) ??
          (bill.orderNo.isNotEmpty
              ? HiveService.getCustomerName(bill.orderNo)
              : null);

      String resolvedCustomerName =
          billData.billHeadDt.customerName.trim().isNotEmpty
              ? billData.billHeadDt.customerName.trim()
              : bill.customerName.trim();

      if (hiveCustomerName != null && hiveCustomerName.trim().isNotEmpty) {
        if (resolvedCustomerName.isEmpty ||
            !resolvedCustomerName.contains(' ') ||
            resolvedCustomerName.toLowerCase() == 'walk-in' ||
            resolvedCustomerName.toLowerCase() == 'walk-in customer') {
          resolvedCustomerName = hiveCustomerName.trim();
        }
      } else if (bill.customerName.trim().contains(' ') &&
          !resolvedCustomerName.contains(' ')) {
        resolvedCustomerName = bill.customerName.trim();
      }

      final taxBreakdown =
          billData.taxInf.isNotEmpty
              ? billData.taxInf
                  .map(
                    (t) => {
                      'name': t.componentName,
                      'percentage': t.taxPercentage,
                    },
                  )
                  .toList()
              : null;

      final billBytes = await PDFService.generateThermalBill(
        items: items,
        tableId: bill.orderNo,
        tableName:
            billData.orderChanelDt.isNotEmpty
                ? billData.orderChanelDt.first.channelName
                : bill.orderNo,
        orderNumber: bill.orderNo,
        orderTime: billTimestamp,
        subtotal: effectiveSubtotal,
        gstAmount: resolvedGst,
        total: effectiveTotal,
        companyName: billData.companyDt.companyName,
        companyAddress: billData.companyDt.companyAddress,
        companyPhone: billData.companyDt.contactNo,
        companyGstNo: billData.companyDt.gstNo,
        companyFssaiNo: billData.companyDt.fssaiNo,
        gstLabel: gstLabel,
        taxBreakdown: taxBreakdown,
        billNo: billData.billHeadDt.billNo,
        customerName: resolvedCustomerName,
        customerPhone: billData.billHeadDt.custMobNo,
        discountAmount: discountAmount,
        payments: billData.paymentDetail,
      );

      if (!mounted) return;
      await showDialog(
        context: context,
        barrierDismissible: true,
        builder:
            (context) => BillPDFViewerDialog(
              pdfBytes: billBytes,
              orderNumber: bill.billNo.isNotEmpty ? bill.billNo : bill.orderNo,
              fileName:
                  'Bill_${bill.billNo.isNotEmpty ? bill.billNo : bill.billId}.pdf',
            ),
      );
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(context, 'Error opening bill: $e');
      }
    } finally {
      if (mounted) setState(() => _printingBillId = null);
    }
  }

  // ────────────────────────────────────────────────────────────────────────────
  // Build Method
  // ────────────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
        systemNavigationBarColor: Colors.white,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: Colors.grey[50],
        body: Column(
          children: [
            // Top App Bar
            _buildTopHeader(context),

            // Content Area with Pull-to-Refresh
            Expanded(
              child: PremiumRefreshIndicator(
                onRefresh: _loadOrderDetail,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  child:
                      _loading
                          ? _buildSkeletonLoading()
                          : _error != null
                          ? _buildErrorState()
                          : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Hero Overview Card
                              _buildHeroOverviewCard(),
                              const SizedBox(height: 14),

                              // Billing Status Card
                              _buildBillingStatusCard(),
                              const SizedBox(height: 14),

                              // Split / Multiple Bills Card (if available)
                              if (_bills.isNotEmpty || _loadingBills) ...[
                                _buildBillsCard(),
                                const SizedBox(height: 14),
                              ],

                              // Order Items List Card
                              _buildOrderItemsCard(),
                              const SizedBox(height: 14),

                              // Price Breakdown Card
                              _buildPriceBreakdownCard(),

                              // Special Kitchen Instructions (if present)
                              if (_instructions != null &&
                                  _instructions!.trim().isNotEmpty) ...[
                                const SizedBox(height: 14),
                                _buildInstructionsCard(),
                              ],
                            ],
                          ),
                ),
              ),
            ),
          ],
        ),
        bottomNavigationBar: _buildBottomActionBar(),
      ),
    );
  }

  // ────────────────────────────────────────────────────────────────────────────
  // Top App Bar (WhizEats Pro Unified Design)
  // ────────────────────────────────────────────────────────────────────────────

  Widget _buildTopHeader(BuildContext context) {
    final String channelLabel = _formatChannelLabel();

    final IconData channelIcon =
        widget.order.orderType == 'Table Orders'
            ? Icons.table_restaurant_rounded
            : (widget.order.orderType == 'Phone Orders'
                ? Icons.phone_in_talk_rounded
                : Icons.shopping_bag_rounded);

    final String displayOrderNum = _orderNo ?? widget.order.orderId;
    final String cleanOrderNo =
        displayOrderNum.startsWith('#') ? displayOrderNum : '#$displayOrderNum';

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 40, 16, 12),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(
          bottom: BorderSide(color: AppColors.cardShadow, width: 0.5),
        ),
        boxShadow: [
          BoxShadow(color: Colors.black12, blurRadius: 3, offset: Offset(0, 1)),
        ],
      ),
      child: SafeArea(
        bottom: false,
        child: Row(
          children: [
            // Back Button
            Container(
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: IconButton(
                icon: const Icon(
                  Icons.arrow_back_ios_new_rounded,
                  size: 18,
                  color: AppColors.primary,
                ),
                onPressed: () => Navigator.pop(context),
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                padding: const EdgeInsets.all(6),
                tooltip: 'Back',
              ),
            ),
            const SizedBox(width: 12),

            // Title & Context Subtitle Area
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Details',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                      letterSpacing: -0.2,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 1),
                  Text(
                    cleanOrderNo,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textSecondary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),

            const SizedBox(width: 8),

            // Channel Pill Badge (tappable to move table when unbilled Dine-In)
            GestureDetector(
              onTap:
                  (!_isActuallyBilled &&
                          !_isActuallyPaid &&
                          (_detailModel?.data?.firstOrNull?.channelType
                                      ?.toLowerCase() ==
                                  'table' ||
                              widget.order.orderType == 'Table Orders'))
                      ? _showMoveTableDialog
                      : null,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: 0.2),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(channelIcon, size: 13, color: AppColors.primaryDark),
                    const SizedBox(width: 4),
                    Text(
                      channelLabel,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryDark,
                      ),
                    ),
                    if (!_isActuallyBilled &&
                        !_isActuallyPaid &&
                        (_detailModel?.data?.firstOrNull?.channelType
                                    ?.toLowerCase() ==
                                'table' ||
                            widget.order.orderType == 'Table Orders')) ...[
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.swap_horiz_rounded,
                        size: 13,
                        color: AppColors.primaryDark,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String get _cleanCustomerName {
    String raw = widget.order.customerName.trim();
    if (raw.isEmpty) return 'Walk-in Guest';
    final match = RegExp(
      r'^Table[^(]*\((.*?)\)$',
      caseSensitive: false,
    ).firstMatch(raw);
    if (match != null) {
      final inside = match.group(1)?.trim() ?? '';
      if (inside.isNotEmpty) return inside;
    }
    if (raw.toLowerCase().startsWith('table ') ||
        (widget.order.tableNumber != null &&
            raw.toLowerCase() == widget.order.tableNumber!.toLowerCase()) ||
        raw.toLowerCase() == 'table') {
      return 'Walk-in Guest';
    }
    return raw;
  }

  // ────────────────────────────────────────────────────────────────────────────
  // Card 1: Hero Overview Card
  // ────────────────────────────────────────────────────────────────────────────

  Widget _buildHeroOverviewCard() {
    final statusColor = _getStatusColor();
    final statusText = _displayStatusText;
    final String customerName = _cleanCustomerName;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Tier 1: Customer Header & Semantic Status Pill
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.person_rounded,
                  color: AppColors.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      customerName,
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                        letterSpacing: -0.2,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (widget.order.phoneNumber != null &&
                        widget.order.phoneNumber!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.phone_outlined,
                              size: 12,
                              color: AppColors.textSecondary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              widget.order.phoneNumber!,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),

              // Status Pill with Glowing Dot
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: statusColor.withValues(alpha: 0.3)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: statusColor,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: statusColor.withValues(alpha: 0.4),
                            blurRadius: 4,
                            spreadRadius: 1,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      statusText.toUpperCase(),
                      style: TextStyle(
                        color: statusColor,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Divider(height: 1, color: Color(0xFFF1F5F9)),
          ),

          // Tier 2: 2-Column Metadata Badges Grid
          Row(
            children: [
              Expanded(
                child: _buildMetaBadge(
                  icon: Icons.receipt_outlined,
                  label: 'ORDER NO',
                  value: _orderNo ?? widget.order.orderId,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildMetaBadge(
                  icon: Icons.soup_kitchen_outlined,
                  label: 'KOT NO',
                  value: _kotNo ?? (_isKOTGenerated ? 'Generated' : 'Pending'),
                  highlight: _kotNo != null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _buildMetaBadge(
                  icon: Icons.schedule_rounded,
                  label: 'PLACED AT',
                  value: DateTimeFormatter.formatDateTime(
                    widget.order.orderTime,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildMetaBadge(
                  icon: Icons.badge_outlined,
                  label: 'WAITER / STAFF',
                  value: _waiterName ?? 'Staff',
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _buildMetaBadge(
                  icon: Icons.table_bar_outlined,
                  label: 'CHANNEL',
                  value: _resolvedChannelTableValue,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMetaBadge({
    required IconData icon,
    required String label,
    required String value,
    bool highlight = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 12, color: AppColors.textSecondary),
              const SizedBox(width: 4),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondary,
                  letterSpacing: 0.4,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: highlight ? AppColors.primary : AppColors.textPrimary,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  // ────────────────────────────────────────────────────────────────────────────
  // Card 2: Billing & Settlement Status Card
  // ────────────────────────────────────────────────────────────────────────────

  Widget _buildBillingStatusCard() {
    final bool isPaid = _isActuallyBilled && _isActuallyPaid;
    final bool isPartiallyPaid = _isActuallyBilled && _isPartiallyPaid;
    final bool isUnpaidBill =
        _isActuallyBilled && !_isActuallyPaid && !isPartiallyPaid;
    final double payable =
        _billDetails?.billHeadDt.effectivePayableAmount ??
        widget.order.totalAmount;
    final double paidAmount = _totalPaidAmount;
    final double dueAmount =
        (payable - paidAmount) > 0 ? (payable - paidAmount) : 0.0;

    final Color statusTone =
        isPaid
            ? const Color(0xFF10B981)
            : (isPartiallyPaid || isUnpaidBill)
            ? const Color(0xFFF59E0B)
            : const Color(0xFF6B7280);

    final String statusBadgeText =
        isPaid
            ? 'PAID · TRANSACTION SETTLED'
            : isPartiallyPaid
            ? 'PARTIALLY PAID · ${dueAmount.toCurrency()} DUE'
            : isUnpaidBill
            ? 'BILLED · PAYMENT PENDING'
            : 'NOT BILLED · BILL GENERATION PENDING';

    final IconData statusIcon =
        isPaid
            ? Icons.check_circle_outline_rounded
            : isPartiallyPaid
            ? Icons.timelapse_rounded
            : isUnpaidBill
            ? Icons.pending_actions_rounded
            : Icons.receipt_long_outlined;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Section Title
          _buildCardHeader(
            icon: Icons.receipt_long_rounded,
            title: 'Billing & Payment',
          ),
          const SizedBox(height: 14),

          // Status Banner Pill
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: statusTone.withValues(alpha: 0.09),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: statusTone.withValues(alpha: 0.25)),
            ),
            child: Row(
              children: [
                Icon(statusIcon, size: 16, color: statusTone),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    statusBadgeText,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: statusTone,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // Key Value List
          _buildInfoRow(
            'Bill Number',
            _isActuallyBilled ? (_billNo ?? 'Generated') : 'Not Generated Yet',
            isHighlighted: _isActuallyBilled,
          ),
          _buildPaymentModesRow(isPaid || isPartiallyPaid, isUnpaidBill),
          if (isPartiallyPaid) ...[
            _buildInfoRow('Paid Amount', paidAmount.toCurrency()),
            _buildInfoRow(
              'Balance Due',
              dueAmount.toCurrency(),
              isHighlighted: true,
            ),
          ],
          _buildInfoRow('Billing Date', _createdOnString),
        ],
      ),
    );
  }

  Widget _buildPaymentModesRow(bool isPaid, bool isUnpaidBill) {
    final modes = _paymentModesList;
    if (!isPaid && modes.isEmpty) {
      return _buildInfoRow('Payment Mode', isUnpaidBill ? 'Pending' : 'N/A');
    }

    if (isPaid && modes.isEmpty) {
      return _buildInfoRow('Payment Mode', 'Recorded (pending sync)');
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const Text(
            'Payment Mode',
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 6,
              runSpacing: 4,
              children:
                  modes.map((mode) {
                    final (IconData icon, Color color) = switch (mode
                        .toLowerCase()) {
                      'cash' => (
                        Icons.payments_rounded,
                        const Color(0xFF10B981),
                      ),
                      'upi' => (
                        Icons.qr_code_2_rounded,
                        const Color(0xFF8B5CF6),
                      ),
                      'card' => (
                        Icons.credit_card_rounded,
                        const Color(0xFF3B82F6),
                      ),
                      _ => (
                        Icons.account_balance_wallet_rounded,
                        AppColors.primary,
                      ),
                    };

                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: color.withValues(alpha: 0.25),
                          width: 0.8,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon, size: 12, color: color),
                          const SizedBox(width: 4),
                          Text(
                            mode,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: color,
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  // ────────────────────────────────────────────────────────────────────────────
  // Card 3: Associated / Split Bills Section
  // ────────────────────────────────────────────────────────────────────────────

  Widget _buildBillsCard() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildCardHeader(
            icon: Icons.folder_copy_rounded,
            title:
                _bills.length > 1
                    ? 'Generated Bills (${_bills.length})'
                    : 'Generated Bill',
          ),
          const SizedBox(height: 14),

          if (_loadingBills)
            const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: AppColors.primary,
                  ),
                ),
              ),
            )
          else
            ..._bills.map(_buildSplitBillRow),
        ],
      ),
    );
  }

  Widget _buildSplitBillRow(PendingBill bill) {
    final isPrinting = _printingBillId == bill.billId;
    final tone =
        bill.isPaid == 2
            ? const Color(0xFF10B981)
            : bill.isPaid == 1
            ? const Color(0xFFF59E0B)
            : const Color(0xFFEF4444);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  bill.billNo.isNotEmpty ? bill.billNo : bill.billId,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: tone.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        bill.paymentStatus.isNotEmpty
                            ? bill.paymentStatus.toUpperCase()
                            : (bill.isPaid == 2 ? 'PAID' : 'UNPAID'),
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: tone,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      bill.amount.toCurrency(),
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          SizedBox(
            height: 32,
            child:
                isPrinting
                    ? Container(
                      height: 32,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: AppColors.primary.withValues(alpha: 0.3),
                        ),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.primary,
                            ),
                          ),
                          SizedBox(width: 6),
                          Text(
                            'Printing...',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primary,
                            ),
                          ),
                        ],
                      ),
                    )
                    : OutlinedButton.icon(
                      onPressed: () => _printBill(bill),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.primary,
                        side: const BorderSide(color: AppColors.primary),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      icon: const Icon(Icons.print_outlined, size: 14),
                      label: const Text(
                        'Print',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
          ),
        ],
      ),
    );
  }

  // ────────────────────────────────────────────────────────────────────────────
  // Card 4: Order Items List Card
  // ────────────────────────────────────────────────────────────────────────────

  Widget _buildOrderItemsCard() {
    final List<Widget> itemWidgets = [];
    int totalItemCount = 0;

    if (_detailModel?.data != null && _detailModel!.data!.isNotEmpty) {
      final list = _detailModel!.data!.first.orderDetailList;
      if (list != null && list.isNotEmpty) {
        final bool canEditLines = !_isActuallyBilled && !_isActuallyPaid;
        final bool hasHierarchyOrCancellations =
            canEditLines ||
            list.any((d) => d.isAddOnLine || d.isCancelled);

        if (hasHierarchyOrCancellations) {
          for (final d in list) {
            final name = d.productName ?? 'Item';
            final price = (d.itemPrice ?? 0).toDouble();
            final qty = (d.productQty ?? 0).toInt();
            final total = (d.totPrice ?? (price * qty)).toDouble();
            if (!d.isCancelled && !d.isAddOnLine) {
              totalItemCount += qty;
            }
            itemWidgets.add(
              _buildItemRow(
                name: name,
                quantity: qty,
                price: price,
                total: total,
                instruction: d.instruction,
                isAddOn: d.isAddOnLine,
                isCancelled: d.isCancelled,
                onEdit:
                    (canEditLines &&
                            !d.isCancelled &&
                            d.orderDetailId != null &&
                            d.orderDetailId!.isNotEmpty)
                        ? () => _editServerOrderLine(d)
                        : null,
              ),
            );
          }
        } else {
          final Map<String, _MergedOrderItem> mergedMap = {};
          for (final d in list) {
            final name = d.productName ?? 'Item';
            final price = (d.itemPrice ?? 0).toDouble();
            final qty = (d.productQty ?? 0).toInt();
            final total = (d.totPrice ?? (price * qty)).toDouble();
            final key =
                '${name.trim().toLowerCase()}##${price.toStringAsFixed(2)}';

            if (!mergedMap.containsKey(key)) {
              mergedMap[key] = _MergedOrderItem(
                name: name,
                quantity: qty,
                price: price,
                total: total,
                instruction: d.instruction,
              );
            } else {
              final prev = mergedMap[key]!;
              mergedMap[key] = _MergedOrderItem(
                name: prev.name,
                quantity: prev.quantity + qty,
                price: prev.price,
                total: prev.total + total,
                instruction: BillItemMerger.mergeNotes(
                  prev.instruction,
                  d.instruction,
                ),
              );
            }
          }
          for (final m in mergedMap.values) {
            totalItemCount += m.quantity;
            itemWidgets.add(
              _buildItemRow(
                name: m.name,
                quantity: m.quantity,
                price: m.price,
                total: m.total,
                instruction: m.instruction,
              ),
            );
          }
        }
      }
    }

    if (itemWidgets.isEmpty &&
        _billDetails != null &&
        _billDetails!.billOrderDt.isNotEmpty) {
      final mergedBillItems =
          BillItemMerger.mergeDynamicCartItems(
            _billDetails!.billOrderDt,
          ).cast<CartItem>();
      for (final m in mergedBillItems) {
        if (!m.isAddOnLine && !m.isCancelled) {
          totalItemCount += m.quantity;
        }
        itemWidgets.add(
          _buildItemRow(
            name: m.name,
            quantity: m.quantity,
            price: m.price,
            total: m.price * m.quantity,
            instruction: m.specialNotes,
            isAddOn: m.isAddOnLine,
            isCancelled: m.isCancelled,
          ),
        );
      }
    }

    if (itemWidgets.isEmpty) {
      final Map<String, _MergedOrderItem> mergedMap = {};
      for (final item in widget.order.items) {
        final key =
            '${item.productName.trim().toLowerCase()}##${item.price.toStringAsFixed(2)}';
        if (!mergedMap.containsKey(key)) {
          mergedMap[key] = _MergedOrderItem(
            name: item.productName,
            quantity: item.quantity,
            price: item.price,
            total: item.quantity * item.price,
            instruction: null,
          );
        } else {
          final prev = mergedMap[key]!;
          mergedMap[key] = _MergedOrderItem(
            name: prev.name,
            quantity: prev.quantity + item.quantity,
            price: prev.price,
            total: prev.total + (item.quantity * item.price),
            instruction: prev.instruction,
          );
        }
      }
      for (final m in mergedMap.values) {
        totalItemCount += m.quantity;
        itemWidgets.add(
          _buildItemRow(
            name: m.name,
            quantity: m.quantity,
            price: m.price,
            total: m.total,
          ),
        );
      }
    }

    final itemCount = totalItemCount;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _buildCardHeader(
                icon: Icons.restaurant_menu_rounded,
                title: 'Order Items',
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '$itemCount ${itemCount == 1 ? 'item' : 'items'}',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Items List
          ...itemWidgets,
        ],
      ),
    );
  }

  Future<void> _editServerOrderLine(OrderDetailList d) async {
    final kotNo = d.kotNo?.trim() ?? '';
    final hasRealKot =
        kotNo.isNotEmpty && kotNo.toLowerCase() != 'kot pending';
    final editableCartItem = CartItem(
      id: d.productId ?? d.orderDetailId ?? '',
      name: d.productName ?? 'Item',
      price: (d.itemPrice ?? 0).toDouble(),
      quantity: (d.productQty ?? 1).toInt(),
      tableId: widget.order.tableNumber ?? '',
      tableName: _resolvedChannelTableValue,
      specialNotes: d.instruction,
      uom: d.uom,
      lineType: d.lineType ?? 'Item',
      orderDetailId: d.orderDetailId,
      parentOrderDetailId: d.parentOrderDetailId,
      orderStatusId: d.orderStatusId,
      isKotGenerated: hasRealKot,
      kotNumber: hasRealKot ? kotNo : null,
    );

    await showDialog<bool>(
      context: context,
      barrierColor: Colors.transparent,
      builder:
          (context) => EditItemDialog(
            item: editableCartItem,
            orderId: widget.order.orderId,
            onServerUpdated: () async {
              await _loadOrderDetail();
            },
          ),
    );
  }

  Future<void> _showMoveTableDialog() async {
    final outletId =
        _detailModel?.data?.firstOrNull?.outletId ??
        HiveService.getSelectedLocationId() ??
        HiveService.getOutletId() ??
        0;
    if (outletId <= 0) return;

    final channels = await ApiService.getOrderChannelList(
      outletId: outletId,
      channelType: 'Table',
    );
    if (!mounted) return;
    if (channels.isEmpty) {
      AppSnackBar.showInfo(context, 'No tables available to move to.');
      return;
    }

    final currentChannelId = _detailModel?.data?.firstOrNull?.orderChannelId;
    final selected = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogCtx) {
        return AlertDialog(
          title: const Text('Move Order to Table'),
          content: SizedBox(
            width: 320,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: channels.length,
              itemBuilder: (ctx, idx) {
                final ch = channels[idx];
                final id = ch['orderChannelId']?.toString() ?? '';
                final name = ch['channelName']?.toString() ?? 'Table';
                final isCurrent = GuidHelper.areEqual(id, currentChannelId);
                return ListTile(
                  title: Text(name),
                  trailing:
                      isCurrent
                          ? const Icon(Icons.check_rounded, color: AppColors.primary)
                          : null,
                  onTap:
                      isCurrent ? null : () => Navigator.of(dialogCtx).pop(ch),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    );

    if (selected == null || !mounted) return;
    final targetChannelId = selected['orderChannelId']?.toString() ?? '';
    final targetName = selected['channelName']?.toString() ?? 'Table';
    if (targetChannelId.isEmpty) return;

    final res = await ApiService.updateOrderOrderChannel(
      orderId: widget.order.orderId,
      orderChannelId: targetChannelId,
    );
    if (!mounted) return;
    if (res != null && res['isSuccess'] == true) {
      AppSnackBar.showSuccess(context, 'Order moved to $targetName');
      await _loadOrderDetail();
      if (mounted) {
        try {
          await context.read<TableProvider>().refreshTables(silent: true);
        } catch (_) {}
      }
    } else {
      AppSnackBar.showError(
        context,
        res?['message']?.toString() ?? 'Failed to move order.',
      );
    }
  }

  Widget _buildItemRow({
    required String name,
    required int quantity,
    required double price,
    required double total,
    String? instruction,
    bool isAddOn = false,
    bool isCancelled = false,
    VoidCallback? onEdit,
  }) {
    final cleanName =
        isAddOn && !name.trim().startsWith('+')
            ? '+ ${name.trim()}'
            : name.trim();
    return Container(
      margin: EdgeInsets.only(bottom: 10, left: isAddOn ? 22 : 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isCancelled ? const Color(0xFFFEF2F2) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color:
              isCancelled
                  ? Colors.red.withValues(alpha: 0.25)
                  : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Qty Badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '${quantity}x',
                  style: const TextStyle(
                    color: AppColors.primary,
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                  ),
                ),
              ),
              const SizedBox(width: 10),

              // Product Info
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isCancelled ? '$cleanName (Cancelled)' : cleanName,
                      style: TextStyle(
                        color:
                            isCancelled
                                ? Colors.grey[500]
                                : AppColors.textPrimary,
                        fontSize: isAddOn ? 13 : 14,
                        fontWeight: FontWeight.w700,
                        decoration:
                            isCancelled ? TextDecoration.lineThrough : null,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${price.toCurrency()} each',
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        decoration:
                            isCancelled ? TextDecoration.lineThrough : null,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(width: 8),

              // Total Price
              Text(
                total.toCurrency(),
                style: TextStyle(
                  color: isCancelled ? Colors.grey[500] : AppColors.textPrimary,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  decoration: isCancelled ? TextDecoration.lineThrough : null,
                ),
              ),

              if (onEdit != null) ...[
                const SizedBox(width: 6),
                InkWell(
                  onTap: onEdit,
                  borderRadius: BorderRadius.circular(8),
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(
                      Icons.edit_outlined,
                      size: 18,
                      color: AppColors.primary,
                    ),
                  ),
                ),
              ],
            ],
          ),

          // Optional Note / Instruction
          if (instruction != null && instruction.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF3C7),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.edit_note_rounded,
                    size: 13,
                    color: Color(0xFFB45309),
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      instruction.trim(),
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF92400E),
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ────────────────────────────────────────────────────────────────────────────
  // Card 5: Price Breakdown Card
  // ────────────────────────────────────────────────────────────────────────────

  Widget _buildPriceBreakdownCard() {
    final double discount = _discount;
    final bool hasDiscount = discount > 0;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildCardHeader(
            icon: Icons.calculate_rounded,
            title: 'Price Breakdown',
          ),
          const SizedBox(height: 14),

          _buildPriceRow('Item Subtotal', _subtotal),
          _buildPriceRow(_gstLabel, _gstAmount),
          if (_serviceCharge > 0)
            _buildPriceRow('Service Charge', _serviceCharge),
          if (hasDiscount)
            _buildPriceRow('Discount Applied', discount, isDiscount: true),

          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Divider(height: 1, color: Color(0xFFF1F5F9)),
          ),

          _buildPriceRow('Grand Total', _grandTotal, isFinal: true),
        ],
      ),
    );
  }

  Widget _buildPriceRow(
    String label,
    double amount, {
    bool isDiscount = false,
    bool isFinal = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              color: isFinal ? AppColors.textPrimary : AppColors.textSecondary,
              fontSize: isFinal ? 15 : 13.5,
              fontWeight: isFinal ? FontWeight.w800 : FontWeight.w500,
            ),
          ),
          Text(
            '${isDiscount ? '-' : ''}${amount.abs().toCurrency()}',
            style: TextStyle(
              color:
                  isDiscount
                      ? const Color(0xFF10B981)
                      : isFinal
                      ? AppColors.primary
                      : AppColors.textPrimary,
              fontSize: isFinal ? 17.5 : 13.5,
              fontWeight: isFinal ? FontWeight.w900 : FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  // ────────────────────────────────────────────────────────────────────────────
  // Card 6: Kitchen Instructions Card (if present)
  // ────────────────────────────────────────────────────────────────────────────

  Widget _buildInstructionsCard() {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(
                Icons.speaker_notes_outlined,
                size: 18,
                color: Color(0xFFD97706),
              ),
              SizedBox(width: 8),
              Text(
                'Kitchen Remarks & Instructions',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF92400E),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            _instructions!.trim(),
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: Color(0xFF78350F),
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  // ────────────────────────────────────────────────────────────────────────────
  // Sticky Bottom Action Bar
  // ────────────────────────────────────────────────────────────────────────────

  Widget _buildBottomActionBar() {
    if (_loading || _error != null) {
      return const SizedBox.shrink();
    }

    String buttonText;
    IconData buttonIcon;
    Color buttonColor;
    VoidCallback? onPressed;

    if (!_isActuallyBilled) {
      buttonText = 'Go to Cart & Bill';
      buttonIcon = Icons.shopping_cart_checkout_rounded;
      buttonColor = AppColors.primary;
      onPressed = _navigateToCart;
    } else if (_isActuallyBilled && !_isActuallyPaid) {
      final payable =
          _billDetails?.billHeadDt.effectivePayableAmount ?? _grandTotal;
      final effectiveDue =
          (payable - _totalPaidAmount) > 0.004
              ? (payable - _totalPaidAmount)
              : payable;
      buttonText = 'Proceed to Payment · ${effectiveDue.toCurrency()}';
      buttonIcon = Icons.payments_rounded;
      buttonColor = const Color(0xFF10B981);
      onPressed = _navigateToPaymentWithBillId;
    } else {
      buttonText = 'View / Print Bill';
      buttonIcon = Icons.receipt_long_rounded;
      buttonColor = AppColors.primary;
      onPressed = _loadingPdf ? null : _viewOrDownloadBill;
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(
          top: BorderSide(color: AppColors.cardShadow, width: 0.5),
        ),
        boxShadow: [
          BoxShadow(
            color: Color(0x0F000000),
            blurRadius: 10,
            offset: Offset(0, -3),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          width: double.infinity,
          height: 48,
          child: ElevatedButton.icon(
            onPressed: onPressed,
            style: ElevatedButton.styleFrom(
              backgroundColor: buttonColor,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon:
                _loadingPdf
                    ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                    : Icon(buttonIcon, size: 18),
            label: Text(
              _loadingPdf ? 'Opening Bill...' : buttonText,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.3,
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ────────────────────────────────────────────────────────────────────────────
  // Skeleton Loader & Helper Widgets
  // ────────────────────────────────────────────────────────────────────────────

  Widget _buildSkeletonLoading() {
    return Column(
      children: [
        _buildHeroSkeletonCard(),
        const SizedBox(height: 14),
        _buildBillingSkeletonCard(),
        const SizedBox(height: 14),
        _buildItemsSkeletonCard(),
        const SizedBox(height: 14),
        _buildSummarySkeletonCard(),
      ],
    );
  }

  Widget _buildHeroSkeletonCard() {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFF1F5F9)),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _buildShimmerBone(width: 44, height: 44, radius: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildShimmerBone(width: 120, height: 16),
                    const SizedBox(height: 6),
                    _buildShimmerBone(width: 80, height: 12),
                  ],
                ),
              ),
              _buildShimmerBone(width: 90, height: 26, radius: 20),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildShimmerBone(width: 60, height: 10),
                    const SizedBox(height: 6),
                    _buildShimmerBone(width: 100, height: 14),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildShimmerBone(width: 60, height: 10),
                    const SizedBox(height: 6),
                    _buildShimmerBone(width: 80, height: 14),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBillingSkeletonCard() {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFF1F5F9)),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildShimmerBone(width: double.infinity, height: 38, radius: 10),
          const SizedBox(height: 12),
          _buildShimmerBone(width: 150, height: 14),
        ],
      ),
    );
  }

  Widget _buildItemsSkeletonCard() {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFF1F5F9)),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _buildShimmerBone(width: 100, height: 16),
              _buildShimmerBone(width: 50, height: 14),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 12),
          for (int i = 0; i < 3; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            Row(
              children: [
                _buildShimmerBone(width: 24, height: 24, radius: 6),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildShimmerBone(width: 140, height: 14),
                      const SizedBox(height: 4),
                      _buildShimmerBone(width: 70, height: 11),
                    ],
                  ),
                ),
                _buildShimmerBone(width: 50, height: 14),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSummarySkeletonCard() {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFF1F5F9)),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildShimmerBone(width: 120, height: 16),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _buildShimmerBone(width: 80, height: 13),
              _buildShimmerBone(width: 60, height: 13),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _buildShimmerBone(width: 70, height: 13),
              _buildShimmerBone(width: 50, height: 13),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _buildShimmerBone(width: 90, height: 18),
              _buildShimmerBone(width: 80, height: 18),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildShimmerBone({
    required double width,
    required double height,
    double radius = 6,
  }) {
    return AnimatedBuilder(
      animation: _shimmerAnimation,
      builder: (context, child) {
        return Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: const [
                Color(0xFFE2E8F0),
                Color(0xFFF8FAFC),
                Color(0xFFE2E8F0),
              ],
              stops: [
                (_shimmerAnimation.value - 0.3).clamp(0.0, 1.0),
                _shimmerAnimation.value.clamp(0.0, 1.0),
                (_shimmerAnimation.value + 0.3).clamp(0.0, 1.0),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildErrorState() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFEE2E2)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: const BoxDecoration(
              color: Color(0xFFFEF2F2),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.error_outline_rounded,
              color: Color(0xFFEF4444),
              size: 36,
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Unable to Load Order Details',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _error ?? 'An unexpected error occurred.',
            style: const TextStyle(
              fontSize: 12.5,
              color: AppColors.textSecondary,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 18),
          ElevatedButton.icon(
            onPressed: _loadOrderDetail,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            ),
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text(
              'Retry',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCardHeader({required IconData icon, required String title}) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, color: AppColors.primary, size: 16),
        ),
        const SizedBox(width: 10),
        Text(
          title,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 15.5,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
          ),
        ),
      ],
    );
  }

  Widget _buildInfoRow(
    String label,
    String value, {
    bool isHighlighted = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                value,
                style: TextStyle(
                  color:
                      isHighlighted ? AppColors.primary : AppColors.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Color _getStatusColor() {
    final bool isPaid = _isActuallyBilled && _isActuallyPaid;
    final bool isUnpaidBill = _isActuallyBilled && !_isActuallyPaid;

    if (isPaid || widget.order.status == OrderStatusType.completed) {
      return const Color(0xFF10B981);
    }
    if (isUnpaidBill) {
      return const Color(0xFFF59E0B);
    }

    switch (widget.order.status) {
      case OrderStatusType.pending:
        return const Color(0xFFF59E0B);
      case OrderStatusType.accepted:
        return const Color(0xFF3B82F6);
      case OrderStatusType.preparing:
        return const Color(0xFF8B5CF6);
      case OrderStatusType.ready:
        return const Color(0xFF10B981);
      case OrderStatusType.delivered:
        return const Color(0xFF059669);
      case OrderStatusType.cancelled:
        return const Color(0xFFEF4444);
      case OrderStatusType.completed:
        return const Color(0xFF10B981);
    }
  }

  String _formatStatus(OrderStatusType status) {
    switch (status) {
      case OrderStatusType.pending:
        return 'Pending';
      case OrderStatusType.accepted:
        return 'Accepted';
      case OrderStatusType.preparing:
        return 'Preparing';
      case OrderStatusType.ready:
        return 'Ready';
      case OrderStatusType.delivered:
        return 'Delivered';
      case OrderStatusType.cancelled:
        return 'Cancelled';
      case OrderStatusType.completed:
        return 'Completed';
    }
  }

  // ────────────────────────────────────────────────────────────────────────────
  // Navigation & Business Logic
  // ────────────────────────────────────────────────────────────────────────────

  Future<void> _navigateToPaymentWithBillId() async {
    if (_billId == null) {
      AppSnackBar.showError(context, AppStrings.orders.billIdNotAvailable);
      return;
    }

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder:
            (context) => PaymentPage(
              orderId: widget.order.orderId.toString(),
              orderNumber: _orderNo ?? widget.order.orderId.toString(),
              totalAmount: _grandTotal,
              billId: _billId,
              billNumber: _billNo,
              tableId:
                  widget.order.orderType == 'Table Orders'
                      ? widget.order.tableNumber
                      : widget.order.orderType == 'Phone Orders'
                      ? 'PhoneOrder'
                      : 'Takeaway',
              onPaymentCompleted: () {
                _loadOrderDetail();
              },
            ),
      ),
    );
    if (mounted) {
      _loadOrderDetail();
    }
  }

  void _navigateToCart() async {
    await _loadOrderItemsIntoCart();
    if (!mounted) return;

    if (widget.order.orderType == 'Table Orders') {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder:
              (context) => CartView(
                tableId: widget.order.tableNumber,
                tableName: _formatTableName(widget.order.tableNumber),
                selectedLocation: HiveService.getSelectedLocationName() ?? '',
              ),
        ),
      );
    } else {
      _navigateToPhoneTakeawayCart();
    }
  }

  Future<void> _loadOrderItemsIntoCart() async {
    try {
      if (_cartLoaded) {
        debugPrint(
          '[OrderDetailView] Cart already loaded, skipping duplicate load',
        );
        return;
      }

      final cartProvider = context.read<AnimatedCartProvider>();

      String tableId;
      String tableName;

      if (widget.order.orderType == 'Table Orders') {
        tableId = widget.order.tableNumber ?? 'Table1';
        tableName = _formatTableName(widget.order.tableNumber);
      } else if (widget.order.orderType == 'Phone Orders') {
        tableId = 'PhoneOrder';
        tableName = 'Phone Order - ${widget.order.customerName}';
      } else {
        tableId = 'Takeaway';
        tableName = 'Takeaway - ${widget.order.customerName}';
      }

      cartProvider.clearAllSessionData();

      cartProvider.switchToOrder(
        widget.order.orderId.toString(),
        tableId: tableId,
        tableName: tableName,
      );

      List<Map<String, dynamic>> cartItems = [];

      if (_detailModel?.data != null &&
          _detailModel!.data!.isNotEmpty &&
          _detailModel!.data!.first.orderDetailList != null) {
        for (final orderDetail in _detailModel!.data!.first.orderDetailList!) {
          final productName = orderDetail.productName ?? 'Unknown Item';
          final price = (orderDetail.itemPrice ?? 0).toDouble();
          final qtyStr = orderDetail.productQty?.toString() ?? '1';
          final quantity = double.tryParse(qtyStr)?.toInt() ?? 1;
          final productId =
              orderDetail.productId ?? orderDetail.orderDetailId ?? '';
          final instruction = orderDetail.instruction;
          final kotNo = orderDetail.kotNo;
          final hasRealKot =
              kotNo != null &&
              kotNo.trim().isNotEmpty &&
              kotNo.trim().toLowerCase() != 'kot pending';

          final cartItem = {
            'orderDetailId': orderDetail.orderDetailId,
            'parentOrderDetailId': orderDetail.parentOrderDetailId,
            'lineType': orderDetail.lineType ?? 'Item',
            'sizeName': orderDetail.sizeName,
            'orderStatusId': orderDetail.orderStatusId,
            'productId': productId,
            'productName': productName,
            'itemPrice': price,
            'price': price,
            'productQty': quantity,
            'quantity': quantity,
            'instruction': instruction,
            'specialNotes': instruction,
            'isKotGenerated': hasRealKot,
            'kotNo': kotNo,
            'kotNumber': kotNo,
          };

          cartItems.add(cartItem);
        }
      } else {
        for (final item in widget.order.items) {
          final cartItem = {
            'productId': item.productName,
            'productName': item.productName,
            'price': item.price,
            'quantity': item.quantity,
            'isKotGenerated': false,
          };
          cartItems.add(cartItem);
        }
      }

      cartProvider.importFromOrderCart(
        cartItems,
        orderId: widget.order.orderId.toString(),
        tableId: tableId,
        tableName: tableName,
        clearExisting: true,
      );

      _cartLoaded = true;

      if (mounted) {
        AppSnackBar.showSuccess(
          context,
          'Order items loaded to cart (${cartItems.length} items)',
          duration: const Duration(seconds: 1),
        );
      }
    } catch (e) {
      debugPrint('[OrderDetailView] Error loading items into cart: $e');
      if (mounted) {
        AppSnackBar.showError(context, 'Error loading order items: $e');
      }
    }
  }

  void _navigateToPhoneTakeawayCart() {
    String tableId =
        widget.order.orderType == 'Phone Orders' ? 'PhoneOrder' : 'Takeaway';
    String tableName =
        widget.order.orderType == 'Phone Orders'
            ? 'Phone Order - ${widget.order.customerName}'
            : 'Takeaway - ${widget.order.customerName}';

    Navigator.push(
      context,
      MaterialPageRoute(
        builder:
            (context) => CartView(
              tableId: tableId,
              tableName: tableName,
              selectedLocation: null,
            ),
      ),
    );
  }

  Future<void> _viewOrDownloadBill() async {
    if (_billId == null || _billId!.isEmpty) {
      AppSnackBar.showError(context, AppStrings.orders.billIdNotAvailable);
      return;
    }

    setState(() => _loadingPdf = true);
    try {
      if (_billDetails == null) {
        await _loadBillDetailsIfNeeded();
      }
      if (!mounted) return;

      final billData = _billDetails;
      if (billData == null) {
        AppSnackBar.showError(
          context,
          'Could not load this bill right now. Please try again.',
        );
        return;
      }

      final effectiveOrderNo =
          _orderNo ?? widget.order.orderNo ?? widget.order.orderId.toString();
      final hiveCustomerName =
          (_billNo != null ? HiveService.getCustomerName(_billNo!) : null) ??
          HiveService.getCustomerName(effectiveOrderNo);

      String resolvedCustomerName = billData.billHeadDt.customerName.trim();
      if (hiveCustomerName != null && hiveCustomerName.trim().isNotEmpty) {
        if (resolvedCustomerName.isEmpty ||
            !resolvedCustomerName.contains(' ') ||
            resolvedCustomerName.toLowerCase() == 'walk-in' ||
            resolvedCustomerName.toLowerCase() == 'walk-in customer') {
          resolvedCustomerName = hiveCustomerName.trim();
        }
      }

      final taxBreakdown =
          billData.taxInf.isNotEmpty
              ? billData.taxInf
                  .map(
                    (t) => {
                      'name': t.componentName,
                      'percentage': t.taxPercentage,
                    },
                  )
                  .toList()
              : null;

      final billBytes = await PDFService.generateThermalBill(
        items: widget.order.items,
        tableId: widget.order.tableNumber ?? '',
        tableName: _resolvedChannelTableValue,
        orderNumber: effectiveOrderNo,
        orderTime: billData.billHeadDt.resolveEffectiveBillDate(
          billId: _billId,
          orderNo: effectiveOrderNo,
          fallback: widget.order.orderTime,
        ),
        subtotal: _subtotal,
        gstAmount: _gstAmount,
        total: _grandTotal,
        specialNotes: _instructions,
        companyName: billData.companyDt.companyName,
        companyAddress: billData.companyDt.companyAddress,
        companyPhone: billData.companyDt.contactNo,
        companyGstNo: billData.companyDt.gstNo,
        companyFssaiNo: billData.companyDt.fssaiNo,
        gstLabel: _gstLabel,
        taxBreakdown: taxBreakdown,
        billNo: _billNo,
        customerName: resolvedCustomerName,
        customerPhone: billData.billHeadDt.custMobNo,
        discountAmount: _discount,
        payments: billData.paymentDetail,
      );

      if (!mounted) return;
      await showDialog(
        context: context,
        barrierDismissible: true,
        builder:
            (context) => BillPDFViewerDialog(
              pdfBytes: billBytes,
              orderNumber:
                  _billNo ??
                  _orderNo ??
                  widget.order.orderNo ??
                  widget.order.orderId.toString(),
              fileName:
                  'Bill_${_billNo ?? _orderNo ?? widget.order.orderNo ?? widget.order.orderId}.pdf',
            ),
      );
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(context, 'Error opening bill: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _loadingPdf = false);
      }
    }
  }
}

class _MergedOrderItem {
  final String name;
  final int quantity;
  final double price;
  final double total;
  final String? instruction;

  const _MergedOrderItem({
    required this.name,
    required this.quantity,
    required this.price,
    required this.total,
    this.instruction,
  });
}
