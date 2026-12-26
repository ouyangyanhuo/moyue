import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

Color moyueGlassTint(Brightness brightness, double opacity) =>
    (brightness == Brightness.dark ? const Color(0xFF202020) : Colors.white)
        .withValues(alpha: opacity);

Color moyueGlassForeground(BuildContext context, Brightness backdrop) {
  final theme = Theme.of(context);
  final ink = theme.extension<MoyueInkTheme>();
  if (ink != null && ink.enabled) {
    return ink.grayRamp[backdrop == Brightness.dark ? 14 : 0];
  }
  final opacity = DisplayPreferencesScope.glassOpacityOf(context);
  // Once the tint dominates the glass, use its tone for label contrast.
  final surface = opacity >= 0.65 ? theme.brightness : backdrop;
  return surface == Brightness.dark ? Colors.white : Colors.black;
}

List<Shadow>? moyueGlassContrastShadows(Color? foreground) {
  if (foreground == null) return null;
  return [
    Shadow(
      color: foreground.computeLuminance() > 0.5
          ? const Color(0x55000000)
          : const Color(0x45FFFFFF),
      blurRadius: 4,
    ),
  ];
}

/// Shared surface recipe for standalone Moyue glass controls.
///
/// A broad, low-opacity shadow keeps the glass lifted without creating a
/// contact-grey outline around the edge. The shadow becomes slightly softer
/// as the user raises the glass opacity.
List<BoxShadow> moyueGlassShadow(double opacity) {
  final shadowOpacity = 0.065 - (opacity.clamp(0.0, 1.0) * 0.025);
  return [
    BoxShadow(
      color: const Color.fromARGB(
        255,
        0,
        0,
        0,
      ).withValues(alpha: shadowOpacity),
      blurRadius: 20,
      spreadRadius: -3,
      offset: const Offset(0, 6),
    ),
  ];
}

/// The interaction glow and native meniscus absorption remain enabled while
/// the custom outside shadow avoids the package's tighter contact shadow.
LiquidGlassSettings moyueGlassSettings(BuildContext context) {
  final display = DisplayPreferencesScope.maybeOf(context);
  final opacity = DisplayPreferencesScope.glassOpacityOf(context);
  final inkMode = display?.isInkMode ?? false;
  return LiquidGlassSettings(
    ambientRim: 0.18,
    thickness: 20,
    blur: inkMode ? 1 : 5,
    chromaticAberration: inkMode ? 0 : 0.025,
    lightIntensity: inkMode ? 0.26 : 0.34,
    refractiveIndex: 1.32,
    saturation: inkMode ? 0 : 1.05,
    ambientStrength: inkMode ? 0.04 : 0.12,
    fresnelStrength: inkMode ? 0.08 : 0.12,
    lightAngle: 2.356,
    glowIntensity: inkMode ? 0 : 0.35,
    shadowElevation: 0,
    edgeAbsorption: 0.06,
    shadow: moyueGlassShadow(opacity),
    glassColor: moyueGlassTint(Theme.of(context).brightness, opacity),
    // Premium captures can briefly contain transparent pixels while an
    // external texture is attaching. Use the page surface for only those
    // missing samples instead of letting the refraction shader expose black.
    platformViewFallbackColor: Theme.of(context).colorScheme.surface,
  );
}

/// Converts Moyue's Material [ColorScheme] into a synchronized
/// [prism.ColorScheme] so Monet dynamic colors, custom seeds, warm paper
/// surfaces, and dark mode tones stay consistent inside `prism_ui`.
prism.ColorScheme moyuePrismColorScheme(ColorScheme material) {
  final base = prism.ColorScheme.fromSeed(
    seedColor: material.primary,
    brightness: material.brightness,
  );
  return base.copyWith(
    brightness: material.brightness,
    primary: material.primary,
    onPrimary: material.onPrimary,
    primaryContainer: material.primaryContainer,
    onPrimaryContainer: material.onPrimaryContainer,
    primaryFixed: material.primaryFixed,
    secondary: material.secondary,
    secondaryContainer: material.secondaryContainer,
    onSecondaryContainer: material.onSecondaryContainer,
    tertiary: material.tertiary,
    tertiaryContainer: material.tertiaryContainer,
    onTertiaryContainer: material.onTertiaryContainer,
    error: material.error,
    onError: material.onError,
    errorContainer: material.errorContainer,
    onErrorContainer: material.onErrorContainer,
    surface: material.surface,
    onSurface: material.onSurface,
    surfaceBright: material.surfaceBright,
    surfaceContainerLowest: material.surfaceContainerLowest,
    surfaceContainerLow: material.surfaceContainerLow,
    surfaceContainer: material.surfaceContainer,
    surfaceContainerHigh: material.surfaceContainerHigh,
    surfaceContainerHighest: material.surfaceContainerHighest,
    onSurfaceVariant: material.onSurfaceVariant,
    outline: material.outline,
    outlineVariant: material.outlineVariant,
    shadow: material.shadow,
    scrim: material.scrim,
    inverseSurface: material.inverseSurface,
    onInverseSurface: material.onInverseSurface,
    inversePrimary: material.inversePrimary,
  );
}

/// Root bridge mounting `prism_ui` Theme, MeasureScope, LiquidGlassScope, and
/// the single shared LiquidGlassHost atlas above the app's Navigator.
class MoyuePrismHost extends StatelessWidget {
  const MoyuePrismHost({
    required this.inkMode,
    required this.child,
    super.key,
  });

  final bool inkMode;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final materialTheme = Theme.of(context);
    final prismScheme = moyuePrismColorScheme(materialTheme.colorScheme);
    final prismTheme = prism.ThemeData(
      colorScheme: prismScheme,
      fontFamily: materialTheme.textTheme.bodyMedium?.fontFamily,
      scaffoldBackgroundColor: materialTheme.scaffoldBackgroundColor,
    );
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    return prism.Theme(
      data: prismTheme,
      // Restore Material's IconTheme so standard Material icons keep Moyue's
      // exact onSurface ink color instead of prism_ui's default IconTheme.
      child: IconTheme(
        data: materialTheme.iconTheme,
        child: Builder(
          builder: (prismContext) => prism.MeasureScope(
            measure: prism.Measure.of(prismContext, textScale),
            child: prism.LiquidGlassScope(
              enabled: !inkMode,
              quality: prism.LiquidGlassQuality.ultra,
              child: prism.LiquidGlassHost(enabled: !inkMode, child: child),
            ),
          ),
        ),
      ),
    );
  }
}

/// Maps Moyue's glass opacity preference (`0.0 .. maxGlassOpacity`) onto
/// `prism_ui`'s tint alpha while preserving its refraction, saturation, and
/// iOS 26/27 specular rim highlights.
double moyuePrismTintAlpha(
  double opacity, {
  required Brightness brightness,
  double minLight = 0.14,
  double maxLight = 0.78,
  double minDark = 0.20,
  double maxDark = 0.82,
}) {
  final normalized = (opacity / MoyueDisplayPreferences.maxGlassOpacity).clamp(
    0.0,
    1.0,
  );
  return brightness == Brightness.dark
      ? ui.lerpDouble(minDark, maxDark, normalized)!
      : ui.lerpDouble(minLight, maxLight, normalized)!;
}

prism.ColorScheme _resolvePrismScheme(BuildContext context) {
  final material = Theme.of(context).colorScheme;
  final current = prism.Theme.of(context).colorScheme;
  if (current.brightness == material.brightness &&
      current.surface == material.surface &&
      current.primary == material.primary) {
    return current;
  }
  return moyuePrismColorScheme(material);
}

/// Primary floating glass recipe for circular buttons, docks, and toolbars.
prism.LiquidGlassStyle moyuePrismRegularStyle(
  BuildContext context, {
  double? opacityOverride,
  Color? tintColor,
}) {
  final scheme = _resolvePrismScheme(context);
  final opacity = opacityOverride ?? DisplayPreferencesScope.glassOpacityOf(context);
  final base = prism.LiquidGlassStyle.regular(scheme);
  final alpha = moyuePrismTintAlpha(opacity, brightness: scheme.brightness);
  return base.copyWith(
    tint: (tintColor ?? base.tint).withValues(alpha: alpha),
  );
}

/// Dual-layer frosted pill recipe for title pills, badges, and search fields.
prism.LiquidGlassStyle moyuePrismPillStyle(
  BuildContext context, {
  double? opacityOverride,
  Color? tintColor,
}) {
  final scheme = _resolvePrismScheme(context);
  final opacity = opacityOverride ?? DisplayPreferencesScope.glassOpacityOf(context);
  final base = prism.LiquidGlassStyle.pill(scheme);
  final alpha = moyuePrismTintAlpha(
    opacity,
    brightness: scheme.brightness,
    minLight: 0.18,
    maxLight: 0.82,
    minDark: 0.22,
    maxDark: 0.84,
  );
  return base.copyWith(
    tint: (tintColor ?? base.tint).withValues(alpha: alpha),
  );
}

/// Thicker readable glass recipe for menus, action sheets, and floating bars.
prism.LiquidGlassStyle moyuePrismMenuStyle(
  BuildContext context, {
  double? opacityOverride,
  Color? tintColor,
}) {
  final scheme = _resolvePrismScheme(context);
  final opacity = opacityOverride ?? DisplayPreferencesScope.glassOpacityOf(context);
  final base = prism.LiquidGlassStyle.editMenu(scheme);
  final alpha = moyuePrismTintAlpha(
    opacity,
    brightness: scheme.brightness,
    minLight: 0.24,
    maxLight: 0.86,
    minDark: 0.28,
    maxDark: 0.88,
  );
  return base.copyWith(
    tint: (tintColor ?? base.tint).withValues(alpha: alpha),
  );
}

/// Clear refractive lens recipe for sliding indicators and drag thumbs.
prism.LiquidGlassStyle moyuePrismLensStyle(BuildContext context) {
  return prism.LiquidGlassStyle.lens(_resolvePrismScheme(context));
}

/// Tinted glass recipe for selected / active pills and buttons.
prism.LiquidGlassStyle moyuePrismTintedStyle(
  BuildContext context,
  Color color, {
  double? opacityOverride,
}) {
  final scheme = _resolvePrismScheme(context);
  final base = prism.LiquidGlassStyle.tinted(scheme, color);
  if (opacityOverride == null) {
    return base;
  }
  return base.copyWith(
    tint: color.withValues(alpha: opacityOverride.clamp(0.0, 1.0)),
  );
}
