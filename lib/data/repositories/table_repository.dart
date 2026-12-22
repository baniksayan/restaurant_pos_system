import 'package:flutter/foundation.dart';

import '../local/hive_service.dart';
import '../models/order_channel_list_api_response_model.dart';
import '../models/restaurant_table.dart';
import '../remote/api_service.dart';

class TableRepository {
  TableRepository._();

  /// Fetch tables using OrderChannelListByType API - REAL API INTEGRATION
  static Future<List<RestaurantTable>> fetchTablesFromOrderChannelAPI({
    required String token,
    required int outletId,
    String? locationName,
    String orderChannelType = "Table",
  }) async {
    try {
      debugPrint('[TableRepo] Calling OrderChannelListByType API...');
      debugPrint('[TableRepo] Auth Token: [PRESENT]');
      debugPrint('[TableRepo] OutletId: $outletId');
      debugPrint('[TableRepo] OrderChannelType: $orderChannelType');

      final response = await ApiService.getOrderChannelListByType(
        token: token,
        outletId: outletId,
        orderChannelType: orderChannelType,
      );

      if (response != null && response.isSuccess == true) {
        debugPrint('[TableRepo] API Success: ${response.isSuccess}');
        debugPrint('[TableRepo] API Message: ${response.message}');
        debugPrint('[TableRepo] Raw API Response Data: ${response.data}');
        debugPrint('[TableRepo] Tables Count: ${response.data?.length ?? 0}');

        if (response.data != null && response.data!.isNotEmpty) {
          // Convert API data to RestaurantTable objects for the requested channel type
          final apiTables = _convertApiDataToRestaurantTables(
            response.data!,
            locationName: locationName,
            locationId: outletId,
            orderChannelType: orderChannelType,
          );
          debugPrint(
            '[TableRepo] Successfully converted ${apiTables.length} tables from API',
          );

          // Debug print each table
          for (final table in apiTables) {
            debugPrint(
              '[TableRepo] Table: ${table.name} - Status: ${table.status} - Orders: ${table.activeOrders.length}',
            );
            for (final order in table.activeOrders) {
              debugPrint(
                '[TableRepo] Order: ${order.generatedOrderNo} - Status: ${order.orderStatus} - Billed: ${order.isBilled}',
              );
            }
          }

          return apiTables;
        } else {
          debugPrint('[TableRepo] No tables found in API response');
          return [];
        }
      } else {
        debugPrint('[TableRepo] API Failed or returned unsuccessful response');
        debugPrint('[TableRepo] Response: $response');
        return [];
      }
    } catch (e) {
      debugPrint('[TableRepo] Error fetching tables: $e');
      if (kDebugMode) {
        debugPrint('[TableRepo] Stack trace: ${StackTrace.current}');
      }
      return [];
    }
  }

  static bool _matchesChannelType(String? actualType, String requestedType) {
    final expected = requestedType.trim().toLowerCase();
    final actual = (actualType ?? '').trim().toLowerCase();
    if (expected.isEmpty || expected == 'all') return true;
    if (actual.isEmpty) return true;
    if ((expected == 'phone' || expected == 'phoneorder') &&
        (actual == 'phone' || actual == 'phoneorder')) {
      return true;
    }
    if ((expected == 'takeaway' || expected == 'take away') &&
        (actual == 'takeaway' || actual == 'take away')) {
      return true;
    }
    return actual == expected;
  }

  /// Convert API data to RestaurantTable objects using YOUR real JSON structure
  static List<RestaurantTable> _convertApiDataToRestaurantTables(
    List<TableData> apiTables, {
    String? locationName,
    int? locationId,
    String orderChannelType = 'Table',
  }) {
    debugPrint(
      '[TableRepo] Converting ${apiTables.length} API channels for type=$orderChannelType',
    );
    debugPrint('[TableRepo] Raw API tables data: $apiTables');

    return apiTables
        .where((table) {
          final matches = _matchesChannelType(
            table.channelType,
            orderChannelType,
          );
          debugPrint(
            '[TableRepo] Channel ${table.name}: channelType=${table.channelType}, matches=$matches',
          );
          return matches;
        })
        .map((table) {
          debugPrint('[TableRepo] Processing table: ${table.name}');
          debugPrint('[TableRepo] Table ID: ${table.orderChannelId}');
          debugPrint('[TableRepo] Table capacity: ${table.capacity}');
          debugPrint('[TableRepo] Raw orderList: ${table.orderList}');

          // Filter out empty, cancelled, and settled/vacated/completed orders directly from backend response
          final activeOrders =
              table.orderList
                  ?.where(
                    (order) {
                      if (order.orderId == null ||
                          order.orderId!.isEmpty ||
                          order.orderId ==
                              "00000000-0000-0000-0000-000000000000") {
                        return false;
                      }
                      final status =
                          (order.orderStatus ?? '').toLowerCase().trim();
                      if (status.contains('cancel') ||
                          status.contains('delet') ||
                          status.contains('remov') ||
                          status.contains('void') ||
                          status.contains('inactiv') ||
                          status.contains('settle') ||
                          status.contains('vacat') ||
                          status.contains('complet') ||
                          status.contains('closed') ||
                          status.contains('paid') ||
                          status == 'bill settled' ||
                          status == 'paid in full') {
                        return false;
                      }
                      return true;
                    },
                  )
                  .map((order) {
                    debugPrint(
                      '[TableRepo] Creating ActiveOrder: ${order.generatedOrderNo}',
                    );
                    final storedKotNo = HiveService.getOrderKotNumber(order.orderId!);
                    final isKotCreated = storedKotNo != null && storedKotNo.isNotEmpty;
                    return ActiveOrder(
                      orderId: order.orderId!,
                      generatedOrderNo: order.generatedOrderNo ?? 'Unknown',
                      orderStatus: order.orderStatus ?? 'Active',
                      isBilled: order.isBilled ?? false,
                      billId: HiveService.getOrderBillId(order.orderId!),
                      isKotCreated: isKotCreated,
                      kotNumber: storedKotNo,
                      totalAdult: order.totalAdult,
                      totalChild: order.totalChild,
                    );
                  })
                  .toList() ??
              [];

          debugPrint(
            '[TableRepo] Table ${table.name}: ${activeOrders.length} active orders',
          );

          // Determine enhanced table status based on order progression from backend
          final TableStatus tableStatus;
          final kotGenerated = activeOrders.any((order) => order.hasKotGenerated);
          final billGenerated = activeOrders.any((order) => order.isBilled);

          if (activeOrders.isEmpty) {
            tableStatus = TableStatus.available;
          } else if (billGenerated) {
            // Bill has been generated for order(s) on this table awaiting payment
            tableStatus = TableStatus.billGenerated;
          } else if (kotGenerated) {
            // Orders have been sent to kitchen / KOT generated
            tableStatus = TableStatus.kotGenerated;
          } else {
            // Orders exist but KOT not yet generated (occupied & order in progress)
            tableStatus = TableStatus.occupied;
          }

          debugPrint(
            '[TableRepo] Table ${table.name}: status=$tableStatus, orders=${activeOrders.length}, billed=$billGenerated',
          );

          final resolvedLocation =
              (locationName != null && locationName.isNotEmpty)
                  ? locationName
                  : (HiveService.getSelectedLocationName() ?? '');
          final resolvedLocationId =
              locationId ??
              HiveService.getSelectedLocationId() ??
              HiveService.getOutletId();

          return RestaurantTable(
            id: table.orderChannelId ?? '',
            name: table.name ?? 'Unknown Table',
            capacity: table.capacity ?? 0,
            location: resolvedLocation,
            locationId: resolvedLocationId,
            status: tableStatus,
            kotGenerated: kotGenerated,
            billGenerated: billGenerated,
            channelType:
                (table.channelType != null &&
                        table.channelType!.trim().isNotEmpty)
                    ? table.channelType!.trim()
                    : orderChannelType,
            activeOrders: activeOrders,
          );
        })
        .toList();
  }

  /// Debug method to verify data conversion
  static void debugPrintTableData(List<RestaurantTable> tables) {
    debugPrint('[TableRepo] === DEBUG TABLE DATA ===');
    debugPrint('[TableRepo] Total tables: ${tables.length}');
    for (final table in tables) {
      debugPrint('[TableRepo] Table: ${table.name}');
      debugPrint('[TableRepo] ID: ${table.id}');
      debugPrint('[TableRepo] Capacity: ${table.capacity}');
      debugPrint('[TableRepo] Location: ${table.location}');
      debugPrint('[TableRepo] Status: ${table.status}');
      debugPrint('[TableRepo] KOT Generated: ${table.kotGenerated}');
      debugPrint('[TableRepo] Bill Generated: ${table.billGenerated}');
      debugPrint('[TableRepo] Active Orders (${table.activeOrders.length}):');
      for (final order in table.activeOrders) {
        debugPrint(
          '[TableRepo] - ${order.generatedOrderNo} (${order.orderStatus}) - Billed: ${order.isBilled}',
        );
      }
      debugPrint('[TableRepo] ---');
    }
    debugPrint('[TableRepo] === END DEBUG ===');
  }

  /// Helper method to get table statistics
  static Map<String, int> getTableStatistics(List<RestaurantTable> tables) {
    final stats = {
      'total': tables.length,
      'available': 0,
      'occupied': 0,
      'reserved': 0,
      'outOfOrder': 0,
      'totalActiveOrders': 0,
      'billedOrders': 0,
    };

    for (final table in tables) {
      switch (table.status) {
        case TableStatus.available:
          stats['available'] = (stats['available'] ?? 0) + 1;
          break;
        case TableStatus.occupied:
          stats['occupied'] = (stats['occupied'] ?? 0) + 1;
          break;
        case TableStatus.kotGenerated:
          stats['occupied'] =
              (stats['occupied'] ?? 0) +
              1; // Count as occupied for backward compatibility
          break;
        case TableStatus.billGenerated:
          stats['occupied'] =
              (stats['occupied'] ?? 0) +
              1; // Count as occupied for backward compatibility
          break;
        case TableStatus.billSettled:
          stats['occupied'] =
              (stats['occupied'] ?? 0) +
              1; // Count as occupied for backward compatibility
          break;
        case TableStatus.reserved:
          stats['reserved'] = (stats['reserved'] ?? 0) + 1;
          break;
        case TableStatus.outOfOrder:
          stats['outOfOrder'] = (stats['outOfOrder'] ?? 0) + 1;
          break;
      }

      stats['totalActiveOrders'] =
          (stats['totalActiveOrders'] ?? 0) + table.activeOrders.length;
      stats['billedOrders'] =
          (stats['billedOrders'] ?? 0) +
          table.activeOrders.where((order) => order.isBilled).length;
    }

    debugPrint('[TableRepo] Table Statistics: $stats');
    return stats;
  }
}
