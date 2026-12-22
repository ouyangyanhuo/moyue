import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/services/ink_image_processor.dart';

/// 全屏图片灯箱：单一解码缓存、纯 Transform 零重排展开、双指/双击缩放与单指下拉缩回。
class ImageLightbox extends StatefulWidget {
  const ImageLightbox({
    required this.bytes,
    this.sourceRect,
    this.intrinsicSize,
    this.sourceBorderRadius,
    this.previewCacheWidth,
    this.routeAnimation,
    super.key,
  });

  final Uint8List bytes;
  final Rect? sourceRect;
  final Size? intrinsicSize;
  final BorderRadius? sourceBorderRadius;
  final int? previewCacheWidth;
  final Animation<double>? routeAnimation;

  /// 从正文中图片的全局坐标平滑放大至全屏灯箱，关闭或下拉时原路缩回。
  static Future<void> show(
    BuildContext context,
    Uint8List bytes, {
    Rect? sourceRect,
    Size? intrinsicSize,
    BorderRadius? sourceBorderRadius,
    int? previewCacheWidth,
  }) {
    final display = DisplayPreferencesScope.maybeOf(context);
    final inkMode = display?.isInkMode ?? false;
    final reduced = moyueReduceMotionOf(context);
    return Navigator.of(context).push<void>(
      _ImageLightboxRoute(
        bytes: bytes,
        sourceRect: sourceRect,
        intrinsicSize: intrinsicSize,
        sourceBorderRadius: sourceBorderRadius ?? BorderRadius.circular(12),
        previewCacheWidth: previewCacheWidth,
        inkMode: inkMode,
        reduceMotion: reduced,
      ),
    );
  }

  @override
  State<ImageLightbox> createState() => _ImageLightboxState();
}

class _ImageLightboxState extends State<ImageLightbox>
    with TickerProviderStateMixin {
  static const double _maxScale = 5;

  final TransformationController _transform = TransformationController();
  late final AnimationController _snapBackController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );
  late final AnimationController _zoomAnimController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );
  Animation<Matrix4>? _zoomAnimation;
  TapDownDetails? _doubleTapDetails;
  Future<ui.Image?>? _inkFuture;
  ui.Image? _inkImage;
  bool? _inkDark;

  ImageProvider? _previewProvider;
  ImageProvider? _fullProvider;
  int? _fullCacheWidth;

  Offset _dragOffset = Offset.zero;
  Offset _snapStartOffset = Offset.zero;
  bool _dragging = false;
  Rect? _dragDismissStartRect;

  @override
  void initState() {
    super.initState();
    _previewProvider = ResizeImage.resizeIfNeeded(
      widget.previewCacheWidth,
      null,
      MemoryImage(widget.bytes),
    );
    _snapBackController.addListener(() {
      final t = MoyueMotion.continuityCurve.transform(
        _snapBackController.value,
      );
      setState(() {
        _dragOffset = Offset.lerp(_snapStartOffset, Offset.zero, t)!;
      });
    });
    _zoomAnimController.addListener(() {
      final value = _zoomAnimation?.value;
      if (value != null) _transform.value = value;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    final maxPixels = (math.max(size.width, size.height) * pixelRatio)
        .ceil()
        .clamp(1, 2048);
    final intrinsicW = widget.intrinsicSize?.width.ceil();
    final targetWidth = intrinsicW != null && intrinsicW > 0
        ? math.min(intrinsicW, maxPixels)
        : maxPixels;
    if (_fullProvider == null || _fullCacheWidth != targetWidth) {
      _fullCacheWidth = targetWidth;
      _fullProvider = ResizeImage.resizeIfNeeded(
        targetWidth,
        null,
        MemoryImage(widget.bytes),
      );
    }

    final display = DisplayPreferencesScope.maybeOf(context);
    if (!(display?.isInkMode ?? false)) return;
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (_inkFuture != null && _inkDark == dark) return;
    _inkImage?.dispose();
    _inkImage = null;
    _inkDark = dark;
    _inkFuture =
        InkImageProcessor.process(
          widget.bytes,
          dark: dark,
          maximumDimension: 2048,
          targetPixelWidth: (size.width * pixelRatio).ceil().clamp(1, 2048),
          targetPixelHeight: (size.height * pixelRatio).ceil().clamp(1, 2048),
        ).then((image) {
          if (!mounted) {
            image?.dispose();
          } else {
            _inkImage = image;
          }
          return image;
        });
  }

  @override
  void dispose() {
    _zoomAnimController.dispose();
    _snapBackController.dispose();
    _transform.dispose();
    _inkImage?.dispose();
    super.dispose();
  }

  bool get _isZoomed => _transform.value.getMaxScaleOnAxis() > 1.02;

  double get _dragProgress => (_dragOffset.distance / 280.0).clamp(0.0, 1.0);

  double get _dragScale => 1.0 - 0.18 * _dragProgress;

  void _animateTransformTo(Matrix4 target) {
    _zoomAnimController.stop();
    if (moyueReduceMotionOf(context)) {
      _transform.value = target;
      return;
    }
    _zoomAnimation = Matrix4Tween(begin: _transform.value.clone(), end: target)
        .animate(
          CurvedAnimation(
            parent: _zoomAnimController,
            curve: MoyueMotion.continuityCurve,
          ),
        );
    _zoomAnimController.duration = MoyueMotion.duration(
      context,
      const Duration(milliseconds: 240),
    );
    if (_zoomAnimController.duration == Duration.zero) {
      _transform.value = target;
    } else {
      _zoomAnimController.forward(from: 0);
    }
  }

  void _handleDoubleTap() {
    if (_dragging) return;
    if (_isZoomed) {
      _animateTransformTo(Matrix4.identity());
      return;
    }
    const targetScale = _maxScale * 0.6;
    final viewport = MediaQuery.sizeOf(context);
    final position = _doubleTapDetails?.localPosition ??
        Offset(viewport.width / 2, viewport.height / 2);
    final tx = (-position.dx * (targetScale - 1)).clamp(
      viewport.width * (1 - targetScale),
      0.0,
    );
    final ty = (-position.dy * (targetScale - 1)).clamp(
      viewport.height * (1 - targetScale),
      0.0,
    );
    final target = Matrix4.identity()
      ..translateByDouble(tx, ty, 0, 1)
      ..scaleByDouble(targetScale, targetScale, 1, 1);
    _animateTransformTo(target);
  }

  void _handleInteractionStart(ScaleStartDetails details) {
    _zoomAnimController.stop();
    if (details.pointerCount >= 2) {
      if (_dragging || _dragOffset != Offset.zero) {
        _snapBackController.stop();
        setState(() {
          _dragging = false;
          _dragOffset = Offset.zero;
        });
      }
      return;
    }
    if (_isZoomed ||
        MoyueMotion.isInkModeOf(context) ||
        moyueReduceMotionOf(context)) {
      return;
    }
    _snapBackController.stop();
    setState(() => _dragging = true);
  }

  void _handleInteractionUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount >= 2 || details.scale != 1.0) {
      if (_dragging || _dragOffset != Offset.zero) {
        setState(() {
          _dragging = false;
          _dragOffset = Offset.zero;
        });
      }
      return;
    }
    if (!_dragging || _isZoomed) return;
    setState(() {
      _dragOffset += Offset(
        details.focalPointDelta.dx * 0.35,
        details.focalPointDelta.dy,
      );
    });
  }

  void _handleInteractionEnd(ScaleEndDetails details) {
    if (_dragging) {
      // A second finger joining an active single-finger drag triggers onEnd
      // with pointerCount > 0 right before the two-finger pinch starts.
      if (details.pointerCount > 0) {
        setState(() {
          _dragging = false;
          _dragOffset = Offset.zero;
        });
        return;
      }
      final velocity = details.velocity.pixelsPerSecond.dy;
      final shouldDismiss = _dragOffset.dy.abs() > 105 || velocity.abs() > 620;
      if (shouldDismiss) {
        final viewport = MediaQuery.sizeOf(context);
        final dest = _fittedDestRect(viewport, widget.intrinsicSize);
        final scale = _dragScale;
        _dragDismissStartRect = Rect.fromCenter(
          center: dest.center + _dragOffset,
          width: dest.width * scale,
          height: dest.height * scale,
        );
        setState(() => _dragging = false);
        moyuePopCurrentRoute(context);
        return;
      }
      _snapStartOffset = _dragOffset;
      setState(() => _dragging = false);
      _snapBackController.duration = MoyueMotion.duration(
        context,
        const Duration(milliseconds: 280),
      );
      if (_snapBackController.duration == Duration.zero) {
        setState(() => _dragOffset = Offset.zero);
      } else {
        _snapBackController.forward(from: 0);
      }
      return;
    }
    if (!_isZoomed && _transform.value != Matrix4.identity()) {
      _transform.value = Matrix4.identity();
    }
  }

  void _close() {
    if (_isZoomed) {
      _transform.value = Matrix4.identity();
    }
    moyuePopCurrentRoute(context);
  }

  @override
  Widget build(BuildContext context) {
    final inkMode =
        DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false;
    final reduced = moyueReduceMotionOf(context);
    final colors = Theme.of(context).colorScheme;
    final baseBackground = inkMode ? colors.surface : Colors.black;
    final viewport = MediaQuery.sizeOf(context);
    final origin = widget.sourceRect;
    final hasVisibleOrigin =
        origin != null &&
        !origin.isEmpty &&
        (Offset.zero & viewport).overlaps(origin);
    final dest = _fittedDestRect(
      viewport,
      widget.intrinsicSize ?? origin?.size,
    );
    final routeAnimation = widget.routeAnimation;

    final Widget imageNode = SizedBox(
      width: dest.width,
      height: dest.height,
      child: RepaintBoundary(child: _buildImage(inkMode)),
    );

    Widget buildContent(double routeValue, AnimationStatus routeStatus) {
      final isTransitioning = routeValue < 0.9999;
      final isReversing = routeStatus == AnimationStatus.reverse;

      if (inkMode) {
        return _buildScaffold(
          baseBackground: baseBackground,
          scrimOpacity: 1,
          chromeOpacity: 1,
          colors: colors,
          inkMode: true,
          imageLayer: Center(child: imageNode),
        );
      }

      if (reduced || !hasVisibleOrigin) {
        final fade = routeValue.clamp(0.0, 1.0);
        return Opacity(
          opacity: fade,
          child: _buildScaffold(
            baseBackground: baseBackground,
            scrimOpacity: (1.0 - _dragProgress * 0.65).clamp(0.35, 1.0),
            chromeOpacity: (1.0 - _dragProgress * 2.5).clamp(0.0, 1.0),
            colors: colors,
            inkMode: false,
            imageLayer: Center(
              child: Transform.translate(
                offset: _dragOffset,
                child: Transform.scale(scale: _dragScale, child: imageNode),
              ),
            ),
          ),
        );
      }

      final t = isReversing
          ? 1.0 -
                MoyueMotion.continuityCurve.transform(
                  (1.0 - routeValue).clamp(0.0, 1.0),
                )
          : MoyueMotion.continuityCurve.transform(routeValue.clamp(0.0, 1.0));

      final double dx;
      final double dy;
      final double scaleX;
      final double scaleY;
      final BorderRadius radius;
      final double scrimOpacity;
      final double chromeOpacity;

      if (isTransitioning) {
        final endRect = isReversing && _dragDismissStartRect != null
            ? _dragDismissStartRect!
            : dest;
        final current = Rect.lerp(origin, endRect, t)!;
        dx = current.center.dx - dest.center.dx;
        dy = current.center.dy - dest.center.dy;
        scaleX = dest.width <= 0 ? 1.0 : current.width / dest.width;
        scaleY = dest.height <= 0 ? 1.0 : current.height / dest.height;
        radius = BorderRadius.lerp(
          widget.sourceBorderRadius ?? BorderRadius.circular(12),
          BorderRadius.zero,
          t,
        )!;
        final startScrim = isReversing && _dragDismissStartRect != null
            ? (1.0 - _dragProgress * 0.65).clamp(0.35, 1.0)
            : 1.0;
        scrimOpacity = (startScrim * t).clamp(0.0, 1.0);
        chromeOpacity = ((t - 0.48) / 0.52).clamp(0.0, 1.0);
      } else {
        dx = _dragOffset.dx;
        dy = _dragOffset.dy;
        scaleX = _dragScale;
        scaleY = _dragScale;
        radius = BorderRadius.zero;
        scrimOpacity = (1.0 - _dragProgress * 0.65).clamp(0.35, 1.0);
        chromeOpacity = (1.0 - _dragProgress * 2.5).clamp(0.0, 1.0);
      }

      // Keep the widget tree shape constant across opening -> settled -> closing
      // so the decoded image texture is never unmounted or re-decoded mid-flight.
      final transformedImage = Center(
        child: Transform.translate(
          offset: Offset(dx, dy),
          child: Transform(
            alignment: Alignment.center,
            transform: Matrix4.diagonal3Values(scaleX, scaleY, 1),
            child: ClipRRect(borderRadius: radius, child: imageNode),
          ),
        ),
      );

      return _buildScaffold(
        baseBackground: baseBackground,
        scrimOpacity: scrimOpacity,
        chromeOpacity: chromeOpacity,
        colors: colors,
        inkMode: false,
        imageLayer: transformedImage,
      );
    }

    if (routeAnimation == null) {
      return buildContent(1.0, AnimationStatus.completed);
    }

    return AnimatedBuilder(
      animation: routeAnimation,
      builder: (context, _) =>
          buildContent(routeAnimation.value, routeAnimation.status),
    );
  }

  Widget _buildScaffold({
    required Color baseBackground,
    required double scrimOpacity,
    required double chromeOpacity,
    required ColorScheme colors,
    required bool inkMode,
    required Widget imageLayer,
  }) {
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: baseBackground.withValues(alpha: scrimOpacity),
          body: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _close,
                  onDoubleTapDown: (details) => _doubleTapDetails = details,
                  onDoubleTap: _handleDoubleTap,
                  child: InteractiveViewer(
                    transformationController: _transform,
                    minScale: 1.0,
                    maxScale: _maxScale,
                    panEnabled: true,
                    scaleEnabled: true,
                    trackpadScrollCausesScale: true,
                    clipBehavior: Clip.none,
                    onInteractionStart: _handleInteractionStart,
                    onInteractionUpdate: _handleInteractionUpdate,
                    onInteractionEnd: _handleInteractionEnd,
                    child: imageLayer,
                  ),
                ),
              ),
              SafeArea(
                child: Align(
                  alignment: DisplayPreferencesScope.isLeftHandedOf(context)
                      ? Alignment.topLeft
                      : Alignment.topRight,
                  child: Opacity(
                    opacity: chromeOpacity,
                    alwaysIncludeSemantics: true,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: IconButton(
                        icon: Icon(
                          Icons.close_rounded,
                          color: inkMode ? colors.onSurface : Colors.white,
                        ),
                        onPressed: _close,
                        tooltip: context.l10n.close,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildImage(bool inkMode) {
    if (!inkMode) {
      final preview = _previewProvider!;
      final full = _fullProvider ?? preview;
      return Image(
        image: full,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded || frame != null) return child;
          // Paint the already-cached reader thumbnail synchronously on frame 0
          // so the open transition never stalls on full-res decode.
          return Image(
            image: preview,
            fit: BoxFit.contain,
            gaplessPlayback: true,
          );
        },
      );
    }
    return FutureBuilder<ui.Image?>(
      future: _inkFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator.adaptive());
        }
        final image = snapshot.data;
        if (image == null) {
          return Center(child: Text(context.l10n.rssImageLoadFailed));
        }
        return RawImage(image: image, fit: BoxFit.contain);
      },
    );
  }
}

Rect _fittedDestRect(Size viewport, Size? intrinsicSize) {
  if (intrinsicSize == null || intrinsicSize.isEmpty) {
    final side = math.min(viewport.width, viewport.height);
    return Rect.fromCenter(
      center: viewport.center(Offset.zero),
      width: side,
      height: side,
    );
  }
  final fitted = applyBoxFit(BoxFit.contain, intrinsicSize, viewport);
  return Rect.fromCenter(
    center: viewport.center(Offset.zero),
    width: fitted.destination.width,
    height: fitted.destination.height,
  );
}

class _ImageLightboxRoute extends PageRoute<void> {
  _ImageLightboxRoute({
    required this.bytes,
    required this.sourceRect,
    required this.intrinsicSize,
    required this.sourceBorderRadius,
    required this.previewCacheWidth,
    required this.inkMode,
    required this.reduceMotion,
  }) : super(allowSnapshotting: false);

  final Uint8List bytes;
  final Rect? sourceRect;
  final Size? intrinsicSize;
  final BorderRadius sourceBorderRadius;
  final int? previewCacheWidth;
  final bool inkMode;
  final bool reduceMotion;

  @override
  bool get opaque => false;

  @override
  bool get barrierDismissible => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration {
    if (inkMode) return Duration.zero;
    if (reduceMotion) return MoyueMotion.reducedFade;
    return MoyueMotion.isDesktopPlatform
        ? const Duration(milliseconds: 340)
        : const Duration(milliseconds: 480);
  }

  @override
  Duration get reverseTransitionDuration {
    if (inkMode) return Duration.zero;
    if (reduceMotion) return MoyueMotion.reducedFade;
    return MoyueMotion.isDesktopPlatform
        ? const Duration(milliseconds: 280)
        : const Duration(milliseconds: 420);
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => RepaintBoundary(
    child: ImageLightbox(
      bytes: bytes,
      sourceRect: sourceRect,
      intrinsicSize: intrinsicSize,
      sourceBorderRadius: sourceBorderRadius,
      previewCacheWidth: previewCacheWidth,
      routeAnimation: animation,
    ),
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}
