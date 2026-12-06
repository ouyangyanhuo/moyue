import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/widgets/moyue_create_menu.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';

/// 移动操作的目标位置：首页根目录（[folder] 为 null）或某个根文件夹下的指定逻辑路径。
class MoveDestination {
  const MoveDestination.library() : folder = null, logicalPath = '';
  const MoveDestination.folder(this.folder, {this.logicalPath = ''});

  final LibraryFolder? folder;
  final String logicalPath;

  bool get isLibrary => folder == null;

  @override
  bool operator ==(Object other) =>
      other is MoveDestination &&
      folder?.id == other.folder?.id &&
      logicalPath == other.logicalPath;

  @override
  int get hashCode => Object.hash(folder?.id, logicalPath);
}

/// 首页与文件夹页共用的可钻取层级目录选择器。
///
/// 默认从「阅读首页」层级打开，每行仅展示当前层级的单个文件夹名称（全宽可折行，
/// 不拼接父路径），底部主按钮一键确认移到当前浏览位置。
Future<MoveDestination?> showMoveDestinationSheet({
  required BuildContext context,
  required List<LibraryFolder> initialFolders,
  required bool Function(MoveDestination destination) canMoveTo,
  required bool Function(LibraryFolder root, String logicalPath)
  isBlockedSubtree,
  Future<List<LibraryFolder>> Function()? loadFolders,
}) {
  final isDesktop = MoyueMotion.isDesktopLayout(context);
  if (isDesktop) {
    final inkMode = MoyueMotion.isInkModeOf(context);
    return showDialog<MoveDestination>(
      context: context,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        return Dialog(
          backgroundColor: inkMode
              ? colors.surface
              : colors.surfaceContainerLow,
          elevation: inkMode ? 0 : 6,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(inkMode ? 4 : 22),
            side: BorderSide(
              color: inkMode
                  ? colors.onSurface
                  : colors.outlineVariant.withValues(alpha: 0.65),
              width: inkMode ? 1.1 : 0.7,
            ),
          ),
          child: SizedBox(
            width: 420,
            height: 540,
            child: _MoveDestinationSheetBody(
              initialFolders: initialFolders,
              canMoveTo: canMoveTo,
              isBlockedSubtree: isBlockedSubtree,
              loadFolders: loadFolders,
              showCloseButton: true,
            ),
          ),
        );
      },
    );
  }

  return showModalBottomSheet<MoveDestination>(
    context: context,
    backgroundColor: Colors.transparent,
    useSafeArea: false,
    isScrollControlled: true,
    enableDrag: true,
    isDismissible: true,
    sheetAnimationStyle: moyueSheetAnimationStyle(context),
    builder: (sheetContext) {
      final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.74;
      return SizedBox(
        height: maxHeight,
        child: MoyueMaterialSheet(
          expand: true,
          child: _MoveDestinationSheetBody(
            initialFolders: initialFolders,
            canMoveTo: canMoveTo,
            isBlockedSubtree: isBlockedSubtree,
            loadFolders: loadFolders,
            showCloseButton: false,
          ),
        ),
      );
    },
  );
}

class _MoveDestinationSheetBody extends StatefulWidget {
  const _MoveDestinationSheetBody({
    required this.initialFolders,
    required this.canMoveTo,
    required this.isBlockedSubtree,
    this.loadFolders,
    required this.showCloseButton,
  });

  final List<LibraryFolder> initialFolders;
  final bool Function(MoveDestination destination) canMoveTo;
  final bool Function(LibraryFolder root, String logicalPath) isBlockedSubtree;
  final Future<List<LibraryFolder>> Function()? loadFolders;
  final bool showCloseButton;

  @override
  State<_MoveDestinationSheetBody> createState() =>
      _MoveDestinationSheetBodyState();
}

class _MoveDestinationSheetBodyState extends State<_MoveDestinationSheetBody> {
  late List<LibraryFolder> _folders;
  String? _currentRootId;
  String _currentSubPath = '';
  bool _creatingFolder = false;

  @override
  void initState() {
    super.initState();
    _folders = List<LibraryFolder>.of(widget.initialFolders);
    _refreshFolders();
  }

  Future<void> _refreshFolders() async {
    try {
      final loader =
          widget.loadFolders ?? MoyueStorageService.instance.loadFolders;
      final loaded = await loader();
      if (!mounted || loaded.isEmpty) return;
      setState(() => _folders = loaded);
    } on Object {
      // Keep initialFolders already displayed on screen.
    }
  }

  LibraryFolder? get _currentRoot {
    final id = _currentRootId;
    if (id == null) return null;
    for (final folder in _folders) {
      if (folder.id == id) return folder;
    }
    return null;
  }

  MoveDestination get _currentDestination {
    final root = _currentRoot;
    if (root == null) return const MoveDestination.library();
    return MoveDestination.folder(root, logicalPath: _currentSubPath);
  }

  String _currentTitle(BuildContext context) {
    final root = _currentRoot;
    if (root == null) return context.l10n.readingHome;
    if (_currentSubPath.isEmpty) return root.name;
    return _currentSubPath.split('/').last;
  }

  String? _breadcrumbText(BuildContext context) {
    final root = _currentRoot;
    if (root == null) return null;
    if (_currentSubPath.isEmpty) return context.l10n.readingHome;
    final parts = _currentSubPath.split('/');
    final ancestors = parts.length > 1
        ? parts.sublist(0, parts.length - 1)
        : const <String>[];
    return [context.l10n.readingHome, root.name, ...ancestors].join(' / ');
  }

  void _goUp() {
    if (_currentRootId == null) return;
    setState(() {
      if (_currentSubPath.isEmpty) {
        _currentRootId = null;
      } else {
        final slash = _currentSubPath.lastIndexOf('/');
        _currentSubPath = slash < 0 ? '' : _currentSubPath.substring(0, slash);
      }
    });
  }

  List<String> _directChildSubdirs(LibraryFolder folder, String prefixPath) {
    final prefix = prefixPath.isEmpty
        ? const <String>[]
        : prefixPath.split('/');
    final names = <String>{};

    void consider(List<String> segments) {
      if (segments.length <= prefix.length) return;
      for (var i = 0; i < prefix.length; i++) {
        if (segments[i] != prefix[i]) return;
      }
      names.add(segments[prefix.length]);
    }

    for (final path in folder.subfolderPaths) {
      final segments = path
          .split('/')
          .where((part) => part.isNotEmpty)
          .toList(growable: false);
      consider(segments);
    }
    for (final document in folder.documents) {
      final logicalPath = document.logicalPath;
      if (logicalPath == null || !logicalPath.contains('/')) continue;
      final dirPath = logicalPath.substring(0, logicalPath.lastIndexOf('/'));
      final segments = dirPath
          .split('/')
          .where((part) => part.isNotEmpty)
          .toList(growable: false);
      consider(segments);
    }
    final sorted = names.toList()..sort();
    return sorted;
  }

  Future<void> _createFolderHere() async {
    if (_creatingFolder) return;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _PickerFolderNameDialog(
        title: context.l10n.newFolder,
        actionLabel: context.l10n.create,
      ),
    );
    if (name == null || !mounted) return;
    setState(() => _creatingFolder = true);
    try {
      final root = _currentRoot;
      final loader = widget.loadFolders ?? MoyueStorageService.instance.loadFolders;
      if (root == null) {
        final beforeIds = {for (final f in _folders) f.id};
        await MoyueStorageService.instance.createFolder(name);
        final updated = await loader();
        if (!mounted) return;
        LibraryFolder? created;
        for (final folder in updated) {
          if (!beforeIds.contains(folder.id)) {
            created = folder;
            break;
          }
        }
        setState(() {
          if (updated.isNotEmpty) _folders = updated;
          if (created != null) {
            _currentRootId = created.id;
            _currentSubPath = '';
          }
        });
      } else {
        await MoyueStorageService.instance.createSubfolder(
          rootFolder: root,
          parentPath: _currentSubPath,
          name: name,
        );
        final createdPath = _currentSubPath.isEmpty
            ? name.trim()
            : '$_currentSubPath/${name.trim()}';
        final updated = await loader();
        if (!mounted) return;
        setState(() {
          if (updated.isNotEmpty) _folders = updated;
          _currentSubPath = createdPath;
        });
      }
    } on Object catch (error, stack) {
      logMoyueFailure('Create folder in move picker', error, stack);
      if (mounted) {
        showMoyueSnackBar(
          context,
          context.l10n.folderCreateFailed(
            documentFailureMessage(context, error),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _creatingFolder = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    final inkMode = theme.extension<MoyueInkTheme>()?.enabled ?? false;

    final currentRoot = _currentRoot;
    final destination = _currentDestination;
    final canMoveHere = widget.canMoveTo(destination);
    final breadcrumb = _breadcrumbText(context);
    final dividerColor = inkMode
        ? colors.onSurface.withValues(alpha: 0.28)
        : colors.outlineVariant.withValues(alpha: 0.55);

    final rows = <_PickerRowEntry>[];
    if (currentRoot == null) {
      for (final folder in _folders) {
        final blocked = widget.isBlockedSubtree(folder, '');
        rows.add(
          _PickerRowEntry(
            name: folder.name,
            blocked: blocked,
            onTap: blocked
                ? null
                : () => setState(() {
                    _currentRootId = folder.id;
                    _currentSubPath = '';
                  }),
          ),
        );
      }
    } else {
      final childNames = _directChildSubdirs(currentRoot, _currentSubPath);
      for (final childName in childNames) {
        final childPath = _currentSubPath.isEmpty
            ? childName
            : '$_currentSubPath/$childName';
        final blocked = widget.isBlockedSubtree(currentRoot, childPath);
        rows.add(
          _PickerRowEntry(
            name: childName,
            blocked: blocked,
            onTap: blocked
                ? null
                : () => setState(() => _currentSubPath = childPath),
          ),
        );
      }
    }

    return Column(
      key: const ValueKey('move-destination-sheet'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            currentRoot != null ? 8 : 10,
            widget.showCloseButton ? 10 : 0,
            10,
            0,
          ),
          child: SizedBox(
            height: 42,
            child: Row(
              children: [
                if (currentRoot != null)
                  IconButton(
                    key: const ValueKey('move-picker-back'),
                    onPressed: _goUp,
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).backButtonTooltip,
                    icon: const Icon(
                      Icons.arrow_back_ios_new_rounded,
                      size: 18,
                    ),
                    visualDensity: VisualDensity.compact,
                  )
                else
                  TextButton(
                    onPressed: () => moyuePopCurrentRoute(context),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(0, 38),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      foregroundColor: colors.onSurfaceVariant,
                    ),
                    child: Text(
                      l10n.cancel,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                const Spacer(),
                IconButton(
                  key: const ValueKey('move-picker-new-folder'),
                  onPressed: _creatingFolder ? null : _createFolderHere,
                  tooltip: l10n.newFolder,
                  icon: const Icon(Icons.create_new_folder_outlined, size: 20),
                  visualDensity: VisualDensity.compact,
                ),
                const SizedBox(width: 2),
                TextButton(
                  key: const ValueKey('move-picker-confirm'),
                  onPressed: canMoveHere
                      ? () => moyuePopCurrentRoute(context, destination)
                      : null,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size(0, 38),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    l10n.moveHere,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: canMoveHere
                          ? (inkMode ? colors.onSurface : colors.primary)
                          : colors.onSurface.withValues(alpha: 0.34),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (breadcrumb != null) ...[
                Text(
                  breadcrumb,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
              ],
              Text(
                _currentTitle(context),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                ),
              ),
            ],
          ),
        ),
        Divider(height: 1, thickness: 0.6, color: dividerColor),
        Expanded(
          child: rows.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: Text(
                      l10n.noSubfoldersHere,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              : ListView.separated(
                  key: const ValueKey('move-picker-list'),
                  padding: const EdgeInsets.fromLTRB(0, 4, 0, 20),
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => Divider(
                    height: 1,
                    thickness: 0.6,
                    indent: 52,
                    endIndent: 16,
                    color: dividerColor,
                  ),
                  itemBuilder: (context, index) => _PickerFolderRow(
                    entry: rows[index],
                    inkMode: inkMode,
                  ),
                ),
        ),
      ],
    );
  }
}

class _PickerRowEntry {
  const _PickerRowEntry({
    required this.name,
    required this.blocked,
    required this.onTap,
  });

  final String name;
  final bool blocked;
  final VoidCallback? onTap;
}

class _PickerFolderRow extends StatelessWidget {
  const _PickerFolderRow({required this.entry, required this.inkMode});

  final _PickerRowEntry entry;
  final bool inkMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final disabledAlpha = inkMode ? 0.35 : 0.38;
    final foreground = entry.blocked
        ? colors.onSurface.withValues(alpha: disabledAlpha)
        : colors.onSurface;
    final iconColor = entry.blocked
        ? colors.onSurfaceVariant.withValues(alpha: disabledAlpha)
        : colors.onSurfaceVariant;

    return InkWell(
      onTap: entry.onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(Icons.folder_outlined, size: 21, color: iconColor),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  entry.name,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: foreground,
                    height: 1.35,
                  ),
                ),
              ),
              if (!entry.blocked) ...[
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: colors.onSurfaceVariant.withValues(alpha: 0.6),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PickerFolderNameDialog extends StatefulWidget {
  const _PickerFolderNameDialog({
    required this.title,
    required this.actionLabel,
  });

  final String title;
  final String actionLabel;

  @override
  State<_PickerFolderNameDialog> createState() =>
      _PickerFolderNameDialogState();
}

class _PickerFolderNameDialogState extends State<_PickerFolderNameDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    if (value.isNotEmpty) Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      maxLength: 80,
      decoration: InputDecoration(hintText: context.l10n.folderName),
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel),
      ),
      FilledButton(onPressed: _submit, child: Text(widget.actionLabel)),
    ],
  );
}
