import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/display_preferences.dart';

/// Smooth trapezoidal easing curve: gentle acceleration at start, steady
/// cruise speed across the middle for comfortable reading, and gentle
/// deceleration right before pausing at the next cycle.
class _MarqueeEaseCurve extends Curve {
  const _MarqueeEaseCurve();

  static const double _ramp = 0.08;

  @override
  double transformInternal(double t) {
    const a = _ramp;
    const v = 1.0 / (1.0 - a);
    if (t < a) {
      return (v / (2.0 * a)) * t * t;
    }
    if (t > 1.0 - a) {
      final u = 1.0 - t;
      return 1.0 - (v / (2.0 * a)) * u * u;
    }
    return (v * a) / 2.0 + v * (t - a);
  }
}

class _MarqueeGhostTextPainter extends CustomPainter {
  const _MarqueeGhostTextPainter({
    required this.text,
    required this.style,
    required this.textDirection,
    required this.textScaler,
  });

  final String text;
  final TextStyle style;
  final TextDirection textDirection;
  final TextScaler textScaler;

  @override
  void paint(Canvas canvas, Size size) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 1,
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout();
    final dy = ((size.height - painter.height) / 2).clamp(0.0, size.height);
    painter.paint(canvas, Offset(0, dy));
    painter.dispose();
  }

  @override
  bool shouldRepaint(covariant _MarqueeGhostTextPainter oldDelegate) =>
      oldDelegate.text != text ||
      oldDelegate.style != style ||
      oldDelegate.textDirection != textDirection ||
      oldDelegate.textScaler != textScaler;
}

class ScrollingTitle extends StatefulWidget {
  const ScrollingTitle(
    this.text, {
    this.style,
    this.autoScroll = false,
    this.textAlign = TextAlign.start,
    this.edgeFadeWidth = 18,
    super.key,
  });

  final String text;
  final TextStyle? style;
  final bool autoScroll;
  final TextAlign textAlign;
  final double edgeFadeWidth;

  @override
  State<ScrollingTitle> createState() => _ScrollingTitleState();
}

class _ScrollingTitleState extends State<ScrollingTitle>
    with SingleTickerProviderStateMixin {
  static const double _marqueeGap = 44;
  static const double _pixelsPerSecond = 34;
  static const _curve = _MarqueeEaseCurve();

  ScrollController? _controller;
  AnimationController? _marqueeController;
  double _animStartOffset = 0;
  double _animTargetOffset = 0;
  int _run = 0;
  Timer? _waitTimer;
  Completer<void>? _waitCompleter;
  bool _tickersEnabled = true;
  bool _running = false;
  bool _engaged = false;
  double _cycleDistance = 0;

  String? _measuredText;
  TextStyle? _measuredStyle;
  TextDirection? _measuredDirection;
  TextScaler? _measuredScaler;
  double _measuredWidth = 0;
  double _measuredHeight = 0;

  ScrollController _ensureController() => _controller ??= ScrollController();

  AnimationController _ensureMarqueeController() {
    final existing = _marqueeController;
    if (existing != null) return existing;
    final created = AnimationController(vsync: this)
      ..addListener(_syncMarqueeOffset);
    _marqueeController = created;
    return created;
  }

  void _syncMarqueeOffset() {
    final anim = _marqueeController;
    final controller = _controller;
    if (anim == null || controller == null || !controller.hasClients) return;
    final maxExtent = controller.position.maxScrollExtent;
    if (maxExtent <= 0 || _cycleDistance <= 0) return;
    final target = _animTargetOffset > 0
        ? math.min(_animTargetOffset, maxExtent)
        : math.min(_cycleDistance, maxExtent);
    final start = _animStartOffset.clamp(0.0, target);
    final t = _curve.transform(anim.value.clamp(0.0, 1.0));
    final next = (start + (target - start) * t).clamp(0.0, maxExtent);
    if ((controller.offset - next).abs() > 0.01) {
      controller.jumpTo(next);
    }
  }

  void _measureText({
    required String text,
    required TextStyle style,
    required TextDirection direction,
    required TextScaler scaler,
  }) {
    if (_measuredText == text &&
        _measuredStyle == style &&
        _measuredDirection == direction &&
        _measuredScaler == scaler) {
      return;
    }
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 1,
      textDirection: direction,
      textScaler: scaler,
    )..layout();
    _measuredText = text;
    _measuredStyle = style;
    _measuredDirection = direction;
    _measuredScaler = scaler;
    _measuredWidth = painter.width;
    _measuredHeight = painter.height;
    painter.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (widget.autoScroll) _startAfterLayout();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled =
        TickerMode.valuesOf(context).enabled && !moyueReduceMotionOf(context);
    if (enabled == _tickersEnabled) return;
    _tickersEnabled = enabled;
    if (enabled) {
      if (widget.autoScroll || _engaged) _startAfterLayout();
    } else {
      _run++;
      _running = false;
      _cancelWait();
      _marqueeController?.stop();
    }
  }

  @override
  void didUpdateWidget(covariant ScrollingTitle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.autoScroll != widget.autoScroll ||
        oldWidget.style != widget.style) {
      _stop(reset: true);
      if (widget.autoScroll) _startAfterLayout();
    }
  }

  void _engage() {
    if (!mounted || widget.autoScroll) return;
    if (!_engaged) {
      setState(() => _engaged = true);
    }
    unawaited(_start());
  }

  void _disengage() {
    if (!mounted || widget.autoScroll) return;
    _stop(reset: true);
    if (_engaged && mounted) {
      setState(() => _engaged = false);
    }
  }

  void _startAfterLayout() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_start());
    });
  }

  Future<void> _start() async {
    if (_running || !_tickersEnabled) return;
    final run = ++_run;
    _running = true;
    try {
      await _wait(
        widget.autoScroll
            ? const Duration(milliseconds: 450)
            : const Duration(milliseconds: 320),
      );
      if (!mounted || run != _run || !_tickersEnabled) return;
      final anim = _ensureMarqueeController();
      while (mounted && run == _run && _tickersEnabled) {
        final controller = _controller;
        final hasClients = controller != null && controller.hasClients;
        final double remaining;
        if (hasClients) {
          final maxExtent = controller.position.maxScrollExtent;
          if (maxExtent <= 0 || _cycleDistance <= 0) return;
          final target = math.min(_cycleDistance, maxExtent);
          _animStartOffset = controller.offset.clamp(0.0, target);
          _animTargetOffset = target;
          remaining = (target - _animStartOffset).clamp(0.0, target);
        } else if (_engaged) {
          // Hover/press timer can elapse before the first marquee frame builds.
          // Start the ticker now so the first painted frame anchors its start
          // time; _syncMarqueeOffset reads real _cycleDistance once attached.
          _animStartOffset = 0;
          _animTargetOffset = 0;
          remaining = _measuredWidth > 0
              ? _measuredWidth + _marqueeGap
              : 240.0;
        } else {
          return;
        }
        if (remaining > 0.5) {
          final durationMs = ((remaining / _pixelsPerSecond) * 1000)
              .round()
              .clamp(600, 18000);
          anim.duration = Duration(milliseconds: durationMs);
          try {
            await anim.forward(from: 0).orCancel;
          } on TickerCanceled {
            return;
          }
        }
        if (!mounted || run != _run) return;
        final latest = _controller;
        if (latest == null || !latest.hasClients) return;
        // Seamless jump back to 0: the trailing ghost copy now aligns pixel-
        // for-pixel with the primary copy at offset 0.
        latest.jumpTo(0);
        await _wait(const Duration(milliseconds: 1200));
      }
    } finally {
      if (run == _run) _running = false;
    }
  }

  Future<void> _wait(Duration duration) {
    _cancelWait();
    final completer = Completer<void>();
    _waitCompleter = completer;
    _waitTimer = Timer(duration, () {
      if (!completer.isCompleted) completer.complete();
      if (identical(_waitCompleter, completer)) {
        _waitCompleter = null;
        _waitTimer = null;
      }
    });
    return completer.future;
  }

  void _cancelWait() {
    _waitTimer?.cancel();
    _waitTimer = null;
    final completer = _waitCompleter;
    _waitCompleter = null;
    if (completer != null && !completer.isCompleted) completer.complete();
  }

  void _stop({bool reset = false}) {
    _run++;
    _running = false;
    _cancelWait();
    if (!mounted) return;
    _marqueeController?.stop();
    final controller = _controller;
    if ((reset || !widget.autoScroll) &&
        controller != null &&
        controller.hasClients) {
      controller.jumpTo(0);
    }
  }

  @override
  void dispose() {
    _run++;
    _cancelWait();
    _marqueeController?.dispose();
    _marqueeController = null;
    _controller?.dispose();
    _controller = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Fast path for idle list rows: avoid LayoutBuilder, TextPainter.layout,
    // SingleChildScrollView, and per-row ShaderMask saveLayers completely.
    // Keep MouseRegion + Listener as a stable outer wrapper so toggling
    // `_engaged` never unmounts MouseRegion or fires a spurious `onExit`.
    final Widget body;
    if (!widget.autoScroll && !_engaged) {
      body = Text(
        widget.text,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.fade,
        textAlign: widget.textAlign,
        style: widget.style,
      );
    } else {
      final effectiveStyle = DefaultTextStyle.of(context).style.merge(
        widget.style,
      );
      final textDirection = Directionality.of(context);
      final textScaler = MediaQuery.textScalerOf(context);
      _measureText(
        text: widget.text,
        style: effectiveStyle,
        direction: textDirection,
        scaler: textScaler,
      );
      final textWidth = _measuredWidth;
      final textHeight = _measuredHeight;

      body = LayoutBuilder(
        builder: (context, constraints) {
          final maxWidth = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : 0.0;
          final overflows = maxWidth > 0 && textWidth > maxWidth + 0.5;
          final seamlessLoop = overflows && _tickersEnabled;
          _cycleDistance = seamlessLoop ? textWidth + _marqueeGap : 0;

          final primaryText = Text(
            widget.text,
            maxLines: 1,
            softWrap: false,
            textAlign: overflows ? TextAlign.start : widget.textAlign,
            style: widget.style,
          );

          // Non-overflowing titles never need a ScrollView or ShaderMask.
          if (!overflows) {
            return ConstrainedBox(
              constraints: BoxConstraints(minWidth: maxWidth),
              child: primaryText,
            );
          }

          final controller = _ensureController();
          if (seamlessLoop && (widget.autoScroll || _engaged) && !_running) {
            _startAfterLayout();
          }

          final Widget scrollChild = seamlessLoop
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    primaryText,
                    const SizedBox(width: _marqueeGap),
                    ExcludeSemantics(
                      child: CustomPaint(
                        size: Size(textWidth, textHeight),
                        painter: _MarqueeGhostTextPainter(
                          text: widget.text,
                          style: effectiveStyle,
                          textDirection: textDirection,
                          textScaler: textScaler,
                        ),
                      ),
                    ),
                  ],
                )
              : ConstrainedBox(
                  constraints: BoxConstraints(minWidth: maxWidth),
                  child: primaryText,
                );

          final scrollView = SingleChildScrollView(
            controller: controller,
            scrollDirection: Axis.horizontal,
            physics: _tickersEnabled
                ? const NeverScrollableScrollPhysics()
                : const ClampingScrollPhysics(),
            child: scrollChild,
          );

          return widget.edgeFadeWidth > 0
              ? RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: controller,
                    child: scrollView,
                    builder: (context, child) {
                      final offset = controller.hasClients
                          ? controller.offset
                          : 0.0;
                      final maxExtent = controller.hasClients
                          ? controller.position.maxScrollExtent
                          : 1.0;
                      final leftFade = (offset / 16.0).clamp(0.0, 1.0);
                      final rightFade = seamlessLoop
                          ? 1.0
                          : ((maxExtent - offset) / 16.0).clamp(0.0, 1.0);
                      final stop = (math.min(
                                widget.edgeFadeWidth,
                                maxWidth * 0.22,
                              ) /
                              maxWidth)
                          .clamp(0.03, 0.22);
                      return ShaderMask(
                        key: const ValueKey('scrolling-title-edge-fade'),
                        blendMode: BlendMode.dstIn,
                        shaderCallback: (bounds) => LinearGradient(
                          begin: Alignment.centerLeft,
                          end: Alignment.centerRight,
                          colors: [
                            Color.fromRGBO(255, 255, 255, 1.0 - leftFade),
                            Colors.white,
                            Colors.white,
                            Color.fromRGBO(255, 255, 255, 1.0 - rightFade),
                          ],
                          stops: [0.0, stop, 1.0 - stop, 1.0],
                        ).createShader(bounds),
                        child: child,
                      );
                    },
                  ),
                )
              : scrollView;
        },
      );
    }

    if (widget.autoScroll) return body;

    return MouseRegion(
      onEnter: (_) => _engage(),
      onExit: (_) => _disengage(),
      child: Listener(
        onPointerDown: (_) => _engage(),
        onPointerUp: (_) => _disengage(),
        onPointerCancel: (_) => _disengage(),
        child: body,
      ),
    );
  }
}
