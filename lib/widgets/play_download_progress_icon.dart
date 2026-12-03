import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';

/// Material 3 Expressive / Google Play Store wavy circular progress indicator.
///
/// While idle, renders [child] at full [innerSize]. When [active] becomes true,
/// the inner icon smoothly shrinks into the center while an outer circular
/// progress indicator appears:
/// - **Active progress arc**: 8-peak sinusoidal wavy path with continuous
///   phase flow, flattening gracefully into a clean circle as progress reaches
///   100%.
/// - **Inactive remainder track**: smooth (non-wavy) circular arc separated
///   from both ends of the active wave by crisp stop-indicator gaps.
/// - **Completion**: flattens to a closed ring, fades out, and springs the
///   inner icon back to full size.
class PlayDownloadProgressIcon extends StatefulWidget {
  const PlayDownloadProgressIcon({
    required this.child,
    required this.active,
    this.progress,
    this.outerSize = 52,
    this.innerSize = 38,
    super.key,
  });

  final Widget child;
  final bool active;

  /// Null while indeterminate (connecting); 0.0..1.0 once determinate.
  final double? progress;
  final double outerSize;
  final double innerSize;

  @override
  State<PlayDownloadProgressIcon> createState() =>
      _PlayDownloadProgressIconState();
}

class _PlayDownloadProgressIconState extends State<PlayDownloadProgressIcon>
    with TickerProviderStateMixin {
  late final AnimationController _waveController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );
  late final AnimationController _progressController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );

  bool _reduceMotion = false;
  bool _tickersEnabled = true;
  double _fromProgress = 0.0;
  double _targetProgress = 0.0;
  bool _hasDeterminate = false;

  bool get _shouldAnimateWave =>
      widget.active &&
      _tickersEnabled &&
      !_reduceMotion &&
      (!_hasDeterminate || _currentProgress < 0.999);

  double get _currentProgress {
    if (!_hasDeterminate) return 0.0;
    final t = MoyueMotion.continuityCurve.transform(_progressController.value);
    return (_fromProgress + (_targetProgress - _fromProgress) * t).clamp(
      0.0,
      1.0,
    );
  }

  @override
  void initState() {
    super.initState();
    _syncTargetProgress(initial: true);
    _progressController.addStatusListener(_handleProgressStatus);
  }

  void _handleProgressStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _syncWaveTicker();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final inkMode =
        Theme.of(context).extension<MoyueInkTheme>()?.enabled ?? false;
    _reduceMotion = inkMode || moyueReduceMotionOf(context);
    _tickersEnabled = TickerMode.valuesOf(context).enabled;
    _syncWaveTicker();
  }

  @override
  void didUpdateWidget(covariant PlayDownloadProgressIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active ||
        oldWidget.progress != widget.progress) {
      _syncTargetProgress(initial: false);
    }
    _syncWaveTicker();
  }

  void _syncTargetProgress({required bool initial}) {
    if (!widget.active) {
      _hasDeterminate = false;
      _fromProgress = 0.0;
      _targetProgress = 0.0;
      _progressController.stop();
      _progressController.value = 0.0;
      return;
    }

    final incoming = widget.progress?.clamp(0.0, 1.0);
    if (incoming == null) {
      _hasDeterminate = false;
      _fromProgress = 0.0;
      _targetProgress = 0.0;
      _progressController.stop();
      _progressController.value = 0.0;
      return;
    }

    final start = _hasDeterminate ? _currentProgress : 0.06;
    _hasDeterminate = true;
    _fromProgress = start;
    _targetProgress = incoming;

    if (initial || _reduceMotion || !_tickersEnabled) {
      _fromProgress = incoming;
      _progressController.value = 1.0;
    } else {
      final delta = (incoming - start).abs();
      final ms = (180 + delta * 240).round().clamp(180, 420);
      _progressController.duration = Duration(milliseconds: ms);
      _progressController.forward(from: 0.0);
    }
  }

  void _syncWaveTicker() {
    if (_shouldAnimateWave) {
      if (!_waveController.isAnimating) {
        _waveController.repeat();
      }
    } else if (_waveController.isAnimating) {
      _waveController.stop();
    }
  }

  @override
  void dispose() {
    _progressController.removeStatusListener(_handleProgressStatus);
    _progressController.dispose();
    _waveController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = theme.extension<MoyueInkTheme>()?.enabled ?? false;
    final staticMode = inkMode || _reduceMotion;

    final scaleDuration = staticMode
        ? Duration.zero
        : widget.active
        ? const Duration(milliseconds: 240)
        : const Duration(milliseconds: 340);
    final scaleCurve = widget.active
        ? MoyueMotion.continuityCurve
        : Curves.easeOutBack;
    final activeColor = inkMode ? colors.onSurface : colors.primary;
    final trackColor = inkMode
        ? colors.outlineVariant
        : colors.primary.withValues(alpha: 0.20);
    final strokeWidth = inkMode ? 1.8 : 3.0;
    final maxAmplitude = inkMode ? 1.0 : 1.75;

    return RepaintBoundary(
      child: SizedBox.square(
        dimension: widget.outerSize,
        child: Stack(
          alignment: Alignment.center,
          children: [
            AnimatedOpacity(
              opacity: widget.active ? 1 : 0,
              duration: staticMode
                  ? Duration.zero
                  : const Duration(milliseconds: 160),
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: Listenable.merge([
                    _waveController,
                    _progressController,
                  ]),
                  builder: (context, _) {
                    final phase = staticMode
                        ? 0.0
                        : _waveController.value * 2 * math.pi;
                    final spin = staticMode
                        ? 0.0
                        : (_waveController.value * 1.6) % 1.0;
                    return CustomPaint(
                      key: const ValueKey('play-progress-ring'),
                      size: Size.square(widget.outerSize),
                      painter: _WavyCircularProgressPainter(
                        progress: _hasDeterminate ? _currentProgress : null,
                        wavePhase: phase,
                        spin: _hasDeterminate ? 0 : spin,
                        staticMode: staticMode,
                        activeColor: activeColor,
                        trackColor: trackColor,
                        strokeWidth: strokeWidth,
                        maxAmplitude: maxAmplitude,
                      ),
                    );
                  },
                ),
              ),
            ),
            AnimatedScale(
              key: const ValueKey('play-progress-inner-scale'),
              scale: widget.active ? 0.62 : 1.0,
              duration: scaleDuration,
              curve: scaleCurve,
              child: AnimatedContainer(
                duration: staticMode
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                curve: MoyueMotion.continuityCurve,
                width: widget.innerSize,
                height: widget.innerSize,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: inkMode
                      ? colors.surface
                      : colors.surfaceContainerHighest.withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(
                    inkMode ? 4 : (widget.active ? 12 : 10),
                  ),
                  border: Border.all(
                    color: inkMode
                        ? colors.outline
                        : colors.outlineVariant.withValues(alpha: 0.6),
                    width: inkMode ? 0.9 : 0.8,
                  ),
                ),
                child: widget.child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WavyCircularProgressPainter extends CustomPainter {
  const _WavyCircularProgressPainter({
    required this.progress,
    required this.wavePhase,
    required this.spin,
    required this.staticMode,
    required this.activeColor,
    required this.trackColor,
    required this.strokeWidth,
    required this.maxAmplitude,
  });

  static const int _waveCount = 8;

  final double? progress;
  final double wavePhase;
  final double spin;
  final bool staticMode;
  final Color activeColor;
  final Color trackColor;
  final double strokeWidth;
  final double maxAmplitude;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final baseRadius =
        (math.min(size.width, size.height) - strokeWidth) / 2 - maxAmplitude;
    if (baseRadius <= 0) return;

    final activePaint = Paint()
      ..color = activeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    // Gap between active wavy arc's rounded cap and the smooth inactive track.
    final gapAngle = (strokeWidth * 0.7 + 3.4) / baseRadius;

    final double startAngle;
    final double activeSweep;
    final double amplitude;

    if (progress == null) {
      if (staticMode) {
        startAngle = -math.pi / 2;
        activeSweep = math.pi * 0.65;
        amplitude = maxAmplitude * 0.88;
      } else {
        startAngle = -math.pi / 2 + spin * 2 * math.pi;
        activeSweep =
            math.pi * (0.62 + 0.28 * math.sin(spin * 2 * math.pi).abs());
        amplitude = maxAmplitude * 0.95;
      }
    } else {
      final p = progress!.clamp(0.0, 1.0);
      if (p <= 0) {
        canvas.drawCircle(center, baseRadius, trackPaint);
        return;
      }
      startAngle = -math.pi / 2;
      activeSweep = 2 * math.pi * math.max(p, 0.04);
      // Full wavy amplitude across the download; gracefully flatten into a
      // smooth circle as it closes from 97% -> 100%.
      final rampIn = (p / 0.08).clamp(0.0, 1.0);
      final flattenOut = ((1.0 - p) / 0.03).clamp(0.0, 1.0);
      amplitude = maxAmplitude * rampIn * flattenOut;
    }

    // 1. Draw the smooth (non-wavy) inactive remainder track with crisp gaps.
    final remaining = 2 * math.pi - activeSweep;
    final inactiveSweep = remaining - 2 * gapAngle;
    if (inactiveSweep > 0.04) {
      final trackRect = Rect.fromCircle(center: center, radius: baseRadius);
      canvas.drawArc(
        trackRect,
        startAngle + activeSweep + gapAngle,
        inactiveSweep,
        false,
        trackPaint,
      );
    }

    // 2. Draw the active sinusoidal wavy progress path.
    if (amplitude <= 0.02) {
      final rect = Rect.fromCircle(center: center, radius: baseRadius);
      if (activeSweep >= 2 * math.pi - 0.001) {
        canvas.drawCircle(center, baseRadius, activePaint);
      } else {
        canvas.drawArc(rect, startAngle, activeSweep, false, activePaint);
      }
      return;
    }

    final steps = math.max(24, (activeSweep / (math.pi / 48)).ceil());
    final path = Path();
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final theta = startAngle + activeSweep * t;
      final r =
          baseRadius + amplitude * math.sin(_waveCount * theta - wavePhase);
      final x = center.dx + r * math.cos(theta);
      final y = center.dy + r * math.sin(theta);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, activePaint);
  }

  @override
  bool shouldRepaint(covariant _WavyCircularProgressPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.wavePhase != wavePhase ||
      oldDelegate.spin != spin ||
      oldDelegate.staticMode != staticMode ||
      oldDelegate.activeColor != activeColor ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.maxAmplitude != maxAmplitude;
}
