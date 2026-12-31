import 'dart:async' show unawaited;
import 'dart:math' as math;
import 'dart:ui' as ui show Image, ImageFilter, lerpDouble;

import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:flutter/physics.dart' show SpringSimulation;
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/widgets/moyue_glass_strip.dart';
import 'package:moyue_application/widgets/moyue_live_liquid_glass.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

export 'package:prism_ui/icons/icons.dart' show Glyph, Glyphs;

/// Thin-stroke `prism_ui` [Glyph] icons (24x24 grid, 1.8dp stroke) shared by
/// Moyue's anchored [prism.PopupMenu] entries.
abstract final class MoyueMenuGlyphs {
  /// Minimal `Tt` glyph matching FlClash's size submenu icon.
  static const textSize = Glyph([
    GlyphPolyline([
      GlyphVertex(3.5, 6),
      GlyphVertex(14.5, 6),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(9, 6),
      GlyphVertex(9, 19),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(13.5, 11.5),
      GlyphVertex(20.5, 11.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(17, 11.5),
      GlyphVertex(17, 19),
    ], role: GlyphRole.line),
  ]);

  /// Three vertical bars for document statistics.
  static const stats = Glyph([
    GlyphPolyline([
      GlyphVertex(5.5, 19),
      GlyphVertex(5.5, 13),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12, 19),
      GlyphVertex(12, 5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(18.5, 19),
      GlyphVertex(18.5, 9.5),
    ], role: GlyphRole.line),
  ]);

  /// Crisp four-point star for title suggestion.
  static const sparkle = Glyph([
    GlyphPath(
      'M12 3.5C12.8 8.2 15.8 11.2 20.5 12'
      'C15.8 12.8 12.8 15.8 12 20.5'
      'C11.2 15.8 8.2 12.8 3.5 12'
      'C8.2 11.2 11.2 8.2 12 3.5Z',
      role: GlyphRole.line,
    ),
  ]);

  /// Clockwise reload arc for article extraction & library sync.
  static const extract = Glyph([
    GlyphArc(12, 12, 7.2, math.pi * 0.2, math.pi * 1.55, role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(17.1, 3.6),
      GlyphVertex(17.1, 6.9, 0.4),
      GlyphVertex(13.8, 6.9),
    ], role: GlyphRole.line),
  ]);

  /// Bookmark ribbon for saving to or opening from library.
  static const bookmark = Glyph([
    GlyphPolyline(
      [
        GlyphVertex(6, 4, 2),
        GlyphVertex(18, 4, 2),
        GlyphVertex(18, 20, 0.8),
        GlyphVertex(12, 15.8, 1),
        GlyphVertex(6, 20, 0.8),
      ],
      closed: true,
      role: GlyphRole.line,
    ),
  ]);

  /// Outward arrow from box for opening in external browser.
  static const openExternal = Glyph([
    GlyphPolyline([
      GlyphVertex(11.5, 5),
      GlyphVertex(5, 5, 2.2),
      GlyphVertex(5, 19, 2.2),
      GlyphVertex(19, 19, 2.2),
      GlyphVertex(19, 12.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(11.5, 12.5),
      GlyphVertex(19.5, 4.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(14.5, 4.5),
      GlyphVertex(19.5, 4.5, 0.4),
      GlyphVertex(19.5, 9.5),
    ], role: GlyphRole.line),
  ]);
}

/// Wraps a trigger button so [showMoyuePrismPopupMenu] can snapshot its
/// foreground and hide it during Prism's iOS 27 elastic droplet morph/return
/// animation — matching [prism.PopupAnchor]'s springy liquid motion without
/// interfering with custom glass strip or sliding-lens gestures.
class MoyuePrismPopupSource extends StatefulWidget {
  const MoyuePrismPopupSource({
    super.key,
    required this.child,
    this.bare = false,
  });

  final Widget child;

  /// Set true when [child] has no standalone glass surface of its own (for
  /// example an icon slot inside a shared [MoyueGlassActionGroup] pill).
  final bool bare;

  @override
  State<MoyuePrismPopupSource> createState() => MoyuePrismPopupSourceState();
}

class MoyuePrismPopupSourceState extends State<MoyuePrismPopupSource> {
  final GlobalKey _boundaryKey = GlobalKey();
  final ValueNotifier<bool> _hidden = ValueNotifier<bool>(false);

  void _setHidden(bool value) {
    if (!mounted || _hidden.value == value) return;
    _hidden.value = value;
    MoyueGlassStrip.markDirty(context);
  }

  /// Captures [widget.child] without live glass panes into [snapshot] and
  /// hides the resting control while the droplet platter owns the surface.
  bool captureInto(ValueNotifier<ui.Image?> snapshot) {
    if (!mounted) return false;
    final boundary = _boundaryKey.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary ||
        !boundary.hasSize ||
        boundary.debugNeedsPaint) {
      return false;
    }
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    try {
      snapshot.value = prism.LiquidGlass.withoutPanes(
        () => boundary.toImageSync(pixelRatio: pixelRatio),
      );
      _setHidden(true);
      return true;
    } on Object {
      return false;
    }
  }

  void reveal() => _setHidden(false);

  void releasePress() {
    if (mounted) {
      prism.ElasticPress.maybeOf(context)?.release();
    }
  }

  @override
  void dispose() {
    _hidden.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: _hidden,
      builder: (_, hidden, child) =>
          Opacity(opacity: hidden ? 0 : 1, child: child),
      child: RepaintBoundary(key: _boundaryKey, child: widget.child),
    );
  }
}

/// 仅截取按钮前景，供菜单开合动画使用。减动效时跳过截图。
Future<void> showMoyuePrismPopupMenu(
  BuildContext context, {
  required GlobalKey<MoyuePrismPopupSourceState> anchorKey,
  required List<prism.PopupMenuItem> items,
  Key? menuKey,
}) {
  final navigator = Navigator.of(context);
  final inkMode = context.isInkMode;
  final reduced = moyueReduceMotionOf(context);
  final source = anchorKey.currentState;

  final ValueNotifier<ui.Image?>? snapshot = (!reduced && source != null)
      ? ValueNotifier<ui.Image?>(null)
      : null;
  var capturedNow = false;
  if (snapshot != null && source != null) {
    source.releasePress();
    capturedNow = source.captureInto(snapshot);
  }

  final route = MoyueAnchoredPopupMenuRoute(
    navigator: navigator,
    anchorKey: anchorKey,
    placement: DisplayPreferencesScope.isLeftHandedOf(context)
        ? prism.PopupPlacement.overAnchorStart
        : prism.PopupPlacement.overAnchorEnd,
    disableGlass: inkMode,
    reduced: reduced,
    sourceImage: snapshot,
    bareSource: source?.widget.bare ?? false,
    builder: (_) => prism.PopupMenu(key: menuKey, items: items),
  );

  final future = navigator.push<void>(route);

  if (snapshot != null && source != null) {
    if (!capturedNow) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive && snapshot.value == null) {
          source.captureInto(snapshot);
        }
      });
    }
    route.animation?.addStatusListener((status) {
      if (status.isDismissed) {
        source.reveal();
      }
    });
    unawaited(
      route.completed.whenComplete(() {
        source.reveal();
        snapshot.value?.dispose();
        snapshot.dispose();
      }),
    );
  }

  return future;
}

/// 视频菜单关闭 LiquidGlassHost 图集抓取，改由 [liveGlassOverlay] 在合成器层渲染真液态玻璃；
/// 普通菜单只在墨模式下关闭玻璃。
class MoyueAnchoredPopupMenuRoute extends prism.AnchoredPopupRoute<void> {
  MoyueAnchoredPopupMenuRoute({
    required NavigatorState navigator,
    required GlobalKey anchorKey,
    required super.builder,
    required this.disableGlass,
    required this.reduced,
    this.liveGlassOverlay = false,
    super.placement = prism.PopupPlacement.overAnchorEnd,
    super.sourceColor = Colors.transparent,
    super.sourceImage,
    super.bareSource = false,
  }) : super(
         barrierLabel: MaterialLocalizations.of(navigator.context)
             .modalBarrierDismissLabel,
         anchorOf: () {
           final box =
               anchorKey.currentContext?.findRenderObject() as RenderBox?;
           if (box == null || !box.attached || !box.hasSize) return null;
           final ancestor = navigator.context.findRenderObject() as RenderBox?;
           return box.localToGlobal(Offset.zero, ancestor: ancestor) & box.size;
         },
       );

  final bool disableGlass;
  final bool reduced;

  /// When true (video overlays in non-Ink mode), keeps `LiquidGlassScope`
  /// disabled so `LiquidGlassHost` performs zero atlas captures, while wrapping
  /// the menu in a compositor-level [MoyueLiveLiquidGlass] surface that
  /// refracts live `TextureLayer` video frames directly.
  final bool liveGlassOverlay;

  static const double _menuCardRadius = 24.0;

  @override
  Duration get transitionDuration =>
      reduced ? Duration.zero : super.transitionDuration;

  @override
  Duration get reverseTransitionDuration =>
      reduced ? Duration.zero : super.reverseTransitionDuration;

  prism.ThemeData _liveGlassTheme(BuildContext context) {
    final base = prism.Theme.of(context);
    final videoScheme = moyueVideoPrismScheme(context);
    return prism.ThemeData(
      colorScheme: videoScheme.copyWith(
        onSurface: Colors.white,
        onSurfaceVariant: Colors.white.withValues(alpha: 0.72),
        // Make PopupMenuCard's built-in solid fill and interior-bleeding shadow
        // transparent so _LiveGlassPopupMorph owns the refracting surface and
        // outer-only even-odd shadow cleanly on the root layer.
        surfaceBright: Colors.transparent,
        surfaceContainer: Colors.transparent,
        surfaceContainerHigh: Colors.transparent,
        shadow: Colors.transparent,
      ),
      fontFamily: base.fontFamily,
      scaffoldBackgroundColor: base.scaffoldBackgroundColor,
    );
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    if (liveGlassOverlay) {
      return prism.Theme(
        data: _liveGlassTheme(context),
        child: prism.LiquidGlassScope(
          enabled: false,
          child: Builder(
            builder: (inner) =>
                super.buildPage(inner, animation, secondaryAnimation),
          ),
        ),
      );
    }
    if (!disableGlass) {
      return super.buildPage(context, animation, secondaryAnimation);
    }
    return prism.LiquidGlassScope(
      enabled: false,
      child: Builder(
        builder: (inner) =>
            super.buildPage(inner, animation, secondaryAnimation),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (liveGlassOverlay) {
      final anchor = anchorOf() ?? Rect.zero;
      final mediaQuery = MediaQuery.of(context);
      final safeInsets = mediaQuery.padding + mediaQuery.viewInsets;
      final videoScheme = moyueVideoPrismScheme(context);
      final fromStyle = moyueVideoGlassStyle(context);
      final toStyle = moyueVideoMenuGlassStyle(context);
      final menuShine = prism.LiquidGlassRim.menu(videoScheme).shine;
      final shadows = prism.menuShadows(videoScheme);

      return prism.Theme(
        data: _liveGlassTheme(context),
        child: prism.LiquidGlassScope(
          enabled: false,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTap: () {
                    if (isCurrent) navigator?.pop();
                  },
                ),
              ),
              CustomSingleChildLayout(
                delegate: _LiveGlassMenuLayoutDelegate(
                  anchor: anchor,
                  safeInsets: safeInsets,
                  placement: placement,
                ),
                child: _LiveGlassPopupMorph(
                  anchor: anchor,
                  animation: animation,
                  sourceImage: sourceImage,
                  fromStyle: fromStyle,
                  toStyle: toStyle,
                  menuShine: menuShine,
                  shadows: shadows,
                  devicePixelRatio: mediaQuery.devicePixelRatio,
                  reduced: reduced,
                  child: child,
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (!disableGlass) {
      return super.buildTransitions(
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }
    return prism.LiquidGlassScope(
      enabled: false,
      child: Builder(
        builder: (inner) =>
            super.buildTransitions(inner, animation, secondaryAnimation, child),
      ),
    );
  }
}

/// Replicates `prism_ui`'s iOS 27 spring + liquid goo droplet morph animation
/// (matching the audio player's speed menu 1:1), while painting the refracting
/// [MoyueLiveGlassSurfacePainter] platter directly on the root layer outside
/// the menu content's opacity/blur layers so live video frames blur and refract
/// continuously from frame 0 to completion.
class _LiveGlassPopupMorph extends SingleChildRenderObjectWidget {
  const _LiveGlassPopupMorph({
    required this.anchor,
    required this.animation,
    required this.sourceImage,
    required this.fromStyle,
    required this.toStyle,
    required this.menuShine,
    required this.shadows,
    required this.devicePixelRatio,
    required this.reduced,
    super.child,
  });

  final Rect anchor;
  final Animation<double> animation;
  final ValueListenable<ui.Image?>? sourceImage;
  final prism.LiquidGlassStyle fromStyle;
  final prism.LiquidGlassStyle toStyle;
  final double menuShine;
  final List<BoxShadow> shadows;
  final double devicePixelRatio;
  final bool reduced;

  @override
  _RenderLiveGlassPopupMorph createRenderObject(BuildContext context) {
    return _RenderLiveGlassPopupMorph(
      anchor,
      animation,
      sourceImage,
      fromStyle,
      toStyle,
      menuShine,
      shadows,
      devicePixelRatio,
      reduced,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderLiveGlassPopupMorph renderObject,
  ) {
    renderObject
      ..anchor = anchor
      ..animation = animation
      ..sourceImage = sourceImage
      ..fromStyle = fromStyle
      ..toStyle = toStyle
      ..menuShine = menuShine
      ..shadows = shadows
      ..devicePixelRatio = devicePixelRatio
      ..reduced = reduced;
  }
}

typedef _MorphOpening = ({
  Rect platter,
  double radius,
  Rect? droplet,
  double progress,
});

class _RenderLiveGlassPopupMorph extends RenderProxyBox {
  _RenderLiveGlassPopupMorph(
    this._anchor,
    this._animation,
    this._sourceImage,
    this._fromStyle,
    this._toStyle,
    this._menuShine,
    this._shadows,
    this._devicePixelRatio,
    this._reduced,
  );

  // Exact physics & timing constants from `prism_ui/lib/popup.dart` so video
  // and audio speed menus share identical iOS 27 spring & droplet dynamics.
  static const double _cardRadius = MoyueAnchoredPopupMenuRoute._menuCardRadius;
  static const double _openSeconds = 0.45;
  static const double _dismissSeconds = 0.50;
  static const double _dismissScale = 0.8;
  static const double _dropletBlend = 28.0;
  static const double _dropletContentOut = 0.1;
  static const double _dropletGlyphIn = 0.47;
  static const Cubic _dropletGlyphCurve = Cubic(0.25, 0.1, 0.25, 1);
  static const Interval _dropletAbsorbed = Interval(
    0.6,
    0.9,
    curve: Curves.easeInOut,
  );
  static final SpringSimulation _dropletSpring = SpringSimulation(
    prism.dropletSpring,
    0,
    1,
    0,
  );
  static final SpringSimulation _openSpring = SpringSimulation(
    SpringDescription.withDampingRatio(mass: 1, stiffness: 400, ratio: 0.754),
    0,
    1,
    0,
  );
  static final SpringSimulation _cornersSpring = SpringSimulation(
    SpringDescription.withDampingRatio(mass: 1, stiffness: 324, ratio: 0.75),
    1,
    0,
    0,
  );
  static const double _cornersDelay = 0.07;
  static const double _cornersReachPerWidth = 0.48;
  static const double _openContentBlur = 4.0;
  static const double _openBlurBump = 1.9;
  static const double _maxContentBlur = 8.0;
  static const double _unseenBlur = 0.1;
  static const double _platterInControl = 0.41;
  static const double _dropletShare = 0.25;
  static const double _rimDepth = 8.0;
  static const double _glyphUnderAt = 0.25;

  late final _glassPainter = MoyueLiveGlassSurfacePainter(markNeedsPaint);
  final _contentClipLayer = LayerHandle<ClipPathLayer>();

  Rect _anchor;
  set anchor(Rect value) {
    if (value == _anchor) return;
    _anchor = value;
    markNeedsPaint();
  }

  Animation<double> _animation;
  set animation(Animation<double> value) {
    if (value == _animation) return;
    if (attached) {
      _animation
        ..removeListener(markNeedsPaint)
        ..removeStatusListener(_handleStatusChanged);
      value
        ..addListener(markNeedsPaint)
        ..addStatusListener(_handleStatusChanged);
    }
    _animation = value;
    markNeedsPaint();
  }

  ValueListenable<ui.Image?>? _sourceImage;
  set sourceImage(ValueListenable<ui.Image?>? value) {
    if (value == _sourceImage) return;
    if (attached) {
      _sourceImage?.removeListener(markNeedsPaint);
      value?.addListener(markNeedsPaint);
    }
    _sourceImage = value;
    markNeedsPaint();
  }

  prism.LiquidGlassStyle _fromStyle;
  set fromStyle(prism.LiquidGlassStyle value) {
    if (value == _fromStyle) return;
    _fromStyle = value;
    markNeedsPaint();
  }

  prism.LiquidGlassStyle _toStyle;
  set toStyle(prism.LiquidGlassStyle value) {
    if (value == _toStyle) return;
    _toStyle = value;
    markNeedsPaint();
  }

  double _menuShine;
  set menuShine(double value) {
    if (value == _menuShine) return;
    _menuShine = value;
    markNeedsPaint();
  }

  List<BoxShadow> _shadows;
  set shadows(List<BoxShadow> value) {
    if (listEquals(value, _shadows)) return;
    _shadows = value;
    markNeedsPaint();
  }

  double _devicePixelRatio;
  set devicePixelRatio(double value) {
    if (value == _devicePixelRatio) return;
    _devicePixelRatio = value;
    markNeedsPaint();
  }

  bool _reduced;
  set reduced(bool value) {
    if (value == _reduced) return;
    _reduced = value;
    markNeedsPaint();
  }

  double? _closingTime;
  double _closingFrom = 1.0;

  void _handleStatusChanged(AnimationStatus status) {
    if (status != AnimationStatus.reverse) return;
    _closingFrom = _animation.value;
    _closingTime = _animation.value >= 1.0
        ? null
        : _animation.value * _openSeconds;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _animation
      ..addListener(markNeedsPaint)
      ..addStatusListener(_handleStatusChanged);
    _sourceImage?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _animation
      ..removeListener(markNeedsPaint)
      ..removeStatusListener(_handleStatusChanged);
    _sourceImage?.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void dispose() {
    _glassPainter.dispose();
    _contentClipLayer.layer = null;
    super.dispose();
  }

  @override
  bool get alwaysNeedsCompositing => child != null;

  Rect get _localAnchor =>
      _anchor.shift(-(parentData! as BoxParentData).offset);

  Size _beyondRound(Rect rect) => Size(
    math.max(0.0, rect.width - rect.height),
    math.max(0.0, rect.height - rect.width),
  );

  _MorphOpening _openingOf(double time, Rect card) {
    final anchor = _localAnchor;
    final progress = _openSpring.x(time);
    final scale = ui.lerpDouble(
      _platterInControl * anchor.shortestSide / math.max(card.width, 1.0),
      1.0,
      progress,
    )!;
    final height = ui.lerpDouble(card.width, card.height, progress)!;
    final toCard = card.center.dy - anchor.center.dy;
    final distance = toCard.abs();
    final dip = _sourceImage == null
        ? 0.0
        : toCard.sign *
              (math.min(1.0, distance / 30.0) * 23.0 + 0.124 * distance) *
              prism.riseAndFall(time, 0.098, 3.3);
    final beyond = _beyondRound(anchor) * (1.0 - progress).clamp(0.0, 1.0);
    final platter = Rect.fromCenter(
      center:
          Offset.lerp(anchor.center, card.center, progress)! + Offset(0, dip),
      width: math.max(0.0, card.width * scale + beyond.width),
      height: math.max(0.0, height * scale + beyond.height),
    );
    final corners =
        _cardRadius +
        card.width *
            _cornersReachPerWidth *
            _cornersSpring.x(math.max(0.0, time - _cornersDelay));
    Rect? droplet;
    if (_sourceImage != null) {
      final extent = anchor.size * ui.lerpDouble(1.0, _dropletShare, progress)!;
      final inner = card.deflate(
        anchor.longestSide * _dropletShare / 2 + _dropletBlend + _rimDepth,
      );
      final sunk = Offset.lerp(anchor.center, card.center, _dropletShare)!;
      final target = inner.isEmpty
          ? card.center
          : Offset(
              sunk.dx.clamp(inner.left, inner.right),
              sunk.dy.clamp(inner.top, inner.bottom),
            );
      droplet = Rect.fromCenter(
        center: Offset.lerp(anchor.center, target, progress)!,
        width: extent.width,
        height: extent.height,
      );
    }
    return (
      platter: platter,
      radius: math.max(0.0, math.min(height / 2, corners) * scale),
      droplet: droplet,
      progress: progress,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null || size.isEmpty) {
      _glassPainter.clear();
      _contentClipLayer.layer = null;
      return;
    }

    if (_reduced) {
      if (_animation.value <= 0.0) {
        _glassPainter.clear();
        _contentClipLayer.layer = null;
        return;
      }
      _paintSettled(context, offset, child);
      return;
    }

    if (_animation.status != AnimationStatus.reverse) {
      if (_animation.value >= 1.0) {
        _paintSettled(context, offset, child);
      } else {
        _paintOpening(context, offset, child, _animation.value * _openSeconds);
      }
      return;
    }

    final from = _closingFrom;
    final dismissal = from <= 0
        ? 1.0
        : (1.0 - _animation.value / from).clamp(0.0, 1.0);
    if (_sourceImage?.value != null) {
      _paintReturn(
        context,
        offset,
        child,
        _closingTime,
        dismissal * _dismissSeconds,
      );
      return;
    }

    // Fallback dismiss when no source snapshot exists: shrink smoothly while
    // keeping live glass directly on the root layer via uFade.
    final shrink = Curves.easeOut.transform(dismissal);
    final fade = (1.0 - shrink).clamp(0.0, 1.0);
    if (fade <= 0.001) {
      _glassPainter.clear();
      _contentClipLayer.layer = null;
      return;
    }
    final scale = ui.lerpDouble(1.0, _dismissScale, shrink)!;
    final anchorCenter = _localAnchor.center;
    final origin = Offset(
      anchorCenter.dx.clamp(0.0, size.width),
      anchorCenter.dy.clamp(0.0, size.height),
    );
    final transform = Matrix4.translationValues(origin.dx, origin.dy, 0)
      ..scaleByDouble(scale, scale, 1, 1)
      ..translateByDouble(-origin.dx, -origin.dy, 0, 1);
    final localRect = MatrixUtils.transformRect(transform, Offset.zero & size);
    _glassPainter.paintRSuperellipse(
      context,
      offset,
      needsCompositing: needsCompositing,
      localRect: localRect,
      globalTransform: getTransformTo(null),
      devicePixelRatio: _devicePixelRatio,
      corners: BorderRadius.circular(_cardRadius * scale),
      style: _toStyle,
      menuShine: _menuShine,
      shadows: _shadows,
      fade: fade,
    );
    _contentClipLayer.layer = null;
    _paintContent(context, offset, child, fade, 0.0, transform);
  }

  void _paintSettled(PaintingContext context, Offset offset, RenderBox child) {
    _contentClipLayer.layer = null;
    _glassPainter.paintRSuperellipse(
      context,
      offset,
      needsCompositing: needsCompositing,
      localRect: Offset.zero & size,
      globalTransform: getTransformTo(null),
      devicePixelRatio: _devicePixelRatio,
      corners: BorderRadius.circular(_cardRadius),
      style: _toStyle,
      menuShine: _menuShine,
      shadows: _shadows,
    );
    context.paintChild(child, offset);
  }

  void _paintOpening(
    PaintingContext context,
    Offset offset,
    RenderBox child,
    double time,
  ) {
    final bounds = Offset.zero & size;
    final (:platter, :radius, :droplet, :progress) = _openingOf(time, bounds);
    final image = _sourceImage?.value;
    final settled = progress.clamp(0.0, 1.0);
    final clip = prism.AppShape.all(radius).getOuterPath(platter);
    final depth = droplet == null
        ? _rimDepth
        : prism.gooPairDepth(platter, radius, droplet, _dropletBlend);
    final merged = depth >= 0;
    final outline = merged
        ? clip
        : prism.gooPairOutline(platter, radius, droplet!, _dropletBlend);
    final shine = merged
        ? _menuShine * settled * math.min(1.0, depth / _rimDepth)
        : 0.0;
    final style = prism.LiquidGlassStyle.lerp(_fromStyle, _toStyle, settled);

    // 1. Live glass platter directly on root layer (never inside OpacityLayer).
    _glassPainter.paintPath(
      context,
      offset,
      needsCompositing: needsCompositing,
      clipPath: outline,
      localBounds: merged ? platter : outline.getBounds(),
      shadowRect: platter,
      shadowRadius: radius,
      globalTransform: getTransformTo(null),
      devicePixelRatio: _devicePixelRatio,
      corners: BorderRadius.circular(radius),
      style: style,
      menuShine: shine,
      shadows: _scaledShadows(settled),
      fade: 1.0,
    );

    // 2. Source button glyph fading/blurring out inside the shrinking droplet.
    if (image != null && droplet != null) {
      final under = math.min(1.0, settled / _glyphUnderAt);
      _paintSource(
        context.canvas,
        image,
        droplet.shift(offset),
        1.0 - under,
        blur: _openContentBlur * under,
      );
    }

    // 3. Menu text rows blurring/fading in inside the clipped platter.
    if (settled > 0) {
      final contentTransform = _contentTransform(
        platter,
        platter.width / math.max(size.width, 1.0),
      );
      final contentBlur = math.sqrt(
        math.pow(_openContentBlur * (1.0 - settled), 2) +
            math.pow(_openBlurBump * prism.riseAndFall(time, 0.069, 2.1), 2),
      );
      _contentClipLayer.layer = context.pushClipPath(
        needsCompositing,
        offset,
        bounds,
        clip,
        (context, offset) => _paintContent(
          context,
          offset,
          child,
          settled,
          contentBlur,
          contentTransform,
        ),
        oldLayer: _contentClipLayer.layer,
      );
    } else {
      _contentClipLayer.layer = null;
    }
  }

  void _paintReturn(
    PaintingContext context,
    Offset offset,
    RenderBox child,
    double? startTime,
    double time,
  ) {
    final image = _sourceImage!.value!;
    final anchor = _localAnchor;
    final bounds = Offset.zero & size;
    final opening = startTime == null ? null : _openingOf(startTime, bounds);
    final from = opening?.platter ?? bounds;
    final fromRadius = opening?.radius ?? _cardRadius;
    final fromDroplet =
        opening?.droplet ??
        Rect.fromCenter(
          center: Offset.lerp(anchor.center, from.center, _dropletShare)!,
          width: anchor.width * _dropletShare,
          height: anchor.height * _dropletShare,
        );

    final ringing =
        1.0 - Curves.easeIn.transform(((time - 0.4) / 0.1).clamp(0.0, 1.0));
    final progress = 1.0 + (_dropletSpring.x(time) - 1.0) * ringing;
    final toCard = from.center.dy - anchor.center.dy;
    final away = toCard.sign;
    final dip =
        math.min(0.21 * toCard.abs(), 22.0) *
        prism.riseAndFall(time, 0.072, 2.4);
    final lift =
        math.min(0.25 * toCard.abs(), 19.0) *
        prism.riseAndFall(time, 0.176, 4.9);
    final scale = ui.lerpDouble(
      1.0,
      _platterInControl *
          anchor.shortestSide /
          math.max(math.max(from.width, from.height), 1.0),
      progress,
    )!;
    final beyond = _beyondRound(anchor) * progress.clamp(0.0, 1.0);
    final platter = Rect.fromCenter(
      center:
          Offset.lerp(from.center, anchor.center, progress)! +
          Offset(0, away * dip * ringing),
      width: math.max(0.0, from.width * scale + beyond.width),
      height: math.max(
        0.0,
        ui.lerpDouble(from.height, from.width, progress)! * scale +
            beyond.height,
      ),
    );
    final platterRadius = math.max(
      0.0,
      ui.lerpDouble(fromRadius, from.width / 2, progress)! * scale,
    );
    final droplet = Rect.fromCenter(
      center:
          Offset.lerp(fromDroplet.center, anchor.center, progress)! -
          Offset(0, away * lift * ringing),
      width: ui.lerpDouble(fromDroplet.width, anchor.width, progress)!,
      height: ui.lerpDouble(fromDroplet.height, anchor.height, progress)!,
    );
    final absorbed = _dropletAbsorbed.transform(
      (time / _dismissSeconds).clamp(0.0, 1.0),
    );
    final blend =
        _dropletBlend * math.min(1.0, time / 0.05) * (1.0 - absorbed);
    final outline = prism.gooPairOutline(platter, platterRadius, droplet, blend);
    final remaining = (1.0 - progress).clamp(0.0, 1.0);
    final reveal =
        (opening?.progress.clamp(0.0, 1.0) ?? 1.0) *
        (1.0 -
            Curves.easeOut.transform(
              (time / _dropletContentOut).clamp(0.0, 1.0),
            ));
    final style = prism.LiquidGlassStyle.lerp(
      _fromStyle,
      _toStyle,
      remaining,
    ).copyWith(
      blur: ui.lerpDouble(_toStyle.blur, _fromStyle.blur, absorbed),
    );

    // 1. Live glass droplet + shrinking platter directly on root layer.
    _glassPainter.paintPath(
      context,
      offset,
      needsCompositing: needsCompositing,
      clipPath: outline,
      localBounds: outline.getBounds(),
      shadowRect: platter,
      shadowRadius: platterRadius,
      globalTransform: getTransformTo(null),
      devicePixelRatio: _devicePixelRatio,
      corners: BorderRadius.circular(
        math.max(platterRadius, droplet.shortestSide / 2),
      ),
      style: style,
      menuShine: _menuShine * remaining,
      shadows: _scaledShadows(remaining),
      fade: 1.0,
    );

    // 2. Source button glyph returning into its resting button rect.
    _paintSource(
      context.canvas,
      image,
      droplet.shift(offset),
      ui.lerpDouble(
        0.2,
        1.0,
        _dropletGlyphCurve.transform((time / _dropletGlyphIn).clamp(0.0, 1.0)),
      )!,
    );

    // 3. Menu text rows quickly blurring/fading out inside the shrinking platter.
    if (reveal > 0) {
      final contentTransform = _contentTransform(
        platter,
        math.min(
          platter.width / math.max(bounds.width, 1.0),
          platter.height / math.max(bounds.height, 1.0),
        ),
      );
      _contentClipLayer.layer = null;
      _paintContent(
        context,
        offset,
        child,
        reveal,
        _maxContentBlur * (1.0 - reveal),
        contentTransform,
      );
    } else {
      _contentClipLayer.layer = null;
    }
  }

  List<BoxShadow> _scaledShadows(double strength) {
    if (strength <= 0.01 || _shadows.isEmpty) return const [];
    if (strength >= 0.99) return _shadows;
    return [
      for (final s in _shadows)
        s.copyWith(color: s.color.withValues(alpha: s.color.a * strength)),
    ];
  }

  void _paintSource(
    Canvas canvas,
    ui.Image image,
    Rect rect,
    double opacity, {
    double blur = 0,
  }) {
    if (Color.getAlphaFromOpacity(opacity) == 0 || rect.isEmpty) return;
    canvas.drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      rect,
      Paint()
        ..color = Color.fromRGBO(0, 0, 0, opacity)
        ..filterQuality = FilterQuality.medium
        ..imageFilter = blur > 0
            ? ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur)
            : null,
    );
  }

  void _paintContent(
    PaintingContext context,
    Offset offset,
    RenderBox child,
    double reveal,
    double blur,
    Matrix4 transform,
  ) {
    void paintChild(PaintingContext context, Offset offset) =>
        context.pushTransform(
          needsCompositing,
          offset,
          transform,
          (context, offset) => context.paintChild(child, offset),
        );
    void paintBlurred(PaintingContext context, Offset offset) {
      if (blur < _unseenBlur) {
        paintChild(context, offset);
        return;
      }
      context.pushLayer(
        ImageFilterLayer(
          imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        ),
        paintChild,
        offset,
      );
    }

    final alpha = Color.getAlphaFromOpacity(reveal);
    if (alpha >= 255) {
      paintBlurred(context, offset);
      return;
    }
    context.pushOpacity(offset, alpha, paintBlurred);
  }

  Matrix4 _contentTransform(Rect rect, double scale) {
    final source = Offset.zero & size;
    return Matrix4.translationValues(rect.center.dx, rect.center.dy, 0)
      ..scaleByDouble(scale, scale, 1, 1)
      ..translateByDouble(-source.center.dx, -source.center.dy, 0, 1);
  }
}

class _LiveGlassMenuLayoutDelegate extends SingleChildLayoutDelegate {
  const _LiveGlassMenuLayoutDelegate({
    required this.anchor,
    required this.safeInsets,
    required this.placement,
  });

  static const double _screenMargin = 16.0;
  static const double _anchorOverlap = 8.0;

  final Rect anchor;
  final EdgeInsets safeInsets;
  final prism.PopupPlacement placement;

  EdgeInsets get _insets => safeInsets + const EdgeInsets.all(_screenMargin);

  @override
  Size getSize(BoxConstraints constraints) => constraints.biggest;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final insets = _insets;
    return BoxConstraints.loose(
      Size(
        math.max(0.0, constraints.maxWidth - insets.horizontal),
        math.max(0.0, constraints.maxHeight - insets.vertical),
      ),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final insets = _insets;
    final maxX = size.width - insets.right - childSize.width;
    final maxY = size.height - insets.bottom - childSize.height;
    final (x, y) = switch (placement) {
      prism.PopupPlacement.overAnchorEnd => (
        anchor.right - childSize.width,
        anchor.top - _anchorOverlap,
      ),
      prism.PopupPlacement.overAnchorStart => (
        anchor.left,
        anchor.top - _anchorOverlap,
      ),
      prism.PopupPlacement.belowPoint => (
        anchor.left,
        anchor.bottom > maxY && anchor.top - childSize.height >= insets.top
            ? anchor.top - childSize.height
            : anchor.bottom,
      ),
    };
    final minY = placement == prism.PopupPlacement.belowPoint
        ? insets.top
        : math.max(safeInsets.top, math.min(insets.top, y));
    return Offset(
      x.clamp(insets.left, math.max(insets.left, maxX)),
      y.clamp(minY, math.max(minY, maxY)),
    );
  }

  @override
  bool shouldRelayout(_LiveGlassMenuLayoutDelegate oldDelegate) {
    return oldDelegate.anchor != anchor ||
        oldDelegate.safeInsets != safeInsets ||
        oldDelegate.placement != placement;
  }
}
