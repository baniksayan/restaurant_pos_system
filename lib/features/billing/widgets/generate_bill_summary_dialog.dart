import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:restaurant_pos_system/core/constants/currency_constants.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/core/utils/haptic_helper.dart';
import 'package:restaurant_pos_system/features/order_taking/providers/animated_cart_provider.dart';
import '../providers/billing_provider.dart';
import '../providers/tax_provider.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/navigation_provider.dart';
import 'bill_pdf_viewer_dialog.dart';
import 'bill_success_dialog.dart';
import 'split_bill_picker.dart';
import 'customer_info_step.dart';
import 'take_payment_step.dart';
import '../utils/bill_item_merger.dart';
import 'package:restaurant_pos_system/features/payment/models/tender_line.dart';
import 'package:restaurant_pos_system/core/constants/app_strings.dart';
import 'package:restaurant_pos_system/core/utils/guid_helper.dart';
import 'package:restaurant_pos_system/core/utils/snackbar_helper.dart';
import 'package:restaurant_pos_system/data/remote/api_service.dart';
import 'package:restaurant_pos_system/data/models/order_detail_api_response_model.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/table_provider.dart';
import 'package:restaurant_pos_system/features/day_end/providers/day_end_provider.dart';
import 'package:restaurant_pos_system/features/order_taking/providers/order_provider.dart';

class GenerateBillSummaryDialog extends StatefulWidget {
  final String orderNumber;
  final List<CartItem> cartItems;
  final VoidCallback onBillGenerated;
  final String? tableId;
  final String? orderId;

  const GenerateBillSummaryDialog({
    super.key,
    required this.orderNumber,
    required this.cartItems,
    required this.onBillGenerated,
    this.tableId,
    this.orderId,
  });

  static Future<void> show(
    BuildContext context, {
    required String orderNumber,
    required List<CartItem> cartItems,
    required VoidCallback onBillGenerated,
    String? tableId,
    String? orderId,
  }) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierLabel: 'Generate Bill Summary',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return GenerateBillSummaryDialog(
          orderNumber: orderNumber,
          cartItems: cartItems,
          onBillGenerated: onBillGenerated,
          tableId: tableId,
          orderId: orderId,
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.95, end: 1.0).animate(
              CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
            ),
            child: child,
          ),
        );
      },
    );
  }

  @override
  State<GenerateBillSummaryDialog> createState() =>
      _GenerateBillSummaryDialogState();
}

class _GenerateBillSummaryDialogState extends State<GenerateBillSummaryDialog> {
  final _formKey = GlobalKey<FormState>();
  final _phoneController = TextEditingController();
  final _billDiscountController = TextEditingController();
  final _specialDiscountController = TextEditingController();
  final _specialReasonController = TextEditingController();
  bool _showDiscountSection = false;

  late String _resolvedOrderNumber;

  int get _billDiscountPercent {
    final v = int.tryParse(_billDiscountController.text.trim()) ?? 0;
    return v.clamp(0, 100);
  }

  int get _specialDiscountPercent {
    final v = int.tryParse(_specialDiscountController.text.trim()) ?? 0;
    return v.clamp(0, 100);
  }

  static String _cleanOrderNumber(String? raw) {
    if (raw == null) return '';
    final trimmed = raw.trim();
    final upper = trimmed.toUpperCase();
    if (upper.isEmpty ||
        upper == 'UNKNOWN' ||
        upper.contains('UNKNOWN') ||
        upper.startsWith('KT/') ||
        upper.startsWith('#KT/')) {
      return '';
    }
    return trimmed;
  }

  String get _effectiveOrderNumber =>
      _resolvedOrderNumber.isNotEmpty ? _resolvedOrderNumber : widget.orderNumber;

  // Split-bill state. Only usable when widget.orderId is a real, saved
  // order — the item-level ids it needs only exist on the server.
  bool _splitMode = false;
  bool _loadingSplitItems = false;
  List<OrderDetailList> _unbilledItems = [];
  Set<String> _selectedIds = {};

  /// Whether the unbilled-item list has actually come back from the server.
  /// Distinguishes "nothing left to bill" from "not asked yet" — without it
  /// an empty list looks the same as a pending load.
  bool _unbilledLoaded = false;

  /// Every item on this order is already billed, so there is nothing to bill
  /// again. Reached by reopening the bill screen after a split has covered
  /// everything.
  bool get _nothingLeftToBill =>
      _canSplit && _unbilledLoaded && _unbilledItems.isEmpty;

  bool get _canSplit => widget.orderId != null && widget.orderId!.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _resolvedOrderNumber = _cleanOrderNumber(widget.orderNumber);
    if (_resolvedOrderNumber.isEmpty && widget.orderId != null) {
      final cached = HiveService.getOrderNo(widget.orderId!);
      if (cached != null) {
        _resolvedOrderNumber = _cleanOrderNumber(cached);
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_resolvedOrderNumber.isEmpty) {
        // Try resolving from TableProvider or OrderProvider
        final orderProvider = context.read<OrderProvider>();
        final candidate = _cleanOrderNumber(orderProvider.generatedOrderNo).isNotEmpty
            ? _cleanOrderNumber(orderProvider.generatedOrderNo)
            : _cleanOrderNumber(orderProvider.orderNo?.toString());
        if (candidate.isNotEmpty) {
          setState(() => _resolvedOrderNumber = candidate);
        } else if (widget.tableId != null) {
          final tableProvider = context.read<TableProvider>();
          final table = tableProvider.tables
              .where((t) => GuidHelper.areEqual(t.id, widget.tableId))
              .firstOrNull;
          if (table != null && table.activeOrders.isNotEmpty) {
            final o = (widget.orderId != null && widget.orderId!.isNotEmpty)
                ? (table.activeOrders
                        .where((ord) =>
                            GuidHelper.areEqual(ord.orderId, widget.orderId))
                        .firstOrNull ??
                    table.activeOrders.last)
                : table.activeOrders.last;
            final gen = _cleanOrderNumber(o.generatedOrderNo);
            if (gen.isNotEmpty) {
              setState(() => _resolvedOrderNumber = gen);
            }
          }
        }
      }

      final billingProvider = context.read<BillingProvider>();
      billingProvider.loadPaymentModes();

      // Tax rates are normally fetched at login, but that can fail or expire.
      // Without them TaxProvider reports 0%, and the bill would preview an
      // untaxed total while the server charges a taxed one — the customer
      // sees one figure and is asked for another at payment.
      final taxProvider = context.read<TaxProvider>();
      if (!taxProvider.hasTaxData) {
        taxProvider.initializeTaxData();
      }

      // Load what is actually still unbilled straight away, not only when the
      // split toggle is flipped. The local cart still holds items from earlier
      // bills on this order, so basing the total on it would show — and print —
      // an amount that does not match what createBill will charge.
      if (_canSplit) {
        _loadUnbilledItems();
      }

      final navProvider = context.read<NavigationProvider>();
      if (navProvider.customerPhone?.isNotEmpty == true) {
        _phoneController.text = navProvider.customerPhone!;
        billingProvider.setCustomerPhone(navProvider.customerPhone!);
      }
    });
  }

  @override
  void dispose() {
    _phoneController.dispose();
    _billDiscountController.dispose();
    _specialDiscountController.dispose();
    _specialReasonController.dispose();
    super.dispose();
  }

  Future<void> _toggleSplitMode(bool value) async {
    setState(() => _splitMode = value);
    if (value && !_unbilledLoaded && !_loadingSplitItems) {
      await _loadUnbilledItems();
    }
  }

  Future<void> _loadUnbilledItems() async {
    if (!_canSplit) return;
    setState(() => _loadingSplitItems = true);
    try {
      final response = await ApiService.getOrderDetailById(
        orderId: widget.orderId!,
      );
      if (response == null ||
          response.isSuccess != true ||
          response.data == null ||
          response.data!.isEmpty) {
        return;
      }
      final order = response.data!.first;
      if (order.orderNo != null) {
        final clean = _cleanOrderNumber(order.orderNo);
        if (clean.isNotEmpty) {
          if (widget.orderId != null) {
            HiveService.saveOrderNo(widget.orderId!, clean);
          }
          if (mounted && _resolvedOrderNumber != clean) {
            setState(() {
              _resolvedOrderNumber = clean;
            });
          }
        }
      }
      final serverList = order.orderDetailList ?? [];
      if (serverList.isEmpty && widget.cartItems.isNotEmpty) {
        // Keep local cart items rather than blanking totals to 0.00 if server detail rows are empty.
        return;
      }
      final unbilled =
          serverList
              .where((i) => (i.generatedBillNo ?? '').isEmpty && !i.isCancelled)
              .toList();
      if (mounted) {
        setState(() {
          _unbilledLoaded = true;
          _unbilledItems = unbilled;
          // Default to everything selected — a cashier who never touches
          // the picker gets the same result as billing the whole order.
          _selectedIds =
              unbilled
                  .map((i) => i.orderDetailId ?? '')
                  .where((id) => id.isNotEmpty)
                  .toSet();
        });
      }
    } catch (e) {
      debugPrint('GenerateBillSummaryDialog - Error loading split items: $e');
    } finally {
      if (mounted) setState(() => _loadingSplitItems = false);
    }
  }

  void _toggleItem(String orderDetailId) {
    if (orderDetailId.isEmpty) return;
    setState(() {
      final clicked =
          _unbilledItems
              .where((i) => i.orderDetailId == orderDetailId)
              .firstOrNull;
      // Keep child add-ons paired with their parent dish so we never send a
      // lone add-on ID to createBill.
      String targetDishId = orderDetailId;
      if (clicked != null && clicked.isAddOnLine) {
        final pid = (clicked.parentOrderDetailId ?? '').trim();
        final hasParent =
            pid.isNotEmpty &&
            _unbilledItems.any((i) => i.orderDetailId == pid);
        if (hasParent) {
          targetDishId = pid;
        }
      }

      final relatedIds = <String>{
        targetDishId,
        for (final i in _unbilledItems)
          if ((i.parentOrderDetailId ?? '').trim() == targetDishId &&
              (i.orderDetailId ?? '').isNotEmpty)
            i.orderDetailId!,
      };

      final isCurrentlySelected = _selectedIds.contains(targetDishId);
      if (isCurrentlySelected) {
        _selectedIds.removeAll(relatedIds);
      } else {
        _selectedIds.addAll(relatedIds);
      }
    });
  }

  List<String>? _selectedDishOrderDetailIdsForSplit() {
    if (!_splitMode) return null;
    final allIds =
        _unbilledItems
            .map((i) => i.orderDetailId ?? '')
            .where((id) => id.isNotEmpty)
            .toSet();
    // All unbilled items covered -> pass null so createBill receives
    // GetOrderDetalForBill.orderDetailId unchanged.
    if (allIds.isNotEmpty && _selectedIds.containsAll(allIds)) {
      return null;
    }
    final dishIds =
        _unbilledItems
            .where(
              (i) =>
                  (i.orderDetailId ?? '').isNotEmpty &&
                  _selectedIds.contains(i.orderDetailId) &&
                  !i.isAddOnLine,
            )
            .map((i) => i.orderDetailId!)
            .toList();
    return dishIds.isNotEmpty ? dishIds : _selectedIds.toList();
  }

  /// The items this specific bill actually covers.
  ///
  /// Always the order's *unbilled* items once the server has told us what
  /// those are — narrowed to the cashier's selection when `_splitMode` is on.
  /// It deliberately does not use the local cart when a saved order exists:
  /// the cart still contains items covered by earlier bills on the same
  /// order, and createBill only ever bills what is still unbilled, so showing
  /// the cart would price the bill differently from what is charged.
  ///
  /// Everything downstream — totals, the printed preview, the PDF and the
  /// createBill call — is driven from this one list so they cannot disagree.
  List<CartItem> _effectiveCartItems(BuildContext context) {
    // No saved order (or the list has not arrived yet): the local cart is all
    // we have, and for a brand-new order it is also correct.
    if (!_canSplit || !_unbilledLoaded) {
      return widget.cartItems.where((c) => !c.isCancelled).toList();
    }

    final navProvider = context.read<NavigationProvider>();
    final tableName =
        widget.tableId != null
            ? (navProvider.selectedTableName ?? 'Table ${widget.tableId}')
            : (navProvider.selectedOrderType ?? 'Takeaway / Phone');

    // Split mode bills the ticked subset; otherwise everything unbilled.
    final source =
        _splitMode
            ? _unbilledItems.where(
              (i) => _selectedIds.contains(i.orderDetailId),
            )
            : _unbilledItems;

    return source
        .map((i) {
          final qty = (i.productQty != null && i.productQty! > 0)
              ? i.productQty!
              : 1;
          double price = (i.itemPrice ?? 0).toDouble();
          if (price <= 0.004 && (i.totPrice ?? 0) > 0.004) {
            price = i.totPrice!.toDouble() / qty;
          }
          if (price <= 0.004 && widget.cartItems.isNotEmpty) {
            final matchingLocal = widget.cartItems.where(
              (c) =>
                  (i.productId != null &&
                      i.productId!.isNotEmpty &&
                      c.id == i.productId) ||
                  c.name.trim().toLowerCase() ==
                      (i.productName ?? '').trim().toLowerCase(),
            ).firstOrNull;
            if (matchingLocal != null && matchingLocal.price > 0.004) {
              price = matchingLocal.price;
            }
          }
          return CartItem(
            id: i.productId ?? i.orderDetailId ?? '',
            name: i.productName ?? 'Item',
            price: price,
            quantity: qty,
            tableId: widget.tableId ?? '',
            tableName: tableName,
            specialNotes: i.instruction,
            sizeName: i.sizeName,
            orderDetailId: i.orderDetailId,
            parentOrderDetailId: i.parentOrderDetailId,
            lineType:
                (i.lineType != null && i.lineType!.trim().isNotEmpty)
                    ? i.lineType!.trim()
                    : 'Item',
            orderStatusId: i.orderStatusId,
          );
        })
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isTablet = size.width >= 600;

    return Consumer2<BillingProvider, TaxProvider>(
      builder: (context, billingProvider, taxProvider, child) {
        final effectiveCartItems = _effectiveCartItems(context);
        final mergedCartItems = mergeCartItems(effectiveCartItems);
        final subtotal = billingProvider.calculateSubtotal(
          effectiveCartItems,
        );
        final billDiscAmt = subtotal * (_billDiscountPercent / 100.0);
        final splDiscAmt = subtotal * (_specialDiscountPercent / 100.0);
        final totalDiscount = (billDiscAmt + splDiscAmt).clamp(0.0, subtotal);
        final taxableSubtotal =
            (subtotal - totalDiscount).clamp(0.0, subtotal).toDouble();
        // Live rate, same source the cart footer uses. Must not be hardcoded
        // — see BillingProvider.calculateGST. Spec 6.G: Tax applies on amount after discounts.
        final gstPercentage = taxProvider.totalGstPercentage;

        // No rates loaded means we cannot price this bill. Showing the
        // subtotal as the total would quote the customer an untaxed figure
        // and then charge them the taxed one — the server applies the rate
        // regardless of what this screen managed to fetch.
        final taxUnavailable = !taxProvider.hasTaxData;
        final gstAmount = billingProvider.calculateGST(
          taxableSubtotal,
          gstPercentage,
        );
        final total = billingProvider.calculateTotal(
          taxableSubtotal,
          gstAmount,
        );

        return Material(
          type: MaterialType.transparency,
          child: Stack(
            children: [
              // Fullscreen Minimal Backdrop Blur matching app style
              Positioned.fill(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 3.5, sigmaY: 3.5),
                  child: Container(color: Colors.black.withValues(alpha: 0.12)),
                ),
              ),

              // Main Frosted Glassmorphic Modal Card
              SafeArea(
                child: Center(
                  child: Container(
                    width: isTablet ? size.width * 0.72 : size.width * 0.90,
                    height: isTablet ? size.height * 0.82 : size.height * 0.86,
                    constraints: BoxConstraints(
                      maxWidth: isTablet ? 640 : 460,
                      maxHeight: isTablet ? 760 : 660,
                    ),
                    margin: EdgeInsets.symmetric(
                      horizontal: isTablet ? 24 : 12,
                      vertical: isTablet ? 20 : 12,
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.65),
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.85),
                              width: 1.5,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.10),
                                blurRadius: 24,
                                offset: const Offset(0, 8),
                              ),
                            ],
                          ),
                          child: Form(
                            key: _formKey,
                            child: Column(
                              children: [
                                // Glass Header Bar with Order Badge
                                _buildHeader(context),

                                // Scrollable Preview Content
                                Expanded(
                                  child: SingleChildScrollView(
                                    padding: const EdgeInsets.fromLTRB(
                                      14,
                                      12,
                                      14,
                                      12,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        // Short Order Summary (No repeated Order Number!)
                                        _buildShortOrderSummary(
                                          context,
                                          mergedCartItems,
                                        ),
                                        const SizedBox(height: 12),

                                        // Split Bill toggle — only offered
                                        // once the order is actually saved
                                        // server-side (real OrderDetailIds
                                        // to split are needed).
                                        if (_canSplit) ...[
                                          _buildSplitToggle(),
                                          const SizedBox(height: 12),
                                        ],
                                        if (_splitMode) ...[
                                          // Interactive Split Bill Item Picker (replaces static items list)
                                          SplitBillPicker(
                                            loading: _loadingSplitItems,
                                            items: _unbilledItems,
                                            selectedIds: _selectedIds,
                                            onToggle: _toggleItem,
                                            onSelectAll:
                                                () => setState(() {
                                                  _selectedIds =
                                                      _unbilledItems
                                                          .map(
                                                            (i) =>
                                                                i.orderDetailId ??
                                                                '',
                                                          )
                                                          .toSet();
                                                }),
                                            onSelectNone:
                                                () => setState(() {
                                                  _selectedIds = {};
                                                }),
                                          ),
                                          const SizedBox(height: 12),
                                        ] else ...[
                                          // Order Items List (shown in normal full-bill mode)
                                          _buildOrderItemsSection(
                                            mergedCartItems,
                                          ),
                                          const SizedBox(height: 12),
                                        ],

                                        // Discounts Section (Bill Discount % & Special Discount %)
                                        _buildDiscountSection(),
                                        const SizedBox(height: 12),

                                        // Bill Amount & Breakdown
                                        _buildBillBreakdownSection(
                                          subtotal: subtotal,
                                          billDiscountAmount: billDiscAmt,
                                          specialDiscountAmount: splDiscAmt,
                                          gstAmount: gstAmount,
                                          gstPercentage: gstPercentage,
                                          total: total,
                                          taxUnavailable: taxUnavailable,
                                          onRetryTax:
                                              () =>
                                                  taxProvider.refreshTaxData(),
                                        ),
                                        const SizedBox(height: 12),

                                        // Customer details and payment are
                                        // now taken on the next two screens
                                        // (Customer Info, then Payment) —
                                        // see _handleConfirmAndPrintBill —
                                        // not on this items-only step.
                                      ],
                                    ),
                                  ),
                                ),

                                // Confirm & Print Bill Action Button Bar
                                _buildActionBar(
                                  context,
                                  billingProvider,
                                  subtotal,
                                  gstAmount,
                                  total,
                                  taxUnavailable: taxUnavailable,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.35),
        border: Border(
          bottom: BorderSide(
            color: Colors.white.withValues(alpha: 0.60),
            width: 1,
          ),
        ),
      ),
      child: Row(
        children: [
          // Header Icon Container
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppColors.primary, AppColors.primaryDark],
              ),
              borderRadius: BorderRadius.circular(12),
              boxShadow: [
                BoxShadow(
                  color: AppColors.primary.withValues(alpha: 0.30),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: const Icon(
              Icons.request_quote_rounded,
              size: 20,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 12),

          // Title & Subtitle Badge Column
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Bill Summary',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(
                          color: AppColors.primary.withValues(alpha: 0.30),
                          width: 1,
                        ),
                      ),
                      child: Text(
                        _resolvedOrderNumber.isNotEmpty
                            ? '#${_resolvedOrderNumber.replaceFirst(RegExp(r'^#+'), '')}'
                            : (widget.orderNumber.isNotEmpty &&
                                    !widget.orderNumber.toUpperCase().contains('KT/') &&
                                    !widget.orderNumber.toLowerCase().contains('unknown')
                                ? '#${widget.orderNumber.replaceFirst(RegExp(r'^#+'), '')}'
                                : '#OD'),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Close IconButton
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 18),
            onPressed: () async {
              await HapticHelper.triggerFeedback();
              if (context.mounted) {
                Navigator.of(context).pop();
              }
            },
            style: IconButton.styleFrom(
              backgroundColor: Colors.black.withValues(alpha: 0.05),
              foregroundColor: AppColors.textSecondary,
              padding: const EdgeInsets.all(6),
              minimumSize: const Size(32, 32),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildShortOrderSummary(
    BuildContext context,
    List<CartItem> cartItems,
  ) {
    final navProvider = context.read<NavigationProvider>();
    final tableName =
        widget.tableId != null
            ? (navProvider.selectedTableName ?? 'Table ${widget.tableId}')
            : (navProvider.selectedOrderType ?? 'Takeaway / Phone');

    final itemCount = cartItems.fold<int>(
      0,
      (sum, item) => sum + item.quantity,
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.70),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.90),
          width: 1,
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Icon(
                widget.tableId != null
                    ? Icons.table_restaurant_rounded
                    : Icons.shopping_bag_outlined,
                size: 16,
                color: AppColors.primary,
              ),
              const SizedBox(width: 6),
              Text(
                tableName,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0xFF64748B).withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '$itemCount ${itemCount == 1 ? 'Item' : 'Items'}',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSplitToggle() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: _splitMode
            ? AppColors.primary.withValues(alpha: 0.06)
            : Colors.white.withValues(alpha: 0.70),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: _splitMode
              ? AppColors.primary.withValues(alpha: 0.35)
              : Colors.white.withValues(alpha: 0.90),
          width: 1.2,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(
              Icons.call_split_rounded,
              size: 18,
              color: AppColors.primary,
            ),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Split Bill',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                    letterSpacing: -0.2,
                  ),
                ),
                Text(
                  'Bill items separately in multiple payments',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            value: _splitMode,
            activeTrackColor: AppColors.primary,
            activeThumbColor: Colors.white,
            onChanged: (value) async {
              await HapticHelper.triggerFeedback();
              await _toggleSplitMode(value);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildOrderItemsSection(List<CartItem> cartItems) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.70),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.90),
          width: 1,
        ),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Order Items',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 10),

          // Structured Column Header Row
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
            decoration: const BoxDecoration(
              border: Border(
                bottom: BorderSide(color: Color(0xFFCBD5E1), width: 0.8),
              ),
            ),
            child: const Row(
              children: [
                Expanded(
                  child: Text(
                    'ITEM',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textSecondary,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
                SizedBox(width: 8),
                SizedBox(
                  width: 52,
                  child: Center(
                    child: Text(
                      'QTY',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondary,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ),
                ),
                SizedBox(width: 8),
                SizedBox(
                  width: 95,
                  child: Text(
                    'AMOUNT',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textSecondary,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),

          // Order Items Table List
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: cartItems.length,
            separatorBuilder:
                (context, index) => const Divider(
                  height: 10,
                  thickness: 0.5,
                  color: Color(0xFFE2E8F0),
                ),
            itemBuilder: (context, index) {
              return _OrderItemRowTile(item: cartItems[index]);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildDiscountSection() {
    final hasDiscount =
        _billDiscountPercent > 0 || _specialDiscountPercent > 0;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.70),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color:
              hasDiscount
                  ? AppColors.primary.withValues(alpha: 0.35)
                  : Colors.white.withValues(alpha: 0.90),
          width: 1,
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () {
              HapticHelper.triggerFeedback();
              setState(() => _showDiscountSection = !_showDiscountSection);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(
                    Icons.local_offer_outlined,
                    size: 16,
                    color: hasDiscount ? AppColors.primary : AppColors.textSecondary,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Discounts',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  if (hasDiscount)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${(_billDiscountPercent + _specialDiscountPercent).clamp(0, 100)}% off',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                        ),
                      ),
                    ),
                  const SizedBox(width: 4),
                  Icon(
                    _showDiscountSection
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 20,
                    color: AppColors.textSecondary,
                  ),
                ],
              ),
            ),
          ),
          if (_showDiscountSection) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _billDiscountController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: 'Bill Disc %',
                      hintText: '0',
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: 0.8),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                    validator: (value) {
                      final raw = value?.trim() ?? '';
                      if (raw.isEmpty) return null;
                      final n = int.tryParse(raw);
                      if (n == null || n < 0 || n > 100) {
                        return '0–100%';
                      }
                      return null;
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _specialDiscountController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: 'Special Disc %',
                      hintText: '0',
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: 0.8),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                    validator: (value) {
                      final raw = value?.trim() ?? '';
                      if (raw.isEmpty) return null;
                      final n = int.tryParse(raw);
                      if (n == null || n < 0 || n > 100) {
                        return '0–100%';
                      }
                      return null;
                    },
                  ),
                ),
              ],
            ),
            if (_specialDiscountPercent > 0) ...[
              const SizedBox(height: 8),
              TextFormField(
                controller: _specialReasonController,
                decoration: InputDecoration(
                  labelText: 'Special Discount Reason *',
                  hintText: 'Required when Special Disc > 0',
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.8),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                validator: (value) {
                  if (_specialDiscountPercent > 0 &&
                      (value == null || value.trim().isEmpty)) {
                    return 'Reason is required for special discount';
                  }
                  return null;
                },
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildBillBreakdownSection({
    required double subtotal,
    double billDiscountAmount = 0,
    double specialDiscountAmount = 0,
    required double gstAmount,
    required double gstPercentage,
    required double total,
    bool taxUnavailable = false,
    VoidCallback? onRetryTax,
  }) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.70),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.90),
          width: 1,
        ),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Bill Breakdown',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          _buildBreakdownRow(label: AppStrings.subtotal, amount: subtotal),
          if (billDiscountAmount > 0.004) ...[
            const SizedBox(height: 4),
            _buildBreakdownRow(
              label: 'Bill Discount ($_billDiscountPercent%)',
              amount: -billDiscountAmount,
            ),
          ],
          if (specialDiscountAmount > 0.004) ...[
            const SizedBox(height: 4),
            _buildBreakdownRow(
              label: 'Special Discount ($_specialDiscountPercent%)',
              amount: -specialDiscountAmount,
            ),
          ],
          const SizedBox(height: 4),
          if (taxUnavailable)
            Row(
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  size: 14,
                  color: Color(0xFFB45309),
                ),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text(
                    'Tax rates unavailable — total cannot be calculated',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFB45309),
                    ),
                  ),
                ),
                if (onRetryTax != null)
                  TextButton(
                    onPressed: onRetryTax,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: const Text('Retry', style: TextStyle(fontSize: 12)),
                  ),
              ],
            )
          else
            _buildBreakdownRow(
              label: AppStrings.billing.gstWithRate(gstPercentage),
              amount: gstAmount,
            ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: Divider(height: 1, thickness: 0.8, color: Color(0xFFCBD5E1)),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Total Amount',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              Text(
                total.toCurrency(),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBreakdownRow({required String label, required double amount}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
        ),
        Text(
          amount.toCurrency(),
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
        ),
      ],
    );
  }

  Widget _buildActionBar(
    BuildContext context,
    BillingProvider billingProvider,
    double subtotal,
    double gstAmount,
    double total, {
    /// Blocks billing when no tax rates could be loaded — see the breakdown
    /// section: quoting an untaxed total the server will not honour is worse
    /// than refusing to quote one.
    bool taxUnavailable = false,
  }) {
    final isDayClosed =
        DayEndProvider.maybeOf(context, listen: true)?.isDayClosed ?? false;

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.35),
        border: Border(
          top: BorderSide(
            color: Colors.white.withValues(alpha: 0.60),
            width: 1,
          ),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isDayClosed) ...[
            const Text(
              DayEndProvider.dayClosedRefusalMessage,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.error,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
          ],
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed:
                  (isDayClosed ||
                          billingProvider.isGenerating ||
                          _loadingSplitItems ||
                          _nothingLeftToBill ||
                          (taxUnavailable && total <= 0) ||
                          (_splitMode && _selectedIds.isEmpty))
                      ? null
                      : () async {
                        await _handleConfirmAndPrintBill(
                          context,
                          billingProvider,
                          subtotal,
                          gstAmount,
                          total,
                        );
                      },
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                elevation: 3,
                shadowColor: AppColors.primary.withValues(alpha: 0.35),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child:
                  billingProvider.isGenerating
                      ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation(Colors.white),
                        ),
                      )
                      : Text(
                        _splitMode ? 'Print Split Bill' : 'Print Bill',
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.2,
                        ),
                      ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _handleConfirmAndPrintBill(
    BuildContext context,
    BillingProvider billingProvider,
    double subtotal,
    double gstAmount,
    double total,
  ) async {
    if (DayEndProvider.maybeOf(context)?.isDayClosed == true) {
      AppSnackBar.showError(context, DayEndProvider.dayClosedRefusalMessage);
      return;
    }

    if (!_formKey.currentState!.validate()) return;

    if (_splitMode && _selectedIds.isEmpty) {
      AppSnackBar.showWarning(
        context,
        'Select at least one item to bill.',
      );
      return;
    }

    await HapticHelper.triggerFeedback();
    if (!mounted) return;

    // How many items this split leaves behind — 0 for a normal, full-order
    // bill. Computed up front since we already know exactly which items
    // this request covers; no need to re-query the server after payment.
    final remainingUnbilledCount =
        _splitMode ? (_unbilledItems.length - _selectedIds.length) : 0;

    // Step 2: who is this bill for? Phone/Takeaway orders already collected
    // this at order creation (CustomerInfoDialog → NavigationProvider) —
    // asking again here would just re-prompt for what the cashier already
    // typed, and risks the two answers disagreeing. Only Dine-in (which
    // never asks up front) needs this step.
    if (!context.mounted) return;
    final navProvider = context.read<NavigationProvider>();
    final knownName = navProvider.customerName?.trim() ?? '';
    final knownPhone = navProvider.customerPhone?.trim() ?? '';
    CustomerInfoResult? customerInfo;
    if (knownPhone.isNotEmpty || knownName.isNotEmpty) {
      final nameParts = knownName.split(RegExp(r'\s+'));
      customerInfo = CustomerInfoResult(
        phone: knownPhone,
        firstName: nameParts.isNotEmpty ? nameParts.first : '',
        lastName: nameParts.length > 1 ? nameParts.skip(1).join(' ') : '',
      );
    } else {
      // Dine-in / walk-in: optional — Skip leaves every field blank,
      // matching the original "phone optional" behaviour.
      if (!context.mounted) return;
      customerInfo = await CustomerInfoStep.show(
        context,
        orderNumber: _effectiveOrderNumber,
      );
    }
    if (!mounted || customerInfo == null) return; // Closed dialog with (X)

    // Step 3: take payment now, or bill later.
    // If cashier tapped "Skip" in customer info, skip taking payment directly
    // and generate the unpaid / walk-in bill without opening TakePaymentStep.
    List<TenderLine> tenders = [];
    if (!customerInfo.skipPayment) {
      if (!context.mounted) return;
      final result = await Navigator.of(context).push<List<TenderLine>>(
        MaterialPageRoute(
          builder:
              (context) =>
                  TakePaymentStep(orderNumber: _effectiveOrderNumber, total: total),
        ),
      );
      if (!mounted || result == null) return; // back-swiped or cancelled
      tenders = result;
    }

    if (!context.mounted) return;
    try {
      final billBytes = await billingProvider.generateBill(
        cartItems: mergeCartItems(_effectiveCartItems(context)),
        orderNumber: _effectiveOrderNumber,
        subtotal: subtotal,
        gstAmount: gstAmount,
        total: total,
        orderId: widget.orderId,
        selectedOrderDetailIds: _selectedDishOrderDetailIdsForSplit(),
        customerPhoneOverride: customerInfo.phone,
        customerFirstNameOverride: customerInfo.firstName,
        customerLastNameOverride: customerInfo.lastName,
        customerIdOverride: customerInfo.customerId,
        paymentDetails: tenders.map((t) => t.toPaymentDetail()).toList(),
        discountPercBillHd: _billDiscountPercent,
        splDisPer: _specialDiscountPercent,
        splDisReason: _specialReasonController.text.trim(),
      );

      if (context.mounted) {
        // 1. Show Bill PDF Viewer Dialog (print preview popup)
        await showDialog(
          context: context,
          barrierDismissible: true,
          builder:
              (context) => BillPDFViewerDialog(
                pdfBytes: billBytes,
                orderNumber: _effectiveOrderNumber,
                fileName: 'Bill_$_effectiveOrderNumber.pdf',
              ),
        );

        // 2. Close the GenerateBillSummaryDialog modal
        if (context.mounted) {
          Navigator.of(context).pop();
        }

        // 3. Show the final "Bill Generated" / Payment status screen.
        // Accurately distinguish fully paid, partially paid, and unpaid/bill later.
        if (context.mounted) {
          final tableProvider = context.read<TableProvider>();
          final matchedTable = widget.tableId != null
              ? tableProvider.tables
                  .where((t) => GuidHelper.areEqual(t.id, widget.tableId))
                  .firstOrNull
              : null;

          final stagedPaidAmount = tenders.fold<double>(
            0.0,
            (sum, t) => sum + t.amount,
          );
          final stagedSettledAmount = tenders.fold<double>(
            0.0,
            (sum, t) => sum + t.settledBillAmount,
          );
          final stagedRoundOffAmount = tenders.fold<double>(
            0.0,
            (sum, t) => sum + t.roundOffAmount,
          );
          final isFullyPaidAtCheckout =
              CurrencyConstants.isAmountSettled(
                total: total,
                paid: stagedSettledAmount,
              );

          await showDialog(
            context: context,
            barrierDismissible: false,
            builder:
                (context) => BillSuccessDialog(
                  orderNumber: _effectiveOrderNumber,
                  total: total,
                  customerPhone: billingProvider.customerPhone,
                  billBytes: billBytes,
                  onBillGenerated: widget.onBillGenerated,
                  tableId: widget.tableId,
                  tableName: matchedTable?.name,
                  orderId: widget.orderId,
                  remainingUnbilledCount: remainingUnbilledCount,
                  paidAtCheckout: isFullyPaidAtCheckout,
                  paidAmount: stagedPaidAmount,
                  roundOffAmount: stagedRoundOffAmount,
                  billId: billingProvider.getBillIdForOrder(widget.orderId) ??
                      billingProvider.billId,
                  billNumber:
                      billingProvider.getBillNumberForOrder(widget.orderId) ??
                          billingProvider.billNumber,
                ),
          );
        }
      }
    } catch (e) {
      if (context.mounted) {
        DayEndProvider.maybeOf(
          context,
        )?.markDayClosedFromRefusal(billingProvider.errorMessage);
        AppSnackBar.showError(
          context,
          billingProvider.errorMessage ?? 'Error generating bill: $e',
        );
      }
    }
  }
}

class _OrderItemRowTile extends StatefulWidget {
  final CartItem item;

  const _OrderItemRowTile({required this.item});

  @override
  State<_OrderItemRowTile> createState() => _OrderItemRowTileState();
}

class _OrderItemRowTileState extends State<_OrderItemRowTile> {
  bool _isExpanded = false;

  @override
  Widget build(BuildContext context) {
    final itemTotal = widget.item.price * widget.item.quantity;

    final isAddOn = widget.item.isAddOnLine;
    final displayName =
        isAddOn && !widget.item.name.trim().startsWith('+')
            ? '+ ${widget.item.name}'
            : widget.item.name;

    return InkWell(
      onTap: () {
        HapticHelper.triggerFeedback();
        setState(() {
          _isExpanded = !_isExpanded;
        });
      },
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: EdgeInsets.fromLTRB(isAddOn ? 14 : 2, 5, 2, 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Food Name Column (Flexible width, expandable on tap)
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          displayName,
                          style: TextStyle(
                            fontSize: isAddOn ? 11.5 : 12.5,
                            fontWeight:
                                isAddOn ? FontWeight.w500 : FontWeight.w600,
                            color:
                                isAddOn
                                    ? AppColors.textSecondary
                                    : AppColors.textPrimary,
                            height: 1.25,
                          ),
                          maxLines: _isExpanded ? null : 1,
                          overflow:
                              _isExpanded
                                  ? TextOverflow.visible
                                  : TextOverflow.ellipsis,
                        ),
                      ),
                      if (!_isExpanded && widget.item.name.length > 18)
                        Padding(
                          padding: const EdgeInsets.only(left: 4, top: 1),
                          child: Icon(
                            Icons.unfold_more_rounded,
                            size: 14,
                            color: AppColors.primary.withValues(alpha: 0.7),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),

            // Quantity Column (Fixed 52px width, centered numeric badge under QTY header)
            SizedBox(
              width: 52,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2.5,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${widget.item.quantity}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),

            // Amount Column (Fixed 95px width, right aligned to match header exactly)
            SizedBox(
              width: 95,
              child: Text(
                itemTotal.toCurrency(),
                textAlign: TextAlign.right,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
