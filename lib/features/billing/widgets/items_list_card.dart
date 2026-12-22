import 'package:flutter/material.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/shared/widgets/cards/app_card.dart';
import '../utils/bill_item_merger.dart';

class ItemsListCard extends StatelessWidget {
  final List cartItems;

  const ItemsListCard({super.key, required this.cartItems});

  @override
  Widget build(BuildContext context) {
    final mergedItems = mergeDynamicCartItems(cartItems);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Order Items',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 16),
          ...mergedItems.map((item) {
            bool isAddOn = false;
            try {
              isAddOn = (item as dynamic).isAddOnLine == true;
            } catch (_) {}
            final rawName = item.name.toString().trim();
            final displayName =
                isAddOn && !rawName.startsWith('+') ? '+ $rawName' : rawName;
            return Container(
              margin: EdgeInsets.only(left: isAddOn ? 22 : 0, bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isAddOn ? const Color(0xFFF8FAFC) : Colors.grey[50],
                borderRadius: BorderRadius.circular(8),
                border:
                    isAddOn
                        ? Border.all(color: const Color(0xFFE2E8F0), width: 0.8)
                        : null,
              ),
              child: Row(
                children: [
                  if (isAddOn)
                    const Padding(
                      padding: EdgeInsets.only(right: 10),
                      child: Icon(
                        Icons.subdirectory_arrow_right_rounded,
                        size: 18,
                        color: Color(0xFF64748B),
                      ),
                    )
                  else
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: Colors.orange.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.restaurant,
                        color: Colors.orange,
                        size: 20,
                      ),
                    ),
                  if (!isAddOn) const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      displayName,
                      style: TextStyle(
                        fontWeight: isAddOn ? FontWeight.w600 : FontWeight.bold,
                        fontSize: isAddOn ? 13 : 14,
                        color:
                            isAddOn
                                ? const Color(0xFF334155)
                                : AppColors.textPrimary,
                      ),
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '${item.quantity}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary,
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        (item.price * item.quantity).toCurrency(),
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          color: AppColors.primary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}
