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
      alpha: ui.lerpDouble(0.14, 0.36, normalized)!,
    ),
    hairline: 0.16,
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
      alpha: ui.lerpDouble(0.32, 0.58, normalized)!,
    ),
    blur: 10.5,
    saturation: 1.85,
    brightness: 1.35,
    rim: 0.22,
    rimWidth: 1.2,
    rimTail: 0.17,
    rimFocus: 1.0,
    rimAdded: 0.38,
    hairline: 0.20,
    hairlineSide: 0.55,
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
      ..fade = fade;
  }
}

typedef _ShaderCacheKey = (
  Size,
  BorderRadius,
  prism.LiquidGlassStyle,
  prism.LiquidGlassGlow,
  double,
  double,
);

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
  );

  final _clipLayer = LayerHandle<ClipRSuperellipseLayer>();
  final _backdropLayer = LayerHandle<BackdropFilterLayer>();
  final _childOpacityLayer = LayerHandle<OpacityLayer>();

  ui.FragmentShader? _shader;
  ui.ImageFilter? _cachedFilter;
  _ShaderCacheKey? _cachedKey;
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

  void _clearLayers() {
    _clipLayer.layer = null;
    _backdropLayer.layer = null;
    _childOpacityLayer.layer = null;
  }

  @override
  void dispose() {
    _LiveGlassProgram.forget(markNeedsPaint);
    _clearLayers();
    _shader?.dispose();
    _shader = null;
    _cachedFilter = null;
    _cachedKey = null;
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

  ui.ImageFilter _resolveShaderFilter(
    ui.FragmentProgram program,
    BorderRadius corners,
    prism.LiquidGlassGlow glow,
    double clampedFade,
  ) {
    final key = (size, corners, _style, glow, _menuShine, clampedFade);
    if (_cachedFilter != null && _cachedKey == key) {
      return _cachedFilter!;
    }
    final shader = _shader ??= program.fragmentShader();
    final tint = _style.tint;
    final hairlineSide = _style.hairlineSide ?? _style.hairline;
    // Indices 0..1 are uSize, automatically populated by Impeller.
    shader
      // uShape (2..5)
      ..setFloat(2, size.width)
      ..setFloat(3, size.height)
      ..setFloat(4, _style.bevel)
      ..setFloat(5, _style.blur)
      // uCorners (6..9): topLeft, topRight, bottomRight, bottomLeft
      ..setFloat(6, corners.topLeft.x)
      ..setFloat(7, corners.topRight.x)
      ..setFloat(8, corners.bottomRight.x)
      ..setFloat(9, corners.bottomLeft.x)
      // uOptics (10..12)
      ..setFloat(10, _style.refraction)
      ..setFloat(11, _style.saturation)
      ..setFloat(12, _style.brightness)
      // uTint (13..16)
      ..setFloat(13, tint.r)
      ..setFloat(14, tint.g)
      ..setFloat(15, tint.b)
      ..setFloat(16, tint.a)
      // uLight (17..19)
      ..setFloat(17, _style.rim)
      ..setFloat(18, _style.rimWidth)
      ..setFloat(19, _style.endShade)
      // uRim (20..23)
      ..setFloat(20, _style.rimTail)
      ..setFloat(21, _style.rimFocus)
      ..setFloat(22, _style.rimAdded)
      ..setFloat(23, hairlineSide)
      // uEdge (24..26)
      ..setFloat(24, _style.hairline)
      ..setFloat(25, _style.dispersion)
      ..setFloat(26, _style.rimBlur)
      // uGlow (27..30)
      ..setFloat(27, glow.center.dx)
      ..setFloat(28, glow.center.dy)
      ..setFloat(29, glow.strength)
      ..setFloat(30, glow.reach)
      // uFadeShine (31..34)
      ..setFloat(31, clampedFade)
      ..setFloat(32, _menuShine)
      ..setFloat(33, glow.wash)
      ..setFloat(34, 0.0);

    _cachedKey = key;
    return _cachedFilter = ui.ImageFilter.shader(
      shader,
      filterQuality: FilterQuality.low,
    );
  }

  void _paintOuterShadows(
    Canvas canvas,
    Rect rect,
    RSuperellipse outline,
    double clampedFade,
  ) {
    final reach = _shadows.fold(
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
    for (final shadow in _shadows) {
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

  void _paintFallbackSurface(
    Canvas canvas,
    Rect rect,
    RSuperellipse outline,
    double clampedFade,
  ) {
    final tint = _style.tint;
    final fill = Paint()
      ..color = tint.withValues(alpha: tint.a * clampedFade);
    final rimAlpha = (_style.rim + _menuShine).clamp(0.0, 1.0) * clampedFade;
    final rimStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _style.rimWidth
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white.withValues(alpha: rimAlpha),
          Colors.white.withValues(alpha: rimAlpha * 0.08),
          Colors.white.withValues(alpha: rimAlpha * 0.65),
        ],
      ).createShader(rect);
    final hairlineSide = _style.hairlineSide ?? _style.hairline;
    final hairlinePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _hairlineWidth
      ..color = Colors.black.withValues(
        alpha: (_style.hairline + hairlineSide) / 2 * 0.3 * clampedFade,
      );
    canvas
      ..drawRSuperellipse(outline, fill)
      ..drawRSuperellipse(outline.deflate(_style.rimWidth / 2), rimStroke)
      ..drawRSuperellipse(outline.deflate(_hairlineWidth / 2), hairlinePaint);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final clampedFade = _fade.clamp(0.0, 1.0);
    if (clampedFade <= 0.001 || size.isEmpty) {
      _clearLayers();
      return;
    }

    final rect = offset & size;
    final corners = _resolvedCorners();
    final localOutline = corners.toRSuperellipse(Offset.zero & size);
    final shiftedOutline = localOutline.shift(offset);

    if (_shadows.isNotEmpty) {
      _paintOuterShadows(context.canvas, rect, shiftedOutline, clampedFade);
    }

    final program = _LiveGlassProgram.request(markNeedsPaint);
    final useShader = program != null && ui.ImageFilter.isShaderFilterSupported;
    final glow = _resolvedGlow();
    final ui.ImageFilter filter;
    if (useShader) {
      filter = _resolveShaderFilter(program, corners, glow, clampedFade);
    } else {
      final sigma = _style.blur > 0
          ? _style.blur.clamp(1.5, 12.0) * clampedFade
          : (_style.rimBlur > 0 ? _style.rimBlur * clampedFade : 2.5 * clampedFade);
      filter = ui.ImageFilter.blur(
        sigmaX: sigma,
        sigmaY: sigma,
        tileMode: TileMode.clamp,
      );
    }

    final backdrop = _backdropLayer.layer ??= BackdropFilterLayer();
    backdrop
      ..filter = filter
      ..blendMode = BlendMode.srcOver;

    _clipLayer.layer = context.pushClipRSuperellipse(
      needsCompositing,
      offset,
      Offset.zero & size,
      localOutline,
      (context, offset) {
        context.pushLayer(
          backdrop,
          (context, offset) {
            if (!useShader) {
              _paintFallbackSurface(
                context.canvas,
                offset & size,
                localOutline.shift(offset),
                clampedFade,
              );
            }
            if (child != null) {
              final alpha = ui.Color.getAlphaFromOpacity(clampedFade);
              if (alpha >= 255) {
                _childOpacityLayer.layer = null;
                super.paint(context, offset);
              } else if (alpha > 0) {
                final opacity = _childOpacityLayer.layer ??= OpacityLayer();
                opacity
                  ..alpha = alpha
                  ..offset = offset;
                context.pushLayer(opacity, super.paint, Offset.zero);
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
      oldLayer: _clipLayer.layer,
    );
  }
}
