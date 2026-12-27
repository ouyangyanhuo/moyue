import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/widgets/moyue_glass_strip.dart';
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
    this.motionNotifier,
    this.overPlatformTexture = false,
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
  final ValueNotifier<({double lift, double? thumbCenterX})>? motionNotifier;

  /// When true, renders the lifted thumb droplet with a compositor-level
  /// [BackdropFilter] instead of [prism.LiquidGlass] so live platform
  /// [TextureLayer] surfaces (such as playing video) remain visible through
  /// the glass instead of being covered by an opaque black layer-replay capture.
  final bool overPlatformTexture;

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
  double _lastTotalWidth = 0;
  double _lastThumbInset = 0;
  bool _isRtl = false;
  bool _reduceMotion = false;

  bool get _enabled => widget.onChanged != null;
  double get _span => widget.max - widget.min;
  double get _effectiveValue =>
      _dragging ? (_lastDragValue ?? widget.value) : widget.value;
  double get _normalized => _span <= 0
      ? 0.0
      : ((_effectiveValue - widget.min) / _span).clamp(0.0, 1.0);

  @override
  void initState() {
    super.initState();
    _lift.addListener(_syncMotionNotifier);
  }

  @override
  void didUpdateWidget(covariant MoyueGlassSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.motionNotifier != widget.motionNotifier) {
      oldWidget.motionNotifier?.value = (lift: 0.0, thumbCenterX: null);
      _syncMotionNotifier();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isRtl = Directionality.of(context) == TextDirection.rtl;
    _reduceMotion = moyueReduceMotionOf(context);
  }

  void _syncMotionNotifier() {
    final notifier = widget.motionNotifier;
    if (notifier == null) return;
    final lift = _lift.value.clamp(0.0, 1.0);
    if (lift <= 0.01 || _lastTotalWidth <= 0) {
      if (notifier.value.lift != 0.0 || notifier.value.thumbCenterX != null) {
        notifier.value = (lift: 0.0, thumbCenterX: null);
      }
      return;
    }
    final trackSpan = math.max(1.0, _lastTotalWidth - _lastThumbInset * 2);
    final visualProgress = _isRtl ? 1.0 - _normalized : _normalized;
    final centerX = _lastThumbInset + trackSpan * visualProgress;
    final next = (lift: lift, thumbCenterX: centerX);
    if (notifier.value != next) {
      notifier.value = next;
    }
  }

  @override
  void dispose() {
    _dragging = false;
    _lift.removeListener(_syncMotionNotifier);
    widget.motionNotifier?.value = (lift: 0.0, thumbCenterX: null);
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
    _lastTotalWidth = width;
    _lastThumbInset = inset;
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
    _syncMotionNotifier();
    widget.onChangeStart?.call(next);
    if (mounted && next != widget.value) {
      widget.onChanged?.call(next);
    }
  }

  void _updateInteraction(double localDx, double width, double inset) {
    if (!mounted || !_enabled) return;
    _lastTotalWidth = width;
    _lastThumbInset = inset;
    final next = _snap(_normalizedFromDx(localDx, width, inset));
    if (next != _lastDragValue) {
      setState(() => _lastDragValue = next);
    }
    _syncMotionNotifier();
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
    _syncMotionNotifier();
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
    final stripGroup = MoyueGlassStrip.groupOf(context);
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
        child: RepaintBoundary(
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
                  onHorizontalDragEnd: _enabled
                      ? (_) => _endInteraction()
                      : null,
                  onHorizontalDragCancel: _enabled ? _endInteraction : null,
                  onTapUp: _enabled ? (_) => _endInteraction() : null,
                  child: AnimatedBuilder(
                    animation: _lift,
                    builder: (context, _) {
                      final lift = inkMode ? 0.0 : _lift.value.clamp(0.0, 1.0);
                      final trackH =
                          widget.trackHeight + (inkMode ? 0.0 : 1.5 * lift);
                      final thumbW =
                          restDiameter + (inkMode ? 0.0 : 10.0 * lift);
                      final thumbH =
                          restDiameter + (inkMode ? 0.0 : 4.0 * lift);

                      final offset = Offset(
                        thumbCenterX - thumbW / 2,
                        centerY - thumbH / 2,
                      );
                      Widget atThumb(Widget child) => Positioned(
                        left: 0,
                        top: 0,
                        width: thumbW,
                        height: thumbH,
                        child: Transform.translate(
                          offset: offset,
                          child: child,
                        ),
                      );
                      final solidAlpha = (1.0 - lift * 0.92).clamp(0.0, 1.0);
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          // Only the fixed rail belongs to the captured backdrop.
                          Positioned(
                            left: thumbInset,
                            right: thumbInset,
                            top: centerY - trackH / 2,
                            height: trackH,
                            child: RepaintBoundary(
                              child: DecoratedBox(
                                decoration: ShapeDecoration(
                                  color: inactive,
                                  shape: const StadiumBorder(),
                                ),
                              ),
                            ),
                          ),
                          if (lift > 0.01)
                            atThumb(
                              widget.overPlatformTexture
                                  ? _buildTextureBackdropDroplet(
                                      context,
                                      lift: lift,
                                    )
                                  : prism.LiquidGlassGroup(
                                      shared: stripGroup,
                                      child: prism.LiquidGlass(
                                        style: stripGroup != null
                                            ? moyuePrismFrostedLensStyle(
                                                context,
                                                lift: lift,
                                              )
                                            : moyuePrismLensStyle(
                                                context,
                                              ).scale(lift),
                                        hold:
                                            (Offset.zero &
                                                    Size(
                                                      totalWidth,
                                                      controlHeight,
                                                    ))
                                                .inflate(8)
                                                .shift(-offset),
                                        steadyFrost: true,
                                      ),
                                    ),
                            ),
                          // Changing progress repaints only this foreground, not
                          // the captured strip or the layout of the active rail.
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _ProgressPaint(
                                start: rtl
                                    ? totalWidth - thumbInset
                                    : thumbInset,
                                end: thumbCenterX,
                                thickness: trackH,
                                color: active,
                              ),
                            ),
                          ),
                          atThumb(
                            DecoratedBox(
                              decoration: inkMode
                                  ? BoxDecoration(
                                      color: colors.surface,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: colors.onSurface,
                                        width: 1.8,
                                      ),
                                    )
                                  : ShapeDecoration(
                                      color: widget.thumbColor.withValues(
                                        alpha: solidAlpha,
                                      ),
                                      shape: const StadiumBorder(),
                                      shadows: lift < 0.5
                                          ? [
                                              BoxShadow(
                                                color: colors.shadow.withValues(
                                                  alpha: 0.16 * (1 - lift),
                                                ),
                                                blurRadius: 6,
                                                offset: const Offset(0, 2),
                                              ),
                                            ]
                                          : const [],
                                    ),
                            ),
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
      ),
    );
  }
  Widget _buildTextureBackdropDroplet(
    BuildContext context, {
    required double lift,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sigma = 10.0 * lift;
    return ClipOval(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: isDark
                  ? [
                      Colors.white.withValues(alpha: 0.28 * lift),
                      Colors.white.withValues(alpha: 0.08 * lift),
                    ]
                  : [
                      Colors.white.withValues(alpha: 0.56 * lift),
                      Colors.white.withValues(alpha: 0.22 * lift),
                    ],
            ),
            border: Border.all(
              color: Colors.white.withValues(
                alpha: (isDark ? 0.45 : 0.85) * lift,
              ),
              width: 1.2,
            ),
          ),
        ),
      ),
    );
  }
}

class _ProgressPaint extends CustomPainter {
  const _ProgressPaint({
    required this.start,
    required this.end,
    required this.thickness,
    required this.color,
  });
  final double start;
  final double end;
  final double thickness;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    if (start == end) return;
    final track = Rect.fromCenter(
      center: Offset((start + end) / 2, size.height / 2),
      width: (end - start).abs(),
      height: thickness,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(track, Radius.circular(thickness / 2)),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_ProgressPaint oldDelegate) =>
      start != oldDelegate.start ||
      end != oldDelegate.end ||
      thickness != oldDelegate.thickness ||
      color != oldDelegate.color;
}
