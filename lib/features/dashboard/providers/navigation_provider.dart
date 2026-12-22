import 'package:flutter/material.dart';

class NavigationProvider extends ChangeNotifier {
  int _currentIndex = 0;
  String? _selectedTableId;
  String? _selectedTableName;
  String? _selectedLocation;

  // Added properties
  String? _selectedOrderType;
  String? _customerName;
  String? _customerPhone;

  int get currentIndex => _currentIndex;
  String? get selectedTableId => _selectedTableId;
  String? get selectedTableName => _selectedTableName;
  String? get selectedLocation => _selectedLocation;

  // Added getters
  String? get selectedOrderType => _selectedOrderType;
  String? get customerName => _customerName;
  String? get customerPhone => _customerPhone;

  void navigateToIndex(int index) {
    // Ensure index is within valid range (0-3)
    if (index >= 0 && index <= 3) {
      _currentIndex = index;
      notifyListeners();
    }
  }

  static String formatOrderTypeLabel(
    String orderType, {
    String? customerName,
    String fallbackCustomer = 'Customer',
  }) {
    final cust =
        (customerName != null && customerName.trim().isNotEmpty)
            ? customerName.trim()
            : fallbackCustomer;
    final trimmed = orderType.trim();
    if (trimmed == 'PhoneOrder' || trimmed == 'Phone') {
      return 'Phone Order - $cust';
    }
    if (trimmed == 'Takeaway') {
      return 'Takeaway - $cust';
    }
    return '$trimmed - $cust';
  }

  static bool isNonTableChannelSentinel(
    String? channelOrTableId, {
    String? activeOrderType,
  }) {
    if (channelOrTableId == null || channelOrTableId.trim().isEmpty) {
      return true;
    }
    final clean = channelOrTableId.trim();
    if (const {'PhoneOrder', 'Takeaway', 'Phone', 'Delivery'}.contains(clean)) {
      return true;
    }
    final active = activeOrderType?.trim();
    return active != null && active.isNotEmpty && clean == active;
  }

  bool get hasActiveOrderTarget =>
      (_selectedTableId != null && _selectedTableId!.trim().isNotEmpty) ||
      (_selectedOrderType != null && _selectedOrderType!.trim().isNotEmpty);

  (String tableId, String tableName) resolveCartTarget({
    String fallbackCustomer = 'Customer',
  }) {
    final tId = _selectedTableId?.trim() ?? '';
    final tName = _selectedTableName?.trim() ?? '';
    if (tId.isNotEmpty) return (tId, tName);
    final oType = _selectedOrderType?.trim() ?? '';
    if (oType.isNotEmpty) {
      return (
        oType,
        formatOrderTypeLabel(
          oType,
          customerName: _customerName,
          fallbackCustomer: fallbackCustomer,
        ),
      );
    }
    return ('', '');
  }

  void selectTable(String tableId, String tableName, String location) {
    _selectedTableId = tableId;
    _selectedTableName = tableName;
    _selectedLocation = location;
    _selectedOrderType = null;
    _customerName = null;
    _customerPhone = null;
    _currentIndex = 1; // Menu tab
    notifyListeners();
  }

  // Added method - now clears table selection to prevent contamination
  void selectOrderTypeAndNavigate(
    String orderType,
    String customerName,
    String phoneNumber,
  ) {
    // Clear any existing table selection to prevent data contamination
    _selectedTableId = null;
    _selectedTableName = null;
    _selectedLocation = null;

    _selectedOrderType = orderType;
    _customerName = customerName;
    _customerPhone = phoneNumber;
    _currentIndex = 1; // Navigate to menu
    notifyListeners();
  }

  void clearTableSelection() {
    _selectedTableId = null;
    _selectedTableName = null;
    _selectedLocation = null;
    _selectedOrderType = null;
    _customerName = null;
    _customerPhone = null;
    notifyListeners();
  }

  // Navigate to specific tabs by name
  void navigateToTables() => navigateToIndex(0);
  void navigateToMenu() => navigateToIndex(1);
  void navigateToCart() => navigateToIndex(2);
  void navigateToReports() => navigateToIndex(3);

  // Method to automatically select a table and navigate to menu for direct ordering
  void selectTableAndNavigateToMenu(
    String tableId,
    String tableName,
    String location,
  ) {
    _selectedTableId = tableId;
    _selectedTableName = tableName;
    _selectedLocation = location;

    // Clear any order type selection since we're using table-based ordering
    _selectedOrderType = null;
    _customerName = null;
    _customerPhone = null;

    _currentIndex = 1; // Navigate directly to menu tab
    notifyListeners();
  }

  /// Selects a table/order context and jumps straight to the Cart tab (index 2).
  void selectTableAndNavigateToCart(
    String tableId,
    String tableName,
    String location,
  ) {
    _selectedTableId = tableId;
    _selectedTableName = tableName;
    _selectedLocation = location;

    _selectedOrderType = null;
    _customerName = null;
    _customerPhone = null;

    _currentIndex = 2; // Cart tab
    notifyListeners();
  }
}
