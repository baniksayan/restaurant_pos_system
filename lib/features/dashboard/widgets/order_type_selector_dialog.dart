import 'package:flutter/material.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/data/models/order_channel_types_model.dart';
import 'package:restaurant_pos_system/shared/widgets/dialogs/app_glass_dialog.dart';

class OrderTypeSelectorDialog extends StatelessWidget {
  final Function(OrderType) onOrderTypeSelected;
  final List<OrderChannelTypeData>? channelTypes;
  final Function(OrderChannelTypeData)? onChannelSelected;

  const OrderTypeSelectorDialog({
    super.key,
    required this.onOrderTypeSelected,
    this.channelTypes,
    this.onChannelSelected,
  });

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final maxWidth = size.width < 480 ? size.width * 0.92 : 400.0;

    final orderTypes = [
      OrderType.dineIn,
      OrderType.phoneOrder,
      OrderType.takeaway,
    ];

    return AppGlassDialog(
      maxWidth: maxWidth,
      padding: EdgeInsets.zero,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header
          Container(
            padding: const EdgeInsets.fromLTRB(20, 18, 16, 16),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.35),
              border: Border(
                bottom: BorderSide(
                  color: Colors.white.withValues(alpha: 0.5),
                  width: 1,
                ),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.restaurant_menu_rounded,
                    color: AppColors.primary,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Select Order Type',
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () => Navigator.pop(context),
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.black.withValues(alpha: 0.05),
                    foregroundColor: AppColors.textSecondary,
                    padding: const EdgeInsets.all(8),
                    minimumSize: const Size(32, 32),
                  ),
                ),
              ],
            ),
          ),

          // Content List
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
            child: Column(
              children: _buildChannelCards(context, orderTypes),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildChannelCards(
    BuildContext context,
    List<OrderType> fallbackTypes,
  ) {
    final dynamicChannels =
        (channelTypes ?? [])
            .where((c) => (c.orderChannelType ?? '').trim().isNotEmpty)
            .toList();

    if (dynamicChannels.isEmpty) {
      return fallbackTypes
          .map(
            (orderType) => _buildOrderTypeCard(
              context,
              title: orderType.displayName,
              subtitle: _subtitleForOrderType(orderType),
              iconData: _iconForOrderType(orderType),
              onTap: () => onOrderTypeSelected(orderType),
            ),
          )
          .toList();
    }

    return dynamicChannels.map((channel) {
      final rawType = channel.orderChannelType!.trim();
      final lower = rawType.toLowerCase();
      final mappedOrderType = _mapChannelToOrderType(lower);
      final title =
          (channel.typeName != null && channel.typeName!.trim().isNotEmpty)
              ? channel.typeName!.trim()
              : (mappedOrderType?.displayName ?? rawType);
      return _buildOrderTypeCard(
        context,
        title: title,
        subtitle:
            mappedOrderType != null
                ? _subtitleForOrderType(mappedOrderType)
                : (lower.contains('deliver')
                    ? 'Delivery dispatch order'
                    : '$title channel order'),
        iconData:
            mappedOrderType != null
                ? _iconForOrderType(mappedOrderType)
                : (lower.contains('deliver')
                    ? Icons.delivery_dining_rounded
                    : Icons.receipt_long_rounded),
        onTap: () {
          if (mappedOrderType != null) {
            onOrderTypeSelected(mappedOrderType);
          } else if (onChannelSelected != null) {
            onChannelSelected!(channel);
          } else {
            onOrderTypeSelected(OrderType.takeaway);
          }
        },
      );
    }).toList();
  }

  OrderType? _mapChannelToOrderType(String lowerChannelType) {
    switch (lowerChannelType) {
      case 'table':
      case 'dinein':
      case 'dine-in':
        return OrderType.dineIn;
      case 'phone':
      case 'phoneorder':
      case 'phone order':
        return OrderType.phoneOrder;
      case 'takeaway':
      case 'take away':
        return OrderType.takeaway;
      default:
        return null;
    }
  }

  String _subtitleForOrderType(OrderType orderType) {
    switch (orderType) {
      case OrderType.dineIn:
        return 'Select table & place order';
      case OrderType.phoneOrder:
        return 'Customer call-in order';
      case OrderType.takeaway:
        return 'Pick-up & counter order';
    }
  }

  IconData _iconForOrderType(OrderType orderType) {
    switch (orderType) {
      case OrderType.dineIn:
        return Icons.table_restaurant_rounded;
      case OrderType.phoneOrder:
        return Icons.phone_in_talk_rounded;
      case OrderType.takeaway:
        return Icons.shopping_bag_rounded;
    }
  }

  Widget _buildOrderTypeCard(
    BuildContext context, {
    required String title,
    required String subtitle,
    required IconData iconData,
    required VoidCallback onTap,
  }) {

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            Navigator.pop(context);
            onTap();
          },
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.65),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.02),
                  blurRadius: 4,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(iconData, color: AppColors.primary, size: 20),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: 14,
                  color: AppColors.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
