import 'package:flutter/foundation.dart';
import 'package:restaurant_pos_system/shared/services/pdf_service.dart';
import 'package:restaurant_pos_system/data/remote/api_service.dart';
import 'package:restaurant_pos_system/data/models/payment_mode_api_res_model.dart';
import 'package:restaurant_pos_system/data/models/bill_generation_models.dart';
// Prefixed: bill_details_response.dart's own PaymentDetail (a *response*
// row: mode/amount/change from getBillDetailByBillId) would otherwise
// collide with bill_generation_models.dart's PaymentDetail (the *request*
// shape SavePayment/createBill take) — both used, unprefixed, in this file.
import 'package:restaurant_pos_system/data/models/bill_details_response.dart'
    as receipt;
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/core/constants/currency_constants.dart';
import 'package:restaurant_pos_system/core/utils/guid_helper.dart';
import 'package:restaurant_pos_system/features/order_taking/providers/animated_cart_provider.dart';

class BillingProvider extends ChangeNotifier {
  bool _isGenerating = false;
  bool _isLoadingPaymentModes = false;
  String? _customerPhone;
  String _countryCode = "+91";
  String? _errorMessage;
  List<PaymentModeData> _paymentModes = [];
  PaymentModeData? _selectedPaymentMode;
  String? _billId; // Store billId from CreateBill response
  String? _billOrderId; // Track which order _billId belongs to
  final Map<String, String> _orderBillIds = {};

  BillingProvider() {
    debugPrint('BillingProvider - Instance created');
  }

  // Getters
  bool get isGenerating => _isGenerating;
  bool get isLoadingPaymentModes => _isLoadingPaymentModes;
  String? get customerPhone => _customerPhone;
  String get countryCode => _countryCode;
  String? get errorMessage => _errorMessage;
  List<PaymentModeData> get paymentModes => _paymentModes;
  PaymentModeData? get selectedPaymentMode => _selectedPaymentMode;
  String? get billId {
    debugPrint('BillingProvider - BillId accessed: $_billId');
    return _billId;
  }

  String? _billNumber;
  final Map<String, String> _orderBillNumbers = {};

  String? get billNumber => _billNumber;

  /// Returns the generated bill number (e.g. "BL/UR/26-27/00063") scoped to [orderId].
  String? getBillNumberForOrder(String? orderId) {
    if (orderId == null || orderId.trim().isEmpty) {
      return (_billOrderId == null || _billOrderId!.trim().isEmpty)
          ? _billNumber
          : null;
    }
    final clean = orderId.trim().toLowerCase();
    final mapped = _orderBillNumbers[clean];
    if (mapped != null && mapped.isNotEmpty) return mapped;
    if (GuidHelper.areEqual(_billOrderId, orderId) &&
        _billNumber != null &&
        _billNumber!.isNotEmpty) {
      return _billNumber;
    }
    return null;
  }

  /// Returns the generated bill ID scoped strictly to [orderId] so that a
  /// bill generated for one party at a table never leaks to another party.
  String? getBillIdForOrder(String? orderId) {
    if (orderId == null || orderId.trim().isEmpty) {
      return (_billOrderId == null || _billOrderId!.trim().isEmpty)
          ? _billId
          : null;
    }
    final clean = orderId.trim().toLowerCase();
    final mapped = _orderBillIds[clean];
    if (GuidHelper.isValid(mapped)) return mapped;
    if (GuidHelper.areEqual(_billOrderId, orderId) &&
        GuidHelper.isValid(_billId)) {
      return _billId;
    }
    return null;
  }

  void setCustomerPhone(String? phone) {
    _customerPhone = phone;
    notifyListeners();
  }

  void setCountryCode(String code) {
    _countryCode = code;
    notifyListeners();
  }

  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }

  void setSelectedPaymentMode(PaymentModeData? paymentMode) {
    _selectedPaymentMode = paymentMode;
    notifyListeners();
  }

  void clearBillId({String? orderId}) {
    if (orderId != null && orderId.trim().isNotEmpty) {
      _orderBillIds.remove(orderId.trim().toLowerCase());
      _orderBillNumbers.remove(orderId.trim().toLowerCase());
      if (GuidHelper.areEqual(_billOrderId, orderId)) {
        _billId = null;
        _billNumber = null;
        _billOrderId = null;
      }
    } else {
      _billId = null;
      _billNumber = null;
      _billOrderId = null;
      _orderBillIds.clear();
      _orderBillNumbers.clear();
    }
    debugPrint('BillingProvider - Bill ID cleared (orderId: $orderId)');
    notifyListeners();
  }

  /// Wipes all in-memory state on logout.
  void reset() {
    _billId = null;
    _billNumber = null;
    _billOrderId = null;
    _orderBillIds.clear();
    _orderBillNumbers.clear();
    _customerPhone = null;
    _selectedPaymentMode = null;
    _paymentModes = [];
    _errorMessage = null;
    notifyListeners();
  }

  // Load payment modes from API (pre-cached at startup unless forceRefresh)
  Future<void> loadPaymentModes({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        (_paymentModes.isNotEmpty || _isLoadingPaymentModes)) {
      return;
    }

    _isLoadingPaymentModes = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final response = await ApiService.getAllPaymentModes();

      if (response != null &&
          response.isSuccess == true &&
          response.data != null) {
        _paymentModes = response.data!;

        // Auto-select first payment mode if none selected
        if (_selectedPaymentMode == null && _paymentModes.isNotEmpty) {
          _selectedPaymentMode = _paymentModes.first;
        }

        if (kDebugMode) {
          debugPrint('Loaded ${_paymentModes.length} payment modes');
        }
      } else {
        _errorMessage = response?.message ?? 'Failed to load payment modes';
        if (kDebugMode) {
          debugPrint('Failed to load payment modes: ${response?.message}');
        }
      }
    } catch (e) {
      _errorMessage = 'Error loading payment modes: $e';
      if (kDebugMode) {
        debugPrint('Error loading payment modes: $e');
      }
    } finally {
      _isLoadingPaymentModes = false;
      notifyListeners();
    }
  }

  // Fix: Accept dynamic list and handle type conversion
  double calculateSubtotal(List cartItems) {
    return cartItems.fold(
      0.0,
      (sum, item) => sum + (item.price * item.quantity),
    );
  }

  /// GST amount for [subtotal] at [gstPercentage].
  ///
  /// [gstPercentage] must be the live CGST+SGST rate from TaxProvider
  /// (Order/getTaxDt). It is never hardcoded here: the server computes the
  /// bill from its own TaxComponent rows inside SP_CreateBill, so a fixed
  /// rate on this side makes the amount shown/printed to the customer
  /// diverge from what is actually charged.
  double calculateGST(double subtotal, double gstPercentage) {
    return subtotal * (gstPercentage / 100);
  }

  /// The server always rounds the final payable amount UP to a whole
  /// currency unit — SP_CreateBill computes
  /// `BillAmountInclTax = CEILING(AmountAfterDiscHd + TaxAmt)`, not a plain
  /// sum. Without matching that here, this screen would show/collect e.g.
  /// ₹47.75 while the bill it creates is actually ₹48 — the bill records
  /// ₹47.75 as paid, ₹0.25 short, and sits at "Partially Paid" until that
  /// last quarter-rupee is collected separately. Ceiling here keeps what
  /// the cashier is shown and asked to collect equal to what the bill
  /// will actually require to read as fully settled.
  double calculateTotal(double subtotal, double gst) {
    return (subtotal + gst).ceilToDouble();
  }

  // Enhanced: Implement 3-step API flow for bill generation
  Future generateBill({
    required List cartItems,
    required String orderNumber,
    required double subtotal,
    required double gstAmount,
    required double total,
    String? orderId, // Add orderId parameter
    // Split-bill support: bill only these OrderDetailIds instead of every
    // unbilled item on the order. Null/empty falls back to the original
    // "bill everything still unbilled" behaviour — every existing caller is
    // unaffected. See SP_CreateBill's @ItemList — it already accepts a
    // subset, this just stops the app from always sending the full set.
    List<String>? selectedOrderDetailIds,
    // Customer info collected up front by the checkout flow (phone number,
    // then name — auto-filled if the phone matched an existing customer).
    // When supplied these win outright and Step 2's own phone-based lookup
    // is skipped; existing callers that don't pass them keep the original
    // behaviour untouched.
    String? customerPhoneOverride,
    String? customerFirstNameOverride,
    String? customerLastNameOverride,
    String? customerIdOverride,
    // Details taken before the bill exists — SP_CreateBill accepts payment
    // details inline and settles the bill in the same call SP_SavePayment
    // would otherwise need a second round-trip for. Empty means "bill now,
    // collect payment later" (unchanged pay-later behaviour).
    List<PaymentDetail> paymentDetails = const [],
    int discountPercBillHd = 0,
    int splDisPer = 0,
    String splDisReason = '',
  }) async {
    _isGenerating = true;
    _errorMessage = null;
    _billId = null;
    _billOrderId = orderId;
    notifyListeners();

    try {
      final safeDiscountPerc = discountPercBillHd.clamp(0, 100);
      final safeSplDisPer = splDisPer.clamp(0, 100);
      final trimmedSplReason = splDisReason.trim();
      if (safeSplDisPer > 0 && trimmedSplReason.isEmpty) {
        throw Exception('Please provide a reason for the special discount.');
      }

      debugPrint('=== BILL GENERATION DEBUG START ===');
      debugPrint('BillingProvider - Order Number: $orderNumber');
      debugPrint('BillingProvider - Order ID: $orderId');
      debugPrint(
        'BillingProvider - Subtotal: ${CurrencyConstants.symbol}$subtotal',
      );
      debugPrint(
        'BillingProvider - GST Amount: ${CurrencyConstants.symbol}$gstAmount',
      );
      debugPrint('BillingProvider - Total: ${CurrencyConstants.symbol}$total');
      debugPrint('BillingProvider - Cart Items Count: ${cartItems.length}');

      // Step 1: Get Order Details for Bill (if orderId is provided)
      OrderDetailForBill? orderDetail;
      if (orderId != null && orderId.isNotEmpty) {
        debugPrint('=== STEP 1: GET ORDER DETAILS FOR BILL ===');
        debugPrint(
          'BillingProvider - Calling GetOrderDetalForBill API with orderId: $orderId',
        );

        final orderDetailResponse = await ApiService.getOrderDetailForBill(
          orderId: orderId,
        );

        debugPrint('BillingProvider - GetOrderDetalForBill Response:');
        debugPrint('Success: ${orderDetailResponse?.isSuccess}');
        debugPrint('Message: ${orderDetailResponse?.message}');
        debugPrint('Status Code: ${orderDetailResponse?.statusCode}');

        if (orderDetailResponse?.isSuccess == true &&
            orderDetailResponse?.data != null) {
          orderDetail = orderDetailResponse!.data!;
          debugPrint('BillingProvider - Order Details Retrieved:');
          debugPrint('Generated Order No: ${orderDetail.generatedOrderNo}');
          debugPrint('Customer Name: ${orderDetail.customerName}');
          debugPrint('Customer Phone: ${orderDetail.customerPhoneNo}');
          debugPrint(
            'Total Price: ${CurrencyConstants.symbol}${orderDetail.totalPrice}',
          );
          debugPrint('Order Detail ID: ${orderDetail.orderDetailId}');
        } else {
          final msg = (orderDetailResponse?.message ?? '').trim();
          debugPrint(
            'BillingProvider - ERROR: Failed to get order details for bill: $msg',
          );
          throw Exception(
            msg.isNotEmpty ? msg : 'Failed to get order details for bill',
          );
        }
      } else {
        debugPrint('BillingProvider - No orderId provided, skipping Step 1');
      }

      // Step 2: Get Customer by Mobile Number (if customer phone is provided and order detail has phone)
      String customerId =
          customerIdOverride ??
          "00000000-0000-0000-0000-000000000000"; // Default customer ID
      String? resolvedFirstName = customerFirstNameOverride;
      String? resolvedLastName = customerLastNameOverride;
      final effectivePhone =
          (customerPhoneOverride != null && customerPhoneOverride.isNotEmpty)
              ? customerPhoneOverride
              : (orderDetail?.customerPhoneNo ?? _customerPhone ?? '');

      if (customerIdOverride != null) {
        debugPrint(
          'BillingProvider - Customer already resolved by caller: '
          '$customerIdOverride ($resolvedFirstName $resolvedLastName)',
        );
      } else if (orderDetail != null && orderDetail.customerPhoneNo.isNotEmpty) {
        debugPrint('=== STEP 2: GET CUSTOMER BY MOBILE ===');
        debugPrint(
          'BillingProvider - Calling getCustomerByMobileNo API with: ${orderDetail.customerPhoneNo}',
        );

        final customerResponse = await ApiService.getCustomerByMobileNo(
          contactNo: orderDetail.customerPhoneNo,
        );

        debugPrint('BillingProvider - getCustomerByMobileNo Response:');
        debugPrint('Success: ${customerResponse?.isSuccess}');
        debugPrint('Message: ${customerResponse?.message}');
        debugPrint('Status Code: ${customerResponse?.statusCode}');

        if (customerResponse?.isSuccess == true &&
            customerResponse?.data != null) {
          customerId = customerResponse!.data!.customerId;
          resolvedFirstName = customerResponse.data!.customerFirstName;
          resolvedLastName = customerResponse.data!.customerLastName;
          debugPrint('BillingProvider - Customer Details Retrieved:');
          debugPrint('Customer ID: $customerId');
          debugPrint('Customer Name: ${customerResponse.data!.customerName}');
          debugPrint(
            'Customer First Name: ${customerResponse.data!.customerFirstName}',
          );
          debugPrint(
            'Customer Last Name: ${customerResponse.data!.customerLastName}',
          );
        } else {
          debugPrint(
            'BillingProvider - Customer not found or error, using default customer ID',
          );
        }
      } else {
        debugPrint(
          'BillingProvider - No customer phone provided, using default customer ID',
        );
      }

      final fullCustName = [resolvedFirstName, resolvedLastName]
          .where((s) => s != null && s.trim().isNotEmpty)
          .join(' ')
          .trim();

      // Step 3: Create Bill
      debugPrint('=== STEP 3: CREATE BILL ===');
      debugPrint('BillingProvider - OrderId check: $orderId');
      debugPrint('BillingProvider - OrderDetail check: ${orderDetail != null}');

      // What was actually tendered, and in what mode — @PaidAmount and
      // @PaymentModeId on SP_CreateBill, and the per-tender rows it forwards
      // straight into SP_SavePayment. Empty means pay-later: the bill is
      // created with nothing paid, same as every existing caller today.
      final paidAmountTotal = paymentDetails.fold<double>(
        0,
        (sum, p) => sum + p.paymentAmount,
      );
      final paymentDetailsJson =
          paymentDetails.map((p) => p.toJson()).toList();
      final effectivePaymentModeId =
          paymentDetails.isNotEmpty
              ? paymentDetails.first.modeId
              : (_selectedPaymentMode?.paymentModeId ?? 1);

      if (orderId != null && orderId.isNotEmpty && orderDetail != null) {
        // Full order flow - use orderDetail data
        debugPrint('BillingProvider - Using full order flow with orderDetail');
        debugPrint(
          'BillingProvider - Creating bill with customerId: $customerId',
        );

        // A split bill sends only the items the cashier picked; otherwise
        // bill every unbilled item on the order, as before.
        final itemList =
            (selectedOrderDetailIds != null &&
                    selectedOrderDetailIds.isNotEmpty)
                ? selectedOrderDetailIds.join(',')
                : orderDetail.orderDetailId;
        debugPrint(
          'BillingProvider - itemList for createBill (split: '
          '${selectedOrderDetailIds != null}): $itemList',
        );

        final createBillRequest = CreateBillRequest(
          customerFirstName: resolvedFirstName ?? "",
          customerLastName: resolvedLastName ?? "",
          contactNo: effectivePhone,
          paidAmount: double.parse(paidAmountTotal.toStringAsFixed(2)),
          paymentModeId: effectivePaymentModeId,
          discountPercBillHd: safeDiscountPerc,
          customerIdUI: customerId,
          itemList: itemList,
          splDisPer: safeSplDisPer,
          splDisReason: trimmedSplReason,
          outletId:
              HiveService.getOutletId() ??
              0, // No fallback - validation will catch this
          billPrefix: "BL",
          paymentDetails: paymentDetailsJson,
        );

        debugPrint(
          'BillingProvider - CreateBill Request Body (with orderDetail):',
        );
        debugPrint(createBillRequest.toJson().toString());

        final billResponse = await ApiService.createBill(
          request: createBillRequest,
        );

        debugPrint('BillingProvider - CreateBill Response:');
        debugPrint('Success: ${billResponse?.isSuccess}');
        debugPrint('Message: ${billResponse?.message}');
        debugPrint('Status Code: ${billResponse?.statusCode}');

        if (billResponse?.isSuccess == true) {
          _billId = billResponse!.data?.billId; // Store billId
          _billNumber = billResponse.data?.generatedBillNo;
          _billOrderId = orderId;
          if (_billId != null && _billId!.isNotEmpty) {
            _orderBillIds[orderId.trim().toLowerCase()] = _billId!;
            await HiveService.saveOrderBillId(orderId, _billId!);
          }
          if (_billNumber != null && _billNumber!.isNotEmpty) {
            _orderBillNumbers[orderId.trim().toLowerCase()] = _billNumber!;
          }
          final now = DateTime.now();
          if (_billId != null && _billId!.isNotEmpty) {
            await HiveService.saveBillTimestamp(_billId!, now);
          }
          final billNoVal = billResponse.data?.billNo;
          if (billNoVal != null && billNoVal > 0) {
            await HiveService.saveBillTimestamp(billNoVal.toString(), now);
          }
          if (billResponse.data?.generatedBillNo != null && billResponse.data!.generatedBillNo.isNotEmpty) {
            await HiveService.saveBillTimestamp(billResponse.data!.generatedBillNo, now);
          }
          if (orderNumber.isNotEmpty) {
            await HiveService.saveBillTimestamp(orderNumber, now);
          }
          if (fullCustName.isNotEmpty) {
            if (_billId != null && _billId!.isNotEmpty) {
              await HiveService.saveCustomerName(_billId!, fullCustName);
            }
            if (billNoVal != null && billNoVal > 0) {
              await HiveService.saveCustomerName(billNoVal.toString(), fullCustName);
            }
            if (billResponse.data?.generatedBillNo != null && billResponse.data!.generatedBillNo.isNotEmpty) {
              await HiveService.saveCustomerName(billResponse.data!.generatedBillNo, fullCustName);
            }
            if (orderNumber.isNotEmpty) {
              await HiveService.saveCustomerName(orderNumber, fullCustName);
            }
          }
          debugPrint('BillingProvider - Bill Created Successfully:');
          debugPrint('Bill ID: $_billId');
          debugPrint(
            'Generated Bill No: ${billResponse.data?.generatedBillNo}',
          );
          debugPrint('Bill No: ${billResponse.data?.billNo}');
          debugPrint(
            'Return To Customer: ${CurrencyConstants.symbol}${billResponse.data?.returnToCustomer}',
          );
        } else {
          final msg = (billResponse?.message ?? '').trim();
          debugPrint('BillingProvider - ERROR: Failed to create bill via API: $msg');
          throw Exception(msg.isNotEmpty ? msg : 'Failed to create bill via API');
        }
      } else {
        // Fallback - create bill without full order flow (for legacy/simple billing)
        debugPrint(
          'BillingProvider - Using fallback bill creation (no orderDetail)',
        );
        debugPrint(
          'BillingProvider - OrderId: $orderId, OrderDetail: ${orderDetail != null}',
        );

        // Create a simplified bill request
        final createBillRequest = CreateBillRequest(
          customerFirstName: resolvedFirstName ?? "",
          customerLastName: resolvedLastName ?? "",
          contactNo: effectivePhone,
          paidAmount: double.parse(paidAmountTotal.toStringAsFixed(2)),
          paymentModeId: effectivePaymentModeId,
          discountPercBillHd: safeDiscountPerc,
          customerIdUI: customerId,
          itemList:
              "", // Empty for now - might need to generate from cart items
          splDisPer: safeSplDisPer,
          splDisReason: trimmedSplReason,
          outletId:
              HiveService.getOutletId() ??
              0, // No fallback - validation will catch this
          billPrefix: "BL",
          paymentDetails: paymentDetailsJson,
        );

        debugPrint('BillingProvider - CreateBill Request Body (fallback):');
        debugPrint(createBillRequest.toJson().toString());

        final billResponse = await ApiService.createBill(
          request: createBillRequest,
        );

        debugPrint('BillingProvider - CreateBill Fallback Response:');
        debugPrint('Success: ${billResponse?.isSuccess}');
        debugPrint('Message: ${billResponse?.message}');
        debugPrint('Status Code: ${billResponse?.statusCode}');

        if (billResponse?.isSuccess == true) {
          _billId = billResponse!.data?.billId; // Store billId
          _billNumber = billResponse.data?.generatedBillNo;
          _billOrderId = orderId;
          if (orderId != null &&
              orderId.isNotEmpty &&
              _billId != null &&
              _billId!.isNotEmpty) {
            _orderBillIds[orderId.trim().toLowerCase()] = _billId!;
            await HiveService.saveOrderBillId(orderId, _billId!);
          }
          if (orderId != null &&
              orderId.isNotEmpty &&
              _billNumber != null &&
              _billNumber!.isNotEmpty) {
            _orderBillNumbers[orderId.trim().toLowerCase()] = _billNumber!;
          }
          final now = DateTime.now();
          if (_billId != null && _billId!.isNotEmpty) {
            await HiveService.saveBillTimestamp(_billId!, now);
          }
          final billNoVal = billResponse.data?.billNo;
          if (billNoVal != null && billNoVal > 0) {
            await HiveService.saveBillTimestamp(billNoVal.toString(), now);
          }
          if (billResponse.data?.generatedBillNo != null && billResponse.data!.generatedBillNo.isNotEmpty) {
            await HiveService.saveBillTimestamp(billResponse.data!.generatedBillNo, now);
          }
          if (orderNumber.isNotEmpty) {
            await HiveService.saveBillTimestamp(orderNumber, now);
          }
          if (fullCustName.isNotEmpty) {
            if (_billId != null && _billId!.isNotEmpty) {
              await HiveService.saveCustomerName(_billId!, fullCustName);
            }
            if (billNoVal != null && billNoVal > 0) {
              await HiveService.saveCustomerName(billNoVal.toString(), fullCustName);
            }
            if (billResponse.data?.generatedBillNo != null && billResponse.data!.generatedBillNo.isNotEmpty) {
              await HiveService.saveCustomerName(billResponse.data!.generatedBillNo, fullCustName);
            }
            if (orderNumber.isNotEmpty) {
              await HiveService.saveCustomerName(orderNumber, fullCustName);
            }
          }
          debugPrint('BillingProvider - Fallback Bill Created Successfully:');
          debugPrint('Bill ID: $_billId');
          debugPrint(
            'Generated Bill No: ${billResponse.data?.generatedBillNo}',
          );
          debugPrint('Bill No: ${billResponse.data?.billNo}');
          debugPrint(
            'Return To Customer: ${CurrencyConstants.symbol}${billResponse.data?.returnToCustomer}',
          );
        } else {
          final msg = (billResponse?.message ?? '').trim();
          debugPrint(
            'BillingProvider - ERROR: Failed to create fallback bill via API: $msg',
          );
          throw Exception(msg.isNotEmpty ? msg : 'Failed to create bill via API');
        }
      }

      // Step 3.5: Fetch the bill exactly as the server recorded it — real
      // company details (name/address/GST number) and the real tax it
      // computed — so the printed PDF matches what was actually charged
      // instead of a client-side approximation. Falls back to the
      // already-computed subtotal/gstAmount/total (and PDFService's own
      // placeholder company info) if this call fails; billing must never
      // be blocked by a PDF-cosmetics fetch.
      String? realCompanyName;
      String? realCompanyAddress;
      String? realCompanyPhone;
      String? realCompanyGstNo;
      String? realCompanyFssaiNo;
      double pdfSubtotal = subtotal;
      double pdfGstAmount = gstAmount;
      double pdfTotal = total;
      String pdfGstLabel = 'GST';
      String? realBillNo;
      String? realCustomerName;
      String? realCustomerPhone;
      double realDiscountAmount =
          subtotal * (((safeDiscountPerc + safeSplDisPer).clamp(0, 100)) / 100.0);
      List<receipt.PaymentDetail>? realPayments;
      DateTime billTimestamp = DateTime.now();
      if (_billId != null && _billId!.isNotEmpty) {
        final savedTs = HiveService.getBillTimestamp(_billId!);
        if (savedTs != null) billTimestamp = savedTs;
      }
      List<Map<String, dynamic>>? pdfTaxBreakdown;
      receipt.BillDetailsData? realBillData;

      // Build receipt PaymentDetail list from submitted tenders so the thermal
      // receipt AND defensive local ledger retain Paid/Due rows even when
      // Order/getBillDetailByBillId returns an empty paymentDetail array.
      final submittedReceiptPayments =
          paymentDetails
              .map(
                (p) => receipt.PaymentDetail(
                  paymentMode: switch (p.modeId) {
                    1 => 'Cash',
                    2 => 'Card',
                    3 => 'UPI',
                    _ => _selectedPaymentMode?.modeName ?? 'Payment',
                  },
                  paymentAmount: p.paymentAmount,
                  returnAmt: p.returnAmt,
                  refId: p.refId,
                ),
              )
              .toList();
      if (_billId != null &&
          _billId!.isNotEmpty &&
          submittedReceiptPayments.isNotEmpty) {
        await HiveService.recordBillPayments(
          _billId!,
          submittedReceiptPayments.map((p) => p.toJson()).toList(),
        );
      }
      realPayments =
          submittedReceiptPayments.isNotEmpty ? submittedReceiptPayments : null;

      if (_billId != null && _billId!.isNotEmpty) {
        try {
          final billDetailsResponse = await ApiService.getBillDetailByBillId(
            billId: _billId!,
          );
          final billData = billDetailsResponse?.data;
          if (billDetailsResponse?.isSuccess == true && billData != null) {
            realBillData = billData;
            realCompanyName = billData.companyDt.companyName;
            realCompanyAddress = billData.companyDt.companyAddress;
            realCompanyPhone = billData.companyDt.contactNo;
            realCompanyGstNo = billData.companyDt.gstNo;
            realCompanyFssaiNo = billData.companyDt.fssaiNo;

            final serverSubtotal = billData.effectiveSubtotalAmount;
            if (serverSubtotal > 0.004) {
              pdfSubtotal = serverSubtotal;
            }

            final serverInclTax = billData.billHeadDt.billAmountInclTax;
            final serverPayable = billData.billHeadDt.effectivePayableAmount;
            if (serverInclTax > 0.004) {
              pdfTotal = serverInclTax;
            } else if (serverPayable > 0.004 &&
                (billData.taxInf.isEmpty && gstAmount <= 0.004)) {
              pdfTotal = serverPayable;
            } else if (pdfTotal <= 0.004 && serverPayable > 0.004) {
              pdfTotal = serverPayable;
            }

            final realGst = pdfTotal - pdfSubtotal;
            if (realGst > 0.004) {
              pdfGstAmount = realGst;
            }

            if (billData.taxInf.isNotEmpty) {
              final totalPct = billData.taxInf.fold<double>(
                0,
                (sum, t) => sum + t.taxPercentage,
              );
              pdfGstLabel =
                  'GST (${totalPct % 1 == 0 ? totalPct.toStringAsFixed(0) : totalPct.toStringAsFixed(1)}%)';
              pdfTaxBreakdown = billData.taxInf
                  .map((t) => {
                        'name': t.componentName,
                        'percentage': t.taxPercentage,
                      })
                  .toList();
            }

            realBillNo = billData.billHeadDt.billNo;
            if (realBillNo.isNotEmpty) {
              _billNumber = realBillNo;
              if (orderId != null && orderId.isNotEmpty) {
                _orderBillNumbers[orderId.trim().toLowerCase()] = realBillNo;
              }
            }
            realCustomerName = billData.billHeadDt.customerName;
            // Always display complete customer name (both First and Last name)
            if (fullCustName.isNotEmpty) {
              if (realCustomerName.isEmpty ||
                  !realCustomerName.contains(' ') ||
                  realCustomerName.toLowerCase() == 'walk-in' ||
                  realCustomerName.toLowerCase() == 'walk-in customer') {
                realCustomerName = fullCustName;
              } else if (resolvedLastName != null &&
                  resolvedLastName.trim().isNotEmpty &&
                  !realCustomerName.toLowerCase().contains(resolvedLastName.trim().toLowerCase())) {
                realCustomerName = '$realCustomerName ${resolvedLastName.trim()}'.trim();
              }
            }
            realCustomerPhone = billData.billHeadDt.custMobNo;
            final serverDisc =
                billData.billHeadDt.discountAmnt + billData.billHeadDt.specDisAmt;
            if (serverDisc > 0.004 || realDiscountAmount <= 0.004) {
              realDiscountAmount = serverDisc;
            }
            if (billData.paymentDetail.isNotEmpty) {
              realPayments = billData.paymentDetail;
              await HiveService.syncBillPaymentsFromServer(
                _billId!,
                billData.paymentDetail.map((p) => p.toJson()).toList(),
              );
            } else if (submittedReceiptPayments.isNotEmpty) {
              realPayments = submittedReceiptPayments;
            }
            billTimestamp = billData.billHeadDt.resolveEffectiveBillDate(
              billId: _billId,
              orderNo: orderNumber,
              fallback: billTimestamp,
            );
          }
        } catch (e) {
          debugPrint(
            'BillingProvider - Could not fetch real bill details for PDF, '
            'falling back to computed totals: $e',
          );
        }
      }

      // Step 4: Generate PDF — 80mm thermal receipt, the format this
      // industry actually prints on, not an A4 invoice.
      debugPrint('=== STEP 4: GENERATE PDF ===');
      debugPrint('BillingProvider - Generating PDF for bill...');

      final List<dynamic> pdfItems =
          (realBillData != null && realBillData.billOrderDt.isNotEmpty)
              ? realBillData.billOrderDt
                  .map(
                    (o) => CartItem(
                      id: o.orderId,
                      name: o.itemName,
                      price: o.effectiveUnitPrice,
                      quantity: o.orderQty.round() > 0 ? o.orderQty.round() : 1,
                      tableId:
                          cartItems.isNotEmpty ? cartItems.first.tableId : '',
                      tableName:
                          cartItems.isNotEmpty ? cartItems.first.tableName : '',
                      uom: o.uom.isNotEmpty ? o.uom : null,
                      sizeName: o.sizeName,
                      orderDetailId: o.orderDetailId,
                      parentOrderDetailId: o.parentOrderDetailId,
                      lineType:
                          (o.lineType != null && o.lineType!.trim().isNotEmpty)
                              ? o.lineType!.trim()
                              : 'Item',
                    ),
                  )
                  .toList()
              : cartItems;

      final billBytes = await PDFService.generateThermalBill(
        items: pdfItems,
        tableId: cartItems.isNotEmpty ? cartItems.first.tableId : '',
        tableName: cartItems.isNotEmpty ? cartItems.first.tableName : '',
        orderNumber: orderNumber,
        orderTime: billTimestamp,
        subtotal: pdfSubtotal,
        gstAmount: pdfGstAmount,
        total: pdfTotal,
        companyName: realCompanyName,
        companyAddress: realCompanyAddress,
        companyPhone: realCompanyPhone,
        companyGstNo: realCompanyGstNo,
        companyFssaiNo: realCompanyFssaiNo,
        gstLabel: pdfGstLabel,
        taxBreakdown: pdfTaxBreakdown,
        billNo: realBillNo,
        customerName: realCustomerName ?? (fullCustName.isNotEmpty ? fullCustName : null),
        customerPhone: realCustomerPhone,
        discountAmount: realDiscountAmount,
        payments: realPayments,
      );

      debugPrint('BillingProvider - PDF generated successfully');
      debugPrint('BillingProvider - Final stored billId: $_billId');
      debugPrint('=== BILL GENERATION DEBUG END ===');

      _isGenerating = false;
      notifyListeners();
      return billBytes;
    } catch (e) {
      final raw = e.toString();
      _errorMessage = raw.startsWith('Exception: ') ? raw.substring(11) : raw;
      _isGenerating = false;
      notifyListeners();
      debugPrint('=== BILL GENERATION ERROR ===');
      debugPrint('BillingProvider - Bill generation error: $e');
      debugPrint('BillingProvider - Error Type: ${e.runtimeType}');
      debugPrint('BillingProvider - Current billId: $_billId');
      rethrow;
    }
  }
}
