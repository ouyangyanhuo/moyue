import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/services/ink_image_processor.dart';

/// 全屏图片灯箱：共享元素矩形展开、双指/双击缩放、单指下拉缩回原图。
class ImageLightbox extends StatefulWidget {
  const ImageLightbox({
    required this.bytes,
    this.intrinsicSize,
    this.onDragDismissStart,
    super.key,
  });

  final Uint8List bytes;
  final Size? intrinsicSize;
  final ValueChanged<Rect>? onDragDismissStart;

  /// 从正文中图片的全局坐标平滑放大至全屏灯箱，关闭或下拉时原路缩回。
  static Future<void> show(
    BuildContext context,
    Uint8List bytes, {
    Rect? sourceRect,
    Size? intrinsicSize,
    BorderRadius? sourceBorderRadius,
  }) {
    final display = DisplayPreferencesScope.maybeOf(context);
    final inkMode = display?.isInkMode ?? false;
    final reduced = moyueReduceMotionOf(context);
    final predictiveBack = display?.effectivePredictiveBackEnabled ?? true;
    return Navigator.of(context).push<void>(
      _ImageLightboxRoute(
        bytes: bytes,
        sourceRect: sourceRect,
        intrinsicSize: intrinsicSize,
        sourceBorderRadius: sourceBorderRadius ?? BorderRadius.circular(12),
        inkMode: inkMode,
        reduceMotion: reduced,
        predictiveBackEnabled: predictiveBack,
      ),
    );
  }

  @override
  State<ImageLightbox> createState() => _ImageLightboxState();
}

class _ImageLightboxState extends State<ImageLightbox>
    with SingleTickerProviderStateMixin {
  static const double _maxScale = 5;

  final TransformationController _transform = TransformationController();
  late final AnimationController _snapBackController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );
  TapDownDetails? _doubleTapDetails;
  Future<ui.Image?>? _inkFuture;
  ui.Image? _inkImage;
  bool? _inkDark;

  Offset _dragOffset = Offset.zero;
  Offset _snapStartOffset = Offset.zero;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _snapBackController.addListener(() {
      final t = MoyueMotion.continuityCurve.transform(
        _snapBackController.value,
      );
      setState(() {
        _dragOffset = Offset.lerp(_snapStartOffset, Offset.zero, t)!;
      });
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final display = DisplayPreferencesScope.maybeOf(context);
    if (!(display?.isInkMode ?? false)) return;
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (_inkFuture != null && _inkDark == dark) return;
    _inkImage?.dispose();
    _inkImage = null;
    _inkDark = dark;
    final size = MediaQuery.sizeOf(context);
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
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
    _snapBackController.dispose();
    _transform.dispose();
    _inkImage?.dispose();
    super.dispose();
  }

  bool get _isZoomed => _transform.value.getMaxScaleOnAxis() > 1.02;

  double get _dragProgress =>
      (_dragOffset.distance / 280.0).clamp(0.0, 1.0);

  double get _dragScale => 1.0 - 0.18 * _dragProgress;

  void _handleDoubleTap() {
    final targetScale = _maxScale * 0.6;
    if (_transform.value != Matrix4.identity()) {
      _transform.value = Matrix4.identity();
      return;
    }
    final position = _doubleTapDetails?.localPosition;
    if (position == null) {
      _transform.value = Matrix4.identity()
        ..scaleByDouble(targetScale, targetScale, 1, 1);
      return;
    }
    _transform.value = Matrix4.identity()
      ..translateByDouble(
        -position.dx * (targetScale - 1),
        -position.dy * (targetScale - 1),
        0,
        1,
      )
      ..scaleByDouble(targetScale, targetScale, 1, 1);
  }

  void _handleVerticalDragStart(DragStartDetails details) {
    if (_isZoomed ||
        MoyueMotion.isInkModeOf(context) ||
        moyueReduceMotionOf(context)) {
      return;
    }
    _snapBackController.stop();
    setState(() => _dragging = true);
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    setState(() {
      _dragOffset += Offset(details.delta.dx * 0.35, details.delta.dy);
    });
  }

  void _handleVerticalDragEnd(DragEndDetails details) {
    if (!_dragging) return;
    final velocity = details.primaryVelocity ?? 0;
    final shouldDismiss =
        _dragOffset.dy.abs() > 105 || velocity.abs() > 620;
    if (shouldDismiss) {
      final viewport = MediaQuery.sizeOf(context);
      final dest = _fittedDestRect(viewport, widget.intrinsicSize);
      final scale = _dragScale;
      final draggedRect = Rect.fromCenter(
        center: dest.center + _dragOffset,
        width: dest.width * scale,
        height: dest.height * scale,
      );
      widget.onDragDismissStart?.call(draggedRect);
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
  }

  @override
  Widget build(BuildContext context) {
    final inkMode =
        DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false;
    final colors = Theme.of(context).colorScheme;
    final baseBackground = inkMode ? colors.surface : Colors.black;
    final scrimOpacity = (1.0 - _dragProgress * 0.65).clamp(0.35, 1.0);
    final chromeOpacity = (1.0 - _dragProgress * 2.5).clamp(0.0, 1.0);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            moyuePopCurrentRoute(context),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: baseBackground.withValues(alpha: scrimOpacity),
          body: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  onTap: () => moyuePopCurrentRoute(context),
                  onDoubleTapDown: (details) => _doubleTapDetails = details,
                  onDoubleTap: _handleDoubleTap,
                  onVerticalDragStart: _handleVerticalDragStart,
                  onVerticalDragUpdate: _handleVerticalDragUpdate,
                  onVerticalDragEnd: _handleVerticalDragEnd,
                  child: InteractiveViewer(
                    transformationController: _transform,
                    maxScale: _maxScale,
                    child: Center(
                      child: Transform.translate(
                        offset: _dragOffset,
                        child: Transform.scale(
                          scale: _dragScale,
                          child: RepaintBoundary(child: _image(inkMode)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              SafeArea(
                child: Align(
                  alignment: Alignment.topRight,
                  child: Opacity(
                    opacity: chromeOpacity,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: IconButton(
                        icon: Icon(
                          Icons.close_rounded,
                          color: inkMode ? colors.onSurface : Colors.white,
                        ),
                        onPressed: () => moyuePopCurrentRoute(context),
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

  Widget _image(bool inkMode) {
    if (!inkMode) {
      return Image.memory(
        widget.bytes,
        fit: BoxFit.contain,
        gaplessPlayback: true,
      );
    }
    return FutureBuilder<ui.Image?>(
      future: _inkFuture,
      builder: (context, snapshot) {
        final image = snapshot.data;
        if (image == null) {
          return const Center(child: CircularProgressIndicator.adaptive());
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
    required this.inkMode,
    required this.reduceMotion,
    required this.predictiveBackEnabled,
  }) : super(allowSnapshotting: false);

  final Uint8List bytes;
  final Rect? sourceRect;
  final Size? intrinsicSize;
  final BorderRadius sourceBorderRadius;
  final bool inkMode;
  final bool reduceMotion;
  final bool predictiveBackEnabled;

  Rect? _dragDismissStartRect;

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
  bool get popGestureEnabled =>
      predictiveBackEnabled && super.popGestureEnabled;

  @override
  Duration get transitionDuration {
    if (inkMode) return Duration.zero;
    if (reduceMotion) return MoyueMotion.reducedFade;
    return MoyueMotion.isDesktopPlatform
        ? const Duration(milliseconds: 320)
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
      intrinsicSize: intrinsicSize,
      onDragDismissStart: (rect) => _dragDismissStartRect = rect,
    ),
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (inkMode) return child;
    if (animation.status == AnimationStatus.completed) {
      return child;
    }
    if (reduceMotion || sourceRect == null) {
      return FadeTransition(opacity: animation, child: child);
    }

    final viewport = MediaQuery.sizeOf(context);
    final origin = sourceRect!;
    final isVisibleOrigin = (Offset.zero & viewport).overlaps(origin);
    if (!isVisibleOrigin) {
      return FadeTransition(opacity: animation, child: child);
    }

    final isReversing = animation.status == AnimationStatus.reverse;
    final dest = _fittedDestRect(viewport, intrinsicSize ?? origin.size);
    final endRect = isReversing && _dragDismissStartRect != null
        ? _dragDismissStartRect!
        : dest;

    final t = MoyueMotion.continuityCurve.transform(animation.value);
    final currentRect = Rect.lerp(origin, endRect, t)!;
    final radius = BorderRadius.lerp(sourceBorderRadius, BorderRadius.zero, t)!;
    final closeOpacity = ((t - 0.48) / 0.52).clamp(0.0, 1.0);

    return Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          child: ColoredBox(
            color: Colors.black.withValues(alpha: t.clamp(0.0, 1.0)),
          ),
        ),
        Positioned.fromRect(
          rect: currentRect,
          child: ClipRRect(
            borderRadius: radius,
            child: Image.memory(
              bytes,
              fit: BoxFit.cover,
              gaplessPlayback: true,
            ),
          ),
        ),
        SafeArea(
          child: Align(
            alignment: Alignment.topRight,
            child: Opacity(
              opacity: closeOpacity,
              child: const Padding(
                padding: EdgeInsets.all(8),
                child: IgnorePointer(
                  child: IconButton(
                    icon: Icon(Icons.close_rounded, color: Colors.white),
                    onPressed: null,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
