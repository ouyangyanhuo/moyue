import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

/// Shared Ink Mode bottom reading status footer used by both Document and RSS
/// article readers.
class MoyueInkReaderFooter extends StatelessWidget {
  const MoyueInkReaderFooter({
    required this.title,
    required this.progress,
    this.badge,
    this.formatProgress,
    this.surfaceColor,
    this.borderColor,
    this.foregroundColor,
    this.mutedColor,
    super.key,
  });

  final String title;
  final ValueListenable<double> progress;
  final String? badge;
  final String Function(int percent)? formatProgress;
  final Color? surfaceColor;
  final Color? borderColor;
  final Color? foregroundColor;
  final Color? mutedColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bg = surfaceColor ?? colors.surface;
    final line = borderColor ?? colors.outlineVariant;
    final fg = foregroundColor ?? colors.onSurface;
    final muted = mutedColor ?? colors.onSurfaceVariant;
    final labelStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: 11.5,
      color: muted,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Material(
      color: bg,
      elevation: 0,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: line, width: 0.7)),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 30,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: labelStyle,
                    ),
                  ),
                  if (badge != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      badge!,
                      style: labelStyle?.copyWith(
                        color: fg,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(width: 12),
                  ValueListenableBuilder<double>(
                    valueListenable: progress,
                    builder: (context, value, _) {
                      final percent = (value * 100).round().clamp(0, 100);
                      final text = formatProgress != null
                          ? formatProgress!(percent)
                          : '$percent%';
                      return Text(text, style: labelStyle);
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
