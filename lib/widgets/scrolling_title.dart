import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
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

enum _Preview { hover, swipe, manual }

class _ScrollingTitleState extends State<ScrollingTitle>
    with SingleTickerProviderStateMixin {
  static const double _marqueeGap = 44;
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
  // Only the active list title subscribes to its enclosing list's scrolls.
  // Reader titles loop independently and never take ownership here.
  static _ScrollingTitleState? _activePreview;
  _Preview? _preview;
  ValueNotifier<bool>? _listScrolling;
  double _dragDx = 0;
  bool _dragHandled = false;
  double _manualOffset = 0;
  double _cycleDistance = 0;

  String? _measuredText;
  TextStyle? _measuredStyle;
  TextDirection? _measuredDirection;
  TextScaler? _measuredScaler;
  double _measuredWidth = 0;
  double _measuredHeight = 0;

  double get _pixelsPerSecond => widget.autoScroll ? 34 : 80;

  ScrollController _ensureController() =>
      _controller ??= ScrollController(keepScrollOffset: false);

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
    final visible = TickerMode.valuesOf(context).enabled;
    final enabled = visible && !moyueReduceMotionOf(context);
    if (_preview != null &&
        (enabled != _tickersEnabled ||
            !visible ||
            ModalRoute.isCurrentOf(context) == false)) {
      _releasePreview();
    }
    if (enabled == _tickersEnabled) return;
    _tickersEnabled = enabled;
    if (enabled) {
      if (widget.autoScroll) _startAfterLayout();
    } else {
      _stop();
    }
  }

  @override
  void didUpdateWidget(covariant ScrollingTitle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.autoScroll != widget.autoScroll ||
        oldWidget.style != widget.style) {
      if (_preview != null) {
        _releasePreview();
      } else {
        _stop();
        final controller = _controller;
        if (controller != null && controller.hasClients) controller.jumpTo(0);
      }
      if (widget.autoScroll) _startAfterLayout();
    }
  }

  bool _activate(_Preview mode) {
    if (_preview == mode) return true;
    final list = Scrollable.maybeOf(context, axis: Axis.vertical);
    final scrolling = list?.position.isScrollingNotifier;
    if (scrolling?.value == true ||
        !TickerMode.valuesOf(context).enabled ||
        ModalRoute.isCurrentOf(context) == false) {
      return false;
    }
    _measureText(
      text: widget.text,
      style: DefaultTextStyle.of(context).style.merge(widget.style),
      direction: Directionality.of(context),
      scaler: MediaQuery.textScalerOf(context),
    );
    if (_measuredWidth <= (context.size?.width ?? 0) + 0.5) return false;

    _activePreview?._dismiss();
    _activePreview = this;
    _listScrolling = scrolling;
    scrolling?.addListener(_dismiss);
    setState(() => _preview = mode);
    return true;
  }

  void _releasePreview() {
    if (_preview == null) return;
    if (identical(_activePreview, this)) _activePreview = null;
    _listScrolling?.removeListener(_dismiss);
    _listScrolling = null;
    _preview = null;
    _manualOffset = 0;
    _stop();
  }

  void _dismiss() {
    if (mounted && _preview != null) setState(_releasePreview);
  }

  void _onDrag(DragUpdateDetails details) {
    _dragDx += details.delta.dx;
    if (!_dragHandled && _dragDx.abs() < kTouchSlop) return;
    if (!_tickersEnabled) {
      // Include the first drag's accumulated slop, even before the horizontal
      // viewport is attached. Reduced motion never auto-advances or springs back.
      final delta = _dragHandled ? details.delta.dx : _dragDx;
      _dragHandled = true;
      if (_preview == null && delta >= 0) return;
      if (!_activate(_Preview.manual)) return;
      _manualOffset = (_manualOffset - delta).clamp(
        0.0,
        math.max(0.0, _measuredWidth - context.size!.width),
      );
      if (_controller?.hasClients ?? false) {
        _applyManualOffset();
      } else {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _applyManualOffset(),
        );
      }
      return;
    }
    if (_dragHandled) return;
    _dragHandled = true;
    if (_dragDx > 0) {
      if (_preview != null) unawaited(_rewind());
    } else if (_preview != _Preview.swipe && _activate(_Preview.swipe)) {
      final run = ++_run;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && run == _run) unawaited(_playOnce(run));
      });
    }
  }

  void _applyManualOffset() {
    final controller = _controller;
    if (_preview != _Preview.manual ||
        controller == null ||
        !controller.hasClients) {
      return;
    }
    controller.jumpTo(
      _manualOffset.clamp(0.0, controller.position.maxScrollExtent),
    );
  }

  Future<void> _playOnce(int run) async {
    final controller = _controller;
    if (controller == null || !controller.hasClients) return _dismiss();
    final end = controller.position.maxScrollExtent;
    if (end <= 0) return _dismiss();
    await controller.animateTo(
      end,
      duration: Duration(
        milliseconds: math.max(1, (end * 1000 / _pixelsPerSecond).round()),
      ),
      curve: _curve,
    );
    if (!mounted || run != _run) return;
    await _wait(const Duration(milliseconds: 1200));
    if (mounted && run == _run) await _rewind();
  }

  Future<void> _rewind() async {
    _stop();
    final run = _run;
    final controller = _controller;
    if (controller != null && controller.hasClients && controller.offset > 0) {
      await controller.animateTo(
        0,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
      );
    }
    if (mounted && run == _run) _dismiss();
  }

  @override
  void deactivate() {
    _releasePreview();
    super.deactivate();
  }

  void _startAfterLayout() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_start());
    });
  }

  Future<void> _start() async {
    if (_running ||
        !_tickersEnabled ||
        (!widget.autoScroll && _preview != _Preview.hover)) {
      return;
    }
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
        } else if (_preview == _Preview.hover) {
          // Hover timer can elapse before the first marquee frame builds.
          // Start the ticker now so the first painted frame anchors its start
          // time; _syncMarqueeOffset reads real _cycleDistance once attached.
          _animStartOffset = 0;
          _animTargetOffset = 0;
          remaining = _measuredWidth > 0 ? _measuredWidth + _marqueeGap : 240.0;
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

  void _stop() {
    _run++;
    _running = false;
    _cancelWait();
    _marqueeController?.stop();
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
    final Widget body;
    if (!widget.autoScroll && _preview == null) {
      body = Text(
        widget.text,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.fade,
        textAlign: widget.textAlign,
        style: widget.style,
      );
    } else {
      final effectiveStyle = DefaultTextStyle.of(context).style
          .merge(widget.style);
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
          final seamlessLoop =
              overflows &&
              _tickersEnabled &&
              (widget.autoScroll || _preview == _Preview.hover);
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
          if (seamlessLoop && !_running) {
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
            physics: !widget.autoScroll || _tickersEnabled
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
                      final stop =
                          (math.min(widget.edgeFadeWidth, maxWidth * 0.22) /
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
      onEnter: (_) {
        if (_tickersEnabled && _preview == null && _activate(_Preview.hover)) {
          unawaited(_start());
        }
      },
      onExit: (_) {
        if (_preview == _Preview.hover) _dismiss();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragStart: (_) {
          _dragDx = 0;
          _dragHandled = false;
        },
        onHorizontalDragUpdate: _onDrag,
        onHorizontalDragEnd: (_) {
          if (_preview == _Preview.manual && _manualOffset == 0) _dismiss();
        },
        child: body,
      ),
    );
  }
}
