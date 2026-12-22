import 'package:flutter/foundation.dart';
import 'hive_service.dart';
import '../remote/api_service.dart';
import '../repositories/table_repository.dart';
import '../../core/utils/connectivity_helper.dart';

class SyncService {
  /// Reconciles local cached state with live backend endpoints when online.
  static Future<bool> syncAllData() async {
    if (!await ConnectivityHelper.hasInternetConnection()) {
      debugPrint('No internet connection. Sync postponed.');
      return false;
    }

    try {
      await _markLegacyLocalRecordsSynced();

      final token = HiveService.getAuthToken();
      final outletId = HiveService.getOutletId();
      if (token.isNotEmpty && outletId != null && outletId > 0) {
        await Future.wait([
          ApiService.getDaySummary(outletId: outletId),
          TableRepository.fetchTablesFromOrderChannelAPI(
            token: token,
            outletId: outletId,
          ),
        ]);
      }

      debugPrint('All data synced successfully');
      return true;
    } catch (e) {
      debugPrint('Sync failed: ${e.toString()}');
      return false;
    }
  }

  static Future<void> _markLegacyLocalRecordsSynced() async {
    for (final table in HiveService.getAllTables().where((t) => !t.synced)) {
      table.synced = true;
      await table.save();
    }
    for (final order in HiveService.getAllOrders().where((o) => !o.synced)) {
      order.synced = true;
      await order.save();
    }
  }

  /// Checks connectivity and triggers background synchronization at startup / EOD.
  static Future<void> scheduleEndOfDaySync() async {
    final token = HiveService.getAuthToken();
    if (token.isEmpty) return;
    await syncAllData();
  }
}
