import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:material_ui/material_ui.dart';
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

/// Supplies an extra local-space capture hold margin to descendant
/// [prism.LiquidGlass] panes while an ancestor is actively sliding (e.g.
/// reader chrome show/hide, keyboard dock rise/fall, search expansion, or
/// floating media slide-in/out).
///
/// Pre-capturing the motion corridor lets `LiquidGlassHost` reuse the exact
/// same atlas slot across all animation frames with zero `toImageSync` stalls.
class MoyueGlassMotionHold extends InheritedWidget {
  const MoyueGlassMotionHold({
    required this.margin,
    this.release = false,
    required super.child,
    super.key,
  });

  final EdgeInsets margin;
  final bool release;

  static EdgeInsets? of(BuildContext context) {
    final hold = context.dependOnInheritedWidgetOfExactType<MoyueGlassMotionHold>();
    // Prism keeps a larger slot while the new one fits in it. A frame with
    // no hold releases it before reinstating the small local press margin.
    if (hold?.release ?? false) return null;
    return hold?.margin ?? EdgeInsets.zero;
  }

  static Rect? resolveRect({
    required Size size,
    EdgeInsets localMargin = EdgeInsets.zero,
    EdgeInsets? ancestorMargin = EdgeInsets.zero,
  }) {
    if (ancestorMargin == null) return null;
    final total = localMargin + ancestorMargin;
    if (total == EdgeInsets.zero || size.isEmpty) {
      return null;
    }
    return Rect.fromLTRB(
      -total.left,
      -total.top,
      size.width + total.right,
      size.height + total.bottom,
    );
  }

  @override
  bool updateShouldNotify(MoyueGlassMotionHold oldWidget) =>
      margin != oldWidget.margin || release != oldWidget.release;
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
///
/// Caches [prism.ThemeData] and [prism.Measure] because `prism.ThemeData` does
/// not override `operator ==`; caching prevents unrelated parent rebuilds from
/// broadcasting redundant theme updates to every glass widget in the tree.
class MoyuePrismHost extends StatefulWidget {
  const MoyuePrismHost({
    required this.inkMode,
    required this.child,
    super.key,
  });

  final bool inkMode;
  final Widget child;

  @override
  State<MoyuePrismHost> createState() => _MoyuePrismHostState();
}

class _MoyuePrismHostState extends State<MoyuePrismHost> {
  ColorScheme? _cachedMaterialScheme;
  String? _cachedFontFamily;
  Color? _cachedScaffoldBg;
  prism.ThemeData? _cachedPrismTheme;

  prism.ThemeData _resolvePrismTheme(ThemeData materialTheme) {
    final scheme = materialTheme.colorScheme;
    final fontFamily = materialTheme.textTheme.bodyMedium?.fontFamily;
    final scaffoldBg = materialTheme.scaffoldBackgroundColor;
    final existing = _cachedPrismTheme;
    if (existing != null &&
        _cachedMaterialScheme == scheme &&
        _cachedFontFamily == fontFamily &&
        _cachedScaffoldBg == scaffoldBg) {
      return existing;
    }
    _cachedMaterialScheme = scheme;
    _cachedFontFamily = fontFamily;
    _cachedScaffoldBg = scaffoldBg;
    return _cachedPrismTheme = prism.ThemeData(
      colorScheme: moyuePrismColorScheme(scheme),
      fontFamily: fontFamily,
      scaffoldBackgroundColor: scaffoldBg,
    );
  }

  @override
  Widget build(BuildContext context) {
    final materialTheme = Theme.of(context);
    final prismTheme = _resolvePrismTheme(materialTheme);
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    return prism.Theme(
      data: prismTheme,
      // Restore Material's IconTheme so standard Material icons keep Moyue's
      // exact onSurface ink color instead of prism_ui's default IconTheme.
      child: IconTheme(
        data: materialTheme.iconTheme,
        child: _CachedPrismMeasureScope(
          textScale: textScale,
          prismTheme: prismTheme,
          child: prism.LiquidGlassScope(
            enabled: !widget.inkMode,
            quality: prism.LiquidGlassQuality.ultra,
            child: prism.LiquidGlassHost(
              enabled: !widget.inkMode,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

class _CachedPrismMeasureScope extends StatefulWidget {
  const _CachedPrismMeasureScope({
    required this.textScale,
    required this.prismTheme,
    required this.child,
  });

  final double textScale;
  final prism.ThemeData prismTheme;
  final Widget child;

  @override
  State<_CachedPrismMeasureScope> createState() =>
      _CachedPrismMeasureScopeState();
}

class _CachedPrismMeasureScopeState extends State<_CachedPrismMeasureScope> {
  double? _cachedScale;
  Locale? _cachedLocale;
  prism.ThemeData? _cachedTheme;
  prism.Measure? _cachedMeasure;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.maybeLocaleOf(context);
    var measure = _cachedMeasure;
    if (measure == null ||
        _cachedScale != widget.textScale ||
        _cachedLocale != locale ||
        !identical(_cachedTheme, widget.prismTheme)) {
      _cachedScale = widget.textScale;
      _cachedLocale = locale;
      _cachedTheme = widget.prismTheme;
      measure = _cachedMeasure = prism.Measure.of(context, widget.textScale);
    }
    return prism.MeasureScope(measure: measure, child: widget.child);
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
///
/// Sets `contrast: 0` because Moyue already adapts foreground legibility via
/// theme brightness, user-controlled glass opacity, and `ReaderOverlayToneSampler`,
/// eliminating `prism_ui`'s extra per-capture `_bakeContrast` `toImageSync`.
prism.LiquidGlassStyle moyuePrismRegularStyle(
  BuildContext context, {
  double? opacityOverride,
  Color? tintColor,
}) {
  final scheme = _resolvePrismScheme(context);
  final opacity =
      opacityOverride ?? DisplayPreferencesScope.glassOpacityOf(context);
  final base = prism.LiquidGlassStyle.regular(scheme);
  final alpha = moyuePrismTintAlpha(opacity, brightness: scheme.brightness);
  return base.copyWith(
    tint: (tintColor ?? base.tint).withValues(alpha: alpha),
    contrast: 0,
  );
}

/// Dual-layer frosted pill recipe for title pills, badges, and search fields.
prism.LiquidGlassStyle moyuePrismPillStyle(
  BuildContext context, {
  double? opacityOverride,
  Color? tintColor,
}) {
  final scheme = _resolvePrismScheme(context);
  final opacity =
      opacityOverride ?? DisplayPreferencesScope.glassOpacityOf(context);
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
    contrast: 0,
  );
}

/// Thicker readable glass recipe for menus, action sheets, and floating bars.
prism.LiquidGlassStyle moyuePrismMenuStyle(
  BuildContext context, {
  double? opacityOverride,
  Color? tintColor,
}) {
  final scheme = _resolvePrismScheme(context);
  final opacity =
      opacityOverride ?? DisplayPreferencesScope.glassOpacityOf(context);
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
    contrast: 0,
  );
}

/// Clear refractive lens recipe for sliding indicators and drag thumbs.
prism.LiquidGlassStyle moyuePrismLensStyle(BuildContext context) {
  return prism.LiquidGlassStyle.lens(_resolvePrismScheme(context));
}

/// Same-level refractive lens recipe for lenses sharing a [MoyueGlassStrip]
/// group at level 0.
///
/// Keeps the enclosing bar's frost [blur] and [tint] constant across all
/// [lift] values so the lens shares the same blur band and never punches an
/// unblurred X-ray hole through the frosted toolbar down to sharp page text,
/// while easing only the raised refraction, bevel, specular rim, and subtle
/// brightness lift.
prism.LiquidGlassStyle moyuePrismFrostedLensStyle(
  BuildContext context, {
  required double lift,
}) {
  final regular = moyuePrismRegularStyle(context);
  final lens = moyuePrismLensStyle(context).scale(lift);
  final dark = Theme.of(context).brightness == Brightness.dark;
  final t = lift.clamp(0.0, 1.0);
  return lens.copyWith(
    tint: regular.tint,
    blur: regular.blur,
    saturation: regular.saturation,
    brightness: ui.lerpDouble(regular.brightness, dark ? 1.14 : 1.04, t)!,
    dispersion: lens.dispersion * 0.35,
  );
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
    return base.copyWith(contrast: 0);
  }
  return base.copyWith(
    tint: color.withValues(alpha: opacityOverride.clamp(0.0, 1.0)),
    contrast: 0,
  );
}

/// Localization delegate bridging `prism_ui`'s [prism.UiLocalizations]
/// (required by [prism.PopupAnchor], [prism.PopupMenu], etc.) to Moyue's
/// Chinese and English locales.
const LocalizationsDelegate<prism.UiLocalizations>
moyuePrismUiLocalizationsDelegate = _MoyuePrismUiLocalizationsDelegate();

class _MoyuePrismUiLocalizationsDelegate
    extends LocalizationsDelegate<prism.UiLocalizations> {
  const _MoyuePrismUiLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<prism.UiLocalizations> load(Locale locale) =>
      SynchronousFuture<prism.UiLocalizations>(
        _MoyuePrismUiLocalizations(locale.languageCode == 'zh'),
      );

  @override
  bool shouldReload(_MoyuePrismUiLocalizationsDelegate old) => false;
}

class _MoyuePrismUiLocalizations extends prism.UiLocalizations {
  _MoyuePrismUiLocalizations(this._zh);

  final bool _zh;

  @override
  String get back => _zh ? '返回' : 'Back';

  @override
  String get cancel => _zh ? '取消' : 'Cancel';

  @override
  String get clearSearch => _zh ? '清空搜索' : 'Clear search';

  @override
  String get close => _zh ? '关闭' : 'Close';

  @override
  String get copy => _zh ? '复制' : 'Copy';

  @override
  String get cut => _zh ? '剪切' : 'Cut';

  @override
  String get dialog => _zh ? '弹窗' : 'Dialog';

  @override
  String get hidePassword => _zh ? '隐藏密码' : 'Hide password';

  @override
  String get more => _zh ? '更多' : 'More';

  @override
  String get noSearchResults => _zh ? '无匹配结果' : 'No results';

  @override
  String get paste => _zh ? '粘贴' : 'Paste';

  @override
  String get reset => _zh ? '重置' : 'Reset';

  @override
  String get select => _zh ? '选择' : 'Select';

  @override
  String get search => _zh ? '搜索' : 'Search';

  @override
  String get selectAll => _zh ? '全选' : 'Select all';

  @override
  String get showLess => _zh ? '收起' : 'Show less';

  @override
  String get showMore => _zh ? '展开' : 'Show more';

  @override
  String get showPassword => _zh ? '显示密码' : 'Show password';

  @override
  String get sort => _zh ? '排序' : 'Sort';

  @override
  String get submit => _zh ? '确定' : 'Submit';
}
