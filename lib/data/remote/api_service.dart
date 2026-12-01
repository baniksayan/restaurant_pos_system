import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:restaurant_pos_system/data/local/hive_service.dart';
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
import 'package:restaurant_pos_system/data/models/order_channel_list_api_response_model.dart';
import 'package:restaurant_pos_system/data/models/order_detail_api_response_model.dart';
import 'package:restaurant_pos_system/data/models/pending_bill.dart';
import 'package:restaurant_pos_system/data/models/company_info_model.dart';
import '../../core/constants/api_constants.dart';
import '../../core/utils/connectivity_helper.dart';

class ApiService {
  ApiService._();

  static Map<String, String> _bearerHeaders([String? token]) {
    final effectiveToken = token ?? HiveService.getAuthToken();
    return {
      'Accept': 'application/json',
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $effectiveToken',
    };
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

  /// Generic POST/PUT/DELETE request method with raw body
  static Future<dynamic>? apiRequestHttpRawBody(
    String endpoint,
    Map<String, dynamic> body, {
    String method = 'POST',
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final headers = <String, String>{'Content-Type': 'application/json'};

      // Only add Authorization header if we have a token and it's not the auth endpoint
      final authToken = HiveService.getAuthToken();
      if (authToken.isNotEmpty && endpoint != ApiConstants.auth) {
        headers['Authorization'] = 'Bearer $authToken';
      }

      final request = http.Request(
        method,
        Uri.parse(ApiConstants.baseUrl + endpoint),
      );
      request.body = json.encode(body);
      request.headers.addAll(headers);

      final streamedResponse = await request.send();
      final responseData = await streamedResponse.stream.toBytes();
      final responseString = utf8.decode(responseData, allowMalformed: true);

      dynamic jsonData;
      try {
        // Defensive parsing: server may return empty body or non-JSON (e.g., 204/empty)
        if (responseString.trim().isEmpty) {
          if (kDebugMode) {
            debugPrint(
              'Empty response body for endpoint: $endpoint (status: ${streamedResponse.statusCode})',
            );
          }

          if (streamedResponse.statusCode >= 200 &&
              streamedResponse.statusCode < 300) {
            // Success with empty body -> minimal success map
            jsonData = {
              'isSuccess': true,
              'message': '',
              'data': {},
              'statusCode': streamedResponse.statusCode,
            };
          } else {
            // Error with empty body -> return structured error map so callers can handle it
            jsonData = {
              'isSuccess': false,
              'message': 'Empty response body',
              'data': {},
              'statusCode': streamedResponse.statusCode,
            };
          }
        } else {
          // Non-empty body. Try parsing JSON; if it fails, wrap raw text in an error map for non-2xx,
          // or attempt to parse for 2xx.
          try {
            jsonData = jsonDecode(responseString);
          } catch (e) {
            if (kDebugMode) {
              debugPrint(
                'Response not JSON for $endpoint (status ${streamedResponse.statusCode}): $responseString',
              );
            }

            if (streamedResponse.statusCode >= 200 &&
                streamedResponse.statusCode < 300) {
              // 2xx but not JSON -> treat as success with raw message
              jsonData = {
                'isSuccess': true,
                'message': responseString,
                'data': {},
                'statusCode': streamedResponse.statusCode,
              };
            } else {
              // Non-2xx and non-JSON -> error map with raw body as message
              jsonData = {
                'isSuccess': false,
                'message': responseString,
                'data': {},
                'statusCode': streamedResponse.statusCode,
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

      // Handle bad gateway
      if (streamedResponse.statusCode == 502 && kDebugMode) {
        debugPrint('Bad Gateway Error for endpoint: $endpoint');
      }

      // Handle unauthorized access
      if (jsonData['message'] == 'Unauthorized' || jsonData['error'] == 2) {
        if (kDebugMode) {
          debugPrint(
            'Unauthorized access - Status code: ${streamedResponse.statusCode}',
          );
        }
        // Handle unauthorized navigation if needed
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

  /// Get Order Channel Types
  static Future<OrderChannelTypesModel?> getOrderChannelTypes({
    required int companyId,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final Map<String, dynamic> requestBody = {"companyId": companyId};

      if (kDebugMode) {
        debugPrint(
          'Calling getOrderChannelTypes API: ${ApiConstants.getOrderChannelTypes}',
        );
        debugPrint('Request Body: $requestBody');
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

  /// Save Order Head - Create new order (correct API for occupying table)
  static Future<CreateOrderHeadApiResModel?> saveOrderHead({
    String? token,
    required String orderChannelId, // Table ID
    required String waiterId,
    required String customerName,
    required int outletId,
    required String userId,
    String custPhoneNo = "",
    int totalAdult = 1,
    int totalChild = 0,
    String custEmailId = "",
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final authToken =
          (token != null && token.isNotEmpty)
              ? token
              : HiveService.getAuthToken();

      final requestModel = CreateOrderHeadRequestModel(
        orderChannelId: orderChannelId,
        waiterId: waiterId,
        customerName: customerName,
        outletId: outletId,
        userId: userId,
        custPhoneNo: custPhoneNo,
        totalAdult: totalAdult,
        totalChild: totalChild,
        custEmailId: custEmailId,
      );
      debugPrint('[API Call] Request Body: ${requestModel.toJson()}');
      if (kDebugMode) {
        debugPrint('[API Call] saveOrderHead - Table: $orderChannelId');
        debugPrint('[API Call] Request Body: ${requestModel.toJson()}');
      }

      final response = await http.post(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.createOrderHead}'),
        headers: _bearerHeaders(authToken),
        body: json.encode(requestModel.toJson()),
      );

      if (kDebugMode) {
        debugPrint(
          '[API Call] saveOrderHead Response Status: ${response.statusCode}',
        );
        debugPrint('[API Call] saveOrderHead Response: ${response.body}');
      }

      if (response.statusCode == 200) {
        final responseData = json.decode(response.body);
        return CreateOrderHeadApiResModel.fromJson(responseData);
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

      final response = await http.post(
        Uri.parse('${ApiConstants.baseUrl}Setting/OrderChannelListByType'),
        headers: _bearerHeaders(),
        body: json.encode(requestBody),
      );

      if (kDebugMode) {
        debugPrint('[Table Manager] Response Status: ${response.statusCode}');
        debugPrint('[Table Manager] Response Body: ${response.body}');
      }

      if (response.statusCode == 200) {
        final responseData = json.decode(response.body);
        return OrderChannelListApiResponseModel.fromJson(responseData);
      } else {
        if (kDebugMode) {
          debugPrint('[Table Manager] API Failed: ${response.statusCode}');
        }
        return null;
      }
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

      final response = await http.post(
        Uri.parse('${ApiConstants.baseUrl}Order/getRunningTable'),
        headers: _bearerHeaders(token),
        body: json.encode(requestBody),
      );

      if (kDebugMode) {
        debugPrint('[API] getRunningTable status: ${response.statusCode}');
        debugPrint('[API] getRunningTable body: ${response.body}');
      }

      if (response.statusCode == 200) {
        return json.decode(response.body) as Map<String, dynamic>;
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

      final response = await http.post(
        Uri.parse('${ApiConstants.baseUrl}Order/getOrderDetailById'),
        headers: _bearerHeaders(authToken),
        body: json.encode(requestBody),
      );

      if (kDebugMode) {
        debugPrint('[API Call] getOrderDetailById - Order: $orderId');
        debugPrint('[Cart Loaded] Response Status: ${response.statusCode}');
      }

      if (response.statusCode == 200) {
        final responseData = json.decode(response.body);
        if (kDebugMode) {
          debugPrint('[Cart Loaded] Order $orderId data retrieved');
        }
        return OrderDetailApiResponseModel.fromJson(responseData);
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
        final response = await http
            .post(
              Uri.parse('${ApiConstants.baseUrl}Order/UpdateOrderHeadStatus'),
              headers: _bearerHeaders(authToken),
              body: json.encode(body),
            )
            .timeout(const Duration(seconds: 20));

        if (kDebugMode) {
          debugPrint(
            '[API Call] UpdateOrderHeadStatus - Order: $orderHeadId -> statusId: $statusId, HTTP: ${response.statusCode}',
          );
          debugPrint('[API Call] UpdateOrderHeadStatus Request: ${json.encode(body)}');
          debugPrint('[API Call] UpdateOrderHeadStatus Response: ${response.body}');
        }

        if (response.statusCode >= 200 && response.statusCode < 300) {
          final trimmed = response.body.trim();
          if (trimmed.isEmpty) {
            return {'isSuccess': true, 'statusCode': response.statusCode};
          }
          final decoded = json.decode(trimmed);
          if (decoded is Map<String, dynamic>) {
            return {
              ...decoded,
              if (!decoded.containsKey('statusCode'))
                'statusCode': response.statusCode,
            };
          }
          return {
            'isSuccess': true,
            'statusCode': response.statusCode,
            'data': decoded,
          };
        }

        return {
          'isSuccess': false,
          'statusCode': response.statusCode,
          'message': response.body.isNotEmpty
              ? response.body
              : 'HTTP ${response.statusCode} from server',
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

  /// Update an order channel's (physical table's) configuration status (`Setting/UpdateOrderChannelStatus`).
  ///
  /// Only use for physical table configuration state (e.g. removing/disabling a
  /// damaged or out-of-use table from restaurant configuration). Do NOT call
  /// this with `channelStatusId: 0` when cancelling or settling orders, as it can
  /// deactivate the physical table instead of making it Available.
  static Future<Map<String, dynamic>?> updateOrderChannelStatus({
    String? token,
    required String orderChannelId,
    int channelStatusId = 0,
    String status = 'Available',
    String channelType = 'Table',
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final authToken =
          (token != null && token.isNotEmpty)
              ? token
              : HiveService.getAuthToken();

      final companyId = HiveService.getCompanyId();
      final outletId =
          HiveService.getSelectedLocationId() ?? HiveService.getOutletId();

      final Map<String, dynamic> requestBody = {
        "orderChannelId": orderChannelId,
        "channelstatusId": channelStatusId,
        "status": status,
        "channelType": channelType,
        if (companyId != null && companyId > 0) "companyId": companyId,
        if (outletId != null && outletId > 0) "outletId": outletId,
      };

      final response = await http.post(
        Uri.parse('${ApiConstants.baseUrl}Setting/UpdateOrderChannelStatus'),
        headers: _bearerHeaders(authToken),
        body: json.encode(requestBody),
      );

      if (kDebugMode) {
        debugPrint(
          '[API Call] UpdateOrderChannelStatus - Table: $orderChannelId -> $status ($channelStatusId), Code: ${response.statusCode}',
        );
      }

      if (response.statusCode == 200) {
        final decoded = json.decode(response.body);
        if (decoded is Map<String, dynamic>) {
          return decoded;
        }
        return {'isSuccess': true, 'data': decoded};
      }
      return null;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[API Error] UpdateOrderChannelStatus: $e');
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

      final response = await http.post(
        Uri.parse(url),
        headers: _bearerHeaders(token),
        body: jsonEncode(requestBody),
      );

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

      final response = await http.post(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.getTablesByOutlet}'),
        headers: _bearerHeaders(),
        body: json.encode(requestBody),
      );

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

      final response = await http.post(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.getTablesByOutlet}'),
        headers: _bearerHeaders(),
        body: json.encode(requestBody),
      );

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

        final response = await http
            .post(
              Uri.parse(
                '${ApiConstants.baseUrl}${ApiConstants.getTablesByOutlet}',
              ),
              headers: _bearerHeaders(),
              body: json.encode(requestBody),
            )
            .timeout(const Duration(seconds: 30)); // Add timeout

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

  /// Get all product categories for an outlet
  static Future<Map<String, dynamic>?> getAllProductCategories({
    required int outletId,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      const endpoint = 'product/GetAllProductCategory';
      final body = {"outletId": outletId};

      if (kDebugMode) {
        debugPrint('Calling categories API: $endpoint');
        debugPrint('Request Body: $body');
      }

      final response = await apiRequestHttpRawBody(
        endpoint,
        body,
        method: 'POST',
      );

      if (response != null && kDebugMode) {
        debugPrint('Categories API Response: $response');
      }

      return response;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in getAllProductCategories: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Get all taxes for a company
  static Future<Map<String, dynamic>?> getAllTaxes({
    required int companyId,
    int? outletId,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      const endpoint = 'Order/getTaxDt';
      final body = {
        "companyId": companyId,
        if (outletId != null && outletId > 0) "outletId": outletId,
      };

      if (kDebugMode) {
        debugPrint('Calling getAllTaxes API: $endpoint');
        debugPrint('Request Body: $body');
      }

      final response = await apiRequestHttpRawBody(
        endpoint,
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
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final requestModel = CreateOrderHeadRequestModel(
        orderChannelId: orderChannelId,
        waiterId: HiveService.getWaiterId() ?? "",
        customerName: customerName,
        outletId: outletId,
        userId: HiveService.getUserId() ?? "",
        custPhoneNo: custPhoneNo ?? "",
        // At least one guest: an order exists because somebody placed it.
        // This defaulted to 0 while the sibling saveOrderHead defaulted to 1,
        // so the recorded party size depended on which method happened to be
        // used — that is why some tables report 0 guests and others 1.
        totalAdult: (totalAdult == null || totalAdult <= 0) ? 1 : totalAdult,
        totalChild: totalChild ?? 0,
        custEmailId: custEmailId ?? "",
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

  /// Create KOT with order details - Enhanced with proper endpoint support
  static Future<CreateKotWithOrderDetailsApiResModel?>
  createKotWithOrderDetails({
    required String userId,
    required int outletId,
    required String orderId,
    String kotNote = "",
    required List<Map<String, dynamic>> orderDetails,
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    final body = {
      "userId": userId,
      "outletId": outletId,
      "orderId": orderId,
      "kotNote": kotNote,
      "orderDetails": orderDetails,
    };

    if (kDebugMode) {
      debugPrint('=== KOT Creation Debug ===');
      debugPrint(
        'Endpoint: ${ApiConstants.baseUrl}${ApiConstants.createKotWithOrderDetails}',
      );
      debugPrint('userId: $userId');
      debugPrint('outletId: $outletId');
      debugPrint('orderId: $orderId');
      debugPrint('kotNote: "$kotNote"');
      debugPrint('orderDetails count: ${orderDetails.length}');
      debugPrint('orderDetails: $orderDetails');
      debugPrint('Full body: $body');
      debugPrint('Auth token: [PRESENT]');
      debugPrint('========================');
    }

    try {
      // Use the standardized API request method for consistency
      final response = await apiRequestHttpRawBody(
        ApiConstants.createKotWithOrderDetails,
        body,
        method: 'POST',
      );

      if (response != null) {
        if (kDebugMode) {
          debugPrint('createKotWithOrderDetails API Response: $response');
        }
        return CreateKotWithOrderDetailsApiResModel.fromJson(response);
      }

      return null;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in createKotWithOrderDetails: $e');
        debugPrint('StackTrace: $stackTrace');
      }
      return null;
    }
  }

  /// Create a KOT for order lines already saved on the server, sending no
  /// items (Order/CreateKotWithoutBatch).
  ///
  /// Use this to retry after [createKotWithOrderDetails] failed having already
  /// persisted its items — resending that call would duplicate them.
  static Future<CreateKotWithOrderDetailsApiResModel?> createKotWithoutBatch({
    required int outletId,
    required String orderId,
    String kotNote = "",
  }) async {
    final isConnected = await checkInternetAndGoForward();
    if (!isConnected) return null;

    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.createKotWithoutBatch,
        {"outletId": outletId, "orderId": orderId, "kotNote": kotNote},
        method: 'POST',
      );

      if (response != null) {
        if (kDebugMode) {
          debugPrint('createKotWithoutBatch API Response: $response');
        }
        return CreateKotWithOrderDetailsApiResModel.fromJson(response);
      }

      return null;
    } catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error in createKotWithoutBatch: $e');
        debugPrint('StackTrace: $stackTrace');
      }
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
        'Order/CreateBill',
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
        'Order/SavePayment',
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
    try {
      final response = await apiRequestHttpRawBody(
        ApiConstants.getPaymentDetailsByBillId,
        {"billId": billId},
      );

      if (response == null) return null;
      if (response['isSuccess'] != true) return null;

      final payments = response['data'];
      if (payments is! List) return null;

      return payments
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

      final response = await apiRequestHttpRawBody('Order/GetBillForReprint', requestBody);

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
        'Order/getBillDetailByBillId',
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

  /// Check internet connectivity
  static Future<bool> checkInternetAndGoForward() async {
    return await ConnectivityHelper.hasInternetConnection();
  }
}
