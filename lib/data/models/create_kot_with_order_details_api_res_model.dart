class CreateKotWithOrderDetailsApiResModel {
  Data? data;
  String? message;
  bool? isSuccess;
  int? statusCode;

  CreateKotWithOrderDetailsApiResModel({
    this.data,
    this.message,
    this.isSuccess,
    this.statusCode,
  });

  CreateKotWithOrderDetailsApiResModel.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    data =
        rawData is Map
            ? Data.fromJson(Map<String, dynamic>.from(rawData))
            : null;
    message = json['message']?.toString();
    isSuccess = json['isSuccess'] is bool ? json['isSuccess'] as bool : null;
    statusCode = (json['statusCode'] as num?)?.toInt();
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    if (this.data != null) {
      data['data'] = this.data!.toJson();
    }
    data['message'] = message;
    data['isSuccess'] = isSuccess;
    data['statusCode'] = statusCode;
    return data;
  }
}

class SavedOrderLinesSummary {
  final List<SavedOrderLine> lines;
  final SavedOrderTotals? totals;

  const SavedOrderLinesSummary({
    this.lines = const [],
    this.totals,
  });

  factory SavedOrderLinesSummary.fromJson(Map<String, dynamic> json) {
    final rawLines = json['lines'] as List? ?? const [];
    final parsedLines = rawLines
        .whereType<Map>()
        .map((e) => SavedOrderLine.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final rawTotals = json['totals'];
    return SavedOrderLinesSummary(
      lines: parsedLines,
      totals:
          rawTotals is Map
              ? SavedOrderTotals.fromJson(
                Map<String, dynamic>.from(rawTotals),
              )
              : null,
    );
  }
}

class SavedOrderLine {
  final String? orderDetailId;
  final String? parentOrderDetailId;
  final String? lineType;
  final String? itemId;
  final String? itemName;
  final String? sizeName;
  final num? itemQty;
  final num? itemPriceExclTax;
  final num? discountPerc;
  final num? itemPriceInclTax;
  final num? finalPrice;
  final String? comment;

  const SavedOrderLine({
    this.orderDetailId,
    this.parentOrderDetailId,
    this.lineType,
    this.itemId,
    this.itemName,
    this.sizeName,
    this.itemQty,
    this.itemPriceExclTax,
    this.discountPerc,
    this.itemPriceInclTax,
    this.finalPrice,
    this.comment,
  });

  factory SavedOrderLine.fromJson(Map<String, dynamic> json) {
    return SavedOrderLine(
      orderDetailId: json['orderDetailId']?.toString(),
      parentOrderDetailId: json['parentOrderDetailId']?.toString(),
      lineType: json['lineType']?.toString(),
      itemId: json['itemId']?.toString(),
      itemName: json['itemName']?.toString(),
      sizeName: json['sizeName']?.toString(),
      itemQty: json['itemQty'] as num?,
      itemPriceExclTax: json['itemPriceExclTax'] as num?,
      discountPerc: json['discountPerc'] as num?,
      itemPriceInclTax: json['itemPriceInclTax'] as num?,
      finalPrice: json['finalPrice'] as num?,
      comment: json['comment']?.toString(),
    );
  }
}

class SavedOrderTotals {
  final num orderTotalExclTax;
  final num orderTotalInclTax;
  final num totalDiscountAmnt;

  const SavedOrderTotals({
    this.orderTotalExclTax = 0,
    this.orderTotalInclTax = 0,
    this.totalDiscountAmnt = 0,
  });

  factory SavedOrderTotals.fromJson(Map<String, dynamic> json) {
    return SavedOrderTotals(
      orderTotalExclTax: (json['orderTotalExclTax'] as num?) ?? 0,
      orderTotalInclTax: (json['orderTotalInclTax'] as num?) ?? 0,
      totalDiscountAmnt: (json['totalDiscountAmnt'] as num?) ?? 0,
    );
  }
}

class Data {
  String? response;
  int? kotStatus;
  String? kotHeadId;
  KotDetail? kotDetail;
  SavedOrderLinesSummary? saved;

  Data({
    this.response,
    this.kotStatus,
    this.kotHeadId,
    this.kotDetail,
    this.saved,
  });

  Data.fromJson(Map<String, dynamic> json) {
    if (json['saved'] is Map) {
      saved = SavedOrderLinesSummary.fromJson(
        Map<String, dynamic>.from(json['saved'] as Map),
      );
    } else if (json['lines'] is List) {
      // Response from Order/SaveOrderLines
      saved = SavedOrderLinesSummary.fromJson(json);
    }

    // Order/CreateKotWithOrderLines nests KOT metadata inside `data.kot`,
    // whereas legacy responses placed them directly on `data`.
    final Map<String, dynamic> kotSource =
        json['kot'] is Map
            ? Map<String, dynamic>.from(json['kot'] as Map)
            : json;

    response = kotSource['response']?.toString();
    kotStatus = (kotSource['kotStatus'] as num?)?.toInt();
    kotHeadId = kotSource['kotHeadId']?.toString();
    kotDetail =
        kotSource['kotDetail'] is Map
            ? KotDetail.fromJson(
              Map<String, dynamic>.from(kotSource['kotDetail'] as Map),
            )
            : null;
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['response'] = response;
    data['kotStatus'] = kotStatus;
    data['kotHeadId'] = kotHeadId;
    if (kotDetail != null) {
      data['kotDetail'] = kotDetail!.toJson();
    }
    return data;
  }
}

class KotDetail {
  String? kotNo;
  String? kotDateTime;
  String? customerName;
  String? customerPhoneNo;
  String? waiterName;
  String? channelName;
  String? orderId;
  String? orderNo;
  String? kotDateTimeLocal;
  String? kotNote;
  String? orderIdentifier;
  List<ItemList>? itemList;

  KotDetail({
    this.kotNo,
    this.kotDateTime,
    this.customerName,
    this.customerPhoneNo,
    this.waiterName,
    this.channelName,
    this.orderId,
    this.orderNo,
    this.kotDateTimeLocal,
    this.kotNote,
    this.orderIdentifier,
    this.itemList,
  });

  KotDetail.fromJson(Map<String, dynamic> json) {
    kotNo = json['kotNo']?.toString();
    kotDateTime = json['kotDateTime']?.toString();
    customerName = json['customerName']?.toString();
    customerPhoneNo = json['customerPhoneNo']?.toString();
    waiterName = json['waiterName']?.toString();
    channelName = json['channelName']?.toString();
    orderId = json['orderId']?.toString();
    orderNo = json['orderNo']?.toString();
    kotDateTimeLocal = json['kotDateTimeLocal']?.toString();
    kotNote = json['kotNote']?.toString();
    orderIdentifier = json['orderIdentifier']?.toString();
    if (json['itemList'] is List) {
      itemList = <ItemList>[];
      for (final v in (json['itemList'] as List)) {
        if (v is Map) {
          itemList!.add(ItemList.fromJson(Map<String, dynamic>.from(v)));
        }
      }
    }
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['kotNo'] = kotNo;
    data['kotDateTime'] = kotDateTime;
    data['customerName'] = customerName;
    data['customerPhoneNo'] = customerPhoneNo;
    data['waiterName'] = waiterName;
    data['channelName'] = channelName;
    data['orderId'] = orderId;
    data['orderNo'] = orderNo;
    data['kotDateTimeLocal'] = kotDateTimeLocal;
    data['kotNote'] = kotNote;
    data['orderIdentifier'] = orderIdentifier;
    if (itemList != null) {
      data['itemList'] = itemList!.map((v) => v.toJson()).toList();
    }
    return data;
  }
}

class ItemList {
  String? itemName;
  num? itemQty;
  String? uom;
  String? itemNote;
  String? orderDetailId;
  String? parentOrderDetailId;
  String? lineType;

  ItemList({
    this.itemName,
    this.itemQty,
    this.uom,
    this.itemNote,
    this.orderDetailId,
    this.parentOrderDetailId,
    this.lineType,
  });

  bool get isAddOnLine =>
      (lineType != null && lineType!.trim().toLowerCase() != 'item') ||
      (parentOrderDetailId != null &&
          parentOrderDetailId!.trim().isNotEmpty);

  ItemList.fromJson(Map<String, dynamic> json) {
    itemName = json['itemName']?.toString();
    itemQty = json['itemQty'] as num?;
    uom = json['uom']?.toString();
    itemNote = json['itemNote']?.toString();
    orderDetailId = json['orderDetailId']?.toString();
    parentOrderDetailId = json['parentOrderDetailId']?.toString();
    lineType = json['lineType']?.toString();
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['itemName'] = itemName;
    data['itemQty'] = itemQty;
    data['uom'] = uom;
    data['itemNote'] = itemNote;
    data['orderDetailId'] = orderDetailId;
    data['parentOrderDetailId'] = parentOrderDetailId;
    data['lineType'] = lineType;
    return data;
  }
}
