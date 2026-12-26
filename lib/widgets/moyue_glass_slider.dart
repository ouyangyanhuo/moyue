import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

/// Moyue's unified Liquid Glass slider backed by `prism_ui`.
///
/// At rest, renders a crisp pill/circle thumb centered cleanly on the track
/// centerline. While pressed or dragged, the thumb swells and lifts into a
/// clear refractive glass droplet ([prism.LiquidGlassStyle.lens]) with
/// specular rim highlights, matching iOS 26/27 sliders. In Ink Mode, renders
/// a flat high-contrast bordered thumb with zero blur or motion.
class MoyueGlassSlider extends StatefulWidget {
  const MoyueGlassSlider({
    required this.value,
    required this.onChanged,
    this.onChangeStart,
    this.onChangeEnd,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    this.label,
    this.semanticFormatterCallback,
    this.activeColor,
    this.inactiveColor,
    this.thumbColor = Colors.white,
    this.trackHeight = 6.0,
    this.thumbRadius = 14.0,
    this.height,
    super.key,
  });

  final double value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;
  final double min;
  final double max;
  final int? divisions;
  final String? label;
  final String Function(double value)? semanticFormatterCallback;
  final Color? activeColor;
  final Color? inactiveColor;
  final Color thumbColor;
  final double trackHeight;
  final double thumbRadius;
  final double? height;

  @override
  State<MoyueGlassSlider> createState() => _MoyueGlassSliderState();
}

class _MoyueGlassSliderState extends State<MoyueGlassSlider>
    with SingleTickerProviderStateMixin {
  late final AnimationController _liftController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
    reverseDuration: const Duration(milliseconds: 220),
  );
  late final CurvedAnimation _lift = CurvedAnimation(
    parent: _liftController,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInOutCubic,
  );

  bool _dragging = false;
  double? _lastDragValue;
  bool _isRtl = false;
  bool _reduceMotion = false;

  bool get _enabled => widget.onChanged != null;
  double get _span => widget.max - widget.min;
  double get _effectiveValue => _dragging ? (_lastDragValue ?? widget.value) : widget.value;
  double get _normalized => _span <= 0
      ? 0.0
      : ((_effectiveValue - widget.min) / _span).clamp(0.0, 1.0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isRtl = Directionality.of(context) == TextDirection.rtl;
    _reduceMotion = moyueReduceMotionOf(context);
  }

  @override
  void dispose() {
    _dragging = false;
    _lift.dispose();
    _liftController.dispose();
    super.dispose();
  }

  double _snap(double normalized) {
    final clamped = normalized.clamp(0.0, 1.0);
    final divs = widget.divisions;
    final snapped = divs == null || divs <= 0
        ? clamped
        : (clamped * divs).round() / divs;
    return widget.min + snapped * _span;
  }

  double _normalizedFromDx(double dx, double width, double inset) {
    final trackSpan = math.max(1.0, width - inset * 2);
    final raw = (dx - inset) / trackSpan;
    return _isRtl ? 1.0 - raw : raw;
  }

  void _beginInteraction(double localDx, double width, double inset) {
    if (!mounted || !_enabled) return;
    final next = _snap(_normalizedFromDx(localDx, width, inset));
    if (_dragging) {
      _updateInteraction(localDx, width, inset);
      return;
    }
    _dragging = true;
    if (_reduceMotion) {
      _liftController.value = 1.0;
    } else {
      _liftController.forward();
    }
    setState(() => _lastDragValue = next);
    widget.onChangeStart?.call(next);
    if (mounted && next != widget.value) {
      widget.onChanged?.call(next);
    }
  }

  void _updateInteraction(double localDx, double width, double inset) {
    if (!mounted || !_enabled) return;
    final next = _snap(_normalizedFromDx(localDx, width, inset));
    if (next != _lastDragValue) {
      setState(() => _lastDragValue = next);
    }
    if (mounted && next != widget.value) {
      widget.onChanged?.call(next);
    }
  }

  void _endInteraction() {
    if (!_dragging) return;
    _dragging = false;
    // GestureRecognizer.dispose() may invoke onHorizontalDragCancel while this
    // widget is deactivating/disposing; never touch context or setState then.
    if (!mounted) return;
    if (_reduceMotion) {
      _liftController.value = 0.0;
    } else {
      _liftController.reverse();
    }
    final endVal = _lastDragValue ?? widget.value;
    setState(() => _lastDragValue = null);
    widget.onChangeEnd?.call(endVal);
  }

  void _stepBy(int delta) {
    if (!mounted || !_enabled) return;
    final step = 1.0 / (widget.divisions ?? 10);
    final next = _snap(_normalized + step * delta);
    if (next != widget.value) {
      widget.onChanged?.call(next);
      if (mounted) {
        widget.onChangeEnd?.call(next);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = theme.extension<MoyueInkTheme>()?.enabled ?? false;
    final active = widget.activeColor ?? colors.primary;
    final inactive =
        widget.inactiveColor ?? colors.outlineVariant.withValues(alpha: 0.45);
    final restDiameter = widget.thumbRadius * 2;
    final controlHeight = widget.height ?? math.max(40.0, restDiameter + 12.0);
    final thumbInset = widget.thumbRadius;
    final rtl = Directionality.of(context) == TextDirection.rtl;

    String formatSemantic(double val) =>
        widget.semanticFormatterCallback?.call(val) ??
        '${(_span <= 0 ? 0 : ((val - widget.min) / _span).clamp(0.0, 1.0) * 100).round()}%';
    final step = 1.0 / (widget.divisions ?? 10);
    final semanticVal = formatSemantic(widget.value);
    final increasedVal = formatSemantic(_snap(_normalized + step));
    final decreasedVal = formatSemantic(_snap(_normalized - step));

    return Semantics(
      slider: true,
      enabled: _enabled,
      label: widget.label,
      value: semanticVal,
      increasedValue: _enabled ? increasedVal : null,
      decreasedValue: _enabled ? decreasedVal : null,
      onIncrease: _enabled ? () => _stepBy(1) : null,
      onDecrease: _enabled ? () => _stepBy(-1) : null,
      child: MouseRegion(
        cursor: _enabled ? SystemMouseCursors.click : MouseCursor.defer,
        child: SizedBox(
          height: controlHeight,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final totalWidth = constraints.maxWidth.isFinite
                  ? constraints.maxWidth
                  : 200.0;
              final trackSpan = math.max(1.0, totalWidth - thumbInset * 2);
              final progress = _normalized;
              final visualProgress = rtl ? 1.0 - progress : progress;
              final thumbCenterX = thumbInset + trackSpan * visualProgress;
              final centerY = controlHeight / 2;

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                dragStartBehavior: DragStartBehavior.down,
                onHorizontalDragDown: _enabled
                    ? (d) => _beginInteraction(
                        d.localPosition.dx,
                        totalWidth,
                        thumbInset,
                      )
                    : null,
                onHorizontalDragStart: _enabled
                    ? (d) => _beginInteraction(
                        d.localPosition.dx,
                        totalWidth,
                        thumbInset,
                      )
                    : null,
                onHorizontalDragUpdate: _enabled
                    ? (d) => _updateInteraction(
                        d.localPosition.dx,
                        totalWidth,
                        thumbInset,
                      )
                    : null,
                onHorizontalDragEnd: _enabled ? (_) => _endInteraction() : null,
                onHorizontalDragCancel: _enabled ? _endInteraction : null,
                onTapUp: _enabled ? (_) => _endInteraction() : null,
                child: AnimatedBuilder(
                  animation: _lift,
                  builder: (context, _) {
                    final lift = inkMode ? 0.0 : _lift.value.clamp(0.0, 1.0);
                    final trackH = widget.trackHeight + (inkMode ? 0.0 : 1.5 * lift);
                    final thumbW = restDiameter + (inkMode ? 0.0 : 10.0 * lift);
                    final thumbH = restDiameter + (inkMode ? 0.0 : 4.0 * lift);

                    final Widget thumbWidget;
                    if (inkMode) {
                      thumbWidget = DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surface,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: colors.onSurface,
                            width: 1.8,
                          ),
                        ),
                      );
                    } else {
                      final solidAlpha = (1.0 - lift * 0.92).clamp(0.0, 1.0);
                      final solidFill = DecoratedBox(
                        decoration: ShapeDecoration(
                          color: widget.thumbColor.withValues(alpha: solidAlpha),
                          shape: const StadiumBorder(),
                          shadows: lift < 0.5
                              ? [
                                  BoxShadow(
                                    color: colors.shadow.withValues(
                                      alpha: 0.16 * (1.0 - lift),
                                    ),
                                    blurRadius: 6,
                                    offset: const Offset(0, 2),
                                  ),
                                ]
                              : const [],
                        ),
                      );
                      final thumbLeft = thumbCenterX - thumbW / 2;
                      final thumbTop = centerY - thumbH / 2;
                      // Pre-capture the full slider corridor on drag start so
                      // dragging the refractive droplet across the track hits
                      // the LiquidGlassHost atlas cache with zero toImageSync.
                      final corridorHold = Rect.fromLTRB(
                        -thumbLeft - 20,
                        -thumbTop - 20,
                        totalWidth - thumbLeft + 20,
                        controlHeight - thumbTop + 20,
                      );
                      thumbWidget = lift > 0.01
                          ? prism.LiquidGlass(
                              style: moyuePrismLensStyle(context).scale(lift),
                              hold: corridorHold,
                              steadyFrost: true,
                              shadows: [
                                BoxShadow(
                                  color: colors.shadow.withValues(
                                    alpha: 0.16 * lift,
                                  ),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                              child: solidFill,
                            )
                          : solidFill;
                    }

                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        // Inactive track
                        Positioned(
                          left: thumbInset,
                          right: thumbInset,
                          top: centerY - trackH / 2,
                          height: trackH,
                          child: DecoratedBox(
                            decoration: ShapeDecoration(
                              color: inactive,
                              shape: const StadiumBorder(),
                            ),
                          ),
                        ),
                        // Active track
                        Positioned(
                          left: rtl ? thumbCenterX : thumbInset,
                          right: rtl ? thumbInset : (totalWidth - thumbCenterX),
                          top: centerY - trackH / 2,
                          height: trackH,
                          child: DecoratedBox(
                            decoration: ShapeDecoration(
                              color: active,
                              shape: const StadiumBorder(),
                            ),
                          ),
                        ),
                        // Horizontally centered refractive droplet thumb
                        Positioned(
                          left: thumbCenterX - thumbW / 2,
                          top: centerY - thumbH / 2,
                          width: thumbW,
                          height: thumbH,
                          child: thumbWidget,
                        ),
                      ],
                    );
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
