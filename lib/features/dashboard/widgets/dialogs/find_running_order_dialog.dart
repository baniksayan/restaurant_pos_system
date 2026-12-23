import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:restaurant_pos_system/core/constants/app_assets.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/core/utils/guid_helper.dart';
import 'package:restaurant_pos_system/data/remote/api_service.dart';

/// Branded search modal for `Order/GetRunningTableSearch`, styled with the
/// recolored `whizeats_running_order_illustration.svg` hero illustration,
/// floating close button, search input, primary gradient CTA, and subtle
/// bottom waves.
class FindRunningOrderDialog extends StatefulWidget {
  final int outletId;
  final Future<void> Function(Map<String, dynamic> orderData) onOpenOrder;

  const FindRunningOrderDialog({
    super.key,
    required this.outletId,
    required this.onOpenOrder,
  });

  static Future<void> show(
    BuildContext context, {
    required int outletId,
    required Future<void> Function(Map<String, dynamic> orderData) onOpenOrder,
  }) {
    return showDialog<void>(
      context: context,
      barrierColor: AppColors.textPrimary.withValues(alpha: 0.42),
      builder: (_) => FindRunningOrderDialog(
        outletId: outletId,
        onOpenOrder: onOpenOrder,
      ),
    );
  }

  @override
  State<FindRunningOrderDialog> createState() => _FindRunningOrderDialogState();
}

class _FindRunningOrderDialogState extends State<FindRunningOrderDialog> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  Map<String, dynamic>? _foundOrder;
  String? _statusMsg;
  bool _searching = false;
  bool _opening = false;
  bool _isFocused = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(() {
      if (!mounted) return;
      setState(() => _isFocused = _focusNode.hasFocus);
    });
    _controller.addListener(() {
      if (!mounted) return;
      setState(() {});
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _runSearch() async {
    final q = _controller.text.trim();
    if (q.isEmpty) {
      setState(() {
        _foundOrder = null;
        _statusMsg = 'Please enter a guest name or order token.';
      });
      _focusNode.requestFocus();
      return;
    }

    FocusScope.of(context).unfocus();
    HapticFeedback.lightImpact();

    setState(() {
      _searching = true;
      _statusMsg = null;
      _foundOrder = null;
    });

    final res = await ApiService.getRunningTableSearch(
      searchString: q,
      outletId: widget.outletId,
    );

    if (!mounted) return;
    final data = res?['data'];
    final dataMap =
        data is Map<String, dynamic>
            ? data
            : (data is Map ? Map<String, dynamic>.from(data) : null);
    final foundId = (dataMap?['orderId'] ?? '').toString().trim();

    setState(() {
      _searching = false;
      if (dataMap != null &&
          foundId.isNotEmpty &&
          !GuidHelper.isNullOrEmpty(foundId)) {
        _foundOrder = dataMap;
      } else {
        _statusMsg = 'No running order found for "$q".';
      }
    });
  }

  Future<void> _handleOpenOrder() async {
    final data = _foundOrder;
    if (data == null || _opening) return;

    HapticFeedback.lightImpact();
    setState(() => _opening = true);
    Navigator.of(context).pop();
    await widget.onOpenOrder(data);
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final maxDialogWidth = screenWidth < 460 ? screenWidth * 0.92 : 390.0;

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxDialogWidth),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: Container(
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFFFFFFFF), Color(0xFFF6F7FF)],
              ),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.9),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.textPrimary.withValues(alpha: 0.16),
                  blurRadius: 32,
                  offset: const Offset(0, 14),
                ),
              ],
            ),
            child: Stack(
              children: [
                // Subtle bottom layered waves in brand indigo tones
                const Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 64,
                  child: IgnorePointer(
                    child: CustomPaint(painter: _BottomWavePainter()),
                  ),
                ),

                // Main scrollable content
                SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 22, 22, 26),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 6),

                      // Hero SVG Illustration
                      Center(
                        child: SvgPicture.asset(
                          AppAssets.runningOrderIllustration,
                          width: 226,
                          fit: BoxFit.contain,
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Title
                      const Text(
                        'Find Running Order',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                          letterSpacing: -0.4,
                          height: 1.15,
                        ),
                      ),
                      const SizedBox(height: 8),

                      // Subtitle
                      const Text(
                        'Search by guest name or order token\nto open a running order.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: AppColors.textSecondary,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 20),

                      // Search Input
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color:
                                _isFocused
                                    ? AppColors.primary
                                    : AppColors.primaryLight.withValues(
                                      alpha: 0.45,
                                    ),
                            width: _isFocused ? 1.6 : 1.2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.primary.withValues(
                                alpha: _isFocused ? 0.14 : 0.06,
                              ),
                              blurRadius: _isFocused ? 14 : 10,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: TextField(
                          controller: _controller,
                          focusNode: _focusNode,
                          textInputAction: TextInputAction.search,
                          onSubmitted: (_) => _runSearch(),
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                          decoration: InputDecoration(
                            hintText: 'Guest name or token',
                            hintStyle: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: AppColors.textHint,
                            ),
                            prefixIcon: const Icon(
                              Icons.search_rounded,
                              color: AppColors.textPrimary,
                              size: 22,
                            ),
                            suffixIcon:
                                _controller.text.isNotEmpty
                                    ? IconButton(
                                      onPressed: () {
                                        _controller.clear();
                                        setState(() {
                                          _statusMsg = null;
                                          _foundOrder = null;
                                        });
                                      },
                                      icon: const Icon(
                                        Icons.cancel_rounded,
                                        size: 18,
                                        color: AppColors.textHint,
                                      ),
                                    )
                                    : null,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 14,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Primary Gradient CTA
                      _buildSearchButton(),

                      // Status / Empty Message
                      if (_statusMsg != null) ...[
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.warning.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: AppColors.warning.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.info_outline_rounded,
                                size: 17,
                                color: AppColors.warning,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _statusMsg!,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      // Found Order Result Card
                      if (_foundOrder != null) ...[
                        const SizedBox(height: 14),
                        _buildFoundOrderCard(_foundOrder!),
                      ],
                    ],
                  ),
                ),

                // Top-Right Floating Close Button
                Positioned(
                  top: 14,
                  right: 14,
                  child: Material(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    shape: const CircleBorder(),
                    child: InkWell(
                      onTap: () => Navigator.of(context).pop(),
                      customBorder: const CircleBorder(),
                      child: Container(
                        width: 34,
                        height: 34,
                        alignment: Alignment.center,
                        child: const Icon(
                          Icons.close_rounded,
                          size: 19,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSearchButton() {
    return Container(
      height: 50,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [AppColors.primary, AppColors.primaryDark],
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.32),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: _searching ? null : _runSearch,
          borderRadius: BorderRadius.circular(16),
          child: Center(
            child:
                _searching
                    ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.3,
                        color: Colors.white,
                      ),
                    )
                    : const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Search Running Order',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                            letterSpacing: 0.1,
                          ),
                        ),
                        SizedBox(width: 8),
                        Icon(
                          Icons.arrow_forward_rounded,
                          size: 19,
                          color: Colors.white,
                        ),
                      ],
                    ),
          ),
        ),
      ),
    );
  }

  Widget _buildFoundOrderCard(Map<String, dynamic> order) {
    final channelName = (order['channelName'] ?? 'Channel').toString().trim();
    final channelType = (order['channelType'] ?? '').toString().trim();
    final orderIdentifier =
        (order['orderIdentifier'] ?? '').toString().trim();
    final customerName = (order['customerName'] ?? '').toString().trim();
    final waiterName = (order['waiterName'] ?? '').toString().trim();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.primary.withValues(alpha: 0.32),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.receipt_long_rounded,
                  size: 18,
                  color: AppColors.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      channelName,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    if (channelType.isNotEmpty)
                      Text(
                        channelType,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.primary,
                        ),
                      ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.success.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  'Running',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.success,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.cardBackground,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (orderIdentifier.isNotEmpty)
                  Text(
                    'Token: $orderIdentifier',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                if (customerName.isNotEmpty) ...[
                  if (orderIdentifier.isNotEmpty) const SizedBox(height: 2),
                  Text(
                    'Guest: $customerName',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
                if (waiterName.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    'Server: $waiterName',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 40,
            child: ElevatedButton.icon(
              onPressed: _opening ? null : _handleOpenOrder,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary.withValues(alpha: 0.12),
                foregroundColor: AppColors.primaryDark,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.open_in_new_rounded, size: 17),
              label: const Text(
                'Open Order',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BottomWavePainter extends CustomPainter {
  const _BottomWavePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final backWave =
        Path()
          ..moveTo(0, size.height * 0.48)
          ..quadraticBezierTo(
            size.width * 0.24,
            size.height * 0.12,
            size.width * 0.52,
            size.height * 0.44,
          )
          ..quadraticBezierTo(
            size.width * 0.78,
            size.height * 0.74,
            size.width,
            size.height * 0.2,
          )
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close();

    final frontWave =
        Path()
          ..moveTo(0, size.height * 0.65)
          ..quadraticBezierTo(
            size.width * 0.28,
            size.height * 0.96,
            size.width * 0.62,
            size.height * 0.52,
          )
          ..quadraticBezierTo(
            size.width * 0.84,
            size.height * 0.26,
            size.width,
            size.height * 0.56,
          )
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close();

    canvas.drawPath(
      backWave,
      Paint()..color = AppColors.primaryLight.withValues(alpha: 0.18),
    );
    canvas.drawPath(
      frontWave,
      Paint()..color = AppColors.primary.withValues(alpha: 0.12),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
