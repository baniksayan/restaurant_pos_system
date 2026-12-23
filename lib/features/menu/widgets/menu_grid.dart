import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/menu_provider.dart';
import 'package:restaurant_pos_system/features/order_taking/providers/animated_cart_provider.dart';
import 'package:restaurant_pos_system/features/order_taking/providers/order_provider.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/navigation_provider.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/table_provider.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/shared/widgets/layout/empty_state_widget.dart';
import 'package:restaurant_pos_system/shared/widgets/layout/skeleton_loader.dart';
import 'menu_item_card.dart';
import 'package:restaurant_pos_system/core/constants/app_strings.dart';
import 'package:restaurant_pos_system/data/models/menu_api_res_model.dart';
import 'package:restaurant_pos_system/features/order_taking/widgets/item_options_dialog.dart';

class MenuGrid extends StatelessWidget {
  final bool canOrder;
  final Function(String, String, double, String, String, Offset)? onAddToCart;

  const MenuGrid({super.key, required this.canOrder, this.onAddToCart});

  @override
  Widget build(BuildContext context) {
    return Consumer2<MenuProvider, AnimatedCartProvider>(
      builder: (context, menuProvider, cartProvider, child) {
        if (menuProvider.isLoading) {
          return Padding(
            padding: const EdgeInsets.all(16),
            child: GridView.builder(
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 185,
                mainAxisExtent: 245,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
              ),
              itemCount: 8,
              itemBuilder: (context, index) {
                return Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AspectRatio(
                        aspectRatio: 1.3,
                        child: SkeletonLoader(
                          borderRadius: BorderRadius.all(Radius.circular(12)),
                        ),
                      ),
                      SizedBox(height: 12),
                      SkeletonLoader.rectangular(width: 100, height: 16),
                      SizedBox(height: 6),
                      SkeletonLoader.rectangular(width: 60, height: 12),
                      Spacer(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          SkeletonLoader.rectangular(width: 55, height: 14),
                          SkeletonLoader.rectangular(
                            width: 40,
                            height: 28,
                            borderRadius: BorderRadius.all(Radius.circular(8)),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          );
        }

        if (menuProvider.errorMessage != null) {
          return LayoutBuilder(
            builder: (context, constraints) {
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  SizedBox(
                    height:
                        constraints.maxHeight > 0 ? constraints.maxHeight : 400,
                    child: EmptyStateWidget(
                      icon: Icons.error_outline_rounded,
                      title: AppStrings.menu.failedToLoadMenu,
                      description: menuProvider.errorMessage!,
                      action: ElevatedButton.icon(
                        onPressed: () async {
                          final outletId =
                              HiveService.getSelectedLocationId() ??
                              HiveService.getOutletId();
                          if (outletId != null && outletId > 0) {
                            await menuProvider.loadMenuData(
                              outletId: outletId,
                              forceRefresh: true,
                            );
                          }
                        },
                        icon: const Icon(Icons.refresh, size: 16),
                        label: const Text(AppStrings.retry),
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        }

        final filteredItems = menuProvider.filteredItems;

        if (filteredItems.isEmpty) {
          final String emptyDescription;
          if (menuProvider.apiMenuItems.isEmpty) {
            emptyDescription =
                'No menu items are currently available for this outlet.';
          } else if (menuProvider.searchQuery.isNotEmpty) {
            emptyDescription =
                'No menu items match "${menuProvider.searchQuery}". Try adjusting your filters or search.';
          } else {
            emptyDescription = 'There are currently no items in this category.';
          }

          return LayoutBuilder(
            builder: (context, constraints) {
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  SizedBox(
                    height:
                        constraints.maxHeight > 0 ? constraints.maxHeight : 400,
                    child: EmptyStateWidget(
                      icon: Icons.restaurant_menu_rounded,
                      title: AppStrings.menu.noItemsAvailable,
                      description: emptyDescription,
                    ),
                  ),
                ],
              );
            },
          );
        }

        final hasFloatingCart = canOrder && cartProvider.newItemsCount > 0;
        return NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification.metrics.pixels >=
                    notification.metrics.maxScrollExtent - 200 &&
                menuProvider.hasMorePages &&
                !menuProvider.isLoadingMore) {
              final outletId =
                  menuProvider.currentOutletId ??
                  HiveService.getSelectedLocationId() ??
                  HiveService.getOutletId() ??
                  0;
              if (outletId > 0) {
                menuProvider.loadMoreMenuItems(outletId: outletId);
              }
            }
            return false;
          },
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, hasFloatingCart ? 80 : 16),
            child: GridView.builder(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              physics: const AlwaysScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 185,
                mainAxisExtent: 245,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
              ),
              itemCount:
                  filteredItems.length + (menuProvider.isLoadingMore ? 1 : 0),
              itemBuilder: (context, index) {
                if (index >= filteredItems.length) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  );
                }
                final item = filteredItems[index];
                final itemId = item.productId ?? '';

                return MenuItemCard(
                  id: itemId,
                  canOrder: canOrder && item.isAvailable,
                  isAvailable: item.isAvailable,
                  hasOptions: item.requiresOptionsPicker,
                  name: item.productName ?? '',
                  imageUrl: item.imageThumbUrl,
                  description: item.description ?? '',
                  price: item.effectiveDisplayPrice,
                  originalPrice: item.struckThroughPrice,
                  quantity: cartProvider.getNewItemQuantity(
                    itemId,
                  ), // Show count of new (unprinted) items only
                  cid: item.categoryId ?? '',
                  cname: item.categoryName ?? '',
                  onOpenOptions:
                      () => _openOptionsPicker(
                        context,
                        item,
                        menuProvider,
                        cartProvider,
                      ),
                  onAdd: () => _addToCart(context, item, cartProvider),
                  onRemove: () => _removeFromCart(itemId, cartProvider),
                  onAddToCart: onAddToCart,
                  isVeg: item.pureVeg ?? false,
                  onQuantityChanged: (newQty) {
                    _updateCartQuantity(context, item, cartProvider, newQty);
                  },
                );
              },
            ),
          ),
        );
      },
    );
  }

  String? _resolveOrderId(
    BuildContext context,
    NavigationProvider navProvider,
  ) {
    try {
      if (navProvider.selectedTableId != null) {
        return Provider.of<TableProvider>(context, listen: false).currentOrderId;
      }
      if (navProvider.selectedOrderType != null) {
        return Provider.of<OrderProvider>(context, listen: false).createdOrderId;
      }
    } catch (_) {
      // Some isolated widget tests do not mount TableProvider/OrderProvider.
    }
    return null;
  }

  Future<void> _openOptionsPicker(
    BuildContext context,
    Data item,
    MenuProvider menuProvider,
    AnimatedCartProvider cartProvider,
  ) async {
    final outletId =
        menuProvider.currentOutletId ??
        HiveService.getSelectedLocationId() ??
        HiveService.getOutletId() ??
        0;
    if (outletId <= 0 || !item.isAvailable) return;

    final result = await ItemOptionsDialog.show(
      context,
      menuItem: item,
      outletId: outletId,
    );
    if (result == null || !context.mounted) return;

    final navProvider = Provider.of<NavigationProvider>(context, listen: false);
    final (tableId, tableName) = navProvider.resolveCartTarget();

    if (tableId.isNotEmpty && tableName.isNotEmpty) {
      cartProvider.addItem(
        result.itemId,
        result.displayName,
        result.servingPrice,
        tableId,
        tableName,
        orderId: _resolveOrderId(context, navProvider),
        imageUrl: item.imageThumbUrl ?? item.imageUrl,
        specialNotes: result.note.isNotEmpty ? result.note : null,
        categoryId: item.categoryId ?? '',
        categoryName: item.categoryName ?? '',
        uom: result.uom ?? item.uom,
        sizeId: result.sizeId,
        sizeName: result.sizeName,
        addOns: result.addOns,
        quantity: result.quantity,
      );
    }
  }

  // Helper method to add item to cart
  void _addToCart(
    BuildContext context,
    Data item,
    AnimatedCartProvider cartProvider,
  ) {
    if (!item.isAvailable) return;
    final navProvider = Provider.of<NavigationProvider>(context, listen: false);

    // Determine context for both table orders and dynamic non-table channels
    final (tableId, tableName) = navProvider.resolveCartTarget();

    if (tableId.isNotEmpty && tableName.isNotEmpty) {
      final singleServingName =
          item.servings.length == 1 ? item.servings.first.sizeName : null;
      cartProvider.addItem(
        item.productId ?? '',
        item.productName ?? '',
        item.effectiveDisplayPrice,
        tableId,
        tableName,
        orderId: _resolveOrderId(context, navProvider),
        imageUrl: item.imageThumbUrl ?? item.imageUrl,
        categoryId: item.categoryId ?? '',
        categoryName: item.categoryName ?? '',
        uom: item.uom,
        sizeId: item.defaultSizeId,
        sizeName: singleServingName,
      );
    }
  }

  // Helper method to remove item from cart
  void _removeFromCart(String itemId, AnimatedCartProvider cartProvider) {
    cartProvider.removeItem(itemId);
  }

  // Helper method to update item quantity directly
  void _updateCartQuantity(
    BuildContext context,
    Data item,
    AnimatedCartProvider cartProvider,
    int newQty,
  ) {
    final navProvider = Provider.of<NavigationProvider>(context, listen: false);

    // Determine context for both table orders and dynamic non-table channels
    final (tableId, tableName) = navProvider.resolveCartTarget();

    if (tableId.isNotEmpty && tableName.isNotEmpty) {
      final singleServingName =
          item.servings.length == 1 ? item.servings.first.sizeName : null;
      cartProvider.setItemQuantity(
        item.productId ?? '',
        newQty,
        item.productName ?? '',
        item.effectiveDisplayPrice,
        tableId,
        tableName,
        orderId: _resolveOrderId(context, navProvider),
        imageUrl: item.imageThumbUrl ?? item.imageUrl,
        categoryId: item.categoryId ?? '',
        categoryName: item.categoryName ?? '',
        uom: item.uom,
        sizeId: item.defaultSizeId,
        sizeName: singleServingName,
      );
    }
  }
}
