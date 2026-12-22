class RestaurantInfo {
  final String siteId;
  final String name;

  const RestaurantInfo({required this.siteId, required this.name});

  factory RestaurantInfo.fromJson(Map<String, dynamic> json) {
    return RestaurantInfo(
      siteId: (json['siteId'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {'siteId': siteId, 'name': name};
}

class LookupRestaurantsData {
  final bool chooseRestaurant;
  final List<RestaurantInfo> restaurants;

  const LookupRestaurantsData({
    required this.chooseRestaurant,
    required this.restaurants,
  });

  factory LookupRestaurantsData.fromJson(Map<String, dynamic> json) {
    final rawList = json['restaurants'];
    final restaurants = <RestaurantInfo>[];
    if (rawList is List) {
      for (final item in rawList) {
        if (item is Map) {
          restaurants.add(
            RestaurantInfo.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }
    return LookupRestaurantsData(
      chooseRestaurant: json['chooseRestaurant'] == true,
      restaurants: restaurants,
    );
  }

  Map<String, dynamic> toJson() => {
        'chooseRestaurant': chooseRestaurant,
        'restaurants': restaurants.map((e) => e.toJson()).toList(),
      };
}

class LookupRestaurantsResponse {
  final LookupRestaurantsData? data;
  final String? message;
  final bool? isSuccess;
  final int? statusCode;

  const LookupRestaurantsResponse({
    this.data,
    this.message,
    this.isSuccess,
    this.statusCode,
  });

  factory LookupRestaurantsResponse.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    return LookupRestaurantsResponse(
      data: rawData is Map
          ? LookupRestaurantsData.fromJson(Map<String, dynamic>.from(rawData))
          : null,
      message: json['message']?.toString(),
      isSuccess: json['isSuccess'] as bool?,
      statusCode: json['statusCode'] is num
          ? (json['statusCode'] as num).toInt()
          : null,
    );
  }
}

class RefreshTokenData {
  final String posToken;
  final String refreshToken;
  final String tokenExpiresAt;

  const RefreshTokenData({
    required this.posToken,
    required this.refreshToken,
    required this.tokenExpiresAt,
  });

  factory RefreshTokenData.fromJson(Map<String, dynamic> json) {
    return RefreshTokenData(
      posToken: (json['posToken'] ?? '').toString(),
      refreshToken: (json['refreshToken'] ?? '').toString(),
      tokenExpiresAt: (json['tokenExpiresAt'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'posToken': posToken,
        'refreshToken': refreshToken,
        'tokenExpiresAt': tokenExpiresAt,
      };
}

class RefreshTokenResponse {
  final RefreshTokenData? data;
  final String? message;
  final bool? isSuccess;
  final int? statusCode;

  const RefreshTokenResponse({
    this.data,
    this.message,
    this.isSuccess,
    this.statusCode,
  });

  factory RefreshTokenResponse.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    return RefreshTokenResponse(
      data: rawData is Map
          ? RefreshTokenData.fromJson(Map<String, dynamic>.from(rawData))
          : null,
      message: json['message']?.toString(),
      isSuccess: json['isSuccess'] as bool?,
      statusCode: json['statusCode'] is num
          ? (json['statusCode'] as num).toInt()
          : null,
    );
  }
}

class MyRestaurantsResponse {
  final List<RestaurantInfo> data;
  final String? message;
  final bool? isSuccess;
  final int? statusCode;

  const MyRestaurantsResponse({
    required this.data,
    this.message,
    this.isSuccess,
    this.statusCode,
  });

  factory MyRestaurantsResponse.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    final items = <RestaurantInfo>[];
    if (rawData is List) {
      for (final item in rawData) {
        if (item is Map) {
          items.add(RestaurantInfo.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    return MyRestaurantsResponse(
      data: items,
      message: json['message']?.toString(),
      isSuccess: json['isSuccess'] as bool?,
      statusCode: json['statusCode'] is num
          ? (json['statusCode'] as num).toInt()
          : null,
    );
  }
}

class LogoutResponse {
  final dynamic data;
  final String? message;
  final bool? isSuccess;
  final int? statusCode;

  const LogoutResponse({
    this.data,
    this.message,
    this.isSuccess,
    this.statusCode,
  });

  factory LogoutResponse.fromJson(Map<String, dynamic> json) {
    return LogoutResponse(
      data: json['data'],
      message: json['message']?.toString(),
      isSuccess: json['isSuccess'] as bool?,
      statusCode: json['statusCode'] is num
          ? (json['statusCode'] as num).toInt()
          : null,
    );
  }
}

class AuthApiResModel {
  Data? data;
  String? message;
  bool? isSuccess;
  int? statusCode;

  AuthApiResModel({this.data, this.message, this.isSuccess, this.statusCode});

  AuthApiResModel.fromJson(Map<String, dynamic> json) {
    data = json['data'] != null ? Data.fromJson(json['data']) : null;
    message = json['message'];
    isSuccess = json['isSuccess'];
    statusCode = json['statusCode'];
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

class Data {
  UserDetails? userDetails;
  List<Roles>? roles;
  List<PermissionModuleList>? permissionModuleList;
  List<PermissionMenuList>? permissionMenuList;
  List<BindParentMenu>? bindParentMenu;
  List<BindMenu>? bindMenu;
  String? posToken;
  String? refreshToken;
  String? tokenExpiresAt;
  String? siteId;
  String? restaurantName;
  List<Location>? location;

  Data({
    this.userDetails,
    this.roles,
    this.permissionModuleList,
    this.permissionMenuList,
    this.bindParentMenu,
    this.bindMenu,
    this.posToken,
    this.refreshToken,
    this.tokenExpiresAt,
    this.siteId,
    this.restaurantName,
    this.location,
  });

  Data.fromJson(Map<String, dynamic> json) {
    final rawUserDetails = json['userDetails'];
    userDetails = rawUserDetails is Map
        ? UserDetails.fromJson(Map<String, dynamic>.from(rawUserDetails))
        : null;
    if (json['roles'] is List) {
      roles = <Roles>[];
      for (final v in (json['roles'] as List)) {
        if (v is Roles) {
          roles!.add(v);
        } else if (v is Map) {
          roles!.add(Roles.fromJson(Map<String, dynamic>.from(v)));
        }
      }
    }
    if (json['permissionModuleList'] is List) {
      permissionModuleList = <PermissionModuleList>[];
      for (final v in (json['permissionModuleList'] as List)) {
        if (v is PermissionModuleList) {
          permissionModuleList!.add(v);
        } else if (v is Map) {
          permissionModuleList!.add(
            PermissionModuleList.fromJson(Map<String, dynamic>.from(v)),
          );
        }
      }
    }
    if (json['permissionMenuList'] is List) {
      permissionMenuList = <PermissionMenuList>[];
      for (final v in (json['permissionMenuList'] as List)) {
        if (v is PermissionMenuList) {
          permissionMenuList!.add(v);
        } else if (v is Map) {
          permissionMenuList!.add(
            PermissionMenuList.fromJson(Map<String, dynamic>.from(v)),
          );
        }
      }
    }
    if (json['bindParentMenu'] is List) {
      bindParentMenu = <BindParentMenu>[];
      for (final v in (json['bindParentMenu'] as List)) {
        if (v is BindParentMenu) {
          bindParentMenu!.add(v);
        } else if (v is Map) {
          bindParentMenu!.add(
            BindParentMenu.fromJson(Map<String, dynamic>.from(v)),
          );
        }
      }
    }
    if (json['bindMenu'] is List) {
      bindMenu = <BindMenu>[];
      for (final v in (json['bindMenu'] as List)) {
        if (v is BindMenu) {
          bindMenu!.add(v);
        } else if (v is Map) {
          bindMenu!.add(BindMenu.fromJson(Map<String, dynamic>.from(v)));
        }
      }
    }
    posToken = json['posToken']?.toString();
    refreshToken = json['refreshToken']?.toString();
    tokenExpiresAt = json['tokenExpiresAt']?.toString();
    siteId = json['siteId']?.toString();
    restaurantName = json['restaurantName']?.toString();
    final locList = json['location'] ?? json['locations'] ?? json['outlets'] ?? json['outlet'];
    if (locList != null) {
      location = <Location>[];
      if (locList is List) {
        for (var v in locList) {
          if (v is Location) {
            location!.add(v);
          } else if (v is Map<String, dynamic>) {
            location!.add(Location.fromJson(v));
          } else if (v is Map) {
            location!.add(Location.fromJson(Map<String, dynamic>.from(v)));
          }
        }
      } else if (locList is Map) {
        location!.add(
          Location.fromJson(Map<String, dynamic>.from(locList)),
        );
      }
    }
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    if (userDetails != null) {
      data['userDetails'] = userDetails!.toJson();
    }
    if (roles != null) {
      data['roles'] = roles!.map((v) => v.toJson()).toList();
    }
    if (permissionModuleList != null) {
      data['permissionModuleList'] =
          permissionModuleList!.map((v) => v.toJson()).toList();
    }
    if (permissionMenuList != null) {
      data['permissionMenuList'] =
          permissionMenuList!.map((v) => v.toJson()).toList();
    }
    if (bindParentMenu != null) {
      data['bindParentMenu'] = bindParentMenu!.map((v) => v.toJson()).toList();
    }
    if (bindMenu != null) {
      data['bindMenu'] = bindMenu!.map((v) => v.toJson()).toList();
    }
    data['posToken'] = posToken;
    data['refreshToken'] = refreshToken;
    data['tokenExpiresAt'] = tokenExpiresAt;
    data['siteId'] = siteId;
    data['restaurantName'] = restaurantName;
    if (location != null) {
      data['location'] = location!.map((v) => v.toJson()).toList();
    }
    return data;
  }
}

class UserDetails {
  String? userId;
  int? companyId;
  String? email;
  String? userName;
  String? firstName;
  String? middleName;
  String? lastName;
  String? address;
  String? address2;
  String? city;
  String? state;
  String? stateCode;
  String? country;
  String? countryCode;
  String? postalCode;
  String? phone;
  String? imagePath;
  bool? isActive;
  String? createdDate;
  String? createdBy;
  String? modifiedDate;
  String? modifiedBy;
  bool? isCustomer;
  String? phoneCode;
  String? userPhoneCountryCode;
  String? companySiteUrl;
  bool? isKotNeeded;

  UserDetails({
    this.userId,
    this.companyId,
    this.email,
    this.userName,
    this.firstName,
    this.middleName,
    this.lastName,
    this.address,
    this.address2,
    this.city,
    this.state,
    this.stateCode,
    this.country,
    this.countryCode,
    this.postalCode,
    this.phone,
    this.imagePath,
    this.isActive,
    this.createdDate,
    this.createdBy,
    this.modifiedDate,
    this.modifiedBy,
    this.isCustomer,
    this.phoneCode,
    this.userPhoneCountryCode,
    this.companySiteUrl,
    this.isKotNeeded,
  });

  UserDetails.fromJson(Map<String, dynamic> json) {
    userId = json['userId']?.toString();
    companyId = json['companyId'] is num
        ? (json['companyId'] as num).toInt()
        : int.tryParse(json['companyId']?.toString() ?? '');
    email = json['email']?.toString();
    userName = json['userName']?.toString();
    firstName = json['firstName']?.toString();
    middleName = json['middleName']?.toString();
    lastName = json['lastName']?.toString();
    address = json['address']?.toString();
    address2 = json['address2']?.toString();
    city = json['city']?.toString();
    state = json['state']?.toString();
    stateCode = json['stateCode']?.toString();
    country = json['country']?.toString();
    countryCode = json['countryCode']?.toString();
    postalCode = json['postalCode']?.toString();
    phone = json['phone']?.toString();
    imagePath = json['imagePath']?.toString();
    isActive = json['isActive'] as bool?;
    createdDate = json['createdDate']?.toString();
    createdBy = json['createdBy']?.toString();
    modifiedDate = json['modifiedDate']?.toString();
    modifiedBy = json['modifiedBy']?.toString();
    isCustomer = json['isCustomer'] as bool?;
    phoneCode = json['phoneCode']?.toString();
    userPhoneCountryCode = json['userPhoneCountryCode']?.toString();
    companySiteUrl = json['companySiteUrl']?.toString();
    isKotNeeded = json['isKotNeeded'] as bool?;
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['userId'] = userId;
    data['companyId'] = companyId;
    data['email'] = email;
    data['userName'] = userName;
    data['firstName'] = firstName;
    data['middleName'] = middleName;
    data['lastName'] = lastName;
    data['address'] = address;
    data['address2'] = address2;
    data['city'] = city;
    data['state'] = state;
    data['stateCode'] = stateCode;
    data['country'] = country;
    data['countryCode'] = countryCode;
    data['postalCode'] = postalCode;
    data['phone'] = phone;
    data['imagePath'] = imagePath;
    data['isActive'] = isActive;
    data['createdDate'] = createdDate;
    data['createdBy'] = createdBy;
    data['modifiedDate'] = modifiedDate;
    data['modifiedBy'] = modifiedBy;
    data['isCustomer'] = isCustomer;
    data['phoneCode'] = phoneCode;
    data['userPhoneCountryCode'] = userPhoneCountryCode;
    data['companySiteUrl'] = companySiteUrl;
    data['isKotNeeded'] = isKotNeeded;
    return data;
  }
}

class Roles {
  String? roleMappingId;
  String? roleId;
  String? roleName;

  Roles({this.roleMappingId, this.roleId, this.roleName});

  Roles.fromJson(Map<String, dynamic> json) {
    roleMappingId = json['roleMappingId']?.toString();
    roleId = json['roleId']?.toString();
    roleName = json['roleName']?.toString();
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['roleMappingId'] = roleMappingId;
    data['roleId'] = roleId;
    data['roleName'] = roleName;
    return data;
  }
}

class PermissionModuleList {
  String? moduleName;
  int? parentMenuId;

  PermissionModuleList({this.moduleName, this.parentMenuId});

  PermissionModuleList.fromJson(Map<String, dynamic> json) {
    moduleName = json['moduleName']?.toString();
    parentMenuId = json['parentMenuId'] is num
        ? (json['parentMenuId'] as num).toInt()
        : int.tryParse(json['parentMenuId']?.toString() ?? '');
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['moduleName'] = moduleName;
    data['parentMenuId'] = parentMenuId;
    return data;
  }
}

class PermissionMenuList {
  int? menuId;
  String? menuName;
  bool? isActive;
  int? displayOrder;
  String? moduleName;
  String? url;
  int? parentMenuId;

  PermissionMenuList({
    this.menuId,
    this.menuName,
    this.isActive,
    this.displayOrder,
    this.moduleName,
    this.url,
    this.parentMenuId,
  });

  PermissionMenuList.fromJson(Map<String, dynamic> json) {
    menuId = json['menuId'] is num
        ? (json['menuId'] as num).toInt()
        : int.tryParse(json['menuId']?.toString() ?? '');
    menuName = json['menuName']?.toString();
    isActive = json['isActive'] as bool?;
    displayOrder = json['displayOrder'] is num
        ? (json['displayOrder'] as num).toInt()
        : int.tryParse(json['displayOrder']?.toString() ?? '');
    moduleName = json['moduleName']?.toString();
    url = json['url']?.toString();
    parentMenuId = json['parentMenuId'] is num
        ? (json['parentMenuId'] as num).toInt()
        : int.tryParse(json['parentMenuId']?.toString() ?? '');
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['menuId'] = menuId;
    data['menuName'] = menuName;
    data['isActive'] = isActive;
    data['displayOrder'] = displayOrder;
    data['moduleName'] = moduleName;
    data['url'] = url;
    data['parentMenuId'] = parentMenuId;
    return data;
  }
}

class BindParentMenu {
  int? parentMenuId;
  String? parentMenu;

  BindParentMenu({this.parentMenuId, this.parentMenu});

  BindParentMenu.fromJson(Map<String, dynamic> json) {
    parentMenuId = json['parentMenuId'] is num
        ? (json['parentMenuId'] as num).toInt()
        : int.tryParse(json['parentMenuId']?.toString() ?? '');
    parentMenu = json['parentMenu']?.toString();
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['parentMenuId'] = parentMenuId;
    data['parentMenu'] = parentMenu;
    return data;
  }
}

class BindMenu {
  int? menuId;
  String? menuName;

  BindMenu({this.menuId, this.menuName});

  BindMenu.fromJson(Map<String, dynamic> json) {
    menuId = json['menuId'] is num
        ? (json['menuId'] as num).toInt()
        : int.tryParse(json['menuId']?.toString() ?? '');
    menuName = json['menuName']?.toString();
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['menuId'] = menuId;
    data['menuName'] = menuName;
    return data;
  }
}

class Location {
  int? locationId;
  String? locationName;
  String? locationType;
  String? locAddress;

  Location({
    this.locationId,
    this.locationName,
    this.locationType,
    this.locAddress,
  });

  Location.fromJson(Map<String, dynamic> json) {
    final rawId = json['locationId'] ?? json['outletId'] ?? json['id'];
    if (rawId != null) {
      locationId = rawId is int
          ? rawId
          : int.tryParse(rawId.toString());
    }
    locationName = (json['locationName'] ?? json['outletName'] ?? json['name'])?.toString();
    locationType = (json['locationType'] ?? json['type'])?.toString();
    locAddress = (json['locAddress'] ?? json['address'] ?? json['outletAddress'])?.toString();
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['locationId'] = locationId;
    data['locationName'] = locationName;
    data['locationType'] = locationType;
    data['locAddress'] = locAddress;
    return data;
  }
}
