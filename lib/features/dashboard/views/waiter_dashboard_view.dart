import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:provider/provider.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/features/billing/providers/billing_provider.dart';
import 'package:restaurant_pos_system/features/billing/providers/tax_provider.dart';
import 'package:restaurant_pos_system/data/models/restaurant_table.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/data/remote/api_service.dart';
import 'package:restaurant_pos_system/features/order_taking/providers/animated_cart_provider.dart';
import 'package:restaurant_pos_system/core/utils/guid_helper.dart';
import 'package:restaurant_pos_system/core/utils/haptic_helper.dart';
import '../widgets/hamburger_drawer.dart';
import '../widgets/location_header.dart';
import 'package:restaurant_pos_system/shared/widgets/layout/premium_refresh_indicator.dart';
import 'package:restaurant_pos_system/shared/widgets/overlays/hourglass_loading_overlay.dart';
import 'package:restaurant_pos_system/core/utils/snackbar_helper.dart';
import '../providers/dashboard_provider.dart';
import '../providers/navigation_provider.dart';
import '../providers/table_provider.dart';
import 'package:restaurant_pos_system/features/menu/providers/menu_provider.dart';
import '../widgets/dashboard_header.dart';
import '../widgets/dashboard_states.dart';
import '../widgets/add_party_dialog.dart';
import '../widgets/table_grid.dart';
import '../widgets/multi_order_management_dialog.dart';
import 'package:restaurant_pos_system/data/models/order_channel_types_model.dart';
import '../widgets/order_type_selector_dialog.dart';
import 'package:restaurant_pos_system/features/payment/views/payment_view.dart';
import '../widgets/customer_details_dialog.dart';
import '../widgets/dialogs/customer_info_dialog.dart';
import 'package:restaurant_pos_system/features/day_end/providers/day_end_provider.dart';
import 'package:restaurant_pos_system/features/day_end/views/day_end_view.dart';

class WaiterDashboardView extends StatefulWidget {
  final Function(String tableId, String tableName)? onTableSelected;
  const WaiterDashboardView({super.key, this.onTableSelected});

  @override
  State<WaiterDashboardView> createState() => _WaiterDashboardViewState();
}

class _WaiterDashboardViewState extends State<WaiterDashboardView>
    with WidgetsBindingObserver {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  String? _navigatingTableName;
  bool _isLocationHeaderVisible = true;
  TableProvider? _tableProvider;
  NavigationProvider? _navProvider;
  int _lastObservedNavIndex = 0;

  bool get _isTableNavigationInProgress => _navigatingTableName != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // CRITICAL: Delay initialization to ensure provider is ready
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final dashboardProvider = context.read<DashboardProvider>();
      dashboardProvider.loadLocationsFromHive();
      final tableProvider = context.read<TableProvider>();
      _tableProvider = tableProvider;
      _navProvider = context.read<NavigationProvider>();
      _lastObservedNavIndex = _navProvider?.currentIndex ?? 0;
      _navProvider?.removeListener(_handleNavigationChange);
      _navProvider?.addListener(_handleNavigationChange);
      tableProvider.setSelectedLocation(dashboardProvider.selectedLocation);
      tableProvider.initializeTables();
      tableProvider.loadOrderChannelTypes();
      context.read<TaxProvider>().initializeTaxData();
      try {
        Provider.of<BillingProvider>(context, listen: false).loadPaymentModes();
      } catch (_) {}
      DayEndProvider.maybeOf(context)?.loadDaySummary(silent: true);
    });
  }

  void _handleNavigationChange() {
    final nav = _navProvider;
    final tp = _tableProvider;
    if (nav == null || tp == null || !mounted) return;
    final current = nav.currentIndex;
    if (current == _lastObservedNavIndex) return;
    _lastObservedNavIndex = current;
    if (current == 0) {
      tp.refreshTables(silent: true);
      tp.startPolling();
      DayEndProvider.maybeOf(context)?.loadDaySummary(silent: true);
    } else {
      tp.stopPolling();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final tp = _tableProvider;
    if (tp == null) return;
    switch (state) {
      case AppLifecycleState.resumed:
        if ((_navProvider?.currentIndex ?? 0) == 0) {
          tp.refreshTables(silent: true);
          tp.startPolling();
          DayEndProvider.maybeOf(context)?.loadDaySummary(silent: true);
        }
        break;
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        tp.stopPolling();
        break;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _navProvider?.removeListener(_handleNavigationChange);
    _tableProvider?.stopPolling();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
      ),
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: Colors.grey[50],
        drawerScrimColor: Colors.black.withValues(alpha: 0.12),
        drawerEnableOpenDragGesture: !_isTableNavigationInProgress,
        drawer: Consumer<DashboardProvider>(
          builder: (context, dashboardProvider, child) {
            return HamburgerDrawer(
              selectedLocation: dashboardProvider.selectedLocation,
              selectedStatusFilter: dashboardProvider.selectedStatusFilter,
              // These callbacks must not pop. Every tile in HamburgerDrawer
              // already closes the drawer itself before invoking its callback,
              // so popping again here popped the route underneath instead.
              // MainNavigation is reached with pushReplacementNamed /
              // pushNamedAndRemoveUntil, making it the only route on the
              // stack — so that second pop emptied the navigator and left a
              // black screen.
              onLocationChanged: (location) {
                if (dashboardProvider.selectedLocation != location) {
                  dashboardProvider.changeLocation(location);
                  final matchedLoc = dashboardProvider.locations
                      .where((l) => l.name == location)
                      .firstOrNull;
                  final outletId = matchedLoc?.id ?? HiveService.getOutletId();
                  if (outletId != null && outletId > 0) {
                    final tableProvider = context.read<TableProvider>();
                    tableProvider.switchLocation(
                      location: location,
                      outletId: outletId,
                    );

                    context.read<MenuProvider>().loadMenuData(
                          outletId: outletId,
                          forceRefresh: true,
                        );
                  }
                  _showSnackBar('Showing: $location', Colors.blue);
                }
              },
              onStatusFilterChanged: (statusFilter) {
                dashboardProvider.changeStatusFilter(statusFilter);
                // Removed green SnackBar per request: previously showed filtered-by message in green
              },
            );
          },
        ),
        // CRITICAL FIX: Use Consumer to listen for changes
        body: Consumer<TableProvider>(
          builder: (context, tableProvider, child) {
            if (kDebugMode) {
              debugPrint(
                '[UI] Building with ${tableProvider.tables.length} tables',
              );
              debugPrint('[UI] Loading: ${tableProvider.isLoading}');
              debugPrint('[UI] Error: ${tableProvider.error}');
            }

            final bool isInitialEmptyLoad =
                !tableProvider.hasCompletedInitialFetch &&
                tableProvider.tables.isEmpty;

            if (isInitialEmptyLoad) {
              return const DashboardLoadingState();
            }

            if (tableProvider.error != null && tableProvider.tables.isEmpty) {
              return DashboardErrorState(tableProvider: tableProvider);
            }

            // Use Consumer for DashboardProvider too
            return Consumer<DashboardProvider>(
              builder: (context, dashboardProvider, child) {
                final tables = tableProvider.getTablesForLocation(
                  dashboardProvider.selectedLocation,
                  dashboardProvider.selectedStatusFilter,
                );

                if (kDebugMode) {
                  debugPrint('[UI] Filtered tables: ${tables.length}');
                }

                return Stack(
                  children: [
                    Container(
                      color: Colors.grey[50],
                      child: Column(
                        children: [
                          DashboardHeader(
                            onMenuPressed:
                                () => _scaffoldKey.currentState?.openDrawer(),
                            onAddOrderPressed: _handleAddOrderPressed,
                            onSearchOrderPressed: _showRunningOrderSearchDialog,
                          ),
                          // Collapsible LocationHeader on scroll
                          ClipRect(
                            child: AnimatedSize(
                              duration: const Duration(milliseconds: 250),
                              curve: Curves.easeInOutCubic,
                              child: (_isLocationHeaderVisible ||
                                      tables.isEmpty ||
                                      tableProvider.isLoading)
                                  ? LocationHeader(
                                      selectedLocation:
                                          dashboardProvider.selectedLocation,
                                      locations: dashboardProvider.locations,
                                      tables: tables,
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ),
                          if (tableProvider.channelTypes.length > 1)
                            _buildChannelTabsBar(context, tableProvider),
                          if (DayEndProvider.maybeOf(
                                context,
                                listen: true,
                              )?.isDayClosed ==
                              true)
                            _buildDayClosedBanner(context),
                          // Pull-to-refresh for tables area with scroll listener
                          Expanded(
                            child: NotificationListener<ScrollNotification>(
                              onNotification: (notification) {
                                if (notification is UserScrollNotification) {
                                  if (notification.direction ==
                                      ScrollDirection.reverse) {
                                    // User scrolling down: hide header if scrolled past 20px
                                    if (_isLocationHeaderVisible &&
                                        notification.metrics.pixels > 20) {
                                      setState(() {
                                        _isLocationHeaderVisible = false;
                                      });
                                    }
                                  } else if (notification.direction ==
                                      ScrollDirection.forward) {
                                    // User scrolling up: restore header
                                    if (!_isLocationHeaderVisible) {
                                      setState(() {
                                        _isLocationHeaderVisible = true;
                                      });
                                    }
                                  }
                                } else if (notification
                                    is ScrollUpdateNotification) {
                                  // Near top of list, ensure header is visible
                                  if (notification.metrics.pixels <= 10 &&
                                      !_isLocationHeaderVisible) {
                                    setState(() {
                                      _isLocationHeaderVisible = true;
                                    });
                                  }
                                }
                                return false;
                              },
                              child: PremiumRefreshIndicator(
                                onRefresh: () async {
                                  try {
                                    // Await real backend API refresh across all tables
                                    await context
                                        .read<TableProvider>()
                                        .refreshTables(isPullToRefresh: true);
                                  } catch (e) {
                                    if (kDebugMode) {
                                      debugPrint('Refresh error: $e');
                                    }
                                    _showSnackBar(
                                      'Failed to refresh tables: $e',
                                      Colors.red,
                                    );
                                  }
                                },
                                // The TableGrid likely uses a scrollable (GridView). For empty state,
                                // provide a scrollable ListView so pull-to-refresh still works.
                                child:
                                    tableProvider.isLoading
                                        ? const TableGridSkeleton()
                                        : tables.isEmpty
                                            ? LayoutBuilder(
                                          builder: (context, constraints) {
                                            return ListView(
                                              physics:
                                                  const AlwaysScrollableScrollPhysics(),
                                              children: [
                                                Container(
                                                  constraints: BoxConstraints(
                                                    minHeight:
                                                        constraints.maxHeight,
                                                  ),
                                                  child: DashboardEmptyState(
                                                    selectedLocation:
                                                        dashboardProvider
                                                                .selectedLocation
                                                                .isEmpty
                                                            ? 'All Tables'
                                                            : dashboardProvider
                                                                .selectedLocation,
                                                    channelDisplayName:
                                                        tableProvider
                                                            .selectedChannelDisplayName,
                                                    isTableChannel:
                                                        tableProvider
                                                            .isSelectedChannelTable,
                                                    onChangeLocation:
                                                        () =>
                                                            _scaffoldKey
                                                                .currentState
                                                                ?.openDrawer(),
                                                  ),
                                                ),
                                              ],
                                            );
                                          },
                                        )
                                        : TableGrid(
                                          tables: tables,
                                          onTableTap:
                                              (table) => _handleTableClick(
                                                table,
                                                tableProvider,
                                                dashboardProvider,
                                              ),
                                          onTableLongPress:
                                              (table) =>
                                                  _handleTableLongPress(table),
                                          onAddParty:
                                              (table) => _handleAddParty(
                                                table,
                                                tableProvider,
                                              ),
                                        ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_isTableNavigationInProgress)
                      HourglassLoadingOverlay(
                        message: 'Opening $_navigatingTableName...',
                      ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildChannelTabsBar(
    BuildContext context,
    TableProvider tableProvider,
  ) {
    final channels = tableProvider.channelTypes;
    final selectedLower =
        tableProvider.selectedChannelType.trim().toLowerCase();

    return Container(
      width: double.infinity,
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: channels.map((channel) {
            final typeValue = (channel.orderChannelType ?? '').trim();
            final label =
                (channel.typeName != null && channel.typeName!.trim().isNotEmpty)
                    ? channel.typeName!.trim()
                    : typeValue;
            final isSelected = typeValue.toLowerCase() == selectedLower;

            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () {
                    HapticHelper.triggerFeedback();
                    tableProvider.selectChannelType(typeValue);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color:
                          isSelected
                              ? const Color(0xFF0F172A)
                              : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color:
                            isSelected
                                ? const Color(0xFF0F172A)
                                : const Color(0xFFE2E8F0),
                      ),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color:
                            isSelected
                                ? Colors.white
                                : const Color(0xFF475569),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  Future<void> _showRunningOrderSearchDialog() async {
    final outletId = HiveService.getOutletId();
    if (outletId == null || outletId <= 0) {
      _showSnackBar('No outlet selected.', Colors.red);
      return;
    }

    final controller = TextEditingController();
    Map<String, dynamic>? foundOrder;
    String? statusMsg;
    bool searching = false;

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> runSearch() async {
              final q = controller.text.trim();
              if (q.isEmpty) return;
              setDialogState(() {
                searching = true;
                statusMsg = null;
                foundOrder = null;
              });
              final res = await ApiService.getRunningTableSearch(
                searchString: q,
                outletId: outletId,
              );
              if (!ctx.mounted) return;
              final data = res?['data'];
              final dataMap =
                  data is Map<String, dynamic>
                      ? data
                      : (data is Map ? Map<String, dynamic>.from(data) : null);
              final foundId = (dataMap?['orderId'] ?? '').toString().trim();
              setDialogState(() {
                searching = false;
                if (dataMap != null &&
                    foundId.isNotEmpty &&
                    !GuidHelper.isNullOrEmpty(foundId)) {
                  foundOrder = dataMap;
                } else {
                  statusMsg = 'No running order found for "$q".';
                }
              });
            }

            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              title: const Text('Find Running Order'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: controller,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => runSearch(),
                    decoration: InputDecoration(
                      labelText: 'Guest name or token',
                      hintText: 'Exact label (orderIdentifier)',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      suffixIcon: IconButton(
                        icon:
                            searching
                                ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                                : const Icon(Icons.search_rounded),
                        onPressed: searching ? null : runSearch,
                      ),
                    ),
                  ),
                  if (statusMsg != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      statusMsg!,
                      style: const TextStyle(color: AppColors.textSecondary),
                    ),
                  ],
                  if (foundOrder != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${foundOrder!['channelName'] ?? 'Channel'} (${foundOrder!['channelType'] ?? ''})',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Label: ${foundOrder!['orderIdentifier'] ?? ''} · Guest: ${foundOrder!['customerName'] ?? ''}',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                          if ((foundOrder!['waiterName'] ?? '')
                              .toString()
                              .trim()
                              .isNotEmpty)
                            Text(
                              'Server: ${foundOrder!['waiterName']}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text('Close'),
                ),
                if (foundOrder != null)
                  ElevatedButton(
                    onPressed: () async {
                      final data = foundOrder!;
                      Navigator.of(dialogCtx).pop();
                      final orderId = (data['orderId'] ?? '').toString();
                      final channelId =
                          (data['orderChannelId'] ?? '').toString();
                      final channelName =
                          (data['channelName'] ?? 'Order').toString();
                      if (orderId.isEmpty || channelId.isEmpty) return;
                      final tp = context.read<TableProvider>();
                      final dash = context.read<DashboardProvider>();
                      final cart = context.read<AnimatedCartProvider>();
                      final nav = context.read<NavigationProvider>();
                      final items = await tp.loadCartStateForOrder(orderId);
                      if (!mounted) return;
                      tp.setCurrentOrder(orderId);
                      cart.importFromOrderCart(
                        items,
                        orderId: orderId,
                        tableId: channelId,
                        tableName: channelName,
                        clearExisting: true,
                      );
                      nav.selectTable(
                        channelId,
                        channelName,
                        dash.selectedLocation,
                      );
                    },
                    child: const Text('Open Order'),
                  ),
              ],
            );
          },
        );
      },
    );
    controller.dispose();
  }

  bool _guardDayOpenForNewOrder() {
    if (DayEndProvider.maybeOf(context)?.isDayClosed == true) {
      _showSnackBar(DayEndProvider.dayClosedRefusalMessage, Colors.red);
      return false;
    }
    return true;
  }

  Widget _buildDayClosedBanner(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: const Color(0xFFF59E0B).withValues(alpha: 0.45),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.lock_clock_rounded,
            size: 18,
            color: Color(0xFFB45309),
          ),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Day closed — new orders, kitchen lines, and bills are disabled (open bills can still be paid).',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFF92400E),
              ),
            ),
          ),
          TextButton(
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const DayEndView()),
              );
            },
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: const Text(
              'Day-End',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  /// Handle Add Order button press - NEW METHOD
  void _handleAddOrderPressed() {
    if (!_guardDayOpenForNewOrder()) return;
    final channelTypes = context.read<TableProvider>().channelTypes;
    showDialog(
      context: context,
      barrierColor: Colors.transparent,
      builder:
          (context) => OrderTypeSelectorDialog(
            channelTypes: channelTypes,
            onOrderTypeSelected: _handleOrderTypeSelected,
            onChannelSelected: _handleDynamicChannelSelected,
          ),
    );
  }

  void _handleDynamicChannelSelected(OrderChannelTypeData channel) {
    final type = channel.orderChannelType?.trim();
    if (type == null || type.isEmpty) return;
    showDialog(
      context: context,
      barrierColor: Colors.transparent,
      builder:
          (context) => CustomerInfoDialog(
            orderChannelType: type,
            onBack: () {
              Navigator.pop(context);
              _handleAddOrderPressed();
            },
            onSuccess: () {
              if (mounted) {
                context.read<TableProvider>().refreshTables(silent: true);
              }
            },
          ),
    );
  }

  /// Handle order type selection - UPDATED METHOD
  void _handleOrderTypeSelected(OrderType orderType) {
    if (orderType == OrderType.dineIn) {
      // Switch to Table channel tab if another channel tab was active
      final tableProvider = context.read<TableProvider>();
      if (!tableProvider.isSelectedChannelTable) {
        tableProvider.selectChannelType('Table');
      }
      _showSnackBar('Select a table for dine-in order', Colors.blue);
    } else if (orderType == OrderType.phoneOrder ||
        orderType == OrderType.takeaway) {
      // Use new CustomerInfoDialog for Phone and Takeaway orders
      showDialog(
        context: context,
        barrierColor: Colors.transparent,
        builder:
            (context) => CustomerInfoDialog(
              orderChannelType: orderType.channelType,
              onBack: () {
                Navigator.pop(context);
                _handleAddOrderPressed();
              },
              onSuccess: () {},
            ),
      );
    } else {
      // For other order types, use existing flow
      showDialog(
        context: context,
        builder:
            (context) => CustomerDetailsDialog(
              orderType: orderType,
              onConfirm:
                  (name, phone) =>
                      _handleCustomerDetailsConfirm(orderType, name, phone),
            ),
      );
    }
  }

  /// Handle customer details confirmation - FIXED METHOD
  void _handleCustomerDetailsConfirm(
    OrderType orderType,
    String customerName,
    String phoneNumber,
  ) {
    try {
      // CRITICAL FIX: Clear all cart session data to prevent table order contamination
      context.read<AnimatedCartProvider>().clearAllSessionData();

      // Store the order type and customer details
      context.read<DashboardProvider>().setOrderType(orderType);
      context.read<DashboardProvider>().setCustomerDetails(
        customerName,
        phoneNumber,
      );

      // Navigate to menu with the order details
      context.read<NavigationProvider>().selectOrderTypeAndNavigate(
        orderType.channelType,
        customerName,
        phoneNumber,
      );

      // Removed green SnackBar per request: creation success previously shown in green
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error handling customer details: $e');
      }
      _showSnackBar('Error creating order', Colors.red);
    }
  }

  /// Complete table click handler with API integration
  Future<void> _handleTableClick(
    RestaurantTable table,
    TableProvider tableProvider,
    DashboardProvider dashboardProvider,
  ) async {
    if (_isTableNavigationInProgress) {
      return;
    }

    await HapticHelper.triggerFeedback();
    if (!mounted) return;
    if (kDebugMode) {
      debugPrint(
        '[Dashboard] Table ${table.name} clicked - Status: ${table.status}, Orders: ${table.orderCount}',
      );
    }

    // 1. If table has multiple orders, open multi-order management popup directly
    if (table.orderCount > 1) {
      await showDialog(
        context: context,
        barrierDismissible: true,
        barrierColor: Colors.black.withValues(alpha: 0.15),
        builder: (context) => MultiOrderManagementDialog(table: table),
      );
      if (mounted) {
        tableProvider.refreshTables();
      }
      return;
    }

    // 2. Check if table has a single billed order
    ActiveOrder? billedOrder;
    if (table.hasActiveOrders) {
      for (final order in table.activeOrders) {
        if (order.isBilled) {
          billedOrder = order;
          break;
        }
      }
    }

    if (billedOrder != null ||
        (!table.hasActiveOrders &&
            (table.status == TableStatus.billGenerated ||
                table.billGenerated))) {
      final targetOrderId =
          billedOrder?.orderId ??
          (table.hasActiveOrders ? table.activeOrders.last.orderId : null);
      final orderNumber =
          billedOrder?.generatedOrderNo ??
          (table.hasActiveOrders
              ? table.activeOrders.last.generatedOrderNo
              : null);

      // "Billed" does not mean "fully billed". SP_CreateBill flags the whole
      // OrderHead as billed even for a split that covered only some lines, so
      // jumping straight to payment here left the remaining items unbillable —
      // there was no way back into the order. Ask the server what is actually
      // still unbilled and, if anything is, open the order instead so the rest
      // can be billed.
      if (targetOrderId != null) {
        final unbilledCount = await ApiService.countUnbilledOrderLines(
          orderId: targetOrderId,
        );
        if (!mounted) return;
        if (unbilledCount != null && unbilledCount > 0) {
          if (kDebugMode) {
            debugPrint(
              '[Dashboard] Table ${table.name} is flagged billed but has '
              '$unbilledCount unbilled line(s) - opening the order',
            );
          }
          await _openOrderForTable(table, tableProvider);
          return;
        }
      }

      final storedBillId =
          targetOrderId != null ? tableProvider.getBillId(targetOrderId) : null;
      if (!mounted) return;
      final navProvider = context.read<NavigationProvider>();

      await Navigator.push(
        context,
        MaterialPageRoute(
          builder:
              (context) => PaymentPage(
                orderId: targetOrderId,
                orderNumber: orderNumber,
                tableId: table.id,
                billId: storedBillId,
                billNumber: targetOrderId != null
                    ? context.read<BillingProvider>().getBillNumberForOrder(targetOrderId)
                    : null,
                onPaymentCompleted: () {
                  tableProvider.refreshTables();
                  navProvider.clearTableSelection();
                },
              ),
        ),
      );
      if (mounted) {
        tableProvider.refreshTables();
      }
      return;
    }

    // 3. Single active order (unbilled) -> Load cart state from API so KOTs display in cart
    if (table.hasActiveOrders) {
      await _openOrderForTable(table, tableProvider);
      return;
    }

    // 4. Empty / Available slot
    if (!_guardDayOpenForNewOrder()) return;
    if (!tableProvider.isSelectedChannelTable) {
      await showDialog(
        context: context,
        barrierColor: Colors.transparent,
        builder:
            (context) => CustomerInfoDialog(
              orderChannelType: tableProvider.selectedChannelType,
              orderChannelId: table.id,
              onSuccess: () {
                if (mounted) {
                  tableProvider.refreshTables(silent: true);
                }
              },
            ),
      );
      return;
    }

    final party = await AddPartyDialog.show(
      context,
      tableName: table.name,
      capacity: table.capacity,
      seatedGuests: table.seatedGuests ?? 0,
    );
    if (party == null || !mounted) return;

    final navProvider = context.read<NavigationProvider>();
    final selectedLocation = dashboardProvider.selectedLocation;

    _setTableNavigationLoading(table.name);
    bool success = false;
    try {
      success = await tableProvider.createOrderForTable(
        table.id,
        table.name,
        adults: party.adults,
        children: party.children,
        customerName: party.customerName,
        waiterId: party.waiterId,
        custPhoneNo: party.customerPhone,
        customerIdUI: party.customerId,
      );
    } finally {
      _clearTableNavigationLoading();
    }
    if (!mounted) return;
    if (!success) {
      DayEndProvider.maybeOf(
        context,
      )?.markDayClosedFromRefusal(tableProvider.error);
      _showSnackBar(
        tableProvider.error ?? 'Failed to occupy ${table.name} on server',
        Colors.red,
      );
      return;
    }

    final newOrderId = tableProvider.currentOrderId;
    if (newOrderId != null && newOrderId.isNotEmpty) {
      final animatedCart = context.read<AnimatedCartProvider>();
      animatedCart.importFromOrderCart(
        [],
        orderId: newOrderId,
        tableId: table.id,
        tableName: table.name,
        clearExisting: true,
      );
    }

    navProvider.selectTable(table.id, table.name, selectedLocation);
  }

  /// Seats another group at a table that already has orders.
  ///
  /// Without this the only route to a second order was a long press, which is
  /// undiscoverable — and the grid only allows long press on Reserved or
  /// Occupied tables, so a billed table had no route at all. Tapping a table
  /// that already holds an order opens that order, so a second group's items
  /// would otherwise land on the first group's bill.
  Future<void> _handleAddParty(
    RestaurantTable table,
    TableProvider tableProvider,
  ) async {
    if (_isTableNavigationInProgress) return;
    if (!_guardDayOpenForNewOrder()) return;

    await HapticHelper.triggerFeedback();
    if (!mounted) return;

    final party = await AddPartyDialog.show(
      context,
      tableName: table.name,
      capacity: table.capacity,
      seatedGuests: table.seatedGuests ?? 0,
    );
    if (party == null || !mounted) return;

    _setTableNavigationLoading(table.name);
    bool created = false;
    try {
      created = await tableProvider.createOrderForTable(
        table.id,
        table.name,
        adults: party.adults,
        children: party.children,
        customerName: party.customerName,
        waiterId: party.waiterId,
        custPhoneNo: party.customerPhone,
        customerIdUI: party.customerId,
      );
    } finally {
      _clearTableNavigationLoading();
    }

    if (!mounted) return;
    if (!created) {
      DayEndProvider.maybeOf(
        context,
      )?.markDayClosedFromRefusal(tableProvider.error);
      _showSnackBar(
        tableProvider.error ?? 'Failed to add party to ${table.name}',
        Colors.red,
      );
      return;
    }

    // Drop straight into the new party's order so the waiter can start taking
    // it — createOrderForTable has already made it the current order.
    final newOrderId = tableProvider.currentOrderId;
    final refreshed = tableProvider.tables.firstWhere(
      (t) => GuidHelper.areEqual(t.id, table.id),
      orElse: () => table,
    );
    if (newOrderId != null && newOrderId.isNotEmpty) {
      await _openOrderForTable(refreshed, tableProvider, orderId: newOrderId);
    }
  }

  /// Opens the table's current order in the cart, loading its lines from the
  /// server first so previously KOT'd and billed items are shown.
  Future<void> _openOrderForTable(
    RestaurantTable table,
    TableProvider tableProvider, {
    /// Which order to open. Defaults to the table's most recent one; pass it
    /// explicitly when a specific party was just chosen or created.
    String? orderId,
  }) async {
    if (orderId == null && !table.hasActiveOrders) return;

    final animatedCart = context.read<AnimatedCartProvider>();
    final dashboardProvider = context.read<DashboardProvider>();
    final resolvedOrderId =
        (orderId != null && orderId.isNotEmpty)
            ? orderId
            : table.activeOrders.last.orderId;

    _setTableNavigationLoading(table.name);
    try {
      final items = await tableProvider.loadCartStateForOrder(resolvedOrderId);
      if (!mounted) return;
      tableProvider.setCurrentOrder(resolvedOrderId);

      animatedCart.importFromOrderCart(
        items,
        orderId: resolvedOrderId,
        tableId: table.id,
        tableName: table.name,
        clearExisting: true,
      );

      context.read<NavigationProvider>().selectTable(
        table.id,
        table.name,
        dashboardProvider.selectedLocation,
      );
    } finally {
      _clearTableNavigationLoading();
    }
  }

  /// Complete table long press handler
  Future<void> _handleTableLongPress(RestaurantTable table) async {
    if (_isTableNavigationInProgress) {
      return;
    }

    await HapticHelper.triggerFeedback();
    if (!mounted) return;
    if (kDebugMode) {
      debugPrint(
        '[Dashboard] Table ${table.name} long pressed - Status: ${table.status}, Orders: ${table.orderCount}',
      );
    }

    // Always show management dialog for long press (as per requirements)
    await showDialog(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.15),
      builder: (context) => MultiOrderManagementDialog(table: table),
    );
    if (mounted) {
      final tp = Provider.of<TableProvider>(context, listen: false);
      tp.refreshTables();
    }
  }


  void _showSnackBar(String message, Color color) {
    if (!mounted) return;
    if (color == Colors.red) {
      AppSnackBar.showError(context, message);
    } else if (color == Colors.blue) {
      AppSnackBar.showInfo(context, message);
    } else if (color == Colors.orange) {
      AppSnackBar.showWarning(context, message);
    } else {
      AppSnackBar.showSuccess(context, message);
    }
  }

  void _setTableNavigationLoading(String tableName) {
    if (!mounted) {
      return;
    }

    setState(() {
      _navigatingTableName = tableName;
    });
  }

  void _clearTableNavigationLoading() {
    if (!mounted || _navigatingTableName == null) {
      return;
    }

    setState(() {
      _navigatingTableName = null;
    });
  }
}
