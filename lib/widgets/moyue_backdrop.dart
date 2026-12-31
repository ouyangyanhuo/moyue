import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';

/// Asset path for each paper style's 512×512 seamless dual-tone texture.
String moyuePaperTextureAsset(MoyuePaperStyle style) => switch (style) {
  MoyuePaperStyle.daolin => 'assets/textures/paper_daolin.webp',
  MoyuePaperStyle.cotton => 'assets/textures/paper_cotton.webp',
  MoyuePaperStyle.xuan => 'assets/textures/paper_xuan.webp',
};

({
  Color lightTop,
  Color lightMid,
  Color lightBottom,
  Color darkTop,
  Color darkMid,
  Color darkBottom,
})
_paperPalette(MoyuePaperStyle style) => switch (style) {
  MoyuePaperStyle.daolin => (
    lightTop: const Color(0xFFF5F1E8),
    lightMid: const Color(0xFFF0ECE1),
    lightBottom: const Color(0xFFE9E4D8),
    darkTop: const Color(0xFF1E1D1A),
    darkMid: const Color(0xFF191815),
    darkBottom: const Color(0xFF141311),
  ),
  MoyuePaperStyle.cotton => (
    lightTop: const Color(0xFFF4EFE4),
    lightMid: const Color(0xFFEEE7D9),
    lightBottom: const Color(0xFFE6DEC9),
    darkTop: const Color(0xFF211E1A),
    darkMid: const Color(0xFF1B1915),
    darkBottom: const Color(0xFF151310),
  ),
  MoyuePaperStyle.xuan => (
    lightTop: const Color(0xFFF2EFE6),
    lightMid: const Color(0xFFECE9DF),
    lightBottom: const Color(0xFFE5E2D6),
    darkTop: const Color(0xFF1A1C1A),
    darkMid: const Color(0xFF151715),
    darkBottom: const Color(0xFF111311),
  ),
};

class MoyueBackdrop extends StatelessWidget {
  const MoyueBackdrop({
    this.appearanceOverride,
    this.textureScale = 2,
    super.key,
  });

  /// Optional override used by Settings preview cards to render a specific
  /// style/strength independently of the inherited scope.
  final MoyuePaperAppearance? appearanceOverride;

  /// Tile scale passed to [DecorationImage.scale] (`2` for full pages; smaller
  /// values zoom in slightly for preview swatches).
  final double textureScale;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isInk =
        appearanceOverride == null &&
        DisplayPreferencesScope.maybeOf(context)?.mode ==
            ReadingDisplayMode.ink;
    if (isInk) return const _InkPaperBackdrop();

    final appearance =
        appearanceOverride ??
        DisplayPreferencesScope.paperAppearanceOf(context);
    final dark = theme.brightness == Brightness.dark;
    final palette = _paperPalette(appearance.style);
    final accentWash = theme.colorScheme.primary.withValues(
      alpha: dark ? 0.028 : 0.018,
    );
    final top = Color.alphaBlend(
      accentWash,
      dark ? palette.darkTop : palette.lightTop,
    );
    final mid = dark ? palette.darkMid : palette.lightMid;
    final bottom = dark ? palette.darkBottom : palette.lightBottom;

    return RepaintBoundary(
      child: DecoratedBox(
        key: const ValueKey('moyue-normal-backdrop'),
        decoration: BoxDecoration(
          image: moyuePaperGrain(
            top,
            style: appearance.style,
            strength: appearance.strength,
            scale: textureScale,
          ),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [top, mid, bottom],
            stops: const [0, 0.56, 1],
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(-0.55, -0.72),
              radius: 1.35,
              colors: dark
                  ? [
                      const Color(0xFFFFF6E6).withValues(alpha: 0.028),
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.14),
                    ]
                  : [
                      const Color(0xFFFFFDF7).withValues(alpha: 0.24),
                      Colors.transparent,
                      const Color(0xFF5C5240).withValues(alpha: 0.045),
                    ],
              stops: const [0.0, 0.56, 1.0],
            ),
          ),
        ),
      ),
    );
  }
}

/// Fixed-scale, toroidal-seamless dual-tone paper texture (both sunlit micro
/// highlights and warm pulp/fiber shadows). Reuses one decoded asset; no
/// per-frame noise, shader, blur, or full-screen opacity layer.
///
/// Returns `null` when [strength] is effectively `0`.
DecorationImage? moyuePaperGrain(
  Color surface, {
  MoyuePaperStyle style = MoyuePaperStyle.daolin,
  double strength = MoyuePaperAppearance.defaultStrength,
  double scale = 2,
}) {
  final clamped = strength.clamp(0.0, 1.0);
  if (clamped <= 0.001) return null;
  final dark = ThemeData.estimateBrightnessForColor(surface) == Brightness.dark;
  final maxOpacity = dark ? 0.58 : 1.0;
  return DecorationImage(
    image: AssetImage(moyuePaperTextureAsset(style)),
    repeat: ImageRepeat.repeat,
    fit: BoxFit.none,
    alignment: Alignment.topLeft,
    scale: scale,
    opacity: (clamped * maxOpacity).clamp(0.0, 1.0),
    filterQuality: FilterQuality.medium,
  );
}

/// Put texture behind content, never over text, photos, or embedded web pages.
class MoyuePaperSurface extends StatelessWidget {
  const MoyuePaperSurface({
    required this.color,
    required this.child,
    this.useAppBackdrop = false,
    super.key,
  });

  final Color color;
  final Widget child;
  final bool useAppBackdrop;

  @override
  Widget build(BuildContext context) {
    if (context.isInkMode) {
      return ColoredBox(color: color, child: child);
    }
    final appearance = DisplayPreferencesScope.paperAppearanceOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: useAppBackdrop
                ? const MoyueBackdrop()
                : RepaintBoundary(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: color,
                        image: moyuePaperGrain(
                          color,
                          style: appearance.style,
                          strength: appearance.strength,
                        ),
                      ),
                    ),
                  ),
          ),
        ),
        child,
      ],
    );
  }
}

class _InkPaperBackdrop extends StatelessWidget {
  const _InkPaperBackdrop();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final paperColor =
        theme.extension<MoyueInkTheme>()?.paper ?? theme.colorScheme.surface;
    return RepaintBoundary(
      child: ColoredBox(color: paperColor, child: const MoyueInkPaperTexture()),
    );
  }
}

class MoyueInkPaperTexture extends StatelessWidget {
  const MoyueInkPaperTexture({super.key});

  @override
  Widget build(BuildContext context) {
    final ink = Theme.of(context).extension<MoyueInkTheme>();
    if (ink == null || !ink.enabled) return const SizedBox.expand();
    final dark = Theme.of(context).brightness == Brightness.dark;
    // Tile at high frequency instead of stretching BoxFit.cover so the matte
    // micro-capsule grain stays crisp like a physical Carta e-paper screen.
    return IgnorePointer(
      child: RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(
            image: DecorationImage(
              image: const AssetImage('assets/textures/ink_paper_fibers.webp'),
              repeat: ImageRepeat.repeat,
              fit: BoxFit.none,
              alignment: Alignment.topLeft,
              scale: 2.5,
              opacity: ink.textureOpacity,
              colorFilter: ColorFilter.mode(
                dark ? ink.grayRamp[14] : ink.grayRamp[0],
                BlendMode.srcIn,
              ),
              filterQuality: FilterQuality.low,
            ),
          ),
        ),
      ),
    );
  }
}
