import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/core/utils/haptic_helper.dart';
import 'package:restaurant_pos_system/core/utils/no_emoji_formatter.dart';
import 'package:restaurant_pos_system/data/remote/api_service.dart';
import '../providers/animated_cart_provider.dart';

class EditItemDialog extends StatefulWidget {
  final CartItem item;
  final String? orderId;
  final Future<void> Function()? onServerUpdated;

  const EditItemDialog({
    super.key,
    required this.item,
    this.orderId,
    this.onServerUpdated,
  });

  @override
  State<EditItemDialog> createState() => _EditItemDialogState();
}

class _EditItemDialogState extends State<EditItemDialog> {
  late TextEditingController _notesController;
  late int _quantity;
  bool _isSubmitting = false;
  String? _errorMessage;

  bool get _isServerBacked =>
      widget.item.orderDetailId != null &&
      widget.item.orderDetailId!.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _notesController = TextEditingController(
      text: removeEmojis(widget.item.specialNotes ?? ''),
    );
    _quantity = widget.item.quantity > 0 ? widget.item.quantity : 1;
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _saveChanges(
    BuildContext context,
    AnimatedCartProvider cartProvider,
  ) async {
    if (_isSubmitting) return;
    await HapticHelper.triggerFeedback();

    final trimmedNote = _notesController.text.trim();

    if (!_isServerBacked) {
      if (!widget.item.isAddOnLine && _quantity != widget.item.quantity) {
        cartProvider.setCartItemQuantity(widget.item, _quantity);
      }
      cartProvider.updateCartItemNote(widget.item, trimmedNote);
      if (context.mounted) {
        Navigator.of(context).pop(true);
      }
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final orderDetailId = widget.item.orderDetailId!.trim();
      final originalNote = (widget.item.specialNotes ?? '').trim();

      if (!widget.item.isAddOnLine && _quantity != widget.item.quantity) {
        final qtyRes = await ApiService.updateOrderQty(
          orderDetailId: orderDetailId,
          qty: _quantity,
        );
        if (qtyRes == null || qtyRes['isSuccess'] != true) {
          if (mounted) {
            setState(() {
              _isSubmitting = false;
              _errorMessage =
                  qtyRes?['message']?.toString() ??
                  'Failed to update quantity.';
            });
          }
          return;
        }
      }

      if (trimmedNote != originalNote) {
        final noteRes = await ApiService.updateItemNote(
          orderDetailId: orderDetailId,
          note: trimmedNote,
        );
        if (noteRes == null || noteRes['isSuccess'] != true) {
          if (mounted) {
            setState(() {
              _isSubmitting = false;
              _errorMessage =
                  noteRes?['message']?.toString() ?? 'Failed to update note.';
            });
          }
          return;
        }
      }

      if (widget.onServerUpdated != null) {
        await widget.onServerUpdated!();
      }
      if (context.mounted) {
        Navigator.of(context).pop(true);
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  Future<void> _deleteOrCancelLine(
    BuildContext context,
    AnimatedCartProvider cartProvider,
  ) async {
    if (_isSubmitting) return;
    await HapticHelper.triggerFeedback();

    if (!_isServerBacked) {
      cartProvider.deleteCartItem(widget.item);
      if (context.mounted) {
        Navigator.of(context).pop(true);
      }
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final orderDetailId = widget.item.orderDetailId!.trim();
      final orderId = (widget.orderId ?? '').trim();

      // Sent to kitchen -> cancel via UpdateOrderStatus(6); unsent -> DeleteOrderItem
      final Map<String, dynamic>? res =
          widget.item.isKotGenerated
              ? await ApiService.updateOrderLineStatus(
                orderDetailsId: orderDetailId,
                statusId: 6,
              )
              : await ApiService.deleteOrderItem(
                orderId: orderId,
                orderDetailId: orderDetailId,
              );

      if (res == null || res['isSuccess'] != true) {
        if (mounted) {
          setState(() {
            _isSubmitting = false;
            _errorMessage =
                res?['message']?.toString() ??
                (widget.item.isKotGenerated
                    ? 'Unable to cancel item.'
                    : 'Unable to remove item.');
          });
        }
        return;
      }

      if (widget.onServerUpdated != null) {
        await widget.onServerUpdated!();
      }
      if (context.mounted) {
        Navigator.of(context).pop(true);
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cartProvider = Provider.of<AnimatedCartProvider>(
      context,
      listen: false,
    );
    final size = MediaQuery.sizeOf(context);
    final maxWidth = size.width < 480 ? size.width * 0.92 : 400.0;

    return Material(
      type: MaterialType.transparency,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.of(context).maybePop(),
        child: Stack(
          children: [
            // Backdrop dimming with blur
            Positioned.fill(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
                child: Container(color: Colors.black.withValues(alpha: 0.35)),
              ),
            ),
            AnimatedPadding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(context).viewInsets.bottom,
              ),
              duration: const Duration(milliseconds: 150),
              curve: Curves.easeOutCubic,
              child: SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 24,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxWidth),
                      child: GestureDetector(
                        onTap:
                            () {}, // Prevent backdrop tap from dismissing content
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: const Color(0xFFE2E8F0),
                              width: 1.2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.14),
                                blurRadius: 28,
                                offset: const Offset(0, 10),
                              ),
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.04),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(20),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                // Header - Solid Deep Bar with Icon
                                Container(
                                  padding: const EdgeInsets.fromLTRB(
                                    18,
                                    16,
                                    14,
                                    16,
                                  ),
                                  decoration: const BoxDecoration(
                                    color: Color(0xFFF8FAFC),
                                    border: Border(
                                      bottom: BorderSide(
                                        color: Color(0xFFE2E8F0),
                                        width: 1,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(8),
                                        decoration: BoxDecoration(
                                          color: AppColors.primary.withValues(
                                            alpha: 0.1,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                        child: const Icon(
                                          Icons.edit_note_rounded,
                                          size: 20,
                                          color: AppColors.primary,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            const Text(
                                              'Item Instructions',
                                              style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w700,
                                                color: Color(0xFF0F172A),
                                                letterSpacing: -0.3,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              widget.item.name,
                                              style: const TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.primary,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                          Icons.close_rounded,
                                          size: 18,
                                        ),
                                        onPressed:
                                            () => Navigator.pop(context),
                                        style: IconButton.styleFrom(
                                          backgroundColor: const Color(
                                            0xFFF1F5F9,
                                          ),
                                          foregroundColor: const Color(
                                            0xFF64748B,
                                          ),
                                          padding: const EdgeInsets.all(8),
                                          minimumSize: const Size(32, 32),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),

                                Padding(
                                  padding: const EdgeInsets.all(18),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      // Quantity editing on dish lines only (`lineType == "Item"`)
                                      if (!widget.item.isAddOnLine) ...[
                                        Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceBetween,
                                          children: [
                                            const Text(
                                              'Quantity',
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w600,
                                                color: Color(0xFF334155),
                                              ),
                                            ),
                                            Container(
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFF8FAFC),
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                                border: Border.all(
                                                  color: const Color(0xFFCBD5E1),
                                                ),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  IconButton(
                                                    icon: const Icon(
                                                      Icons.remove_rounded,
                                                      size: 18,
                                                    ),
                                                    onPressed:
                                                        (_isSubmitting ||
                                                                _quantity <= 1)
                                                            ? null
                                                            : () => setState(
                                                              () => _quantity--,
                                                            ),
                                                  ),
                                                  Text(
                                                    '$_quantity',
                                                    style: const TextStyle(
                                                      fontSize: 15,
                                                      fontWeight: FontWeight.w700,
                                                    ),
                                                  ),
                                                  IconButton(
                                                    icon: const Icon(
                                                      Icons.add_rounded,
                                                      size: 18,
                                                    ),
                                                    onPressed:
                                                        (_isSubmitting ||
                                                                _quantity >= 999)
                                                            ? null
                                                            : () => setState(
                                                              () => _quantity++,
                                                            ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 12),
                                      ] else ...[
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            bottom: 10,
                                          ),
                                          child: Text(
                                            'Add-on quantity follows its dish automatically.',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: Colors.grey[600],
                                              fontStyle: FontStyle.italic,
                                            ),
                                          ),
                                        ),
                                      ],

                                      // Instructions Input Field (max 200 characters per API spec, no emojis)
                                      TextField(
                                        controller: _notesController,
                                        enabled: !_isSubmitting,
                                        maxLength: 200,
                                        inputFormatters: [
                                          LengthLimitingTextInputFormatter(200),
                                          noEmojiFormatter,
                                        ],
                                        maxLines: 2,
                                        textInputAction: TextInputAction.done,
                                        onSubmitted:
                                            (_) => _saveChanges(
                                              context,
                                              cartProvider,
                                            ),
                                        style: const TextStyle(
                                          fontSize: 14,
                                          color: Color(0xFF0F172A),
                                          fontWeight: FontWeight.w500,
                                        ),
                                        decoration: InputDecoration(
                                          labelText:
                                              'Special Notes / Kitchen Instruction',
                                          labelStyle: const TextStyle(
                                            color: Color(0xFF64748B),
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w500,
                                          ),
                                          hintText:
                                              'e.g. Less spicy, Extra sauce, No onion...',
                                          hintStyle: const TextStyle(
                                            color: Color(0xFF94A3B8),
                                            fontSize: 13,
                                          ),
                                          prefixIcon: const Icon(
                                            Icons.edit_note_rounded,
                                            size: 20,
                                            color: AppColors.primary,
                                          ),
                                          filled: true,
                                          fillColor: const Color(0xFFF8FAFC),
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                horizontal: 14,
                                                vertical: 12,
                                              ),
                                          counterStyle: const TextStyle(
                                            color: Color(0xFF64748B),
                                            fontSize: 11.5,
                                          ),
                                          border: OutlineInputBorder(
                                            borderRadius:
                                                BorderRadius.circular(12),
                                            borderSide: const BorderSide(
                                              color: Color(0xFFE2E8F0),
                                              width: 1.2,
                                            ),
                                          ),
                                          enabledBorder: OutlineInputBorder(
                                            borderRadius:
                                                BorderRadius.circular(12),
                                            borderSide: const BorderSide(
                                              color: Color(0xFFCBD5E1),
                                              width: 1.2,
                                            ),
                                          ),
                                          focusedBorder: OutlineInputBorder(
                                            borderRadius:
                                                BorderRadius.circular(12),
                                              borderSide: const BorderSide(
                                                color: AppColors.primary,
                                                width: 1.8,
                                              ),
                                          ),
                                        ),
                                      ),
                                      if (_errorMessage != null) ...[
                                        const SizedBox(height: 10),
                                        Container(
                                          padding: const EdgeInsets.all(10),
                                          decoration: BoxDecoration(
                                            color: Colors.red.withValues(
                                              alpha: 0.08,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                            border: Border.all(
                                              color: Colors.red.withValues(
                                                alpha: 0.3,
                                              ),
                                            ),
                                          ),
                                          child: Text(
                                            _errorMessage!,
                                            style: const TextStyle(
                                              color: Colors.red,
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 16),

                                      // Action Buttons
                                      Row(
                                        children: [
                                          if (_isServerBacked ||
                                              !widget.item.isAddOnLine) ...[
                                            OutlinedButton.icon(
                                              onPressed:
                                                  _isSubmitting
                                                      ? null
                                                      : () =>
                                                          _deleteOrCancelLine(
                                                            context,
                                                            cartProvider,
                                                          ),
                                              style: OutlinedButton.styleFrom(
                                                foregroundColor: Colors.red,
                                                side: BorderSide(
                                                  color: Colors.red.withValues(
                                                    alpha: 0.4,
                                                  ),
                                                ),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                      vertical: 13,
                                                    ),
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                ),
                                              ),
                                              icon: const Icon(
                                                Icons.delete_outline_rounded,
                                                size: 16,
                                              ),
                                              label: Text(
                                                widget.item.isKotGenerated
                                                    ? 'Cancel Line'
                                                    : 'Delete',
                                                style: const TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                          ],
                                          Expanded(
                                            child: ElevatedButton(
                                              onPressed:
                                                  _isSubmitting
                                                      ? null
                                                      : () => _saveChanges(
                                                        context,
                                                        cartProvider,
                                                      ),
                                              style: ElevatedButton.styleFrom(
                                                backgroundColor:
                                                    AppColors.primary,
                                                foregroundColor: Colors.white,
                                                elevation: 0,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      vertical: 13,
                                                    ),
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                ),
                                              ),
                                              child: Text(
                                                _isSubmitting
                                                    ? 'Saving...'
                                                    : 'Save',
                                                style: const TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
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
            ),
          ],
        ),
      ),
    );
  }
}
