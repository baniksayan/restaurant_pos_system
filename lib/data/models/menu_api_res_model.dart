import 'package:restaurant_pos_system/core/constants/currency_constants.dart';

class MenuApiResModel {
  List<Data>? data;
  String? message;
  bool? isSuccess;
  int? statusCode;

  MenuApiResModel({this.data, this.message, this.isSuccess, this.statusCode});

  MenuApiResModel.fromJson(Map<String, dynamic> json) {
    if (json['data'] is List) {
      data = <Data>[];
      for (final v in (json['data'] as List)) {
        if (v is Map<String, dynamic>) {
          data!.add(Data.fromJson(v));
        } else if (v is Map) {
          data!.add(Data.fromJson(Map<String, dynamic>.from(v)));
        }
      }
    }
    message = json['message']?.toString();
    isSuccess = json['isSuccess'] is bool ? json['isSuccess'] as bool : null;
    statusCode = (json['statusCode'] as num?)?.toInt();
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    if (this.data != null) {
      data['data'] = this.data!.map((v) => v.toJson()).toList();
    }
    data['message'] = message;
    data['isSuccess'] = isSuccess;
    data['statusCode'] = statusCode;
    return data;
  }
}

class MenuSection {
  final int menuSectionId;
  final int? companyId;
  final String menuSectionName;
  final bool isActive;
  final int? metaMenuSectionId;

  const MenuSection({
    required this.menuSectionId,
    this.companyId,
    required this.menuSectionName,
    this.isActive = true,
    this.metaMenuSectionId,
  });

  factory MenuSection.fromJson(Map<String, dynamic> json) {
    return MenuSection(
      menuSectionId: (json['menuSectionId'] as num?)?.toInt() ?? 0,
      companyId: (json['companyId'] as num?)?.toInt(),
      menuSectionName: json['menuSectionName']?.toString().trim() ?? '',
      isActive: json['isActive'] is bool ? json['isActive'] as bool : true,
      metaMenuSectionId: (json['meta_MenuSectionId'] as num?)?.toInt(),
    );
  }
}

class PosMenuServing {
  final String itemId;
  final int sizeId;
  final String? sizeName;
  final int sortOrder;
  final double price;
  final int offerId;
  final double discountPercentage;
  final double effectivePrice;

  const PosMenuServing({
    required this.itemId,
    required this.sizeId,
    this.sizeName,
    this.sortOrder = 0,
    required this.price,
    this.offerId = 0,
    this.discountPercentage = 0.0,
    required this.effectivePrice,
  });

  bool get hasOffer => effectivePrice > 0 && effectivePrice < price;

  String get displayLabel {
    final trimmed = sizeName?.trim() ?? '';
    return trimmed.isEmpty ? 'Regular' : trimmed;
  }

  factory PosMenuServing.fromJson(Map<String, dynamic> json) {
    final rawPrice = (json['price'] as num?)?.toDouble() ?? 0.0;
    final rawEffective = (json['effectivePrice'] as num?)?.toDouble();
    return PosMenuServing(
      itemId: json['itemId']?.toString() ?? '',
      sizeId: (json['sizeId'] as num?)?.toInt() ?? 0,
      sizeName: json['sizeName']?.toString(),
      sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
      price: rawPrice,
      offerId: (json['offerId'] as num?)?.toInt() ?? 0,
      discountPercentage: (json['discountPercentage'] as num?)?.toDouble() ?? 0.0,
      effectivePrice: rawEffective ?? rawPrice,
    );
  }

  Map<String, dynamic> toJson() => {
    'itemId': itemId,
    'sizeId': sizeId,
    'sizeName': sizeName,
    'sortOrder': sortOrder,
    'price': price,
    'offerId': offerId,
    'discountPercentage': discountPercentage,
    'effectivePrice': effectivePrice,
  };
}

class PosMenuPagination {
  final int totalRecord;
  final int recordFrom;
  final int recordTo;
  final int pageSize;
  final int totalPageNumber;
  final int pagenumber;

  const PosMenuPagination({
    this.totalRecord = 0,
    this.recordFrom = 0,
    this.recordTo = 0,
    this.pageSize = 50,
    this.totalPageNumber = 1,
    this.pagenumber = 1,
  });

  factory PosMenuPagination.fromJson(Map<String, dynamic> json) {
    return PosMenuPagination(
      totalRecord: (json['totalRecord'] as num?)?.toInt() ?? 0,
      recordFrom: (json['recordFrom'] as num?)?.toInt() ?? 0,
      recordTo: (json['recordTo'] as num?)?.toInt() ?? 0,
      pageSize: (json['pageSize'] as num?)?.toInt() ?? 50,
      totalPageNumber: (json['totalPageNumber'] as num?)?.toInt() ?? 1,
      pagenumber: (json['pagenumber'] as num?)?.toInt() ?? 1,
    );
  }
}

class PosItemAddOnOption {
  final int groupId;
  final int optionId;
  final String optionType;
  final String optionName;
  final String? optionItemId;
  final int? optionSizeId;
  final double price;
  final int sortOrder;

  const PosItemAddOnOption({
    required this.groupId,
    required this.optionId,
    required this.optionType,
    required this.optionName,
    this.optionItemId,
    this.optionSizeId,
    required this.price,
    this.sortOrder = 0,
  });

  /// Formatted per API spec: "+ Chicken piece ₹60". A price of 0 omits price.
  String get formattedLabel {
    final cleanName = optionName.trim().startsWith('+')
        ? optionName.trim()
        : '+ ${optionName.trim()}';
    if (price <= 0) return cleanName;
    final formattedPrice = price == price.truncateToDouble()
        ? '${CurrencyConstants.symbol}${price.toInt()}'
        : '${CurrencyConstants.symbol}${price.toStringAsFixed(2)}';
    return '$cleanName $formattedPrice';
  }

  factory PosItemAddOnOption.fromJson(Map<String, dynamic> json) {
    return PosItemAddOnOption(
      groupId: (json['groupId'] as num?)?.toInt() ?? 0,
      optionId: (json['optionId'] as num?)?.toInt() ?? 0,
      optionType: json['optionType']?.toString() ?? 'Choice',
      optionName: json['optionName']?.toString() ?? '',
      optionItemId: json['optionItemId']?.toString(),
      optionSizeId: (json['optionSizeId'] as num?)?.toInt(),
      price: (json['price'] as num?)?.toDouble() ?? 0.0,
      sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
    );
  }
}

class PosItemAddOnGroup {
  final int groupId;
  final String groupName;
  final int minSelect;
  final int? maxSelect;
  final int optionCount;
  final List<PosItemAddOnOption> options;

  const PosItemAddOnGroup({
    required this.groupId,
    required this.groupName,
    required this.minSelect,
    this.maxSelect,
    this.optionCount = 0,
    required this.options,
  });

  bool get isRequired => minSelect > 0;

  factory PosItemAddOnGroup.fromJson(Map<String, dynamic> json) {
    final rawOptions = json['options'] as List? ?? const [];
    final options = rawOptions
        .whereType<Map>()
        .map((e) => PosItemAddOnOption.fromJson(Map<String, dynamic>.from(e)))
        .toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    return PosItemAddOnGroup(
      groupId: (json['groupId'] as num?)?.toInt() ?? 0,
      groupName: json['groupName']?.toString() ?? '',
      minSelect: (json['minSelect'] as num?)?.toInt() ?? 0,
      maxSelect: (json['maxSelect'] as num?)?.toInt(),
      optionCount: (json['optionCount'] as num?)?.toInt() ?? options.length,
      options: options,
    );
  }
}

class PosItemOptionsResponse {
  final Data? item;
  final List<PosMenuServing> servings;
  final List<PosItemAddOnGroup> groups;
  final bool isSuccess;
  final String? message;
  final int? statusCode;

  const PosItemOptionsResponse({
    this.item,
    this.servings = const [],
    this.groups = const [],
    this.isSuccess = false,
    this.message,
    this.statusCode,
  });

  factory PosItemOptionsResponse.fromJson(Map<String, dynamic> json) {
    final dataMap = json['data'] is Map
        ? Map<String, dynamic>.from(json['data'] as Map)
        : null;

    Data? parsedItem;
    if (dataMap?['item'] is Map) {
      parsedItem = Data.fromPosMenuJson(
        Map<String, dynamic>.from(dataMap!['item'] as Map),
      );
    }

    final rawServings = dataMap?['servings'] as List? ?? const [];
    final parsedServings = rawServings
        .whereType<Map>()
        .map((e) => PosMenuServing.fromJson(Map<String, dynamic>.from(e)))
        .toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

    final rawGroups = dataMap?['groups'] as List? ?? const [];
    final parsedGroups = rawGroups
        .whereType<Map>()
        .map((e) => PosItemAddOnGroup.fromJson(Map<String, dynamic>.from(e)))
        .toList();

    return PosItemOptionsResponse(
      item: parsedItem,
      servings: parsedServings,
      groups: parsedGroups,
      isSuccess: json['isSuccess'] is bool ? json['isSuccess'] as bool : false,
      message: json['message']?.toString(),
      statusCode: (json['statusCode'] as num?)?.toInt(),
    );
  }
}

class Data {
  String? productId;
  String? categoryId;
  String? categoryName;
  String? productName;
  String? productAlias;
  String? productNumber;
  String? productSKU;
  String? description;
  String? productRemarks;
  String? uom;
  num? productPrice;
  int? imageId;
  String? imageUrl;
  String? imageThumbUrl;
  int? offerID;
  num? discountPercentage;
  int? effectivePrice;
  bool? pureVeg;
  int? meuSectionId;
  String? menuSectionName;
  String? kind;
  double? minPrice;
  int addOnGroupCount;
  bool isAvailable;
  List<PosMenuServing> servings;

  Data({
    this.productId,
    this.categoryId,
    this.categoryName,
    this.productName,
    this.productAlias,
    this.productNumber,
    this.productSKU,
    this.description,
    this.productRemarks,
    this.uom,
    this.productPrice,
    this.imageId,
    this.imageUrl,
    this.imageThumbUrl,
    this.offerID,
    this.discountPercentage,
    this.effectivePrice,
    this.pureVeg,
    this.meuSectionId,
    this.menuSectionName,
    this.kind,
    this.minPrice,
    this.addOnGroupCount = 0,
    this.isAvailable = true,
    this.servings = const [],
  });

  double get effectiveDisplayPrice {
    if (servings.isNotEmpty) {
      return servings.first.effectivePrice;
    }
    if (minPrice != null && minPrice! > 0) {
      return minPrice!;
    }
    if (effectivePrice != null && effectivePrice! > 0) {
      return effectivePrice!.toDouble();
    }
    return productPrice?.toDouble() ?? 0.0;
  }

  /// Original price before offer when an offer reduces [effectiveDisplayPrice].
  double? get struckThroughPrice {
    if (servings.isNotEmpty) {
      final first = servings.first;
      if (first.hasOffer) return first.price;
    }
    if (effectivePrice != null &&
        productPrice != null &&
        effectivePrice! > 0 &&
        effectivePrice! < productPrice!) {
      return productPrice!.toDouble();
    }
    return null;
  }

  bool get requiresOptionsPicker =>
      isAvailable && (servings.length > 1 || addOnGroupCount > 0);

  int get defaultSizeId => servings.length == 1 ? servings.first.sizeId : 0;

  Data.fromPosMenuJson(Map<String, dynamic> json)
      : addOnGroupCount = (json['addOnGroupCount'] as num?)?.toInt() ?? 0,
        isAvailable =
            json['isAvailable'] is bool ? json['isAvailable'] as bool : true,
        servings = ((json['servings'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => PosMenuServing.fromJson(Map<String, dynamic>.from(e)))
            .toList()
          ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)) {
    productId = json['itemId']?.toString() ?? json['productId']?.toString();
    categoryId = json['categoryId']?.toString();
    categoryName = json['categoryName']?.toString();
    productName =
        json['itemName']?.toString() ?? json['productName']?.toString();
    productAlias =
        json['itemAlias']?.toString() ?? json['productAlias']?.toString();
    uom = json['uom']?.toString();
    kind = json['kind']?.toString();
    meuSectionId =
        (json['menuSectionId'] as num?)?.toInt() ??
        (json['meuSectionId'] as num?)?.toInt();
    menuSectionName = json['menuSectionName']?.toString();
    pureVeg = json['pureVeg'] is bool ? json['pureVeg'] as bool : false;
    imageId = (json['imageId'] as num?)?.toInt();
    final url = json['imageUrl']?.toString();
    imageUrl = (url != null && url.isNotEmpty) ? url : null;
    imageThumbUrl = imageUrl;
    minPrice = (json['minPrice'] as num?)?.toDouble();

    if (servings.isNotEmpty) {
      final first = servings.first;
      productPrice = first.effectivePrice;
      offerID = first.offerId;
      discountPercentage = first.discountPercentage;
      effectivePrice = first.effectivePrice.round();
    } else if (minPrice != null && minPrice! > 0) {
      productPrice = minPrice;
      effectivePrice = minPrice!.round();
    } else {
      productPrice = (json['productPrice'] as num?)?.toDouble() ?? 0.0;
      effectivePrice = (json['effectivePrice'] as num?)?.toInt();
    }
  }

  Data.fromJson(Map<String, dynamic> json)
      : addOnGroupCount = (json['addOnGroupCount'] as num?)?.toInt() ?? 0,
        isAvailable =
            json['isAvailable'] is bool ? json['isAvailable'] as bool : true,
        servings = ((json['servings'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => PosMenuServing.fromJson(Map<String, dynamic>.from(e)))
            .toList() {
    productId = json['productId']?.toString() ?? json['itemId']?.toString();
    categoryId = json['categoryId']?.toString();
    categoryName = json['categoryName']?.toString();
    productName =
        json['productName']?.toString() ?? json['itemName']?.toString();
    productAlias =
        json['productAlias']?.toString() ?? json['itemAlias']?.toString();
    productNumber = json['productNumber']?.toString();
    productSKU = json['productSKU']?.toString();
    description = json['description']?.toString();
    productRemarks = json['productRemarks']?.toString();
    uom = json['uom']?.toString();
    productPrice = (json['productPrice'] as num?);
    imageId = (json['imageId'] as num?)?.toInt();
    imageUrl = json['imageUrl']?.toString();
    imageThumbUrl = json['imageThumbUrl']?.toString() ?? imageUrl;
    offerID = (json['offerID'] as num?)?.toInt();
    discountPercentage = json['discountPercentage'] as num?;
    effectivePrice = (json['effectivePrice'] as num?)?.toInt();
    pureVeg = json['pureVeg'] is bool ? json['pureVeg'] as bool : null;
    meuSectionId =
        (json['meuSectionId'] as num?)?.toInt() ??
        (json['menuSectionId'] as num?)?.toInt();
    menuSectionName = json['menuSectionName']?.toString();
    kind = json['kind']?.toString();
    minPrice = (json['minPrice'] as num?)?.toDouble();
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['productId'] = productId;
    data['categoryId'] = categoryId;
    data['categoryName'] = categoryName;
    data['productName'] = productName;
    data['productAlias'] = productAlias;
    data['productNumber'] = productNumber;
    data['productSKU'] = productSKU;
    data['description'] = description;
    data['productRemarks'] = productRemarks;
    data['uom'] = uom;
    data['productPrice'] = productPrice;
    data['imageId'] = imageId;
    data['imageUrl'] = imageUrl;
    data['imageThumbUrl'] = imageThumbUrl;
    data['offerID'] = offerID;
    data['discountPercentage'] = discountPercentage;
    data['effectivePrice'] = effectivePrice;
    data['pureVeg'] = pureVeg;
    data['meuSectionId'] = meuSectionId;
    data['menuSectionName'] = menuSectionName;
    data['kind'] = kind;
    data['minPrice'] = minPrice;
    data['addOnGroupCount'] = addOnGroupCount;
    data['isAvailable'] = isAvailable;
    if (servings.isNotEmpty) {
      data['servings'] = servings.map((s) => s.toJson()).toList();
    }
    return data;
  }
}
