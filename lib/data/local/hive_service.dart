import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:restaurant_pos_system/core/constants/storage_keys.dart';
import 'package:restaurant_pos_system/data/models/auth_api_res_model.dart';
import 'models/table_model.dart';
import 'models/order_model.dart';

class HiveService {
  static const String _tablesBoxName = StorageKeys.tablesBox;
  static const String _ordersBoxName = StorageKeys.ordersBox;
  static const String _syncBoxName = StorageKeys.syncQueueBox;
  static const String _posBoxName = StorageKeys.posBox;
  static const String _authBoxName = StorageKeys.authBox;
  static const String _secureAuthBoxName = StorageKeys.secureAuthBox;
  static const String _encryptionKeyPref = 'hive_secure_auth_key_v1';

  static Future<void> init() async {
    await Hive.initFlutter();

    // Register adapters
    Hive.registerAdapter(TableModelAdapter());
    Hive.registerAdapter(OrderModelAdapter());
    Hive.registerAdapter(OrderItemModelAdapter());

    // Open boxes
    await Hive.openBox(_tablesBoxName);
    await Hive.openBox(_ordersBoxName);
    await Hive.openBox(_syncBoxName);
    await Hive.openBox(_posBoxName);
    await Hive.openBox(_authBoxName);
    await _openSecureAuthBox();
  }

  static Future<void> _openSecureAuthBox() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encodedKey = prefs.getString(_encryptionKeyPref);
      List<int> keyBytes;
      if (encodedKey != null && encodedKey.isNotEmpty) {
        try {
          final decoded = base64Decode(encodedKey);
          if (decoded.length == 32) {
            keyBytes = decoded;
          } else {
            keyBytes = Hive.generateSecureKey();
            await prefs.setString(_encryptionKeyPref, base64Encode(keyBytes));
          }
        } catch (_) {
          keyBytes = Hive.generateSecureKey();
          await prefs.setString(_encryptionKeyPref, base64Encode(keyBytes));
        }
      } else {
        keyBytes = Hive.generateSecureKey();
        await prefs.setString(_encryptionKeyPref, base64Encode(keyBytes));
      }

      try {
        await Hive.openBox(
          _secureAuthBoxName,
          encryptionCipher: HiveAesCipher(keyBytes),
        );
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[HiveService] Re-creating corrupted secure auth box: $e');
        }
        await Hive.deleteBoxFromDisk(_secureAuthBoxName);
        await Hive.openBox(
          _secureAuthBoxName,
          encryptionCipher: HiveAesCipher(keyBytes),
        );
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[HiveService] Fallback opening secure auth box: $e');
      }
      if (!Hive.isBoxOpen(_secureAuthBoxName)) {
        await Hive.openBox(_secureAuthBoxName);
      }
    }
  }

  // Get box instances
  static Box get tablesBox => Hive.box(_tablesBoxName);
  static Box get ordersBox => Hive.box(_ordersBoxName);
  static Box get syncBox => Hive.box(_syncBoxName);
  static Box get posBox => Hive.box(_posBoxName);
  static Box get authBox => Hive.box(_authBoxName);

  static Box? get _safePosBox =>
      Hive.isBoxOpen(_posBoxName) ? Hive.box(_posBoxName) : null;

  /// Uses the AES-encrypted box in production and falls back to `posBox` in
  /// isolated tests that only open `StorageKeys.posBox`.
  static Box? get _authSecretBox {
    if (Hive.isBoxOpen(_secureAuthBoxName)) {
      return Hive.box(_secureAuthBoxName);
    }
    return _safePosBox;
  }

  // Table CRUD operations
  static Future<void> saveTable(TableModel table) async {
    table.lastUpdated = DateTime.now();
    table.synced = false;
    await tablesBox.put(table.id, table);
    await _addToSyncQueue('table_update', table.id);
  }

  static List<TableModel> getAllTables() {
    return tablesBox.values.cast<TableModel>().toList();
  }

  static TableModel? getTable(String id) {
    return tablesBox.get(id);
  }

  static Future<void> updateTableStatus(String tableId, String status) async {
    final table = tablesBox.get(tableId);
    if (table != null) {
      table.status = status;
      table.lastUpdated = DateTime.now();
      table.synced = false;
      await table.save();
      await _addToSyncQueue('table_status_update', tableId);
    }
  }

  // Order CRUD operations
  static Future<void> saveOrder(OrderModel order) async {
    order.synced = false;
    await ordersBox.put(order.id, order);
    await _addToSyncQueue('order_create', order.id);
  }

  static List<OrderModel> getAllOrders() {
    return ordersBox.values.cast<OrderModel>().toList();
  }

  static List<OrderModel> getOrdersForTable(String tableId) {
    return ordersBox.values
        .cast<OrderModel>()
        .where((order) => order.tableId == tableId)
        .toList();
  }

  // Auth Token & Session Management (stored in encrypted Hive box)
  static Future<void> saveAuthToken(String token) async {
    await _authSecretBox?.put(StorageKeys.token, token);
  }

  static String getAuthToken() {
    try {
      final box = _authSecretBox;
      if (box == null) return '';
      final val = box.get(StorageKeys.token) ?? _safePosBox?.get(StorageKeys.token);
      return val?.toString() ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<void> clearAuthToken() async {
    await _authSecretBox?.delete(StorageKeys.token);
    await _safePosBox?.delete(StorageKeys.token);
  }

  static Future<void> saveRefreshToken(String refreshToken) async {
    await _authSecretBox?.put(StorageKeys.refreshToken, refreshToken);
  }

  static String getRefreshToken() {
    try {
      final box = _authSecretBox;
      if (box == null) return '';
      return box.get(StorageKeys.refreshToken)?.toString() ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<void> saveTokenExpiresAt(String expiresAt) async {
    await _authSecretBox?.put(StorageKeys.tokenExpiresAt, expiresAt);
  }

  static String? getTokenExpiresAt() {
    try {
      final val = _authSecretBox?.get(StorageKeys.tokenExpiresAt)?.toString();
      return (val != null && val.isNotEmpty) ? val : null;
    } catch (_) {
      return null;
    }
  }

  /// Parses an ISO timestamp that represents UTC (even when the server omits
  /// a trailing `Z` offset, e.g. `"2026-12-14T19:42:10"`).
  static DateTime? parseUtcTimestamp(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final hasZone = trimmed.endsWith('Z') ||
        trimmed.endsWith('z') ||
        RegExp(r'[+-]\d{2}:?\d{2}$').hasMatch(trimmed);
    final normalized = hasZone ? trimmed : '${trimmed}Z';
    return DateTime.tryParse(normalized)?.toUtc();
  }

  static bool isAccessTokenExpiredOrExpiringSoon({
    Duration buffer = const Duration(seconds: 60),
  }) {
    final expiresAtUtc = parseUtcTimestamp(getTokenExpiresAt());
    if (expiresAtUtc == null) return false;
    return DateTime.now().toUtc().add(buffer).isAfter(expiresAtUtc);
  }

  static Future<void> saveTokenPair({
    required String posToken,
    required String refreshToken,
    required String tokenExpiresAt,
  }) async {
    await saveAuthToken(posToken);
    await saveRefreshToken(refreshToken);
    await saveTokenExpiresAt(tokenExpiresAt);
    final currentAuth = getAuthData();
    if (currentAuth?.data != null) {
      currentAuth!.data!
        ..posToken = posToken
        ..refreshToken = refreshToken
        ..tokenExpiresAt = tokenExpiresAt;
      await _authSecretBox?.put(StorageKeys.authData, currentAuth.toJson());
    }
  }

  static Future<void> saveSiteId(String siteId) async {
    await _authSecretBox?.put(StorageKeys.siteId, siteId);
  }

  static String? getSiteId() {
    try {
      final val = _authSecretBox?.get(StorageKeys.siteId)?.toString();
      if (val != null && val.isNotEmpty) return val;
      return getAuthData()?.data?.siteId;
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveRestaurantName(String restaurantName) async {
    await _authSecretBox?.put(StorageKeys.restaurantName, restaurantName);
  }

  static String? getRestaurantName() {
    try {
      final val = _authSecretBox?.get(StorageKeys.restaurantName)?.toString();
      if (val != null && val.isNotEmpty) return val;
      return getAuthData()?.data?.restaurantName;
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveLoggedInEmail(String email) async {
    await _authSecretBox?.put(StorageKeys.loggedInEmail, email);
  }

  static String? getLoggedInEmail() {
    try {
      final val = _authSecretBox?.get(StorageKeys.loggedInEmail)?.toString();
      if (val != null && val.isNotEmpty) return val;
      return getAuthData()?.data?.userDetails?.email;
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveRoles(List<Roles> roles) async {
    await _authSecretBox?.put(
      StorageKeys.authRoles,
      roles.map((r) => r.toJson()).toList(),
    );
  }

  static List<Roles> getRoles() {
    try {
      final raw = _authSecretBox?.get(StorageKeys.authRoles);
      if (raw is List) {
        final casted = _deepCast(raw) as List;
        return casted
            .whereType<Map>()
            .map((m) => Roles.fromJson(Map<String, dynamic>.from(m)))
            .toList();
      }
      return getAuthData()?.data?.roles ?? [];
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveActiveRole(String roleKey) async {
    await _authSecretBox?.put(StorageKeys.activeRole, roleKey);
  }

  static String? getActiveRole() {
    try {
      final val = _authSecretBox?.get(StorageKeys.activeRole)?.toString();
      return (val != null && val.isNotEmpty) ? val : null;
    } catch (_) {
      return null;
    }
  }

  // Helper for deep recursive Map and List casting from Hive
  static dynamic _deepCast(dynamic value) {
    if (value is Map) {
      return value.map((k, v) => MapEntry(k.toString(), _deepCast(v)));
    } else if (value is List) {
      return value.map(_deepCast).toList();
    }
    return value;
  }

  // Auth Data Management
  static Future<void> saveAuthData(dynamic data) async {
    final secretBox = _authSecretBox;
    if (secretBox == null) return;
    // Store as a plain Map (JSON) to avoid requiring a Hive TypeAdapter
    if (data is AuthApiResModel) {
      await secretBox.put(StorageKeys.authData, data.toJson());
      final loginData = data.data;
      if (loginData != null) {
        if ((loginData.posToken ?? '').isNotEmpty) {
          await saveAuthToken(loginData.posToken!);
        }
        if ((loginData.refreshToken ?? '').isNotEmpty) {
          await saveRefreshToken(loginData.refreshToken!);
        }
        if ((loginData.tokenExpiresAt ?? '').isNotEmpty) {
          await saveTokenExpiresAt(loginData.tokenExpiresAt!);
        }
        if ((loginData.siteId ?? '').isNotEmpty) {
          await saveSiteId(loginData.siteId!);
        }
        if ((loginData.restaurantName ?? '').isNotEmpty) {
          await saveRestaurantName(loginData.restaurantName!);
        }
        if ((loginData.userDetails?.email ?? '').isNotEmpty) {
          await saveLoggedInEmail(loginData.userDetails!.email!);
        }
        if (loginData.roles != null) {
          await saveRoles(loginData.roles!);
        }
        if (loginData.location != null && loginData.location!.isNotEmpty) {
          await saveLocations(loginData.location!);
        }
      }
    } else {
      // Fallback: store whatever was provided (defensive)
      await secretBox.put(StorageKeys.authData, data);
      if (data is Map && data['data'] is Map && data['data']['location'] is List) {
        try {
          final locs = (data['data']['location'] as List)
              .map((e) => Location.fromJson(Map<String, dynamic>.from(e as Map)))
              .toList();
          await saveLocations(locs);
        } catch (_) {}
      }
    }
  }

  static AuthApiResModel? getAuthData() {
    final raw =
        _authSecretBox?.get(StorageKeys.authData) ??
        _safePosBox?.get(StorageKeys.authData);
    if (raw == null) return null;
    // If the stored value is already the model (unlikely), return it.
    if (raw is AuthApiResModel) return raw;
    // If it's a Map (stored JSON), deep convert and deserialize.
    if (raw is Map) {
      try {
        final casted = _deepCast(raw);
        if (casted is Map<String, dynamic>) {
          return AuthApiResModel.fromJson(casted);
        }
        return AuthApiResModel.fromJson(
          Map<String, dynamic>.from(casted as Map),
        );
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[HiveService] Failed to parse authData: $e');
        }
        return null;
      }
    }
    return null;
  }

  static Future<void> clearAuthData() async {
    await _authSecretBox?.delete(StorageKeys.token);
    await _authSecretBox?.delete(StorageKeys.refreshToken);
    await _authSecretBox?.delete(StorageKeys.tokenExpiresAt);
    await _authSecretBox?.delete(StorageKeys.siteId);
    await _authSecretBox?.delete(StorageKeys.restaurantName);
    await _authSecretBox?.delete(StorageKeys.authRoles);
    await _authSecretBox?.delete(StorageKeys.activeRole);
    await _authSecretBox?.delete(StorageKeys.loggedInEmail);
    await _authSecretBox?.delete(StorageKeys.authData);
    await _safePosBox?.delete(StorageKeys.token);
    await _safePosBox?.delete(StorageKeys.authData);
  }

  /// Full dynamic display name of the currently logged-in staff / waiter.
  static String? getUserFullName() {
    try {
      final userDetails = getAuthData()?.data?.userDetails;
      if (userDetails != null) {
        final parts = [userDetails.firstName, userDetails.lastName]
            .where((s) => s != null && s.trim().isNotEmpty)
            .join(' ')
            .trim();
        if (parts.isNotEmpty) return parts;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Whether the signed-in restaurant requires KOT creation before billing.
  static bool isKotNeeded() {
    try {
      return getAuthData()?.data?.userDetails?.isKotNeeded ?? true;
    } catch (_) {
      return true;
    }
  }

  // User ID Management (Updated methods using both posBox and authBox)
  static String? getUserId() {
    try {
      return _safePosBox?.get(StorageKeys.userId);
    } catch (_) {
      return null;
    }
  }

  static void setUserId(String userId) {
    _safePosBox?.put(StorageKeys.userId, userId);
  }

  // Legacy hardcoded waiter GUID that previously belonged to a single staff profile
  static const String _legacyHardcodedWaiterId =
      'cceb307f-2f01-4e0e-8f28-e07ba8e941ac';

  // Waiter ID Management (Updated methods using both posBox and authBox)
  static String? getWaiterId() {
    try {
      final stored = _safePosBox?.get(StorageKeys.waiterId)?.toString();
      final userId = getUserId();
      if (stored == null || stored.isEmpty) return userId;
      if (stored.toLowerCase() == _legacyHardcodedWaiterId &&
          userId != null &&
          userId.isNotEmpty &&
          userId.toLowerCase() != _legacyHardcodedWaiterId) {
        return userId;
      }
      return stored;
    } catch (_) {
      return null;
    }
  }

  static void setWaiterId(String waiterId) {
    _safePosBox?.put(StorageKeys.waiterId, waiterId);
  }

  // Outlet ID Management
  static int? getOutletId() {
    try {
      return _safePosBox?.get(StorageKeys.outletId);
    } catch (_) {
      return null;
    }
  }

  static void setOutletId(int outletId) {
    _safePosBox?.put(StorageKeys.outletId, outletId);
    _safePosBox?.put(StorageKeys.selectedLocationId, outletId);
  }

  // Location Management
  static int? getSelectedLocationId() {
    try {
      return _safePosBox?.get(StorageKeys.selectedLocationId) ?? getOutletId();
    } catch (_) {
      return null;
    }
  }

  static Future<void> setSelectedLocationId(int locationId) async {
    await _safePosBox?.put(StorageKeys.selectedLocationId, locationId);
    setOutletId(locationId);
  }

  static String? getSelectedLocationName() {
    try {
      return _safePosBox?.get(StorageKeys.selectedLocationName);
    } catch (_) {
      return null;
    }
  }

  static Future<void> setSelectedLocationName(String locationName) async {
    await _safePosBox?.put(StorageKeys.selectedLocationName, locationName);
  }

  // KDS State Persistence (Tab Index & Status Filter)
  static int? getKdsSelectedTabIndex() {
    final val = posBox.get(StorageKeys.kdsSelectedTabIndex);
    if (val is int) return val;
    if (val is num) return val.toInt();
    if (val is String) return int.tryParse(val);
    return null;
  }

  static Future<void> setKdsSelectedTabIndex(int index) async {
    await posBox.put(StorageKeys.kdsSelectedTabIndex, index);
  }

  static String? getKdsSelectedStatusFilter() {
    final val = posBox.get(StorageKeys.kdsSelectedStatusFilter);
    return val is String && val.isNotEmpty ? val : null;
  }

  static Future<void> setKdsSelectedStatusFilter(String filter) async {
    await posBox.put(StorageKeys.kdsSelectedStatusFilter, filter);
  }

  /// Saves the list of Location objects into a dedicated database key in Hive.
  static Future<void> saveLocations(List<Location> locations) async {
    try {
      final list = locations.map((loc) => loc.toJson()).toList();
      await _authSecretBox?.put(StorageKeys.locations, list);
      await _safePosBox?.put(StorageKeys.locations, list);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[HiveService] Failed to save locations: $e');
      }
    }
  }

  /// Fetches locations from the local database.
  /// Deduplicates across both dedicated `StorageKeys.locations` and `authData`
  /// by `locationId` so no location is ever omitted.
  static List<Location> getLocations() {
    final Map<int, Location> locationMap = {};

    // 1. Populate from dedicated locations cache
    try {
      final raw =
          _authSecretBox?.get(StorageKeys.locations) ??
          _safePosBox?.get(StorageKeys.locations);
      if (raw is List && raw.isNotEmpty) {
        final casted = _deepCast(raw) as List;
        for (final item in casted) {
          if (item is Map<String, dynamic>) {
            final loc = Location.fromJson(item);
            if (loc.locationId != null) {
              locationMap[loc.locationId!] = loc;
            }
          } else if (item is Map) {
            final loc = Location.fromJson(Map<String, dynamic>.from(item));
            if (loc.locationId != null) {
              locationMap[loc.locationId!] = loc;
            }
          }
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[HiveService] Error reading dedicated locations: $e');
      }
    }

    // 2. Supplement from authData in case additional locations are present
    final authData = getAuthData();
    final authLocations = authData?.data?.location ?? [];
    for (final loc in authLocations) {
      if (loc.locationId != null && !locationMap.containsKey(loc.locationId)) {
        locationMap[loc.locationId!] = loc;
      }
    }

    return locationMap.values.toList();
  }

  /// Wipes all user-specific and company-specific data from Hive upon logout or uninstall.
  static Future<void> clearAllUserData() async {
    try {
      await clearAuthData();
      if (Hive.isBoxOpen(_secureAuthBoxName)) {
        await Hive.box(_secureAuthBoxName).clear();
      }
      final pBox = _safePosBox;
      if (pBox != null) {
        await pBox.delete(StorageKeys.userId);
        await pBox.delete(StorageKeys.waiterId);
        await pBox.delete(StorageKeys.outletId);
        await pBox.delete(StorageKeys.selectedLocationName);
        await pBox.delete(StorageKeys.selectedLocationId);
        await pBox.delete(StorageKeys.locations);
        await pBox.delete(StorageKeys.kdsSelectedTabIndex);
        await pBox.delete(StorageKeys.kdsSelectedStatusFilter);
        await pBox.delete(StorageKeys.companySiteUrl);
        await pBox.delete(StorageKeys.isChefLoggedIn);
        await pBox.delete(StorageKeys.taxData);
        await pBox.delete(StorageKeys.taxDataTimestamp);
        await pBox.delete(StorageKeys.companyInfo);
      }
      if (Hive.isBoxOpen(_tablesBoxName)) await tablesBox.clear();
      if (Hive.isBoxOpen(_ordersBoxName)) await ordersBox.clear();
      if (Hive.isBoxOpen(_syncBoxName)) await syncBox.clear();
      if (kDebugMode) {
        debugPrint('[HiveService] All local user data cleared completely');
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[HiveService] Error clearing all user data: $e');
      }
    }
  }

  // Company Site URL Management
  static String? getCompanySiteUrl() {
    return _safePosBox?.get(StorageKeys.companySiteUrl);
  }

  static void setCompanySiteUrl(String companySiteUrl) {
    _safePosBox?.put(StorageKeys.companySiteUrl, companySiteUrl);
  }

  static void clearCompanySiteUrl() {
    _safePosBox?.delete(StorageKeys.companySiteUrl);
  }

  // Chef Session Management
  static Future<void> setChefSession(bool isChef) async {
    await _safePosBox?.put(StorageKeys.isChefLoggedIn, isChef);
  }

  static bool isChefLoggedIn() {
    return _safePosBox?.get(StorageKeys.isChefLoggedIn, defaultValue: false) ==
        true;
  }

  static Future<void> clearChefSession() async {
    await _safePosBox?.delete(StorageKeys.isChefLoggedIn);
  }

  // Tax Data Management
  static void saveTaxData(Map<String, dynamic> taxData) {
    posBox.put(StorageKeys.taxData, taxData);
    posBox.put(
      StorageKeys.taxDataTimestamp,
      DateTime.now().millisecondsSinceEpoch,
    );
  }

  static Map<String, dynamic>? getTaxData() {
    // Hive hands back a raw Map<dynamic, dynamic> on read, not the
    // Map<String, dynamic> that was actually put() in — an unguarded return
    // here throws "type '_Map<dynamic, dynamic>' is not a subtype of type
    // 'Map<String, dynamic>?'" the moment cached data exists (i.e. every
    // time but the very first, data-free call), unhandled, from inside
    // TaxProvider.initializeTaxData's synchronous debug call. That silently
    // aborted the whole tax fetch on the bill screen until the user hit
    // Retry, which is why tax sometimes only ever loaded after a manual tap.
    final raw = posBox.get(StorageKeys.taxData);
    if (raw == null) return null;
    return Map<String, dynamic>.from(raw as Map);
  }

  static DateTime? getTaxDataTimestamp() {
    final timestamp = posBox.get(StorageKeys.taxDataTimestamp);
    return timestamp != null
        ? DateTime.fromMillisecondsSinceEpoch(timestamp)
        : null;
  }

  static void clearTaxData() {
    posBox.delete(StorageKeys.taxData);
    posBox.delete(StorageKeys.taxDataTimestamp);
  }

  // Company Info (name, address, GST number, currency) — fetched once after
  // login via Setting/GetCompanyInfo and cached so it survives without a
  // fresh call on every app start.
  static void saveCompanyInfo(Map<String, dynamic> companyInfo) {
    posBox.put(StorageKeys.companyInfo, companyInfo);
  }

  static Map<String, dynamic>? getCompanyInfo() {
    final raw = posBox.get(StorageKeys.companyInfo);
    if (raw == null) return null;
    return Map<String, dynamic>.from(raw as Map);
  }

  /// Tenant company ID, distinct from location/outlet ID.
  static int? getCompanyId() {
    try {
      final userDetails = getAuthData()?.data?.userDetails;
      if (userDetails?.companyId != null &&
          userDetails!.companyId! > 0 &&
          userDetails.companyId! < 1000) {
        return userDetails.companyId;
      }
      final compInfo = getCompanyInfo();
      if (compInfo != null && compInfo['companyId'] != null) {
        final cid = (compInfo['companyId'] is num)
            ? (compInfo['companyId'] as num).toInt()
            : int.tryParse(compInfo['companyId'].toString());
        if (cid != null && cid > 0 && cid < 1000) {
          return cid;
        }
      }
    } catch (e) {
      debugPrint('[HiveService] Error getting companyId: $e');
    }
    return null;
  }

  static bool isTaxDataExpired({int maxAgeHours = 24}) {
    final timestamp = getTaxDataTimestamp();
    if (timestamp == null) return true;

    final now = DateTime.now();
    final difference = now.difference(timestamp);
    return difference.inHours > maxAgeHours;
  }

  // Sync queue management
  static Future<void> _addToSyncQueue(String action, String entityId) async {
    final syncItem = {
      'action': action,
      'entityId': entityId,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
      'synced': false,
    };
    await syncBox.put('${action}_$entityId', syncItem);
  }

  static List<Map<dynamic, dynamic>> getUnsyncedItems() {
    return syncBox.values
        .cast<Map<dynamic, dynamic>>()
        .where((item) => item['synced'] == false)
        .toList();
  }

  static Future<void> markAsSynced(String key) async {
    final item = syncBox.get(key);
    if (item != null) {
      item['synced'] = true;
      await syncBox.put(key, item);
    }
  }

  // Order-wise cart and bill storage.
  //
  // These are keyed by orderId, not tableId. One table can host several
  // simultaneous orders — separate groups sharing a large table, each with its
  // own bill (OrderHead.OrderChannelId is many-to-one). Keying by table gave
  // those groups a single shared cart and a single shared bill id, so the
  // second group's bill silently overwrote the first's.
  static String _normId(String id) => id.trim().toLowerCase();

  static Future<void> saveOrderCart(
    String orderId,
    Map<String, dynamic> cartData,
  ) async {
    try {
      final norm = _normId(orderId);
      if (norm.isEmpty) return;
      await posBox.put('cart_$norm', cartData);
    } catch (e) {
      debugPrint('Error saving order cart: $e');
    }
  }

  static Map<String, dynamic>? getOrderCart(String orderId) {
    try {
      final norm = _normId(orderId);
      if (norm.isEmpty) return null;
      final data = posBox.get('cart_$norm') ?? posBox.get('cart_$orderId');
      if (data != null && data is Map) {
        return Map<String, dynamic>.from(data);
      }
    } catch (e) {
      debugPrint('Error getting order cart: $e');
    }
    return null;
  }

  static Future<void> clearOrderCart(String orderId) async {
    try {
      final norm = _normId(orderId);
      if (norm.isNotEmpty) {
        await posBox.delete('cart_$norm');
      }
      await posBox.delete('cart_$orderId');
    } catch (e) {
      debugPrint('Error clearing order cart: $e');
    }
  }

  static Future<void> saveOrderBillId(String orderId, String billId) async {
    try {
      final norm = _normId(orderId);
      if (norm.isEmpty) return;
      await posBox.put('bill_id_$norm', billId);
      debugPrint('Saved bill ID for order $norm: $billId');
    } catch (e) {
      debugPrint('Error saving order bill ID: $e');
    }
  }

  static Future<void> markOrderSettled(String orderId) async {
    try {
      final clean = orderId.trim().toLowerCase();
      if (clean.isEmpty) return;
      await posBox.put('settled_order_$clean', true);
      debugPrint('[HiveService] Marked order settled: $clean');
    } catch (e) {
      debugPrint('[HiveService] Error marking order settled: $e');
    }
  }

  static bool isOrderSettled(String orderId) {
    try {
      final clean = orderId.trim().toLowerCase();
      if (clean.isEmpty) return false;
      return posBox.get('settled_order_$clean') == true ||
          posBox.get('settled_order_$orderId') == true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> markOrderDeleted(String orderId) async {
    try {
      final clean = orderId.trim().toLowerCase();
      if (clean.isEmpty) return;
      await posBox.put('deleted_order_$clean', true);
      debugPrint('[HiveService] Marked order deleted: $clean');
    } catch (e) {
      debugPrint('[HiveService] Error marking order deleted: $e');
    }
  }

  static bool isOrderDeleted(String orderId) {
    try {
      final clean = orderId.trim().toLowerCase();
      if (clean.isEmpty) return false;
      return posBox.get('deleted_order_$clean') == true ||
          posBox.get('deleted_order_$orderId') == true;
    } catch (_) {
      return false;
    }
  }

  static String? getOrderBillId(String orderId) {
    try {
      final norm = _normId(orderId);
      final billId = (norm.isNotEmpty ? posBox.get('bill_id_$norm') : null) ??
          posBox.get('bill_id_$orderId');
      if (billId != null && billId is String && billId.isNotEmpty) {
        return billId;
      }
    } catch (e) {
      debugPrint('Error getting order bill ID: $e');
    }
    return null;
  }

  static Future<void> saveBillTimestamp(String identifier, DateTime timestamp) async {
    try {
      if (identifier.trim().isEmpty) return;
      final clean = identifier.replaceAll('#', '').trim();
      await posBox.put('bill_time_$clean', timestamp.toIso8601String());
      debugPrint('[HiveService] Saved bill timestamp for $clean: $timestamp');
    } catch (e) {
      debugPrint('[HiveService] Error saving bill timestamp: $e');
    }
  }

  static Future<void> saveKotNote(String identifier, String note) async {
    try {
      if (identifier.trim().isEmpty || note.trim().isEmpty) return;
      final clean = identifier.replaceAll('#', '').trim();
      await posBox.put('kot_note_$clean', note.trim());
      debugPrint('[HiveService] Saved KOT note for $clean: $note');
    } catch (e) {
      debugPrint('[HiveService] Error saving KOT note: $e');
    }
  }

  static Future<void> saveOrderKotNumber(String orderId, String kotNo) async {
    try {
      final norm = _normId(orderId);
      if (norm.isEmpty || kotNo.trim().isEmpty) return;
      final cleanKot = kotNo.trim();
      await posBox.put('order_kot_no_$norm', cleanKot);
      debugPrint('[HiveService] Saved KOT number for order $norm: $cleanKot');
    } catch (e) {
      debugPrint('[HiveService] Error saving KOT number for order: $e');
    }
  }

  static String? getOrderKotNumber(String orderId) {
    try {
      final norm = _normId(orderId);
      if (norm.isEmpty) return null;
      final val = posBox.get('order_kot_no_$norm') ??
          posBox.get('order_kot_no_${orderId.trim()}');
      return (val is String && val.isNotEmpty) ? val : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearOrderKotNumber(String orderId) async {
    try {
      final norm = _normId(orderId);
      if (norm.isNotEmpty) {
        await posBox.delete('order_kot_no_$norm');
      }
      if (orderId.trim().isNotEmpty) {
        await posBox.delete('order_kot_no_${orderId.trim()}');
      }
    } catch (_) {}
  }

  static Future<void> saveCustomerName(String identifier, String name) async {
    try {
      if (identifier.trim().isEmpty || name.trim().isEmpty) return;
      final clean = identifier.replaceAll('#', '').trim().toLowerCase();
      await posBox.put('cust_name_$clean', name.trim());
      debugPrint('[HiveService] Saved customer name for $clean: $name');
    } catch (e) {
      debugPrint('[HiveService] Error saving customer name: $e');
    }
  }

  static String? getCustomerName(String identifier) {
    try {
      if (identifier.trim().isEmpty) return null;
      final raw = identifier.replaceAll('#', '').trim();
      final norm = raw.toLowerCase();
      final name = posBox.get('cust_name_$norm') ?? posBox.get('cust_name_$raw');
      if (name != null && name is String && name.trim().isNotEmpty) {
        return name.trim();
      }
    } catch (e) {
      debugPrint('[HiveService] Error getting customer name: $e');
    }
    return null;
  }

  static String? getKotNote(String identifier) {
    try {
      if (identifier.trim().isEmpty) return null;
      final clean = identifier.replaceAll('#', '').trim();
      final note = posBox.get('kot_note_$clean');
      if (note != null && note is String && note.trim().isNotEmpty) {
        return note.trim();
      }
    } catch (e) {
      debugPrint('[HiveService] Error getting KOT note: $e');
    }
    return null;
  }

  static DateTime? getBillTimestamp(String identifier) {
    try {
      if (identifier.trim().isEmpty) return null;
      final clean = identifier.replaceAll('#', '').trim();
      final raw = posBox.get('bill_time_$clean');
      if (raw is String && raw.isNotEmpty) {
        return DateTime.tryParse(raw)?.toLocal();
      }
    } catch (e) {
      debugPrint('[HiveService] Error getting bill timestamp: $e');
    }
    return null;
  }

  /// Persists the exact time an order was created/reserved so "Reserved at"
  /// displays the real creation time across dialog reopens instead of "now".
  static Future<void> saveOrderTimestamp(
    String identifier,
    DateTime timestamp,
  ) async {
    try {
      final clean = identifier.replaceAll('#', '').trim();
      if (clean.isEmpty) return;
      final norm = clean.toLowerCase();
      final iso = timestamp.toIso8601String();
      await posBox.put('order_time_$norm', iso);
      if (clean != norm) {
        await posBox.put('order_time_$clean', iso);
      }
      debugPrint('[HiveService] Saved order timestamp for $norm: $timestamp');
    } catch (e) {
      debugPrint('[HiveService] Error saving order timestamp: $e');
    }
  }

  static DateTime? getOrderTimestamp(String identifier) {
    try {
      final clean = identifier.replaceAll('#', '').trim();
      if (clean.isEmpty) return null;
      final norm = clean.toLowerCase();
      final raw = posBox.get('order_time_$norm') ?? posBox.get('order_time_$clean');
      if (raw is String && raw.isNotEmpty) {
        return DateTime.tryParse(raw)?.toLocal();
      }
    } catch (e) {
      debugPrint('[HiveService] Error getting order timestamp: $e');
    }
    return null;
  }

  static Future<void> clearOrderTimestamp(String identifier) async {
    try {
      final clean = identifier.replaceAll('#', '').trim();
      if (clean.isEmpty) return;
      final norm = clean.toLowerCase();
      await posBox.delete('order_time_$norm');
      if (clean != norm) {
        await posBox.delete('order_time_$clean');
      }
    } catch (_) {}
  }

  static Future<void> saveOrderNo(String identifier, String orderNo) async {
    try {
      if (identifier.trim().isEmpty || orderNo.trim().isEmpty) return;
      final clean = identifier.replaceAll('#', '').trim().toLowerCase();
      await posBox.put('order_no_$clean', orderNo.trim());
      debugPrint('[HiveService] Saved order number for $clean: $orderNo');
    } catch (e) {
      debugPrint('[HiveService] Error saving order number: $e');
    }
  }

  static String? getOrderNo(String identifier) {
    try {
      if (identifier.trim().isEmpty) return null;
      final raw = identifier.replaceAll('#', '').trim();
      final norm = raw.toLowerCase();
      final no = posBox.get('order_no_$norm') ?? posBox.get('order_no_$raw');
      if (no != null && no is String && no.trim().isNotEmpty) {
        return no.trim();
      }
    } catch (e) {
      debugPrint('[HiveService] Error getting order number: $e');
    }
    return null;
  }

  static Future<void> clearOrderBillId(String orderId) async {
    try {
      final norm = _normId(orderId);
      if (norm.isNotEmpty) {
        await posBox.delete('bill_id_$norm');
      }
      await posBox.delete('bill_id_$orderId');
      debugPrint('Cleared bill ID for order $orderId');
    } catch (e) {
      debugPrint('Error clearing order bill ID: $e');
    }
  }

  // Defensive per-bill payment ledger (used only as a fallback when
  // Order/GetPaymentDtByBillId and getBillDetailByBillId.paymentDetail return
  // empty arrays despite a confirmed createBill / SavePayment call).
  // Server rows always take precedence and overwrite this cache when non-empty.
  static Future<void> recordBillPayments(
    String billId,
    List<Map<String, dynamic>> rows,
  ) async {
    try {
      final norm = _normId(billId);
      if (norm.isEmpty || rows.isEmpty) return;
      final existing = getRecordedBillPayments(norm);
      final updated = <Map<String, dynamic>>[
        ...existing,
        ...rows.map((r) => Map<String, dynamic>.from(r)),
      ];
      await _safePosBox?.put('bill_payments_$norm', updated);
      debugPrint(
        '[HiveService] Recorded ${rows.length} payment row(s) for bill $norm '
        '(total cached: ${updated.length})',
      );
    } catch (e) {
      debugPrint('[HiveService] Error recording bill payments: $e');
    }
  }

  static Future<void> syncBillPaymentsFromServer(
    String billId,
    List<Map<String, dynamic>> serverRows,
  ) async {
    try {
      final norm = _normId(billId);
      if (norm.isEmpty || serverRows.isEmpty) return;
      await _safePosBox?.put(
        'bill_payments_$norm',
        serverRows.map((r) => Map<String, dynamic>.from(r)).toList(),
      );
    } catch (e) {
      debugPrint('[HiveService] Error syncing bill payments: $e');
    }
  }

  static List<Map<String, dynamic>> getRecordedBillPayments(String billId) {
    try {
      final norm = _normId(billId);
      if (norm.isEmpty) return const <Map<String, dynamic>>[];
      final raw =
          _safePosBox?.get('bill_payments_$norm') ??
          _safePosBox?.get('bill_payments_$billId');
      if (raw is List) {
        return raw
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList();
      }
    } catch (e) {
      debugPrint('[HiveService] Error reading bill payments: $e');
    }
    return const <Map<String, dynamic>>[];
  }

  static double getRecordedPaidAmount(String billId) {
    final rows = getRecordedBillPayments(billId);
    double sum = 0.0;
    for (final r in rows) {
      final amt = r['paymentAmount'];
      if (amt is num) {
        sum += amt.toDouble();
      } else if (amt is String) {
        sum += double.tryParse(amt.trim()) ?? 0.0;
      }
    }
    return sum;
  }

  /// Moves a cart/bill still stored under the old table-scoped key onto
  /// [orderId], once.
  ///
  /// Installs upgrading mid-service can have live carts and unsettled bills
  /// saved as `cart_<tableId>` / `bill_id_<tableId>`. Without this they would
  /// be invisible after the upgrade: the cart would look empty and the bill
  /// unsettleable, because nothing else can recover a bill id (the API's
  /// getOrderDetailById does not return one). Only fills gaps — an existing
  /// order-scoped value always wins — and drops the old key afterwards so the
  /// migration cannot run twice.
  static Future<void> migrateTableScopedData({
    required String tableId,
    required String orderId,
  }) async {
    if (tableId.isEmpty || orderId.isEmpty) return;
    try {
      final legacyCart = posBox.get('cart_$tableId');
      if (legacyCart != null) {
        if (posBox.get('cart_$orderId') == null) {
          await posBox.put('cart_$orderId', legacyCart);
          debugPrint('Migrated cart from table $tableId to order $orderId');
        }
        await posBox.delete('cart_$tableId');
      }

      final legacyBillId = posBox.get('bill_id_$tableId');
      if (legacyBillId != null) {
        if (posBox.get('bill_id_$orderId') == null) {
          await posBox.put('bill_id_$orderId', legacyBillId);
          debugPrint('Migrated bill ID from table $tableId to order $orderId');
        }
        await posBox.delete('bill_id_$tableId');
      }
    } catch (e) {
      debugPrint('Error migrating table-scoped data: $e');
    }
  }

  // Legacy methods for backward compatibility (temporarily kept)
  @Deprecated('Use saveTableBillId instead')
  static Future<void> saveTableBillAmount(
    String tableId,
    double billAmount,
  ) async {
    // This method is deprecated - use saveTableBillId instead
    debugPrint(
      'Warning: saveTableBillAmount is deprecated. Use saveTableBillId instead.',
    );
  }

  @Deprecated('Use getBillDetailByBillId API instead')
  static double? getTableBillAmount(String tableId) {
    // This method is deprecated - use getBillDetailByBillId API instead
    debugPrint(
      'Warning: getTableBillAmount is deprecated. Use getBillDetailByBillId API instead.',
    );
    return null;
  }

  @Deprecated('Use clearTableBillId instead')
  static Future<void> clearTableBillAmount(String tableId) async {
    // This method is deprecated - use clearTableBillId instead
    debugPrint(
      'Warning: clearTableBillAmount is deprecated. Use clearTableBillId instead.',
    );
  }

  // Permissions Management
  static bool hasCheckedInitialPermissions() {
    return posBox.get(
          StorageKeys.hasCheckedInitialPermissions,
          defaultValue: false,
        )
        as bool;
  }

  static Future<void> setInitialPermissionsChecked([
    bool checked = true,
  ]) async {
    await posBox.put(StorageKeys.hasCheckedInitialPermissions, checked);
  }

  // Utility method to clear all data (useful for logout)
  static Future<void> clearAllData() async {
    if (Hive.isBoxOpen(_secureAuthBoxName)) {
      await Hive.box(_secureAuthBoxName).clear();
    }
    if (Hive.isBoxOpen(_posBoxName)) await posBox.clear();
    if (Hive.isBoxOpen(_authBoxName)) await authBox.clear();
    if (Hive.isBoxOpen(_tablesBoxName)) await tablesBox.clear();
    if (Hive.isBoxOpen(_ordersBoxName)) await ordersBox.clear();
    if (Hive.isBoxOpen(_syncBoxName)) await syncBox.clear();
  }
}
