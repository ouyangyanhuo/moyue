import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:moyue_application/core/display/display_preferences.dart';

class ReaderOverlayTone {
  const ReaderOverlayTone({
    required this.top,
    required this.bottom,
    this.secondaryBottom,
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
  final Brightness? secondaryBottom;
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
      secondaryBottom == other.secondaryBottom &&
      topLeading == other.topLeading &&
      topTitle == other.topTitle &&
      topAction == other.topAction &&
      listEquals(bottomSlots, other.bottomSlots);

  @override
  int get hashCode => Object.hash(
    top,
    bottom,
    secondaryBottom,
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
    this.secondaryBottomSampleY,
    this.sampleRevision,
    this.enabledListenable,
    this.topLeadingXRatio = 0.08,
    this.topActionXRatio = 0.92,
    this.bottomSlotXRatios = const [0.09, 0.24, 0.39, 0.54],
    super.key,
  });

  final Color backgroundColor;
  final double topSampleY;
  final double bottomSampleY;
  final double? secondaryBottomSampleY;
  final Object? sampleRevision;
  final ValueListenable<bool>? enabledListenable;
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
  static const int _maxPaintRetries = 3;
  static const Duration _captureTimeout = Duration(milliseconds: 500);

  final GlobalKey _boundaryKey = GlobalKey();
  Timer? _timer;
  Timer? _captureWatchdog;
  bool _sampling = false;
  bool _sampleAgain = false;
  bool _scrolling = false;
  int _paintRetryCount = 0;
  ReaderOverlayTone? _lastTone;
  Animation<double>? _routeAnimation;
  Animation<double>? _secondaryAnimation;
  bool _tickersEnabled = true;
  bool _opaqueGlass = false;

  bool get _chromeEnabled => widget.enabledListenable?.value ?? true;

  // GPU readbacks compete with route transitions, scrolling, and glass raster
  // work. Only sample when visible, resting, active on screen, and when the
  // glass tint does not already dominate foreground contrast.
  bool get _canSample =>
      mounted &&
      _tickersEnabled &&
      _chromeEnabled &&
      !_opaqueGlass &&
      !_scrolling &&
      (_routeAnimation == null ||
          _routeAnimation!.status == AnimationStatus.completed) &&
      (_secondaryAnimation == null ||
          _secondaryAnimation!.status == AnimationStatus.dismissed);

  @override
  void initState() {
    super.initState();
    widget.enabledListenable?.addListener(_onEnabledChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scheduleSample();
    });
  }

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
    _opaqueGlass = DisplayPreferencesScope.glassOpacityOf(context) >= 0.65;
    _routeStatusChanged(AnimationStatus.dismissed);
  }

  void _onEnabledChanged() {
    if (!mounted) return;
    if (_canSample) {
      _scheduleSample();
    } else {
      _cancelPending();
    }
  }

  void _cancelPending() {
    _timer?.cancel();
    _timer = null;
    _captureWatchdog?.cancel();
    _captureWatchdog = null;
    _sampleAgain = false;
    _paintRetryCount = 0;
  }

  Future<T?> _awaitWithWatchdog<T>(Future<T?> future) {
    final completer = Completer<T?>();
    _captureWatchdog?.cancel();
    _captureWatchdog = Timer(_captureTimeout, () {
      _captureWatchdog = null;
      if (!completer.isCompleted) completer.complete(null);
    });
    future.then(
      (value) {
        _captureWatchdog?.cancel();
        _captureWatchdog = null;
        if (!completer.isCompleted) completer.complete(value);
      },
      onError: (Object _) {
        _captureWatchdog?.cancel();
        _captureWatchdog = null;
        if (!completer.isCompleted) completer.complete(null);
      },
    );
    return completer.future;
  }

  void _routeStatusChanged(AnimationStatus _) {
    if (!mounted) return;
    if (_canSample) {
      _scheduleSample();
    } else {
      _cancelPending();
    }
  }

  @override
  void didUpdateWidget(covariant ReaderOverlayToneSampler oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabledListenable != widget.enabledListenable) {
      oldWidget.enabledListenable?.removeListener(_onEnabledChanged);
      widget.enabledListenable?.addListener(_onEnabledChanged);
      if (!_chromeEnabled) _cancelPending();
    }
    if (oldWidget.backgroundColor != widget.backgroundColor ||
        oldWidget.topSampleY != widget.topSampleY ||
        oldWidget.bottomSampleY != widget.bottomSampleY ||
        oldWidget.secondaryBottomSampleY != widget.secondaryBottomSampleY ||
        oldWidget.sampleRevision != widget.sampleRevision ||
        oldWidget.topLeadingXRatio != widget.topLeadingXRatio ||
        oldWidget.topActionXRatio != widget.topActionXRatio ||
        !listEquals(oldWidget.bottomSlotXRatios, widget.bottomSlotXRatios)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scheduleSample();
      });
    }
  }

  @override
  void dispose() {
    _cancelPending();
    widget.enabledListenable?.removeListener(_onEnabledChanged);
    _routeAnimation?.removeStatusListener(_routeStatusChanged);
    _secondaryAnimation?.removeStatusListener(_routeStatusChanged);
    super.dispose();
  }

  bool _handleScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is ScrollStartNotification ||
        notification is ScrollUpdateNotification) {
      _scrolling = true;
      _cancelPending();
    } else if (notification is ScrollEndNotification) {
      _scrolling = false;
      _cancelPending();
      if (_canSample) {
        _scheduleSample(delay: const Duration(milliseconds: 240));
      }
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
      if (!_canSample) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_sample());
      });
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
        !renderObject.attached ||
        !renderObject.hasSize) {
      return;
    }
    if (renderObject.debugNeedsPaint || !renderObject.canCaptureLayer) {
      if (_paintRetryCount >= _maxPaintRetries) {
        _paintRetryCount = 0;
        return;
      }
      _paintRetryCount++;
      WidgetsBinding.instance.scheduleFrame();
      _scheduleSample();
      return;
    }
    _paintRetryCount = 0;
    _sampling = true;
    try {
      final size = renderObject.size;
      if (size.isEmpty || size.width < 2 || size.height < 2) return;
      final pixelRatio = math.min(0.18, 128 / size.width);
      final background = widget.backgroundColor;
      final slotRatios = widget.bottomSlotXRatios;
      // Run top and bottom band readbacks serially with a strict timeout so two
      // simultaneous Impeller OffsetLayer.toImage calls can never deadlock the
      // raster thread or stall route completion.
      final topLuminances = await _sampleBand(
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
      );
      if (!_canSample || topLuminances == null) return;
      final bottomLuminances = await _sampleBand(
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
      );
      if (!_canSample || bottomLuminances == null) return;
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

      Brightness? secondaryBottom;
      if (widget.secondaryBottomSampleY != null) {
        final secondaryLuminances = await _sampleBand(
          renderObject,
          size,
          pixelRatio: pixelRatio,
          sampleY: widget.secondaryBottomSampleY!,
          background: background,
          spots: const [
            [0.2, 0.5, 0.8],
          ],
        );
        if (!_canSample) return;
        if (secondaryLuminances != null && secondaryLuminances.isNotEmpty) {
          secondaryBottom = readerSurfaceBrightness(
            secondaryLuminances.first,
            previous: prev?.secondaryBottom ?? prev?.bottom,
          );
        }
      }

      final nextTone = ReaderOverlayTone(
        top: topTitle,
        bottom: bottom,
        secondaryBottom: secondaryBottom,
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
      // A frame can become dirty or detach between the check and capture.
      // Ignore quietly rather than stalling or crashing the reader.
    } finally {
      _sampling = false;
      if (_sampleAgain) {
        _sampleAgain = false;
        if (_canSample) _scheduleSample();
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
    if (!boundary.attached || !boundary.canCaptureLayer) return null;
    final lastRow = math.max(0, (size.height * pixelRatio).ceil() - 1);
    final yRatio = (sampleY / size.height).clamp(0.0, 1.0);
    final rows = [
      for (final offset in const [-0.012, 0.0, 0.012])
        ((yRatio + offset).clamp(0.0, 1.0) * lastRow).round(),
    ];
    // Use the same pixel grid as the previous full-viewport capture.
    final first = rows.first;
    final sampleRows = rows.map((row) => row - first).toList(growable: false);
    final bandHeight = (rows.last - first + 1) / pixelRatio;
    if (bandHeight <= 0 || !bandHeight.isFinite) return null;
    final image = await _awaitWithWatchdog(
      boundary.captureBand(
        Rect.fromLTWH(0, first / pixelRatio, size.width, bandHeight),
        pixelRatio: pixelRatio,
      ),
    );
    if (image == null) return null;
    try {
      final data = await _awaitWithWatchdog(
        image.toByteData(format: ui.ImageByteFormat.rawRgba),
      );
      if (data == null || !mounted) return null;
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
  bool get canCaptureLayer =>
      attached && hasSize && !debugNeedsPaint && layer is OffsetLayer;

  Future<ui.Image?> captureBand(Rect bounds, {required double pixelRatio}) async {
    if (!canCaptureLayer ||
        bounds.isEmpty ||
        bounds.width <= 0 ||
        bounds.height <= 0 ||
        pixelRatio <= 0) {
      return null;
    }
    final currentLayer = layer;
    if (currentLayer is! OffsetLayer) return null;
    return currentLayer.toImage(bounds, pixelRatio: pixelRatio);
  }
}
