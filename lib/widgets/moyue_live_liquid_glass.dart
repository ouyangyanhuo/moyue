import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

const _liveGlassShaderAsset = 'assets/shaders/live_liquid_glass.frag';
const _glowInDuration = Duration(milliseconds: 120);
const _glowOutDuration = Duration(milliseconds: 360);
const double _glowSpread = 3.0;
const double _hairlineWidth = 0.67;

/// Unified dark-neutral [prism.ColorScheme] for glass overlaid on video frames.
///
/// Over moving video frames, clear neutral glass with crisp white foreground
/// keeps consistent legibility across both light and dark app themes.
prism.ColorScheme moyueVideoPrismScheme(BuildContext context) {
  return prism.ColorScheme.fromSeed(
    seedColor: Theme.of(context).colorScheme.primary,
    brightness: Brightness.dark,
  );
}

/// Shared refractive Liquid Glass style for video orbs, title pills, bottom
/// scrubber dock, poster controls, and floating PiP buttons.
prism.LiquidGlassStyle moyueVideoGlassStyle(BuildContext context) {
  final opacity = DisplayPreferencesScope.glassOpacityOf(context);
  final normalized = (opacity / MoyueDisplayPreferences.maxGlassOpacity).clamp(
    0.0,
    1.0,
  );
  final scheme = moyueVideoPrismScheme(context);
  return prism.LiquidGlassStyle.regular(scheme).copyWith(
    tint: const Color(0xFF1A1A1A).withValues(
      alpha: ui.lerpDouble(0.16, 0.38, normalized)!,
    ),
    blur: 3.0,
    refraction: 24.0,
    bevel: 14.0,
    saturation: 1.35,
    brightness: 1.06,
    rim: 0.42,
    rimWidth: 1.3,
    rimTail: 0.22,
    rimFocus: 0.75,
    rimAdded: 0.55,
    hairline: 0.14,
    hairlineSide: 0.35,
    contrast: 0,
  );
}

/// Shared refractive Liquid Glass style for floating video popup menus (e.g.
/// playback speed), matching `prism.LiquidGlassStyle.menu` optics without
/// triggering `LiquidGlassHost` atlas recaptures.
prism.LiquidGlassStyle moyueVideoMenuGlassStyle(BuildContext context) {
  final opacity = DisplayPreferencesScope.glassOpacityOf(context);
  final normalized = (opacity / MoyueDisplayPreferences.maxGlassOpacity).clamp(
    0.0,
    1.0,
  );
  final scheme = moyueVideoPrismScheme(context);
  return prism.LiquidGlassStyle.menu(scheme).copyWith(
    tint: const Color(0xFF1A1A1A).withValues(
      alpha: ui.lerpDouble(0.34, 0.58, normalized)!,
    ),
    blur: 10.0,
    refraction: 28.0,
    bevel: 18.0,
    saturation: 1.35,
    brightness: 1.15,
    rim: 0.34,
    rimWidth: 1.3,
    rimTail: 0.20,
    rimFocus: 0.85,
    rimAdded: 0.50,
    hairline: 0.16,
    hairlineSide: 0.40,
    contrast: 0,
  );
}

/// Shared refractive raised-lens Liquid Glass style for video scrubber thumbs.
prism.LiquidGlassStyle moyueVideoLensGlassStyle(
  BuildContext context, {
  required double lift,
}) {
  return prism.LiquidGlassStyle.lens(moyueVideoPrismScheme(context)).scale(lift);
}

/// Shared video foreground color (pure white in glass mode, onSurface in Ink).
Color moyueVideoGlassForeground(BuildContext context, {required bool inkMode}) {
  if (inkMode) return Theme.of(context).colorScheme.onSurface;
  return Colors.white;
}

/// Subtle legibility shadow for white icons/text over bright video frames.
List<Shadow>? moyueVideoGlassShadows(
  BuildContext context, {
  required bool inkMode,
}) {
  if (inkMode) return null;
  return const [Shadow(color: Color(0x66000000), blurRadius: 4)];
}

/// Propagates an ancestor fade factor (`0.0 .. 1.0`) directly into descendant
/// [MoyueLiveLiquidGlass] surfaces so controls can fade in and out smoothly
/// without ever wrapping a [BackdropFilterLayer] in an offscreen [OpacityLayer].
class MoyueLiveGlassFadeScope extends InheritedWidget {
  const MoyueLiveGlassFadeScope({
    required this.fade,
    required super.child,
    super.key,
  });

  final double fade;

  static double of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<MoyueLiveGlassFadeScope>()
          ?.fade ??
      1.0;

  @override
  bool updateShouldNotify(MoyueLiveGlassFadeScope oldWidget) =>
      fade != oldWidget.fade;
}

/// Compositor-level real Liquid Glass widget for surfaces overlaid on live GPU
/// [TextureLayer]s (playing video, PiP, video scrubber lens, video popup menus).
///
/// Unlike [prism.LiquidGlassHost], which replays Dart [PictureLayer]s and thus
/// cannot capture native [TextureLayer] video frames, this widget drives
/// `assets/shaders/live_liquid_glass.frag` via Impeller's
/// [ui.ImageFilter.shader] inside a [BackdropFilterLayer] clipped to an
/// [RSuperellipse], producing the exact same bevel refraction, chromatic
/// dispersion, saturation lift, iOS 27 directional specular rim, outer dark
/// hairline, and touch-tracked press glow as `prism_ui` — directly over 60fps
/// video with zero `LiquidGlassHost` atlas captures.
///
/// On non-Impeller backends (Skia / Web / widget tests), it gracefully falls
/// back to a [ui.ImageFilter.blur] backdrop clipped to the same
/// [RSuperellipse] with matching tint, directional rim stroke, and hairline.
class MoyueLiveLiquidGlass extends StatelessWidget {
  const MoyueLiveLiquidGlass({
    required this.style,
    this.borderRadius,
    this.shadows = const [],
    this.pressed = false,
    this.glow,
    this.menuShine = 0.0,
    this.fade = 1.0,
    this.child,
    super.key,
  });

  final prism.LiquidGlassStyle style;
  final BorderRadius? borderRadius;
  final List<BoxShadow> shadows;
  final bool pressed;
  final prism.LiquidGlassGlow? glow;
  final double menuShine;
  final double fade;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final scrollPosition = Scrollable.maybeOf(context)?.position;
    final effectiveFade = (fade * MoyueLiveGlassFadeScope.of(context)).clamp(
      0.0,
      1.0,
    );
    if (glow != null) {
      return _LiveLiquidGlassBox(
        style: style,
        borderRadius: borderRadius,
        shadows: shadows,
        press: 0,
        fading: false,
        glow: glow,
        menuShine: menuShine,
        fade: effectiveFade,
        devicePixelRatio: dpr,
        scrollPosition: scrollPosition,
        child: child,
      );
    }
    final duration = MoyueMotion.duration(
      context,
      pressed ? _glowInDuration : _glowOutDuration,
    );
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: pressed ? 1.0 : 0.0),
      duration: duration,
      curve: Curves.easeOut,
      builder: (_, press, child) => _LiveLiquidGlassBox(
        style: style,
        borderRadius: borderRadius,
        shadows: shadows,
        press: press,
        fading: !pressed,
        glow: null,
        menuShine: menuShine,
        fade: effectiveFade,
        devicePixelRatio: dpr,
        scrollPosition: scrollPosition,
        child: child,
      ),
      child: child,
    );
  }
}

abstract final class _LiveGlassProgram {
  static ui.FragmentProgram? _program;
  static Future<void>? _loading;
  static bool _failed = false;
  static final _waiting = <VoidCallback>{};

  static ui.FragmentProgram? request(VoidCallback onLoaded) {
    if (_program != null ||
        _failed ||
        !ui.ImageFilter.isShaderFilterSupported) {
      return _program;
    }
    _waiting.add(onLoaded);
    _loading ??= ui.FragmentProgram.fromAsset(_liveGlassShaderAsset).then(
      (program) {
        _program = program;
        final waiting = _waiting.toList();
        _waiting.clear();
        for (final callback in waiting) {
          callback();
        }
      },
      onError: (Object error, StackTrace stack) {
        _failed = true;
        _waiting.clear();
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'moyue live liquid glass',
          ),
        );
      },
    );
    return null;
  }

  static void forget(VoidCallback onLoaded) => _waiting.remove(onLoaded);
}

class _LiveLiquidGlassBox extends SingleChildRenderObjectWidget {
  const _LiveLiquidGlassBox({
    required this.style,
    required this.borderRadius,
    required this.shadows,
    required this.press,
    required this.fading,
    required this.glow,
    required this.menuShine,
    required this.fade,
    required this.devicePixelRatio,
    required this.scrollPosition,
    super.child,
  });

  final prism.LiquidGlassStyle style;
  final BorderRadius? borderRadius;
  final List<BoxShadow> shadows;
  final double press;
  final bool fading;
  final prism.LiquidGlassGlow? glow;
  final double menuShine;
  final double fade;
  final double devicePixelRatio;
  final ScrollPosition? scrollPosition;

  @override
  _RenderLiveLiquidGlass createRenderObject(BuildContext context) {
    return _RenderLiveLiquidGlass(
      style,
      borderRadius,
      shadows,
      press,
      fading,
      glow,
      menuShine,
      fade,
      devicePixelRatio,
      scrollPosition,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderLiveLiquidGlass renderObject,
  ) {
    renderObject
      ..style = style
      ..borderRadius = borderRadius
      ..shadows = shadows
      ..press = press
      ..fading = fading
      ..glow = glow
      ..menuShine = menuShine
      ..fade = fade
      ..devicePixelRatio = devicePixelRatio
      ..scrollPosition = scrollPosition;
  }
}

typedef _ShaderCacheKey = (
  Rect,
  Size,
  BorderRadius,
  prism.LiquidGlassStyle,
  prism.LiquidGlassGlow,
  double,
  double,
);

/// Reusable low-level painter that drives `live_liquid_glass.frag` inside a
/// [BackdropFilterLayer] clipped to either an [RSuperellipse] or an arbitrary
/// morphing [Path] (such as `prism.gooPairOutline` liquid droplet bridges).
///
/// Always paints on the caller's current layer (never wraps the backdrop in an
/// [OpacityLayer]), so live `TextureLayer` video frames refract continuously on
/// every animation frame.
class MoyueLiveGlassSurfacePainter {
  MoyueLiveGlassSurfacePainter(this._onShaderReady);

  final VoidCallback _onShaderReady;

  final _clipRSuperellipseLayer = LayerHandle<ClipRSuperellipseLayer>();
  final _clipPathLayer = LayerHandle<ClipPathLayer>();
  final _backdropLayer = LayerHandle<BackdropFilterLayer>();
  final _childOpacityLayer = LayerHandle<OpacityLayer>();

  ui.FragmentShader? _shader;
  ui.ImageFilter? _cachedFilter;
  _ShaderCacheKey? _cachedKey;

  void clear() {
    _clipRSuperellipseLayer.layer = null;
    _clipPathLayer.layer = null;
    _backdropLayer.layer = null;
    _childOpacityLayer.layer = null;
  }

  void dispose() {
    _LiveGlassProgram.forget(_onShaderReady);
    clear();
    _shader?.dispose();
    _shader = null;
    _cachedFilter = null;
    _cachedKey = null;
  }

  ui.ImageFilter _resolveShaderFilter(
    ui.FragmentProgram program,
    Rect rectPx,
    Size shapeSize,
    BorderRadius corners,
    prism.LiquidGlassStyle style,
    prism.LiquidGlassGlow glow,
    double menuShine,
    double clampedFade,
  ) {
    final key = (
      rectPx,
      shapeSize,
      corners,
      style,
      glow,
      menuShine,
      clampedFade,
    );
    if (_cachedFilter != null && _cachedKey == key) {
      return _cachedFilter!;
    }
    final shader = _shader ??= program.fragmentShader();
    final tint = style.tint;
    final hairlineSide = style.hairlineSide ?? style.hairline;
    // Indices 0..1 are uSize, automatically populated by Impeller.
    shader
      // uRectPx (2..5): global screen rect in physical pixels
      ..setFloat(2, rectPx.left)
      ..setFloat(3, rectPx.top)
      ..setFloat(4, rectPx.width)
      ..setFloat(5, rectPx.height)
      // uShape (6..9)
      ..setFloat(6, shapeSize.width)
      ..setFloat(7, shapeSize.height)
      ..setFloat(8, style.bevel)
      ..setFloat(9, style.blur)
      // uCorners (10..13): topLeft, topRight, bottomRight, bottomLeft
      ..setFloat(10, corners.topLeft.x)
      ..setFloat(11, corners.topRight.x)
      ..setFloat(12, corners.bottomRight.x)
      ..setFloat(13, corners.bottomLeft.x)
      // uOptics (14..16)
      ..setFloat(14, style.refraction)
      ..setFloat(15, style.saturation)
      ..setFloat(16, style.brightness)
      // uTint (17..20)
      ..setFloat(17, tint.r)
      ..setFloat(18, tint.g)
      ..setFloat(19, tint.b)
      ..setFloat(20, tint.a)
      // uLight (21..23)
      ..setFloat(21, style.rim)
      ..setFloat(22, style.rimWidth)
      ..setFloat(23, style.endShade)
      // uRim (24..27)
      ..setFloat(24, style.rimTail)
      ..setFloat(25, style.rimFocus)
      ..setFloat(26, style.rimAdded)
      ..setFloat(27, hairlineSide)
      // uEdge (28..30)
      ..setFloat(28, style.hairline)
      ..setFloat(29, style.dispersion)
      ..setFloat(30, style.rimBlur)
      // uGlow (31..34)
      ..setFloat(31, glow.center.dx)
      ..setFloat(32, glow.center.dy)
      ..setFloat(33, glow.strength)
      ..setFloat(34, glow.reach)
      // uFadeShine (35..38)
      ..setFloat(35, clampedFade)
      ..setFloat(36, menuShine)
      ..setFloat(37, glow.wash)
      ..setFloat(38, 0.0);

    _cachedKey = key;
    return _cachedFilter = ui.ImageFilter.shader(
      shader,
      filterQuality: FilterQuality.low,
    );
  }

  ui.ImageFilter _buildFilter({
    required bool useShader,
    required ui.FragmentProgram? program,
    required Matrix4 globalTransform,
    required Rect localRect,
    required double devicePixelRatio,
    required BorderRadius corners,
    required prism.LiquidGlassStyle style,
    required prism.LiquidGlassGlow glow,
    required double menuShine,
    required double clampedFade,
  }) {
    if (useShader && program != null) {
      final globalRect = MatrixUtils.transformRect(globalTransform, localRect);
      final rectPx = Rect.fromLTWH(
        globalRect.left * devicePixelRatio,
        globalRect.top * devicePixelRatio,
        globalRect.width * devicePixelRatio,
        globalRect.height * devicePixelRatio,
      );
      return _resolveShaderFilter(
        program,
        rectPx,
        localRect.size,
        corners,
        style,
        glow,
        menuShine,
        clampedFade,
      );
    }
    final sigma = style.blur > 0
        ? style.blur.clamp(1.5, 12.0) * clampedFade
        : (style.rimBlur > 0
              ? style.rimBlur * clampedFade
              : 2.5 * clampedFade);
    return ui.ImageFilter.blur(
      sigmaX: sigma,
      sigmaY: sigma,
      tileMode: TileMode.clamp,
    );
  }

  void _paintOuterRSuperellipseShadows(
    Canvas canvas,
    Rect rect,
    RSuperellipse outline,
    List<BoxShadow> shadows,
    double clampedFade,
  ) {
    final reach = shadows.fold(
      0.0,
      (acc, shadow) => math.max(
        acc,
        shadow.offset.distance + shadow.spreadRadius + shadow.blurRadius * 2,
      ),
    );
    canvas
      ..save()
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(rect.inflate(reach))
          ..addRSuperellipse(outline),
      );
    for (final shadow in shadows) {
      final paint = shadow.toPaint();
      if (clampedFade < 1.0) {
        paint.color = paint.color.withValues(alpha: paint.color.a * clampedFade);
      }
      canvas.drawRSuperellipse(
        outline.shift(shadow.offset).inflate(shadow.spreadRadius),
        paint,
      );
    }
    canvas.restore();
  }

  void _paintOuterPathShadows(
    Canvas canvas,
    Path shiftedPath,
    Rect shadowRect,
    double shadowRadius,
    List<BoxShadow> shadows,
    double clampedFade,
  ) {
    final reach = shadows.fold(
      0.0,
      (acc, shadow) => math.max(
        acc,
        shadow.offset.distance + shadow.spreadRadius + shadow.blurRadius * 2,
      ),
    );
    canvas
      ..save()
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(shiftedPath.getBounds().inflate(reach))
          ..addPath(shiftedPath, Offset.zero),
      );
    final corners = BorderRadius.circular(shadowRadius);
    for (final shadow in shadows) {
      final paint = shadow.toPaint();
      if (clampedFade < 1.0) {
        paint.color = paint.color.withValues(alpha: paint.color.a * clampedFade);
      }
      canvas.drawRSuperellipse(
        corners.toRSuperellipse(
          shadowRect.shift(shadow.offset).inflate(shadow.spreadRadius),
        ),
        paint,
      );
    }
    canvas.restore();
  }

  void _paintFallbackRSuperellipse(
    Canvas canvas,
    Rect rect,
    RSuperellipse outline,
    prism.LiquidGlassStyle style,
    double menuShine,
    double clampedFade,
  ) {
    final tint = style.tint;
    final fill = Paint()
      ..color = tint.withValues(alpha: tint.a * clampedFade);
    final rimAlpha = (style.rim + menuShine).clamp(0.0, 1.0) * clampedFade;
    final rimStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = style.rimWidth
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white.withValues(alpha: rimAlpha),
          Colors.white.withValues(alpha: rimAlpha * 0.08),
          Colors.white.withValues(alpha: rimAlpha * 0.65),
        ],
      ).createShader(rect);
    final hairlineSide = style.hairlineSide ?? style.hairline;
    final hairlinePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _hairlineWidth
      ..color = Colors.black.withValues(
        alpha: (style.hairline + hairlineSide) / 2 * 0.3 * clampedFade,
      );
    canvas
      ..drawRSuperellipse(outline, fill)
      ..drawRSuperellipse(outline.deflate(style.rimWidth / 2), rimStroke)
      ..drawRSuperellipse(outline.deflate(_hairlineWidth / 2), hairlinePaint);
  }

  void _paintFallbackPath(
    Canvas canvas,
    Rect rect,
    Path shiftedPath,
    prism.LiquidGlassStyle style,
    double menuShine,
    double clampedFade,
  ) {
    final tint = style.tint;
    final fill = Paint()
      ..color = tint.withValues(alpha: tint.a * clampedFade);
    final rimAlpha = (style.rim + menuShine).clamp(0.0, 1.0) * clampedFade;
    final rimStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = style.rimWidth * 2
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white.withValues(alpha: rimAlpha),
          Colors.white.withValues(alpha: rimAlpha * 0.08),
          Colors.white.withValues(alpha: rimAlpha * 0.65),
        ],
      ).createShader(rect);
    canvas
      ..drawPath(shiftedPath, fill)
      ..drawPath(shiftedPath, rimStroke);
  }

  /// Paints live Liquid Glass clipped to a rounded superellipse, optionally
  /// painting [paintChild] inside the clip (with child-only opacity when faded).
  void paintRSuperellipse(
    PaintingContext context,
    Offset offset, {
    required bool needsCompositing,
    required Rect localRect,
    required Matrix4 globalTransform,
    required double devicePixelRatio,
    required BorderRadius corners,
    required prism.LiquidGlassStyle style,
    prism.LiquidGlassGlow glow = prism.LiquidGlassGlow.none,
    double menuShine = 0.0,
    List<BoxShadow> shadows = const [],
    double fade = 1.0,
    PaintingContextCallback? paintChild,
  }) {
    final clampedFade = fade.clamp(0.0, 1.0);
    if (clampedFade <= 0.001 || localRect.isEmpty) {
      clear();
      return;
    }

    _clipPathLayer.layer = null;
    final localOutline = corners.toRSuperellipse(localRect);
    final shiftedOutline = localOutline.shift(offset);
    if (shadows.isNotEmpty) {
      _paintOuterRSuperellipseShadows(
        context.canvas,
        localRect.shift(offset),
        shiftedOutline,
        shadows,
        clampedFade,
      );
    }

    final program = _LiveGlassProgram.request(_onShaderReady);
    final useShader = program != null && ui.ImageFilter.isShaderFilterSupported;
    final filter = _buildFilter(
      useShader: useShader,
      program: program,
      globalTransform: globalTransform,
      localRect: localRect,
      devicePixelRatio: devicePixelRatio,
      corners: corners,
      style: style,
      glow: glow,
      menuShine: menuShine,
      clampedFade: clampedFade,
    );

    final backdrop = _backdropLayer.layer ??= BackdropFilterLayer();
    backdrop
      ..filter = filter
      ..blendMode = BlendMode.srcOver;

    _clipRSuperellipseLayer.layer = context.pushClipRSuperellipse(
      needsCompositing,
      offset,
      localRect,
      localOutline,
      (context, offset) {
        context.pushLayer(
          backdrop,
          (context, offset) {
            if (!useShader) {
              _paintFallbackRSuperellipse(
                context.canvas,
                localRect.shift(offset),
                localOutline.shift(offset),
                style,
                menuShine,
                clampedFade,
              );
            }
            if (paintChild != null) {
              final alpha = ui.Color.getAlphaFromOpacity(clampedFade);
              if (alpha >= 255) {
                _childOpacityLayer.layer = null;
                paintChild(context, offset);
              } else if (alpha > 0) {
                final opacity = _childOpacityLayer.layer ??= OpacityLayer();
                opacity
                  ..alpha = alpha
                  ..offset = offset;
                context.pushLayer(opacity, paintChild, Offset.zero);
              } else {
                _childOpacityLayer.layer = null;
              }
            } else {
              _childOpacityLayer.layer = null;
            }
          },
          offset,
        );
      },
      oldLayer: _clipRSuperellipseLayer.layer,
    );
  }

  /// Paints live Liquid Glass clipped to an arbitrary local [clipPath] (such as
  /// `prism.gooPairOutline` during droplet morphing) directly on the root layer.
  void paintPath(
    PaintingContext context,
    Offset offset, {
    required bool needsCompositing,
    required Path clipPath,
    required Rect localBounds,
    required Rect shadowRect,
    required double shadowRadius,
    required Matrix4 globalTransform,
    required double devicePixelRatio,
    required BorderRadius corners,
    required prism.LiquidGlassStyle style,
    prism.LiquidGlassGlow glow = prism.LiquidGlassGlow.none,
    double menuShine = 0.0,
    List<BoxShadow> shadows = const [],
    double fade = 1.0,
  }) {
    final clampedFade = fade.clamp(0.0, 1.0);
    if (clampedFade <= 0.001 || localBounds.isEmpty) {
      clear();
      return;
    }

    _clipRSuperellipseLayer.layer = null;
    _childOpacityLayer.layer = null;
    final shiftedPath = clipPath.shift(offset);
    if (shadows.isNotEmpty) {
      _paintOuterPathShadows(
        context.canvas,
        shiftedPath,
        shadowRect.shift(offset),
        shadowRadius,
        shadows,
        clampedFade,
      );
    }

    final program = _LiveGlassProgram.request(_onShaderReady);
    final useShader = program != null && ui.ImageFilter.isShaderFilterSupported;
    final filter = _buildFilter(
      useShader: useShader,
      program: program,
      globalTransform: globalTransform,
      localRect: localBounds,
      devicePixelRatio: devicePixelRatio,
      corners: corners,
      style: style,
      glow: glow,
      menuShine: menuShine,
      clampedFade: clampedFade,
    );

    final backdrop = _backdropLayer.layer ??= BackdropFilterLayer();
    backdrop
      ..filter = filter
      ..blendMode = BlendMode.srcOver;

    _clipPathLayer.layer = context.pushClipPath(
      needsCompositing,
      offset,
      localBounds,
      clipPath,
      (context, offset) {
        context.pushLayer(
          backdrop,
          (context, offset) {
            if (!useShader) {
              _paintFallbackPath(
                context.canvas,
                localBounds.shift(offset),
                clipPath.shift(offset),
                style,
                menuShine,
                clampedFade,
              );
            }
          },
          offset,
        );
      },
      oldLayer: _clipPathLayer.layer,
    );
  }
}

class _RenderLiveLiquidGlass extends RenderProxyBox {
  _RenderLiveLiquidGlass(
    this._style,
    this._borderRadius,
    this._shadows,
    this._press,
    this._fading,
    this._glow,
    this._menuShine,
    this._fade,
    this._devicePixelRatio,
    this._scrollPosition,
  );

  late final _painter = MoyueLiveGlassSurfacePainter(markNeedsPaint);
  Offset? _touch;

  prism.LiquidGlassStyle _style;
  set style(prism.LiquidGlassStyle value) {
    if (value == _style) return;
    _style = value;
    markNeedsPaint();
  }

  BorderRadius? _borderRadius;
  set borderRadius(BorderRadius? value) {
    if (value == _borderRadius) return;
    _borderRadius = value;
    markNeedsPaint();
  }

  List<BoxShadow> _shadows;
  set shadows(List<BoxShadow> value) {
    if (listEquals(value, _shadows)) return;
    _shadows = value;
    markNeedsPaint();
  }

  double _press;
  set press(double value) {
    if (value == _press) return;
    _press = value;
    if (value == 0) _touch = null;
    markNeedsPaint();
  }

  bool _fading;
  set fading(bool value) {
    if (value == _fading) return;
    _fading = value;
    markNeedsPaint();
  }

  prism.LiquidGlassGlow? _glow;
  set glow(prism.LiquidGlassGlow? value) {
    if (value == _glow) return;
    _glow = value;
    markNeedsPaint();
  }

  double _menuShine;
  set menuShine(double value) {
    if (value == _menuShine) return;
    _menuShine = value;
    markNeedsPaint();
  }

  double _fade;
  set fade(double value) {
    if (value == _fade) return;
    _fade = value;
    markNeedsPaint();
  }

  double _devicePixelRatio;
  set devicePixelRatio(double value) {
    if (value == _devicePixelRatio) return;
    _devicePixelRatio = value;
    markNeedsPaint();
  }

  ScrollPosition? _scrollPosition;
  set scrollPosition(ScrollPosition? value) {
    if (identical(value, _scrollPosition)) return;
    if (attached) _scrollPosition?.removeListener(markNeedsPaint);
    _scrollPosition = value;
    if (attached) _scrollPosition?.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _scrollPosition?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _scrollPosition?.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is PointerDownEvent || event is PointerMoveEvent) {
      _touch = event.localPosition;
      if (_press > 0) {
        markNeedsPaint();
      }
    } else if (_press == 0) {
      _touch = null;
    }
  }

  @override
  void dispose() {
    _painter.dispose();
    super.dispose();
  }

  BorderRadius _resolvedCorners() {
    final limit = Radius.circular(size.shortestSide / 2);
    final raw = _borderRadius ?? BorderRadius.circular(size.shortestSide / 2);
    return BorderRadius.only(
      topLeft: raw.topLeft.clamp(maximum: limit),
      topRight: raw.topRight.clamp(maximum: limit),
      bottomLeft: raw.bottomLeft.clamp(maximum: limit),
      bottomRight: raw.bottomRight.clamp(maximum: limit),
    );
  }

  prism.LiquidGlassGlow _resolvedGlow() {
    return _glow ??
        prism.LiquidGlassGlow(
          center: _touch ?? size.center(Offset.zero),
          reach:
              size.height /
              math.sqrt2 *
              (1 + (_fading ? _glowSpread * (1 - _press) : 0)),
          strength: _press * 0.16,
        );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    _painter.paintRSuperellipse(
      context,
      offset,
      needsCompositing: needsCompositing,
      localRect: Offset.zero & size,
      globalTransform: getTransformTo(null),
      devicePixelRatio: _devicePixelRatio,
      corners: _resolvedCorners(),
      style: _style,
      glow: _resolvedGlow(),
      menuShine: _menuShine,
      shadows: _shadows,
      fade: _fade,
      paintChild: child == null ? null : super.paint,
    );
  }
}
