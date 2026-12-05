import 'package:flutter/material.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';

/// Circular author avatar rendered from the bundled WebP asset.
///
/// Uses a luminous Liquid Glass halo ring in standard/dark paper modes and
/// switches to a crisp high-contrast monochrome ink treatment in Ink Mode.
class MoyueAuthorAvatar extends StatelessWidget {
  const MoyueAuthorAvatar({
    this.size = 56,
    this.showHalo = true,
    super.key,
  });

  static const String assetPath = 'assets/images/author_avatar.webp';

  static const ColorFilter _inkGrayscaleFilter = ColorFilter.matrix(<double>[
    0.2551, 0.8582, 0.0866, 0, -24,
    0.2551, 0.8582, 0.0866, 0, -24,
    0.2551, 0.8582, 0.0866, 0, -24,
    0, 0, 0, 1, 0,
  ]);

  final double size;
  final bool showHalo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final inkMode = theme.extension<MoyueInkTheme>()?.enabled ?? false;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodeWidth = (size * dpr).round().clamp(64, 512);

    Widget image = Image.asset(
      assetPath,
      width: size,
      height: size,
      fit: BoxFit.cover,
      cacheWidth: decodeWidth,
      filterQuality: FilterQuality.medium,
      errorBuilder: (context, error, stackTrace) => ColoredBox(
        color: colors.primaryContainer,
        child: Center(
          child: Text(
            'M',
            style: theme.textTheme.titleMedium?.copyWith(
              color: colors.onPrimaryContainer,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );

    if (inkMode) {
      image = ColorFiltered(colorFilter: _inkGrayscaleFilter, child: image);
    }

    final clipped = ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: ColoredBox(
          color: inkMode
              ? colors.surface
              : colors.surfaceContainerHighest.withValues(alpha: 0.65),
          child: image,
        ),
      ),
    );

    if (!showHalo) {
      return Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: inkMode
                ? colors.onSurface
                : colors.outlineVariant.withValues(alpha: 0.65),
            width: inkMode ? 1.0 : 0.9,
          ),
        ),
        child: clipped,
      );
    }

    if (inkMode) {
      return Container(
        padding: const EdgeInsets.all(1.5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: colors.onSurface,
        ),
        child: clipped,
      );
    }

    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? [
                  Colors.white.withValues(alpha: 0.34),
                  colors.primary.withValues(alpha: 0.44),
                  Colors.white.withValues(alpha: 0.12),
                ]
              : [
                  Colors.white.withValues(alpha: 0.96),
                  colors.primary.withValues(alpha: 0.36),
                  Colors.white.withValues(alpha: 0.72),
                ],
        ),
        boxShadow: [
          BoxShadow(
            color: (dark ? Colors.black : colors.primary).withValues(
              alpha: dark ? 0.55 : 0.22,
            ),
            blurRadius: 18,
            spreadRadius: -4,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: clipped,
    );
  }
}
