// lib/features/payment/views/pending_payments_view.dart

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/core/constants/app_radius.dart';
import 'package:restaurant_pos_system/core/constants/currency_constants.dart';
import 'package:restaurant_pos_system/core/utils/date_time_formatter.dart';
import 'package:restaurant_pos_system/core/utils/guid_helper.dart';
import 'package:restaurant_pos_system/core/utils/haptic_helper.dart';
import 'package:restaurant_pos_system/core/utils/snackbar_helper.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/data/models/order_detail_api_response_model.dart';
import 'package:restaurant_pos_system/data/models/pending_bill.dart';
import 'package:restaurant_pos_system/data/models/restaurant_table.dart'
    show TableStatus;
import 'package:restaurant_pos_system/data/remote/api_service.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/dashboard_provider.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/table_provider.dart';
import 'package:restaurant_pos_system/features/orders/providers/ready_to_collect_provider.dart'
    show ServedDateFilter;
import 'package:restaurant_pos_system/shared/widgets/cards/app_card.dart';
import 'package:restaurant_pos_system/shared/widgets/dialogs/app_date_range_picker_dialog.dart';
import 'package:restaurant_pos_system/shared/widgets/layout/premium_refresh_indicator.dart';
import 'package:restaurant_pos_system/shared/widgets/layout/shimmer_effect.dart';
import 'payment_view.dart';

/// A FAANG-grade Pending Payments management view for WhizEats Pro.
///
/// Features:
/// - Custom top app bar matching Ready to Collect & Reprint screens with live count badge.
/// - Pinned real-time search box & quick date filter chips (Today, Yesterday, Custom Date, Past 6 Months).
/// - Modal popup [AppDateRangePickerDialog] with 6-month historical limit and future dates disabled.
/// - Outstanding summary metrics banner showing total pending balance & bill count.
/// - Premium card design with customer details, payment status pill, formatted total, and direct payment action.
/// - Hourglass pull-to-refresh via [PremiumRefreshIndicator].
/// - Synchronized multi-stop shimmer skeleton loading state.
class PendingPaymentsView extends StatefulWidget {
  final List<PendingBill>? initialBills;
  final bool enableInitialLoad;

  const PendingPaymentsView({
    super.key,
    this.initialBills,
    this.enableInitialLoad = true,
  });

  @override
  State<PendingPaymentsView> createState() => _PendingPaymentsViewState();
}

class _PendingPaymentsViewState extends State<PendingPaymentsView> {
  static const int _windowDays = 180; // 6 months historical window

  List<PendingBill> _rawBills = [];
  bool _loading = true;
  String? _error;
  String _searchQuery = '';
  ServedDateFilter _dateFilter = ServedDateFilter.all;
  DateTimeRange? _customDateRange;
  late TextEditingController _searchController;
  String? _openingBillId;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
    if (widget.initialBills != null) {
      _rawBills = List<PendingBill>.from(widget.initialBills!);
      _loading = false;
    }
    if (widget.enableInitialLoad) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _loadBills();
      });
    } else {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  // ────────────────────────── Data Fetching ────────────────────────────────

  Future<void> _loadBills() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    int? outletId;
    if (mounted) {
      try {
        final tp = Provider.of<TableProvider>(context, listen: false);
        if (tp.outletId > 0) outletId = tp.outletId;
      } catch (_) {}
      if (outletId == null || outletId <= 0) {
        try {
          final dp = Provider.of<DashboardProvider>(context, listen: false);
          outletId = dp.getOutletIdForLocation(dp.selectedLocation);
        } catch (_) {}
      }
    }
    outletId ??=
        HiveService.getSelectedLocationId() ?? HiveService.getOutletId();
    if (outletId != null && outletId > 0) {
      HiveService.setOutletId(outletId);
      HiveService.setSelectedLocationId(outletId);
    }

    if (outletId == null || outletId <= 0) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'No outlet selected. Sign in again to continue.';
      });
      return;
    }

    try {
      final now = DateTime.now();
      final from = now.subtract(const Duration(days: _windowDays));
      final to = now.add(const Duration(days: 1));
      final bills = await ApiService.getBillsForReprint(
        outletId: outletId,
        from: from,
        to: to,
      );

      if (!mounted) return;

      final List<PendingBill> detailedBills = [];

      if (bills != null && bills.isNotEmpty) {
        // Hydrate paid amounts while strictly honoring GetBillForReprint's
        // authoritative settled flag (isPaid == 2 / 'Paid'). Never re-admit a
        // settled bill just because GetPaymentDtByBillId returned [].
        final resolvedBills = await Future.wait(
          bills.map((b) async {
            if (b.isFullyPaid) return null; // Server confirms settled — exclude!

            double? apiPaid;
            if (GuidHelper.isValid(b.billId)) {
              try {
                apiPaid =
                    await ApiService.getPaidAmountForBill(billId: b.billId);
              } catch (_) {}
            }

            if (apiPaid == null) {
              final cachedPaid = GuidHelper.isValid(b.billId)
                  ? HiveService.getRecordedPaidAmount(b.billId)
                  : 0.0;
              if (cachedPaid > 0.004) {
                if (CurrencyConstants.isAmountSettled(
                  total: b.amount,
                  paid: cachedPaid,
                )) {
                  return null;
                }
                return b.copyWith(
                  paidAmount: cachedPaid,
                  balanceAmount:
                      (b.amount - cachedPaid) > 0 ? (b.amount - cachedPaid) : 0.0,
                  isPaid: 1,
                  paymentStatus: 'Partially Paid',
                );
              }
              return b;
            }

            double paid = apiPaid > 0 ? apiPaid : 0.0;
            if (paid <= 0.004 && GuidHelper.isValid(b.billId)) {
              final cachedPaid = HiveService.getRecordedPaidAmount(b.billId);
              if (cachedPaid > 0.004) {
                paid = cachedPaid;
              }
            }
            final total = b.amount;
            final isFullyPaid = CurrencyConstants.isAmountSettled(
              total: total,
              paid: paid,
            );
            if (isFullyPaid) return null; // Settled bill, exclude

            final due = (total - paid) > 0 ? (total - paid) : 0.0;
            final isPartial = paid > 0.004 || b.isPartiallyPaid;

            return b.copyWith(
              paidAmount: paid,
              balanceAmount: due,
              isPaid: isPartial ? 1 : 0,
              paymentStatus: isPartial ? 'Partially Paid' : 'Payment Pending',
            );
          }),
        );
        detailedBills.addAll(resolvedBills.whereType<PendingBill>());
      }

      // Cross-reference active billed tables from TableProvider so every table
      // showing "Bill Generated" / payment pending on the dashboard is guaranteed
      // to appear in Pending Payments.
      try {
        if (mounted) {
          final tp = Provider.of<TableProvider>(context, listen: false);
          if (tp.tables.isEmpty) {
            await tp.refreshTables();
          }

          for (final table in tp.tables) {
            final isTableBilled = table.status == TableStatus.billGenerated ||
                table.billGenerated ||
                table.activeOrders.any((o) => o.isBilled);

            if (isTableBilled) {
              final isSingleOrderTable = table.activeOrders.length == 1;
              for (final order in table.activeOrders) {
                final hasOrderBillId =
                    !GuidHelper.isNullOrEmpty(order.billId) ||
                    !GuidHelper.isNullOrEmpty(tp.getBillId(order.orderId)) ||
                    !GuidHelper.isNullOrEmpty(
                        HiveService.getOrderBillId(order.orderId));

                // Never include an unbilled peer order on a shared table just
                // because another party on the table has generated a bill.
                final isThisOrderBilled = order.isBilled ||
                    hasOrderBillId ||
                    (isSingleOrderTable &&
                        (table.status == TableStatus.billGenerated ||
                            table.billGenerated));

                if (isThisOrderBilled) {
                  // Check if already exists in detailedBills
                  final existingIndex = detailedBills.indexWhere(
                    (b) =>
                        (b.orderNo.isNotEmpty &&
                            (b.orderNo.trim() == order.generatedOrderNo.trim() ||
                                b.orderNo.trim() == order.orderId.trim())) ||
                        (order.billId != null &&
                            order.billId!.isNotEmpty &&
                            GuidHelper.areEqual(b.billId, order.billId)),
                  );

                  String? billId = order.billId ??
                      tp.getBillId(order.orderId) ??
                      HiveService.getOrderBillId(order.orderId);

                  // Always fetch order details first (matching PaymentPage) to guarantee
                  // accurate billId, order items, prices, and customer info
                  OrderDetailApiResponseModel? orderDetailResp;
                  try {
                    orderDetailResp = await ApiService.getOrderDetailById(
                      orderId: order.orderId,
                    );
                  } catch (e) {
                    debugPrint(
                      '[PendingPayments] getOrderDetailById error for ${order.orderId}: $e',
                    );
                  }

                  final od = orderDetailResp?.data?.firstOrNull;
                  if (od != null && GuidHelper.isValid(od.billId)) {
                    billId = od.billId;
                    tp.storeBillId(order.orderId, billId!);
                    HiveService.saveOrderBillId(order.orderId, billId);
                  }

                  // Guard: if this order is still not actually billed on the
                  // backend, do not fabricate a pending payment card for it.
                  final confirmedUnbilled = !order.isBilled &&
                      !hasOrderBillId &&
                      od?.isBilled != true &&
                      !GuidHelper.isValid(billId);
                  if (confirmedUnbilled) {
                    continue;
                  }

                  if ((billId == null || !GuidHelper.isValid(billId)) && bills != null) {
                    final matchedBill = bills.where((b) =>
                        b.orderNo.isNotEmpty &&
                        (b.orderNo.trim() == order.generatedOrderNo.trim() ||
                            b.orderNo.trim() == order.orderId.trim())).firstOrNull;
                    if (matchedBill != null && GuidHelper.isValid(matchedBill.billId)) {
                      billId = matchedBill.billId;
                      tp.storeBillId(order.orderId, billId);
                      HiveService.saveOrderBillId(order.orderId, billId);
                    }
                  }

                  // Compute items total from active (non-cancelled) order lines
                  double itemsTotal = 0.0;
                  if (od?.orderDetailList != null && od!.orderDetailList!.isNotEmpty) {
                    for (final item in od.orderDetailList!) {
                      if (item.isCancelled) continue;
                      final price = item.totPrice?.toDouble() ??
                          ((item.itemPrice?.toDouble() ?? 0.0) *
                              (item.productQty ?? 1));
                      itemsTotal += price;
                    }
                  }

                  double billTotal = itemsTotal;
                  String billNo = od?.generatedBillNo ?? '';
                  String customerName = '';
                  DateTime? resolvedBillDate;

                  // If valid billId, fetch bill details and paid amount
                  double paidAmount = 0.0;
                  double? billDetailPaid;
                  double? apiPaid;
                  if (GuidHelper.isValid(billId)) {
                    try {
                      final billResp = await ApiService.getBillDetailByBillId(
                        billId: billId!,
                      );
                      if (billResp != null && billResp.data != null) {
                        final data = billResp.data!;
                        billDetailPaid = data.totalPaidAmount;
                        if (data.billHeadDt.effectivePayableAmount > 0) {
                          billTotal = data.billHeadDt.effectivePayableAmount;
                        }
                        if (data.billHeadDt.billNo.isNotEmpty) {
                          billNo = data.billHeadDt.billNo;
                        }
                        if (data.billHeadDt.customerName.isNotEmpty) {
                          customerName = data.billHeadDt.customerName;
                        }
                        if (DateTimeFormatter.hasTime(data.billHeadDt.parsedBillDate)) {
                          resolvedBillDate = data.billHeadDt.parsedBillDate;
                        }
                      }
                    } catch (e) {
                      debugPrint(
                        '[PendingPayments] getBillDetailByBillId error: $e',
                      );
                    }

                    try {
                      apiPaid = await ApiService.getPaidAmountForBill(
                        billId: billId!,
                      );
                    } catch (e) {
                      debugPrint(
                        '[PendingPayments] getPaidAmountForBill error: $e',
                      );
                    }
                  }

                  // Check if server reprint list already confirms this bill Paid
                  final matchedReprint = (bills != null &&
                          GuidHelper.isValid(billId))
                      ? bills
                          .where((rb) => GuidHelper.areEqual(rb.billId, billId))
                          .firstOrNull
                      : null;
                  if (matchedReprint != null && matchedReprint.isFullyPaid) {
                    if (existingIndex >= 0) {
                      detailedBills.removeAt(existingIndex);
                    }
                    continue;
                  }

                  if (apiPaid != null && apiPaid > 0) {
                    paidAmount = apiPaid;
                  } else if (billDetailPaid != null && billDetailPaid > 0) {
                    paidAmount = billDetailPaid;
                  } else if (GuidHelper.isValid(billId) &&
                      HiveService.getRecordedPaidAmount(billId!) > 0.004) {
                    paidAmount = HiveService.getRecordedPaidAmount(billId);
                  } else if (apiPaid == null && existingIndex >= 0) {
                    paidAmount = detailedBills[existingIndex].paidAmount;
                  }

                  if (billTotal <= 0 && itemsTotal > 0) {
                    billTotal = itemsTotal;
                  }

                  if (billNo.isEmpty) {
                    billNo = od?.generatedBillNo ??
                        (order.generatedOrderNo.isNotEmpty
                            ? order.generatedOrderNo
                            : 'BILL');
                  }
                  if (customerName.isEmpty) {
                    customerName = HiveService.getCustomerName(billId ?? '') ??
                        HiveService.getCustomerName(order.orderId) ??
                        '';
                  }

                  if (resolvedBillDate == null) {
                    final itemCreatedOn =
                        od?.orderDetailList?.firstOrNull?.createdOn;
                    if (itemCreatedOn != null && itemCreatedOn.isNotEmpty) {
                      resolvedBillDate =
                          DateTimeFormatter.parseDateTime(itemCreatedOn);
                    }
                  }
                  resolvedBillDate ??= HiveService.getBillTimestamp(billId ?? '') ??
                      HiveService.getBillTimestamp(order.orderId) ??
                      now;

                  final isFullyPaid = CurrencyConstants.isAmountSettled(
                    total: billTotal,
                    paid: paidAmount,
                  );
                  final isPartiallyPaid = !isFullyPaid &&
                      (paidAmount > 0.004 ||
                          matchedReprint?.isPartiallyPaid == true);
                  final dueAmount = isFullyPaid
                      ? 0.0
                      : ((billTotal - paidAmount) > 0
                          ? (billTotal - paidAmount)
                          : 0.0);

                  if (!isFullyPaid && (dueAmount > 0.001 || billTotal > 0.001)) {
                    final activeLines = od?.orderDetailList
                        ?.where((d) => !d.isCancelled)
                        .toList();
                    final dishCount = activeLines
                            ?.where((d) => !d.isAddOnLine)
                            .length ??
                        0;
                    final resolvedItemCount = dishCount > 0
                        ? dishCount
                        : ((activeLines != null && activeLines.isNotEmpty)
                            ? activeLines.length
                            : 1);
                    final synthesizedBill = PendingBill(
                      billId: GuidHelper.isValid(billId) ? billId! : '',
                      billNo: billNo,
                      orderNo: order.generatedOrderNo.isNotEmpty
                          ? order.generatedOrderNo
                          : (od?.orderNo ?? order.orderId),
                      customerName: customerName,
                      amount: billTotal,
                      paidAmount: paidAmount,
                      balanceAmount: dueAmount,
                      itemCount: resolvedItemCount,
                      isPaid: isPartiallyPaid ? 1 : 0,
                      paymentStatus: isPartiallyPaid
                          ? 'Partially Paid'
                          : 'Payment Pending',
                      billDate: resolvedBillDate,
                    );

                    if (existingIndex >= 0) {
                      detailedBills[existingIndex] = synthesizedBill;
                    } else {
                      detailedBills.add(synthesizedBill);
                    }
                  } else if (isFullyPaid && existingIndex >= 0) {
                    detailedBills.removeAt(existingIndex);
                  }
                }
              }
            }
          }
        }
      } catch (e) {
        debugPrint(
          '[PendingPaymentsView] TableProvider cross-reference sync: $e',
        );
      }

      if (!mounted) return;

      setState(() {
        _loading = false;
        // Keep only truly outstanding bills
        _rawBills =
            detailedBills.where((b) => b.effectiveDueAmount > 0.001).toList();
        _rawBills.sort((a, b) {
          final aDate = a.billDate ?? DateTime(2000);
          final bDate = b.billDate ?? DateTime(2000);
          return bDate.compareTo(aDate);
        });
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Failed to fetch pending bills: $e';
      });
    }
  }

  // ────────────────────────── Filtered Getters ─────────────────────────────

  List<PendingBill> get _filteredBills {
    final query = _searchQuery.trim().toLowerCase();
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final todayEnd = DateTime(now.year, now.month, now.day, 23, 59, 59, 999);
    final yesterdayStart = todayStart.subtract(const Duration(days: 1));
    final yesterdayEnd = DateTime(
      yesterdayStart.year,
      yesterdayStart.month,
      yesterdayStart.day,
      23,
      59,
      59,
      999,
    );

    return _rawBills.where((bill) {
      // 1. Date Filter
      final bDate = bill.billDate;
      if (bDate != null) {
        switch (_dateFilter) {
          case ServedDateFilter.today:
            if (bDate.isBefore(todayStart) || bDate.isAfter(todayEnd)) {
              return false;
            }
            break;
          case ServedDateFilter.yesterday:
            if (bDate.isBefore(yesterdayStart) || bDate.isAfter(yesterdayEnd)) {
              return false;
            }
            break;
          case ServedDateFilter.custom:
            if (_customDateRange != null) {
              final start = DateTime(
                _customDateRange!.start.year,
                _customDateRange!.start.month,
                _customDateRange!.start.day,
              );
              final end = DateTime(
                _customDateRange!.end.year,
                _customDateRange!.end.month,
                _customDateRange!.end.day,
                23,
                59,
                59,
                999,
              );
              if (bDate.isBefore(start) || bDate.isAfter(end)) {
                return false;
              }
            }
            break;
          case ServedDateFilter.all:
            break;
        }
      }

      // 2. Search Query Filter
      if (query.isNotEmpty) {
        final matchesBillNo = bill.billNo.toLowerCase().contains(query);
        final matchesOrderNo = bill.orderNo.toLowerCase().contains(query);
        final matchesCustomer = bill.customerName.toLowerCase().contains(query);
        final matchesAmount = bill.amount.toString().contains(query);
        final matchesDue = bill.effectiveDueAmount.toString().contains(query);
        final matchesPaid = bill.effectivePaidAmount.toString().contains(query);
        final matchesStatus = bill.paymentStatus.toLowerCase().contains(query);

        if (!matchesBillNo &&
            !matchesOrderNo &&
            !matchesCustomer &&
            !matchesAmount &&
            !matchesDue &&
            !matchesPaid &&
            !matchesStatus) {
          return false;
        }
      }

      return true;
    }).toList();
  }

  bool get _isFilterActive =>
      _searchQuery.trim().isNotEmpty || _dateFilter != ServedDateFilter.all;

  // ────────────────────────── Filter Actions ───────────────────────────────

  void _onClearFilters() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _dateFilter = ServedDateFilter.all;
      _customDateRange = null;
    });
  }

  Future<void> _onPickCustomDateRange() async {
    final picked = await AppDateRangePickerDialog.show(
      context,
      initialRange: _customDateRange,
    );
    if (picked != null) {
      setState(() {
        _dateFilter = ServedDateFilter.custom;
        _customDateRange = picked;
      });
    }
  }

  // ────────────────────────── Payment Action ───────────────────────────────

  Future<void> _openPayment(PendingBill bill) async {
    if (_openingBillId != null) return;
    await HapticHelper.triggerFeedback();
    if (!mounted) return;

    setState(
      () => _openingBillId =
          bill.billId.isNotEmpty ? bill.billId : bill.orderNo,
    );
    try {
      final tp = context.read<TableProvider>();
      String? matchedTableId;
      String? matchedOrderId;
      String? resolvedBillId =
          GuidHelper.isValid(bill.billId) ? bill.billId : null;

      for (final t in tp.tables) {
        for (final o in t.activeOrders) {
          if ((bill.orderNo.isNotEmpty &&
                  (o.generatedOrderNo.trim() == bill.orderNo.trim() ||
                      GuidHelper.areEqual(o.orderId, bill.orderNo))) ||
              (resolvedBillId != null &&
                  o.billId != null &&
                  GuidHelper.areEqual(o.billId, resolvedBillId)) ||
              (resolvedBillId != null &&
                  GuidHelper.areEqual(
                    tp.getBillId(o.orderId),
                    resolvedBillId,
                  )) ||
              (resolvedBillId != null &&
                  GuidHelper.areEqual(
                    HiveService.getOrderBillId(o.orderId),
                    resolvedBillId,
                  ))) {
            matchedTableId = t.id;
            matchedOrderId = o.orderId;
            if (resolvedBillId == null) {
              final candidate = o.billId ??
                  tp.getBillId(o.orderId) ??
                  HiveService.getOrderBillId(o.orderId);
              if (GuidHelper.isValid(candidate) &&
                  !GuidHelper.areEqual(candidate, o.orderId)) {
                resolvedBillId = candidate;
              }
            }
            break;
          }
        }
        if (matchedTableId != null) break;
      }

      if (resolvedBillId == null && matchedOrderId != null) {
        try {
          final odResp =
              await ApiService.getOrderDetailById(orderId: matchedOrderId);
          final od = odResp?.data?.firstOrNull;
          if (od != null && GuidHelper.isValid(od.billId)) {
            resolvedBillId = od.billId;
            tp.storeBillId(matchedOrderId, resolvedBillId!);
            await HiveService.saveOrderBillId(matchedOrderId, resolvedBillId);
          }
        } catch (_) {}
      }

      if (resolvedBillId == null) {
        if (mounted) {
          AppSnackBar.showError(
            context,
            'Bill ID is unavailable for this order. Please pull down to refresh.',
          );
        }
        return;
      }

      if (matchedOrderId == null) {
        try {
          final bResp =
              await ApiService.getBillDetailByBillId(billId: resolvedBillId);
          if (bResp != null && bResp.data != null) {
            if (bResp.data!.billOrderDt.isNotEmpty) {
              matchedOrderId = bResp.data!.billOrderDt.first.orderId;
            }
            if (bResp.data!.orderChanelDt.isNotEmpty) {
              final chName = bResp.data!.orderChanelDt.first.channelName
                  .trim()
                  .toLowerCase();
              final matchedTable = tp.tables
                  .where((t) => t.name.trim().toLowerCase() == chName)
                  .firstOrNull;
              if (matchedTable != null) {
                matchedTableId = matchedTable.id;
              }
            }
          }
        } catch (_) {}
      }

      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder:
              (_) => PaymentPage(
                billId: resolvedBillId,
                billNumber: bill.billNo,
                orderId: matchedOrderId,
                tableId: matchedTableId,
                orderNumber:
                    bill.orderNo.isNotEmpty ? bill.orderNo : bill.billNo,
                totalAmount: bill.amount,
                isFinalSettlement: false,
                onPaymentCompleted: () {
                  tp.refreshTables();
                },
              ),
        ),
      );

      if (!mounted) return;
      await _loadBills();
      if (mounted) {
        context.read<TableProvider>().refreshTables();
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(context, 'Error opening payment: $e');
      }
    } finally {
      if (mounted) setState(() => _openingBillId = null);
    }
  }

  // ────────────────────────── Main Build ───────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredBills;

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
            // Top Header: WhizEats Pro style
            _buildTopHeader(context, filtered.length),

            // Pinned Search & Filter Section
            _buildSearchAndFilterBar(context, filtered.length),

            // Scrollable Content
            Expanded(
              child: PremiumRefreshIndicator(
                onRefresh: _loadBills,
                child:
                    _loading && _rawBills.isEmpty
                        ? _buildSkeletonView(context)
                        : _error != null && _rawBills.isEmpty
                        ? _buildErrorState(_error!)
                        : filtered.isEmpty
                        ? (_isFilterActive
                            ? _buildFilteredEmptyState()
                            : _buildEmptyState())
                        : _buildBillsList(context, filtered),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ────────────────────────── Top Header ───────────────────────────────────

  Widget _buildTopHeader(BuildContext context, int pendingCount) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 40, 16, 12),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(
          bottom: BorderSide(color: AppColors.cardShadow, width: 0.5),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black12,
            blurRadius: 3,
            offset: Offset(0, 1),
          ),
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

            // Title & Subtitle Area
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Pending Payments',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                      letterSpacing: -0.2,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  SizedBox(height: 1),
                  Text(
                    'Unpaid & partially paid bills',
                    style: TextStyle(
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

            // Live status count badge pill on top right
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: const Color(0xFFF59E0B).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.28),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.account_balance_wallet_rounded,
                    size: 13,
                    color: Color(0xFFD97706),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '$pendingCount Pending',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFFD97706),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ────────────────────────── Search & Filters Bar ─────────────────────────

  Widget _buildSearchAndFilterBar(BuildContext context, int filteredCount) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(
          bottom: BorderSide(color: Color(0xFFE2E8F0), width: 0.8),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Dynamic Search Box
          Container(
            height: 42,
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color:
                    _searchQuery.isNotEmpty
                        ? AppColors.primary.withValues(alpha: 0.5)
                        : const Color(0xFFE2E8F0),
                width: 1,
              ),
            ),
            child: TextField(
              controller: _searchController,
              onChanged: (val) => setState(() => _searchQuery = val),
              textInputAction: TextInputAction.search,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
              decoration: InputDecoration(
                hintText: 'Search by bill #, order #, or customer...',
                hintStyle: const TextStyle(
                  fontSize: 13,
                  color: Color(0xFF94A3B8),
                  fontWeight: FontWeight.w500,
                ),
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  size: 20,
                  color: Color(0xFF64748B),
                ),
                suffixIcon:
                    _searchController.text.isNotEmpty
                        ? IconButton(
                          icon: const Icon(
                            Icons.cancel_rounded,
                            size: 18,
                            color: Color(0xFF94A3B8),
                          ),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _searchQuery = '');
                          },
                        )
                        : null,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),

          // Horizontal Date Filter Chips Row
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            child: Row(
              children: [
                _buildDateFilterChip(
                  label: 'All Pending',
                  icon: Icons.checklist_rounded,
                  isSelected: _dateFilter == ServedDateFilter.all,
                  onTap: () {
                    setState(() {
                      _dateFilter = ServedDateFilter.all;
                    });
                  },
                ),
                const SizedBox(width: 8),
                _buildDateFilterChip(
                  label: 'Today',
                  icon: Icons.today_rounded,
                  isSelected: _dateFilter == ServedDateFilter.today,
                  onTap: () {
                    setState(() {
                      _dateFilter = ServedDateFilter.today;
                    });
                  },
                ),
                const SizedBox(width: 8),
                _buildDateFilterChip(
                  label: 'Yesterday',
                  icon: Icons.history_rounded,
                  isSelected: _dateFilter == ServedDateFilter.yesterday,
                  onTap: () {
                    setState(() {
                      _dateFilter = ServedDateFilter.yesterday;
                    });
                  },
                ),
                const SizedBox(width: 8),
                _buildDateFilterChip(
                  label: _getCustomDateChipLabel(),
                  icon: Icons.calendar_month_rounded,
                  isSelected: _dateFilter == ServedDateFilter.custom,
                  onTap: _onPickCustomDateRange,
                ),
              ],
            ),
          ),

          // Active filter indicator strip
          if (_isFilterActive) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(
                        color: Color(0xFFF59E0B),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Showing $filteredCount of ${_rawBills.length} pending bills',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                InkWell(
                  onTap: _onClearFilters,
                  borderRadius: BorderRadius.circular(4),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.clear_all_rounded,
                          size: 14,
                          color: AppColors.primary,
                        ),
                        SizedBox(width: 3),
                        Text(
                          'Reset filters',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  String _getCustomDateChipLabel() {
    if (_dateFilter == ServedDateFilter.custom && _customDateRange != null) {
      final start = _customDateRange!.start;
      final end = _customDateRange!.end;
      final s = '${start.day}/${start.month}';
      final e = '${end.day}/${end.month}';
      return start.day == end.day &&
              start.month == end.month &&
              start.year == end.year
          ? s
          : '$s - $e';
    }
    return 'Custom Date';
  }

  Widget _buildDateFilterChip({
    required String label,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6.5),
          decoration: BoxDecoration(
            color: isSelected ? AppColors.primary : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isSelected ? AppColors.primary : const Color(0xFFE2E8F0),
              width: 1,
            ),
            boxShadow:
                isSelected
                    ? [
                      BoxShadow(
                        color: AppColors.primary.withValues(alpha: 0.25),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ]
                    : [],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 14,
                color: isSelected ? Colors.white : const Color(0xFF64748B),
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                  color: isSelected ? Colors.white : const Color(0xFF475569),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ────────────────────────── Bills List & Cards ───────────────────────────

  Widget _buildBillsList(BuildContext context, List<PendingBill> bills) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        int crossAxisCount = 1;
        if (width >= 900) {
          crossAxisCount = 3;
        } else if (width >= 600) {
          crossAxisCount = 2;
        }

        if (crossAxisCount == 1) {
          return ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            itemCount: bills.length,
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (context, index) {
              final bill = bills[index];
              return _PendingPaymentBillCard(
                key: ValueKey('bill_${bill.billId}_${bill.billNo}'),
                bill: bill,
                isOpening: _openingBillId == bill.billId,
                onCollectPayment: () => _openPayment(bill),
              );
            },
          );
        }

        // Multi-column Grid for Tablets / POS Form Factors
        return GridView.builder(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            crossAxisSpacing: 14,
            mainAxisSpacing: 14,
            mainAxisExtent: 260,
          ),
          itemCount: bills.length,
          itemBuilder: (context, index) {
            final bill = bills[index];
            return _PendingPaymentBillCard(
              key: ValueKey('bill_${bill.billId}_${bill.billNo}'),
              bill: bill,
              isOpening: _openingBillId == bill.billId,
              onCollectPayment: () => _openPayment(bill),
            );
          },
        );
      },
    );
  }

  // ────────────────────────── Skeleton Loading ─────────────────────────────

  Widget _buildSkeletonView(BuildContext context) {
    return Shimmer(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          int crossAxisCount = 1;
          if (width >= 900) {
            crossAxisCount = 3;
          } else if (width >= 600) {
            crossAxisCount = 2;
          }

          if (crossAxisCount == 1) {
            return ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              itemCount: 5,
              separatorBuilder: (_, __) => const SizedBox(height: 12),
              itemBuilder: (context, index) => _buildCardSkeleton(),
            );
          }

          return GridView.builder(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              crossAxisSpacing: 14,
              mainAxisSpacing: 14,
              mainAxisExtent: 260,
            ),
            itemCount: 6,
            itemBuilder: (context, index) => _buildCardSkeleton(),
          );
        },
      ),
    );
  }

  Widget _buildCardSkeleton() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(15)),
              border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9))),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    ShimmerBone.pill(
                      width: 75,
                      height: 20,
                      color: AppColors.primary.withValues(alpha: 0.15),
                    ),
                    const ShimmerBone.pill(
                      width: 65,
                      height: 20,
                      color: Color(0xFFE2E8F0),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                Row(
                  children: [
                    const ShimmerBone.circular(size: 14),
                    const SizedBox(width: 6),
                    ShimmerBone.rectangular(
                      width: 140,
                      height: 14,
                      borderRadius: BorderRadius.circular(4),
                      color: AppColors.textPrimary.withValues(alpha: 0.2),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 3-Metric Horizontal Financial Breakdown Box Skeleton
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      ShimmerBone.rectangular(
                        width: 65,
                        height: 24,
                        borderRadius: BorderRadius.circular(4),
                        color: const Color(0xFFCBD5E1),
                      ),
                      ShimmerBone.rectangular(
                        width: 65,
                        height: 24,
                        borderRadius: BorderRadius.circular(4),
                        color: const Color(0xFFCBD5E1),
                      ),
                      ShimmerBone.rectangular(
                        width: 75,
                        height: 24,
                        borderRadius: BorderRadius.circular(4),
                        color: const Color(0xFFCBD5E1),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const ShimmerBone.pill(width: 60, height: 18),
                    ShimmerBone.rectangular(
                      width: 90,
                      height: 13,
                      borderRadius: BorderRadius.circular(4),
                      color: const Color(0xFFCBD5E1),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ShimmerBone.rectangular(
                  width: double.infinity,
                  height: 38,
                  borderRadius: BorderRadius.circular(8),
                  color: AppColors.primary.withValues(alpha: 0.2),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ────────────────────────── Empty & Error States ─────────────────────────

  Widget _buildEmptyState() {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: constraints.maxHeight,
            ),
            child: IntrinsicHeight(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 80),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 80,
                      height: 80,
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: 0.1),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.verified_rounded,
                        size: 40,
                        color: Color(0xFF10B981),
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'All Payments Settled',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'There are no pending or partially paid bills awaiting payment.\nPull down to check for updates.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w500,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildFilteredEmptyState() {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: constraints.maxHeight,
            ),
            child: IntrinsicHeight(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 60),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF59E0B).withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.search_off_rounded,
                        size: 36,
                        color: Color(0xFFD97706),
                      ),
                    ),
                    const SizedBox(height: 18),
                    const Text(
                      'No Matching Pending Bills',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _searchQuery.isNotEmpty
                          ? 'No pending bills match "$_searchQuery".'
                          : 'No pending bills found for the selected date filter.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w500,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Center(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(
                            color: AppColors.primary,
                            width: 1.2,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 10,
                          ),
                        ),
                        onPressed: _onClearFilters,
                        icon: const Icon(
                          Icons.refresh_rounded,
                          size: 16,
                          color: AppColors.primary,
                        ),
                        label: const Text(
                          'Reset Filters',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildErrorState(String error) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: constraints.maxHeight,
            ),
            child: IntrinsicHeight(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 80),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.cloud_off_rounded,
                      size: 50,
                      color: AppColors.error,
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Could not load pending bills',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      error,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 20),
                    ElevatedButton.icon(
                      onPressed: _loadBills,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Try Again'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

// ──────────────────────────────────────────────────────────────────────────────
// Card: Pending Payment Bill Card (Actionable with "COLLECT PAYMENT")
// ──────────────────────────────────────────────────────────────────────────────

class _PendingPaymentBillCard extends StatelessWidget {
  final PendingBill bill;
  final bool isOpening;
  final VoidCallback onCollectPayment;

  const _PendingPaymentBillCard({
    super.key,
    required this.bill,
    required this.isOpening,
    required this.onCollectPayment,
  });

  @override
  Widget build(BuildContext context) {
    final partial = bill.isPartiallyPaid;
    final toneColor =
        partial ? const Color(0xFFD97706) : const Color(0xFFDC2626);
    final toneBg =
        partial ? const Color(0xFFFEF3C7) : const Color(0xFFFEE2E2);
    final toneBorder =
        partial ? const Color(0xFFFDE68A) : const Color(0xFFFECACA);

    final displayBillNo =
        bill.billNo.isNotEmpty
            ? (bill.billNo.startsWith('BL') || bill.billNo.startsWith('#')
                ? bill.billNo
                : '#${bill.billNo}')
            : (bill.orderNo.isNotEmpty ? '#${bill.orderNo}' : '#BILL');

    final cleanOrderNo = bill.orderNo.isNotEmpty
        ? (bill.orderNo.startsWith('#') ? bill.orderNo : '#${bill.orderNo}')
        : '';

    final hasCustomer = bill.customerName.isNotEmpty &&
        bill.customerName.toLowerCase() != 'walk-in' &&
        bill.customerName.toLowerCase() != 'walk-in customer' &&
        bill.customerName.toLowerCase() != 'walk-in guest';
    final hasOrderNo =
        cleanOrderNo.isNotEmpty && cleanOrderNo != displayBillNo;

    return AppCard(
      padding: EdgeInsets.zero,
      color: Colors.white,
      borderRadius: AppRadius.lg,
      border: Border.all(
        color: partial
            ? const Color(0xFFF59E0B).withValues(alpha: 0.35)
            : AppColors.error.withValues(alpha: 0.55),
        width: 1.2,
      ),
      boxShadow: [
        BoxShadow(
          color: partial
              ? const Color(0xFFF59E0B).withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.04),
          blurRadius: 10,
          offset: const Offset(0, 3),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header: 2-Tier responsive layout
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(15)),
              border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9))),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Tier 1: Bill Number Badge (Left) + Status Pill (Right)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3.5,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: AppColors.primary.withValues(alpha: 0.2),
                          width: 0.8,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.receipt_rounded,
                            size: 12,
                            color: AppColors.primaryDark,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            displayBillNo,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primaryDark,
                              letterSpacing: 0.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: toneBg,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: toneBorder),
                      ),
                      child: Text(
                        bill.paymentStatus.isNotEmpty
                            ? bill.paymentStatus.toUpperCase()
                            : (partial ? 'PARTIALLY PAID' : 'NOT PAID'),
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: toneColor,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                // Tier 2: Customer info / Clean Order ID (Full width, soft-wrapped, NO "..."!)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (hasCustomer) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Icon(
                          Icons.person_outline_rounded,
                          size: 15,
                          color: AppColors.textSecondary.withValues(alpha: 0.85),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          bill.customerName,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                          softWrap: true,
                        ),
                      ),
                      if (hasOrderNo) ...[
                        const SizedBox(width: 6),
                        const Text(
                          '•',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Icon(
                            Icons.assignment_outlined,
                            size: 13,
                            color: AppColors.textSecondary.withValues(alpha: 0.85),
                          ),
                        ),
                        const SizedBox(width: 3.5),
                        Text(
                          cleanOrderNo,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF475569),
                          ),
                        ),
                      ],
                    ] else if (hasOrderNo) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Icon(
                          Icons.assignment_outlined,
                          size: 14,
                          color: AppColors.textSecondary.withValues(alpha: 0.85),
                        ),
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          cleanOrderNo,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                          softWrap: true,
                        ),
                      ),
                    ] else ...[
                      const Expanded(
                        child: Text(
                          'Walk-in Guest',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                            fontStyle: FontStyle.italic,
                          ),
                          softWrap: true,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),

          // Body: Financial Breakdown, Item count/Timestamp, and Action Button
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 3-Metric Horizontal Financial Breakdown Container
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    children: [
                      // Total Bill Amount
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'TOTAL BILL',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF64748B),
                                letterSpacing: 0.3,
                              ),
                            ),
                            const SizedBox(height: 2),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                bill.amount.toCurrency(),
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF1E293B),
                                  letterSpacing: -0.2,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 26,
                        margin: const EdgeInsets.symmetric(horizontal: 6),
                        color: const Color(0xFFE2E8F0),
                      ),
                      // Amount Paid
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            const Text(
                              'AMOUNT PAID',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF64748B),
                                letterSpacing: 0.3,
                              ),
                            ),
                            const SizedBox(height: 2),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.center,
                              child: Text(
                                bill.effectivePaidAmount.toCurrency(),
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  color: bill.effectivePaidAmount > 0
                                      ? const Color(0xFF059669)
                                      : const Color(0xFF64748B),
                                  letterSpacing: -0.2,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 26,
                        margin: const EdgeInsets.symmetric(horizontal: 6),
                        color: const Color(0xFFE2E8F0),
                      ),
                      // Amount Due / Outstanding Balance
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              'AMOUNT DUE',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                color: toneColor,
                                letterSpacing: 0.3,
                              ),
                            ),
                            const SizedBox(height: 2),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Text(
                                bill.effectiveDueAmount.toCurrency(),
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w900,
                                  color: toneColor,
                                  letterSpacing: -0.3,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),

                // Item count and Timestamp Row
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3.5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Text(
                        '${bill.itemCount} ${bill.itemCount == 1 ? 'item' : 'items'}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF475569),
                        ),
                      ),
                    ),
                    if (bill.billDate != null)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.calendar_today_rounded,
                            size: 11.5,
                            color: AppColors.textSecondary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            bill.hasTime
                                ? '${DateTimeFormatter.formatDate(bill.billDate!)} at ${DateTimeFormatter.formatTime(bill.billDate!)}'
                                : DateTimeFormatter.formatDate(bill.billDate!),
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
                const SizedBox(height: 12),

                // Action Button: COLLECT PAYMENT (Compact)
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      padding: const EdgeInsets.symmetric(
                        vertical: 8,
                        horizontal: 12,
                      ),
                      minimumSize: const Size.fromHeight(38),
                      visualDensity: VisualDensity.compact,
                      elevation: 0,
                    ),
                    onPressed: isOpening ? null : onCollectPayment,
                    icon:
                        isOpening
                            ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                            : const Icon(
                              Icons.payments_rounded,
                              size: 15,
                              color: Colors.white,
                            ),
                    label: Text(
                      isOpening ? 'OPENING...' : 'COLLECT PAYMENT',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                        letterSpacing: 0.3,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

