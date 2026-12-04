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
    if (renderObject is! _RenderToneSamplingBoundary ||
        !renderObject.hasSize ||
        renderObject.debugNeedsPaint) {
      WidgetsBinding.instance.scheduleFrame();
      _scheduleSample();
      return;
    }
    _sampling = true;
    try {
      final size = renderObject.size;
      if (size.isEmpty) return;
      final pixelRatio = math.min(0.18, 128 / size.width);
      final background = widget.backgroundColor;
      final slotRatios = widget.bottomSlotXRatios;
      // Capture both strips from the same frame before awaiting GPU readback.
      final (topLuminances, bottomLuminances) = await (
        _sampleBand(
          renderObject,
          size,
          pixelRatio: pixelRatio,
          sampleY: widget.topSampleY,
          background: background,
          spots: [
            const [0.34, 0.5, 0.66],
            _spotRatios(widget.topLeadingXRatio),
            _spotRatios(widget.topActionXRatio),
          ],
        ),
        _sampleBand(
          renderObject,
          size,
          pixelRatio: pixelRatio,
          sampleY: widget.bottomSampleY,
          background: background,
          spots: slotRatios.isEmpty
              ? const [
                  [0.1, 0.25, 0.4, 0.55],
                ]
              : slotRatios.map(_spotRatios).toList(growable: false),
        ),
      ).wait;
      if (!_canSample || topLuminances == null || bottomLuminances == null) {
        return;
      }
      final prev = _lastTone;
      final bottomSlots = <Brightness>[];
      for (var i = 0; i < slotRatios.length; i++) {
        bottomSlots.add(
          readerSurfaceBrightness(
            bottomLuminances[i],
            previous: prev != null && i < prev.bottomSlots.length
                ? prev.bottomSlots[i]
                : prev?.bottom,
          ),
        );
      }
      bottomLuminances.sort();

      final topTitle = readerSurfaceBrightness(
        topLuminances[0],
        previous: prev?.topTitle,
      );
      final topLeading = readerSurfaceBrightness(
        topLuminances[1],
        previous: prev?.topLeading,
      );
      final topAction = readerSurfaceBrightness(
        topLuminances[2],
        previous: prev?.topAction,
      );
      final bottom = readerSurfaceBrightness(
        bottomLuminances[bottomLuminances.length ~/ 2],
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
      _sampling = false;
      if (_sampleAgain) {
        _sampleAgain = false;
        _scheduleSample();
      }
    }
  }

  Future<List<double>?> _sampleBand(
    _RenderToneSamplingBoundary boundary,
    Size size, {
    required double pixelRatio,
    required double sampleY,
    required Color background,
    required List<List<double>> spots,
  }) async {
    final lastRow = (size.height * pixelRatio).ceil() - 1;
    final yRatio = sampleY / size.height;
    final rows = [
      for (final offset in const [-0.012, 0.0, 0.012])
        ((yRatio + offset).clamp(0.0, 1.0) * lastRow).round(),
    ];
    // Use the same pixel grid as the previous full-viewport capture.
    final first = rows.first;
    final sampleRows = rows.map((row) => row - first).toList(growable: false);
    final image = await boundary.captureBand(
      Rect.fromLTWH(
        0,
        first / pixelRatio,
        size.width,
        (rows.last - first + 1) / pixelRatio,
      ),
      pixelRatio: pixelRatio,
    );
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return null;
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      return [
        for (final spot in spots)
          _medianLuminance(
            image.width,
            bytes,
            xRatios: spot,
            rows: sampleRows,
            background: background,
          ),
      ];
    } finally {
      image.dispose();
    }
  }

  double _medianLuminance(
    int width,
    Uint8List bytes, {
    required List<double> xRatios,
    required Iterable<int> rows,
    required Color background,
  }) {
    final values = <double>[];
    for (final y in rows) {
      for (final ratio in xRatios) {
        final x = (ratio.clamp(0.0, 1.0) * (width - 1)).round();
        final offset = (y * width + x) * 4;
        if (offset + 3 >= bytes.length) continue;
        final alpha = bytes[offset + 3] / 255;
        final color = Color.fromARGB(
          255,
          (bytes[offset] * alpha + background.r * 255 * (1 - alpha)).round(),
          (bytes[offset + 1] * alpha + background.g * 255 * (1 - alpha))
              .round(),
          (bytes[offset + 2] * alpha + background.b * 255 * (1 - alpha))
              .round(),
        );
        values.add(color.computeLuminance());
      }
    }
    if (values.isEmpty) return background.computeLuminance();
    values.sort();
    return values[values.length ~/ 2];
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: _handleScroll,
        child: _ToneSamplingBoundary(
          key: _boundaryKey,
          child: ColoredBox(color: widget.backgroundColor, child: widget.child),
        ),
      );
}

class _ToneSamplingBoundary extends RepaintBoundary {
  const _ToneSamplingBoundary({super.key, required super.child});

  @override
  _RenderToneSamplingBoundary createRenderObject(BuildContext context) =>
      _RenderToneSamplingBoundary();
}

class _RenderToneSamplingBoundary extends RenderRepaintBoundary {
  Future<ui.Image> captureBand(Rect bounds, {required double pixelRatio}) {
    assert(!debugNeedsPaint);
    return (layer! as OffsetLayer).toImage(bounds, pixelRatio: pixelRatio);
  }
}
