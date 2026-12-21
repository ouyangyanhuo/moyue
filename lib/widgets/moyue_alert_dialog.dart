import 'package:flutter/material.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';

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

/// Shared Moyue wide AlertDialog helper with balanced 3-layer hierarchy:
/// bold title, relaxed body spacing, and full-width equal-split action buttons
/// when showing 1–2 actions (falling back cleanly for 3+ actions).
AlertDialog moyueAlertDialog({
  Widget? icon,
  Widget? title,
  required Widget content,
  required List<Widget> actions,
  MainAxisAlignment? actionsAlignment,
  bool scrollable = false,
}) {
  final useEqualBar = actions.isNotEmpty && actions.length <= 2;
  return AlertDialog(
    icon: icon,
    iconPadding: EdgeInsets.fromLTRB(20, 24, 20, title == null ? 0 : 14),
    title: title,
    titlePadding: EdgeInsets.fromLTRB(20, icon == null ? 24 : 0, 20, 0),
    content: content,
    contentPadding: EdgeInsets.fromLTRB(20, title == null ? 24 : 10, 20, 24),
    actions: useEqualBar ? [_MoyueDialogActionBar(actions: actions)] : actions,
    actionsAlignment: useEqualBar ? MainAxisAlignment.center : actionsAlignment,
    scrollable: scrollable,
  );
}

class _MoyueDialogActionBar extends StatelessWidget {
  const _MoyueDialogActionBar({required this.actions});

  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final inkMode = theme.extension<MoyueInkTheme>()?.enabled ?? false;
    final radius = BorderRadius.circular(inkMode ? 4 : 13);

    final secondaryStyle = TextButton.styleFrom(
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      foregroundColor: colors.onSurface,
      backgroundColor: inkMode
          ? colors.surface
          : colors.onSurface.withValues(alpha: dark ? 0.09 : 0.065),
      textStyle: theme.textTheme.labelLarge?.copyWith(
        fontSize: 14.5,
        fontWeight: FontWeight.w600,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(
          color: inkMode
              ? colors.onSurface
              : colors.onSurface.withValues(alpha: dark ? 0.12 : 0.09),
          width: 1,
        ),
      ),
    );

    final primaryStyle = FilledButton.styleFrom(
      elevation: 0,
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      textStyle: theme.textTheme.labelLarge?.copyWith(
        fontSize: 14.5,
        fontWeight: FontWeight.w600,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: inkMode ? BorderSide(color: colors.onSurface) : BorderSide.none,
      ),
    );

    return SizedBox(
      width: double.infinity,
      child: TextButtonTheme(
        data: TextButtonThemeData(style: secondaryStyle),
        child: FilledButtonTheme(
          data: FilledButtonThemeData(style: primaryStyle),
          child: Row(
            children: [
              for (var i = 0; i < actions.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(child: actions[i]),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
