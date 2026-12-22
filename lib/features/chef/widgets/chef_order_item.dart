import 'package:flutter/material.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import '../models/chef_order_model.dart';

class ChefOrderItemTile extends StatelessWidget {
  final ChefOrderItem item;
  final VoidCallback? onReject;

  const ChefOrderItemTile({
    super.key,
    required this.item,
    this.onReject,
  });

  @override
  Widget build(BuildContext context) {
    final hasNote =
        item.specialInstructions != null &&
        item.specialInstructions!.trim().isNotEmpty;
    final hasImage = item.imageUrl != null && item.imageUrl!.isNotEmpty;
    final isAddOn = item.isAddOnLine;
    final cleanName =
        isAddOn && !item.name.trim().startsWith('+')
            ? '+ ${item.name.trim()}'
            : item.name.trim();

    return Padding(
      padding: EdgeInsets.only(
        top: isAddOn ? 2.5 : 5,
        bottom: isAddOn ? 2.5 : 5,
        left: isAddOn ? 24 : 0,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (isAddOn)
            const Padding(
              padding: EdgeInsets.only(right: 6),
              child: Icon(
                Icons.subdirectory_arrow_right_rounded,
                size: 16,
                color: Color(0xFF64748B),
              ),
            ),
          // Quantity Badge
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
            decoration: BoxDecoration(
              color:
                  isAddOn
                      ? const Color(0xFFF1F5F9)
                      : AppColors.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color:
                    isAddOn
                        ? const Color(0xFFE2E8F0)
                        : AppColors.primary.withValues(alpha: 0.25),
              ),
            ),
            child: Text(
              '${item.quantity}×',
              style: TextStyle(
                fontSize: isAddOn ? 12 : 13.5,
                fontWeight: FontWeight.w800,
                color: isAddOn ? const Color(0xFF475569) : AppColors.primaryDark,
              ),
            ),
          ),
          const SizedBox(width: 10),

          // Item Name & Item-wise KOT Note
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  cleanName,
                  style: TextStyle(
                    fontSize: isAddOn ? 13 : 14.5,
                    fontWeight: isAddOn ? FontWeight.w600 : FontWeight.w700,
                    color:
                        isAddOn
                            ? const Color(0xFF334155)
                            : AppColors.textPrimary,
                    letterSpacing: -0.2,
                  ),
                ),
                if (hasNote) ...[
                  const SizedBox(height: 3),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF3C7), // Amber 100
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0xFFFDE68A)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.edit_note_rounded,
                          size: 13,
                          color: Color(0xFFD97706),
                        ),
                        const SizedBox(width: 3.5),
                        Flexible(
                          child: Text(
                            item.specialInstructions!,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF92400E),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),

          if (onReject != null && !isAddOn) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: 'Reject dish',
              child: InkWell(
                onTap: onReject,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: AppColors.error.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppColors.error.withValues(alpha: 0.25),
                    ),
                  ),
                  child: const Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: AppColors.error,
                  ),
                ),
              ),
            ),
          ],

          const SizedBox(width: 10),

          // Item Image on the Right
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child:
                hasImage
                    ? Image.network(
                      item.imageUrl!,
                      width: 44,
                      height: 44,
                      fit: BoxFit.cover,
                      errorBuilder:
                          (context, error, stackTrace) =>
                              _buildPlaceholderImage(),
                    )
                    : _buildPlaceholderImage(),
          ),
        ],
      ),
    );
  }

  Widget _buildPlaceholderImage() {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: const Icon(
        Icons.restaurant_rounded,
        size: 20,
        color: AppColors.textHint,
      ),
    );
  }
}
