import 'package:flutter/material.dart';

/// Shared FSSAI-style vegetarian / non-vegetarian dietary badge using the
/// menu's exact brand colors:
/// - Veg: `#4CAF50` square outline with circle dot
/// - Non-veg: `#8D6E63` square outline with triangle mark
class VegNonVegIndicator extends StatelessWidget {
  static const Color vegColor = Color(0xFF4CAF50);
  static const Color nonVegColor = Color(0xFF8D6E63);

  final bool isVeg;
  final double size;
  final bool showShadow;
  final Color? backgroundColor;

  const VegNonVegIndicator({
    super.key,
    required this.isVeg,
    this.size = 18,
    this.showShadow = false,
    this.backgroundColor = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    final color = isVeg ? vegColor : nonVegColor;
    final markSize = size * (8 / 18);
    final borderRadius = size <= 14 ? 2.5 : 3.0;
    final innerBorderRadius = size <= 14 ? 1.5 : 2.0;

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow:
            showShadow
                ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.12),
                    blurRadius: 3,
                    offset: const Offset(0, 1),
                  ),
                ]
                : null,
      ),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(
            color: color,
            width: size <= 14 ? 1.2 : 1.5,
          ),
          borderRadius: BorderRadius.circular(innerBorderRadius),
        ),
        child: Center(
          child:
              isVeg
                  ? Container(
                    width: markSize,
                    height: markSize,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  )
                  : SizedBox(
                    width: markSize,
                    height: markSize,
                    child: CustomPaint(
                      painter: TrianglePainter(color: color),
                    ),
                  ),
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

    final path =
        Path()
          ..moveTo(size.width * 0.5, 0)
          ..lineTo(0, size.height)
          ..lineTo(size.width, size.height)
          ..close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant TrianglePainter oldDelegate) =>
      oldDelegate.color != color;
}
