import 'package:restaurant_pos_system/core/constants/currency_constants.dart';
import 'package:restaurant_pos_system/core/utils/date_time_formatter.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';

/// A bill that has been generated but not yet fully settled.
///
/// Backed by Order/GetBillForReprint, which returns every bill in a date
/// range along with its payment state. A bill can sit unpaid indefinitely —
/// billing deliberately allows "bill now, pay later" — so these need a home
/// of their own rather than being reachable only from the table that produced
/// them.
class PendingBill {
  final String billId;
  final String billNo;
  final String orderNo;
  final String customerName;
  final double amount;
  final double paidAmount;
  final double balanceAmount;
  final int itemCount;

  /// 0 = not paid, 1 = partially paid, 2 = fully paid.
  final int isPaid;

  /// Server-rendered label: "Not Paid" / "Partially Paid" / "Paid".
  final String paymentStatus;

  final DateTime? billDate;

  const PendingBill({
    required this.billId,
    required this.billNo,
    required this.orderNo,
    required this.customerName,
    required this.amount,
    this.paidAmount = 0,
    this.balanceAmount = 0,
    required this.itemCount,
    required this.isPaid,
    required this.paymentStatus,
    this.billDate,
  });

  /// Alias for amount
  double get totalAmount => amount;

  /// Anything not fully settled still needs collecting.
  bool get isOutstanding => !isFullyPaid && effectiveDueAmount > 0.004;

  bool get isPartiallyPaid =>
      !isFullyPaid &&
      (isPaid == 1 ||
          paymentStatus.trim().toLowerCase().contains('partial') ||
          (effectivePaidAmount > 0.004 && effectiveDueAmount > 0.004));

  bool get isFullyPaid {
    final status = paymentStatus.trim().toLowerCase();
    return isPaid == 2 ||
        status == 'paid' ||
        status == 'settled' ||
        status == 'completed' ||
        CurrencyConstants.isAmountSettled(
          total: amount,
          paid: effectivePaidAmount,
        );
  }

  bool get isPaidOrPartiallyPaid => isFullyPaid || isPartiallyPaid;

  bool get isUnpaid => !isFullyPaid && !isPartiallyPaid;

  /// The actual outstanding due balance that the customer still needs to pay.
  double get effectiveDueAmount {
    if (isPaid == 2 || isFullyPaid) return 0.0;
    if (balanceAmount > 0) return balanceAmount;
    if (isPaid == 0) return amount;
    final diff = amount - paidAmount;
    return diff > 0 ? diff : 0.0;
  }

  /// The amount that has already been collected/paid.
  double get effectivePaidAmount {
    if (isPaid == 2) return amount;
    if (paidAmount > 0) return paidAmount;
    if (isPaid == 0) return 0.0;
    if (balanceAmount > 0 && amount >= balanceAmount) {
      return amount - balanceAmount;
    }
    return 0.0;
  }

  PendingBill copyWith({
    String? billId,
    String? billNo,
    String? orderNo,
    String? customerName,
    double? amount,
    double? paidAmount,
    double? balanceAmount,
    int? itemCount,
    int? isPaid,
    String? paymentStatus,
    DateTime? billDate,
  }) {
    return PendingBill(
      billId: billId ?? this.billId,
      billNo: billNo ?? this.billNo,
      orderNo: orderNo ?? this.orderNo,
      customerName: customerName ?? this.customerName,
      amount: amount ?? this.amount,
      paidAmount: paidAmount ?? this.paidAmount,
      balanceAmount: balanceAmount ?? this.balanceAmount,
      itemCount: itemCount ?? this.itemCount,
      isPaid: isPaid ?? this.isPaid,
      paymentStatus: paymentStatus ?? this.paymentStatus,
      billDate: billDate ?? this.billDate,
    );
  }

  /// True only when the timestamp has non-zero hour/minute/second (real time),
  /// preventing display of midnight default '0:00'.
  bool get hasTime =>
      billDate != null &&
      (billDate!.hour != 0 || billDate!.minute != 0 || billDate!.second != 0);

  factory PendingBill.fromJson(Map<String, dynamic> json) {
    double toDouble(dynamic v) {
      if (v is num) return v.toDouble();
      if (v is String) return double.tryParse(v) ?? 0;
      return 0;
    }

    double parseAmount() {
      for (final key in [
        'billAmountInclTax',
        'billAmount',
        'totalAmount',
        'netAmount',
        'amountAfterDisc',
        'billAmountExclTax',
        'orderAmount',
        'amount',
        'grossAmount',
        'grandTotal',
        'totPrice',
        'totalPrice',
      ]) {
        final val = toDouble(json[key]);
        if (val > 0) return val;
      }
      final incl = toDouble(json['billAmountInclTax']);
      if (incl > 0) return incl;
      final excl = toDouble(json['billAmountExclTax']);
      if (excl > 0) return excl;
      final disc = toDouble(json['amountAfterDisc']);
      if (disc > 0) return disc;
      return 0.0;
    }

    double parsePaid() {
      for (final key in [
        'paidAmount',
        'amountPaid',
        'totalPaid',
        'paidAmt',
        'collectedAmount',
        'advanceAmount',
      ]) {
        final val = toDouble(json[key]);
        if (val > 0) return val;
      }
      return 0.0;
    }

    double parseBalance() {
      for (final key in [
        'balanceAmount',
        'balAmount',
        'balance',
        'dueAmount',
        'pendingAmount',
        'remainingAmount',
      ]) {
        final val = toDouble(json[key]);
        if (val > 0) return val;
      }
      return 0.0;
    }

    int isPaidVal = 0;
    final rawStatus =
        (json['paymentStatus'] ?? '').toString().trim().toLowerCase();

    if (rawStatus == 'paid' ||
        rawStatus == 'settled' ||
        rawStatus == 'completed') {
      isPaidVal = 2;
    } else if (rawStatus.contains('partial')) {
      isPaidVal = 1;
    } else if (rawStatus == 'not paid' ||
        rawStatus == 'unpaid' ||
        rawStatus == 'pending') {
      isPaidVal = 0;
    } else if (json['isPaid'] is bool) {
      isPaidVal = (json['isPaid'] == true) ? 2 : 0;
    } else if (json['isPaid'] is num) {
      final numVal = (json['isPaid'] as num).toInt();
      isPaidVal = (numVal == 1 && rawStatus != 'paid' && rawStatus != 'settled')
          ? 1
          : (numVal >= 2 ? 2 : numVal);
    } else if (json['isPaid'] != null) {
      final str = json['isPaid'].toString().trim().toLowerCase();
      if (str == 'true' || str == 'paid' || str == 'settled' || str == '2') {
        isPaidVal = 2;
      } else if (str == 'partially paid' || str == 'partial' || str == '1') {
        isPaidVal = 1;
      } else {
        isPaidVal = 0;
      }
    }

    final totalAmount = parseAmount();
    double effectivePaid = parsePaid();
    double effectiveBalance = parseBalance();

    if (effectivePaid == 0 &&
        effectiveBalance > 0 &&
        totalAmount >= effectiveBalance) {
      effectivePaid = totalAmount - effectiveBalance;
    } else if (effectiveBalance == 0 &&
        effectivePaid > 0 &&
        totalAmount >= effectivePaid) {
      effectiveBalance = totalAmount - effectivePaid;
    } else if (isPaidVal == 2) {
      effectivePaid = totalAmount;
      effectiveBalance = 0;
    } else if (isPaidVal == 0 && effectiveBalance <= 0) {
      effectivePaid = 0;
      effectiveBalance = totalAmount;
    }

    // Unify status and balance calculations without erasing server-reported Partially Paid status
    if (CurrencyConstants.isAmountSettled(
      total: totalAmount,
      paid: effectivePaid,
    )) {
      isPaidVal = 2;
      effectiveBalance = 0.0;
    } else if (effectivePaid > 0.004 && effectiveBalance > 0.004) {
      isPaidVal = 1;
    } else if (effectivePaid <= 0.004 && isPaidVal == 0) {
      isPaidVal = 0;
      effectiveBalance = totalAmount;
    } else if (isPaidVal == 1 && effectiveBalance <= 0 && totalAmount > 0) {
      effectiveBalance = totalAmount - effectivePaid;
    }

    final billId = (json['billId'] ?? '').toString();
    final billNo = (json['billNo'] ?? '').toString();
    final orderNo = (json['orderNo'] ??
            json['orderNumber'] ??
            json['orderId'] ??
            '')
        .toString();

    DateTime? firstParsedDate;
    DateTime? parsedDateWithTime;
    for (final rawCandidate in [
      json['paidDate'],
      json['billDateTime'],
      json['billDate'],
      json['createdOn'],
      json['billCreatedOn'],
      json['paymentDate'],
      json['createdDate'],
      json['createdAt'],
      json['orderDate'],
    ]) {
      final candidate = DateTimeFormatter.parseDateTime(rawCandidate);
      if (candidate == null) continue;
      firstParsedDate ??= candidate;
      if (DateTimeFormatter.hasTime(candidate)) {
        parsedDateWithTime = candidate;
        break;
      }
    }
    DateTime? parsedDate = parsedDateWithTime ?? firstParsedDate;

    // If API returned midnight 00:00:00 or null, check Hive for dynamic first bill timing
    final hasRealTime = parsedDate != null &&
        (parsedDate.hour != 0 ||
            parsedDate.minute != 0 ||
            parsedDate.second != 0);

    if (!hasRealTime) {
      final hiveTime = HiveService.getBillTimestamp(billId) ??
          HiveService.getBillTimestamp(billNo) ??
          HiveService.getBillTimestamp(orderNo);
      if (hiveTime != null) {
        parsedDate = hiveTime;
      }
    }

    var resolvedCustomer = DateTimeFormatter.resolveCustomerName(json);
    if (resolvedCustomer.isEmpty ||
        resolvedCustomer.toLowerCase() == 'walk-in' ||
        resolvedCustomer.toLowerCase() == 'walk-in customer' ||
        !resolvedCustomer.contains(' ')) {
      final hiveName = HiveService.getCustomerName(billId) ??
          (billNo.isNotEmpty ? HiveService.getCustomerName(billNo) : null) ??
          (orderNo.isNotEmpty ? HiveService.getCustomerName(orderNo) : null);
      if (hiveName != null && hiveName.trim().isNotEmpty) {
        resolvedCustomer = hiveName.trim();
      }
    }

    return PendingBill(
      billId: billId,
      billNo: billNo,
      orderNo: orderNo,
      customerName: resolvedCustomer,
      amount: totalAmount,
      paidAmount: effectivePaid,
      balanceAmount: effectiveBalance,
      itemCount: (json['itemCount'] is num) ? json['itemCount'] as int : 0,
      isPaid: isPaidVal,
      paymentStatus: (json['paymentStatus'] ?? '').toString(),
      billDate: parsedDate,
    );
  }
}
