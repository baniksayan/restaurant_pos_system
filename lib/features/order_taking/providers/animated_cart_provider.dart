import 'package:flutter/material.dart';

import 'package:restaurant_pos_system/core/utils/guid_helper.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/data/models/order_detail_api_response_model.dart';

class AnimatedCartProvider extends ChangeNotifier {
  final Map<String, CartItem> _cartItems = {};
  // Carts are scoped per ORDER, not per table. A table can seat several
  // groups at once, each running its own order and its own bill, so a
  // table-scoped cart merged their items together.
  final Map<String, Map<String, CartItem>> _orderWiseCarts = {};
  final Map<String, List<OrderDetailList>> _orderWiseServerKotItems = {};
  final Set<String> _billedOrderIds = {};
  int _totalItems = 0;
  String? _currentOrderId;
  String? _currentTableId;
  List<OrderDetailList> _serverKotItems =
      []; // Current order's server KOT items

  String _key(String orderId) => orderId.trim().toLowerCase();

  Map<String, CartItem> get cartItems => _cartItems;
  int get totalItems => _totalItems;

  /// Order whose cart is currently loaded.
  String? get currentOrderId => _currentOrderId;

  /// Table the current order is seated at - display only; never used to scope
  /// cart storage.
  String? get currentTableId => _currentTableId;
  List<OrderDetailList> get serverKotItems => _serverKotItems;

  // Get items that are not yet KOT'd
  Map<String, CartItem> get newItems => Map.fromEntries(
    _cartItems.entries.where((entry) => !entry.value.isKotGenerated),
  );

  // Get items that have been KOT'd
  Map<String, CartItem> get kotGeneratedItems => Map.fromEntries(
    _cartItems.entries.where((entry) => entry.value.isKotGenerated),
  );

  // Check if an order has been billed
  bool isOrderBilled(String? orderId) {
    if (orderId == null || orderId.trim().isEmpty) return false;
    return _billedOrderIds.contains(_key(orderId));
  }

  void markOrderBilled(String orderId) {
    if (orderId.trim().isEmpty) return;
    _billedOrderIds.add(_key(orderId));
    notifyListeners();
  }

  void clearOrderBilled(String orderId) {
    if (orderId.trim().isEmpty) return;
    _billedOrderIds.remove(_key(orderId));
    notifyListeners();
  }

  // Check if all items are ready for billing (KOT'd, or saved when isKotNeeded is false)
  bool get canProceedToBilling {
    if (_cartItems.isEmpty) return false;
    final kotRequired = HiveService.isKotNeeded();
    return _cartItems.values.every(
      (item) =>
          item.isKotGenerated ||
          (!kotRequired && (item.orderDetailId ?? '').trim().isNotEmpty),
    );
  }

  // Check if there are new items to generate KOT
  bool get hasNewItemsForKot => newItems.isNotEmpty;

  // Get total count of only new (non-KOT'd) items
  int get newItemsCount =>
      newItems.values.fold(0, (sum, item) => sum + item.quantity);

  // Get total amount of only new (non-KOT'd) items
  double get newItemsTotalAmount => newItems.values.fold(
    0.0,
    (sum, item) => sum + (item.unitPriceWithAddOns * item.quantity),
  );

  double get totalAmount => _cartItems.values
      .where((item) => !item.isCancelled)
      .fold(
        0.0,
        (sum, item) => sum + (item.unitPriceWithAddOns * item.quantity),
      );

  // Get quantity for a specific item ID (includes both KOT'd and non-KOT'd items)
  int getItemQuantity(String itemId) {
    int qty = 0;
    for (final item in _cartItems.values) {
      if (item.id == itemId) {
        qty += item.quantity;
      }
    }
    return qty;
  }

  // Get quantity for only new (non-KOT'd) items for a specific item ID
  int getNewItemQuantity(String itemId) {
    int qty = 0;
    for (final item in _cartItems.values) {
      if (item.id == itemId && !item.isKotGenerated) {
        qty += item.quantity;
      }
    }
    return qty;
  }

  /// Which key this cart action belongs under: the explicit order, else the
  /// order already open, else the table as a last resort.
  String _resolveScope(String? orderId, String tableId) {
    if (orderId != null && orderId.isNotEmpty) return orderId;
    final current = _currentOrderId;
    if (current != null && current.isNotEmpty) return current;
    return tableId;
  }

  /// Loads [newOrderId]'s cart, saving whatever order was open before.
  ///
  /// [tableId]/[tableName] are carried for display and for the KOT/bill
  /// headers only - two orders on the same table stay completely separate.
  void switchToOrder(
    String? newOrderId, {
    String? tableId,
    String? tableName,
  }) {
    if (newOrderId == null || newOrderId.trim().isEmpty) return;
    if (tableId != null && tableId.isNotEmpty) _currentTableId = tableId;
    if (GuidHelper.areEqual(_currentOrderId, newOrderId)) return;

    final newKey = _key(newOrderId);

    // Items can be added before the order id is known — addItem falls back to
    // scoping by table when no order is open yet. Carry that basket onto the
    // real order instead of stranding it under the table key, which is what
    // made a freshly filled cart open empty.
    final fallbackScope = _currentOrderId ?? tableId ?? _currentTableId;
    final adoptingFallback =
        _currentOrderId == null &&
        fallbackScope != null &&
        _cartItems.isNotEmpty &&
        (_orderWiseCarts[newKey]?.isEmpty ?? true);

    if (adoptingFallback) {
      debugPrint(
        '[AnimatedCart] Adopting ${_cartItems.length} item(s) held under '
        '"$fallbackScope" into order $newOrderId',
      );
      _orderWiseCarts[newKey] = Map<String, CartItem>.from(_cartItems);
      _orderWiseCarts.remove(_key(fallbackScope));
      _orderWiseCarts.remove(fallbackScope);
      HiveService.clearOrderCart(fallbackScope);
      _currentOrderId = newOrderId;
      _saveCartToPersistentStorage(newOrderId);
      _updateTotalItems();
      notifyListeners();
      return;
    }

    // Save current cart state to persistent storage under the outgoing order
    if (_currentOrderId != null && _currentOrderId!.trim().isNotEmpty) {
      final prevKey = _key(_currentOrderId!);
      _orderWiseCarts[prevKey] = Map<String, CartItem>.from(_cartItems);
      _saveCartToPersistentStorage(_currentOrderId!);
    }

    debugPrint(
      '[AnimatedCart] Switching from order $_currentOrderId to $newOrderId',
    );

    _currentOrderId = newOrderId;

    // Load cart from memory first, then from persistent storage if needed
    _cartItems.clear();
    final existingCart = _orderWiseCarts[newKey];
    if (existingCart != null && existingCart.isNotEmpty) {
      _cartItems.addAll(existingCart);
    } else {
      // If no cart in memory, try loading from persistent storage
      _loadCartFromPersistentStorage(newOrderId);
      final loadedCart = _orderWiseCarts[newKey];
      if (loadedCart != null) {
        _cartItems.addAll(loadedCart);
      }
    }

    _serverKotItems = _orderWiseServerKotItems[newKey] ?? [];

    _updateTotalItems();
    debugPrint(
      '[AnimatedCart] Switched to order $newOrderId with ${_cartItems.length} items',
    );
    notifyListeners();
  }

  static String _addOnSignature(List<CartAddOnSelection> addOns) {
    if (addOns.isEmpty) return '';
    final sorted = List<CartAddOnSelection>.from(addOns)
      ..sort((a, b) {
        final g = a.groupId.compareTo(b.groupId);
        return g != 0 ? g : a.optionId.compareTo(b.optionId);
      });
    return sorted.map((a) => '${a.groupId}:${a.optionId}').join(',');
  }

  void addItem(
    String itemId,
    String name,
    double price,
    String tableId,
    String tableName, {
    /// Order this item belongs to. Defaults to the order already open, which
    /// is what every in-cart action wants; falls back to the table only when
    /// no order has been established yet (e.g. a menu browsed before the
    /// order exists), preserving the old behaviour rather than dropping the
    /// item.
    String? orderId,
    String? imageUrl,
    String? specialNotes,
    String? categoryId,
    String? categoryName,
    String? uom,
    double? discountPercentage,
    int sizeId = 0,
    String? sizeName,
    List<CartAddOnSelection> addOns = const [],
    int quantity = 1,
  }) {
    // Ensure we're working with the correct order
    final scopeId = _resolveScope(orderId, tableId);
    if (_currentOrderId != scopeId) {
      switchToOrder(scopeId, tableId: tableId, tableName: tableName);
    }

    final targetSig = _addOnSignature(addOns);
    final safeQty = quantity.clamp(1, 999);

    // Check if there is an editable item in the cart with matching serving + add-ons
    String? editableKey;
    CartItem? editableItem;
    for (final entry in _cartItems.entries) {
      if (entry.value.id == itemId &&
          entry.value.canEdit &&
          entry.value.sizeId == sizeId &&
          _addOnSignature(entry.value.addOns) == targetSig) {
        editableKey = entry.key;
        editableItem = entry.value;
        break;
      }
    }

    if (editableItem != null && editableKey != null) {
      final nextQty = editableItem.quantity + safeQty;
      editableItem.quantity = nextQty > 999 ? 999 : nextQty;
      if (specialNotes != null && specialNotes.isNotEmpty) {
        editableItem.specialNotes = specialNotes;
      }
      if (imageUrl != null && imageUrl.isNotEmpty) {
        editableItem.imageUrl = imageUrl;
      }
      debugPrint(
        '[AnimatedCart] Incremented quantity of existing editable item $name (key: $editableKey) to ${editableItem.quantity}',
      );
    } else {
      final newItem = CartItem(
        id: itemId,
        name: name,
        price: price,
        quantity: safeQty,
        tableId: tableId,
        tableName: tableName,
        imageUrl: imageUrl,
        specialNotes: specialNotes,
        categoryId: categoryId,
        categoryName: categoryName,
        uom: uom,
        discountPercentage: discountPercentage,
        sizeId: sizeId,
        sizeName: sizeName,
        addOns: List<CartAddOnSelection>.from(addOns),
        isKotGenerated: false,
      );
      if (_cartItems.containsKey(itemId)) {
        final uniqueKey =
            '${itemId}_${DateTime.now().microsecondsSinceEpoch}_${_cartItems.length}';
        _cartItems[uniqueKey] = newItem;
      } else {
        _cartItems[itemId] = newItem;
      }
    }

    _updateTotalItems();
    notifyListeners();
  }

  void removeItem(String itemId) {
    // Find the most recently added editable item for this itemId
    String? editableKey;
    CartItem? editableItem;
    for (final entry in _cartItems.entries.toList().reversed) {
      if (entry.value.id == itemId && entry.value.canEdit) {
        editableKey = entry.key;
        editableItem = entry.value;
        break;
      }
    }

    if (editableItem != null && editableKey != null) {
      if (editableItem.quantity > 1) {
        editableItem.quantity--;
      } else {
        _cartItems.remove(editableKey);
      }
      _updateTotalItems();
      notifyListeners();
    }
  }

  void setItemQuantity(
    String itemId,
    int quantity,
    String name,
    double price,
    String tableId,
    String tableName, {
    /// See [addItem] - defaults to the order already open.
    String? orderId,
    String? imageUrl,
    String? categoryId,
    String? categoryName,
    String? uom,
    double? discountPercentage,
    int sizeId = 0,
    String? sizeName,
  }) {
    // Ensure we're working with the correct order
    final scopeId = _resolveScope(orderId, tableId);
    if (_currentOrderId != scopeId) {
      switchToOrder(scopeId, tableId: tableId, tableName: tableName);
    }

    // Find the editable item for this itemId
    String? editableKey;
    CartItem? editableItem;
    for (final entry in _cartItems.entries) {
      if (entry.value.id == itemId && entry.value.canEdit) {
        editableKey = entry.key;
        editableItem = entry.value;
        break;
      }
    }

    if (quantity <= 0) {
      if (editableKey != null) {
        _cartItems.remove(editableKey);
      }
    } else {
      final finalQty = quantity > 99 ? 99 : quantity;
      if (editableItem != null) {
        editableItem.quantity = finalQty;
        if (imageUrl != null && imageUrl.isNotEmpty) {
          editableItem.imageUrl = imageUrl;
        }
      } else {
        // Create new item with specified quantity
        if (_cartItems.containsKey(itemId)) {
          final uniqueKey =
              '${itemId}_${DateTime.now().millisecondsSinceEpoch}';
          _cartItems[uniqueKey] = CartItem(
            id: itemId,
            name: name,
            price: price,
            quantity: finalQty,
            tableId: tableId,
            tableName: tableName,
            imageUrl: imageUrl,
            categoryId: categoryId,
            categoryName: categoryName,
            uom: uom,
            discountPercentage: discountPercentage,
            sizeId: sizeId,
            sizeName: sizeName,
            isKotGenerated: false,
          );
        } else {
          _cartItems[itemId] = CartItem(
            id: itemId,
            name: name,
            price: price,
            quantity: finalQty,
            tableId: tableId,
            tableName: tableName,
            imageUrl: imageUrl,
            categoryId: categoryId,
            categoryName: categoryName,
            uom: uom,
            discountPercentage: discountPercentage,
            sizeId: sizeId,
            sizeName: sizeName,
            isKotGenerated: false,
          );
        }
      }
    }

    _updateTotalItems();
    notifyListeners();
  }

  // Enhanced method - Delete all quantities of a specific item (only if not KOT'd)
  void deleteAllOfItem(String itemId) {
    // Find the editable item for this itemId
    String? editableKey;
    for (final entry in _cartItems.entries) {
      if (entry.value.id == itemId && entry.value.canEdit) {
        editableKey = entry.key;
        break;
      }
    }

    if (editableKey != null) {
      _cartItems.remove(editableKey);
      _updateTotalItems();
      notifyListeners();
    }
  }

  String? _findKeyForCartItem(CartItem target) {
    for (final entry in _cartItems.entries) {
      if (identical(entry.value, target)) return entry.key;
    }
    final sig = _addOnSignature(target.addOns);
    for (final entry in _cartItems.entries) {
      final v = entry.value;
      if (v.id == target.id &&
          v.canEdit == target.canEdit &&
          v.sizeId == target.sizeId &&
          _addOnSignature(v.addOns) == sig &&
          (v.orderDetailId == null || v.orderDetailId == target.orderDetailId)) {
        return entry.key;
      }
    }
    return null;
  }

  void incrementCartItem(CartItem target) {
    if (!target.canEdit || target.isAddOnLine) return;
    final key = _findKeyForCartItem(target);
    if (key == null) return;
    final item = _cartItems[key]!;
    if (item.quantity < 99) {
      item.quantity++;
      _updateTotalItems();
      notifyListeners();
    }
  }

  void removeCartItem(CartItem target) {
    if (!target.canEdit || target.isAddOnLine) return;
    final key = _findKeyForCartItem(target);
    if (key == null) return;
    final item = _cartItems[key]!;
    if (item.quantity > 1) {
      item.quantity--;
    } else {
      _cartItems.remove(key);
    }
    _updateTotalItems();
    notifyListeners();
  }

  void deleteCartItem(CartItem target) {
    if (!target.canEdit) return;
    final key = _findKeyForCartItem(target);
    if (key == null) return;
    _cartItems.remove(key);
    _updateTotalItems();
    notifyListeners();
  }

  void setCartItemQuantity(CartItem target, int newQuantity) {
    if (!target.canEdit || target.isAddOnLine) return;
    final key = _findKeyForCartItem(target);
    if (key == null) return;
    if (newQuantity <= 0) {
      _cartItems.remove(key);
    } else {
      _cartItems[key]!.quantity = newQuantity.clamp(1, 99);
    }
    _updateTotalItems();
    notifyListeners();
  }

  void updateCartItemNote(CartItem target, String notes) {
    if (!target.canEdit) return;
    final key = _findKeyForCartItem(target);
    if (key == null) {
      updateItemNotes(target.id, notes);
      return;
    }
    _cartItems[key]!.specialNotes = notes;
    notifyListeners();
  }

  // Mark items as KOT generated
  void markItemsAsKotGenerated(
    List<String> cartKeys,
    String kotNumber, {
    String? kotNote,
  }) {
    for (String cartKey in cartKeys) {
      if (_cartItems.containsKey(cartKey)) {
        _cartItems[cartKey]!.markAsKotGenerated(kotNumber, kotNote: kotNote);
      }
    }
    notifyListeners();
  }

  /// Builds `lines[]` for `Order/CreateKotWithOrderLines` and
  /// `Order/SaveOrderLines`: IDs, sizeId, quantity, note, and addOns only
  /// (never prices, names, or totals).
  List<Map<String, dynamic>> buildNewOrderLinesPayload() {
    return newItems.values
        .where(
          (item) =>
              !item.isAddOnLine &&
              !item.isCancelled &&
              (item.orderDetailId ?? '').trim().isEmpty,
        )
        .map((item) => item.toOrderLinePayload())
        .toList();
  }

  /// Request map for `Order/CreateKotWithOrderLines`.
  Map<String, dynamic> buildCreateKotWithOrderLinesMap({
    required String orderId,
    String kotNote = '',
    bool includeNewLines = true,
  }) {
    return {
      'orderId': orderId,
      'lines': includeNewLines
          ? buildNewOrderLinesPayload()
          : <Map<String, dynamic>>[],
      'kotNote': kotNote,
    };
  }

  Map<String, dynamic> buildNewItemsOrderMap({
    required String orderId,
    String kotNote = '',
  }) => buildCreateKotWithOrderLinesMap(orderId: orderId, kotNote: kotNote);

  void updateItemNotes(String itemId, String notes) {
    for (final entry in _cartItems.entries) {
      if (entry.value.id == itemId && entry.value.canEdit) {
        entry.value.specialNotes = notes;
        notifyListeners();
        debugPrint('[AnimatedCart] Updated notes for $itemId to: $notes');
        return;
      }
    }
    // Fallback/direct check
    if (_cartItems.containsKey(itemId) && _cartItems[itemId]!.canEdit) {
      _cartItems[itemId]!.specialNotes = notes;
      notifyListeners();
      debugPrint('[AnimatedCart] Updated notes via key for $itemId to: $notes');
    }
  }

  void _updateTotalItems() {
    _totalItems = _cartItems.values.fold(0, (sum, item) => sum + item.quantity);
  }

  void clearCart() {
    _cartItems.clear();
    _totalItems = 0;
    notifyListeners();
  }

  // Clear only new (non-KOT'd) items while keeping KOT'd items for billing
  void clearNewItems() {
    _cartItems.removeWhere((key, item) => !item.isKotGenerated);
    _updateTotalItems();
    notifyListeners();
  }

  // Clear all session data when starting a new order type (table -> takeaway/phone)
  void clearAllSessionData() {
    debugPrint('[AnimatedCart] Clearing all session data for new order type');
    _cartItems.clear();
    _orderWiseCarts.clear();
    _serverKotItems.clear();
    _orderWiseServerKotItems.clear();
    _currentOrderId = null;
    _currentTableId = null;
    _totalItems = 0;
    debugPrint('[AnimatedCart] All session data cleared');
    notifyListeners();
  }

  /// Wipes all in-memory state on logout — same as clearAllSessionData
  /// but also clears any Hive-persisted carts for the current order.
  void reset() {
    if (_currentOrderId != null) {
      HiveService.clearOrderCart(_currentOrderId!);
    }
    clearAllSessionData();
  }

  // Clear specific table's data after bill settlement
  /// Drops one order's cart. Other orders on the same table are untouched.
  void clearOrderData(String orderId) {
    if (orderId.trim().isEmpty) return;
    final k = _key(orderId);
    debugPrint('[AnimatedCart] Clearing data for order: $orderId');

    _orderWiseCarts.remove(k);
    _orderWiseCarts.remove(orderId);
    _orderWiseServerKotItems.remove(k);
    _orderWiseServerKotItems.remove(orderId);
    _billedOrderIds.remove(k);
    _billedOrderIds.remove(orderId);
    HiveService.clearOrderCart(orderId);

    if (GuidHelper.areEqual(_currentOrderId, orderId)) {
      _cartItems.clear();
      _serverKotItems.clear();
      _currentOrderId = null;
      _totalItems = 0;
    }

    debugPrint('[AnimatedCart] Data cleared for order: $orderId');
    notifyListeners();
  }

  // --- Build order map for backend (IDs & quantities only) ---
  Map<String, dynamic> buildOrderMap({
    required String orderId,
    String kotNote = "",
    bool onlyNewItems = true,
  }) {
    final targetItems =
        (onlyNewItems && newItems.isNotEmpty)
            ? newItems.values.where((item) => !item.isAddOnLine && !item.isCancelled)
            : _cartItems.values.where((item) => !item.isAddOnLine && !item.isCancelled);

    return {
      "orderId": orderId,
      "lines": targetItems.map((item) => item.toOrderLinePayload()).toList(),
      "kotNote": kotNote,
    };
  }

  // --- Import from order cart state with KOT status support ---
  void importFromOrderCart(
    List<Map<String, dynamic>> items, {
    required String orderId,
    String tableId = '',
    String tableName = '',
    bool clearExisting = true,
  }) {
    final targetKey = orderId.trim().isNotEmpty ? _key(orderId) : '';

    // Save the outgoing order's staged items before switching carts so another
    // group's un-KOT'd items on the same table are preserved rather than lost.
    if (_currentOrderId != null &&
        _currentOrderId!.trim().isNotEmpty &&
        orderId.trim().isNotEmpty &&
        !GuidHelper.areEqual(_currentOrderId, orderId)) {
      final prevKey = _key(_currentOrderId!);
      _orderWiseCarts[prevKey] = Map<String, CartItem>.from(_cartItems);
      _saveCartToPersistentStorage(_currentOrderId!);
    }

    // Snapshot any unsent (non-KOT'd) local items already buffered for this exact order.
    final List<CartItem> pendingLocalItems = [];
    if (clearExisting && targetKey.isNotEmpty) {
      final sourceMap = GuidHelper.areEqual(_currentOrderId, orderId)
          ? _cartItems
          : (_orderWiseCarts[targetKey] ??
              (() {
                _loadCartFromPersistentStorage(orderId);
                return _orderWiseCarts[targetKey];
              })());
      if (sourceMap != null) {
        for (final existing in sourceMap.values) {
          if (!existing.isKotGenerated) {
            pendingLocalItems.add(existing);
          }
        }
      }
    }

    if (clearExisting) {
      _cartItems.clear();
    }

    for (final raw in items) {
      final id = (raw['productId'] ?? raw['id'] ?? '').toString();
      if (id.isEmpty) continue;

      final name =
          (raw['productName'] ?? raw['productName'] ?? raw['name'] ?? '')
              .toString();

      // price -> ensure double
      double price = 0;
      final p = raw['price'] ?? raw['productPrice'] ?? raw['itemPrice'];
      if (p is num) {
        price = p.toDouble();
      } else if (p is String) {
        price = double.tryParse(p) ?? 0;
      }

      // quantity -> ensure int
      int quantity = 1;
      final q = raw['quantity'] ?? raw['productQty'] ?? raw['qty'];
      if (q is int) {
        quantity = q;
      } else if (q is double) {
        quantity = q.toInt();
      } else if (q is String) {
        quantity = int.tryParse(q) ?? 1;
      }

      final imageUrl =
          (raw['imageUrl'] ?? raw['imageThumbUrl'] ?? raw['image'] ?? '')
              .toString();
      final specialNotes =
          (raw['specialNotes'] ?? raw['note'] ?? '').toString();
      final categoryId = (raw['categoryId'] ?? '').toString();
      final categoryName = (raw['categoryName'] ?? '').toString();
      final uom = (raw['uom'] ?? '').toString();
      final discount = raw['discountPercentage'];
      double? discountPercentage;
      if (discount is num) {
        discountPercentage = discount.toDouble();
      } else if (discount is String) {
        discountPercentage = double.tryParse(discount);
      }

      // Check KOT status
      final isKotGenerated =
          raw['isKotGenerated'] == true ||
          (raw['kotNo'] != null &&
              raw['kotNo'].toString().trim().isNotEmpty &&
              raw['kotNo'].toString().trim().toLowerCase() != 'kot pending') ||
          (raw['kotNumber'] != null &&
              raw['kotNumber'].toString().trim().isNotEmpty);
      final kotNumber = (raw['kotNo'] ?? raw['kotNumber'] ?? '').toString();
      final lineType = (raw['lineType'] ?? 'Item').toString();
      final orderDetailId = raw['orderDetailId']?.toString();
      final parentOrderDetailId = raw['parentOrderDetailId']?.toString();
      final sizeName = raw['sizeName']?.toString();
      final sizeId = (raw['sizeId'] as num?)?.toInt() ?? 0;
      final orderStatusId = (raw['orderStatusId'] as num?)?.toInt();
      final addOnsRaw = raw['addOns'] as List? ?? const [];
      final parsedAddOns = addOnsRaw
          .whereType<Map>()
          .map((a) => CartAddOnSelection.fromJson(Map<String, dynamic>.from(a)))
          .toList();
      DateTime? kotGeneratedAt;
      if (raw['kotGeneratedAt'] != null) {
        if (raw['kotGeneratedAt'] is String) {
          kotGeneratedAt = DateTime.tryParse(raw['kotGeneratedAt']);
        } else if (raw['kotGeneratedAt'] is DateTime) {
          kotGeneratedAt = raw['kotGeneratedAt'];
        }
      }

      // Generate a unique item key so multiple items with the same productId (or multiple KOTs) don't overwrite each other
      String itemKey = (orderDetailId != null && orderDetailId.isNotEmpty)
          ? orderDetailId
          : id;
      int keyIndex = 1;
      while (_cartItems.containsKey(itemKey)) {
        itemKey = '${id}_$keyIndex';
        keyIndex++;
      }

      // Create CartItem with KOT status
      _cartItems[itemKey] = CartItem(
        id: id,
        name: name,
        price: price,
        quantity: quantity,
        tableId: tableId,
        tableName: tableName,
        imageUrl: imageUrl.isNotEmpty ? imageUrl : null,
        specialNotes: specialNotes.isNotEmpty ? specialNotes : null,
        categoryId: categoryId.isNotEmpty ? categoryId : null,
        categoryName: categoryName.isNotEmpty ? categoryName : null,
        uom: uom.isNotEmpty ? uom : null,
        discountPercentage: discountPercentage,
        sizeId: sizeId,
        sizeName: sizeName,
        addOns: parsedAddOns,
        lineType: lineType,
        orderDetailId: orderDetailId,
        parentOrderDetailId: parentOrderDetailId,
        orderStatusId: orderStatusId,
        isKotGenerated: isKotGenerated,
        kotNumber: kotNumber.isNotEmpty ? kotNumber : null,
        kotNote: (raw['kotNote'] ?? '').toString().isNotEmpty
            ? raw['kotNote'].toString()
            : null,
        kotGeneratedAt: kotGeneratedAt,
      );
    }

    // Re-attach unsent local items staged for this specific order
    for (final localItem in pendingLocalItems) {
      String itemKey = localItem.id;
      int keyIndex = 1;
      while (_cartItems.containsKey(itemKey)) {
        itemKey = '${localItem.id}_$keyIndex';
        keyIndex++;
      }
      _cartItems[itemKey] = localItem;
    }

    if (tableId.isNotEmpty) {
      _currentTableId = tableId;
    }
    if (orderId.trim().isNotEmpty) {
      _currentOrderId = orderId;
      _orderWiseCarts[targetKey] = Map<String, CartItem>.from(_cartItems);
      _serverKotItems = _orderWiseServerKotItems[targetKey] ?? [];
    } else {
      _serverKotItems = [];
    }

    _updateTotalItems();
    notifyListeners();
  }

  // Persistent storage methods for cart data
  void _saveCartToPersistentStorage(String orderId) {
    try {
      final cartData = _orderWiseCarts[_key(orderId)];
      if (cartData != null && cartData.isNotEmpty) {
        final cartJson = cartData.map(
          (key, item) => MapEntry(key, {
            'id': item.id,
            'name': item.name,
            'price': item.price,
            'quantity': item.quantity,
            'tableId': item.tableId,
            'tableName': item.tableName,
            'imageUrl': item.imageUrl,
            'specialNotes': item.specialNotes,
            'categoryId': item.categoryId,
            'categoryName': item.categoryName,
            'uom': item.uom,
            'discountPercentage': item.discountPercentage,
            'sizeId': item.sizeId,
            'sizeName': item.sizeName,
            'addOns': item.addOns.map((a) => a.toJson()).toList(),
            'lineType': item.lineType,
            'orderDetailId': item.orderDetailId,
            'parentOrderDetailId': item.parentOrderDetailId,
            'orderStatusId': item.orderStatusId,
            'isKotGenerated': item.isKotGenerated,
            'kotNumber': item.kotNumber,
            'kotNote': item.kotNote,
            'kotGeneratedAt': item.kotGeneratedAt?.toIso8601String(),
          }),
        );
        HiveService.saveOrderCart(orderId, cartJson);
        debugPrint(
          '[AnimatedCart] Saved cart for order $orderId to persistent storage',
        );
      }
    } catch (e) {
      debugPrint('[AnimatedCart] Error saving cart to persistent storage: $e');
    }
  }

  void _loadCartFromPersistentStorage(String orderId) {
    try {
      final cartData = HiveService.getOrderCart(orderId);
      if (cartData != null && cartData.isNotEmpty) {
        final Map<String, CartItem> loadedCart = {};

        for (final entry in cartData.entries) {
          final itemData = entry.value as Map<String, dynamic>;
          DateTime? kotGeneratedAt;
          if (itemData['kotGeneratedAt'] != null) {
            kotGeneratedAt = DateTime.tryParse(itemData['kotGeneratedAt']);
          }
          final addOnsRaw = itemData['addOns'] as List? ?? const [];
          final parsedAddOns = addOnsRaw
              .whereType<Map>()
              .map(
                (a) => CartAddOnSelection.fromJson(
                  Map<String, dynamic>.from(a),
                ),
              )
              .toList();

          loadedCart[entry.key] = CartItem(
            id: itemData['id'] ?? '',
            name: itemData['name'] ?? '',
            price: (itemData['price'] ?? 0.0).toDouble(),
            quantity: itemData['quantity'] ?? 1,
            tableId: itemData['tableId'] ?? _currentTableId ?? '',
            tableName: itemData['tableName'] ?? '',
            imageUrl: itemData['imageUrl'],
            specialNotes: itemData['specialNotes'],
            categoryId: itemData['categoryId'],
            categoryName: itemData['categoryName'],
            uom: itemData['uom'],
            discountPercentage:
                (itemData['discountPercentage'] ?? 0.0).toDouble(),
            sizeId: (itemData['sizeId'] as num?)?.toInt() ?? 0,
            sizeName: itemData['sizeName']?.toString(),
            addOns: parsedAddOns,
            lineType: itemData['lineType']?.toString() ?? 'Item',
            orderDetailId: itemData['orderDetailId']?.toString(),
            parentOrderDetailId: itemData['parentOrderDetailId']?.toString(),
            orderStatusId: (itemData['orderStatusId'] as num?)?.toInt(),
            isKotGenerated: itemData['isKotGenerated'] ?? false,
            kotNumber: itemData['kotNumber'],
            kotNote: itemData['kotNote'],
            kotGeneratedAt: kotGeneratedAt,
          );
        }

        _orderWiseCarts[_key(orderId)] = loadedCart;
        debugPrint(
          '[AnimatedCart] Loaded ${loadedCart.length} items for order $orderId from persistent storage',
        );
      }
    } catch (e) {
      debugPrint(
        '[AnimatedCart] Error loading cart from persistent storage: $e',
      );
    }
  }
}

class CartAddOnSelection {
  final int groupId;
  final int optionId;
  final String optionName;
  final double price;
  final String optionType;

  const CartAddOnSelection({
    required this.groupId,
    required this.optionId,
    required this.optionName,
    required this.price,
    this.optionType = 'Choice',
  });

  factory CartAddOnSelection.fromJson(Map<String, dynamic> json) {
    return CartAddOnSelection(
      groupId: (json['groupId'] as num?)?.toInt() ?? 0,
      optionId: (json['optionId'] as num?)?.toInt() ?? 0,
      optionName: json['optionName']?.toString() ?? '',
      price: (json['price'] as num?)?.toDouble() ?? 0.0,
      optionType: json['optionType']?.toString() ?? 'Choice',
    );
  }

  Map<String, dynamic> toJson() => {
    'groupId': groupId,
    'optionId': optionId,
    'optionName': optionName,
    'price': price,
    'optionType': optionType,
  };

  Map<String, int> toApiAddOn() => {
    'groupId': groupId,
    'optionId': optionId,
  };
}

// Updated CartItem class with KOT status, serving size, add-ons & hierarchy tracking
class CartItem {
  String id;
  String name;
  double price;
  int quantity;
  String tableId;
  String tableName;
  String? imageUrl;
  String? specialNotes;
  String? categoryId;
  String? categoryName;
  String? uom;
  double? discountPercentage;
  int sizeId;
  String? sizeName;
  List<CartAddOnSelection> addOns;
  String lineType;
  String? orderDetailId;
  String? parentOrderDetailId;
  int? orderStatusId;
  bool isKotGenerated; // Track if this item has been KOT'd
  String? kotNumber; // Store KOT number for reference
  String? kotNote; // Whole-KOT / Kitchen instruction note
  DateTime? kotGeneratedAt; // When was KOT generated

  CartItem({
    required this.id,
    required this.name,
    required this.price,
    required this.quantity,
    required this.tableId,
    required this.tableName,
    this.imageUrl,
    this.specialNotes,
    this.categoryId,
    this.categoryName,
    this.uom,
    this.discountPercentage,
    this.sizeId = 0,
    this.sizeName,
    this.addOns = const [],
    this.lineType = 'Item',
    this.orderDetailId,
    this.parentOrderDetailId,
    this.orderStatusId,
    this.isKotGenerated = false,
    this.kotNumber,
    this.kotNote,
    this.kotGeneratedAt,
  });

  bool get isCancelled => orderStatusId == 6;

  bool get isAddOnLine =>
      lineType.toLowerCase() != 'item' ||
      (parentOrderDetailId != null && parentOrderDetailId!.isNotEmpty);

  double get unitPriceWithAddOns =>
      price + addOns.fold(0.0, (sum, a) => sum + a.price);

  Map<String, dynamic> toOrderLinePayload() => {
    'itemId': id,
    'sizeId': sizeId,
    'quantity': quantity.clamp(1, 999),
    'note': (specialNotes ?? '').trim().length > 200
        ? (specialNotes ?? '').trim().substring(0, 200)
        : (specialNotes ?? '').trim(),
    'addOns': addOns.map((a) => a.toApiAddOn()).toList(),
  };

  // Mark this item as KOT generated
  void markAsKotGenerated(String kotNo, {String? kotNote}) {
    isKotGenerated = true;
    kotNumber = kotNo;
    if (kotNote != null && kotNote.trim().isNotEmpty) {
      this.kotNote = kotNote.trim();
    }
    kotGeneratedAt = DateTime.now();
  }

  // Check if item can be edited (not KOT'd)
  bool get canEdit => !isKotGenerated;

  CartItem copyWith({
    String? id,
    String? name,
    double? price,
    int? quantity,
    String? tableId,
    String? tableName,
    String? imageUrl,
    String? specialNotes,
    String? categoryId,
    String? categoryName,
    String? uom,
    double? discountPercentage,
    int? sizeId,
    String? sizeName,
    List<CartAddOnSelection>? addOns,
    String? lineType,
    String? orderDetailId,
    String? parentOrderDetailId,
    int? orderStatusId,
    bool? isKotGenerated,
    String? kotNumber,
    String? kotNote,
    DateTime? kotGeneratedAt,
  }) {
    return CartItem(
      id: id ?? this.id,
      name: name ?? this.name,
      price: price ?? this.price,
      quantity: quantity ?? this.quantity,
      tableId: tableId ?? this.tableId,
      tableName: tableName ?? this.tableName,
      imageUrl: imageUrl ?? this.imageUrl,
      specialNotes: specialNotes ?? this.specialNotes,
      categoryId: categoryId ?? this.categoryId,
      categoryName: categoryName ?? this.categoryName,
      uom: uom ?? this.uom,
      discountPercentage: discountPercentage ?? this.discountPercentage,
      sizeId: sizeId ?? this.sizeId,
      sizeName: sizeName ?? this.sizeName,
      addOns: addOns ?? this.addOns,
      lineType: lineType ?? this.lineType,
      orderDetailId: orderDetailId ?? this.orderDetailId,
      parentOrderDetailId: parentOrderDetailId ?? this.parentOrderDetailId,
      orderStatusId: orderStatusId ?? this.orderStatusId,
      isKotGenerated: isKotGenerated ?? this.isKotGenerated,
      kotNumber: kotNumber ?? this.kotNumber,
      kotNote: kotNote ?? this.kotNote,
      kotGeneratedAt: kotGeneratedAt ?? this.kotGeneratedAt,
    );
  }
}
