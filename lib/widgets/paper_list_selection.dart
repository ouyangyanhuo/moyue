import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';

/// Paper-native selectable list row.
///
/// Unselected rows rest directly on the page paper. Selected rows become
/// distinct, crisp paper slips with a quiet ink border and a clean outer
/// vertical margin so consecutive selected items never bleed together.
class PaperSelectableRow extends StatelessWidget {
  const PaperSelectableRow({
    required this.selected,
    required this.child,
    this.dropTarget = false,
    this.elevated = false,
    this.ghost = false,
    this.onTap,
    this.onLongPress,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
    super.key,
  });

  final bool selected;
  final bool dropTarget;
  final bool elevated;
  final bool ghost;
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
    if (ghost) {
      fillColor = Colors.transparent;
    } else if (elevated) {
      fillColor = dark || inkMode
          ? colors.surfaceContainerHigh
          : colors.surfaceContainerLowest;
    } else if (dropTarget) {
      fillColor = inkMode
          ? colors.surfaceContainerHigh
          : dark
          ? colors.surfaceContainerHigh
          : colors.surfaceContainerLowest;
    } else if (selected) {
      fillColor = inkMode
          ? colors.surfaceContainerHigh
          : dark
          ? colors.surfaceContainerHigh
          : colors.surfaceContainerLowest;
    } else {
      fillColor = Colors.transparent;
    }

    final BorderSide borderSide;
    if (ghost) {
      borderSide = BorderSide.none;
    } else if (dropTarget) {
      borderSide = BorderSide(
        color: inkMode
            ? colors.onSurface
            : colors.onSurface.withValues(alpha: dark ? 0.48 : 0.42),
        width: 1.2,
      );
    } else if (selected || elevated) {
      borderSide = BorderSide(
        color: inkMode
            ? colors.onSurface
            : colors.onSurface.withValues(alpha: dark ? 0.20 : 0.15),
        width: inkMode ? 1.1 : 0.85,
      );
    } else {
      borderSide = BorderSide.none;
    }

    final radius = BorderRadius.circular(inkMode ? 4 : 12);

    final content = Padding(padding: padding, child: child);
    return Padding(
      padding: elevated
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(vertical: 3),
      child: Material(
        animationDuration: elevated
            ? Duration.zero
            : moyueMotionDuration(
                context,
                const Duration(milliseconds: 180),
              ),
        color: fillColor,
        elevation: elevated && !inkMode ? 5 : 0,
        shadowColor: Colors.black.withValues(alpha: 0.14),
        shape: RoundedRectangleBorder(borderRadius: radius, side: borderSide),
        clipBehavior: Clip.antiAlias,
        child: elevated
            ? content
            : InkWell(
                onTap: onTap,
                onLongPress: onLongPress,
                borderRadius: radius,
                child: content,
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
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    final duration = inkMode
        ? Duration.zero
        : reduced
        ? MoyueMotion.reducedFade
        : MoyueMotion.duration(context, const Duration(milliseconds: 180));
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: inkMode || reduced ? 1.0 : 0.78, end: 1.0),
      duration: duration,
      curve: MoyueMotion.continuityCurve,
      builder: (context, enterScale, child) => Transform.scale(
        scale: enterScale,
        child: child,
      ),
      child: AnimatedContainer(
        duration: duration,
        curve: MoyueMotion.inPlaceCurve,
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
        child: AnimatedScale(
          scale: selected ? 1.0 : 0.0,
          duration: inkMode || reduced ? Duration.zero : duration,
          curve: MoyueMotion.continuityCurve,
          child: selected
              ? Icon(Icons.check_rounded, size: 12.5, color: colors.surface)
              : const SizedBox.shrink(),
        ),
      ),
    );
  }
}
