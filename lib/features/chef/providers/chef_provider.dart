import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/data/models/auth_api_res_model.dart';
import 'package:restaurant_pos_system/features/chef/data/chef_api.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/dashboard_provider.dart';
import '../models/chef_order_model.dart';

class ChefProvider extends ChangeNotifier {
  List<ChefOrder> _orders = [];
  final List<ChefMenuItem> _menuItems = [];
  final Set<String> _updatingOrderIds = {};
  bool _isLoading = false;
  String? _errorMessage;
  String _selectedStatusFilter = 'All Statuses';
  String _selectedLocation = '';
  int? _selectedLocationId;
  int _currentTabIndex = 0; // 0 = All, 1 = Queue, 2 = Preparing, 3 = Serve
  Timer? _pollingTimer;

  List<LocationSection> _locations = [];

  final List<String> _statusFilters = [
    'All Statuses',
    'Pending',
    'Preparing',
    'Ready to Serve',
  ];

  List<ChefOrder> get orders => _orders;
  List<ChefMenuItem> get menuItems => _menuItems;
  List<ChefMenuItem> get filteredMenuItems => _menuItems;
  bool get isLoading => _isLoading;
  bool isOrderUpdating(String orderId) => _updatingOrderIds.contains(orderId);
  String? get errorMessage => _errorMessage;
  String get selectedStatusFilter => _selectedStatusFilter;
  String get selectedLocation => _selectedLocation;
  int? get selectedLocationId => _selectedLocationId;
  List<LocationSection> get locations => _locations;
  List<String> get statusFilters => _statusFilters;
  List<String> get availableCategories => [
    'All',
    'Main Course',
    'Starters',
    'Breads',
  ];
  String get selectedMenuCategory => 'All';
  int get currentTabIndex => _currentTabIndex;

  ChefProvider({
    bool autoStartPolling = true,
    bool autoFetch = true,
  }) {
    loadFromHive();
    if (autoFetch) {
      fetchOrders();
    }
    if (autoStartPolling) {
      _startPolling();
    }
  }

  /// Hydrate full KDS state (locations, selected location, tab index, and filter)
  /// from local Hive storage.
  void loadFromHive({bool autoFetch = false}) {
    loadLocationsFromHive(notify: false);
    _currentTabIndex = HiveService.getKdsSelectedTabIndex() ?? 0;
    _selectedStatusFilter =
        HiveService.getKdsSelectedStatusFilter() ?? 'All Statuses';
    notifyListeners();
    if (_pollingTimer == null || !_pollingTimer!.isActive) {
      _startPolling();
    }
    if (autoFetch) {
      fetchOrders();
    }
  }

  void startPolling() => _startPolling();

  void stopPolling() {
    _pollingTimer?.cancel();
    _pollingTimer = null;
  }

  void _startPolling() {
    _pollingTimer?.cancel();
    _pollingTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      fetchOrders(silent: true);
    });
  }

  void loadLocationsFromHive({bool notify = true}) {
    final storedLocations = HiveService.getLocations();
    if (storedLocations.isNotEmpty) {
      _locations = mapApiLocationsToSections(storedLocations);
      final savedName = HiveService.getSelectedLocationName();
      final savedId =
          HiveService.getSelectedLocationId() ?? HiveService.getOutletId();

      LocationSection? matched;
      if (savedId != null && savedId > 0) {
        matched = _locations.where((l) => l.id == savedId).firstOrNull;
      }
      if (matched == null && savedName != null && savedName.trim().isNotEmpty) {
        final cleanSaved = savedName.trim().toLowerCase();
        matched = _locations.where((l) =>
            l.name == savedName ||
            l.name.trim().toLowerCase() == cleanSaved).firstOrNull;
      }

      if (matched != null) {
        _selectedLocation = matched.name;
        _selectedLocationId = matched.id;
      } else {
        _selectedLocation = _locations.first.name;
        _selectedLocationId = _locations.first.id;
      }

      if (_selectedLocationId != null) {
        HiveService.setOutletId(_selectedLocationId!);
        HiveService.setSelectedLocationId(_selectedLocationId!);
      }
      HiveService.setSelectedLocationName(_selectedLocation);
    } else {
      _locations = [];
      _selectedLocation = '';
      _selectedLocationId = HiveService.getOutletId();
    }
    if (notify) {
      notifyListeners();
    }
  }

  Future<void> updateLocationsFromApi(List<Location> apiLocations) async {
    if (apiLocations.isEmpty) return;
    await HiveService.saveLocations(apiLocations);
    _locations = mapApiLocationsToSections(apiLocations);
    final savedName = HiveService.getSelectedLocationName();
    final savedId =
        HiveService.getSelectedLocationId() ?? HiveService.getOutletId();

    LocationSection? matched;
    if (savedId != null && savedId > 0) {
      matched = _locations.where((l) => l.id == savedId).firstOrNull;
    }
    if (matched == null && savedName != null && savedName.trim().isNotEmpty) {
      final cleanSaved = savedName.trim().toLowerCase();
      matched = _locations.where((l) =>
          l.name == savedName ||
          l.name.trim().toLowerCase() == cleanSaved).firstOrNull;
    }

    if (matched != null) {
      _selectedLocation = matched.name;
      _selectedLocationId = matched.id;
    } else {
      _selectedLocation = _locations.first.name;
      _selectedLocationId = _locations.first.id;
    }

    if (_selectedLocationId != null) {
      HiveService.setOutletId(_selectedLocationId!);
      await HiveService.setSelectedLocationId(_selectedLocationId!);
    }
    await HiveService.setSelectedLocationName(_selectedLocation);
    notifyListeners();
  }

  static List<LocationSection> mapApiLocationsToSections(
    List<Location> apiLocations,
  ) {
    const icons = [
      Icons.storefront_rounded,
      Icons.restaurant_rounded,
      Icons.soup_kitchen_rounded,
      Icons.local_dining_rounded,
      Icons.lunch_dining_rounded,
      Icons.dinner_dining_rounded,
      Icons.coffee_rounded,
    ];
    const colors = [
      Colors.blue,
      Colors.teal,
      Colors.orange,
      Colors.purple,
      Colors.indigo,
      Colors.deepOrange,
    ];

    return apiLocations.asMap().entries.map((entry) {
      final index = entry.key;
      final loc = entry.value;
      final name = loc.locationName?.trim().isNotEmpty == true
          ? loc.locationName!.trim()
          : 'Location ${loc.locationId ?? index + 1}';
      return LocationSection(
        name,
        icons[index % icons.length],
        colors[index % colors.length],
        id: loc.locationId,
        type: loc.locationType,
        address: loc.locAddress,
      );
    }).toList();
  }

  void reset() {
    _pollingTimer?.cancel();
    _orders = [];
    _locations = [];
    _updatingOrderIds.clear();
    _selectedLocation = '';
    _selectedLocationId = null;
    _isLoading = false;
    _errorMessage = null;
    _currentTabIndex = 0;
    _selectedStatusFilter = 'All Statuses';
    HiveService.setKdsSelectedTabIndex(0);
    HiveService.setKdsSelectedStatusFilter('All Statuses');
    notifyListeners();
  }

  bool _isDisposed = false;

  @override
  void dispose() {
    _isDisposed = true;
    _pollingTimer?.cancel();
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (_isDisposed) return;
    super.notifyListeners();
  }

  /// Fetch latest orders from backend for active outlet and replace local orders
  Future<void> fetchOrders({
    int? outletId,
    bool silent = false,
    bool forceRefresh = false,
  }) async {
    final targetOutletId =
        outletId ?? _selectedLocationId ?? HiveService.getOutletId();

    if (!silent) {
      _isLoading = true;
      _errorMessage = null;
      notifyListeners();
    }

    try {
      final result = await ChefApi.fetchChefOrdersResult(
        outletId: targetOutletId,
      );
      if (result.isSuccess) {
        _orders = result.data ?? const [];
        _errorMessage = null;
      } else if (!silent || _orders.isEmpty) {
        _errorMessage = result.message;
      }
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('ChefProvider.fetchOrders error: $e');
        debugPrint('$st');
      }
      if (!silent) {
        _errorMessage = e.toString();
      }
    } finally {
      if (!silent) {
        _isLoading = false;
      }
      notifyListeners();
    }
  }

  // Filtered orders for currently active tab + status dropdown filter
  List<ChefOrder> get filteredOrders {
    List<ChefOrder> tabOrders;

    switch (_currentTabIndex) {
      case 0: // All: Shows all active orders (Pending, Preparing, Ready)
        tabOrders =
            _orders
                .where(
                  (o) =>
                      o.status == ChefOrderStatus.pending ||
                      o.status == ChefOrderStatus.preparing ||
                      o.status == ChefOrderStatus.ready,
                )
                .toList();
        break;
      case 1: // Queue: Only Pending
        tabOrders =
            _orders.where((o) => o.status == ChefOrderStatus.pending).toList();
        break;
      case 2: // Preparing: In Kitchen
        tabOrders =
            _orders
                .where((o) => o.status == ChefOrderStatus.preparing)
                .toList();
        break;
      case 3: // Serve: Ready to Serve
      default:
        tabOrders =
            _orders.where((o) => o.status == ChefOrderStatus.ready).toList();
        break;
    }

    // Apply status filter dropdown if selected and not "All Statuses"
    if (_selectedStatusFilter != 'All Statuses') {
      tabOrders =
          tabOrders.where((o) {
            switch (_selectedStatusFilter.toLowerCase()) {
              case 'pending':
                return o.status == ChefOrderStatus.pending;
              case 'preparing':
                return o.status == ChefOrderStatus.preparing;
              case 'ready to serve':
              case 'ready':
                return o.status == ChefOrderStatus.ready;
              case 'served':
                return o.status == ChefOrderStatus.served;
              default:
                return true;
            }
          }).toList();
    }

    return tabOrders;
  }

  // Footer tab badge counts
  int get allActiveCount =>
      _orders
          .where(
            (o) =>
                o.status == ChefOrderStatus.pending ||
                o.status == ChefOrderStatus.preparing ||
                o.status == ChefOrderStatus.ready,
          )
          .length;

  int get queueCount =>
      _orders.where((o) => o.status == ChefOrderStatus.pending).length;
  int get preparingCount =>
      _orders.where((o) => o.status == ChefOrderStatus.preparing).length;
  int get serveCount =>
      _orders.where((o) => o.status == ChefOrderStatus.ready).length;
  int get totalOrdersCount => _orders.length;

  /// Reject a single dish line on a KOT ticket via `Order/updateKotDetails`
  /// (`statusId: 4` with `reason`). Any child add-on/choice rows sharing its
  /// `orderDetailId` are removed together with the dish locally.
  Future<bool> rejectOrderItem(
    String orderId,
    String kotId,
    String reason, {
    String? orderDetailId,
  }) async {
    final trimmedKotId = kotId.trim();
    if (trimmedKotId.isEmpty) return false;

    final index = _orders.indexWhere((o) => o.id == orderId);
    if (index == -1) return false;

    final previous = _orders[index].copyWith(
      items: List<ChefOrderItem>.from(_orders[index].items),
    );
    final trimmedDetailId = orderDetailId?.trim();

    final remainingItems =
        _orders[index].items.where((item) {
          if (item.id == trimmedKotId) return false;
          if (trimmedDetailId != null &&
              trimmedDetailId.isNotEmpty &&
              item.parentOrderDetailId?.trim() == trimmedDetailId) {
            return false;
          }
          return true;
        }).toList();

    if (remainingItems.isEmpty) {
      _orders[index].status = ChefOrderStatus.rejected;
      _orders[index].rejectionReason = reason;
      _orders[index].completedTime = DateTime.now();
    } else {
      _orders[index] = _orders[index].copyWith(items: remainingItems);
    }
    notifyListeners();

    try {
      final result = await ChefApi.updateKotStatusResult(
        kotId: trimmedKotId,
        statusId: 4,
        reason: reason,
      );
      if (!result.isSuccess) {
        _orders[index] = previous;
        _errorMessage = result.message;
        notifyListeners();
        return false;
      }
      _errorMessage = null;
      await fetchOrders(silent: true);
      return true;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('ChefProvider.rejectOrderItem error: $e');
      }
      _orders[index] = previous;
      notifyListeners();
      return false;
    }
  }

  // Filter & Navigation controls
  void changeTabIndex(int index) {
    _currentTabIndex = index;
    HiveService.setKdsSelectedTabIndex(index);
    notifyListeners();
  }

  void changeStatusFilter(String status) {
    _selectedStatusFilter = status;
    HiveService.setKdsSelectedStatusFilter(status);
    notifyListeners();
  }

  Future<void> changeLocation(
    String location, {
    int? outletId,
    bool fetchNewOrders = true,
  }) async {
    // Ensure locations are hydrated if currently empty
    if (_locations.isEmpty) {
      loadLocationsFromHive(notify: false);
    }

    final cleanLoc = location.trim().toLowerCase();
    final matched = _locations.where((l) =>
        l.name == location ||
        l.name.trim().toLowerCase() == cleanLoc).firstOrNull;

    final resolvedId = outletId ??
        matched?.id ??
        HiveService.getLocations()
            .where((l) =>
                l.locationName == location ||
                l.locationName?.trim().toLowerCase() == cleanLoc)
            .firstOrNull
            ?.locationId;

    if (_selectedLocation == location &&
        _selectedLocationId == resolvedId &&
        (resolvedId != null && resolvedId > 0)) {
      return;
    }

    _selectedLocation = location;

    if (resolvedId != null && resolvedId > 0) {
      _selectedLocationId = resolvedId;
      HiveService.setOutletId(resolvedId);
      await HiveService.setSelectedLocationId(resolvedId);
    }
    await HiveService.setSelectedLocationName(location);

    // Clear current orders immediately so stale orders from previous outlet
    // are never displayed.
    _orders = [];
    _updatingOrderIds.clear();
    _errorMessage = null;
    notifyListeners();

    if (fetchNewOrders) {
      await fetchOrders(outletId: _selectedLocationId, forceRefresh: true);
    }
  }

  // Order state workflow:
  // Step 1: In Queue -> Chef approves order, moving it to Preparing
  Future<bool> approveOrder(String orderId) {
    return _updateOrderStatusOptimistic(
      orderId,
      ChefOrderStatus.preparing,
      apiStatus: 'preparing',
      setStartedPreparing: true,
    );
  }

  // Step 1: In Queue -> Chef rejects order
  Future<bool> rejectOrder(String orderId, String reason) {
    return _updateOrderStatusOptimistic(
      orderId,
      ChefOrderStatus.rejected,
      apiStatus: 'rejected',
      setRejectionReason: reason,
      setCompletedTime: true,
    );
  }

  // Step 2: In Preparing -> Chef marks Ready to Serve, moving it to Serve
  Future<bool> markReadyToServe(String orderId) {
    return _updateOrderStatusOptimistic(
      orderId,
      ChefOrderStatus.ready,
      apiStatus: 'ready',
    );
  }

  // Step 3: Visual handover confirmation at the kitchen pass
  // Chef confirms food is placed on pass for Operator/Waiter collection.
  // Note: Backend status remains STATUS 3. STATUS 5 is completed by Operator/Waiter.
  void confirmPassHandover(String orderId) {
    // Local visual confirmation only - does NOT call backend status 5
    notifyListeners();
  }

  // Alias for backward compatibility
  void giveOrder(String orderId) => confirmPassHandover(orderId);

  /// Internal helper: optimistic update + backend sync via UpdateKotHeadStatus / updateKotDetails
  Future<bool> _updateOrderStatusOptimistic(
    String orderId,
    ChefOrderStatus targetStatus, {
    required String apiStatus,
    bool setStartedPreparing = false,
    bool setCompletedTime = false,
    String? setRejectionReason,
  }) async {
    // Negative test guard: Chef cannot mark STATUS 5 (Served)
    if (targetStatus == ChefOrderStatus.served) {
      if (kDebugMode) {
        debugPrint(
          '[ChefProvider] Chef cannot set STATUS 5 (Served). Operator/Waiter owns this transition.',
        );
      }
      return false;
    }

    if (_updatingOrderIds.contains(orderId)) return false;

    final index = _orders.indexWhere((o) => o.id == orderId);
    if (index == -1) return false;

    final previous = _orders[index].copyWith();
    _updatingOrderIds.add(orderId);
    _errorMessage = null;

    // Apply optimistic changes locally
    _orders[index].status = targetStatus;
    if (setStartedPreparing) {
      _orders[index].startedPreparingTime = DateTime.now();
    }
    if (setCompletedTime) {
      _orders[index].completedTime = DateTime.now();
    }
    if (setRejectionReason != null) {
      _orders[index].rejectionReason = setRejectionReason;
    }
    notifyListeners();

    try {
      // Map local chef status to KOT status id
      int kotStatusId;
      switch (targetStatus) {
        case ChefOrderStatus.pending:
          kotStatusId = 1;
          break;
        case ChefOrderStatus.preparing:
          kotStatusId = 2;
          break;
        case ChefOrderStatus.ready:
          kotStatusId = 3;
          break;
        case ChefOrderStatus.rejected:
          kotStatusId = 4;
          break;
        case ChefOrderStatus.served:
          return false; // Strictly forbidden for Chef
      }

      final headId = _orders[index].kotHeadId?.trim();
      final bool updated;
      String? failureMessage;
      if (headId != null && headId.isNotEmpty) {
        final result = await ChefApi.updateKotHeadStatusResult(
          kotHeadId: headId,
          statusId: kotStatusId,
          reason: setRejectionReason,
        );
        updated = result.isSuccess;
        if (!updated) failureMessage = result.message;
      } else {
        final kotIds =
            _orders[index].items
                .map((i) => i.id)
                .where((id) => id.isNotEmpty)
                .toSet()
                .toList();
        final targetIds = kotIds.isNotEmpty ? kotIds : [orderId];
        final results = await Future.wait(
          targetIds.map(
            (k) => ChefApi.updateKotStatusResult(
              kotId: k,
              statusId: kotStatusId,
              reason: setRejectionReason,
            ),
          ),
        );
        final failed = results.where((r) => !r.isSuccess).firstOrNull;
        updated = failed == null;
        failureMessage = failed?.message;
      }

      if (!updated) {
        // Revert optimistic changes if update failed
        _orders[index] = previous;
        _errorMessage =
            (failureMessage != null && failureMessage.trim().isNotEmpty)
                ? failureMessage.trim()
                : 'Could not update order status.';
        notifyListeners();
        return false;
      }

      _errorMessage = null;
      // On success, refresh to pick up any backend-side changes
      await fetchOrders(silent: true);
      return true;
    } catch (e) {
      if (kDebugMode) debugPrint('ChefProvider._updateOrderStatus error: $e');
      _orders[index] = previous;
      _errorMessage = 'Could not update order status.';
      notifyListeners();
      return false;
    } finally {
      _updatingOrderIds.remove(orderId);
      notifyListeners();
    }
  }
}
