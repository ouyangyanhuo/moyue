import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';

/// Calculated result for a single Ink Mode page turn.
typedef InkPageTurnPlan = ({double targetPixels, double guideY, int direction});

/// Visual anchor state rendered by [InkPageTurnGuideOverlay].
typedef InkPageTurnGuide = ({double y, int direction});

/// The page indicator and the actual jump must use the same reading overlap.
double inkPageTurnStep(double height, double textScale) {
  final usable = math.max(120.0, height);
  // Keep about 2.5 lines in common, capped at 35% on short screens.
  final overlap = math.min(
    math.max(64.0, 78.0 * textScale.clamp(0.8, 1.6)),
    usable * 0.35,
  );
  return math.max(96.0, usable - overlap);
}

/// Computes a viewport-aware Ink Mode page step that excludes top/bottom chrome
/// obstacles, preserves ~2.5 lines of reading overlap scaled by [textScale],
/// and returns the exact screen Y coordinate where the previous page's edge
/// landed after jumping.
///
/// Returns `null` when the scroll position is already at the boundary.
InkPageTurnPlan? computeInkPageTurnPlan({
  required double currentPixels,
  required double minScrollExtent,
  required double maxScrollExtent,
  required double viewportDimension,
  required double topObstacle,
  required double bottomObstacle,
  required double textScale,
  required int direction,
  double boundaryAllowance = 0,
}) {
  if (direction == 0 || viewportDimension <= 0) return null;
  final dir = direction > 0 ? 1 : -1;
  final visibleTop = topObstacle.clamp(0.0, viewportDimension).toDouble();
  final visibleBottom = math.max(
    visibleTop + 120.0,
    viewportDimension - math.max(0.0, bottomObstacle),
  );
  final desiredStep = inkPageTurnStep(visibleBottom - visibleTop, textScale);
  final boundary = dir > 0 ? maxScrollExtent : minScrollExtent;
  final target =
      (boundary - currentPixels).abs() <= desiredStep + boundaryAllowance
      ? boundary
      : (currentPixels + dir * desiredStep)
            .clamp(minScrollExtent, maxScrollExtent)
            .toDouble();
  final actualDelta = (target - currentPixels).abs();
  if (actualDelta < 1.0) return null;

  // Map the exact pixel that was at the previous screen's trailing edge
  // (bottom edge when paging forward, top edge when paging backward) into the
  // new viewport coordinates. Works accurately even on clamped final pages.
  final rawGuideY = dir > 0
      ? visibleBottom - actualDelta
      : visibleTop + actualDelta;
  final guideY = rawGuideY
      .clamp(visibleTop + 4.0, visibleBottom - 4.0)
      .toDouble();
  return (targetPixels: target, guideY: guideY, direction: dir);
}

/// Manages the transient, zero-animation reading continuation line for Ink Mode.
class InkPageTurnGuideController extends ValueNotifier<InkPageTurnGuide?> {
  InkPageTurnGuideController() : super(null);

  Timer? _hideTimer;

  /// 普通文档与 RSS 共用滚动翻页，页脚高度和进度记录由页面决定。
  bool step(
    ScrollPosition position, {
    required EdgeInsets padding,
    required double footerHeight,
    required double textScale,
    required int direction,
  }) {
    final plan = computeInkPageTurnPlan(
      currentPixels: position.pixels,
      minScrollExtent: position.minScrollExtent,
      maxScrollExtent: position.maxScrollExtent,
      viewportDimension: position.viewportDimension,
      topObstacle: padding.top,
      bottomObstacle: padding.bottom + footerHeight,
      textScale: textScale,
      direction: direction,
    );
    if (plan == null) return false;
    position.jumpTo(plan.targetPixels);
    show(plan);
    return true;
  }

  void show(InkPageTurnPlan plan) {
    _hideTimer?.cancel();
    value = (y: plan.guideY, direction: plan.direction);
    _hideTimer = Timer(const Duration(milliseconds: 1400), () {
      _hideTimer = null;
      value = null;
    });
  }

  void clear() {
    _hideTimer?.cancel();
    _hideTimer = null;
    if (value != null) value = null;
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _hideTimer = null;
    super.dispose();
  }
}

/// Zero-animation e-ink reading continuation hairline drawn at the exact Y
/// where the previous screen's content boundary moved after a page turn.
class InkPageTurnGuideOverlay extends StatelessWidget {
  const InkPageTurnGuideOverlay({
    required this.controller,
    this.horizontalInset = 26,
    super.key,
  });

  final InkPageTurnGuideController controller;
  final double horizontalInset;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurface;
    final markerOnRight = DisplayPreferencesScope.isLeftHandedOf(context);
    return IgnorePointer(
      child: ValueListenableBuilder<InkPageTurnGuide?>(
        valueListenable: controller,
        builder: (context, guide, _) {
          if (guide == null) return const SizedBox.shrink();
          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                key: const ValueKey('ink-page-turn-guide'),
                left: 0,
                right: 0,
                top: guide.y - 6,
                height: 12,
                child: CustomPaint(
                  painter: _InkPageTurnGuidePainter(
                    color: color,
                    horizontalInset: horizontalInset,
                    direction: guide.direction,
                    markerOnRight: markerOnRight,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _InkPageTurnGuidePainter extends CustomPainter {
  const _InkPageTurnGuidePainter({
    required this.color,
    required this.horizontalInset,
    required this.direction,
    this.markerOnRight = false,
  });

  final Color color;
  final double horizontalInset;
  final int direction;
  final bool markerOnRight;

  @override
  void paint(Canvas canvas, Size size) {
    final centerY = size.height / 2;
    final startX = horizontalInset.clamp(12.0, size.width / 3);
    final endX = math.max(startX, size.width - startX);

    // Crisp dashed ink hairline across the reading column.
    final linePaint = Paint()
      ..color = color.withValues(alpha: 0.42)
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;
    const dash = 4.0;
    const gap = 4.0;
    var x = startX;
    while (x < endX) {
      final nextX = math.min(x + dash, endX);
      canvas.drawLine(Offset(x, centerY), Offset(nextX, centerY), linePaint);
      x += dash + gap;
    }

    // Small directional pointer on the left margin showing where unread text
    // continues (downward for next page, upward for previous page).
    final markerPaint = Paint()
      ..color = color.withValues(alpha: 0.78)
      ..style = PaintingStyle.fill;
    final tipX = markerOnRight
        ? math.min(size.width - 6.0, endX + 9.0)
        : math.max(6.0, startX - 9.0);
    final marker = Path();
    if (direction > 0) {
      marker
        ..moveTo(tipX - 3.5, centerY - 2.5)
        ..lineTo(tipX + 3.5, centerY - 2.5)
        ..lineTo(tipX, centerY + 3.0)
        ..close();
    } else {
      marker
        ..moveTo(tipX - 3.5, centerY + 2.5)
        ..lineTo(tipX + 3.5, centerY + 2.5)
        ..lineTo(tipX, centerY - 3.0)
        ..close();
    }
    canvas.drawPath(marker, markerPaint);
  }

  @override
  bool shouldRepaint(covariant _InkPageTurnGuidePainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.horizontalInset != horizontalInset ||
      oldDelegate.direction != direction ||
      oldDelegate.markerOnRight != markerOnRight;
}
