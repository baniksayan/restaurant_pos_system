import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cached_network_image/cached_network_image.dart';

import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/core/constants/currency_constants.dart';

class MenuItemCard extends StatefulWidget {
  final String id;
  final String name;
  final double price;
  final String? imageUrl;
  final String? description;
  final String cid;
  final String cname;
  final bool isVeg;
  final bool canOrder;
  final int quantity;
  final bool isAvailable;
  final bool hasOptions;
  final double? originalPrice;
  final VoidCallback? onOpenOptions;
  final Function(String, String, double, String, String, Offset)? onAddToCart;
  final VoidCallback? onAdd;
  final VoidCallback? onRemove;
  final Function(int)? onQuantityChanged;

  const MenuItemCard({
    super.key,
    required this.id,
    required this.name,
    required this.price,
    this.imageUrl,
    this.description,
    required this.cid,
    required this.cname,
    required this.isVeg,
    required this.canOrder,
    required this.quantity,
    this.isAvailable = true,
    this.hasOptions = false,
    this.originalPrice,
    this.onOpenOptions,
    this.onAddToCart,
    this.onAdd,
    this.onRemove,
    this.onQuantityChanged,
  });

  @override
  State<MenuItemCard> createState() => _MenuItemCardState();
}

class _MenuItemCardState extends State<MenuItemCard>
    with TickerProviderStateMixin {
  late AnimationController _animationController;
  late Animation<double> _scaleAnimation;
  late Animation<double> _opacityAnimation;
  late TextEditingController _quantityController;
  late FocusNode _focusNode;

  // **LOCAL STATE: Track if this item was tapped (shows blur immediately)**
  bool _locallySelected = false;

  @override
  void initState() {
    super.initState();

    _animationController = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );

    _scaleAnimation = Tween<double>(begin: 0.7, end: 1.0).animate(
      CurvedAnimation(parent: _animationController, curve: Curves.elasticOut),
    );

    _opacityAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _animationController, curve: Curves.easeInOut),
    );

    // Set local state based on existing quantity
    _locallySelected = widget.quantity > 0;

    final displayQuantity = widget.quantity > 0 ? widget.quantity : 1;
    _quantityController = TextEditingController(
      text: displayQuantity.toString(),
    );

    _focusNode = FocusNode();
    _focusNode.addListener(() {
      if (!_focusNode.hasFocus) {
        final val = _quantityController.text.trim();
        final qty = int.tryParse(val) ?? 0;
        if (qty <= 0) {
          // If the user left the field blank or 0 and unfocused, remove from cart and collapse overlay
          widget.onQuantityChanged?.call(0);
          if (mounted) {
            setState(() {
              _locallySelected = false;
            });
            _animationController.reverse();
          }
        } else {
          final clamped = qty > 99 ? 99 : qty;
          _quantityController.text = clamped.toString();
          widget.onQuantityChanged?.call(clamped);
        }
      }
    });

    if (_locallySelected) {
      _animationController.forward();
    }
  }

  @override
  void dispose() {
    _animationController.dispose();
    _quantityController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MenuItemCard oldWidget) {
    super.didUpdateWidget(oldWidget);

    // **UPDATE LOCAL STATE: Sync with external quantity changes**
    if (widget.quantity > 0 && !_locallySelected) {
      setState(() {
        _locallySelected = true;
      });
      _animationController.forward();
    } else if (widget.quantity == 0 && _locallySelected) {
      _focusNode.unfocus();
      setState(() {
        _locallySelected = false;
      });
      _animationController.reverse();
    }

    final displayQuantity = widget.quantity > 0 ? widget.quantity : 1;
    if (_quantityController.text != displayQuantity.toString() &&
        !_focusNode.hasFocus) {
      _quantityController.text = displayQuantity.toString();
    }
  }

  void _provideAddHapticFeedback() {
    HapticFeedback.lightImpact();
  }

  void _provideRemoveHapticFeedback() {
    HapticFeedback.mediumImpact();
  }

  void _handleImageTap() {
    if (!widget.canOrder || !widget.isAvailable) return;

    if (widget.hasOptions) {
      _provideAddHapticFeedback();
      widget.onOpenOptions?.call();
      return;
    }

    if (widget.quantity == 0 && !_locallySelected) {
      // **IMMEDIATE UI UPDATE: Show blur instantly**
      _quantityController.text = '1';
      setState(() {
        _locallySelected = true;
      });
      _animationController.forward();

      // Then add to cart
      _addToCartWithAnimation();
      _provideAddHapticFeedback();
    }
  }

  void _handleAdd() {
    if (!widget.isAvailable) return;
    if (widget.quantity >= 99) {
      HapticFeedback.vibrate();
      return;
    }
    if (widget.hasOptions) {
      _provideAddHapticFeedback();
      widget.onOpenOptions?.call();
      return;
    }
    _addToCartWithAnimation();
    _provideAddHapticFeedback();
  }

  void _handleRemove() {
    _provideRemoveHapticFeedback();
    widget.onRemove?.call();
  }

  void _handleQuantityChanged(String val) {
    if (val.isEmpty || val == '0') {
      // User erased all digits / pressed cross button to remove all:
      // 1. Immediately reflect 0 in the cart (removes item)
      widget.onQuantityChanged?.call(0);
      _quantityController.text = '';
      // 2. Unfocus and collapse the blur overlay so it goes away cleanly
      _focusNode.unfocus();
      if (mounted) {
        setState(() {
          _locallySelected = false;
        });
        _animationController.reverse();
      }
      return;
    }

    final newQty = int.tryParse(val);
    if (newQty != null) {
      final clamped = newQty > 99 ? 99 : newQty;
      widget.onQuantityChanged?.call(clamped);
    }
  }

  void _showRemoveDialog(BuildContext context) {
    showGeneralDialog<void>(
      context: context,
      barrierLabel: 'Remove item dialog',
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.08),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        void closeDialog() {
          if (Navigator.of(dialogContext).canPop()) {
            Navigator.of(dialogContext).pop();
          }
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: closeDialog,
          child: Stack(
            children: [
              Positioned.fill(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 3.5, sigmaY: 3.5),
                  child: Container(color: Colors.white.withValues(alpha: 0.02)),
                ),
              ),
              SafeArea(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: GestureDetector(
                      onTap: () {},
                      child: Material(
                        color: Colors.transparent,
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 360),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.9),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.55),
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.12),
                                blurRadius: 24,
                                offset: const Offset(0, 10),
                              ),
                            ],
                          ),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Align(
                                  alignment: Alignment.topRight,
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(16),
                                    onTap: closeDialog,
                                    child: Container(
                                      padding: const EdgeInsets.all(4),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withValues(
                                          alpha: 0.05,
                                        ),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.close_rounded,
                                        size: 16,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                const Icon(
                                  Icons.delete_forever_rounded,
                                  size: 28,
                                  color: Colors.red,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Remove ${widget.name} from cart?',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                const Text(
                                  'This will remove it completely.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton(
                                        onPressed: closeDialog,
                                        style: OutlinedButton.styleFrom(
                                          minimumSize: const Size.fromHeight(
                                            40,
                                          ),
                                          side: BorderSide(
                                            color: Colors.black.withValues(
                                              alpha: 0.1,
                                            ),
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                        ),
                                        child: const Text(
                                          'Cancel',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: ElevatedButton.icon(
                                        onPressed: () {
                                          closeDialog();
                                          _handleRemoveAll();
                                        },
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: Colors.red,
                                          foregroundColor: Colors.white,
                                          minimumSize: const Size.fromHeight(
                                            40,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          elevation: 0,
                                        ),
                                        icon: const Icon(
                                          Icons.delete_outline_rounded,
                                          size: 15,
                                        ),
                                        label: const Text(
                                          'Remove',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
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
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.96, end: 1.0).animate(
              CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
            ),
            child: child,
          ),
        );
      },
    );
  }

  void _handleRemoveAll() {
    _provideRemoveHapticFeedback();
    widget.onQuantityChanged?.call(0);
    setState(() {
      _locallySelected = false;
    });
    _animationController.reverse();
  }

  void _addToCartWithAnimation() {
    final RenderBox? renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox != null) {
      final buttonPosition = renderBox.localToGlobal(Offset.zero);
      if (widget.onAddToCart != null) {
        widget.onAddToCart!(
          widget.id,
          widget.name,
          widget.price,
          widget.cid,
          widget.cname,
          buttonPosition,
        );
        return;
      }
    }
    widget.onAdd?.call();
  }

  @override
  Widget build(BuildContext context) {
    // **SHOW BLUR: If locally selected OR has quantity from external state**
    final showMemoryBlur = _locallySelected || widget.quantity > 0;
    final bool isUnavailable = !widget.isAvailable;

    return Opacity(
      opacity: isUnavailable ? 0.5 : 1.0,
      child: Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border:
            showMemoryBlur
                ? Border.all(color: AppColors.primary, width: 2.0)
                : Border.all(color: Colors.grey[200]!, width: 1),
        boxShadow: [
          BoxShadow(
            color:
                showMemoryBlur
                    ? AppColors.primary.withValues(alpha: 0.15)
                    : Colors.grey.withValues(alpha: 0.08),
            blurRadius: showMemoryBlur ? 12.0 : 6.0,
            offset: showMemoryBlur ? const Offset(0, 3) : const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // **IMAGE SECTION WITH IMMEDIATE BLUR RESPONSE**
          Expanded(
            flex: 3,
            child: Stack(
              children: [
                // **TAPPABLE IMAGE**
                GestureDetector(
                  onTap: _handleImageTap,
                  child: Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: Colors.grey[100],
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(16),
                        topRight: Radius.circular(16),
                      ),
                    ),
                    child:
                        widget.imageUrl != null
                            ? ClipRRect(
                              borderRadius: const BorderRadius.only(
                                topLeft: Radius.circular(16),
                                topRight: Radius.circular(16),
                              ),
                              child: _buildMenuItemImage(widget.imageUrl!),
                            )
                            : Center(
                              child: Icon(
                                Icons.restaurant_menu,
                                size: 40,
                                color: Colors.grey[400],
                              ),
                            ),
                  ),
                ),

                // **MEMORY BLUR - Shows immediately on tap**
                if (showMemoryBlur)
                  Positioned.fill(
                    child: ClipRRect(
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(16),
                        topRight: Radius.circular(16),
                      ),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 8.0, sigmaY: 8.0),
                        child: Container(
                          decoration: BoxDecoration(
                            color: AppColors.primary.withValues(alpha: 0.25),
                            borderRadius: const BorderRadius.only(
                              topLeft: Radius.circular(16),
                              topRight: Radius.circular(16),
                            ),
                          ),
                          child: Center(
                            child: AnimatedBuilder(
                              animation: _animationController,
                              builder: (context, child) {
                                return Transform.scale(
                                  scale: _scaleAnimation.value,
                                  child: Opacity(
                                    opacity: _opacityAnimation.value,
                                    child: _buildQuantityControls(),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                _buildVegIndicator(),

                // **VISUAL INDICATORS - animated TAP / Unavailable badge**
                if (isUnavailable)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.grey[800]!.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text(
                        'Unavailable',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  )
                else if (!showMemoryBlur && widget.canOrder)
                  const Positioned(
                    top: 8,
                    right: 8,
                    child: _SubtleTappingBadge(),
                  ),

                if (showMemoryBlur && widget.canOrder)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => _showRemoveDialog(context),
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.5),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.delete_outline_rounded,
                            color: Colors.white,
                            size: 18,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),

          // **INFO SECTION**
          Expanded(
            flex: 2,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Tooltip(
                    message: widget.name,
                    triggerMode: TooltipTriggerMode.tap,
                    decoration: BoxDecoration(
                      color: AppColors.textPrimary.withValues(alpha: 0.95),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    margin: const EdgeInsets.symmetric(horizontal: 16),
                    showDuration: const Duration(seconds: 3),
                    textStyle: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                    child: Text(
                      widget.name,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                        color:
                            showMemoryBlur
                                ? AppColors.primary
                                : AppColors.textPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(height: 2),
                  if (widget.description != null &&
                      widget.description!.trim().isNotEmpty) ...[
                    Expanded(
                      child: Text(
                        widget.description!,
                        style: TextStyle(
                          fontSize: 10.5,
                          color:
                              showMemoryBlur
                                  ? AppColors.primary.withValues(alpha: 0.7)
                                  : AppColors.textSecondary,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(height: 4),
                  ] else ...[
                    const Spacer(),
                  ],
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                widget.price.toCurrencyInt(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.primary,
                                ),
                              ),
                            ),
                            if (widget.originalPrice != null &&
                                widget.originalPrice! > widget.price) ...[
                              const SizedBox(width: 6),
                              Text(
                                widget.originalPrice!.toCurrencyInt(),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  decoration: TextDecoration.lineThrough,
                                  color: Colors.grey[500],
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (widget.hasOptions && widget.isAvailable)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primary.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            'Customise',
                            style: TextStyle(
                              fontSize: 9.5,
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
          ),
        ],
      ),
      ),
    );
  }

  Widget _buildQuantityControls() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.2),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildControlButton(
            icon: Icons.remove,
            onPressed: _handleRemove,
            color: Colors.red[600]!,
          ),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 5),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(14),
            ),
            child: SizedBox(
              width: 38,
              child: TextField(
                controller: _quantityController,
                focusNode: _focusNode,
                readOnly: widget.hasOptions,
                showCursor: !widget.hasOptions,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
                cursorColor: AppColors.primary,
                cursorWidth: 2.0,
                cursorRadius: const Radius.circular(1.0),
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  filled: false,
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(vertical: 2),
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(2),
                  _QuantityInputFormatter(),
                ],
                onTap: () {
                  _quantityController.selection = TextSelection(
                    baseOffset: 0,
                    extentOffset: _quantityController.text.length,
                  );
                },
                onChanged: _handleQuantityChanged,
              ),
            ),
          ),
          _buildControlButton(
            icon: Icons.add,
            onPressed: _handleAdd,
            color: Colors.green[600]!,
          ),
        ],
      ),
    );
  }

  Widget _buildControlButton({
    required IconData icon,
    required VoidCallback onPressed,
    required Color color,
  }) {
    return GestureDetector(
      onTap: onPressed,
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        child: Icon(icon, color: Colors.white, size: 14),
      ),
    );
  }

  Widget _buildMenuItemImage(String imageUrl) {
    String cleanImageUrl = imageUrl;
    if (imageUrl.contains('https://') &&
        imageUrl.indexOf('https://') != imageUrl.lastIndexOf('https://')) {
      cleanImageUrl = imageUrl.substring(imageUrl.lastIndexOf('https://'));
    }

    return CachedNetworkImage(
      imageUrl: cleanImageUrl,
      placeholder:
          (context, url) => Container(
            color: Colors.grey[100],
            child: const Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppColors.primary,
              ),
            ),
          ),
      errorWidget:
          (context, url, error) => Container(
            color: Colors.grey[100],
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.restaurant_menu, color: Colors.grey[400], size: 30),
                const SizedBox(height: 4),
                Text(
                  'Image\nUnavailable',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 10, color: Colors.grey[500]),
                ),
              ],
            ),
          ),
      fit: BoxFit.cover,
      height: double.infinity,
      width: double.infinity,
    );
  }

  Widget _buildVegIndicator() {
    return Positioned(
      top: 8,
      left: 8,
      child: Container(
        width: 18,
        height: 18,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(3),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.1),
              blurRadius: 3,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Stack(
          children: [
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                border: Border.all(
                  color:
                      widget.isVeg
                          ? const Color(0xFF4CAF50)
                          : const Color(0xFF8D6E63),
                  width: 1.5,
                ),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Center(
              child:
                  widget.isVeg
                      ? Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: Color(0xFF4CAF50),
                          shape: BoxShape.circle,
                        ),
                      )
                      : SizedBox(
                        width: 8,
                        height: 8,
                        child: CustomPaint(
                          painter: TrianglePainter(
                            color: const Color(0xFF8D6E63),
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

class TrianglePainter extends CustomPainter {
  final Color color;

  TrianglePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint =
        Paint()
          ..color = color
          ..style = PaintingStyle.fill;

    final path = Path();
    path.moveTo(size.width * 0.5, 0);
    path.lineTo(0, size.height);
    path.lineTo(size.width, size.height);
    path.close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(CustomPainter oldDelegate) => false;
}

class _SubtleTappingBadge extends StatefulWidget {
  const _SubtleTappingBadge();

  @override
  State<_SubtleTappingBadge> createState() => _SubtleTappingBadgeState();
}

class _SubtleTappingBadgeState extends State<_SubtleTappingBadge>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulseController;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);

    _scaleAnimation = Tween<double>(begin: 0.92, end: 1.08).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScaleTransition(
      scale: _scaleAnimation,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: AppColors.primary,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: AppColors.primary.withValues(alpha: 0.35),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.touch_app_rounded, color: Colors.white, size: 12),
            SizedBox(width: 4),
            Text(
              'TAP',
              style: TextStyle(
                color: Colors.white,
                fontSize: 9.5,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuantityInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var newText = newValue.text;
    // Strip leading zeros if more than 1 character (e.g. "05" -> "5")
    if (newText.length > 1 && newText.startsWith('0')) {
      newText = newText.replaceFirst(RegExp(r'^0+'), '');
      if (newText.isEmpty) newText = '0';
      return TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: newText.length),
      );
    }
    return newValue;
  }
}
