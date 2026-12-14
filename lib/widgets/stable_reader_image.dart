import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/services/ink_image_processor.dart';
import 'package:moyue_application/widgets/missing_resource_placeholder.dart';

/// Decode to physical display pixels while retaining the original aspect ratio.
/// The encoded bytes stay in the session cache for full-resolution lightboxes.
int? readerImageDecodeWidth({
  required Size source,
  required Size display,
  required double pixelRatio,
  BoxFit fit = BoxFit.contain,
}) {
  if (source.isEmpty ||
      display.isEmpty ||
      !pixelRatio.isFinite ||
      pixelRatio <= 0) {
    return null;
  }
  final fitted = applyBoxFit(fit, source, display);
  final scale =
      math.max(
        fitted.destination.width / fitted.source.width,
        fitted.destination.height / fitted.source.height,
      ) *
      pixelRatio;
  if (!scale.isFinite || scale >= 1) return null;
  return (source.width * scale).ceil().clamp(1, source.width.ceil());
}

/// Retain geometry for the session. Only visible/nearby widgets may pin
/// encoded bytes over the LRU budget.
class ReaderImageSessionCache {
  ReaderImageSessionCache({
    this.maxEncodedBytes = 24 * 1024 * 1024,
    this.maxDecodedBytes = 40 * 1024 * 1024,
  });

  final int? maxDecodedBytes;
  final _decoded = <_ReaderImageData, Object>{};
  int _decodedBytes = 0;
  int get estimatedDecodedBytes => _decodedBytes;

  void _rememberDecode(Object key, _ReaderImageData data, int? width) {
    if (maxDecodedBytes == null) {
      data.decodedWidths.add(width);
      return;
    }
    if (!identical(_entries[key]?.data, data)) return;
    _decoded.remove(data);
    _decoded[data] = key;
    if (data.decodedWidths.add(width)) {
      _decodedBytes += data.cost(width);
    }
    _trimDecoded();
  }

  void _forgetDecode(_ReaderImageData data) {
    if (_decoded.remove(data) != null) {
      for (final width in data.decodedWidths) {
        _decodedBytes -= data.cost(width);
      }
    }
    data.evictDecoded();
  }

  void _trimDecoded() {
    final limit = maxDecodedBytes;
    if (limit == null || _decodedBytes <= limit) return;
    for (final data in _decoded.keys.toList(growable: false)) {
      if (!_active.containsKey(_decoded[data])) _forgetDecode(data);
      if (_decodedBytes <= limit) break;
    }
  }

  final int? maxEncodedBytes;
  final Map<Object, _ReaderImageCacheEntry> _entries = {};
  final _active = <Object, int>{};
  final _dimensions = <Object, Size>{};
  int _encodedBytes = 0;

  _ReaderImageData? _dataFor(Object key) {
    final entry = _entries[key];
    if (entry != null && maxEncodedBytes != null) {
      _entries.remove(key);
      _entries[key] = entry;
    }
    return entry?.data;
  }

  void _retain(Object key) {
    if (maxEncodedBytes != null || maxDecodedBytes != null) {
      _active.update(key, (count) => count + 1, ifAbsent: () => 1);
    }
  }

  void _release(Object key) {
    final count = _active[key];
    if (count == null) return;
    if (count == 1) {
      _active.remove(key);
      _trimDecoded();
      _trim();
    } else {
      _active[key] = count - 1;
    }
  }

  void _trim() {
    final limit = maxEncodedBytes;
    if (limit == null || _encodedBytes <= limit) return;
    final keys = _entries.keys.toList(growable: false);
    for (final key in keys) {
      if (_active.containsKey(key)) continue;
      final data = _entries[key]?.data;
      if (data == null) continue;
      _entries.remove(key);
      _encodedBytes -= data.bytes.length;
      _forgetDecode(data);
      data.dispose();
      if (_encodedBytes <= limit) break;
    }
  }

  Future<_ReaderImageData?>? _futureFor(Object key) => _entries[key]?.future;

  /// Returns already-downloaded encoded image bytes for [key], if available.
  Uint8List? cachedBytesFor(Object key) => _entries[key]?.data?.bytes;

  Future<_ReaderImageData?> _load(
    Object key,
    Future<_ReaderImageData?> Function() loader,
  ) {
    final existing = _entries[key];
    if (existing != null) return existing.future;
    late final _ReaderImageCacheEntry entry;
    final future = loader().then((data) {
      // A page/cache may be cleared while the resource is still loading.
      if (!identical(_entries[key], entry)) {
        data?.dispose();
        return null;
      }
      entry.data = data;
      if (data != null) _dimensions[key] = data.size;
      _encodedBytes += data?.bytes.length ?? 0;
      _trim();
      return data;
    });
    entry = _ReaderImageCacheEntry(future);
    _entries[key] = entry;
    return future;
  }

  int get length => _entries.length;
  int get encodedBytes => _encodedBytes;
  Size? dimensionsFor(Object key) => _dimensions[key];

  void clear() {
    for (final entry in _entries.values) {
      entry.data?.evictDecoded();
      entry.data?.dispose();
    }
    _entries.clear();
    _dimensions.clear();
    _decoded.clear();
    _decodedBytes = 0;
    _encodedBytes = 0;
  }
}

/// Geometry + bytes reported when a user taps a [StableReaderImage].
class ReaderImageTapPayload {
  const ReaderImageTapPayload({
    required this.bytes,
    required this.sourceRect,
    required this.intrinsicSize,
    this.previewCacheWidth,
  });

  final Uint8List bytes;
  final Rect? sourceRect;
  final Size intrinsicSize;
  final int? previewCacheWidth;
}

/// Loads a reader image without letting its first decoded frame change layout.
///
/// The encoded dimensions are read first. Moyue then paints a placeholder with
/// the final image bounds for at least one frame, and only reveals the decoded
/// image after Flutter reports that its first frame is ready.
class StableReaderImage extends StatefulWidget {
  const StableReaderImage({
    required this.loader,
    required this.cacheKey,
    this.sessionCache,
    this.width,
    this.height,
    this.maxHeight,
    this.maxHeightAspectLimit = 3.0,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
    this.placeholderAspectRatio = 16 / 9,
    this.prepareDimensions = false,
    this.semanticLabel,
    this.onTap,
    this.onTapImage,
    this.errorBuilder,
    super.key,
  });

  final Future<Uint8List?> Function() loader;
  final Object cacheKey;
  final ReaderImageSessionCache? sessionCache;
  final double? width;
  final double? height;

  /// Optional vertical cap (e.g. one EPUB page height) applied proportionally
  /// when the image aspect ratio is within [maxHeightAspectLimit], so tall
  /// illustrations fit cleanly on a standalone page without squashing extreme
  /// long-scroll strips.
  final double? maxHeight;
  final double maxHeightAspectLimit;
  final BoxFit fit;
  final AlignmentGeometry alignment;
  final double placeholderAspectRatio;

  /// For local book images only. Read encoded dimensions close to the
  /// viewport, but leave decoding to Image.memory once visible.
  final bool prepareDimensions;
  final String? semanticLabel;
  final ValueChanged<Uint8List>? onTap;
  final ValueChanged<ReaderImageTapPayload>? onTapImage;
  final WidgetBuilder? errorBuilder;

  @override
  State<StableReaderImage> createState() => _StableReaderImageState();
}

/// One scroll subscription and one post-layout pass per viewport. Faraway
/// images skip ancestor walks and transforms until they can enter the margin.
class _ImageViewport {
  _ImageViewport(this.position);
  static final _byPosition = Expando<_ImageViewport>();
  static _ImageViewport of(ScrollPosition position) =>
      _byPosition[position] ??= _ImageViewport(position);

  final ScrollPosition position;
  final _clients = <_StableReaderImageState>{};

  // Mounts and dimension updates may arrive in bulk, before the nearest
  // scroll position is even attached. Batch those checks as well.
  static final _initial = <_StableReaderImageState>{};
  static bool _initialPending = false;
  static void enqueue(_StableReaderImageState state) {
    _initial.add(state);
    if (_initialPending) return;
    _initialPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initialPending = false;
      final batch = _initial.toList(growable: false);
      _initial.clear();
      for (final image in batch) {
        if (image.mounted) image._checkVisibility();
      }
    });
  }

  bool _pending = false;
  void add(_StableReaderImageState state) {
    if (_clients.isEmpty) position.addListener(_schedule);
    _clients.add(state);
  }

  void remove(_StableReaderImageState state) {
    if (_clients.remove(state) && _clients.isEmpty) {
      position.removeListener(_schedule);
    }
  }

  void _schedule() {
    if (_pending) return;
    _pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pending = false;
      if (_clients.isEmpty || !position.hasContentDimensions) return;
      for (final state in _clients.toList(growable: false)) {
        if (!state.mounted || !_clients.contains(state)) continue;
        if (state._hasEnteredViewport) {
          state._checkDistance();
        } else if (!_initial.contains(state) &&
            (!position.hasPixels || !state._stillDistant(position))) {
          state._checkVisibility();
        }
      }
    });
  }
}

class _StableReaderImageState extends State<StableReaderImage>
    with AutomaticKeepAliveClientMixin {
  final GlobalKey _imageBoxKey = GlobalKey();
  Future<_ReaderImageData?>? _future;
  _ReaderImageData? _resolvedData;
  final List<ScrollPosition> _scrollPositions = [];
  bool _hasEnteredViewport = false;
  bool _preparing = false;
  bool _reveal = false;
  bool _revealScheduled = false;

  @override
  bool get wantKeepAlive =>
      _hasEnteredViewport && widget.sessionCache?.maxEncodedBytes == null;

  ScrollPosition? _watching;
  double _lastCheck = 0;
  double _gap = 0, _lastPixels = 0, _extent = 0, _dimension = 0;
  bool _stillDistant(ScrollPosition p) =>
      _scrollPositions.length == 1 &&
      _gap > 0 &&
      p.maxScrollExtent == _extent &&
      p.viewportDimension == _dimension &&
      (p.pixels - _lastPixels).abs() < _gap;
  bool _pinned = false;

  List<ScrollPosition> _collectAncestorScrollPositions() {
    final positions = <ScrollPosition>[];
    context.visitAncestorElements((element) {
      if (element is StatefulElement && element.state is ScrollableState) {
        final position = (element.state as ScrollableState).position;
        if (!positions.contains(position)) {
          positions.add(position);
        }
      }
      return true;
    });
    return positions;
  }

  void _clearScrollListeners() {
    for (final position in _scrollPositions) {
      _ImageViewport.of(position).remove(this);
    }
    _scrollPositions.clear();
  }

  void _syncScrollListeners() {
    _gap = 0;
    if (_hasEnteredViewport) {
      _clearScrollListeners();
      return;
    }
    final next = _collectAncestorScrollPositions();
    for (final position in _scrollPositions) {
      if (!next.contains(position)) {
        _ImageViewport.of(position).remove(this);
      }
    }
    for (final position in next) {
      if (!_scrollPositions.contains(position)) {
        _ImageViewport.of(position).add(this);
      }
    }
    _scrollPositions
      ..clear()
      ..addAll(next);
  }

  /// Resolves the ancestor [ScrollPosition] that actually owns [viewport].
  ///
  /// Widgets embedded inside a non-scrolling inner [Scrollable] (such as a
  /// `WidgetSpan` inside `EditableText` within an outer `CustomScrollView`)
  /// otherwise get the inner `EditableText` position from `Scrollable.maybeOf`,
  /// which never scrolls and never fires visibility updates.
  ScrollPosition? _viewportScrollPosition(RenderAbstractViewport? viewport) {
    if (viewport == null) return null;
    final viewportAncestors = <RenderObject>{};
    RenderObject? cursor = viewport;
    while (cursor != null) {
      viewportAncestors.add(cursor);
      cursor = cursor.parent;
    }
    ScrollPosition? matched;
    context.visitAncestorElements((element) {
      if (element is StatefulElement && element.state is ScrollableState) {
        final scrollableRender = element.findRenderObject();
        if (scrollableRender != null &&
            viewportAncestors.contains(scrollableRender)) {
          matched = (element.state as ScrollableState).position;
          return false;
        }
      }
      return true;
    });
    return matched;
  }

  void _scheduleWatchLoaded() {
    if (!mounted ||
        !_hasEnteredViewport ||
        (widget.sessionCache?.maxEncodedBytes == null &&
            widget.sessionCache?.maxDecodedBytes == null)) {
      return;
    }
    final box = context.findRenderObject();
    if (box is RenderBox && box.attached) {
      final viewport = RenderAbstractViewport.maybeOf(box);
      _watchLoaded(
        _viewportScrollPosition(viewport) ??
            Scrollable.maybeOf(context)?.position,
      );
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_hasEnteredViewport) return;
      final currentBox = context.findRenderObject();
      final viewport = currentBox is RenderBox && currentBox.attached
          ? RenderAbstractViewport.maybeOf(currentBox)
          : null;
      _watchLoaded(
        _viewportScrollPosition(viewport) ??
            Scrollable.maybeOf(context)?.position,
      );
    });
  }

  void _pin() {
    if (_pinned) return;
    widget.sessionCache?._retain(widget.cacheKey);
    _pinned = true;
  }

  void _unpin(StableReaderImage owner) {
    if (_pinned) owner.sessionCache?._release(owner.cacheKey);
    _pinned = false;
    if (_watching != null) _ImageViewport.of(_watching!).remove(this);
    _watching = null;
  }

  void _watchLoaded(ScrollPosition? position) {
    if (position == null ||
        (widget.sessionCache?.maxEncodedBytes == null &&
            widget.sessionCache?.maxDecodedBytes == null) ||
        _watching == position) {
      return;
    }
    if (_watching != null) _ImageViewport.of(_watching!).remove(this);
    _watching = position;
    _lastCheck = position.hasPixels ? position.pixels : 0;
    _ImageViewport.of(position).add(this);
  }

  // Whole-document selection keeps offscreen elements mounted. Release their
  // FutureBuilder and ImageStream once they are well outside the viewport.
  void _checkDistance() {
    final position = _watching;
    if (position == null ||
        !position.hasContentDimensions ||
        (position.pixels - _lastCheck).abs() <
            position.viewportDimension * .75) {
      return;
    }
    _lastCheck = position.pixels;

    if (!mounted || position != _watching || !_hasEnteredViewport) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return;
    final bounds = MatrixUtils.transformRect(
      box.getTransformTo(viewport),
      Offset.zero & box.size,
    );
    if (bounds.overlaps(
      viewport.paintBounds.inflate(position.viewportDimension),
    )) {
      return;
    }
    _unpin(widget);
    setState(() {
      _hasEnteredViewport = _preparing = false;
      _future = null;
      _resolvedData = null;
    });
    _syncScrollListeners();
  }

  @override
  void initState() {
    super.initState();
    _restoreCachedImage();
    _scheduleVisibilityCheck();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_hasEnteredViewport) {
      _scheduleWatchLoaded();
    }
    _syncScrollListeners();
    _scheduleVisibilityCheck();
  }

  @override
  void didUpdateWidget(covariant StableReaderImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cacheKey != widget.cacheKey ||
        oldWidget.sessionCache != widget.sessionCache) {
      _unpin(oldWidget);
      _future = null;
      _resolvedData = null;
      _hasEnteredViewport = false;
      _preparing = false;
      _reveal = false;
      _revealScheduled = false;
      _restoreCachedImage();
      if (_hasEnteredViewport) {
        _scheduleWatchLoaded();
      }
      _syncScrollListeners();
      updateKeepAlive();
      _scheduleVisibilityCheck();
    }
  }

  @override
  void dispose() {
    _ImageViewport._initial.remove(this);
    _clearScrollListeners();
    _unpin(widget);
    if (widget.sessionCache == null) _resolvedData?.dispose();
    super.dispose();
  }

  void _restoreCachedImage() {
    final cache = widget.sessionCache;
    final cachedData = cache?._dataFor(widget.cacheKey);
    final cachedFuture = cache?._futureFor(widget.cacheKey);
    if (widget.prepareDimensions && cachedData != null) return;
    if (cachedData != null || cachedFuture != null) _pin();
    if (cachedData != null) {
      _resolvedData = cachedData;
      _hasEnteredViewport = true;
      _reveal = true;
      return;
    }
    if (cachedFuture != null) {
      _future = cachedFuture;
      _hasEnteredViewport = true;
    }
  }

  void _scheduleVisibilityCheck() {
    if (mounted && !_hasEnteredViewport) _ImageViewport.enqueue(this);
  }

  void _checkVisibility() {
    if (_hasEnteredViewport) return;
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      _scheduleVisibilityCheck();
      return;
    }
    final viewport = RenderAbstractViewport.maybeOf(renderObject);
    final position = _viewportScrollPosition(viewport);
    if (position == null ||
        viewport == null ||
        !position.hasContentDimensions) {
      _beginLoad(position);
      return;
    }
    // Compare painted rectangles in the same coordinate system. Reveal
    // offsets are scroll destinations, not the leading/trailing image edges.
    final bounds = MatrixUtils.transformRect(
      renderObject.getTransformTo(viewport),
      Offset.zero & renderObject.size,
    );
    if (_scrollPositions.length == 1 && position == _scrollPositions.first) {
      final axis = position.axis;
      final rect = viewport.paintBounds;
      _dimension = position.viewportDimension;
      _extent = position.maxScrollExtent;
      _lastPixels = position.pixels;
      final distance = axis == Axis.vertical
          ? math.max(bounds.top - rect.bottom, rect.top - bounds.bottom)
          : math.max(bounds.left - rect.right, rect.left - bounds.right);
      _gap = distance - (widget.prepareDimensions ? _dimension * .5 : 0);
    }
    if (!bounds.isEmpty && bounds.overlaps(viewport.paintBounds)) {
      _beginLoad(position);
    } else if (widget.prepareDimensions &&
        !_preparing &&
        widget.sessionCache?.dimensionsFor(widget.cacheKey) == null &&
        bounds.overlaps(
          viewport.paintBounds.inflate(viewport.paintBounds.height * 0.5),
        )) {
      final cache = widget.sessionCache;
      if (cache == null) return;
      final key = widget.cacheKey;
      _pin();
      _preparing = true;
      cache._load(key, _load).then((data) {
        if (!mounted ||
            widget.cacheKey != key ||
            widget.sessionCache != cache ||
            _hasEnteredViewport) {
          return;
        }
        // Geometry lives in the session even when encoded bytes are evicted.
        _unpin(widget);
        if (data == null) return;
        setState(() => _preparing = false);
        _scheduleVisibilityCheck();
      });
    }
  }

  void _beginLoad([ScrollPosition? viewportPosition]) {
    if (_hasEnteredViewport) return;
    _pin();
    if (viewportPosition != null) {
      _watchLoaded(viewportPosition);
    } else {
      _scheduleWatchLoaded();
    }
    final cachedData = widget.sessionCache?._dataFor(widget.cacheKey);
    final cachedFuture = widget.sessionCache?._futureFor(widget.cacheKey);
    _hasEnteredViewport = true;
    _clearScrollListeners();
    if (_watching != null) _ImageViewport.of(_watching!).add(this);
    if (cachedData != null) {
      _resolvedData = cachedData;
      _reveal = true;
    } else {
      _future =
          cachedFuture ??
          widget.sessionCache?._load(widget.cacheKey, _load) ??
          _load();
    }
    updateKeepAlive();
    if (mounted) setState(() {});
  }

  Future<_ReaderImageData?> _load() async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    try {
      final bytes = await widget.loader();
      if (bytes == null || bytes.isEmpty) return null;
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      return _ReaderImageData(
        bytes: bytes,
        pixelWidth: descriptor.width,
        pixelHeight: descriptor.height,
      );
    } on Object {
      return null;
    } finally {
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  void _scheduleReveal() {
    if (_reveal || _revealScheduled) return;
    _revealScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _reveal = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final resolvedData = _resolvedData;
    if (resolvedData != null) return _buildResolved(context, resolvedData);
    if (!_hasEnteredViewport || _future == null) {
      return _initialPlaceholder(context);
    }
    return FutureBuilder<_ReaderImageData?>(
      future: _future,
      builder: (context, snapshot) {
        final data = snapshot.data;
        if (snapshot.connectionState != ConnectionState.done) {
          return _initialPlaceholder(context);
        }
        if (data == null) {
          return widget.errorBuilder?.call(context) ??
              _initialPlaceholder(context, error: true);
        }
        // The encoded dimensions are now known, so the placeholder below is
        // already the image's final size. Reveal on the following frame; if the
        // decoder needs longer, the placeholder remains visible underneath.
        _scheduleReveal();
        return _buildResolved(context, data);
      },
    );
  }

  Widget _buildResolved(
    BuildContext context,
    _ReaderImageData data,
  ) => LayoutBuilder(
    builder: (context, constraints) {
      final size = _displaySize(constraints, data.size);
      final display = DisplayPreferencesScope.maybeOf(context);
      final inkMode = display?.isInkMode ?? false;
      final decodeWidth = readerImageDecodeWidth(
        source: Size(data.pixelWidth.toDouble(), data.pixelHeight.toDouble()),
        display: size,
        pixelRatio: MediaQuery.devicePixelRatioOf(context),
        fit: widget.fit,
      );
      if (!inkMode) {
        widget.sessionCache?._rememberDecode(
          widget.cacheKey,
          data,
          decodeWidth,
        );
      }
      final image = inkMode
          ? _buildInkImage(context, data, size)
          : Image.memory(
              data.bytes,
              cacheWidth: decodeWidth,
              width: size.width,
              height: size.height,
              fit: widget.fit,
              alignment: widget.alignment,
              gaplessPlayback: true,
              errorBuilder: (context, error, stackTrace) =>
                  widget.errorBuilder?.call(context) ??
                  const MissingResourcePlaceholder(),
              frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
                if (frame != null || wasSynchronouslyLoaded) {
                  _scheduleReveal();
                }
                return _revealStack(context, child);
              },
            );
      final result = SizedBox(
        key: _imageBoxKey,
        width: size.width,
        height: size.height,
        child: image,
      );
      if (widget.onTap == null && widget.onTapImage == null) return result;
      return Semantics(
        button: true,
        image: true,
        label: widget.semanticLabel,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            Rect? sourceRect;
            final renderBox = _imageBoxKey.currentContext?.findRenderObject();
            if (renderBox is RenderBox && renderBox.hasSize) {
              sourceRect =
                  renderBox.localToGlobal(Offset.zero) & renderBox.size;
            }
            widget.onTapImage?.call(
              ReaderImageTapPayload(
                bytes: data.bytes,
                sourceRect: sourceRect,
                intrinsicSize: Size(
                  data.pixelWidth.toDouble(),
                  data.pixelHeight.toDouble(),
                ),
                previewCacheWidth: decodeWidth,
              ),
            );
            widget.onTap?.call(data.bytes);
          },
          child: result,
        ),
      );
    },
  );

  Widget _buildInkImage(
    BuildContext context,
    _ReaderImageData data,
    Size size,
  ) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    int bucket(double logical) =>
        (((logical * pixelRatio).ceil() + 63) ~/ 64 * 64).clamp(64, 1280);
    return FutureBuilder<ui.Image?>(
      future: data.inkImage(
        dark: dark,
        targetPixelWidth: bucket(size.width),
        targetPixelHeight: bucket(size.height),
      ),
      builder: (context, snapshot) {
        final image = snapshot.data;
        if (image == null) {
          return _placeholder(
            context,
            error: snapshot.connectionState == ConnectionState.done,
          );
        }
        _scheduleReveal();
        return _revealStack(
          context,
          RawImage(
            image: image,
            width: size.width,
            height: size.height,
            fit: widget.fit,
            alignment: widget.alignment,
            filterQuality: FilterQuality.medium,
          ),
        );
      },
    );
  }

  Widget _revealStack(BuildContext context, Widget child) => Stack(
    fit: StackFit.expand,
    children: [
      _placeholder(context),
      AnimatedOpacity(
        key: const ValueKey('stable-reader-image-content'),
        opacity: _reveal ? 1 : 0,
        duration: moyueMotionDuration(
          context,
          const Duration(milliseconds: 120),
        ),
        child: child,
      ),
    ],
  );

  Size _displaySize(BoxConstraints constraints, Size data) {
    final ratio = data.aspectRatio;
    var width = widget.width;
    var height = widget.height;
    if (width != null && !width.isFinite) width = null;
    if (height != null && !height.isFinite) height = null;

    final maxWidth = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : data.width;
    if (width == null && height == null) {
      width = math.min(data.width, maxWidth);
      height = width / ratio;
    } else if (width == null) {
      width = height! * ratio;
      if (width > maxWidth) {
        width = maxWidth;
        height = width / ratio;
      }
    } else if (height == null) {
      width = width.clamp(math.min(1.0, maxWidth), maxWidth);
      height = width / ratio;
    }
    final capHeight = widget.maxHeight;
    if (capHeight != null &&
        capHeight.isFinite &&
        capHeight > 0 &&
        height > capHeight &&
        ratio > 0 &&
        (1.0 / ratio) <= widget.maxHeightAspectLimit) {
      height = capHeight;
      width = math.min(maxWidth, height * ratio);
    }
    return constraints.constrain(Size(width, height));
  }

  Widget _initialPlaceholder(BuildContext context, {bool error = false}) {
    final size = widget.sessionCache?.dimensionsFor(widget.cacheKey);
    if (size != null) {
      return LayoutBuilder(
        builder: (context, constraints) => SizedBox.fromSize(
          size: _displaySize(constraints, size),
          child: _placeholder(context, error: error),
        ),
      );
    }
    if (widget.width != null && widget.height != null) {
      return SizedBox(
        width: widget.width,
        height: widget.height,
        child: _placeholder(context, error: error),
      );
    }
    final aspect = AspectRatio(
      aspectRatio: widget.placeholderAspectRatio,
      child: _placeholder(context, error: error),
    );
    final capHeight = widget.maxHeight;
    if (capHeight != null &&
        capHeight.isFinite &&
        capHeight > 0 &&
        widget.placeholderAspectRatio > 0 &&
        (1.0 / widget.placeholderAspectRatio) <= widget.maxHeightAspectLimit) {
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: capHeight),
        child: aspect,
      );
    }
    return aspect;
  }

  Widget _placeholder(BuildContext context, {bool error = false}) => ColoredBox(
    key: const ValueKey('stable-reader-image-placeholder'),
    color: Theme.of(context).colorScheme.surfaceContainerHighest
        .withValues(alpha: 0.62),
    child: error
        ? const MissingResourcePlaceholder()
        : Center(
            child: Icon(
              error ? Icons.broken_image_outlined : Icons.image_outlined,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
  );
}

class _ReaderImageData {
  _ReaderImageData({
    required this.bytes,
    required this.pixelWidth,
    required this.pixelHeight,
  });

  final Uint8List bytes;
  final int pixelWidth;
  final int pixelHeight;
  Size get size => Size(pixelWidth.toDouble(), pixelHeight.toDouble());
  final decodedWidths = <int?>{};
  int cost(int? width) {
    final w = width ?? pixelWidth;
    return w * (pixelHeight * w / pixelWidth).ceil() * 4;
  }

  void evictDecoded() {
    for (final width in decodedWidths) {
      final provider = ResizeImage.resizeIfNeeded(
        width,
        null,
        MemoryImage(bytes),
      );
      provider.evict();
    }
    decodedWidths.clear();
  }

  final Map<String, Future<ui.Image?>> _inkImages = {};
  final Set<ui.Image> _resolvedInkImages = {};
  bool _disposed = false;

  Future<ui.Image?> inkImage({
    required bool dark,
    required int targetPixelWidth,
    required int targetPixelHeight,
  }) {
    final key = '$dark:$targetPixelWidth:$targetPixelHeight';
    final existing = _inkImages[key];
    if (existing != null) return existing;
    final future =
        InkImageProcessor.process(
          bytes,
          dark: dark,
          targetPixelWidth: targetPixelWidth,
          targetPixelHeight: targetPixelHeight,
        ).then((image) {
          if (_disposed) {
            image?.dispose();
            return null;
          }
          if (image != null) _resolvedInkImages.add(image);
          return image;
        });
    _inkImages[key] = future;
    return future;
  }

  void dispose() {
    _disposed = true;
    for (final image in _resolvedInkImages) {
      image.dispose();
    }
    _resolvedInkImages.clear();
    _inkImages.clear();
  }
}

class _ReaderImageCacheEntry {
  _ReaderImageCacheEntry(this.future);

  final Future<_ReaderImageData?> future;
  _ReaderImageData? data;
}
