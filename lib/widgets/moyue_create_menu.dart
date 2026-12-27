import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/display/moyue_responsive.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/widgets/moyue_alert_dialog.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';

enum MoyueCreateAction { markdown, folder, import }

Future<String?> showNewFolderDialog(BuildContext context) {
  final l10n = context.l10n;
  var name = '';
  return showMoyueDialog<String>(
    context: context,
    builder: (context) {
      void submit(String text) {
        final value = text.trim();
        if (value.isNotEmpty) Navigator.pop(context, value);
      }

      return moyueAlertDialog(
        title: Text(l10n.newFolder),
        content: TextField(
          autofocus: true,
          maxLength: 80,
          decoration: InputDecoration(hintText: l10n.folderName),
          onChanged: (value) => name = value,
          onSubmitted: submit,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.cancel),
          ),
          FilledButton(onPressed: () => submit(name), child: Text(l10n.create)),
        ],
      );
    },
  );
}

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
    final isWide = MoyueLayoutMetrics.of(context).isWide;
    final surface = Material(
      color: inkMode ? colors.surface : colors.surfaceContainerLow,
      elevation: inkMode ? 0 : (isWide ? 6 : 2),
      shadowColor: Colors.black.withValues(alpha: isWide ? 0.18 : 0.12),
      clipBehavior: Clip.antiAlias,
      shape: inkMode
          ? (isWide
                ? RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(4),
                    side: BorderSide(color: colors.onSurface, width: 1.2),
                  )
                : Border(top: BorderSide(color: colors.onSurface, width: 1.2)))
          : RoundedRectangleBorder(
              borderRadius: isWide
                  ? BorderRadius.circular(28)
                  : const BorderRadius.vertical(top: Radius.circular(28)),
              side: isWide
                  ? BorderSide(
                      color: colors.outlineVariant.withValues(alpha: 0.45),
                      width: 0.8,
                    )
                  : BorderSide.none,
            ),
      child: SafeArea(
        top: false,
        bottom: !isWide,
        child: Column(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          children: [
            if (!inkMode)
              SizedBox(
                key: const ValueKey('moyue-sheet-drag-handle'),
                width: double.infinity,
                height: 24,
                child: Center(
                  child: Container(
                    width: 34,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colors.onSurfaceVariant.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
              )
            else
              const SizedBox(
                key: ValueKey('moyue-sheet-drag-handle'),
                width: double.infinity,
                height: 14,
              ),
            if (expand) Expanded(child: child) else child,
          ],
        ),
      ),
    );
    if (!isWide) return surface;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset + 14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: MoyueLayoutMetrics.modalSheetMaxWidth,
        ),
        child: surface,
      ),
    );
  }
}

/// 首页与文件夹页共用的 Material 新增面板。
Future<MoyueCreateAction?> showMoyueCreateMenu({
  required BuildContext context,
  Rect? anchorRect,
}) {
  if (anchorRect != null && MoyueMotion.isDesktopLayout(context)) {
    return showMoyueAnchoredMenu<MoyueCreateAction>(
      context: context,
      anchorRect: anchorRect,
      builder: (sheetContext) => _CreateMenuItems(sheetContext: sheetContext),
    );
  }
  return showModalBottomSheet<MoyueCreateAction>(
    context: context,
    backgroundColor: Colors.transparent,
    useSafeArea: false,
    enableDrag: false,
    isDismissible: true,
    sheetAnimationStyle: moyueSheetAnimationStyle(context),
    builder: (sheetContext) => MoyueMaterialSheet(
      child: _CreateMenuItems(sheetContext: sheetContext),
    ),
  );
}

/// 桌面端自触发控件边角展开的不透明浮层面板，关闭后焦点自动回退。
Future<T?> showMoyueAnchoredMenu<T>({
  required BuildContext context,
  required Rect anchorRect,
  required WidgetBuilder builder,
  double width = 280,
}) {
  final inkMode = MoyueMotion.isInkModeOf(context);
  final reduced = moyueReduceMotionOf(context);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: 0.14),
    transitionDuration: inkMode
        ? Duration.zero
        : reduced
        ? MoyueMotion.reducedFade
        : MoyueMotion.duration(context, const Duration(milliseconds: 360)),
    pageBuilder: (dialogContext, _, _) {
      final screen = MediaQuery.sizeOf(dialogContext);
      final padding = MediaQuery.paddingOf(dialogContext);
      final openLeft = anchorRect.center.dx > screen.width / 2;
      final openUp = anchorRect.center.dy > screen.height / 2;
      final left = openLeft
          ? (anchorRect.right - width).clamp(12.0, screen.width - width - 12.0)
          : anchorRect.left.clamp(12.0, screen.width - width - 12.0);
      final top = openUp
          ? null
          : (anchorRect.bottom + 8).clamp(
              padding.top + 12.0,
              screen.height - 160.0,
            );
      final bottom = openUp
          ? (screen.height - anchorRect.top + 8).clamp(
              padding.bottom + 12.0,
              screen.height - 160.0,
            )
          : null;
      final theme = Theme.of(dialogContext);
      final colors = theme.colorScheme;
      final surfaceColor = inkMode
          ? colors.surface
          : colors.surfaceContainerLow;
      return Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            bottom: bottom,
            width: width,
            child: Material(
              color: surfaceColor,
              elevation: inkMode ? 0 : 8,
              shadowColor: Colors.black.withValues(alpha: 0.16),
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(inkMode ? 4 : 20),
                side: BorderSide(
                  color: inkMode
                      ? colors.onSurface
                      : colors.outlineVariant.withValues(alpha: 0.65),
                  width: inkMode ? 1.1 : 0.8,
                ),
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: screen.height * 0.65),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: builder(dialogContext),
                ),
              ),
            ),
          ),
        ],
      );
    },
    transitionBuilder: (dialogContext, animation, _, child) {
      if (inkMode) return child;
      if (reduced) return FadeTransition(opacity: animation, child: child);
      final screen = MediaQuery.sizeOf(dialogContext);
      final openLeft = anchorRect.center.dx > screen.width / 2;
      final openUp = anchorRect.center.dy > screen.height / 2;
      final alignment = Alignment(openLeft ? 1 : -1, openUp ? 1 : -1);
      final curved = CurvedAnimation(
        parent: animation,
        curve: MoyueMotion.continuityCurve,
        reverseCurve: MoyueMotion.continuityCurve.flipped,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          alignment: alignment,
          scale: Tween<double>(begin: 0.84, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _CreateMenuItems extends StatelessWidget {
  const _CreateMenuItems({required this.sheetContext});

  final BuildContext sheetContext;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      MoyueStaggeredFadeItem(
        index: 0,
        child: ListTile(
          leading: const Icon(Icons.note_add_outlined),
          title: Text(context.l10n.newMarkdown),
          onTap: () =>
              moyuePopCurrentRoute(sheetContext, MoyueCreateAction.markdown),
        ),
      ),
      MoyueStaggeredFadeItem(
        index: 1,
        child: ListTile(
          leading: const Icon(Icons.create_new_folder_outlined),
          title: Text(context.l10n.newFolder),
          onTap: () =>
              moyuePopCurrentRoute(sheetContext, MoyueCreateAction.folder),
        ),
      ),
      MoyueStaggeredFadeItem(
        index: 2,
        child: ListTile(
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
      ),
      const SizedBox(height: 8),
    ],
  );
}

Future<void> _showImportHelp(BuildContext context) => showMoyueDialog<void>(
  context: context,
  builder: (dialogContext) => moyueAlertDialog(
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
