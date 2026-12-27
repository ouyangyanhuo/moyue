import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';

abstract final class MoyuePalette {
  // A quiet grey-green paper scale. Keeping every surface away from pure
  // white reduces glare while preserving enough separation between layers.
  static const paper = Color(0xFFECEEE7);
  static const paperStrong = Color(0xFFE0E3DA);
  static const surface = Color(0xFFF2F2EC);
  static const surfaceLowest = Color(0xFFF6F6F1);
  static const surfaceLow = Color(0xFFEFF0E9);
  static const surfaceHigh = Color(0xFFE7E9E1);
  static const surfaceDim = Color(0xFFD7DBD1);
  static const ink = Color(0xFF252A27);
  static const mutedInk = Color(0xFF697068);
  static const moss = Color(0xFFC3C6B8);
  static const hairline = Color(0xFFCFD3C9);
  static const nightPaper = Color(0xFF171A18);
  static const nightSurface = Color(0xFF202420);
  static const nightSurfaceStrong = Color(0xFF2A2F2A);
  static const nightInk = Color(0xFFE7EAE4);
  static const nightMutedInk = Color(0xFFB8BFB7);
  static const nightHairline = Color(0xFF424941);
}

@immutable
class MoyueInkTheme extends ThemeExtension<MoyueInkTheme> {
  const MoyueInkTheme({
    required this.enabled,
    required this.paper,
    required this.grayRamp,
    required this.textureOpacity,
  });

  final bool enabled;
  final Color paper;
  final List<Color> grayRamp;
  final double textureOpacity;

  static const disabled = MoyueInkTheme(
    enabled: false,
    paper: Colors.transparent,
    grayRamp: <Color>[],
    textureOpacity: 0,
  );

  @override
  MoyueInkTheme copyWith({
    bool? enabled,
    Color? paper,
    List<Color>? grayRamp,
    double? textureOpacity,
  }) => MoyueInkTheme(
    enabled: enabled ?? this.enabled,
    paper: paper ?? this.paper,
    grayRamp: grayRamp ?? this.grayRamp,
    textureOpacity: textureOpacity ?? this.textureOpacity,
  );

  @override
  MoyueInkTheme lerp(covariant MoyueInkTheme? other, double t) =>
      other == null || t < 0.5 ? this : other;
}

/// 墨模式 16 级灰阶：模拟现代 E-Ink Carta 1300 的微暖石白哑光纸面与碳黑油墨。
/// 整体高度中性，仅保留极微弱暖意（G 略高于 B 2–9 级），避免液晶发绿或纯白眩光。
/// 同时供 [InkImageProcessor] 做图片 16 色误差扩散量化，勿在此之外复制色值。
const List<Color> moyueInkGrayRamp = <Color>[
  Color(0xFF141513),
  Color(0xFF181917),
  Color(0xFF232421),
  Color(0xFF2F302D),
  Color(0xFF3C3D39),
  Color(0xFF4A4B47),
  Color(0xFF585954),
  Color(0xFF676862),
  Color(0xFF777871),
  Color(0xFF878880),
  Color(0xFF989991),
  Color(0xFFA9AAA2),
  Color(0xFFBABBB3),
  Color(0xFFCBCBC3),
  Color(0xFFD8D8CF),
  Color(0xFFE6E6DF),
];

ThemeData buildMoyueTheme({
  required bool inkMode,
  required Brightness brightness,
  required Color seedColor,
  required MoyueFontFamily fontFamily,
  ColorScheme? dynamicColorScheme,
  bool reduceMotion = false,
  bool isCjkLocale = true,
}) {
  final dark = brightness == Brightness.dark;
  final inkSurface = dark ? moyueInkGrayRamp[1] : moyueInkGrayRamp[15];
  final surface = inkMode
      ? inkSurface
      : dark
      ? MoyuePalette.nightPaper
      : MoyuePalette.paper;
  final generatedScheme = inkMode
      ? _buildInkColorScheme(brightness)
      : dynamicColorScheme?.brightness == brightness
      ? dynamicColorScheme!
      : ColorScheme.fromSeed(
          seedColor: seedColor,
          brightness: brightness,
          surface: surface,
          // Material keeps matching foreground roles accessible while making
          // primary, secondary and tertiary accents a little less assertive.
          contrastLevel: -0.1,
        );
  // Monet supplies the complete Android tonal palette. Moyue only replaces
  // the paper/surface roles that define the reader's eye-friendly canvas;
  // primary, secondary, tertiary and their containers stay system-derived.
  final scheme = generatedScheme.copyWith(
    primary: inkMode
        ? (dark ? moyueInkGrayRamp[13] : moyueInkGrayRamp[3])
        : null,
    onPrimary: inkMode
        ? (dark ? moyueInkGrayRamp[1] : moyueInkGrayRamp[15])
        : null,
    surface: surface,
    surfaceDim: inkMode
        ? (dark ? moyueInkGrayRamp[2] : moyueInkGrayRamp[13])
        : dark
        ? MoyuePalette.nightPaper
        : MoyuePalette.surfaceDim,
    surfaceBright: inkMode
        ? (dark ? moyueInkGrayRamp[3] : moyueInkGrayRamp[15])
        : dark
        ? MoyuePalette.nightSurfaceStrong
        : MoyuePalette.surfaceLowest,
    surfaceContainerLowest: inkMode
        ? (dark ? moyueInkGrayRamp[0] : moyueInkGrayRamp[15])
        : dark
        ? MoyuePalette.nightPaper
        : MoyuePalette.surfaceLowest,
    surfaceContainerLow: inkMode
        ? (dark ? moyueInkGrayRamp[2] : moyueInkGrayRamp[14])
        : dark
        ? MoyuePalette.nightSurface
        : MoyuePalette.surfaceLow,
    onSurface: inkMode
        ? (dark ? moyueInkGrayRamp[14] : moyueInkGrayRamp[0])
        : dark
        ? MoyuePalette.nightInk
        : MoyuePalette.ink,
    surfaceContainer: inkMode
        ? (dark ? moyueInkGrayRamp[2] : moyueInkGrayRamp[14])
        : dark
        ? MoyuePalette.nightSurface
        : MoyuePalette.surface,
    surfaceContainerHighest: inkMode
        ? (dark ? moyueInkGrayRamp[3] : moyueInkGrayRamp[13])
        : dark
        ? MoyuePalette.nightSurfaceStrong
        : MoyuePalette.paperStrong,
    surfaceContainerHigh: inkMode
        ? (dark ? moyueInkGrayRamp[3] : moyueInkGrayRamp[13])
        : dark
        ? MoyuePalette.nightSurfaceStrong
        : MoyuePalette.surfaceHigh,
    onSurfaceVariant: inkMode
        ? (dark ? moyueInkGrayRamp[10] : moyueInkGrayRamp[5])
        : dark
        ? MoyuePalette.nightMutedInk
        : MoyuePalette.mutedInk,
    outline: inkMode
        ? moyueInkGrayRamp[7]
        : dark
        ? MoyuePalette.nightHairline
        : MoyuePalette.hairline,
    outlineVariant: inkMode
        ? (dark ? moyueInkGrayRamp[5] : moyueInkGrayRamp[11])
        : dark
        ? MoyuePalette.nightHairline
        : MoyuePalette.hairline,
  );
  final selectedFontFamily = _fontFamilyName(fontFamily);
  final base = ThemeData(
    brightness: brightness,
    useMaterial3: true,
    fontFamily: selectedFontFamily,
    fontFamilyFallback: _fontFamilyFallback(fontFamily),
  ).textTheme;
  final textTheme = base
      .copyWith(
        headlineLarge: base.headlineLarge?.copyWith(
          fontSize: 30,
          height: 1.2,
          fontWeight: FontWeight.w700,
          letterSpacing: isCjkLocale ? 0 : -0.45,
        ),
        headlineMedium: base.headlineMedium?.copyWith(
          fontSize: 24,
          height: 1.26,
          fontWeight: FontWeight.w700,
          letterSpacing: isCjkLocale ? 0 : -0.25,
        ),
        titleLarge: base.titleLarge?.copyWith(
          fontSize: 20,
          height: 1.3,
          fontWeight: FontWeight.w700,
        ),
        titleMedium: base.titleMedium?.copyWith(
          fontSize: 16,
          height: 1.38,
          fontWeight: FontWeight.w600,
        ),
        bodyLarge: base.bodyLarge?.copyWith(
          fontSize: 17,
          height: 1.72,
          letterSpacing: 0.08,
        ),
        bodyMedium: base.bodyMedium?.copyWith(fontSize: 15, height: 1.62),
        bodySmall: base.bodySmall?.copyWith(fontSize: 13, height: 1.45),
        labelLarge: base.labelLarge?.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      )
      .apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface);
  return ThemeData(
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        ...const PageTransitionsTheme().builders,
        TargetPlatform.android: const FadeForwardsPageTransitionsBuilder(),
      },
    ),
    brightness: brightness,
    useMaterial3: true,
    fontFamily: selectedFontFamily,
    fontFamilyFallback: _fontFamilyFallback(fontFamily),
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    textTheme: textTheme,
    extensions: [
      if (inkMode)
        MoyueInkTheme(
          enabled: true,
          paper: scheme.surface,
          grayRamp: moyueInkGrayRamp,
          textureOpacity: dark ? 0.11 : 0.15,
        )
      else
        MoyueInkTheme.disabled,
    ],
    splashFactory: inkMode || reduceMotion
        ? NoSplash.splashFactory
        : InkSparkle.splashFactory,
    highlightColor: inkMode
        ? scheme.onSurface.withValues(alpha: 0.08)
        : null,
    dividerColor: inkMode ? scheme.outline : scheme.outlineVariant,
    appBarTheme: AppBarTheme(
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: inkMode ? scheme.surface : Colors.transparent,
      foregroundColor: scheme.onSurface,
      titleTextStyle: textTheme.titleLarge,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: inkMode
          ? scheme.surface
          : scheme.surfaceContainerHighest.withValues(alpha: 0.58),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(inkMode ? 4 : 18),
        borderSide: inkMode
            ? BorderSide(color: scheme.outline, width: 1)
            : BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(inkMode ? 4 : 18),
        borderSide: BorderSide(
          color: inkMode ? scheme.outline : scheme.outlineVariant,
          width: 1,
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(inkMode ? 4 : 18),
        borderSide: BorderSide(
          color: inkMode ? scheme.onSurface : scheme.primary,
          width: 1.4,
        ),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      color: inkMode ? scheme.surface : scheme.surfaceContainer,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(inkMode ? 4 : 16),
        side: BorderSide(
          color: inkMode
              ? scheme.outline
              : scheme.outlineVariant.withValues(alpha: 0.55),
          width: inkMode ? 1 : 0.8,
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      // Lift the dialog less when the keyboard or long content leaves little room.
      alignment: const Alignment(0, -0.12),
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      // Keep prompts generous on phones without stretching awkwardly on tablets.
      constraints: const BoxConstraints(minWidth: 420, maxWidth: 560),
      backgroundColor: inkMode
          ? scheme.surface
          : dark
          ? const Color(0xFF262B26)
          : const Color(0xFFFAF9F5),
      surfaceTintColor: Colors.transparent,
      elevation: inkMode ? 0 : 12,
      shadowColor: Colors.black.withValues(alpha: dark ? 0.72 : 0.44),
      barrierColor: inkMode
          ? moyueInkGrayRamp.first.withValues(alpha: 0.28)
          : dark
          ? Colors.black.withValues(alpha: 0.58)
          : const Color(0xFF141714).withValues(alpha: 0.36),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(inkMode ? 4 : 22),
        side: BorderSide(
          color: inkMode
              ? scheme.onSurface
              : dark
              ? Colors.white.withValues(alpha: 0.12)
              : scheme.onSurface.withValues(alpha: 0.10),
          width: inkMode ? 1.2 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      titleTextStyle: textTheme.titleLarge?.copyWith(
        fontSize: 18.5,
        fontWeight: FontWeight.w700,
        height: 1.32,
        letterSpacing: -0.2,
        color: scheme.onSurface,
      ),
      contentTextStyle: textTheme.bodyMedium?.copyWith(
        fontSize: 14.5,
        height: 1.62,
        color: inkMode
            ? scheme.onSurfaceVariant
            : dark
            ? const Color(0xFFB3BBB2)
            : const Color(0xFF565E57),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
    ),
    bottomSheetTheme: inkMode
        ? BottomSheetThemeData(
            elevation: 0,
            backgroundColor: scheme.surface,
            constraints: const BoxConstraints(maxWidth: 640),
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.zero,
            ),
          )
        : const BottomSheetThemeData(
            constraints: BoxConstraints(maxWidth: 640),
          ),
    filledButtonTheme: inkMode
        ? FilledButtonThemeData(
            style: FilledButton.styleFrom(
              elevation: 0,
              backgroundColor: scheme.onSurface,
              foregroundColor: scheme.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          )
        : null,
    outlinedButtonTheme: inkMode
        ? OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
              foregroundColor: scheme.onSurface,
              side: BorderSide(color: scheme.onSurface, width: 1),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          )
        : null,
    dividerTheme: DividerThemeData(
      color: inkMode ? scheme.outlineVariant : scheme.outlineVariant,
      space: 1,
      thickness: inkMode ? 0.9 : 1,
    ),
  );
}

String? _fontFamilyName(MoyueFontFamily family) => switch (family) {
  MoyueFontFamily.system => null,
  MoyueFontFamily.claude => switch (defaultTargetPlatform) {
    TargetPlatform.android => 'serif',
    TargetPlatform.iOS || TargetPlatform.macOS => 'New York',
    TargetPlatform.windows => 'Georgia',
    TargetPlatform.linux => 'Noto Serif',
    TargetPlatform.fuchsia => 'serif',
  },
  MoyueFontFamily.rounded => switch (defaultTargetPlatform) {
    TargetPlatform.android => 'sans-serif-rounded',
    TargetPlatform.iOS || TargetPlatform.macOS => 'SF Pro Rounded',
    TargetPlatform.windows => 'Segoe UI Variable',
    TargetPlatform.linux => 'Ubuntu',
    TargetPlatform.fuchsia => 'Roboto',
  },
  MoyueFontFamily.ink => switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.fuchsia => 'serif',
    TargetPlatform.iOS || TargetPlatform.macOS => 'Songti SC',
    TargetPlatform.windows => 'SimSun',
    TargetPlatform.linux => 'Noto Serif CJK SC',
  },
};

List<String> _fontFamilyFallback(MoyueFontFamily family) => switch (family) {
  MoyueFontFamily.system => const [],
  MoyueFontFamily.claude => const [
    'Source Serif 4',
    'Noto Serif',
    'Noto Serif CJK SC',
    'Songti SC',
    'STSong',
    'Georgia',
  ],
  MoyueFontFamily.rounded => const [
    'SF Pro Rounded',
    'Arial Rounded MT Bold',
    'Noto Sans CJK SC',
    'Noto Sans SC',
  ],
  MoyueFontFamily.ink => const [
    'Noto Serif CJK SC',
    'Noto Serif SC',
    'Songti SC',
    'STSong',
    'Noto Sans CJK SC',
    'Noto Sans SC',
    'serif',
  ],
};

ColorScheme _buildInkColorScheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  Color tone(int lightIndex, int darkIndex) =>
      moyueInkGrayRamp[dark ? darkIndex : lightIndex];
  return ColorScheme.fromSeed(
    seedColor: tone(3, 13),
    brightness: brightness,
    surface: tone(15, 1),
  ).copyWith(
    primary: tone(3, 13),
    onPrimary: tone(15, 1),
    primaryContainer: tone(12, 4),
    onPrimaryContainer: tone(1, 14),
    primaryFixed: tone(12, 4),
    primaryFixedDim: tone(10, 6),
    onPrimaryFixed: tone(1, 14),
    onPrimaryFixedVariant: tone(4, 11),
    secondary: tone(4, 12),
    onSecondary: tone(15, 1),
    secondaryContainer: tone(13, 3),
    onSecondaryContainer: tone(1, 14),
    secondaryFixed: tone(13, 3),
    secondaryFixedDim: tone(11, 5),
    onSecondaryFixed: tone(1, 14),
    onSecondaryFixedVariant: tone(5, 10),
    tertiary: tone(5, 11),
    onTertiary: tone(15, 1),
    tertiaryContainer: tone(12, 4),
    onTertiaryContainer: tone(1, 14),
    tertiaryFixed: tone(12, 4),
    tertiaryFixedDim: tone(10, 6),
    onTertiaryFixed: tone(1, 14),
    onTertiaryFixedVariant: tone(5, 10),
    error: tone(2, 13),
    onError: tone(15, 1),
    errorContainer: tone(12, 4),
    onErrorContainer: tone(1, 14),
    surface: tone(15, 1),
    onSurface: tone(0, 14),
    surfaceDim: tone(13, 2),
    surfaceBright: tone(15, 3),
    surfaceContainerLowest: tone(15, 0),
    surfaceContainerLow: tone(14, 2),
    surfaceContainer: tone(14, 2),
    surfaceContainerHigh: tone(13, 3),
    surfaceContainerHighest: tone(12, 4),
    onSurfaceVariant: tone(5, 10),
    outline: tone(7, 8),
    outlineVariant: tone(11, 5),
    inverseSurface: tone(1, 14),
    onInverseSurface: tone(14, 1),
    inversePrimary: tone(12, 4),
    surfaceTint: tone(3, 13),
    shadow: tone(0, 0),
    scrim: tone(0, 0),
  );
}
