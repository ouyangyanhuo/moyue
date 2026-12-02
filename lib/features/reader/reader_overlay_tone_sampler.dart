import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

class ReaderOverlayTone {
  const ReaderOverlayTone({
    required this.top,
    required this.bottom,
    Brightness? topLeading,
    Brightness? topTitle,
    Brightness? topAction,
    List<Brightness>? bottomSlots,
  }) : topLeading = topLeading ?? top,
       topTitle = topTitle ?? top,
       topAction = topAction ?? top,
       bottomSlots = bottomSlots ?? const [];

  final Brightness top;
  final Brightness bottom;
  final Brightness topLeading;
  final Brightness topTitle;
  final Brightness topAction;
  final List<Brightness> bottomSlots;

  Brightness bottomAt(int index) =>
      index >= 0 && index < bottomSlots.length ? bottomSlots[index] : bottom;

  @override
  bool operator ==(Object other) =>
      other is ReaderOverlayTone &&
      top == other.top &&
      bottom == other.bottom &&
      topLeading == other.topLeading &&
      topTitle == other.topTitle &&
      topAction == other.topAction &&
      listEquals(bottomSlots, other.bottomSlots);

  @override
  int get hashCode => Object.hash(
    top,
    bottom,
    topLeading,
    topTitle,
    topAction,
    Object.hashAll(bottomSlots),
  );
}

Brightness readerSurfaceBrightness(double luminance, {Brightness? previous}) {
  final threshold = switch (previous) {
    Brightness.light => 0.43,
    Brightness.dark => 0.57,
    null => 0.5,
  };
  return luminance >= threshold ? Brightness.light : Brightness.dark;
}

/// Distance gating avoids readbacks for tiny movements. Fast flings sample less
/// often, while ScrollEnd always requests a final accurate sample separately.
class ReaderToneSamplingPolicy {
  double? _previousOffset;
  Duration? _previousTime;
  double? _sampleOffset;
  Duration? _sampleTime;

  bool onScroll(double offset, Duration time) {
    final previous = _previousOffset;
    final elapsed = _previousTime == null
        ? 0
        : (time - _previousTime!).inMicroseconds;
    final velocity = previous == null || elapsed <= 0
        ? 0.0
        : (offset - previous).abs() * Duration.microsecondsPerSecond / elapsed;
    _previousOffset = offset;
    _previousTime = time;
    if (_sampleTime == null) {
      _sampleTime = time;
      _sampleOffset = offset;
      return false;
    }
    final interval = Duration(milliseconds: velocity >= 1200 ? 360 : 180);
    if (time - _sampleTime! < interval ||
        (offset - _sampleOffset!).abs() < 24) {
      return false;
    }
    _sampleTime = time;
    _sampleOffset = offset;
    return true;
  }

  void reset() {
    _previousOffset = _sampleOffset = null;
    _previousTime = _sampleTime = null;
  }
}

/// Samples the already-painted native Flutter reader viewport independently
/// behind each floating header control (back button, title pill, action button)
/// and each bottom toolbar button so every icon and label renders with its own
/// high-contrast foreground color.
class ReaderOverlayToneSampler extends StatefulWidget {
  const ReaderOverlayToneSampler({
    required this.backgroundColor,
    required this.topSampleY,
    required this.bottomSampleY,
    required this.onChanged,
    required this.child,
    this.topLeadingXRatio = 0.08,
    this.topActionXRatio = 0.92,
    this.bottomSlotXRatios = const [0.09, 0.24, 0.39, 0.54],
    super.key,
  });

  final Color backgroundColor;
  final double topSampleY;
  final double bottomSampleY;
  final double topLeadingXRatio;
  final double topActionXRatio;
  final List<double> bottomSlotXRatios;
  final ValueChanged<ReaderOverlayTone> onChanged;
  final Widget child;

  @override
  State<ReaderOverlayToneSampler> createState() =>
      _ReaderOverlayToneSamplerState();
}

class _ReaderOverlayToneSamplerState extends State<ReaderOverlayToneSampler> {
  final GlobalKey _boundaryKey = GlobalKey();
  Timer? _timer;
  bool _sampling = false;
  bool _sampleAgain = false;
  ReaderOverlayTone? _lastTone;
  Animation<double>? _routeAnimation;
  Animation<double>? _secondaryAnimation;
  bool _tickersEnabled = true;
  final _scrollPolicy = ReaderToneSamplingPolicy();
  final _clock = Stopwatch()..start();

  // GPU readbacks compete with the route's glass/transition raster work.
  // Status listeners suspend sampling without adding a per-frame rebuild.
  bool get _canSample =>
      mounted &&
      _tickersEnabled &&
      (_routeAnimation == null ||
          _routeAnimation!.status == AnimationStatus.completed) &&
      (_secondaryAnimation == null ||
          _secondaryAnimation!.status == AnimationStatus.dismissed);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (_routeAnimation != route?.animation ||
        _secondaryAnimation != route?.secondaryAnimation) {
      _routeAnimation?.removeStatusListener(_routeStatusChanged);
      _secondaryAnimation?.removeStatusListener(_routeStatusChanged);
      _routeAnimation = route?.animation;
      _secondaryAnimation = route?.secondaryAnimation;
      _routeAnimation?.addStatusListener(_routeStatusChanged);
      _secondaryAnimation?.addStatusListener(_routeStatusChanged);
    }
    _tickersEnabled = TickerMode.valuesOf(context).enabled;
    _routeStatusChanged(AnimationStatus.dismissed);
  }

  void _routeStatusChanged(AnimationStatus _) {
    if (_canSample) {
      _scheduleSample();
    } else {
      _timer?.cancel();
      _timer = null;
      _sampleAgain = false;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scheduleSample());
  }

  @override
  void didUpdateWidget(covariant ReaderOverlayToneSampler oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.backgroundColor != widget.backgroundColor ||
        oldWidget.topSampleY != widget.topSampleY ||
        oldWidget.bottomSampleY != widget.bottomSampleY ||
        oldWidget.topLeadingXRatio != widget.topLeadingXRatio ||
        oldWidget.topActionXRatio != widget.topActionXRatio ||
        !listEquals(oldWidget.bottomSlotXRatios, widget.bottomSlotXRatios) ||
        oldWidget.child != widget.child) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scheduleSample());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _routeAnimation?.removeStatusListener(_routeStatusChanged);
    _secondaryAnimation?.removeStatusListener(_routeStatusChanged);
    super.dispose();
  }

  bool _handleScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is ScrollEndNotification) {
      _scrollPolicy.reset();
      _timer?.cancel();
      _timer = null;
      _scheduleSample(delay: const Duration(milliseconds: 60));
    } else if (notification is ScrollUpdateNotification &&
        _scrollPolicy.onScroll(notification.metrics.pixels, _clock.elapsed)) {
      _scheduleSample(delay: Duration.zero);
    }
    return false;
  }

  void _scheduleSample({Duration delay = const Duration(milliseconds: 90)}) {
    if (!_canSample) return;
    if (_sampling) {
      _sampleAgain = true;
      return;
    }
    if (_timer?.isActive ?? false) return;
    _timer = Timer(delay, () {
      _timer = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _sample());
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  List<double> _spotRatios(double center) => [
    (center - 0.025).clamp(0.01, 0.99),
    center.clamp(0.01, 0.99),
    (center + 0.025).clamp(0.01, 0.99),
  ];

  Future<void> _sample() async {
    if (!_canSample || _sampling) return;
    final renderObject = _boundaryKey.currentContext?.findRenderObject();
    if (renderObject is! RenderRepaintBoundary ||
        !renderObject.hasSize ||
        renderObject.debugNeedsPaint) {
      WidgetsBinding.instance.scheduleFrame();
      _scheduleSample();
      return;
    }
    _sampling = true;
    ui.Image? image;
    try {
      if (renderObject.size.isEmpty) return;
      image = await renderObject.toImage(
        pixelRatio: math.min(0.18, 128 / renderObject.size.width),
      );
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (!_canSample || data == null) return;
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final logicalHeight = renderObject.size.height;
      final topY = widget.topSampleY / logicalHeight;
      final bottomY = widget.bottomSampleY / logicalHeight;
      final prev = _lastTone;

      final topTitleLuminance = _medianLuminance(
        image,
        bytes,
        xRatios: const [0.34, 0.5, 0.66],
        yRatio: topY,
      );
      final topLeadingLuminance = _medianLuminance(
        image,
        bytes,
        xRatios: _spotRatios(widget.topLeadingXRatio),
        yRatio: topY,
      );
      final topActionLuminance = _medianLuminance(
        image,
        bytes,
        xRatios: _spotRatios(widget.topActionXRatio),
        yRatio: topY,
      );

      final bottomSlots = <Brightness>[];
      final slotLuminances = <double>[];
      for (var i = 0; i < widget.bottomSlotXRatios.length; i++) {
        final lum = _medianLuminance(
          image,
          bytes,
          xRatios: _spotRatios(widget.bottomSlotXRatios[i]),
          yRatio: bottomY,
        );
        slotLuminances.add(lum);
        bottomSlots.add(
          readerSurfaceBrightness(
            lum,
            previous: prev != null && i < prev.bottomSlots.length
                ? prev.bottomSlots[i]
                : prev?.bottom,
          ),
        );
      }

      final bottomFallbackLuminance = slotLuminances.isEmpty
          ? _medianLuminance(
              image,
              bytes,
              xRatios: const [0.1, 0.25, 0.4, 0.55],
              yRatio: bottomY,
            )
          : (List<double>.of(slotLuminances)..sort())[slotLuminances.length ~/
                2];

      final topTitle = readerSurfaceBrightness(
        topTitleLuminance,
        previous: prev?.topTitle,
      );
      final topLeading = readerSurfaceBrightness(
        topLeadingLuminance,
        previous: prev?.topLeading,
      );
      final topAction = readerSurfaceBrightness(
        topActionLuminance,
        previous: prev?.topAction,
      );
      final bottom = readerSurfaceBrightness(
        bottomFallbackLuminance,
        previous: prev?.bottom,
      );

      final nextTone = ReaderOverlayTone(
        top: topTitle,
        bottom: bottom,
        topLeading: topLeading,
        topTitle: topTitle,
        topAction: topAction,
        bottomSlots: bottomSlots,
      );
      if (_lastTone != nextTone) {
        _lastTone = nextTone;
        widget.onChanged(nextTone);
      }
    } on Object {
      // A frame can become dirty between the check and capture. The next
      // scroll/frame schedules another bounded attempt without surfacing UI.
    } finally {
      image?.dispose();
      _sampling = false;
      if (_sampleAgain) {
        _sampleAgain = false;
        _scheduleSample();
      }
    }
  }

  double _medianLuminance(
    ui.Image image,
    Uint8List bytes, {
    required List<double> xRatios,
    required double yRatio,
  }) {
    final values = <double>[];
    for (final yOffset in const [-0.012, 0.0, 0.012]) {
      final y = ((yRatio + yOffset).clamp(0.0, 1.0) * (image.height - 1))
          .round();
      for (final ratio in xRatios) {
        final x = (ratio.clamp(0.0, 1.0) * (image.width - 1)).round();
        final offset = (y * image.width + x) * 4;
        if (offset + 3 >= bytes.length) continue;
        final alpha = bytes[offset + 3] / 255;
        final color = Color.fromARGB(
          255,
          (bytes[offset] * alpha + widget.backgroundColor.r * 255 * (1 - alpha))
              .round(),
          (bytes[offset + 1] * alpha +
                  widget.backgroundColor.g * 255 * (1 - alpha))
              .round(),
          (bytes[offset + 2] * alpha +
                  widget.backgroundColor.b * 255 * (1 - alpha))
              .round(),
        );
        values.add(color.computeLuminance());
      }
    }
    if (values.isEmpty) return widget.backgroundColor.computeLuminance();
    values.sort();
    return values[values.length ~/ 2];
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: _handleScroll,
        child: RepaintBoundary(
          key: _boundaryKey,
          child: ColoredBox(color: widget.backgroundColor, child: widget.child),
        ),
      );
}
