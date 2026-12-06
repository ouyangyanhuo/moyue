import 'package:flutter/material.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';

/// Circular author avatar rendered from the bundled WebP asset.
///
/// Uses a restrained paper-thin border in standard/dark modes and applies a
/// crisp monochrome ink filter in Ink Mode.
class MoyueAuthorAvatar extends StatelessWidget {
  const MoyueAuthorAvatar({this.size = 52, super.key});

  static const String assetPath = 'assets/images/author_avatar.webp';

  static const ColorFilter _inkGrayscaleFilter = ColorFilter.matrix(<double>[
    0.2551, 0.8582, 0.0866, 0, -24,
    0.2551, 0.8582, 0.0866, 0, -24,
    0.2551, 0.8582, 0.0866, 0, -24,
    0, 0, 0, 1, 0,
  ]);

  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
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
        color: colors.surfaceContainerHighest,
        child: Center(
          child: Text(
            'M',
            style: theme.textTheme.titleMedium?.copyWith(
              color: colors.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );

    if (inkMode) {
      image = ColorFiltered(colorFilter: _inkGrayscaleFilter, child: image);
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: inkMode
              ? colors.onSurface
              : colors.outlineVariant.withValues(alpha: 0.7),
          width: inkMode ? 1.0 : 0.8,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(1),
        child: ClipOval(
          child: SizedBox(
            width: size,
            height: size,
            child: ColoredBox(
              color: inkMode
                  ? colors.surface
                  : colors.surfaceContainerHighest.withValues(alpha: 0.5),
              child: image,
            ),
          ),
        ),
      ),
    );
  }
}
