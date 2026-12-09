import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Soft feathered scrim along the top edge of native readers up into the status
/// bar. Transitions from completely transparent at the bottom to a light veil
/// near the status bar, weighted slightly heavier toward the left and right
/// edges while keeping the center airy so scrolling prose exits gracefully.
class ReaderTopEdgeScrim extends StatelessWidget {
  const ReaderTopEdgeScrim({
    required this.surfaceColor,
    required this.topPadding,
    this.extraHeight = 64,
    super.key,
  });

  final Color surfaceColor;
  final double topPadding;
  final double extraHeight;

  /// Resolves the feathered scrim tint so both light and dark readers show a
  /// clear, soft transition from the page surface up into the status bar.
  static Color resolveScrimColor(Color surfaceColor) {
    final isDark =
        ThemeData.estimateBrightnessForColor(surfaceColor) == Brightness.dark;
    return isDark
        ? Color.lerp(surfaceColor, Colors.black, 0.90)!
        : Color.lerp(surfaceColor, Colors.white, 0.72)!;
  }

  @override
  Widget build(BuildContext context) {
    final totalHeight = math.max(0.0, topPadding + extraHeight);
    if (totalHeight <= 0) return const SizedBox.shrink();
    final isDark =
        ThemeData.estimateBrightnessForColor(surfaceColor) == Brightness.dark;
    final scrimColor = resolveScrimColor(surfaceColor);
    return IgnorePointer(
      child: SizedBox(
        height: totalHeight,
        width: double.infinity,
        child: CustomPaint(
          key: const ValueKey('reader-top-edge-scrim'),
          painter: _ReaderTopEdgeScrimPainter(
            scrimColor: scrimColor,
            isDark: isDark,
          ),
        ),
      ),
    );
  }
}

class _ReaderTopEdgeScrimPainter extends CustomPainter {
  const _ReaderTopEdgeScrimPainter({
    required this.scrimColor,
    required this.isDark,
  });

  final Color scrimColor;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;

    // 1. Base vertical feather: transparent at the bottom, light airy veil
    //    across the center up to the status bar.
    final verticalPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          scrimColor.withValues(alpha: isDark ? 0.82 : 0.46),
          scrimColor.withValues(alpha: isDark ? 0.46 : 0.24),
          scrimColor.withValues(alpha: isDark ? 0.16 : 0.08),
          scrimColor.withValues(alpha: 0),
        ],
        stops: const [0.0, 0.36, 0.68, 1.0],
      ).createShader(rect);
    canvas.drawRect(rect, verticalPaint);

    // 2. Left & right corner elliptical radial veils: noticeably richer near
    //    both screen edges while keeping the center passage lighter.
    final horizontalRadius = math.max(size.width * 0.46, size.height * 1.15);
    final verticalScale = (size.height * 0.96) / horizontalRadius;
    if (horizontalRadius <= 0 || verticalScale <= 0) return;

    void paintCorner(double centerX) {
      canvas.save();
      canvas.scale(1.0, verticalScale);
      final scaledHeight = size.height / verticalScale;
      final cornerPaint = Paint()
        ..shader = RadialGradient(
          colors: [
            scrimColor.withValues(alpha: isDark ? 0.48 : 0.44),
            scrimColor.withValues(alpha: isDark ? 0.24 : 0.22),
            scrimColor.withValues(alpha: isDark ? 0.07 : 0.06),
            scrimColor.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.48, 0.78, 1.0],
        ).createShader(
          Rect.fromCircle(
            center: Offset(centerX, 0),
            radius: horizontalRadius,
          ),
        );
      canvas.drawRect(
        Rect.fromLTWH(0, 0, size.width, scaledHeight),
        cornerPaint,
      );
      canvas.restore();
    }

    paintCorner(0);
    paintCorner(size.width);
  }

  @override
  bool shouldRepaint(_ReaderTopEdgeScrimPainter oldDelegate) =>
      oldDelegate.scrimColor != scrimColor || oldDelegate.isDark != isDark;
}
