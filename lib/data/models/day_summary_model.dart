int _dsAsInt(dynamic value, [int fallback = 0]) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? fallback;
  return fallback;
}

double _dsAsDouble(dynamic value, [double fallback = 0.0]) {
  if (value is double) return value;
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value.trim()) ?? fallback;
  return fallback;
}

bool _dsAsBool(dynamic value, [bool fallback = false]) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    final v = value.trim().toLowerCase();
    if (v == 'true' || v == '1' || v == 'yes') return true;
    if (v == 'false' || v == '0' || v == 'no') return false;
  }
  return fallback;
}

String _dsAsString(dynamic value, [String fallback = '']) {
  if (value == null) return fallback;
  return value.toString();
}

String? _dsAsNullableString(dynamic value) {
  if (value == null) return null;
  final str = value.toString().trim();
  return str.isEmpty ? null : str;
}

class DaySummaryTotals {
  final int outletId;
  final String outletName;
  final String businessDate;
  final int billCount;
  final double grossAmount;
  final double discountAmount;
  final double taxAmount;
  final double netAmount;
  final double paidAmount;
  final double foodCost;
  final double foodCostPerc;
  final int openOrders;
  final bool isClosed;
  final String? closedBy;
  final String? closedByName;
  final String? closedAt;

  const DaySummaryTotals({
    required this.outletId,
    required this.outletName,
    required this.businessDate,
    required this.billCount,
    required this.grossAmount,
    required this.discountAmount,
    required this.taxAmount,
    required this.netAmount,
    required this.paidAmount,
    required this.foodCost,
    required this.foodCostPerc,
    required this.openOrders,
    required this.isClosed,
    this.closedBy,
    this.closedByName,
    this.closedAt,
  });

  factory DaySummaryTotals.fromJson(Map<String, dynamic> json) {
    return DaySummaryTotals(
      outletId: _dsAsInt(json['outletId']),
      outletName: _dsAsString(json['outletName']),
      businessDate: _dsAsString(json['businessDate']),
      billCount: _dsAsInt(json['billCount']),
      grossAmount: _dsAsDouble(json['grossAmount']),
      discountAmount: _dsAsDouble(json['discountAmount']),
      taxAmount: _dsAsDouble(json['taxAmount']),
      netAmount: _dsAsDouble(json['netAmount']),
      paidAmount: _dsAsDouble(json['paidAmount']),
      foodCost: _dsAsDouble(json['foodCost']),
      foodCostPerc: _dsAsDouble(json['foodCostPerc']),
      openOrders: _dsAsInt(json['openOrders']),
      isClosed: _dsAsBool(json['isClosed']),
      closedBy: _dsAsNullableString(json['closedBy']),
      closedByName: _dsAsNullableString(json['closedByName']),
      closedAt: _dsAsNullableString(json['closedAt']),
    );
  }
}

class DaySummaryPayment {
  final int modeId;
  final String modeName;
  final double amount;
  final int paymentCount;

  const DaySummaryPayment({
    required this.modeId,
    required this.modeName,
    required this.amount,
    required this.paymentCount,
  });

  factory DaySummaryPayment.fromJson(Map<String, dynamic> json) {
    final modeId = _dsAsInt(json['modeId']);
    final rawName = _dsAsString(json['modeName']).trim();
    final resolvedName =
        rawName.isNotEmpty
            ? rawName
            : switch (modeId) {
              1 => 'Cash',
              2 => 'Card',
              3 => 'UPI',
              > 0 => 'Mode #$modeId',
              _ => 'Payment',
            };
    return DaySummaryPayment(
      modeId: modeId,
      modeName: resolvedName,
      amount: _dsAsDouble(json['amount']),
      paymentCount: _dsAsInt(json['paymentCount']),
    );
  }
}

class DaySummarySale {
  final String lineType;
  final String itemId;
  final String itemName;
  final String? sizeName;
  final double quantity;
  final double amount;

  const DaySummarySale({
    required this.lineType,
    required this.itemId,
    required this.itemName,
    this.sizeName,
    required this.quantity,
    required this.amount,
  });

  bool get isAddOnLine {
    final lt = lineType.trim().toLowerCase();
    return lt == 'addon' || lt == 'choice';
  }

  factory DaySummarySale.fromJson(Map<String, dynamic> json) {
    return DaySummarySale(
      lineType: _dsAsString(json['lineType'], 'Item'),
      itemId: _dsAsString(json['itemId']),
      itemName: _dsAsString(json['itemName'], 'Item'),
      sizeName: _dsAsNullableString(json['sizeName']),
      quantity: _dsAsDouble(json['quantity']),
      amount: _dsAsDouble(json['amount']),
    );
  }
}

class DaySummaryStock {
  final String stockItemId;
  final String itemName;
  final String uom;
  final double qtyUsed;
  final double unitCost;
  final double cost;
  final double qtyLeft;

  const DaySummaryStock({
    required this.stockItemId,
    required this.itemName,
    required this.uom,
    required this.qtyUsed,
    required this.unitCost,
    required this.cost,
    required this.qtyLeft,
  });

  factory DaySummaryStock.fromJson(Map<String, dynamic> json) {
    return DaySummaryStock(
      stockItemId: _dsAsString(json['stockItemId']),
      itemName: _dsAsString(json['itemName'], 'Stock Item'),
      uom: _dsAsString(json['uom']),
      qtyUsed: _dsAsDouble(json['qtyUsed']),
      unitCost: _dsAsDouble(json['unitCost']),
      cost: _dsAsDouble(json['cost']),
      qtyLeft: _dsAsDouble(json['qtyLeft']),
    );
  }
}

class DaySummaryData {
  final DaySummaryTotals totals;
  final List<DaySummaryPayment> payments;
  final List<DaySummarySale> sales;
  final List<DaySummaryStock> stock;

  const DaySummaryData({
    required this.totals,
    required this.payments,
    required this.sales,
    required this.stock,
  });

  factory DaySummaryData.fromJson(Map<String, dynamic> json) {
    final totalsRaw = json['totals'];
    final Map<String, dynamic> totalsMap =
        totalsRaw is Map<String, dynamic>
            ? totalsRaw
            : (totalsRaw is Map
                ? Map<String, dynamic>.from(totalsRaw)
                : json);

    final rawPayments = json['payments'] as List? ?? const [];
    final rawSales = json['sales'] as List? ?? const [];
    final rawStock = json['stock'] as List? ?? const [];

    return DaySummaryData(
      totals: DaySummaryTotals.fromJson(totalsMap),
      payments:
          rawPayments
              .whereType<Map>()
              .map((e) => DaySummaryPayment.fromJson(Map<String, dynamic>.from(e)))
              .toList(),
      sales:
          rawSales
              .whereType<Map>()
              .map((e) => DaySummarySale.fromJson(Map<String, dynamic>.from(e)))
              .toList(),
      stock:
          rawStock
              .whereType<Map>()
              .map((e) => DaySummaryStock.fromJson(Map<String, dynamic>.from(e)))
              .toList(),
    );
  }
}

class DaySummaryResponse {
  final DaySummaryData? data;
  final String message;
  final bool isSuccess;
  final int statusCode;

  const DaySummaryResponse({
    required this.data,
    required this.message,
    required this.isSuccess,
    required this.statusCode,
  });

  factory DaySummaryResponse.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    DaySummaryData? parsedData;
    if (rawData is Map && rawData.isNotEmpty) {
      final map = Map<String, dynamic>.from(rawData);
      if (map.containsKey('totals') || map.containsKey('outletId')) {
        parsedData = DaySummaryData.fromJson(map);
      }
    }

    return DaySummaryResponse(
      data: parsedData,
      message: _dsAsString(json['message']),
      isSuccess: _dsAsBool(json['isSuccess']),
      statusCode: _dsAsInt(json['statusCode']),
    );
  }
}
