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

class _ScrollingTitleState extends State<ScrollingTitle> {
  static const double _marqueeGap = 44;
  static const double _pixelsPerSecond = 34;
  static const _curve = _MarqueeEaseCurve();

  final ScrollController _controller = ScrollController();
  int _run = 0;
  Timer? _waitTimer;
  Completer<void>? _waitCompleter;
  bool _tickersEnabled = true;
  bool _running = false;
  double _cycleDistance = 0;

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
      if (widget.autoScroll) _startAfterLayout();
    } else {
      _run++;
      _running = false;
      _cancelWait();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_tickersEnabled && _controller.hasClients) {
          // Cancel the scroll activity too, not just its muted ticker.
          _controller.jumpTo(_controller.offset);
        }
      });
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

  void _startAfterLayout() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_start());
    });
  }

  Future<void> _start() async {
    if (_running ||
        !_tickersEnabled ||
        !_controller.hasClients ||
        _controller.position.maxScrollExtent <= 0 ||
        _cycleDistance <= 0) {
      return;
    }
    final run = ++_run;
    _running = true;
    try {
      // Auto-scrolling header titles rest briefly so the reader takes in the
      // opening words; hover/press-triggered list items respond more promptly.
      await _wait(
        widget.autoScroll
            ? const Duration(milliseconds: 1200)
            : const Duration(milliseconds: 320),
      );
      while (mounted && run == _run && _controller.hasClients) {
        final maxExtent = _controller.position.maxScrollExtent;
        if (maxExtent <= 0 || _cycleDistance <= 0) return;
        final target = math.min(_cycleDistance, maxExtent);
        final durationMs = ((target / _pixelsPerSecond) * 1000)
            .round()
            .clamp(1600, 18000);
        await _controller.animateTo(
          target,
          duration: Duration(milliseconds: durationMs),
          curve: _curve,
        );
        if (!mounted || run != _run || !_controller.hasClients) return;
        // Seamless jump back to 0: the trailing ghost copy now aligns pixel-
        // for-pixel with the primary copy at offset 0.
        _controller.jumpTo(0);
        await _wait(const Duration(milliseconds: 1400));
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
    if ((reset || !widget.autoScroll) && _controller.hasClients) {
      _controller.jumpTo(0);
    }
  }

  @override
  void dispose() {
    _run++;
    _cancelWait();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(
      widget.style,
    );
    final textDirection = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 0.0;
        final measure = TextPainter(
          text: TextSpan(text: widget.text, style: effectiveStyle),
          maxLines: 1,
          textDirection: textDirection,
          textScaler: textScaler,
        )..layout();
        final textWidth = measure.width;
        final textHeight = measure.height;
        measure.dispose();
        final overflows = maxWidth > 0 && textWidth > maxWidth + 0.5;
        final seamlessLoop = overflows && _tickersEnabled;
        _cycleDistance = seamlessLoop ? textWidth + _marqueeGap : 0;

        if (seamlessLoop && widget.autoScroll && !_running) {
          _startAfterLayout();
        }

        final primaryText = Text(
          widget.text,
          maxLines: 1,
          softWrap: false,
          textAlign: overflows ? TextAlign.start : widget.textAlign,
          style: widget.style,
        );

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
          controller: _controller,
          scrollDirection: Axis.horizontal,
          physics: _tickersEnabled
              ? const NeverScrollableScrollPhysics()
              : const ClampingScrollPhysics(),
          child: scrollChild,
        );

        final Widget content = overflows && widget.edgeFadeWidth > 0
            ? AnimatedBuilder(
                animation: _controller,
                child: scrollView,
                builder: (context, child) {
                  final offset = _controller.hasClients
                      ? _controller.offset
                      : 0.0;
                  final maxExtent = _controller.hasClients
                      ? _controller.position.maxScrollExtent
                      : 1.0;
                  final leftFade = (offset / 16.0).clamp(0.0, 1.0);
                  final rightFade = seamlessLoop
                      ? 1.0
                      : ((maxExtent - offset) / 16.0).clamp(0.0, 1.0);
                  final stop = (math.min(widget.edgeFadeWidth, maxWidth * 0.22) /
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
              )
            : scrollView;

        return MouseRegion(
          onEnter: widget.autoScroll ? null : (_) => unawaited(_start()),
          onExit: widget.autoScroll ? null : (_) => _stop(reset: true),
          child: Listener(
            onPointerDown: widget.autoScroll ? null : (_) => unawaited(_start()),
            onPointerUp: widget.autoScroll ? null : (_) => _stop(reset: true),
            onPointerCancel: widget.autoScroll
                ? null
                : (_) => _stop(reset: true),
            child: content,
          ),
        );
      },
    );
  }
}
