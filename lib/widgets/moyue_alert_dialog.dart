import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';

const Curve _paperSettleCurve = Cubic(0.22, 1.0, 0.36, 1.0);
const Curve _paperEnterOpacityCurve = Interval(0.0, 0.52, curve: Curves.easeOut);

/// Shows a Moyue dialog with the Paper Settle (落纸轻弹) entrance/exit motion:
/// - Paper mode: 280ms gentle lift (+12px -> 0) and scale (0.94 -> 1.0) with
///   front-loaded opacity; 180ms crisp exit (scale 1.0 -> 0.96, +6px drop).
/// - Reduced motion: 150ms cross-fade only.
/// - Ink mode: 0ms instant show/dismiss to prevent e-ink ghosting.
Future<T?> showMoyueDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  String? barrierLabel,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
  Offset? anchorPoint,
}) {
  final inkMode = MoyueMotion.isInkModeOf(context);
  final reduced = moyueReduceMotionOf(context);
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final themes = InheritedTheme.capture(
    from: context,
    to: navigator.context,
  );
  final resolvedBarrierColor =
      barrierColor ??
      DialogTheme.of(context).barrierColor ??
      Colors.black54;
  final resolvedBarrierLabel =
      barrierLabel ??
      MaterialLocalizations.of(context).modalBarrierDismissLabel;

  final forwardDuration = inkMode
      ? Duration.zero
      : reduced
      ? MoyueMotion.reducedFade
      : MoyueMotion.duration(context, const Duration(milliseconds: 280));
  final reverseDuration = inkMode
      ? Duration.zero
      : reduced
      ? MoyueMotion.reducedFade
      : MoyueMotion.duration(context, const Duration(milliseconds: 180));

  return navigator.push<T>(
    _MoyueDialogRoute<T>(
      pageBuilder: (buildContext, _, _) => themes.wrap(
        SafeArea(child: builder(buildContext)),
      ),
      barrierDismissible: barrierDismissible,
      barrierColor: resolvedBarrierColor,
      barrierLabel: resolvedBarrierLabel,
      transitionDuration: forwardDuration,
      reverseTransitionDuration: reverseDuration,
      settings: routeSettings,
      anchorPoint: anchorPoint,
      transitionBuilder: (dialogContext, animation, _, child) {
        if (inkMode) return child;
        if (reduced) {
          return FadeTransition(opacity: animation, child: child);
        }
        return AnimatedBuilder(
          animation: animation,
          child: child,
          builder: (context, builtChild) {
            final value = animation.value.clamp(0.0, 1.0);
            if (value == 1.0) return builtChild!;

            final double opacity;
            final double scale;
            final double dy;
            if (animation.status == AnimationStatus.reverse) {
              final exitT = Curves.easeInCubic.transform(1.0 - value);
              opacity = (1.0 - exitT).clamp(0.0, 1.0);
              scale = 1.0 - 0.04 * exitT;
              dy = 6.0 * exitT;
            } else {
              final motionT = _paperSettleCurve.transform(value);
              opacity = _paperEnterOpacityCurve.transform(value).clamp(0.0, 1.0);
              scale = 0.94 + 0.06 * motionT;
              dy = 12.0 * (1.0 - motionT);
            }

            return Opacity(
              opacity: opacity,
              alwaysIncludeSemantics: true,
              child: Transform.translate(
                offset: Offset(0, dy),
                child: Transform.scale(
                  scale: scale,
                  alignment: const Alignment(0, -0.12),
                  child: builtChild,
                ),
              ),
            );
          },
        );
      },
    ),
  );
}

class _MoyueDialogRoute<T> extends RawDialogRoute<T> {
  _MoyueDialogRoute({
    required super.pageBuilder,
    required super.barrierDismissible,
    required super.barrierColor,
    required super.barrierLabel,
    required super.transitionDuration,
    required this.reverseTransitionDuration,
    required super.transitionBuilder,
    super.settings,
    super.anchorPoint,
  });

  @override
  final Duration reverseTransitionDuration;
}

/// Destructive FilledButton style for high-risk confirmations (delete / clear).
/// Falls back to high-contrast monochrome ink styling in Ink Mode.
ButtonStyle moyueDestructiveButtonStyle(BuildContext context) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final inkMode = theme.extension<MoyueInkTheme>()?.enabled ?? false;
  if (inkMode) {
    return FilledButton.styleFrom(
      elevation: 0,
      backgroundColor: colors.onSurface,
      foregroundColor: colors.surface,
    );
  }
  return FilledButton.styleFrom(
    elevation: 0,
    backgroundColor: colors.error,
    foregroundColor: colors.onError,
  );
}

/// Shared Moyue wide AlertDialog helper with Scheme A footer hierarchy:
/// bold title, relaxed body spacing, and an edge-to-edge stepped footer strip
/// with restrained right-aligned compact actions.
AlertDialog moyueAlertDialog({
  Widget? icon,
  Widget? title,
  required Widget content,
  required List<Widget> actions,
  MainAxisAlignment? actionsAlignment,
  bool scrollable = false,
}) => AlertDialog(
  clipBehavior: Clip.antiAlias,
  icon: icon,
  iconPadding: EdgeInsets.fromLTRB(20, 24, 20, title == null ? 0 : 14),
  title: title,
  titlePadding: EdgeInsets.fromLTRB(20, icon == null ? 24 : 0, 20, 0),
  content: content,
  contentPadding: EdgeInsets.fromLTRB(20, title == null ? 24 : 10, 20, 20),
  actionsPadding: EdgeInsets.zero,
  actions: actions.isEmpty
      ? null
      : [_MoyueDialogFooter(actions: actions, alignment: actionsAlignment)],
  scrollable: scrollable,
);

class _MoyueDialogFooter extends StatelessWidget {
  const _MoyueDialogFooter({
    required this.actions,
    this.alignment,
  });

  final List<Widget> actions;
  final MainAxisAlignment? alignment;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final inkMode = theme.extension<MoyueInkTheme>()?.enabled ?? false;
    final radius = BorderRadius.circular(inkMode ? 4 : 11);

    final footerBg = inkMode
        ? (dark ? moyueInkGrayRamp[2] : moyueInkGrayRamp[14])
        : (dark ? const Color(0xFF202420) : const Color(0xFFF1F0EA));
    final dividerColor = inkMode
        ? colors.onSurface
        : (dark
            ? Colors.white.withValues(alpha: 0.08)
            : colors.onSurface.withValues(alpha: 0.08));

    final secondaryStyle = TextButton.styleFrom(
      minimumSize: const Size(68, 38),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      foregroundColor: inkMode
          ? colors.onSurface
          : (dark ? const Color(0xFFB8C0B7) : const Color(0xFF5D655E)),
      overlayColor: colors.onSurface.withValues(alpha: dark ? 0.08 : 0.06),
      textStyle: theme.textTheme.labelLarge?.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w600,
      ),
      shape: RoundedRectangleBorder(borderRadius: radius),
    );

    final primaryStyle = FilledButton.styleFrom(
      elevation: 0,
      minimumSize: const Size(78, 38),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      textStyle: theme.textTheme.labelLarge?.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w600,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: inkMode ? BorderSide(color: colors.onSurface) : BorderSide.none,
      ),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: footerBg,
        border: Border(top: BorderSide(color: dividerColor, width: 1)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        child: SizedBox(
          width: double.infinity,
          child: TextButtonTheme(
            data: TextButtonThemeData(style: secondaryStyle),
            child: FilledButtonTheme(
              data: FilledButtonThemeData(style: primaryStyle),
              child: OverflowBar(
                alignment: alignment ?? MainAxisAlignment.end,
                spacing: 8,
                overflowSpacing: 8,
                overflowAlignment: OverflowBarAlignment.end,
                children: actions,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
