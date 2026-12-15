import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';

/// Moyue's standalone icon button interaction.
///
/// The package's stock icon button adds a white press veil. Moyue instead
/// keeps the surface clear and lets the glass itself follow the pointer before
/// springing home, matching the moving-glass language of the main dock.
///
/// Always renders at [GlassQuality.premium], so every call site MUST sit in a
/// static overlay outside any scrolling viewport (floating headers, docks) —
/// premium texture capture collapses into a black blob when the pressed
/// button stretches inside a viewport. Host page headers via
/// [FloatingPageShell] to guarantee that placement.
class MoyueGlassIconButton extends StatelessWidget {
  const MoyueGlassIconButton({
    required this.icon,
    required this.onPressed,
    required this.semanticLabel,
    this.onLongPress,
    this.size = 44,
    this.useOwnLayer = true,
    this.settings,
    this.foregroundColor,
    super.key,
  });

  final Widget icon;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final String semanticLabel;
  final double size;
  final bool useOwnLayer;
  final LiquidGlassSettings? settings;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = theme.extension<MoyueInkTheme>()?.enabled ?? false;
    final onSurface = colors.onSurface;
    final resolvedForeground = foregroundColor ?? onSurface;
    final iconColor = enabled
        ? resolvedForeground
        : resolvedForeground.withValues(alpha: 0.38);

    if (inkMode) {
      return Semantics(
        button: true,
        enabled: enabled,
        label: semanticLabel,
        child: Material(
          color: colors.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
            side: BorderSide(
              color: enabled ? colors.onSurface : colors.outlineVariant,
              width: 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            onLongPress: onLongPress == null
                ? null
                : () {
                    HapticFeedback.mediumImpact();
                    onLongPress!();
                  },
            child: SizedBox(
              width: size,
              height: size,
              child: Center(
                child: IconTheme(
                  data: IconThemeData(color: iconColor, size: size * 0.48),
                  child: icon,
                ),
              ),
            ),
          ),
        ),
      );
    }
    // Premium's inverse-clipped custom shadow can leave a dark cached circle
    // while an own-layer button moves inside a scrolling viewport. Keep the
    // high-quality refraction, but let only the glass shape deform in place and
    // omit that moving shadow from interactive surfaces.
    final interactiveSettings = settings?.copyWith(
      shadowElevation: 0,
      shadow: const [],
    );

    final iconShadows = foregroundColor == null
        ? null
        : [
            Shadow(
              color: resolvedForeground.computeLuminance() > 0.5
                  ? const Color(0x55000000)
                  : const Color(0x45FFFFFF),
              blurRadius: 4,
            ),
          ];

    final isDark = theme.brightness == Brightness.dark;
    final reduced = moyueReduceMotionOf(context);
    final glowColor = isDark
        ? const Color(0x2EFFFFFF)
        : const Color(0x3CFFFFFF);

    return GlassButton.custom(
      onTap: onPressed ?? () {},
      enabled: enabled,
      label: semanticLabel,
      width: size,
      height: size,
      shape: const LiquidOval(),
      settings: interactiveSettings,
      useOwnLayer: useOwnLayer,
      quality: GlassQuality.premium,
      // HCPP is disabled for Android WebView, so its TLHC texture joins this
      // same Impeller scene and can be sampled by the real premium renderer.
      platformViewBackdrop: false,
      interactionScale: (!enabled || reduced) ? 1.0 : 1.14,
      stretch: (!enabled || reduced) ? 0.0 : 0.48,
      resistance: 0.016,
      anchorStretch: true,
      anchorStretchSettings: const AnchorStretchSettings(
        intensity: 0.32,
        squashFactor: 0.18,
        translationDamping: 0.14,
        bounciness: 0.16,
      ),
      persistPressOnDrag: true,
      glowColor: enabled ? glowColor : Colors.transparent,
      glowRadius: enabled ? 1.45 : 0.0,
      glowBlurRadius: 14.0,
      glowOpacity: enabled ? 0.85 : 0.0,
      ambientBaseLight: enabled ? (isDark ? 0.06 : 0.035) : 0.0,
      child: IconTheme(
        data: IconThemeData(
          color: iconColor,
          size: size * 0.5,
          shadows: enabled ? iconShadows : null,
        ),
        child: onLongPress == null || !enabled
            ? icon
            : SizedBox(
                width: size,
                height: size,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onLongPress: () {
                    HapticFeedback.mediumImpact();
                    onLongPress!();
                  },
                  child: Center(child: icon),
                ),
              ),
      ),
    );
  }
}
