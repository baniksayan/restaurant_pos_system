import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:restaurant_pos_system/core/constants/app_strings.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/data/models/auth_api_res_model.dart';
import 'package:restaurant_pos_system/data/models/order_channel.dart';
import 'package:restaurant_pos_system/data/models/order_channel_types_model.dart';
import 'package:restaurant_pos_system/data/models/payment_mode_api_res_model.dart';
import 'package:restaurant_pos_system/data/models/create_order_head_request_model.dart';
import 'package:restaurant_pos_system/data/models/create_order_head_api_res_model.dart';
import 'package:restaurant_pos_system/data/models/create_kot_with_order_details_api_res_model.dart';
import 'package:restaurant_pos_system/data/models/bill_generation_models.dart';
import 'package:restaurant_pos_system/data/models/bill_details_response.dart'
    as bill_details;
import 'package:restaurant_pos_system/data/models/bill_details_response.dart'
    show BillDetailsResponse;
import 'package:restaurant_pos_system/data/models/day_summary_model.dart';
import 'package:restaurant_pos_system/data/models/menu_api_res_model.dart';
import 'package:restaurant_pos_system/data/models/order_channel_list_api_response_model.dart';
import 'package:restaurant_pos_system/data/models/order_detail_api_response_model.dart';
import 'package:restaurant_pos_system/data/models/pending_bill.dart';
import 'package:restaurant_pos_system/data/models/company_info_model.dart';
import '../../core/constants/api_constants.dart';
import '../../core/utils/connectivity_helper.dart';
import '../../core/utils/guid_helper.dart';

enum RefreshOutcome { refreshed, unauthorized, failed }

class ApiCallResult<T> {
  final bool isSuccess;
  final T? data;
  final String message;
  final int? statusCode;
  final bool isNetworkError;

  const ApiCallResult({
    required this.isSuccess,
    this.data,
    required this.message,
    this.statusCode,
    this.isNetworkError = false,
  });
}

class ApiService {
  ApiService._();

  static http.Client _httpClient = http.Client();
  static Future<bool> Function()? _connectivityChecker;
  static Future<RefreshOutcome>? _refreshInFlight;
  static String? _lastRefreshedFromToken;

  /// Registered at app startup by `AuthProvider` so any 401 refresh failure
  /// or 403 inactive-restaurant response signs the user out cleanly.
  static Future<void> Function(String reason)? onForcedLogout;

  /// Registered at app startup by `DayEndProvider` so any closed-day refusal
  /// updates the cached closed-day status immediately.
  static void Function(String? message)? onDayClosedRefusal;

  static void clearTokenRefreshCache() {
    _lastRefreshedFromToken = null;
  }

  @visibleForTesting
  static void setHttpClientForTesting(http.Client? client) {
    _httpClient = client ?? http.Client();
  }

  @visibleForTesting
  static void setConnectivityCheckerForTesting(
    Future<bool> Function()? checker,
  ) {
    _connectivityChecker = checker;
  }

  @visibleForTesting
  static void resetAuthStateForTesting() {
    _refreshInFlight = null;
    _lastRefreshedFromToken = null;
    onForcedLogout = null;
    onDayClosedRefusal = null;
    _httpClient = http.Client();
    _connectivityChecker = null;
  }

  static Map<String, String> _bearerHeaders([String? token]) {
    final effectiveToken =
        (token != null && token.isNotEmpty)
            ? token
            : HiveService.getAuthToken();
    return {
      'Accept': 'application/json',
      'Content-Type': 'application/json',
      if (effectiveToken.isNotEmpty) 'Authorization': 'Bearer $effectiveToken',
    };
  }

  static Map<String, String> _unauthenticatedHeaders() {
    return const {
      'Accept': 'application/json',
      'Content-Type': 'application/json',
    };
  }

  static String _extractErrorMessage(
    String rawBody, {
    required String fallback,
  }) {
    final trimmed = rawBody.trim();
    if (trimmed.isEmpty) return fallback;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map && decoded['message'] != null) {
        final msg = decoded['message'].toString().trim();
        if (msg.isNotEmpty) return msg;
      } else if (decoded is String && decoded.trim().isNotEmpty) {
        return decoded.trim();
      }
    } catch (_) {}
    return trimmed;
  }

  static bool _isPublicAuthEndpoint(String endpoint) {
    final lower = endpoint.toLowerCase();
    return lower == ApiConstants.lookupRestaurants.toLowerCase() ||
        lower == ApiConstants.login.toLowerCase();
  }

  static bool _isUnauthorizedResponse(http.Response response) {
    if (response.statusCode == 401) return true;
    if (response.statusCode == 200 && response.body.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map &&
            decoded['isSuccess'] == false &&
            (decoded['statusCode'] == 401 ||
                decoded['statusCode']?.toString() == '401')) {
          return true;
        }
      } catch (_) {}
    }
    return false;
  }

  static Future<http.Response> _sendPost(
    String endpoint,
    Map<String, dynamic> body, {
    required bool includeAuth,
    String? overrideToken,
    Duration timeout = const Duration(seconds: 30),
  }) {
    final uri = Uri.parse('${ApiConstants.baseUrl}$endpoint');
    final headers =
        includeAuth ? _bearerHeaders(overrideToken) : _unauthenticatedHeaders();
    return _httpClient
        .post(uri, headers: headers, body: json.encode(body))
        .timeout(timeout);
  }

  /// Sends a POST request with Bearer auth, proactive expiry check,
  /// single-flight 401 refresh + one retry, and 403 inactive-restaurant logout.
  static Future<http.Response?> _sendAuthenticatedPost(
    String endpoint,
    Map<String, dynamic> body, {
    String? overrideToken,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    final isPublic = _isPublicAuthEndpoint(endpoint);
    final storedToken = HiveService.getAuthToken();
    String? activeToken = overrideToken;

    if (!isPublic &&
        activeToken != null &&
        activeToken.isNotEmpty &&
        activeToken == _lastRefreshedFromToken &&
        storedToken.isNotEmpty &&
        storedToken != activeToken) {
      activeToken = storedToken;
    }

    final usesStoredToken =
        activeToken == null ||
        activeToken.isEmpty ||
        activeToken == storedToken;

    if (!isPublic &&
        usesStoredToken &&
        HiveService.isAccessTokenExpiredOrExpiringSoon() &&
        HiveService.getRefreshToken().isNotEmpty) {
      final outcome = await refreshTokenOnce(failedWithToken: storedToken);
      if (outcome == RefreshOutcome.unauthorized) {
        await onForcedLogout?.call(AppStrings.auth.pleaseSignInAgain);
        return null;
      }
      activeToken = HiveService.getAuthToken();
    }

    final sentToken =
        (activeToken != null && activeToken.isNotEmpty)
            ? activeToken
            : HiveService.getAuthToken();

    var response = await _sendPost(
      endpoint,
      body,
      includeAuth: !isPublic,
      overrideToken: sentToken,
      timeout: timeout,
    );

    if (!isPublic && _isUnauthorizedResponse(response)) {
      final outcome = await refreshTokenOnce(failedWithToken: sentToken);
      if (outcome == RefreshOutcome.refreshed) {
        final refreshedToken = HiveService.getAuthToken();
        response = await _sendPost(
          endpoint,
          body,
          includeAuth: true,
          overrideToken: refreshedToken,
          timeout: timeout,
        );
        if (_isUnauthorizedResponse(response)) {
          await onForcedLogout?.call(AppStrings.auth.pleaseSignInAgain);
        }
      } else if (outcome == RefreshOutcome.unauthorized) {
        await onForcedLogout?.call(AppStrings.auth.pleaseSignInAgain);
      }
    }

    if (!isPublic && response.statusCode == 403) {
      final msg = _extractErrorMessage(
        response.body,
        fallback: AppStrings.auth.restaurantInactive,
      );
      await onForcedLogout?.call(msg);
    }

    return response;
  }

  /// Single-flight token refresh: if several calls hit 401 simultaneously,
  /// only one `Auth/RefreshToken` request runs and every caller awaits it.
  static Future<RefreshOutcome> refreshTokenOnce({
    String? failedWithToken,
  }) async {
    if (failedWithToken != null && failedWithToken.isNotEmpty) {
      final latestToken = HiveService.getAuthToken();
      if (latestToken.isNotEmpty && latestToken != failedWithToken) {
        return RefreshOutcome.refreshed;
      }
    }

    if (_refreshInFlight != null) {
      return await _refreshInFlight!;
    }

    final future = _executeRefreshToken();
    _refreshInFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_refreshInFlight, future)) {
        _refreshInFlight = null;
      }
    }
  }

  static Future<RefreshOutcome> _executeRefreshToken() async {
    final storedRefresh = HiveService.getRefreshToken();
    final expiredOrCurrentToken = HiveService.getAuthToken();
    if (storedRefresh.isEmpty || expiredOrCurrentToken.isEmpty) {
      return RefreshOutcome.unauthorized;
    }

    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return RefreshOutcome.failed;

    try {
      final response = await _sendPost(
        ApiConstants.refreshToken,
        {'refreshToken': storedRefresh},
        includeAuth: true,
        overrideToken: expiredOrCurrentToken,
        timeout: const Duration(seconds: 20),
      );

      if (response.statusCode == 400 ||
          response.statusCode == 401 ||
          response.statusCode == 403) {
        return RefreshOutcome.unauthorized;
      }

      if (response.statusCode == 200 && response.body.trim().isNotEmpty) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          final parsed = RefreshTokenResponse.fromJson(decoded);
          if (parsed.isSuccess == true &&
              parsed.data != null &&
              parsed.data!.posToken.isNotEmpty &&
              parsed.data!.refreshToken.isNotEmpty) {
            _lastRefreshedFromToken = expiredOrCurrentToken;
            await HiveService.saveTokenPair(
              posToken: parsed.data!.posToken,
              refreshToken: parsed.data!.refreshToken,
              tokenExpiresAt: parsed.data!.tokenExpiresAt,
            );
            return RefreshOutcome.refreshed;
          }
          if (parsed.statusCode == 401 || parsed.isSuccess == false) {
            return RefreshOutcome.unauthorized;
          }
        }
      }

      if (kDebugMode) {
        debugPrint(
          '[Auth/RefreshToken] Unexpected status ${response.statusCode}: ${response.body}',
        );
      }
      return RefreshOutcome.failed;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[Auth/RefreshToken] Error: $e');
      }
      return RefreshOutcome.failed;
    }
  }

  /// Step 1 of sign-in: `POST api/Auth/LookupRestaurants` (no token).
  static Future<ApiCallResult<LookupRestaurantsResponse>> lookupRestaurants({
    required String email,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) {
      return ApiCallResult(
        isSuccess: false,
        message: AppStrings.auth.noConnection,
        isNetworkError: true,
      );
    }

    try {
      final response = await _sendPost(
        ApiConstants.lookupRestaurants,
        {'email': email.trim()},
        includeAuth: false,
      );

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          final parsed = LookupRestaurantsResponse.fromJson(decoded);
          if (parsed.isSuccess == true && parsed.data != null) {
            return ApiCallResult(
              isSuccess: true,
              data: parsed,
              message: parsed.message ?? '',
              statusCode: 200,
            );
          }
          return ApiCallResult(
            isSuccess: false,
            data: parsed,
            message: parsed.message?.trim().isNotEmpty == true
                ? parsed.message!.trim()
                : AppStrings.auth.somethingWentWrong,
            statusCode: 200,
          );
        }
      }

      if (response.statusCode == 400 || response.statusCode == 500) {
        if (kDebugMode) {
          debugPrint(
            '[Auth/LookupRestaurants] HTTP ${response.statusCode}: ${response.body}',
          );
        }
        return ApiCallResult(
          isSuccess: false,
          message: AppStrings.auth.somethingWentWrong,
          statusCode: response.statusCode,
        );
      }

      return ApiCallResult(
        isSuccess: false,
        message: _extractErrorMessage(
          response.body,
          fallback: AppStrings.auth.somethingWentWrong,
        ),
        statusCode: response.statusCode,
      );
    } on TimeoutException {
      return ApiCallResult(
        isSuccess: false,
        message: AppStrings.auth.noConnection,
        isNetworkError: true,
      );
    } on SocketException {
      return ApiCallResult(
        isSuccess: false,
        message: AppStrings.auth.noConnection,
        isNetworkError: true,
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[Auth/LookupRestaurants] Error: $e');
      }
      return ApiCallResult(
        isSuccess: false,
        message: AppStrings.auth.somethingWentWrong,
      );
    }
  }

  /// Step 2 of sign-in: `POST api/Auth/Login` (no token).
  static Future<ApiCallResult<AuthApiResModel>> login({
    required String email,
    required String password,
    String? siteId,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) {
      return ApiCallResult(
        isSuccess: false,
        message: AppStrings.auth.noConnection,
        isNetworkError: true,
      );
    }

    try {
      final response = await _sendPost(
        ApiConstants.login,
        {
          'email': email.trim(),
          'password': password,
          'siteId': (siteId != null && siteId.trim().isNotEmpty)
              ? siteId.trim()
              : null,
        },
        includeAuth: false,
      );

      if (response.statusCode == 403) {
        return ApiCallResult(
          isSuccess: false,
          message: _extractErrorMessage(
            response.body,
            fallback: AppStrings.auth.restaurantInactive,
          ),
          statusCode: 403,
        );
      }

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          final parsed = AuthApiResModel.fromJson(decoded);
          if (parsed.isSuccess == true && parsed.data != null) {
            return ApiCallResult(
              isSuccess: true,
              data: parsed,
              message: parsed.message ?? '',
              statusCode: 200,
            );
          }
          return ApiCallResult(
            isSuccess: false,
            data: parsed,
            message: parsed.message?.trim().isNotEmpty == true
                ? parsed.message!.trim()
                : AppStrings.auth.couldNotSignIn,
            statusCode: 200,
          );
        }
      }

      if (response.statusCode == 400 || response.statusCode == 500) {
        if (kDebugMode) {
          debugPrint(
            '[Auth/Login] HTTP ${response.statusCode}: ${response.body}',
          );
        }
        return ApiCallResult(
          isSuccess: false,
          message: AppStrings.auth.somethingWentWrong,
          statusCode: response.statusCode,
        );
      }

      return ApiCallResult(
        isSuccess: false,
        message: _extractErrorMessage(
          response.body,
          fallback: AppStrings.auth.couldNotSignIn,
        ),
        statusCode: response.statusCode,
      );
    } on TimeoutException {
      return ApiCallResult(
        isSuccess: false,
        message: AppStrings.auth.noConnection,
        isNetworkError: true,
      );
    } on SocketException {
      return ApiCallResult(
        isSuccess: false,
        message: AppStrings.auth.noConnection,
        isNetworkError: true,
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[Auth/Login] Error: $e');
      }
      return ApiCallResult(
        isSuccess: false,
        message: AppStrings.auth.couldNotSignIn,
      );
    }
  }

  /// Lists the restaurants the signed-in person can use (`POST api/Auth/MyRestaurants`).
  static Future<ApiCallResult<MyRestaurantsResponse>> myRestaurants() async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) {
      return ApiCallResult(
        isSuccess: false,
        message: AppStrings.auth.noConnection,
        isNetworkError: true,
      );
    }

    try {
      final response = await _sendAuthenticatedPost(
        ApiConstants.myRestaurants,
        const {},
      );
      if (response == null) {
        return ApiCallResult(
          isSuccess: false,
          message: AppStrings.auth.noConnection,
          isNetworkError: true,
        );
      }

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          final parsed = MyRestaurantsResponse.fromJson(decoded);
          if (parsed.isSuccess == true) {
            return ApiCallResult(
              isSuccess: true,
              data: parsed,
              message: parsed.message ?? '',
              statusCode: 200,
            );
          }
          return ApiCallResult(
            isSuccess: false,
            data: parsed,
            message: parsed.message?.trim().isNotEmpty == true
                ? parsed.message!.trim()
                : AppStrings.auth.somethingWentWrong,
            statusCode: 200,
          );
        }
      }

      if (response.statusCode == 401) {
        return ApiCallResult(
          isSuccess: false,
          message: AppStrings.auth.pleaseSignInAgain,
          statusCode: 401,
        );
      }

      if (response.statusCode == 403) {
        return ApiCallResult(
          isSuccess: false,
          message: _extractErrorMessage(
            response.body,
            fallback: AppStrings.auth.restaurantInactive,
          ),
          statusCode: 403,
        );
      }

      return ApiCallResult(
        isSuccess: false,
        message: AppStrings.auth.somethingWentWrong,
        statusCode: response.statusCode,
      );
    } on TimeoutException {
      return ApiCallResult(
        isSuccess: false,
        message: AppStrings.auth.noConnection,
        isNetworkError: true,
      );
    } on SocketException {
      return ApiCallResult(
        isSuccess: false,
        message: AppStrings.auth.noConnection,
        isNetworkError: true,
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[Auth/MyRestaurants] Error: $e');
      }
      return ApiCallResult(
        isSuccess: false,
        message: AppStrings.auth.somethingWentWrong,
      );
    }
  }

  /// Signs out on the server (`POST api/Auth/Logout`). Accepts an expired token.
  /// Callers must always wipe local tokens/storage afterwards, even on failure.
  static Future<LogoutResponse?> logout({String? refreshToken}) async {
    final tokenToSend = HiveService.getAuthToken();
    final refreshToSend = refreshToken ?? HiveService.getRefreshToken();
    if (tokenToSend.isEmpty && refreshToSend.isEmpty) return null;

    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final response = await _sendPost(
        ApiConstants.logout,
        {'refreshToken': refreshToSend},
        includeAuth: tokenToSend.isNotEmpty,
        overrideToken: tokenToSend,
        timeout: const Duration(seconds: 8),
      );

      if (response.statusCode == 200 && response.body.trim().isNotEmpty) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          return LogoutResponse.fromJson(decoded);
        }
      }
      return null;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[Auth/Logout] Error (local session still cleared): $e');
      }
      return null;
    }
  }

  static Map<String, String> _xAccessHeaders() {
    return {
      'Accept': 'application/json',
      'x-access-token': HiveService.getAuthToken(),
    };
  }

  /// Generic GET request method
  static Future<dynamic>? apiGet(String endpoint) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final response = await http.get(
        Uri.parse(ApiConstants.baseUrl + endpoint),
        headers: _xAccessHeaders(),
      );

      final responseBody = jsonDecode(response.body.toString());

      // Handle bad gateway
      if (response.statusCode == 502 && kDebugMode) {
        debugPrint('Bad Gateway Error for endpoint: $endpoint');
      }

      // Handle unauthorized access
      if (responseBody['error'] == 2 &&
          responseBody['message'] == "Unauthorized access token") {
        debugPrint('Unauthorized access for endpoint: $endpoint');
        // Navigate to login screen if needed
      }

      if (kDebugMode) {
        debugPrint('$endpoint API Response: ${response.body}');
      }

      return responseBody;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('API GET Error for $endpoint: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Generic POST request method with raw body, Bearer auth, single-flight
  /// 401 refresh + retry, and 403 inactive-restaurant logout handling.
  static Future<dynamic>? apiRequestHttpRawBody(
    String endpoint,
    Map<String, dynamic> body, {
    String method = 'POST',
    String? overrideToken,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      http.Response? response;
      if (method.toUpperCase() == 'POST') {
        response = await _sendAuthenticatedPost(
          endpoint,
          body,
          overrideToken: overrideToken,
          timeout: timeout,
        );
      } else {
        final headers = _bearerHeaders(overrideToken);
        final request = http.Request(
          method,
          Uri.parse(ApiConstants.baseUrl + endpoint),
        );
        request.body = json.encode(body);
        request.headers.addAll(headers);
        final streamedResponse = await _httpClient.send(request).timeout(timeout);
        response = await http.Response.fromStream(streamedResponse);
      }

      if (response == null) return null;

      final responseString = utf8.decode(
        response.bodyBytes,
        allowMalformed: true,
      );

      dynamic jsonData;
      try {
        if (responseString.trim().isEmpty) {
          if (kDebugMode) {
            debugPrint(
              'Empty response body for endpoint: $endpoint (status: ${response.statusCode})',
            );
          }

          if (response.statusCode >= 200 && response.statusCode < 300) {
            jsonData = {
              'isSuccess': true,
              'message': '',
              'data': {},
              'statusCode': response.statusCode,
            };
          } else {
            jsonData = {
              'isSuccess': false,
              'message':
                  response.statusCode == 400 || response.statusCode == 500
                      ? AppStrings.auth.somethingWentWrong
                      : 'Empty response body',
              'data': {},
              'statusCode': response.statusCode,
            };
          }
        } else {
          try {
            jsonData = jsonDecode(responseString);
          } catch (e) {
            if (kDebugMode) {
              debugPrint(
                'Response not JSON for $endpoint (status ${response.statusCode}): $responseString',
              );
            }

            if (response.statusCode >= 200 && response.statusCode < 300) {
              jsonData = {
                'isSuccess': true,
                'message': responseString,
                'data': {},
                'statusCode': response.statusCode,
              };
            } else {
              jsonData = {
                'isSuccess': false,
                'message':
                    response.statusCode == 400 || response.statusCode == 500
                        ? AppStrings.auth.somethingWentWrong
                        : responseString,
                'data': {},
                'statusCode': response.statusCode,
              };
            }
          }
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Failed to parse JSON response for $endpoint: $e');
          debugPrint('Raw response: "$responseString"');
        }
        return null;
      }

      if (response.statusCode == 400 || response.statusCode == 500) {
        if (kDebugMode) {
          debugPrint(
            'HTTP ${response.statusCode} for $endpoint: $responseString',
          );
        }
        if (jsonData is Map<String, dynamic>) {
          jsonData['isSuccess'] = false;
          jsonData['statusCode'] = response.statusCode;
          final existingMsg = (jsonData['message'] ?? '').toString().trim();
          if (existingMsg.isEmpty) {
            jsonData['message'] = AppStrings.auth.somethingWentWrong;
          }
        }
      }

      if (jsonData is Map<String, dynamic> && jsonData['isSuccess'] != true) {
        final msg = (jsonData['message'] ?? '').toString().trim();
        if (msg.toLowerCase().contains('day is closed')) {
          onDayClosedRefusal?.call(msg);
        }
      }

      if (response.statusCode == 502 && kDebugMode) {
        debugPrint('Bad Gateway Error for endpoint: $endpoint');
      }

      if (kDebugMode) {
        debugPrint('$endpoint API Response: $jsonData');
      }

      return jsonData;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('API Error in $endpoint: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Get Order Channel Types (`Setting/GetOrderChannelTypes`).
  ///
  /// The backend takes `{}` and returns the tenant's configured channel types.
  static Future<OrderChannelTypesModel?> getOrderChannelTypes({
    int? companyId,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final Map<String, dynamic> requestBody = <String, dynamic>{};

      if (kDebugMode) {
        debugPrint(
          'Calling getOrderChannelTypes API: ${ApiConstants.getOrderChannelTypes}',
        );
      }

      final response = await apiRequestHttpRawBody(
        ApiConstants.getOrderChannelTypes,
        requestBody,
        method: 'POST',
      );

      if (response != null) {
        if (kDebugMode) {
          debugPrint('getOrderChannelTypes API Response: $response');
        }
        return OrderChannelTypesModel.fromJson(response);
      }

      return null;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in getOrderChannelTypes: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  static String _resolveOrderIdentifier({
    String? orderIdentifier,
    String? tokenNo,
    String? customerName,
  }) {
    final label = orderIdentifier?.trim() ?? '';
    if (label.isNotEmpty) return label;
    final tok = tokenNo?.trim() ?? '';
    if (tok.isNotEmpty) return tok;
    final name = customerName?.trim() ?? '';
    if (name.isNotEmpty && name.toLowerCase() != 'walk-in customer') {
      return name;
    }
    return '';
  }

  /// Save Order Head - Create new order or update existing order head (`orderIdUI`)
  static Future<CreateOrderHeadApiResModel?> saveOrderHead({
    String? token,
    required String orderChannelId, // Table / channel ID
    required String waiterId,
    required String customerName,
    required int outletId,
    required String userId,
    String custPhoneNo = "",
    int totalAdult = 1,
    int totalChild = 0,
    String custEmailId = "",
    String? customerIdUI,
    String? orderIdUI,
    String ordPrefix = "OD",
    String tokenNo = "",
    String orderIdentifier = "",
    String? custDob,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final authToken =
          (token != null && token.isNotEmpty)
              ? token
              : HiveService.getAuthToken();

      final resolvedCustomerId =
          (customerIdUI != null && customerIdUI.trim().isNotEmpty)
              ? customerIdUI.trim()
              : "00000000-0000-0000-0000-000000000000";
      final resolvedOrderId =
          (orderIdUI != null && orderIdUI.trim().isNotEmpty)
              ? orderIdUI.trim()
              : "00000000-0000-0000-0000-000000000000";

      final requestModel = CreateOrderHeadRequestModel(
        orderChannelId: orderChannelId,
        waiterId: waiterId,
        customerName: customerName,
        outletId: outletId,
        userId: userId,
        custPhoneNo: custPhoneNo,
        ordPrefix: ordPrefix,
        tokenNo: tokenNo.trim(),
        orderIdentifier: _resolveOrderIdentifier(
          orderIdentifier: orderIdentifier,
          tokenNo: tokenNo,
          customerName: customerName,
        ),
        totalAdult: totalAdult,
        totalChild: totalChild,
        custEmailId: custEmailId,
        custDob: custDob,
        customerIdUI: resolvedCustomerId,
        orderIdUI: resolvedOrderId,
      );
      if (kDebugMode) {
        debugPrint('[API Call] saveOrderHead - Table: $orderChannelId');
        debugPrint('[API Call] Request Body: ${requestModel.toJson()}');
      }

      final response = await apiRequestHttpRawBody(
        ApiConstants.createOrderHead,
        requestModel.toJson(),
        method: 'POST',
        overrideToken: authToken,
      );

      if (response is Map) {
        return CreateOrderHeadApiResModel.fromJson(
          Map<String, dynamic>.from(response),
        );
      }

      return null;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[API Error] saveOrderHead: $e');
      }
      return null;
    }
  }

  /// Get tables using OrderChannelListByType API - Enhanced with improved models
  static Future<OrderChannelListApiResponseModel?> getOrderChannelListByType({
    required String token,
    required int outletId,
    String orderChannelType = "Table",
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final Map<String, dynamic> requestBody = {
        "orderChanelType": orderChannelType, // Keep the API typo
        "outletId": outletId,
      };

      if (kDebugMode) {
        debugPrint('[Table Manager] API Call - OrderChannelListByType');
        debugPrint(
          '[Table Manager] Request URL: ${ApiConstants.baseUrl}Setting/OrderChannelListByType',
        );
        debugPrint('[Table Manager] Request Body: $requestBody');
      }

      final response = await apiRequestHttpRawBody(
        'Setting/OrderChannelListByType',
        requestBody,
        method: 'POST',
        overrideToken: token,
      );

      if (response is Map) {
        return OrderChannelListApiResponseModel.fromJson(
          Map<String, dynamic>.from(response),
        );
      }
      return null;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[Table Manager] API Error: $e');
      }
      return null;
    }
  }

  /// Get running orders for a specific channel
  static Future<Map<String, dynamic>?> getRunningTable({
    required String token,
    required int outletId,
    required String orderChannelId,
    bool isDesc = true,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final Map<String, dynamic> requestBody = {
        'searchString': '',
        'outletId': outletId,
        'orderChannelId': orderChannelId,
        'isDesc': isDesc,
      };

      if (kDebugMode) {
        debugPrint('[API] getRunningTable request: $requestBody');
      }

      final response = await apiRequestHttpRawBody(
        'Order/getRunningTable',
        requestBody,
        method: 'POST',
        overrideToken: token,
      );

      if (response is Map) {
        return Map<String, dynamic>.from(response);
      }
      return null;
    } catch (e) {
      if (kDebugMode) debugPrint('[API] getRunningTable error: $e');
      return null;
    }
  }

  /// Get Order Details by ID - Enhanced with proper model
  static Future<OrderDetailApiResponseModel?> getOrderDetailById({
    String? token,
    required String orderId,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final authToken =
          (token != null && token.isNotEmpty)
              ? token
              : HiveService.getAuthToken();

      final Map<String, dynamic> requestBody = {"orderId": orderId};

      final response = await apiRequestHttpRawBody(
        'Order/getOrderDetailById',
        requestBody,
        method: 'POST',
        overrideToken: authToken,
      );

      if (response is Map) {
        return OrderDetailApiResponseModel.fromJson(
          Map<String, dynamic>.from(response),
        );
      }

      return null;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[API Error] getOrderDetailById: $e');
      }
      return null;
    }
  }

  /// Update Order Head Status - Enhanced with proper parameters
  /// Update an order header's status (Order/UpdateOrderHeadStatus).
  /// Binds tenant companyId, outletId, orderHeadId, statusId, and userId.
  /// Update an order header's status (`Order/UpdateOrderHeadStatus`).
  ///
  /// Uses the documented `PosWebApi` DTO payload (`orderHeadId`, `statusId`,
  /// optional `companyId` / `userId`) without unsolicited string status/table
  /// fields that can conflict with backend model binding. If that request
  /// fails, retries once with the bare `{orderHeadId, statusId}` payload.
  static Future<Map<String, dynamic>?> updateOrderHeadStatus({
    String? token,
    required String orderHeadId,
    required int statusId,
    String? orderId, // Legacy support
    String? status, // Legacy support
    String? tableId, // Legacy support
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final authToken =
          (token != null && token.isNotEmpty)
              ? token
              : HiveService.getAuthToken();

      final userId = HiveService.getUserId();
      final companyId = HiveService.getCompanyId();

      final bool hasExplicitLegacyPair = orderId != null &&
          orderId.isNotEmpty &&
          status != null &&
          status.isNotEmpty;

      final Map<String, dynamic> requestBody = hasExplicitLegacyPair
          ? {
              "orderHeadId": orderHeadId,
              "orderId": orderId,
              "statusId": statusId,
              "status": status,
              if (companyId != null && companyId > 0) "companyId": companyId,
              if (userId != null && userId.isNotEmpty) "userId": userId,
            }
          : {
              "orderHeadId": orderHeadId,
              "statusId": statusId,
              if (companyId != null && companyId > 0) "companyId": companyId,
              if (userId != null && userId.isNotEmpty) "userId": userId,
            };

      Future<Map<String, dynamic>> postPayload(Map<String, dynamic> body) async {
        final response = await apiRequestHttpRawBody(
          'Order/UpdateOrderHeadStatus',
          body,
          method: 'POST',
          overrideToken: authToken,
          timeout: const Duration(seconds: 20),
        );

        if (response == null) {
          return {
            'isSuccess': false,
            'statusCode': 0,
            'message': AppStrings.auth.noConnection,
          };
        }

        if (response is Map) {
          return Map<String, dynamic>.from(response);
        }

        return {
          'isSuccess': false,
          'statusCode': 500,
          'message': AppStrings.auth.somethingWentWrong,
        };
      }

      var result = await postPayload(requestBody);

      // If tenant/legacy fields caused a rejection or explicit failure, retry once
      // with the bare documented identifier + statusId DTO.
      if (result['isSuccess'] != true && requestBody.length > 2) {
        final minimalBody = {
          "orderHeadId": orderHeadId,
          "statusId": statusId,
        };
        final fallbackResult = await postPayload(minimalBody);
        if (fallbackResult['isSuccess'] == true) {
          result = fallbackResult;
        }
      }

      return result;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[API Error] UpdateOrderHeadStatus: $e');
      }
      return null;
    }
  }

  /// Store a POS-only table status number (`Setting/UpdateTableChannelStatus`).
  ///
  /// Does not toggle `isActive` (unlike the deprecated admin-only
  /// `Setting/UpdateOrderChannelStatus`, which must never be called from POS).
  static Future<Map<String, dynamic>?> updateTableChannelStatus({
    String? token,
    required String orderChannelId,
    int channelStatusId = 0,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final authToken =
          (token != null && token.isNotEmpty)
              ? token
              : HiveService.getAuthToken();

      final Map<String, dynamic> requestBody = {
        'orderChannelId': orderChannelId,
        'channelstatusId': channelStatusId,
      };

      final response = await apiRequestHttpRawBody(
        ApiConstants.updateTableChannelStatus,
        requestBody,
        method: 'POST',
        overrideToken: authToken,
      );

      if (response is Map) {
        return Map<String, dynamic>.from(response);
      }
      return null;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[API Error] UpdateTableChannelStatus: $e');
      }
      return null;
    }
  }

  /// Get tables by outlet ID - Original version maintained
  static Future<List<OrderChannel>?> getTablesByOutlet({
    required String token,
    required int outletId,
    String orderChannelType = '',
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final url = ApiConstants.baseUrl + ApiConstants.getTablesByOutlet;
      final Map<String, dynamic> requestBody = {
        "orderChanelType": orderChannelType, // Note: keeping the API's typo
        "outletId": outletId,
      };

      final response = await _sendAuthenticatedPost(
        ApiConstants.getTablesByOutlet,
        requestBody,
        overrideToken: token,
      );

      if (response == null) return null;

      if (kDebugMode) {
        debugPrint('getTablesByOutlet request URL: $url');
        debugPrint('getTablesByOutlet request body: $requestBody');
        debugPrint('getTablesByOutlet response status: ${response.statusCode}');
        debugPrint('getTablesByOutlet response: ${response.body}');
      }

      if (response.statusCode == 200) {
        final Map<String, dynamic> responseData = jsonDecode(response.body);
        if (responseData['isSuccess'] == true && responseData['data'] != null) {
          final List<dynamic> data = responseData['data'];
          return data.map((e) => OrderChannel.fromJson(e)).toList();
        }
      } else {
        if (kDebugMode) {
          debugPrint('Failed to fetch tables: ${response.statusCode}');
          debugPrint('Error response: ${response.body}');
        }
      }

      return null;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('getTablesByOutlet error: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Alternative method for getting tables (raw response)
  static Future<Map<String, dynamic>?> getTablesByOutletRaw({
    required int outletId,
    String orderChannelType = "",
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final Map<String, dynamic> requestBody = {
        "orderChanelType": orderChannelType, // Note: keeping the API's typo
        "outletId": outletId,
      };

      final response = await _sendAuthenticatedPost(
        ApiConstants.getTablesByOutlet,
        requestBody,
      );

      if (response == null) return null;

      if (kDebugMode) {
        debugPrint(
          'getTablesByOutletRaw response status: ${response.statusCode}',
        );
        debugPrint('getTablesByOutletRaw response: ${response.body}');
      }

      if (response.statusCode == 200) {
        return json.decode(response.body);
      } else {
        if (kDebugMode) {
          debugPrint('Failed to fetch tables: ${response.statusCode}');
          debugPrint('Response: ${response.body}');
        }
        return null;
      }
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error fetching tables: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// New method for getting tables with proper error handling
  static Future<Map<String, dynamic>?> getTablesByOutletNew({
    required int outletId,
    String orderChannelType = "",
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final Map<String, dynamic> requestBody = {
        "orderChanelType": orderChannelType, // Note: keeping the API's typo
        "outletId": outletId,
      };

      final response = await _sendAuthenticatedPost(
        ApiConstants.getTablesByOutlet,
        requestBody,
      );

      if (response == null) return null;

      if (kDebugMode) {
        debugPrint(
          'getTablesByOutletNew request URL: ${ApiConstants.baseUrl}${ApiConstants.getTablesByOutlet}',
        );
        debugPrint('getTablesByOutletNew request body: $requestBody');
        debugPrint(
          'getTablesByOutletNew response status: ${response.statusCode}',
        );
        debugPrint('getTablesByOutletNew response: ${response.body}');
      }

      if (response.statusCode == 200) {
        return json.decode(response.body);
      } else {
        if (kDebugMode) {
          debugPrint('Failed to fetch tables: ${response.statusCode}');
          debugPrint('Response: ${response.body}');
        }
        return null;
      }
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error fetching tables: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Enhanced method with better retry logic and error handling
  static Future<Map<String, dynamic>?> getTablesByOutletEnhanced({
    required int outletId,
    String orderChannelType = "",
    int maxRetries = 3,
  }) async {
    int attempts = 0;
    while (attempts < maxRetries) {
      try {
        final isConnected = await checkInternetAndGoForward();
        if (!isConnected) {
          if (kDebugMode) {
            debugPrint('No internet connection available');
          }
          return null;
        }

        final Map<String, dynamic> requestBody = {
          "orderChanelType": orderChannelType, // Note: keeping the API's typo
          "outletId": outletId,
        };

        final response = await _sendAuthenticatedPost(
          ApiConstants.getTablesByOutlet,
          requestBody,
          timeout: const Duration(seconds: 30),
        );

        if (response == null) return null;

        if (kDebugMode) {
          debugPrint(
            'getTablesByOutletEnhanced request URL: ${ApiConstants.baseUrl}${ApiConstants.getTablesByOutlet}',
          );
          debugPrint('getTablesByOutletEnhanced request body: $requestBody');
          debugPrint(
            'getTablesByOutletEnhanced response status: ${response.statusCode}',
          );
          debugPrint('getTablesByOutletEnhanced response: ${response.body}');
        }

        if (response.statusCode == 200) {
          try {
            final responseData = json.decode(response.body);
            return responseData;
          } catch (e) {
            if (kDebugMode) {
              debugPrint('Failed to parse JSON response: $e');
            }
            throw Exception('Invalid JSON response');
          }
        } else if (response.statusCode == 401 || response.statusCode == 403) {
          return null;
        } else if (response.statusCode == 500 && attempts < maxRetries - 1) {
          // Server error - retry with exponential backoff
          if (kDebugMode) {
            debugPrint(
              'Server error (500) on attempt ${attempts + 1}. Retrying...',
            );
          }
          attempts++;
          await Future.delayed(Duration(milliseconds: 1000 * attempts));
          continue;
        } else {
          if (kDebugMode) {
            debugPrint('API request failed: ${response.statusCode}');
            debugPrint('Response: ${response.body}');
          }
          throw Exception(
            'API request failed with status: ${response.statusCode}',
          );
        }
      } catch (e) {
        attempts++;
        if (kDebugMode) {
          debugPrint(
            'getTablesByOutletEnhanced error on attempt $attempts: $e',
          );
        }

        if (attempts >= maxRetries) {
          if (kDebugMode) {
            debugPrint('Max retries ($maxRetries) exceeded for tables API');
          }
          throw Exception(
            'Failed to fetch tables after $maxRetries attempts: $e',
          );
        }

        // Wait before retry with exponential backoff
        await Future.delayed(Duration(milliseconds: 1000 * attempts));
      }
    }
    return null;
  }

  /// Generic retry wrapper for any API call
  static Future<T?> executeWithRetry<T>(
    Future<T> Function() apiCall, {
    int maxRetries = 3,
    Duration initialDelay = const Duration(seconds: 1),
    String operationName = 'API call',
  }) async {
    int attempts = 0;
    while (attempts < maxRetries) {
      try {
        final result = await apiCall();
        return result;
      } catch (e) {
        attempts++;
        if (kDebugMode) {
          debugPrint('$operationName failed on attempt $attempts: $e');
        }

        if (attempts >= maxRetries) {
          if (kDebugMode) {
            debugPrint('$operationName failed after $maxRetries attempts');
          }
          rethrow;
        }

        // Exponential backoff
        final delay = Duration(
          milliseconds: initialDelay.inMilliseconds * attempts,
        );
        if (kDebugMode) {
          debugPrint('Retrying $operationName in ${delay.inMilliseconds}ms...');
        }
        await Future.delayed(delay);
      }
    }
    return null;
  }

  /// Get menu sections (`Order/getMenuSectionWithPagination`).
  static Future<List<MenuSection>> getMenuSections({
    int recordPerPage = 50,
    int pagenumber = 1,
    String menuSectionName = '',
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return [];

    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.getMenuSections,
        {
          'recordPerPage': recordPerPage,
          'pagenumber': pagenumber,
          'menuSectionName': menuSectionName,
        },
        method: 'POST',
      );
      if (response == null) return [];
      final rawList = response['data'];
      if (rawList is! List) return [];
      return rawList
          .whereType<Map>()
          .map((e) => MenuSection.fromJson(Map<String, dynamic>.from(e)))
          .where((s) => s.isActive && s.menuSectionName.isNotEmpty)
          .toList();
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in getMenuSections: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return [];
    }
  }

  /// Get outlet POS menu (`Product/GetPosMenu`) with outlet prices, servings,
  /// availability (`isAvailable`), veg filter, section filter, search, and paging.
  static Future<Map<String, dynamic>?> getPosMenu({
    required int outletId,
    List<int>? menuSectionIds,
    String searchName = '',
    bool loadOnlyVeg = false,
    int pageSize = 100,
    int pagenumber = 1,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final body = <String, dynamic>{
        'outletId': outletId,
        'menuSectionIds': menuSectionIds ?? <int>[],
        'searchName': searchName,
        'loadOnlyVeg': loadOnlyVeg,
        'pageSize': pageSize.clamp(1, 200),
        'pagenumber': pagenumber < 1 ? 1 : pagenumber,
      };
      return await apiRequestHttpRawBody(
        ApiConstants.getPosMenu,
        body,
        method: 'POST',
      );
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in getPosMenu: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Get servings and add-on groups/options for a single item (`Product/GetPosItemOptions`).
  static Future<PosItemOptionsResponse?> getPosItemOptions({
    required String itemId,
    required int outletId,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.getPosItemOptions,
        {
          'itemId': itemId,
          'outletId': outletId,
        },
        method: 'POST',
      );
      if (response != null) {
        return PosItemOptionsResponse.fromJson(response);
      }
      return null;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in getPosItemOptions: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Get tax components for the restaurant's default tax group (`Order/getTaxDt`).
  ///
  /// The backend takes `{}` and returns the tenant's default tax components.
  static Future<Map<String, dynamic>?> getAllTaxes({
    int? companyId,
    int? outletId,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final body = <String, dynamic>{};

      if (kDebugMode) {
        debugPrint('Calling getAllTaxes API: ${ApiConstants.getTaxDt}');
      }

      final response = await apiRequestHttpRawBody(
        ApiConstants.getTaxDt,
        body,
        method: 'POST',
      );

      if (response != null && kDebugMode) {
        debugPrint('getAllTaxes API Response: $response');
      }

      return response;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in getAllTaxes: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// The tenant's own company profile — name, address, GST number, and real
  /// currency (code + symbol). Called once after login; see
  /// HiveService.saveCompanyInfo for where the result gets cached.
  static Future<CompanyInfoResponse?> getCompanyInfo() async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      const endpoint = 'Setting/GetCompanyInfo';
      final body = <String, dynamic>{}; // Empty body as per API requirement

      if (kDebugMode) {
        debugPrint('Calling getCompanyInfo API: $endpoint');
      }

      final response = await apiRequestHttpRawBody(
        endpoint,
        body,
        method: 'POST',
      );

      if (response != null) {
        if (kDebugMode) {
          debugPrint('getCompanyInfo API Response: $response');
        }
        return CompanyInfoResponse.fromJson(response);
      }

      return null;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in getCompanyInfo: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Get all payment modes
  static Future<PaymentModeApiResModel?> getAllPaymentModes() async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      const endpoint = 'Order/GetPaymentMode';
      final body = <String, dynamic>{}; // Empty body as per API requirement

      if (kDebugMode) {
        debugPrint('Calling getAllPaymentModes API: $endpoint');
        debugPrint('Request Body: $body');
      }

      final response = await apiRequestHttpRawBody(
        endpoint,
        body,
        method: 'POST',
      );

      if (response != null) {
        if (kDebugMode) {
          debugPrint('getAllPaymentModes API Response: $response');
        }
        return PaymentModeApiResModel.fromJson(response);
      }

      return null;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in getAllPaymentModes: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Create order head
  static Future<CreateOrderHeadApiResModel?> createOrderHead({
    required String orderChannelId,
    required String waiterId,
    required String customerName,
    required int outletId,
    required String userId,
    String? custPhoneNo,
    int? totalAdult,
    int? totalChild,
    String? custEmailId,
    String? customerIdUI,
    String ordPrefix = "OD",
    String? tokenNo,
    String? orderIdentifier,
    String? custDob,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final resolvedCustomerId =
          (customerIdUI != null && customerIdUI.trim().isNotEmpty)
              ? customerIdUI.trim()
              : "00000000-0000-0000-0000-000000000000";

      final requestModel = CreateOrderHeadRequestModel(
        orderChannelId: orderChannelId,
        waiterId:
            waiterId.trim().isNotEmpty
                ? waiterId.trim()
                : (HiveService.getWaiterId() ?? ""),
        customerName: customerName,
        outletId: outletId,
        userId:
            userId.trim().isNotEmpty
                ? userId.trim()
                : (HiveService.getUserId() ?? ""),
        custPhoneNo: custPhoneNo ?? "",
        ordPrefix: ordPrefix,
        tokenNo: tokenNo?.trim() ?? "",
        orderIdentifier: _resolveOrderIdentifier(
          orderIdentifier: orderIdentifier,
          tokenNo: tokenNo,
          customerName: customerName,
        ),
        // At least one guest: an order exists because somebody placed it.
        // This defaulted to 0 while the sibling saveOrderHead defaulted to 1,
        // so the recorded party size depended on which method happened to be
        // used — that is why some tables report 0 guests and others 1.
        totalAdult: (totalAdult == null || totalAdult <= 0) ? 1 : totalAdult,
        totalChild: totalChild ?? 0,
        custEmailId: custEmailId ?? "",
        custDob: custDob,
        customerIdUI: resolvedCustomerId,
      );

      if (kDebugMode) {
        debugPrint(
          'Calling createOrderHead API: ${ApiConstants.createOrderHead}',
        );
        debugPrint('Request Body: ${requestModel.toJson()}');
      }

      final response = await apiRequestHttpRawBody(
        ApiConstants.createOrderHead,
        requestModel.toJson(),
        method: 'POST',
      );

      if (response != null) {
        if (kDebugMode) {
          debugPrint('createOrderHead API Response: $response');
        }
        return CreateOrderHeadApiResModel.fromJson(response);
      }

      return null;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in createOrderHead: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Save dish lines to an order (`Order/CreateKotWithOrderLines`) and send
  /// every unsent line to the kitchen as one KOT ticket.
  ///
  /// Pass `lines: []` on timeout retry — the server only fires KOT for unsent
  /// lines and never duplicates previously saved lines.
  static Future<CreateKotWithOrderDetailsApiResModel?>
  createKotWithOrderLines({
    required String orderId,
    required List<Map<String, dynamic>> lines,
    String kotNote = '',
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    final body = <String, dynamic>{
      'orderId': orderId,
      'lines': lines,
      'kotNote': kotNote,
    };

    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.createKotWithOrderLines,
        body,
        method: 'POST',
      );
      if (response != null) {
        return CreateKotWithOrderDetailsApiResModel.fromJson(response);
      }
      return null;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in createKotWithOrderLines: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Add dishes to an order without creating a KOT (`Order/SaveOrderLines`).
  static Future<CreateKotWithOrderDetailsApiResModel?> saveOrderLines({
    required String orderId,
    required List<Map<String, dynamic>> lines,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    final body = <String, dynamic>{
      'orderId': orderId,
      'lines': lines,
    };

    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.saveOrderLines,
        body,
        method: 'POST',
      );
      if (response != null) {
        return CreateKotWithOrderDetailsApiResModel.fromJson(response);
      }
      return null;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in saveOrderLines: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Change quantity of a dish line (`Order/UpdateOrderQty`, `lineType == "Item"` only).
  static Future<Map<String, dynamic>?> updateOrderQty({
    required String orderDetailId,
    required int qty,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.updateOrderQty,
        {
          'orderDetailId': orderDetailId,
          'qty': qty.clamp(1, 999),
        },
        method: 'POST',
      );
      if (response == null) return null;
      final isEnvelopeOk = response['isSuccess'] == true;
      final dataMap = response['data'] is Map ? response['data'] as Map : null;
      final dataSuccess = dataMap != null && dataMap.containsKey('success')
          ? dataMap['success'] == true
          : isEnvelopeOk;
      final ok = isEnvelopeOk && dataSuccess;
      final msg =
          (dataMap?['response']?.toString().isNotEmpty == true &&
                  dataMap?['response']?.toString().toLowerCase() != 'ok')
              ? dataMap!['response'].toString()
              : (response['message']?.toString() ?? 'Failed to update quantity');
      return {
        'isSuccess': ok,
        'message': ok ? 'Saved' : msg,
        'data': response['data'],
      };
    } catch (e) {
      if (kDebugMode) debugPrint('Error in updateOrderQty: $e');
      return null;
    }
  }

  /// Remove an unsent dish (with add-ons) or optional add-on line (`Order/DeleteOrderItem`).
  static Future<Map<String, dynamic>?> deleteOrderItem({
    required String orderId,
    required String orderDetailId,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.deleteOrderItem,
        {
          'orderId': orderId,
          'orderDetailId': orderDetailId,
        },
        method: 'POST',
      );
      if (response == null) return null;
      final isEnvelopeOk = response['isSuccess'] == true;
      final dataMap = response['data'] is Map ? response['data'] as Map : null;
      final dataSuccess = dataMap != null && dataMap.containsKey('success')
          ? dataMap['success'] == true
          : isEnvelopeOk;
      final ok = isEnvelopeOk && dataSuccess;
      final msg =
          (dataMap?['response']?.toString().isNotEmpty == true &&
                  dataMap?['response']?.toString().toLowerCase() != 'ok')
              ? dataMap!['response'].toString()
              : (response['message']?.toString() ?? 'Failed to delete item');
      return {
        'isSuccess': ok,
        'message': ok ? 'Deleted' : msg,
        'data': response['data'],
      };
    } catch (e) {
      if (kDebugMode) debugPrint('Error in deleteOrderItem: $e');
      return null;
    }
  }

  /// Update kitchen note on an order line (`Order/UpdateItemNote`, max 200 chars).
  /// `isSuccess` is always true; actual result is in `data.success` / `data.response`.
  static Future<Map<String, dynamic>?> updateItemNote({
    required String orderDetailId,
    required String note,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    final safeNote =
        note.trim().length > 200 ? note.trim().substring(0, 200) : note.trim();

    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.updateItemNote,
        {
          'orderDetailId': orderDetailId,
          'note': safeNote,
        },
        method: 'POST',
      );
      if (response == null) return null;
      final dataMap = response['data'] is Map ? response['data'] as Map : null;
      final ok = response['isSuccess'] == true && dataMap?['success'] == true;
      final msg =
          dataMap?['response']?.toString() ??
          response['message']?.toString() ??
          'Failed to update note';
      return {
        'isSuccess': ok,
        'message': ok ? 'Saved' : msg,
        'data': response['data'],
      };
    } catch (e) {
      if (kDebugMode) debugPrint('Error in updateItemNote: $e');
      return null;
    }
  }

  /// Change status of a single order line (`Order/updateOrderStatus`),
  /// e.g. `6` = cancel line (with its add-ons) or `5` = delivered.
  /// `isSuccess` is true when `data == "Ok"`.
  static Future<Map<String, dynamic>?> updateOrderLineStatus({
    required String orderDetailsId,
    required int statusId,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.updateOrderStatus,
        {
          'orderDetailsId': orderDetailsId,
          'statusId': statusId,
        },
        method: 'POST',
      );
      if (response == null) return null;
      final rawData = response['data']?.toString().trim() ?? '';
      final ok =
          response['isSuccess'] == true && rawData.toLowerCase() == 'ok';
      return {
        'isSuccess': ok,
        'message':
            ok
                ? 'Updated'
                : (rawData.isNotEmpty
                    ? rawData
                    : (response['message']?.toString() ?? 'Failed to update line')),
        'data': response['data'],
      };
    } catch (e) {
      if (kDebugMode) debugPrint('Error in updateOrderLineStatus: $e');
      return null;
    }
  }

  /// Light list of channels (`Order/getOrderChanel`) for the Move Table picker.
  static Future<List<Map<String, dynamic>>> getOrderChannelList({
    required int outletId,
    String channelType = 'Table',
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return [];

    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.getOrderChannel,
        {
          'chanelType': channelType,
          'outletId': outletId,
        },
        method: 'POST',
      );
      final raw = response?['data'];
      if (raw is List) {
        return raw
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
      return [];
    } catch (e) {
      if (kDebugMode) debugPrint('Error in getOrderChannelList: $e');
      return [];
    }
  }

  /// Move an order to another table/channel (`Order/UpdateOrderOrderChannel`).
  /// `isSuccess` is always true; check `data.response == "Order Updated Successfully !"`.
  static Future<Map<String, dynamic>?> updateOrderOrderChannel({
    required String orderId,
    required String orderChannelId,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.updateOrderOrderChannel,
        {
          'orderId': orderId,
          'orderChannelId': orderChannelId,
        },
        method: 'POST',
      );
      if (response == null) return null;
      final dataMap = response['data'] is Map ? response['data'] as Map : null;
      final respText = dataMap?['response']?.toString().trim() ?? '';
      final ok =
          response['isSuccess'] == true &&
          respText.toLowerCase().contains('updated successfully');
      return {
        'isSuccess': ok,
        'message':
            respText.isNotEmpty
                ? respText
                : (response['message']?.toString() ?? 'Failed to move order'),
        'data': response['data'],
      };
    } catch (e) {
      if (kDebugMode) debugPrint('Error in updateOrderOrderChannel: $e');
      return null;
    }
  }

  /// Waiters of the outlet (`Order/getWaiterList`).
  static Future<List<Map<String, dynamic>>> getWaiterList({
    required int outletId,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return [];

    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.getWaiterList,
        {'outletId': outletId},
        method: 'POST',
      );
      final raw = response?['data'];
      if (raw is List) {
        return raw
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
      return [];
    } catch (e) {
      if (kDebugMode) debugPrint('Error in getWaiterList: $e');
      return [];
    }
  }

  /// Search customers by name (`Order/getCustomerByName`).
  static Future<List<Map<String, dynamic>>> getCustomerByName({
    required String customerName,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return [];

    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.getCustomerByName,
        {'customerName': customerName},
        method: 'POST',
      );
      final raw = response?['data'];
      if (raw is List) {
        return raw
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
      return [];
    } catch (e) {
      if (kDebugMode) debugPrint('Error in getCustomerByName: $e');
      return [];
    }
  }

  /// Find a running order by exact orderIdentifier (`Order/GetRunningTableSearch`).
  static Future<Map<String, dynamic>?> getRunningTableSearch({
    required String searchString,
    required int outletId,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      return await apiRequestHttpRawBody(
        ApiConstants.getRunningTableSearch,
        {
          'searchString': searchString,
          'outletId': outletId,
        },
        method: 'POST',
      );
    } catch (e) {
      if (kDebugMode) debugPrint('Error in getRunningTableSearch: $e');
      return null;
    }
  }

  /// Number of order lines on [orderId] that have not been sent to the kitchen
  /// yet, or null when the order could not be read.
  ///
  /// Used to tell the two KOT failure modes apart on retry: items never saved
  /// (resend them) versus items saved but the KOT step failed (KOT only).
  static Future<int?> countUnKotdOrderLines({required String orderId}) async {
    try {
      final details = await getOrderDetailById(orderId: orderId);
      if (details == null ||
          details.isSuccess != true ||
          details.data == null ||
          details.data!.isEmpty) {
        return null;
      }

      final lines = details.data!.first.orderDetailList;
      if (lines == null) return 0;

      return lines
          .where(
            (line) =>
                (line.kotId ?? '').isEmpty ||
                line.kotId == '00000000-0000-0000-0000-000000000000',
          )
          .length;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error in countUnKotdOrderLines: $e');
      }
      return null;
    }
  }

  /// Number of order lines on [orderId] that have not been billed yet, or
  /// null when the order could not be read.
  ///
  /// OrderHead.IsBilled cannot answer this: SP_CreateBill sets it to 1 for the
  /// whole order even when only a subset of lines was billed, so a
  /// part-billed split order still reports itself as billed. The line-level
  /// GeneratedBillNo is the only reliable signal that items remain to bill.
  static Future<int?> countUnbilledOrderLines({required String orderId}) async {
    try {
      final details = await getOrderDetailById(orderId: orderId);
      if (details == null ||
          details.isSuccess != true ||
          details.data == null ||
          details.data!.isEmpty) {
        return null;
      }

      final lines = details.data!.first.orderDetailList;
      if (lines == null) return 0;

      return lines.where((line) => (line.generatedBillNo ?? '').isEmpty).length;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error in countUnbilledOrderLines: $e');
      }
      return null;
    }
  }

  /// Get Order Details for Bill Generation
  static Future<GetOrderDetailForBillResponse?> getOrderDetailForBill({
    required String orderId,
  }) async {
    try {
      final body = {"orderId": orderId};

      if (kDebugMode) {
        debugPrint('getOrderDetailForBill API Call:');
        debugPrint('Order ID: $orderId');
        debugPrint('Body: $body');
      }

      final response = await apiRequestHttpRawBody(
        'Order/GetOrderDetalForBill',
        body,
        method: 'POST',
      );

      if (response != null) {
        if (kDebugMode) {
          debugPrint('getOrderDetailForBill API Response: $response');
        }
        return GetOrderDetailForBillResponse.fromJson(response);
      }

      return null;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in getOrderDetailForBill: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Get Customer by Mobile Number
  static Future<CustomerByMobileResponse?> getCustomerByMobileNo({
    required String contactNo,
  }) async {
    try {
      final body = {"contactNo": contactNo};

      if (kDebugMode) {
        debugPrint('getCustomerByMobileNo API Call:');
        debugPrint('Contact No: $contactNo');
        debugPrint('Body: $body');
      }

      final response = await apiRequestHttpRawBody(
        'Order/getCustomerByMobileNo',
        body,
        method: 'POST',
      );

      if (response != null) {
        if (kDebugMode) {
          debugPrint('getCustomerByMobileNo API Response: $response');
        }
        return CustomerByMobileResponse.fromJson(response);
      }

      return null;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in getCustomerByMobileNo: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Create Bill
  static Future<CreateBillResponse?> createBill({
    required CreateBillRequest request,
  }) async {
    try {
      final body = request.toJson();

      if (kDebugMode) {
        debugPrint('createBill API Call:');
        debugPrint('Body: $body');
      }

      final response = await apiRequestHttpRawBody(
        ApiConstants.createBill,
        body,
        method: 'POST',
      );

      if (response != null) {
        if (kDebugMode) {
          debugPrint('createBill API Response: $response');
        }
        return CreateBillResponse.fromJson(response);
      }

      return null;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in createBill: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Save Payment
  static Future<SavePaymentResponse?> savePayment({
    required SavePaymentRequest request,
  }) async {
    try {
      final body = request.toJson();

      if (kDebugMode) {
        debugPrint('savePayment API Call:');
        debugPrint('Body: $body');
      }

      final response = await apiRequestHttpRawBody(
        ApiConstants.savePayment,
        body,
        method: 'POST',
      );

      if (response != null) {
        if (kDebugMode) {
          debugPrint('savePayment API Response: $response');
        }
        return SavePaymentResponse.fromJson(response);
      }

      return null;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in savePayment: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Payments already recorded against a bill (Order/GetPaymentDtByBillId).
  ///
  /// Returns the sum of `paymentAmount` across every payment row on the bill,
  /// or null when the call fails. Used to work out the outstanding balance on
  /// a partially-paid bill — billing allows a bill to be created with zero
  /// payment and settled later, so the bill total on its own is not what is
  /// still owed.
  /// Fetch all recorded payment rows (mode, amount, change) for a bill
  /// from `Order/GetPaymentDtByBillId`.
  static Future<List<bill_details.PaymentDetail>?> getPaymentsForBill({
    required String billId,
  }) async {
    if (!GuidHelper.isValid(billId)) {
      return <bill_details.PaymentDetail>[];
    }
    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.getPaymentDetailsByBillId,
        {"billId": billId},
      );

      if (kDebugMode) {
        debugPrint('getPaymentsForBill($billId) raw: $response');
      }

      if (response == null) return null;
      if (response['isSuccess'] != true) return null;

      dynamic rawPayments = response['data'];
      if (rawPayments is Map) {
        rawPayments =
            rawPayments['paymentDetail'] ??
            rawPayments['paymentDetails'] ??
            rawPayments['payments'];
      }
      if (rawPayments is! List) return null;

      return rawPayments
          .whereType<Map>()
          .map(
            (row) => bill_details.PaymentDetail.fromJson(
              Map<String, dynamic>.from(row),
            ),
          )
          .toList();
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in getPaymentsForBill: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  static Future<double?> getPaidAmountForBill({required String billId}) async {
    final rows = await getPaymentsForBill(billId: billId);
    if (rows == null) return null;

    double paid = 0.0;
    for (final r in rows) {
      paid += r.paymentAmount;
    }
    if (kDebugMode) {
      debugPrint('getPaidAmountForBill($billId) -> $paid');
    }
    return paid;
  }

  /// Every order for an outlet in a date range (Order/getOrderHeadList).
  ///
  /// One call covering all channel types, with the date window and search
  /// applied server-side. Returns the raw rows so the caller can bucket them
  /// by `channelType` — each row already carries channel, status, waiter and
  /// customer.
  ///
  /// Dates go as dd/MM/yyyy: Sp_GetOrderHeadList takes them as nvarchar and
  /// converts with style 103, so any other format either fails to convert or
  /// silently reads as a different day.
  static Future<List<Map<String, dynamic>>?> getOrderHeadList({
    required int outletId,
    required DateTime from,
    required DateTime to,
    String searchString = '',
    String? waiterId,
  }) async {
    // Convert local day boundaries to UTC so the server (which stores in UTC)
    // returns the correct orders for the user's local date selection.
    // e.g. IST 00:00–23:59 → UTC 18:30 (prev day) – 18:29 (same day).
    final fromUtc = DateTime(from.year, from.month, from.day).toUtc();
    final toUtc = DateTime(to.year, to.month, to.day, 23, 59, 59).toUtc();

    String ddMMyyyy(DateTime d) =>
        '${d.day.toString().padLeft(2, '0')}/'
        '${d.month.toString().padLeft(2, '0')}/'
        '${d.year.toString().padLeft(4, '0')}';

    try {
      final response = await apiRequestHttpRawBody('Order/getOrderHeadList', {
        "waiterId": waiterId ?? '00000000-0000-0000-0000-000000000000',
        "fromDate": ddMMyyyy(fromUtc),
        "toDate": ddMMyyyy(toUtc),
        "searchString": searchString,
        "outletId": outletId,
      });

      if (response == null) return null;

      final data = response['data'];
      if (data is! List) return <Map<String, dynamic>>[];

      return data
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in getOrderHeadList: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Bills raised in a date range, with their payment state
  /// (Order/GetBillForReprint).
  ///
  /// Dates are sent as yyyy-MM-dd: the procedure takes `date` parameters and
  /// a string is converted by SQL Server using the session's DATEFORMAT, so
  /// an unambiguous ISO date is the only safe form to send.
  static Future<List<PendingBill>?> getBillsForReprint({
    required int outletId,
    required DateTime from,
    required DateTime to,
    String searchString = '',
  }) async {
    String iso(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';

    try {
      final requestBody = {
        "outletId": outletId,
        "fromDate": iso(from),
        "toDate": iso(to),
        "searchString": searchString,
      };

      if (kDebugMode) {
        debugPrint('[API Call] Order/GetBillForReprint: $requestBody');
      }

      final response = await apiRequestHttpRawBody(
        ApiConstants.getBillForReprint,
        requestBody,
      );

      if (response == null) return null;

      final data = response['data'];
      if (data is! List) return <PendingBill>[];

      if (kDebugMode) {
        debugPrint(
          '[API Success] Order/GetBillForReprint returned ${data.length} records for outlet $outletId',
        );
      }

      return data
          .whereType<Map>()
          .map((row) => PendingBill.fromJson(Map<String, dynamic>.from(row)))
          .toList();
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in getBillsForReprint: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Get bill details by billId
  static Future<BillDetailsResponse?> getBillDetailByBillId({
    required String billId,
  }) async {
    try {
      if (kDebugMode) {
        debugPrint('Fetching bill details for billId: $billId');
      }

      final requestBody = {"billId": billId};

      final response = await apiRequestHttpRawBody(
        ApiConstants.getBillDetailByBillId,
        requestBody,
      );

      if (kDebugMode) {
        debugPrint('getBillDetailByBillId Response: $response');
      }

      if (response != null) {
        return BillDetailsResponse.fromJson(response);
      }

      return null;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in getBillDetailByBillId: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Get Day-End Summary for an outlet and optional businessDate (`yyyy-MM-dd`).
  static Future<DaySummaryResponse?> getDaySummary({
    required int outletId,
    String? businessDate,
  }) async {
    try {
      final body = <String, dynamic>{
        'outletId': outletId,
        'businessDate':
            (businessDate != null && businessDate.trim().isNotEmpty)
                ? businessDate.trim()
                : null,
      };
      final response = await apiRequestHttpRawBody(
        ApiConstants.getDaySummary,
        body,
      );
      if (response is Map<String, dynamic>) {
        return DaySummaryResponse.fromJson(response);
      }
      if (response is Map) {
        return DaySummaryResponse.fromJson(
          Map<String, dynamic>.from(response),
        );
      }
      return null;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in getDaySummary: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Closes the business day for an outlet (requires openOrders == 0).
  static Future<DaySummaryResponse?> closeDay({
    required int outletId,
    String? businessDate,
  }) async {
    try {
      final body = <String, dynamic>{
        'outletId': outletId,
        'businessDate':
            (businessDate != null && businessDate.trim().isNotEmpty)
                ? businessDate.trim()
                : null,
      };
      final response = await apiRequestHttpRawBody(
        ApiConstants.closeDay,
        body,
      );
      if (response is Map<String, dynamic>) {
        return DaySummaryResponse.fromJson(response);
      }
      if (response is Map) {
        return DaySummaryResponse.fromJson(
          Map<String, dynamic>.from(response),
        );
      }
      return null;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in closeDay: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Lightweight list of channels for a type (`Order/getOrderChanel`).
  static Future<List<Map<String, dynamic>>?> getOrderChannelsLight({
    String chanelType = 'Table',
    required int outletId,
  }) async {
    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.getOrderChannel,
        {'chanelType': chanelType, 'outletId': outletId},
      );
      if (response == null) return null;
      final data = response['data'];
      if (data is! List) return <Map<String, dynamic>>[];
      return data
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
    } catch (e) {
      if (kDebugMode) debugPrint('Error in getOrderChannelsLight: $e');
      return null;
    }
  }

  /// Flat list of order lines (`Order/orderview`).
  static Future<List<Map<String, dynamic>>?> getOrderView({
    String? waiterId,
    DateTime? fromDate,
    int? isBilled,
    String searchString = '',
    String? orderId,
  }) async {
    String? ymd(DateTime? d) =>
        d == null
            ? null
            : '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    try {
      final response = await apiRequestHttpRawBody(ApiConstants.orderView, {
        'waiterId':
            (waiterId != null && waiterId.trim().isNotEmpty)
                ? waiterId.trim()
                : '00000000-0000-0000-0000-000000000000',
        'fromDate': ymd(fromDate),
        'isBilled': isBilled,
        'searchString': searchString,
        'orderId': orderId,
      });
      if (response == null) return null;
      final data = response['data'];
      if (data is! List) return <Map<String, dynamic>>[];
      return data
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
    } catch (e) {
      if (kDebugMode) debugPrint('Error in getOrderView: $e');
      return null;
    }
  }

  /// All KOT tickets of the outlet with their lines (`Order/GetAllKOT`).
  static Future<List<Map<String, dynamic>>?> getAllKot({
    required int outletId,
  }) async {
    try {
      final response = await apiRequestHttpRawBody(ApiConstants.getAllKot, {
        'outletId': outletId,
      });
      if (response == null) return null;
      final data = response['data'];
      if (data is! List) return <Map<String, dynamic>>[];
      return data
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
    } catch (e) {
      if (kDebugMode) debugPrint('Error in getAllKot: $e');
      return null;
    }
  }

  /// Single KOT print data (`Order/GetKOTById`).
  static Future<Map<String, dynamic>?> getKotById({
    required String kotHeadId,
  }) async {
    try {
      final response = await apiRequestHttpRawBody(ApiConstants.getKotById, {
        'kotHeadId': kotHeadId,
      });
      if (response == null || response['isSuccess'] != true) return null;
      final data = response['data'];
      if (data is Map<String, dynamic>) return data;
      if (data is Map) return Map<String, dynamic>.from(data);
      return null;
    } catch (e) {
      if (kDebugMode) debugPrint('Error in getKotById: $e');
      return null;
    }
  }

  /// Bill head totals by billId (`Order/GetBillHdDtById`).
  static Future<Map<String, dynamic>?> getBillHdDtById({
    required String billId,
  }) async {
    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.getBillHdDtById,
        {'billId': billId},
      );
      if (response == null || response['isSuccess'] != true) return null;
      final data = response['data'];
      if (data is Map<String, dynamic>) return data;
      if (data is Map) return Map<String, dynamic>.from(data);
      return null;
    } catch (e) {
      if (kDebugMode) debugPrint('Error in getBillHdDtById: $e');
      return null;
    }
  }

  /// Bills of a specific date (`Order/getBillHeadList`).
  static Future<List<Map<String, dynamic>>?> getBillHeadList({
    required DateTime billDate,
    String searchString = '',
    required int outletId,
  }) async {
    final ymd =
        '${billDate.year.toString().padLeft(4, '0')}-${billDate.month.toString().padLeft(2, '0')}-${billDate.day.toString().padLeft(2, '0')}';
    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.getBillHeadList,
        {'billDate': ymd, 'searchString': searchString, 'outletId': outletId},
      );
      if (response == null) return null;
      final data = response['data'];
      if (data is! List) return <Map<String, dynamic>>[];
      return data
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
    } catch (e) {
      if (kDebugMode) debugPrint('Error in getBillHeadList: $e');
      return null;
    }
  }

  /// Order lines of one or more tables for combined billing (`Order/getOrdersForBilling`).
  static Future<List<Map<String, dynamic>>?> getOrdersForBilling({
    required List<String> channelIds,
    bool onlyUnbilled = true,
    DateTime? fromDate,
    DateTime? toDate,
  }) async {
    String ymd(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final now = DateTime.now();
    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.getOrdersForBilling,
        {
          'chanelIdList':
              channelIds.map((id) => {'chanelId': id}).toList(),
          'onlyUnbilled': onlyUnbilled,
          'fromDate': ymd(fromDate ?? now),
          'toDate': ymd(toDate ?? now),
        },
      );
      if (response == null) return null;
      final data = response['data'];
      if (data is! List) return <Map<String, dynamic>>[];
      return data
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
    } catch (e) {
      if (kDebugMode) debugPrint('Error in getOrdersForBilling: $e');
      return null;
    }
  }

  /// Order lines of a customer by mobile number (`Order/getOrdersForBillingByCustName`).
  static Future<List<Map<String, dynamic>>?> getOrdersForBillingByCustName({
    required String custMobileNo,
    int isBilled = 0,
  }) async {
    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.getOrdersForBillingByCustName,
        {'custMobileNo': custMobileNo, 'isBilled': isBilled},
      );
      if (response == null) return null;
      final data = response['data'];
      if (data is! List) return <Map<String, dynamic>>[];
      return data
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
    } catch (e) {
      if (kDebugMode) debugPrint('Error in getOrdersForBillingByCustName: $e');
      return null;
    }
  }

  /// Outlet order report in a date range (`Order/GetOrderReportByDate`).
  static Future<List<Map<String, dynamic>>?> getOrderReportByDate({
    required int outletId,
    required DateTime fromDate,
    required DateTime toDate,
    int isPaid = 0,
    bool isBilled = false,
    bool all = true,
    bool paidSerch = false,
    bool billSearch = false,
  }) async {
    String ymd(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.getOrderReportByDate,
        {
          'outletId': outletId,
          'fromDate': ymd(fromDate),
          'toDate': ymd(toDate),
          'isPaid': isPaid,
          'isBilled': isBilled,
          'all': all,
          'paidSerch': paidSerch,
          'billSearch': billSearch,
        },
      );
      if (response == null) return null;
      final data = response['data'];
      if (data is! List) return <Map<String, dynamic>>[];
      return data
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
    } catch (e) {
      if (kDebugMode) debugPrint('Error in getOrderReportByDate: $e');
      return null;
    }
  }

  /// Check internet connectivity
  static Future<bool> checkInternetAndGoForward() async {
    if (_connectivityChecker != null) {
      return await _connectivityChecker!();
    }
    return await ConnectivityHelper.hasInternetConnection();
  }
}
