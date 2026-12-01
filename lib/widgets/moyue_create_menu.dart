import 'package:flutter/material.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';

enum MoyueCreateAction { markdown, folder, import }

/// 新增菜单与拖拽目标共用的 Material Sheet 表面。
class MoyueMaterialSheet extends StatelessWidget {
  const MoyueMaterialSheet({
    required this.child,
    this.expand = false,
    super.key,
  });

  final Widget child;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = theme.extension<MoyueInkTheme>()?.enabled ?? false;
    return Material(
      color: inkMode ? colors.surface : colors.surfaceContainerLow,
      elevation: inkMode ? 0 : 2,
      shadowColor: Colors.black.withValues(alpha: 0.12),
      clipBehavior: Clip.antiAlias,
      shape: inkMode
          ? Border(top: BorderSide(color: colors.onSurface, width: 1.2))
          : const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          children: [
            if (!inkMode)
              Container(
                width: 34,
                height: 4,
                margin: const EdgeInsets.only(top: 10, bottom: 8),
                decoration: BoxDecoration(
                  color: colors.onSurfaceVariant.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(99),
                ),
              )
            else
              const SizedBox(height: 8),
            if (expand) Expanded(child: child) else child,
          ],
        ),
      ),
    );
  }
}

/// 首页与文件夹页共用的 Material 新增面板。
Future<MoyueCreateAction?> showMoyueCreateMenu({
  required BuildContext context,
}) => showModalBottomSheet<MoyueCreateAction>(
  context: context,
  backgroundColor: Colors.transparent,
  useSafeArea: false,
  enableDrag: false,
  isDismissible: true,
  sheetAnimationStyle: moyueSheetAnimationStyle(context),
  builder: (sheetContext) => MoyueMaterialSheet(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: const Icon(Icons.note_add_outlined),
          title: Text(context.l10n.newMarkdown),
          onTap: () =>
              moyuePopCurrentRoute(sheetContext, MoyueCreateAction.markdown),
        ),
        ListTile(
          leading: const Icon(Icons.create_new_folder_outlined),
          title: Text(context.l10n.newFolder),
          onTap: () =>
              moyuePopCurrentRoute(sheetContext, MoyueCreateAction.folder),
        ),
        ListTile(
          leading: const Icon(Icons.file_open_outlined),
          title: Text(context.l10n.importFileOrPackage),
          trailing: IconButton(
            icon: const Icon(Icons.error_outline_rounded),
            tooltip: context.l10n.supportedFileFormats,
            onPressed: () => _showImportHelp(sheetContext),
          ),
          onTap: () =>
              moyuePopCurrentRoute(sheetContext, MoyueCreateAction.import),
        ),
        const SizedBox(height: 8),
      ],
    ),
  ),
);

Future<void> _showImportHelp(BuildContext context) => showDialog<void>(
  context: context,
  builder: (dialogContext) => AlertDialog(
    title: Text(context.l10n.supportedFiles),
    content: Text(context.l10n.supportedFilesDescription),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(dialogContext),
        child: Text(context.l10n.gotIt),
      ),
    ],
  ),
);
