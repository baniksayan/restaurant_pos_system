import 'package:restaurant_pos_system/core/constants/currency_constants.dart';
import 'package:restaurant_pos_system/core/utils/date_time_formatter.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';

double _safeToDouble(dynamic v, [double defaultValue = 0.0]) {
  if (v == null) return defaultValue;
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim()) ?? defaultValue;
  return defaultValue;
}

double _firstPositiveDouble(Map<String, dynamic> json, List<String> keys) {
  for (final k in keys) {
    final val = _safeToDouble(json[k]);
    if (val > 0.004) return val;
  }
  return 0.0;
}

Map<String, dynamic> _extractJsonMap(dynamic raw) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) return Map<String, dynamic>.from(raw);
  if (raw is List && raw.isNotEmpty && raw.first is Map) {
    return Map<String, dynamic>.from(raw.first as Map);
  }
  return <String, dynamic>{};
}

List<Map<String, dynamic>> _extractJsonList(dynamic raw) {
  if (raw is List) {
    return raw
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }
  return const <Map<String, dynamic>>[];
}

class BillDetailsResponse {
  final BillDetailsData? data;
  final String message;
  final bool isSuccess;
  final int statusCode;

  BillDetailsResponse({
    this.data,
    required this.message,
    required this.isSuccess,
    required this.statusCode,
  });

  factory BillDetailsResponse.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    BillDetailsData? parsed;
    if (rawData is Map && rawData.isNotEmpty) {
      parsed = BillDetailsData.fromJson(Map<String, dynamic>.from(rawData));
    }
    return BillDetailsResponse(
      data: parsed,
      message: (json['message'] ?? '').toString(),
      isSuccess: json['isSuccess'] == true,
      statusCode: (json['statusCode'] is num)
          ? (json['statusCode'] as num).toInt()
          : 0,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'data': data?.toJson(),
      'message': message,
      'isSuccess': isSuccess,
      'statusCode': statusCode,
    };
  }
}

class BillDetailsData {
  final CompanyDetails companyDt;
  final BillHeadDetails billHeadDt;
  final List<OrderChannelDetails> orderChanelDt;
  final List<TaxInfo> taxInf;
  final List<BillOrderDetails> billOrderDt;
  final List<PaymentDetail> paymentDetail;

  BillDetailsData({
    required this.companyDt,
    required this.billHeadDt,
    required this.orderChanelDt,
    required this.taxInf,
    required this.billOrderDt,
    required this.paymentDetail,
  });

  /// Total computed from item lines when bill header amounts are 0/missing.
  double get itemsTotalAmount {
    return billOrderDt.fold(0.0, (sum, o) {
      final line = o.totalItemPrice > 0 ? o.totalItemPrice : (o.itemPrice * o.orderQty);
      return sum + line;
    });
  }

  /// Best available pre-tax subtotal from header, falling back to item lines.
  double get effectiveSubtotalAmount {
    if (billHeadDt.amountAfterDisc > 0.004) return billHeadDt.amountAfterDisc;
    if (billHeadDt.billAmountExclTax > 0.004) return billHeadDt.billAmountExclTax;
    return itemsTotalAmount;
  }

  /// Total amount collected across all payments recorded for this bill
  double get totalPaidAmount {
    final rowsTotal = paymentDetail.fold(0.0, (sum, p) => sum + p.paymentAmount);
    if (rowsTotal > 0.004) return rowsTotal;
    if (billHeadDt.paidAmount > 0.004) return billHeadDt.paidAmount;
    return 0.0;
  }

  /// Whether this bill is fully settled based on recorded payment rows
  bool get isPaidInFull {
    final payable = billHeadDt.effectivePayableAmount;
    return CurrencyConstants.isAmountSettled(
      total: payable,
      paid: totalPaidAmount,
    );
  }

  factory BillDetailsData.fromJson(Map<String, dynamic> json) {
    return BillDetailsData(
      companyDt: CompanyDetails.fromJson(_extractJsonMap(json['companyDt'])),
      billHeadDt: BillHeadDetails.fromJson(_extractJsonMap(json['billHeadDt'])),
      orderChanelDt: _extractJsonList(json['orderChanelDt'])
          .map(OrderChannelDetails.fromJson)
          .toList(),
      taxInf: _extractJsonList(json['taxInf']).map(TaxInfo.fromJson).toList(),
      billOrderDt: _extractJsonList(json['billOrderDt'])
          .map(BillOrderDetails.fromJson)
          .toList(),
      paymentDetail: _extractJsonList(
        json['paymentDetail'] ?? json['paymentDetails'] ?? json['payments'],
      ).map(PaymentDetail.fromJson).toList(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'companyDt': companyDt.toJson(),
      'billHeadDt': billHeadDt.toJson(),
      'orderChanelDt': orderChanelDt.map((item) => item.toJson()).toList(),
      'taxInf': taxInf.map((item) => item.toJson()).toList(),
      'billOrderDt': billOrderDt.map((item) => item.toJson()).toList(),
      'paymentDetail': paymentDetail.map((item) => item.toJson()).toList(),
    };
  }
}

class CompanyDetails {
  final String companyName;
  final String companyAddress;
  final String? companyPinNo;
  final String? gstNo;
  final String? contactNo;
  final String? fssaiNo;

  CompanyDetails({
    required this.companyName,
    required this.companyAddress,
    this.companyPinNo,
    this.gstNo,
    this.contactNo,
    this.fssaiNo,
  });

  factory CompanyDetails.fromJson(Map<String, dynamic> json) {
    return CompanyDetails(
      companyName: json['companyName'] ?? '',
      companyAddress: json['companyAddress'] ?? '',
      companyPinNo: json['companyPinNo'],
      gstNo: json['gstNo'] ?? json['gSTNo'],
      contactNo: json['contactNo'],
      fssaiNo:
          json['fssaiNo'] ??
          json['fSSAINo'] ??
          json['fssaiNumber'] ??
          json['fssai'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'companyName': companyName,
      'companyAddress': companyAddress,
      'companyPinNo': companyPinNo,
      'gstNo': gstNo,
      'contactNo': contactNo,
      'fssaiNo': fssaiNo,
    };
  }
}

class BillHeadDetails {
  final String billNo;
  final String billDate;
  final String billCreatedBy;
  final double discountPerc;
  final double discountAmnt;
  final double specDisPer;
  final double specDisAmt;
  final double amountAfterDisc;
  final double billAmountExclTax;
  final double billAmountInclTax; // This is the main amount we'll use
  final String customerName;
  final String custMobNo;
  final double returnToCustomer;
  final String outletAddress;
  final double paidAmount;
  final double balanceAmount;

  BillHeadDetails({
    required this.billNo,
    required this.billDate,
    required this.billCreatedBy,
    required this.discountPerc,
    required this.discountAmnt,
    required this.specDisPer,
    required this.specDisAmt,
    required this.amountAfterDisc,
    required this.billAmountExclTax,
    required this.billAmountInclTax,
    required this.customerName,
    required this.custMobNo,
    required this.returnToCustomer,
    required this.outletAddress,
    this.paidAmount = 0.0,
    this.balanceAmount = 0.0,
  });

  DateTime? get parsedBillDate => DateTimeFormatter.parseDateTime(billDate);

  /// Resolves the best available bill timestamp with real clock time.
  ///
  /// The backend's `Order/getBillDetailByBillId` commonly returns a date-only
  /// `billDate` string (e.g. `"30/11/2026"`), which parses as `00:00:00`
  /// (`12:00 AM`). When the server timestamp carries no real clock time, we
  /// recover it from Hive's saved billing timestamp or caller [fallback].
  DateTime resolveEffectiveBillDate({
    String? billId,
    String? orderNo,
    DateTime? fallback,
  }) {
    final parsed = parsedBillDate;
    if (DateTimeFormatter.hasTime(parsed)) {
      return parsed!;
    }

    DateTime? matchedHiveTime;
    for (final key in [billId, billNo, orderNo]) {
      if (key != null && key.trim().isNotEmpty) {
        final stored = HiveService.getBillTimestamp(key.trim());
        if (DateTimeFormatter.hasTime(stored)) {
          matchedHiveTime = stored;
          break;
        }
      }
    }

    if (matchedHiveTime != null) {
      if (parsed == null ||
          (matchedHiveTime.year == parsed.year &&
              matchedHiveTime.month == parsed.month &&
              matchedHiveTime.day == parsed.day)) {
        return matchedHiveTime;
      }
      return DateTime(
        parsed.year,
        parsed.month,
        parsed.day,
        matchedHiveTime.hour,
        matchedHiveTime.minute,
        matchedHiveTime.second,
      );
    }

    if (DateTimeFormatter.hasTime(fallback)) {
      if (parsed == null ||
          (fallback!.year == parsed.year &&
              fallback.month == parsed.month &&
              fallback.day == parsed.day)) {
        return fallback!;
      }
    }

    return parsed ?? fallback ?? DateTime.now();
  }

  /// Effective payable bill amount, checking billAmountInclTax first,
  /// falling back to billAmountExclTax or amountAfterDisc if tax is 0 or uncalculated.
  double get effectivePayableAmount {
    if (billAmountInclTax > 0.004) return billAmountInclTax;
    if (billAmountExclTax > 0.004) return billAmountExclTax;
    if (amountAfterDisc > 0.004) return amountAfterDisc;
    return 0.0;
  }

  static String _resolveCompleteBillNo(Map<String, dynamic> json) {
    final candidates = [
      json['generatedBillNo'],
      json['generatedBillNumber'],
      json['formattedBillNo'],
      json['billNumber'],
      json['billNo'],
    ]
        .map((v) => v == null ? '' : v.toString().trim())
        .where((s) => s.isNotEmpty && s.toLowerCase() != 'null')
        .toList();

    if (candidates.isEmpty) return '';
    // Prefer a complete formatted bill number (e.g. "BL/UR/26-27/00008")
    // over a bare numeric sequence like "8".
    for (final c in candidates) {
      if (c.contains('/') || RegExp(r'[a-zA-Z]').hasMatch(c)) {
        return c;
      }
    }
    return candidates.first;
  }

  factory BillHeadDetails.fromJson(Map<String, dynamic> json) {
    final afterDisc = _firstPositiveDouble(json, ['amountAfterDisc', 'subTotal', 'subtotal']);
    final exclTax = _firstPositiveDouble(json, ['billAmountExclTax', 'exclTaxAmount']);
    final inclTax = _firstPositiveDouble(
      json,
      ['billAmountInclTax', 'grandTotal', 'netAmount', 'billAmount', 'totalAmount'],
    );
    return BillHeadDetails(
      billNo: _resolveCompleteBillNo(json),
      billDate: (json['billDateTime'] ?? json['billDate'] ?? json['createdOn'] ?? '').toString(),
      billCreatedBy: (json['billCreatedBy'] ?? '').toString(),
      discountPerc: _safeToDouble(json['discountPerc']),
      discountAmnt: _safeToDouble(json['discountAmnt']),
      specDisPer: _safeToDouble(json['specDisPer']),
      specDisAmt: _safeToDouble(json['specDisAmt']),
      amountAfterDisc: afterDisc > 0.004 ? afterDisc : exclTax,
      billAmountExclTax: exclTax > 0.004 ? exclTax : afterDisc,
      billAmountInclTax: inclTax,
      customerName: DateTimeFormatter.resolveCustomerName(json),
      custMobNo: (json['custMobNo'] ?? '').toString(),
      returnToCustomer: _safeToDouble(json['returnToCustomer']),
      outletAddress: (json['outletAddress'] ?? '').toString(),
      paidAmount: _firstPositiveDouble(json, [
        'paidAmount',
        'amountPaid',
        'totalPaid',
        'paidAmt',
        'collectedAmount',
      ]),
      balanceAmount: _firstPositiveDouble(json, [
        'balanceAmount',
        'balAmount',
        'dueAmount',
        'pendingAmount',
        'remainingAmount',
      ]),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'billNo': billNo,
      'billDate': billDate,
      'billCreatedBy': billCreatedBy,
      'discountPerc': discountPerc,
      'discountAmnt': discountAmnt,
      'specDisPer': specDisPer,
      'specDisAmt': specDisAmt,
      'amountAfterDisc': amountAfterDisc,
      'billAmountExclTax': billAmountExclTax,
      'billAmountInclTax': billAmountInclTax,
      'customerName': customerName,
      'custMobNo': custMobNo,
      'returnToCustomer': returnToCustomer,
      'outletAddress': outletAddress,
    };
  }
}

class OrderChannelDetails {
  final String channelType;
  final String channelName;

  OrderChannelDetails({required this.channelType, required this.channelName});

  factory OrderChannelDetails.fromJson(Map<String, dynamic> json) {
    return OrderChannelDetails(
      channelType: json['channelType'] ?? '',
      channelName: json['channelName'] ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {'channelType': channelType, 'channelName': channelName};
  }
}

class TaxInfo {
  final String componentName;
  final double taxPercentage;

  TaxInfo({required this.componentName, required this.taxPercentage});

  factory TaxInfo.fromJson(Map<String, dynamic> json) {
    return TaxInfo(
      componentName: (json['componentName'] ?? json['name'] ?? '').toString(),
      taxPercentage: _safeToDouble(json['taxPercentage'] ?? json['percentage'] ?? json['taxRate']),
    );
  }

  Map<String, dynamic> toJson() {
    return {'componentName': componentName, 'taxPercentage': taxPercentage};
  }
}

class BillOrderDetails {
  final String orderId;
  final String orderNo;
  final String orderDate;
  final String waiterName;
  final String itemName;
  final double orderQty;
  final String uom;
  final double itemPrice;
  final double totalItemPrice;
  final String? orderDetailId;
  final String? parentOrderDetailId;
  final String? lineType;
  final String? sizeName;

  bool get isAddOnLine {
    final lt = (lineType ?? '').trim().toLowerCase();
    return lt == 'addon' ||
        lt == 'choice' ||
        (parentOrderDetailId != null &&
            parentOrderDetailId!.trim().isNotEmpty);
  }

  double get effectiveUnitPrice {
    if (itemPrice > 0.004) return itemPrice;
    final qty = orderQty > 0 ? orderQty : 1.0;
    return totalItemPrice > 0.004 ? totalItemPrice / qty : 0.0;
  }

  BillOrderDetails({
    required this.orderId,
    required this.orderNo,
    required this.orderDate,
    required this.waiterName,
    required this.itemName,
    required this.orderQty,
    required this.uom,
    required this.itemPrice,
    required this.totalItemPrice,
    this.orderDetailId,
    this.parentOrderDetailId,
    this.lineType,
    this.sizeName,
  });

  factory BillOrderDetails.fromJson(Map<String, dynamic> json) {
    final qty = _safeToDouble(
      json['orderQty'] ?? json['productQty'] ?? json['quantity'] ?? json['qty'],
      1.0,
    );
    var price = _safeToDouble(
      json['itemPrice'] ?? json['price'] ?? json['rate'],
      0.0,
    );
    final totPrice = _safeToDouble(
      json['totalItemPrice'] ?? json['totPrice'] ?? json['totalPrice'],
      0.0,
    );
    if (price <= 0.004 && totPrice > 0.004 && qty > 0) {
      price = totPrice / qty;
    }

    return BillOrderDetails(
      orderId: (json['orderId'] ?? json['orderHeadId'] ?? '').toString(),
      orderNo: (json['orderNo'] ?? json['orderNumber'] ?? json['generatedOrderNo'] ?? '').toString(),
      orderDate: (json['orderDate'] ?? json['createdOn'] ?? '').toString(),
      waiterName: (json['waiterName'] ?? json['waiter'] ?? '').toString(),
      itemName: (json['itemName'] ?? json['productName'] ?? json['name'] ?? 'Item').toString(),
      orderQty: qty,
      uom: (json['uom'] ?? json['unit'] ?? '').toString(),
      itemPrice: price,
      totalItemPrice: totPrice > 0 ? totPrice : (qty * price),
      orderDetailId: json['orderDetailId']?.toString(),
      parentOrderDetailId: json['parentOrderDetailId']?.toString(),
      lineType: json['lineType']?.toString(),
      sizeName: json['sizeName']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'orderId': orderId,
      'orderNo': orderNo,
      'orderDate': orderDate,
      'waiterName': waiterName,
      'itemName': itemName,
      'orderQty': orderQty,
      'uom': uom,
      'itemPrice': itemPrice,
      'totalItemPrice': totalItemPrice,
      if (orderDetailId != null) 'orderDetailId': orderDetailId,
      if (parentOrderDetailId != null)
        'parentOrderDetailId': parentOrderDetailId,
      if (lineType != null) 'lineType': lineType,
      if (sizeName != null) 'sizeName': sizeName,
    };
  }
}

/// One payment row against this bill — SP_GetBillDetailByBillId's own
/// `paymentDetail` resultset (mode name + amount + change), not to be
/// confused with `bill_generation_models.dart`'s PaymentDetail, which is
/// the *request* shape SavePayment/createBill take.
class PaymentDetail {
  final String paymentMode;
  final double paymentAmount;
  final double returnAmt;
  final String refId;

  PaymentDetail({
    this.paymentMode = '',
    this.paymentAmount = 0,
    this.returnAmt = 0,
    this.refId = '',
  });

  factory PaymentDetail.fromJson(Map<String, dynamic> json) {
    String rawMode =
        (json['paymentMode'] ??
                json['modeName'] ??
                json['paymentMethod'] ??
                json['paymentModeName'] ??
                json['payMode'] ??
                json['mode'] ??
                '')
            .toString()
            .trim();
    if (rawMode.isEmpty || rawMode.toLowerCase() == 'null') {
      final modeId = json['paymentModeId'] ?? json['modeId'];
      if (modeId != null) {
        rawMode = switch (modeId.toString().trim()) {
          '1' => 'Cash',
          '2' => 'Card',
          '3' => 'UPI',
          _ => '',
        };
      }
    }
    final rawRef =
        (json['refId'] ?? json['referenceId'] ?? json['transactionId'] ?? '')
            .toString()
            .trim();
    return PaymentDetail(
      paymentMode: rawMode,
      paymentAmount: _safeToDouble(
        json['paymentAmount'] ??
            json['paymentAmt'] ??
            json['paidAmount'] ??
            json['paidAmt'] ??
            json['amount'] ??
            json['amt'],
      ),
      returnAmt: _safeToDouble(json['returnAmt'] ?? json['change'] ?? json['returnAmount']),
      refId: rawRef.toLowerCase() == 'null' ? '' : rawRef,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'paymentMode': paymentMode,
      'paymentAmount': paymentAmount,
      'returnAmt': returnAmt,
      if (refId.isNotEmpty) 'refId': refId,
    };
  }
}
