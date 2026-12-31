import 'dart:async' show unawaited;
import 'dart:math' as math;
import 'dart:ui' as ui show Image;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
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
  static const Duration _liveOpenDuration = Duration(milliseconds: 220);
  static const Duration _liveReverseDuration = Duration(milliseconds: 180);

  @override
  Duration get transitionDuration {
    if (reduced) return Duration.zero;
    return liveGlassOverlay ? _liveOpenDuration : super.transitionDuration;
  }

  @override
  Duration get reverseTransitionDuration {
    if (reduced) return Duration.zero;
    return liveGlassOverlay
        ? _liveReverseDuration
        : super.reverseTransitionDuration;
  }

  prism.ThemeData _liveGlassTheme(BuildContext context) {
    final base = prism.Theme.of(context);
    final videoScheme = moyueVideoPrismScheme(context);
    return prism.ThemeData(
      colorScheme: videoScheme.copyWith(
        onSurface: Colors.white,
        onSurfaceVariant: Colors.white.withValues(alpha: 0.72),
        // Make PopupMenuCard's built-in solid fill and interior-bleeding shadow
        // transparent so MoyueLiveLiquidGlass owns the refracting surface and
        // outer-only even-odd shadow cleanly.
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
      final videoScheme = moyueVideoPrismScheme(context);
      return prism.Theme(
        data: _liveGlassTheme(context),
        child: prism.LiquidGlassScope(
          enabled: false,
          child: Builder(
            builder: (inner) => MoyueLiveLiquidGlass(
              style: moyueVideoMenuGlassStyle(inner),
              borderRadius: BorderRadius.circular(_menuCardRadius),
              menuShine: prism.LiquidGlassRim.menu(videoScheme).shine,
              shadows: prism.menuShadows(videoScheme),
              child: super.buildPage(inner, animation, secondaryAnimation),
            ),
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
      final scaleAlignment = placement == prism.PopupPlacement.overAnchorStart
          ? Alignment.topLeft
          : Alignment.topRight;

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
                child: AnimatedBuilder(
                  animation: animation,
                  builder: (_, menuChild) {
                    final raw = animation.value.clamp(0.0, 1.0);
                    final isReversing =
                        animation.status == AnimationStatus.reverse;
                    final t = reduced
                        ? (raw > 0 ? 1.0 : 0.0)
                        : (isReversing
                                ? Curves.easeInCubic.transform(raw)
                                : Curves.easeOutCubic.transform(raw))
                            .clamp(0.0, 1.0);
                    final scale = reduced ? 1.0 : (0.86 + 0.14 * t);
                    return Transform.scale(
                      alignment: scaleAlignment,
                      scale: scale,
                      child: MoyueLiveGlassFadeScope(
                        fade: t,
                        child: menuChild!,
                      ),
                    );
                  },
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
