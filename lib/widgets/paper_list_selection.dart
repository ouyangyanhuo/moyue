import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';

/// Paper-native selectable list row.
///
/// Avoids saturated rounded accent pills (which clash with paper surfaces and
/// turn loud red/pink under warm wallpapers) by using a quiet neutral ink wash,
/// a crisp 2.5px left ink bar when selected, and an opaque lifted paper sheet
/// during drag feedback.
class PaperSelectableRow extends StatelessWidget {
  const PaperSelectableRow({
    required this.selected,
    required this.child,
    this.dropTarget = false,
    this.elevated = false,
    this.onTap,
    this.onLongPress,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
    super.key,
  });

  final bool selected;
  final bool dropTarget;
  final bool elevated;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final inkMode = theme.extension<MoyueInkTheme>()?.enabled ?? false;

    final Color fillColor;
    if (elevated) {
      fillColor = dark || inkMode
          ? colors.surfaceContainer
          : colors.surfaceContainerLowest;
    } else if (dropTarget) {
      fillColor = inkMode
          ? colors.surfaceContainerHigh
          : colors.onSurface.withValues(alpha: dark ? 0.13 : 0.075);
    } else if (selected) {
      fillColor = inkMode
          ? colors.surfaceContainerHigh
          : colors.onSurface.withValues(alpha: dark ? 0.085 : 0.048);
    } else {
      fillColor = Colors.transparent;
    }

    final BorderSide borderSide;
    if (elevated) {
      borderSide = BorderSide(color: colors.outlineVariant, width: 0.8);
    } else if (dropTarget) {
      borderSide = BorderSide(
        color: colors.onSurface.withValues(alpha: 0.34),
        width: 1,
      );
    } else {
      borderSide = BorderSide.none;
    }

    final radius = BorderRadius.circular(elevated ? 10 : 8);

    return Material(
      color: fillColor,
      elevation: elevated ? 5 : 0,
      shadowColor: Colors.black.withValues(alpha: 0.14),
      shape: RoundedRectangleBorder(borderRadius: radius, side: borderSide),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: radius,
        child: Stack(
          children: [
            if (selected && !elevated)
              Positioned(
                left: 0,
                top: 10,
                bottom: 10,
                child: Container(
                  width: 2.5,
                  decoration: BoxDecoration(
                    color: colors.onSurface.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            Padding(padding: padding, child: child),
          ],
        ),
      ),
    );
  }
}

/// Restrained ink-on-paper selection mark shown in multi-select mode.
class PaperSelectionMark extends StatelessWidget {
  const PaperSelectionMark({required this.selected, super.key});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: moyueMotionDuration(context, const Duration(milliseconds: 140)),
      width: 19,
      height: 19,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? colors.onSurface : Colors.transparent,
        border: Border.all(
          color: selected
              ? colors.onSurface
              : colors.outlineVariant.withValues(alpha: 0.9),
          width: 1.2,
        ),
      ),
      child: selected
          ? Icon(Icons.check_rounded, size: 12.5, color: colors.surface)
          : null,
    );
  }
}
