import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

/// Unified Liquid Glass / Ink Mode capsule surface.
///
/// Renders a crisp high-contrast bordered card in Ink Mode and a steady-frost
/// [prism.LiquidGlass] pill with automatic [MoyueGlassMotionHold] integration
/// in normal mode, consolidating repeated ink-vs-glass boilerplate across pages.
class MoyueGlassSurface extends StatelessWidget {
  const MoyueGlassSurface({
    required this.child,
    required this.height,
    this.inkHeight,
    this.width,
    this.borderRadius,
    this.inkBorderRadius = 6.0,
    this.inkBorderWidth = 1.1,
    this.inkColor,
    this.inkBorderColor,
    this.style,
    this.holdMargin = EdgeInsets.zero,
    this.fallbackWidth = 220.0,
    this.steadyFrost = true,
    this.wrapInkMaterial = true,
    this.wrapGlassMaterial = false,
    this.repaintBoundary = false,
    this.inkMode,
    super.key,
  });

  final Widget child;
  final double height;
  final double? inkHeight;
  final double? width;
  final double? borderRadius;
  final double inkBorderRadius;
  final double inkBorderWidth;
  final Color? inkColor;
  final Color? inkBorderColor;
  final prism.LiquidGlassStyle? style;
  final EdgeInsets holdMargin;
  final double fallbackWidth;
  final bool steadyFrost;
  final bool wrapInkMaterial;
  final bool wrapGlassMaterial;
  final bool repaintBoundary;
  final bool? inkMode;

  @override
  Widget build(BuildContext context) {
    final isInk = inkMode ?? MoyueMotion.isInkModeOf(context);
    final colors = Theme.of(context).colorScheme;
    if (isInk) {
      final h = inkHeight ?? height;
      final radius = BorderRadius.circular(inkBorderRadius);
      final bg = inkColor ?? colors.surface;
      final border = inkBorderColor ?? colors.onSurface;
      if (wrapInkMaterial) {
        return Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(color: border, width: inkBorderWidth),
          ),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(width: width, height: h, child: child),
        );
      }
      return Container(
        width: width,
        height: h,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: radius,
          border: Border.all(color: border, width: inkBorderWidth),
        ),
        child: child,
      );
    }

    final radius = BorderRadius.circular(borderRadius ?? height * 0.5);
    final ancestorHold = MoyueGlassMotionHold.of(context);
    final resolvedStyle = style ?? moyuePrismRegularStyle(context);

    Widget content = wrapGlassMaterial
        ? Material(
            color: Colors.transparent,
            borderRadius: radius,
            clipBehavior: Clip.antiAlias,
            child: child,
          )
        : ClipRRect(borderRadius: radius, child: child);
    if (repaintBoundary) {
      content = RepaintBoundary(child: content);
    }

    if (width != null) {
      return SizedBox(
        width: width,
        height: height,
        child: prism.LiquidGlass(
          style: resolvedStyle,
          borderRadius: radius,
          hold: MoyueGlassMotionHold.resolveRect(
            size: Size(width!, height),
            localMargin: holdMargin,
            ancestorMargin: ancestorHold,
          ),
          steadyFrost: steadyFrost,
          child: content,
        ),
      );
    }

    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final resolvedWidth = constraints.hasBoundedWidth
              ? constraints.maxWidth
              : fallbackWidth;
          return prism.LiquidGlass(
            style: resolvedStyle,
            borderRadius: radius,
            hold: MoyueGlassMotionHold.resolveRect(
              size: Size(resolvedWidth, height),
              localMargin: holdMargin,
              ancestorMargin: ancestorHold,
            ),
            steadyFrost: steadyFrost,
            child: content,
          );
        },
      ),
    );
  }
}
