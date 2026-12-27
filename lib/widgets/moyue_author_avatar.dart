import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';

/// Circular author avatar rendered from the bundled WebP asset.
class MoyueAuthorAvatar extends StatelessWidget {
  const MoyueAuthorAvatar({this.size = 52, super.key});

  static const String assetPath = 'assets/images/author_avatar.webp';

  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = theme.extension<MoyueInkTheme>()?.enabled ?? false;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodeWidth = (size * dpr).round().clamp(64, 512);

    final image = Image.asset(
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
