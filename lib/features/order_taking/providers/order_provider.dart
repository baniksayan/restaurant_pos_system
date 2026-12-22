import 'package:flutter/foundation.dart';
import 'package:restaurant_pos_system/data/models/create_kot_with_order_details_api_res_model.dart';
import 'package:restaurant_pos_system/data/models/order.dart';
import 'package:restaurant_pos_system/data/remote/api_service.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';

class OrderProvider with ChangeNotifier {
  final List _orders = [];
  Order? _currentOrder;
  bool _isLoading = false;
  String? _error;

  // Order Head Creation Properties
  String? _createdOrderId;
  String? _generatedOrderNo;
  int? _orderNo;

  // Getters
  List get orders => _orders;
  Order? get currentOrder => _currentOrder;
  bool get isLoading => _isLoading;
  String? get error => _error;
  String? get createdOrderId => _createdOrderId;
  String? get generatedOrderNo => _generatedOrderNo;
  int? get orderNo => _orderNo;

  void addOrder(Order order) {
    _orders.add(order);
    notifyListeners();
  }

  void updateOrder(Order order) {
    final index = _orders.indexWhere((o) => o.id == order.id);
    if (index != -1) {
      _orders[index] = order;
      notifyListeners();
    }
  }

  void setCurrentOrder(Order? order) {
    _currentOrder = order;
    notifyListeners();
  }

  // Create Order Head via API
  Future<bool> createOrderHead({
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
    String? tokenNo,
    String? orderIdentifier,
    String? custDob,
  }) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final result = await ApiService.createOrderHead(
        orderChannelId: orderChannelId,
        waiterId: waiterId,
        customerName: customerName,
        outletId: outletId,
        userId: userId,
        custPhoneNo: custPhoneNo,
        totalAdult: totalAdult,
        totalChild: totalChild,
        custEmailId: custEmailId,
        customerIdUI: customerIdUI,
        tokenNo: tokenNo,
        orderIdentifier: orderIdentifier,
        custDob: custDob,
      );

      if (result != null && result.isSuccess == true) {
        _createdOrderId = result.data?.orderId;
        _generatedOrderNo = result.data?.generatedOrderNo;
        _orderNo = result.data?.orderNo;
        _isLoading = false;
        notifyListeners();
        return true;
      } else {
        final msg = result?.message?.trim();
        _error =
            (msg != null && msg.isNotEmpty)
                ? msg
                : (result?.data?.response ?? 'Failed to create order head');
        _isLoading = false;
        notifyListeners();
        return false;
      }
    } catch (e) {
      _error = 'Error creating order head: $e';
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Saves order lines (without prices/names) and creates one KOT ticket via
  /// `Order/CreateKotWithOrderLines`. Pass `lines: []` on timeout retry.
  Future<CreateKotWithOrderDetailsApiResModel?> createKotWithOrderLines({
    required String orderId,
    required List<Map<String, dynamic>> lines,
    String kotNote = '',
  }) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final result = await ApiService.createKotWithOrderLines(
        orderId: orderId,
        lines: lines,
        kotNote: kotNote,
      );

      if (result != null && result.isSuccess != true) {
        _error = result.message ?? result.data?.response;
      }

      _isLoading = false;
      notifyListeners();
      return result;
    } catch (e) {
      _error = 'Error creating KOT with order lines: $e';
      _isLoading = false;
      notifyListeners();
      return null;
    }
  }

  /// Adds order lines without sending a KOT (`Order/SaveOrderLines`).
  Future<CreateKotWithOrderDetailsApiResModel?> saveOrderLines({
    required String orderId,
    required List<Map<String, dynamic>> lines,
  }) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final result = await ApiService.saveOrderLines(
        orderId: orderId,
        lines: lines,
      );
      if (result != null && result.isSuccess != true) {
        _error = result.message ?? result.data?.response;
      }
      _isLoading = false;
      notifyListeners();
      return result;
    } catch (e) {
      _error = 'Error saving order lines: $e';
      _isLoading = false;
      notifyListeners();
      return null;
    }
  }

  // Clear order head data
  void clearOrderHead() {
    _createdOrderId = null;
    _generatedOrderNo = null;
    _orderNo = null;
    _error = null;
    notifyListeners();
  }

  /// Wipes all in-memory state on logout.
  void reset() => clearOrderHead();

  // Clear error
  void clearError() {
    _error = null;
    notifyListeners();
  }

  // Create Phone/Takeaway/Channel Order
  Future<bool> createPhoneTakeawayOrder({
    required String orderChannelType,
    required String customerName,
    required String customerPhone,
    String? customerIdUI,
    String? orderChannelId,
    String? waiterId,
    String? tokenNo,
    String? orderIdentifier,
    String? custDob,
  }) async {
    _error = null;
    // Do NOT set _isLoading here — createOrderHead manages it and will
    // set it true then false itself. Setting it true here and relying on
    // createOrderHead to clear it means any early-return path above that
    // call leaves _isLoading stuck true, blocking the KOT button.

    try {
      final userId = HiveService.getUserId();
      final resolvedWaiterId =
          (waiterId != null && waiterId.trim().isNotEmpty)
              ? waiterId.trim()
              : HiveService.getWaiterId();
      final outletId = HiveService.getOutletId();
      final token = HiveService.getAuthToken();

      if (userId == null ||
          resolvedWaiterId == null ||
          outletId == null ||
          token.isEmpty) {
        _error = 'Missing user authentication data';
        notifyListeners();
        return false;
      }

      String? targetChannelId =
          (orderChannelId != null && orderChannelId.trim().isNotEmpty)
              ? orderChannelId.trim()
              : null;

      if (targetChannelId == null) {
        // 'Phone' and 'PhoneOrder' are both used as sentinels in different
        // places — normalise to what the channel-list endpoint expects.
        final apiChannelType =
            (orderChannelType == 'PhoneOrder') ? 'Phone' : orderChannelType;

        final channelsResponse = await ApiService.getOrderChannelListByType(
          token: token,
          orderChannelType: apiChannelType,
          outletId: outletId,
        );

        if (channelsResponse == null ||
            channelsResponse.data == null ||
            channelsResponse.data!.isEmpty) {
          _error = 'No $orderChannelType channels available';
          notifyListeners();
          return false;
        }

        targetChannelId = channelsResponse.data!.first.orderChannelId;
      }

      if (targetChannelId == null || targetChannelId.isEmpty) {
        _error = 'No $orderChannelType channel ID available';
        notifyListeners();
        return false;
      }

      return await createOrderHead(
        orderChannelId: targetChannelId,
        waiterId: resolvedWaiterId,
        customerName: customerName,
        outletId: outletId,
        userId: userId,
        custPhoneNo: customerPhone,
        totalAdult: 1,
        totalChild: 0,
        customerIdUI: customerIdUI,
        tokenNo: tokenNo,
        orderIdentifier: orderIdentifier,
        custDob: custDob,
      );
    } catch (e) {
      _error = 'Error creating $orderChannelType order: $e';
      notifyListeners();
      return false;
    } finally {
      // Ensure loading is always cleared regardless of which path was taken.
      _isLoading = false;
      notifyListeners();
    }
  }
}
