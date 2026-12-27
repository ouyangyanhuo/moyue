import 'package:material_ui/material_ui.dart';

Widget buildEmptyCollection(
  BuildContext context, {
  required String title,
  required String description,
  required Widget icon,
  required String label,
  required VoidCallback? onPressed,
  Key? actionKey,
  Widget? extraActions,
  double horizontalInset = 22,
  double bottomInset = 120,
}) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  return Padding(
    padding: EdgeInsets.fromLTRB(
      horizontalInset,
      28,
      horizontalInset,
      bottomInset,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 32,
          height: 2,
          decoration: BoxDecoration(
            color: colors.outlineVariant,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(height: 18),
        Text(title, style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Text(
            description,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
        SizedBox(height: extraActions == null ? 22 : 24),
        OutlinedButton.icon(
          key: actionKey,
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            side: BorderSide(color: colors.outlineVariant),
          ),
          icon: icon,
          label: Text(label),
        ),
        if (extraActions != null) ...[const SizedBox(height: 12), extraActions],
      ],
    ),
  );
}
