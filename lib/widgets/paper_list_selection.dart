import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';

/// Paper-native selectable list row.
///
/// Unselected rows rest directly on the page paper. Selected rows become
/// distinct, crisp paper slips with a quiet ink border and a clean outer
/// vertical margin so consecutive selected items never bleed together.
///
/// Supports tactile press-charge feedback (gentle `0.982x` dip + left-to-right
/// bottom charge bar), dashed paper slots while carried, and an active bottom
/// accent bar on elevated drag avatars — allocating zero [AnimationController]s
/// on idle rows.
class PaperSelectableRow extends StatefulWidget {
  const PaperSelectableRow({
    required this.selected,
    required this.child,
    this.dropTarget = false,
    this.elevated = false,
    this.ghost = false,
    this.pressing = false,
    this.charging = false,
    this.chargeBarLit = false,
    this.chargeBarDanger = false,
    this.slotPlaceholder = false,
    this.onTap,
    this.onLongPress,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
    super.key,
  });

  final bool selected;
  final bool dropTarget;
  final bool elevated;
  final bool ghost;

  /// True during the 70ms..280ms tactile press-charge window before lift.
  final bool pressing;

  /// True when the bottom accent charge bar should sweep 0% -> 100%.
  final bool charging;

  /// True when the bottom accent bar should stay lit at 100% (e.g. carried
  /// placeholder slots or the floating drag avatar).
  final bool chargeBarLit;

  /// Turns the bottom accent bar into error crimson when locked over delete.
  final bool chargeBarDanger;

  /// Renders a restrained dashed paper slot in place of the lifted row.
  final bool slotPlaceholder;

  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  State<PaperSelectableRow> createState() => _PaperSelectableRowState();
}

class _PaperSelectableRowState extends State<PaperSelectableRow>
    with SingleTickerProviderStateMixin {
  static const Duration _chargeDuration = Duration(milliseconds: 210);
  static const Duration _releaseDuration = Duration(milliseconds: 140);

  AnimationController? _chargeController;

  void _syncChargeAnimation({required bool wasCharging}) {
    final nowCharging = widget.charging || widget.pressing;
    if (nowCharging == wasCharging) return;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    if (nowCharging) {
      final controller = _chargeController ??= AnimationController(
        vsync: this,
        duration: _chargeDuration,
        reverseDuration: _releaseDuration,
      );
      if (inkMode || reduced) {
        controller.value = 1.0;
      } else {
        controller.duration = MoyueMotion.duration(context, _chargeDuration);
        controller.forward(from: 0.0);
      }
    } else {
      final controller = _chargeController;
      if (controller == null) return;
      if (inkMode || reduced || widget.slotPlaceholder || widget.ghost) {
        controller.value = 0.0;
      } else {
        controller.reverseDuration = MoyueMotion.duration(
          context,
          _releaseDuration,
        );
        controller.reverse();
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.charging || widget.pressing) {
      final controller = _chargeController ??= AnimationController(
        vsync: this,
        duration: _chargeDuration,
        reverseDuration: _releaseDuration,
      );
      if (!controller.isAnimating && controller.value == 0.0) {
        final inkMode = MoyueMotion.isInkModeOf(context);
        final reduced = moyueReduceMotionOf(context);
        if (inkMode || reduced) {
          controller.value = 1.0;
        } else {
          controller.duration = MoyueMotion.duration(context, _chargeDuration);
          controller.forward(from: 0.0);
        }
      }
    }
  }

  @override
  void didUpdateWidget(covariant PaperSelectableRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncChargeAnimation(wasCharging: oldWidget.charging || oldWidget.pressing);
  }

  @override
  void dispose() {
    _chargeController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final inkMode = theme.extension<MoyueInkTheme>()?.enabled ?? false;
    final reduced = moyueReduceMotionOf(context);
    final isSlot = widget.slotPlaceholder;
    final isGhost = widget.ghost && !isSlot;

    final Color fillColor;
    if (isSlot) {
      fillColor = inkMode
          ? colors.surfaceContainerHigh
          : colors.onSurface.withValues(alpha: dark ? 0.05 : 0.045);
    } else if (isGhost) {
      fillColor = Colors.transparent;
    } else if (widget.elevated) {
      fillColor = dark || inkMode
          ? colors.surfaceContainerHigh
          : colors.surfaceContainerLowest;
    } else if (widget.dropTarget) {
      fillColor = inkMode
          ? colors.surfaceContainerHigh
          : dark
          ? colors.surfaceContainerHigh
          : colors.surfaceContainerLowest;
    } else if (widget.selected) {
      fillColor = inkMode
          ? colors.surfaceContainerHigh
          : dark
          ? colors.surfaceContainerHigh
          : colors.surfaceContainerLowest;
    } else if (widget.pressing && !inkMode) {
      fillColor = colors.onSurface.withValues(alpha: dark ? 0.06 : 0.045);
    } else {
      fillColor = Colors.transparent;
    }

    final BorderSide borderSide;
    if (isSlot || isGhost) {
      borderSide = BorderSide.none;
    } else if (widget.dropTarget) {
      borderSide = BorderSide(
        color: inkMode ? colors.onSurface : colors.primary,
        width: inkMode ? 1.6 : 1.35,
      );
    } else if (widget.elevated && widget.chargeBarDanger) {
      borderSide = BorderSide(
        color: inkMode ? colors.onSurface : colors.error,
        width: inkMode ? 1.4 : 1.2,
      );
    } else if (widget.selected && widget.pressing) {
      borderSide = BorderSide(
        color: inkMode
            ? colors.onSurface
            : colors.primary.withValues(alpha: 0.65),
        width: inkMode ? 1.2 : 1.0,
      );
    } else if (widget.selected || widget.elevated) {
      borderSide = BorderSide(
        color: inkMode
            ? colors.onSurface
            : colors.onSurface.withValues(alpha: dark ? 0.20 : 0.15),
        width: inkMode ? 1.1 : 0.85,
      );
    } else {
      borderSide = BorderSide.none;
    }

    final radiusValue = inkMode ? 4.0 : 12.0;
    final radius = BorderRadius.circular(radiusValue);
    final barColor = widget.chargeBarDanger && !inkMode
        ? colors.error
        : inkMode
        ? colors.onSurface
        : colors.primary;

    final paddedChild = Padding(padding: widget.padding, child: widget.child);
    final innerChild = isSlot
        ? Opacity(opacity: 0.20, child: paddedChild)
        : paddedChild;

    final interactiveChild = widget.elevated
        ? innerChild
        : InkWell(
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            borderRadius: radius,
            child: innerChild,
          );

    final controller = _chargeController;
    final showStaticBar = widget.chargeBarLit || isSlot;

    Widget barOverlay;
    if (showStaticBar) {
      barOverlay = Positioned(
        left: 12,
        right: 12,
        bottom: 2,
        child: IgnorePointer(
          child: Container(
            key: const ValueKey('paper-row-charge-bar'),
            height: 2.5,
            decoration: BoxDecoration(
              color: barColor.withValues(alpha: isSlot ? 0.72 : 0.85),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      );
    } else if (controller != null) {
      barOverlay = Positioned(
        left: 12,
        right: 12,
        bottom: 2,
        child: IgnorePointer(
          child: AnimatedBuilder(
            animation: controller,
            builder: (context, _) {
              final raw = controller.value;
              if (raw <= 0.001) return const SizedBox.shrink();
              final curved = Curves.easeOutCubic.transform(raw);
              return Opacity(
                opacity: (raw * 2.4).clamp(0.0, 0.85),
                child: Transform(
                  alignment: Alignment.centerLeft,
                  transform: Matrix4.diagonal3Values(
                    0.04 + 0.96 * curved,
                    1.0,
                    1.0,
                  ),
                  child: Container(
                    key: const ValueKey('paper-row-charge-bar'),
                    height: 2.5,
                    decoration: BoxDecoration(
                      color: barColor,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
    } else {
      barOverlay = const SizedBox.shrink();
    }

    Widget surface = Material(
      animationDuration: widget.elevated
          ? Duration.zero
          : moyueMotionDuration(context, const Duration(milliseconds: 180)),
      color: fillColor,
      elevation: widget.elevated && !inkMode ? 7 : 0,
      shadowColor: widget.chargeBarDanger && !inkMode
          ? colors.error.withValues(alpha: 0.24)
          : Colors.black.withValues(alpha: 0.16),
      shape: RoundedRectangleBorder(borderRadius: radius, side: borderSide),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          interactiveChild,
          if (showStaticBar || controller != null) barOverlay,
        ],
      ),
    );

    if (isSlot) {
      surface = CustomPaint(
        foregroundPainter: _DashedSlotBorderPainter(
          color: inkMode
              ? colors.onSurface.withValues(alpha: 0.65)
              : colors.onSurface.withValues(alpha: dark ? 0.24 : 0.20),
          radius: radiusValue,
          strokeWidth: inkMode ? 1.1 : 1.2,
        ),
        child: surface,
      );
    }

    if (controller != null && !widget.elevated && !inkMode && !reduced) {
      surface = AnimatedBuilder(
        animation: controller,
        child: surface,
        builder: (context, built) {
          final raw = controller.value;
          if (raw <= 0.001 || isSlot) return built!;
          final dipT = Curves.easeOutCubic.transform(
            (raw * 2.0).clamp(0.0, 1.0),
          );
          final scale = 1.0 - 0.018 * dipT;
          return Transform.scale(scale: scale, child: built);
        },
      );
    }

    return Padding(
      padding: widget.elevated
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(vertical: 3),
      child: surface,
    );
  }
}

class _DashedSlotBorderPainter extends CustomPainter {
  const _DashedSlotBorderPainter({
    required this.color,
    required this.radius,
    required this.strokeWidth,
  });

  final Color color;
  final double radius;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final inset = strokeWidth * 0.5;
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        inset,
        inset,
        size.width - strokeWidth,
        size.height - strokeWidth,
      ),
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    const dashLength = 5.0;
    const gapLength = 4.0;
    for (final ui.PathMetric metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = (distance + dashLength).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + gapLength;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedSlotBorderPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.radius != radius ||
      oldDelegate.strokeWidth != strokeWidth;
}

/// Two-stage trailing selection mark slot:
/// - Stage 1 (0ms..210ms on enter): smoothly expands trailing width (`0 -> 31`)
///   so row content glides cleanly to the left to open space.
/// - Stage 2 (85ms..280ms on enter): circular [PaperSelectionMark] blooms in
///   with a crisp scale + slight inward slide.
/// - Reverse on exit: mark fades/shrinks out first, then content glides back.
///
/// Allocates zero [AnimationController]s when initially hidden at rest.
class PaperSelectionMarkSlot extends StatefulWidget {
  const PaperSelectionMarkSlot({
    required this.visible,
    required this.selected,
    super.key,
  });

  final bool visible;
  final bool selected;

  @override
  State<PaperSelectionMarkSlot> createState() => _PaperSelectionMarkSlotState();
}

class _PaperSelectionMarkSlotState extends State<PaperSelectionMarkSlot>
    with SingleTickerProviderStateMixin {
  static const Duration _enterDuration = Duration(milliseconds: 280);
  static const Duration _exitDuration = Duration(milliseconds: 210);
  static const double _slotWidth = 31.0;

  AnimationController? _controller;
  bool _initialized = false;

  AnimationController _ensureController({required double initialValue}) {
    return _controller ??= AnimationController(
      vsync: this,
      value: initialValue,
      duration: _enterDuration,
      reverseDuration: _exitDuration,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    if (widget.visible) {
      _ensureController(initialValue: 1.0);
    }
  }

  @override
  void didUpdateWidget(covariant PaperSelectionMarkSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible == widget.visible) return;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    final controller = _ensureController(
      initialValue: oldWidget.visible ? 1.0 : 0.0,
    );
    if (inkMode) {
      controller.value = widget.visible ? 1.0 : 0.0;
      return;
    }
    if (reduced) {
      controller.duration = MoyueMotion.reducedFade;
      controller.reverseDuration = MoyueMotion.reducedFade;
    } else {
      controller.duration = MoyueMotion.duration(context, _enterDuration);
      controller.reverseDuration = MoyueMotion.duration(context, _exitDuration);
    }
    if (widget.visible) {
      controller.forward();
    } else {
      controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) {
      if (!widget.visible) return const SizedBox.shrink();
      return SizedBox(
        width: _slotWidth,
        child: Align(
          alignment: Alignment.centerRight,
          child: PaperSelectionMark(
            selected: widget.selected,
            animateMount: false,
          ),
        ),
      );
    }
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    final mark = PaperSelectionMark(
      selected: widget.selected,
      animateMount: false,
    );
    return AnimatedBuilder(
      animation: controller,
      child: mark,
      builder: (context, builtMark) {
        final v = controller.value;
        if (v <= 0.001) return const SizedBox.shrink();
        if (inkMode) {
          return SizedBox(
            width: _slotWidth,
            child: Align(alignment: Alignment.centerRight, child: builtMark),
          );
        }
        // Stage 1: content glides left (0.0 -> 0.75)
        final spaceT = reduced
            ? 1.0
            : Curves.easeOutCubic.transform((v / 0.75).clamp(0.0, 1.0));
        // Stage 2: mark blooms in (0.30 -> 1.0)
        final markRaw = reduced
            ? v
            : ((v - 0.30) / 0.70).clamp(0.0, 1.0);
        final markOpacity = Curves.easeOut.transform(markRaw);
        final markScale = reduced
            ? 1.0
            : 0.58 + 0.42 * Curves.easeOutBack.transform(markRaw);
        final markDx = reduced
            ? 0.0
            : 8.0 * (1.0 - Curves.easeOutCubic.transform(markRaw));
        return ClipRect(
          child: SizedBox(
            width: _slotWidth * spaceT,
            height: 24,
            child: OverflowBox(
              alignment: Alignment.centerRight,
              minWidth: _slotWidth,
              maxWidth: _slotWidth,
              minHeight: 24,
              maxHeight: 24,
              child: Align(
                alignment: Alignment.centerRight,
                child: Opacity(
                  opacity: markOpacity.clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(markDx, 0),
                    child: Transform.scale(
                      scale: markScale.clamp(0.0, 1.2),
                      child: builtMark,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Restrained ink-on-paper selection mark shown in multi-select mode.
class PaperSelectionMark extends StatelessWidget {
  const PaperSelectionMark({
    required this.selected,
    this.animateMount = true,
    super.key,
  });

  final bool selected;
  final bool animateMount;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    final duration = inkMode
        ? Duration.zero
        : reduced
        ? MoyueMotion.reducedFade
        : MoyueMotion.duration(context, const Duration(milliseconds: 180));
    final circle = AnimatedContainer(
      duration: duration,
      curve: MoyueMotion.inPlaceCurve,
      width: 19,
      height: 19,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? colors.onSurface : Colors.transparent,
        border: Border.all(
          color: selected
              ? colors.onSurface
              : colors.outlineVariant.withValues(alpha: 0.9),
          width: 1.2,
        ),
      ),
      child: AnimatedScale(
        scale: selected ? 1.0 : 0.0,
        duration: inkMode || reduced ? Duration.zero : duration,
        curve: MoyueMotion.continuityCurve,
        child: selected
            ? Icon(Icons.check_rounded, size: 12.5, color: colors.surface)
            : const SizedBox.shrink(),
      ),
    );
    if (!animateMount || inkMode || reduced) return circle;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.78, end: 1.0),
      duration: duration,
      curve: MoyueMotion.continuityCurve,
      builder: (context, enterScale, child) =>
          Transform.scale(scale: enterScale, child: child),
      child: circle,
    );
  }
}
