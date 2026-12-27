import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/widgets/moyue_create_menu.dart';

/// 与“新建或导入”入口一致的 Material 底部弹层。
///
/// 弹层只返回用户选择，实际的移动、分享或删除会在弹层完全关闭后执行，
/// 避免操作过程中继续持有即将销毁的 sheet context。
class MoyueMenuAction<T> {
  const MoyueMenuAction({
    required this.value,
    required this.label,
    required this.icon,
    this.destructive = false,
    this.indentLevel = 0,
  });

  final T value;
  final String label;
  final IconData icon;
  final bool destructive;
  final int indentLevel;
}

Future<T?> showMoyueActionMenu<T>({
  required BuildContext context,
  required List<MoyueMenuAction<T>> actions,
  String? title,
  String? message,
  Rect? anchorRect,
  bool enableDrag = false,
}) {
  Widget buildContent(BuildContext sheetContext) => Builder(
    builder: (context) {
      final theme = Theme.of(context);
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 8),
          children: [
            if (title != null || message != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (title != null)
                      Text(title, style: theme.textTheme.titleLarge),
                    if (title != null && message != null)
                      const SizedBox(height: 4),
                    if (message != null)
                      Text(
                        message,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            for (var index = 0; index < actions.length; index++)
              MoyueStaggeredFadeItem(
                index: index,
                child: Padding(
                  padding: EdgeInsets.only(
                    left: actions[index].indentLevel.clamp(0, 5) * 14.0,
                  ),
                  child: ListTile(
                    leading: Icon(
                      actions[index].icon,
                      color: actions[index].destructive
                          ? theme.colorScheme.error
                          : null,
                    ),
                    title: Text(
                      actions[index].label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: actions[index].destructive
                          ? TextStyle(color: theme.colorScheme.error)
                          : null,
                    ),
                    onTap: () =>
                        moyuePopCurrentRoute(context, actions[index].value),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );

  if (anchorRect != null && MoyueMotion.isDesktopLayout(context)) {
    return showMoyueAnchoredMenu<T>(
      context: context,
      anchorRect: anchorRect,
      width: 300,
      builder: buildContent,
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: Colors.transparent,
    useSafeArea: false,
    isScrollControlled: true,
    enableDrag: enableDrag,
    isDismissible: true,
    sheetAnimationStyle: moyueSheetAnimationStyle(context),
    builder: (sheetContext) =>
        MoyueMaterialSheet(child: buildContent(sheetContext)),
  );
}
