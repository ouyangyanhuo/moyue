import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:moyue_application/widgets/moyue_bottom_reveal.dart';
import 'package:intl/intl.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/files/document_import_policy.dart';
import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/core/files/sample_document.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/widgets/moyue_animated_list_item.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/features/editor/editor_page.dart';
import 'package:moyue_application/features/reader/reader_detail_page.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/services/reading_progress_service.dart';
import 'package:moyue_application/services/system_share_service.dart';
import 'package:moyue_application/widgets/moyue_action_menu.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:moyue_application/widgets/floating_page_shell.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';
import 'package:moyue_application/widgets/moyue_create_menu.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';
import 'package:moyue_application/widgets/paper_list_selection.dart';
import 'package:moyue_application/widgets/scrolling_title.dart';

Future<void> _showUnsupportedImportDialog(
  BuildContext context,
  String fileName,
) async {
  final l10n = context.l10n;
  showMoyueSnackBar(
    context,
    '${l10n.unsupportedImportFileDescription(fileName)} ${l10n.chooseSupportedDocument}',
    title: l10n.unsupportedImportFileTitle,
  );
}

class _DocumentListProgress {
  _DocumentListProgress() {
    _service.updates.addListener(_onProgressSaved);
  }

  final _service = ReadingProgressService.instance;
  final _values = <String, ReadingProgress>{};
  final _rows = <String, ValueNotifier<ReadingProgress?>>{};
  Set<String> _ids = const {};
  Set<String>? _updatedWhileLoading;
  int _generation = 0;

  ValueNotifier<ReadingProgress?> watch(String id) =>
      _rows.putIfAbsent(id, () => ValueNotifier(_values[id]));

  Future<void> load(Iterable<ReadingDocument> documents) async {
    final ids = documents.map((document) => document.id).toSet();
    if (ids.length == _ids.length && _ids.containsAll(ids)) return;
    _ids = ids;
    final generation = ++_generation;
    final updatedWhileLoading = _updatedWhileLoading = <String>{};
    _values.removeWhere((id, _) => !ids.contains(id));
    for (final id in _rows.keys.where((id) => !ids.contains(id)).toList()) {
      _rows.remove(id)?.dispose();
    }
    final values = await _service.readMany(ids);
    if (_generation != generation) return;
    for (final id in ids) {
      if (!updatedWhileLoading.contains(id)) _set(id, values[id]);
    }
    _updatedWhileLoading = null;
  }

  void _onProgressSaved() {
    final change = _service.updates.value;
    if (change == null || !_ids.contains(change.id)) return;
    _updatedWhileLoading?.add(change.id);
    _set(change.id, change.progress);
  }

  void _set(String id, ReadingProgress? progress) {
    if (progress == null) {
      _values.remove(id);
    } else {
      _values[id] = progress;
    }
    _rows[id]?.value = progress;
  }

  void dispose() {
    _generation++;
    _service.updates.removeListener(_onProgressSaved);
    for (final row in _rows.values) {
      row.dispose();
    }
  }
}

class LibraryPage extends StatefulWidget {
  const LibraryPage({
    required this.documents,
    required this.loading,
    this.folders = const [],
    this.loadFailed = false,
    this.onRetry,
    super.key,
  });
  final List<ReadingDocument> documents;
  final List<LibraryFolder> folders;
  final bool loading;
  final bool loadFailed;
  final VoidCallback? onRetry;

  @override
  State<LibraryPage> createState() => LibraryPageState();
}

class LibraryPageState extends State<LibraryPage>
    with SingleTickerProviderStateMixin {
  String _query = '';
  final Set<String> _selectedIds = {};
  final Set<String> _selectedFolderIds = {};
  final _progress = _DocumentListProgress();
  bool _creatingSample = false;
  bool _deleting = false;
  final MoyueListReorderTracker _reorderTracker = MoyueListReorderTracker();
  String? _visibleQuery;
  late List<ReadingDocument> _visibleDocuments;
  late List<LibraryFolder> _visibleFolders;
  static const int _maxEntranceAnimatedItems = 8;
  static const Duration _entranceDuration = Duration(milliseconds: 380);
  late final _initialReveal = AnimationController(
    vsync: this,
    duration: _entranceDuration,
    value: 0,
  )..addStatusListener(_onInitialRevealStatus);
  bool _entrancePlayed = false;
  bool _entranceReduced = false;

  bool get _selecting =>
      _selectedIds.isNotEmpty || _selectedFolderIds.isNotEmpty;
  int get _selectionCount => _selectedIds.length + _selectedFolderIds.length;
  bool get _entranceActive =>
      !widget.loading &&
      !widget.loadFailed &&
      _initialReveal.status != AnimationStatus.completed;

  @override
  void initState() {
    super.initState();
    unawaited(_progress.load(widget.documents));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _maybeStartInitialReveal();
  }

  @override
  void didUpdateWidget(covariant LibraryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _visibleQuery = null;
    _maybeStartInitialReveal();
    if (oldWidget.documents != widget.documents) {
      unawaited(_progress.load(widget.documents));
    }
  }

  void _maybeStartInitialReveal() {
    if (widget.loading) return;
    if (widget.loadFailed) {
      if (_initialReveal.value < 1) _initialReveal.value = 1;
      return;
    }
    if (_entrancePlayed) return;
    _entrancePlayed = true;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    _entranceReduced = reduced;
    if (inkMode) {
      _initialReveal.value = 1;
      return;
    }
    if (reduced) {
      _initialReveal.duration = MoyueMotion.reducedFade;
      _initialReveal.forward(from: 0);
      return;
    }
    _initialReveal.duration = MoyueMotion.duration(context, _entranceDuration);
    _initialReveal.forward(from: 0);
  }

  void _onInitialRevealStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    _initialReveal.removeStatusListener(_onInitialRevealStatus);
    _initialReveal.dispose();
    super.dispose();
  }

  String? _librarySubtitle(BuildContext context) {
    if (widget.loading) return null;
    final docCount = widget.documents.length;
    final folderCount = widget.folders.length;
    if (docCount == 0 && folderCount == 0) return null;
    final l10n = context.l10n;
    if (folderCount > 0 && docCount > 0) {
      return '${l10n.folderCount(folderCount)} · ${l10n.documentCount(docCount)}';
    }
    if (folderCount > 0) return l10n.folderCount(folderCount);
    return l10n.documentCount(docCount);
  }

  void _updateVisibleEntries(String query) {
    if (_visibleQuery == query) return;
    _visibleQuery = query;
    _visibleDocuments = query.isEmpty
        ? widget.documents
        : widget.documents
              .where((document) {
                return document.title.toLowerCase().contains(query) ||
                    document.kind.label.toLowerCase().contains(query);
              })
              .toList(growable: false);
    _visibleFolders = query.isEmpty
        ? widget.folders
        : widget.folders
              .where((folder) => folder.name.toLowerCase().contains(query))
              .toList(growable: false);
    _reorderTracker.syncOrder([
      for (final folder in _visibleFolders) 'folder:${folder.id}',
      for (final document in _visibleDocuments) 'doc:${document.id}',
    ]);
  }

  _LibraryMovePayload _dragSelection({
    ReadingDocument? document,
    LibraryFolder? folder,
  }) => _LibraryMovePayload(
    documents: [
      ...widget.documents.where((item) => _selectedIds.contains(item.id)),
      if (document != null && !_selectedIds.contains(document.id)) document,
    ],
    folders: [
      ...widget.folders.where((item) => _selectedFolderIds.contains(item.id)),
      if (folder != null && !_selectedFolderIds.contains(folder.id)) folder,
    ],
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final query = _query.trim().toLowerCase();
    _updateVisibleEntries(query);
    final filtered = _visibleDocuments;
    final filteredFolders = _visibleFolders;

    final selectingTitle = l10n.selectedItems(_selectionCount);
    final selectingSubtitle = l10n.tapToContinueSelection;

    // 标题随页面滚动正常收起；玻璃按钮固定在视口之外的浮层里
    // （与阅读页浮动头部一致），获得完全相同的 premium 按压效果。
    return FloatingPageShell(
      searchHint: l10n.searchDocuments,
      onSearch: (value) => setState(() => _query = value),
      showSearch: !_selecting,
      trailing: _selecting
          ? Builder(
              builder: (context) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  MoyueGlassIconButton(
                    icon: const Icon(Icons.ios_share_rounded),
                    onPressed: _shareSelected,
                    semanticLabel: l10n.shareSelectedItems,
                    size: 44,
                    useOwnLayer: true,
                    settings: moyueGlassSettings(context),
                  ),
                  const SizedBox(width: 8),
                  MoyueGlassIconButton(
                    icon: Icon(
                      Icons.delete_rounded,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    onPressed: _deleteSelected,
                    semanticLabel: l10n.deleteSelectedItems,
                    size: 44,
                    useOwnLayer: true,
                    settings: moyueGlassSettings(context),
                  ),
                ],
              ),
            )
          : null,
      child: CustomScrollView(
        key: const PageStorageKey('library-scroll'),
        slivers: [
          SliverToBoxAdapter(
            child: FloatingPageTitle(
              title: _selecting ? selectingTitle : l10n.libraryTitle,
              subtitle: _selecting
                  ? selectingSubtitle
                  : _librarySubtitle(context),
            ),
          ),
          if (widget.loadFailed)
            SliverToBoxAdapter(
              child: ListTile(
                leading: const Icon(Icons.error_outline_rounded),
                title: Text(l10n.libraryLoadFailed),
                trailing: TextButton(
                  onPressed: widget.onRetry,
                  child: Text(l10n.retryOperation),
                ),
              ),
            ),
          if (widget.loading)
            const SliverToBoxAdapter(child: _LibraryLoadingPlaceholder())
          else if (widget.loadFailed &&
              filtered.isEmpty &&
              filteredFolders.isEmpty)
            const SliverToBoxAdapter(child: SizedBox.shrink())
          else if (filtered.isEmpty && filteredFolders.isEmpty)
            SliverFadeTransition(
              opacity: _initialReveal,
              sliver: SliverFillRemaining(
                hasScrollBody: false,
                child: _EmptyLibrary(
                  hasQuery: query.isNotEmpty,
                  creatingSample: _creatingSample,
                  onOpenSample: _openSampleDocument,
                  onCreate: _createMarkdown,
                  onImport: _importDocument,
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 118),
              sliver: SliverList.separated(
                itemCount: filteredFolders.length + filtered.length,
                separatorBuilder: (_, index) {
                  bool isSelectedAt(int i) => i < filteredFolders.length
                      ? _selectedFolderIds.contains(filteredFolders[i].id)
                      : _selectedIds.contains(
                          filtered[i - filteredFolders.length].id,
                        );
                  if (isSelectedAt(index) || isSelectedAt(index + 1)) {
                    return const SizedBox(height: 2);
                  }
                  final divider = Divider(
                    height: 1,
                    thickness: 0.6,
                    indent: 8,
                    endIndent: 8,
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.55,
                    ),
                  );
                  if (!_entranceActive || index >= _maxEntranceAnimatedItems) {
                    return divider;
                  }
                  return _LibraryEntranceItem(
                    animation: _initialReveal,
                    index: index,
                    maxAnimatedItems: _maxEntranceAnimatedItems,
                    reduced: _entranceReduced,
                    translate: false,
                    child: divider,
                  );
                },
                itemBuilder: (context, index) {
                  if (index < filteredFolders.length) {
                    final folder = filteredFolders[index];
                    final selected = _selectedFolderIds.contains(folder.id);
                    final folderHeroTag = 'folder-title:root:${folder.id}';
                    final folderTile = DragTarget<_LibraryMovePayload>(
                      onWillAcceptWithDetails: (details) =>
                          !details.data.folders.any(
                            (item) => item.id == folder.id,
                          ) &&
                          (details.data.documents.any(
                                (document) => document.folderId != folder.id,
                              ) ||
                              details.data.folders.isNotEmpty),
                      onAcceptWithDetails: (details) =>
                          _moveLibraryItems(details.data, folder),
                      builder: (context, candidates, _) => _DraggableFolderTile(
                        folder: folder,
                        titleHeroTag: folderHeroTag,
                        dragData: () => _dragSelection(folder: folder),
                        selected: selected,
                        selecting: _selecting,
                        dropTarget: candidates.isNotEmpty,
                        onDragStarted: () => _selectFolderForDrag(folder),
                        onTap: () {
                          if (_selecting) {
                            _toggleFolderSelection(folder);
                          } else {
                            Navigator.of(context).push(
                              moyuePageRoute<void>(
                                context: context,
                                builder: (_) => _FolderPage(
                                  folder: folder,
                                  initialDestinations: widget.folders,
                                  titleHeroTag: folderHeroTag,
                                ),
                              ),
                            );
                          }
                        },
                      ),
                    );
                    return MoyueAnimatedListItem(
                      key: ValueKey('lib-folder-row-${folder.id}'),
                      itemId: 'folder:${folder.id}',
                      tracker: _reorderTracker,
                      child:
                          _entranceActive && index < _maxEntranceAnimatedItems
                          ? _LibraryEntranceItem(
                              animation: _initialReveal,
                              index: index,
                              maxAnimatedItems: _maxEntranceAnimatedItems,
                              reduced: _entranceReduced,
                              child: folderTile,
                            )
                          : folderTile,
                    );
                  }
                  final document = filtered[index - filteredFolders.length];
                  final selected = _selectedIds.contains(document.id);
                  final docHeroTag = 'doc-title:root:${document.id}';
                  final docTile = _DraggableDocumentTile(
                    document: document,
                    titleHeroTag: docHeroTag,
                    progress: _progress.watch(document.id),
                    dragData: () => _dragSelection(document: document),
                    selected: selected,
                    selecting: _selecting,
                    onDragStarted: () => _selectForDrag(document),
                    onTap: () {
                      if (_selecting) {
                        _toggleSelection(document);
                      } else {
                        Navigator.of(context).push(
                          readerDetailRoute(
                            context,
                            document,
                            titleHeroTag: docHeroTag,
                          ),
                        );
                      }
                    },
                  );
                  return MoyueAnimatedListItem(
                    key: ValueKey('lib-doc-row-${document.id}'),
                    itemId: 'doc:${document.id}',
                    tracker: _reorderTracker,
                    child: _entranceActive && index < _maxEntranceAnimatedItems
                        ? _LibraryEntranceItem(
                            animation: _initialReveal,
                            index: index,
                            maxAnimatedItems: _maxEntranceAnimatedItems,
                            reduced: _entranceReduced,
                            child: docTile,
                          )
                        : docTile,
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Future<void> showAddMenu() => _showAddMenu();

  void _selectForDrag(ReadingDocument document) {
    if (_selectedIds.contains(document.id)) return;
    setState(() => _selectedIds.add(document.id));
  }

  void _toggleSelection(ReadingDocument document) {
    setState(() {
      if (!_selectedIds.add(document.id)) _selectedIds.remove(document.id);
    });
  }

  void _toggleFolderSelection(LibraryFolder folder) {
    setState(() {
      if (!_selectedFolderIds.add(folder.id)) {
        _selectedFolderIds.remove(folder.id);
      }
    });
  }

  void _selectFolderForDrag(LibraryFolder folder) {
    if (_selectedFolderIds.contains(folder.id)) return;
    setState(() => _selectedFolderIds.add(folder.id));
  }

  Future<void> _shareSelected() async {
    final selectedDocuments = widget.documents
        .where((document) => _selectedIds.contains(document.id))
        .toList(growable: false);
    final selectedFolders = widget.folders
        .where((folder) => _selectedFolderIds.contains(folder.id))
        .toList(growable: false);
    await _shareSelectedItems(selectedDocuments, selectedFolders);
  }

  Future<void> _moveLibraryItems(
    _LibraryMovePayload payload,
    LibraryFolder target,
  ) async {
    try {
      await MoyueStorageService.instance.moveLibraryItems(
        documents: payload.documents,
        folders: payload.folders,
        target: target,
      );
      if (mounted) {
        setState(() {
          _selectedIds.clear();
          _selectedFolderIds.clear();
        });
      }
    } on Object catch (error, stack) {
      logMoyueFailure('Library operation', error, stack);
      if (mounted) {
        await _showNotice(
          context,
          context.l10n.moveFailed,
          documentFailureMessage(context, error),
        );
      }
    }
  }

  Future<void> _shareSelectedItems(
    List<ReadingDocument> documents,
    List<LibraryFolder> folders,
  ) async {
    try {
      final exports = await Future.wait([
        for (final folder in folders)
          MoyueStorageService.instance.exportFolder(folder),
      ]);
      if (!mounted) return;
      await SystemShareService.shareSelection(
        context,
        documents: documents,
        folders: exports,
      );
    } on Object catch (error, stack) {
      logMoyueFailure('Library operation', error, stack);
      if (mounted) {
        await _showNotice(
          context,
          context.l10n.shareFailed,
          documentFailureMessage(context, error),
        );
      }
    }
  }

  Future<void> _deleteSelected() async {
    if (_deleting || !_selecting) return;
    final storage = MoyueStorageService.instance;
    final actions = <({Future<void> Function() delete, VoidCallback deselect})>[
      for (final document in widget.documents)
        if (_selectedIds.contains(document.id))
          (
            delete: () => storage.deleteDocument(document),
            deselect: () => _selectedIds.remove(document.id),
          ),
      for (final folder in widget.folders)
        if (_selectedFolderIds.contains(folder.id))
          (
            delete: () => storage.deleteFolder(folder),
            deselect: () => _selectedFolderIds.remove(folder.id),
          ),
    ];
    if (actions.isEmpty) return;
    _deleting = true;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.l10n.deleteItemsQuestion(actions.length)),
          content: Text(context.l10n.deleteItemsWarning),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.delete),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await _deleteLibraryItems(context, actions);
    } finally {
      _deleting = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _showAddMenu() async {
    final action = await showMoyueCreateMenu(context: context);
    if (action == MoyueCreateAction.markdown) await _createMarkdown();
    if (action == MoyueCreateAction.folder) await _createFolder();
    if (action == MoyueCreateAction.import) await _importDocument();
  }

  Future<void> _createFolder() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _FolderNameDialog(
        title: context.l10n.newFolder,
        actionLabel: context.l10n.create,
      ),
    );
    if (name == null || !mounted) return;
    try {
      await MoyueStorageService.instance.createFolder(name);
    } on Object catch (error, stack) {
      logMoyueFailure('Library operation', error, stack);
      if (mounted) {
        showMoyueSnackBar(
          context,
          context.l10n.folderCreateFailed(
            documentFailureMessage(context, error),
          ),
        );
      }
    }
  }

  Future<void> _createMarkdown() async {
    Navigator.of(context).restorablePush<ReadingDocument?>(markdownEditorRoute);
  }

  Future<void> _openSampleDocument() async {
    if (_creatingSample) return;
    setState(() => _creatingSample = true);
    try {
      final locale = Localizations.localeOf(context);
      final document = await MoyueStorageService.instance.saveDocument(
        title: MoyueSampleDocument.titleFor(locale),
        content: MoyueSampleDocument.contentFor(locale),
        kind: DocumentKind.markdown,
      );
      if (!mounted) return;
      await Navigator.of(context).push(readerDetailRoute(context, document));
    } on Object catch (error, stack) {
      logMoyueFailure('Library operation', error, stack);
      if (mounted) {
        showMoyueSnackBar(
          context,
          context.l10n.createMarkdownFailed(
            documentFailureMessage(context, error),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _creatingSample = false);
    }
  }

  Future<void> _importDocument() async {
    final l10n = context.l10n;
    try {
      final file = await FilePicker.pickFile(
        // Android SAF may mark .md files as unselectable when a custom MIME
        // filter is used. Select first, then validate the extension locally.
        type: FileType.any,
      );
      if (!mounted || file == null) return;
      if (!DocumentImportPolicy.supportsFileName(file.name)) {
        await _showUnsupportedImportDialog(context, file.name);
        return;
      }
      final extension = DocumentImportPolicy.extensionOf(file.name);
      final bytes = await file.readAsBytes();
      if (DocumentImportPolicy.textExtensions.contains(extension) &&
          bytes.length > 8 * 1024 * 1024) {
        throw DocumentFailure(
          DocumentFailureReason.textTooLarge,
          l10n.documentTextLimit,
        );
      }
      final document = await MoyueStorageService.instance.importDocumentPackage(
        fileName: file.name,
        bytes: bytes,
      );
      if (!mounted) return;
      await Navigator.of(context).push(readerDetailRoute(context, document));
    } on Object catch (error, stack) {
      logMoyueFailure('Library operation', error, stack);
      if (mounted) {
        showMoyueSnackBar(
          context,
          context.l10n.importFailed(documentFailureMessage(context, error)),
        );
      }
    }
  }
}

DateTime? _latestDocumentTime(Iterable<ReadingDocument> documents) {
  DateTime? latest;
  for (final doc in documents) {
    if (latest == null || doc.updatedAt.isAfter(latest)) {
      latest = doc.updatedAt;
    }
  }
  return latest;
}

/// Unified list row frame shared by root folders and subfolders.
/// Keeps a bare folder icon while locking row height to match [_DocumentTile].
class _LibraryFolderRow extends StatelessWidget {
  const _LibraryFolderRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.onLongPress,
    this.selecting = false,
    this.dropTarget = false,
    this.elevated = false,
    this.titleHeroTag,
  });

  final Widget icon;
  final String title;
  final String subtitle;
  final bool selected;
  final bool selecting;
  final bool dropTarget;
  final bool elevated;
  final Object? titleHeroTag;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final showMark = selecting || selected;
    return PaperSelectableRow(
      selected: selected,
      dropTarget: dropTarget,
      elevated: elevated,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      onTap: onTap,
      onLongPress: onLongPress,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            icon,
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MoyueTitleHero(
                    tag: elevated ? null : titleHeroTag,
                    title: title,
                    style: theme.textTheme.titleMedium,
                    child: ScrollingTitle(
                      title,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (showMark) ...[
              const SizedBox(width: 12),
              PaperSelectionMark(selected: selected),
            ] else ...[
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: colors.onSurfaceVariant.withValues(alpha: 0.65),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _FolderTile extends StatelessWidget {
  const _FolderTile({
    required this.folder,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
    this.selecting = false,
    this.dropTarget = false,
    this.elevated = false,
    this.titleHeroTag,
  });

  final LibraryFolder folder;
  final bool selected;
  final bool selecting;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool dropTarget;
  final bool elevated;
  final Object? titleHeroTag;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final emphasized = dropTarget || selected;
    final latest = _latestDocumentTime(folder.documents);
    final subtitle = [
      context.l10n.documentCount(folder.documents.length),
      if (latest != null) _formatDocumentTime(context, latest),
    ].join(' · ');
    return _LibraryFolderRow(
      selected: selected,
      selecting: selecting,
      dropTarget: dropTarget,
      elevated: elevated,
      titleHeroTag: titleHeroTag,
      onTap: onTap,
      onLongPress: onLongPress,
      title: folder.name,
      subtitle: subtitle,
      icon: Icon(
        emphasized ? Icons.folder_rounded : Icons.folder_outlined,
        size: 22,
        color: emphasized ? colors.onSurface : colors.onSurfaceVariant,
      ),
    );
  }
}

class _DraggableFolderTile extends StatelessWidget {
  const _DraggableFolderTile({
    required this.folder,
    required this.dragData,
    required this.selected,
    this.selecting = false,
    required this.dropTarget,
    required this.onTap,
    required this.onDragStarted,
    this.titleHeroTag,
  });

  final LibraryFolder folder;
  final _LibraryMovePayload Function() dragData;
  final bool selected;
  final bool selecting;
  final bool dropTarget;
  final VoidCallback onTap;
  final VoidCallback onDragStarted;
  final Object? titleHeroTag;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width - 32;
    final tile = _FolderTile(
      folder: folder,
      selected: selected,
      selecting: selecting,
      dropTarget: dropTarget,
      titleHeroTag: titleHeroTag,
      onTap: onTap,
      onLongPress: null,
    );
    return _DeferredLongPressDraggable<_LibraryMovePayload>(
      buildData: dragData,
      hapticFeedbackOnStart: true,
      onDragStarted: onDragStarted,
      feedback: _DragFeedbackScale(
        child: SizedBox(
          width: width,
          child: _FolderTile(
            folder: folder,
            selected: true,
            selecting: true,
            elevated: true,
            onTap: () {},
            onLongPress: null,
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.35, child: tile),
      child: tile,
    );
  }
}

class _FolderPage extends StatefulWidget {
  const _FolderPage({
    required this.folder,
    this.subPath = '',
    this.initialDestinations = const [],
    this.titleHeroTag,
  });
  final LibraryFolder folder;

  /// 包内相对子路径（如 `二级文件夹` 或 `a/b`）；空串表示包根目录。
  final String subPath;
  final List<LibraryFolder> initialDestinations;
  final Object? titleHeroTag;

  @override
  State<_FolderPage> createState() => _FolderPageState();
}

class _FolderPageState extends State<_FolderPage> {
  late LibraryFolder _folder;
  final _progress = _DocumentListProgress();
  int _reloadGeneration = 0;
  bool _indexReloading = false;
  bool _deleting = false;
  final Set<String> _selectedIds = {};
  final Set<String> _selectedDirectories = {};
  final GlobalKey _expandedDropAreaKey = GlobalKey(
    debugLabel: 'expanded-folder-drop-area',
  );
  List<_MoveDestination> _dropTargets = const [];
  bool _dragging = false;
  _FolderMovePayload? _expandedDropSelection;
  Timer? _collapseExpandedTimer;
  Offset? _lastDragGlobalPosition;
  final ValueNotifier<double> _expandSheetProgress = ValueNotifier<double>(0);
  final MoyueListReorderTracker _reorderTracker = MoyueListReorderTracker();

  bool get _selecting =>
      _selectedIds.isNotEmpty || _selectedDirectories.isNotEmpty;
  _FolderMovePayload _dragSelection({
    ReadingDocument? document,
    String? directory,
  }) => _FolderMovePayload(
    sourceRoot: _folder,
    documents: [
      ..._folder.documents.where((item) => _selectedIds.contains(item.id)),
      if (document != null && !_selectedIds.contains(document.id)) document,
    ],
    directories: [
      ..._selectedDirectories,
      if (directory != null && !_selectedDirectories.contains(directory))
        directory,
    ],
  );
  int get _selectionCount => _selectedIds.length + _selectedDirectories.length;

  @override
  void initState() {
    super.initState();
    _folder = widget.folder;
    unawaited(_progress.load(_childrenOf(_folder.documents).docs));
    _dropTargets = _buildMoveDestinations([
      _folder,
      ...widget.initialDestinations.where((folder) => folder.id != _folder.id),
    ]);
    MoyueStorageService.instance.addListener(_reloadFolder);
  }

  @override
  void dispose() {
    _collapseExpandedTimer?.cancel();
    _expandSheetProgress.dispose();
    _progress.dispose();
    MoyueStorageService.instance.removeListener(_reloadFolder);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    // 与阅读页一致：列表视口铺满全屏，顶部留白放进滚动 padding，
    // 让文档横条从浮动头部的玻璃后方穿过（沉浸式）。
    final topInset = MediaQuery.paddingOf(context).top + 72;
    final children = _childrenOf(_folder.documents);
    _reorderTracker.syncOrder([
      for (final name in children.dirs) 'dir:$name',
      for (final doc in children.docs) 'doc:${doc.id}',
    ]);
    final itemCount = children.dirs.length + children.docs.length;
    final currentName = widget.subPath.isEmpty
        ? _folder.name
        : widget.subPath.split('/').last;
    final listContent = itemCount == 0
        ? Padding(
            padding: EdgeInsets.only(top: topInset),
            child: Center(child: Text(l10n.emptyDirectory)),
          )
        : ListView.separated(
            padding: EdgeInsets.fromLTRB(
              16,
              topInset,
              16,
              MediaQuery.paddingOf(context).bottom + 24,
            ),
            itemCount: itemCount,
            separatorBuilder: (context, index) {
              bool isSelectedAt(int i) {
                if (i < children.dirs.length) {
                  final name = children.dirs[i];
                  final childPath = widget.subPath.isEmpty
                      ? name
                      : '${widget.subPath}/$name';
                  return _selectedDirectories.contains(childPath);
                }
                return _selectedIds.contains(
                  children.docs[i - children.dirs.length].id,
                );
              }

              if (isSelectedAt(index) || isSelectedAt(index + 1)) {
                return const SizedBox(height: 2);
              }
              return Divider(
                height: 1,
                thickness: 0.6,
                indent: 8,
                endIndent: 8,
                color: Theme.of(context).colorScheme.outlineVariant
                    .withValues(alpha: 0.55),
              );
            },
            itemBuilder: (context, index) {
              if (index < children.dirs.length) {
                final name = children.dirs[index];
                final childPath = widget.subPath.isEmpty
                    ? name
                    : '${widget.subPath}/$name';
                final selected = _selectedDirectories.contains(childPath);
                final subDirHeroTag = 'folder-title:${_folder.id}:$childPath';
                return MoyueAnimatedListItem(
                  key: ValueKey('sub-dir-row-$childPath'),
                  itemId: 'dir:$name',
                  tracker: _reorderTracker,
                  child: _DraggableSubDirTile(
                    name: name,
                    titleHeroTag: subDirHeroTag,
                    docCount: children.dirDocCounts[name] ?? 0,
                    latestUpdatedAt: children.dirLatestUpdated[name],
                    selected: selected,
                    selecting: _selecting,
                    dragData: () => _dragSelection(directory: childPath),
                    onDragStarted: () => _selectDirectoryForDrag(childPath),
                    onDragUpdate: _handleFolderDragUpdate,
                    onDragEnd: _finishDrag,
                    onTap: () {
                      if (_selecting) {
                        _toggleDirectorySelection(childPath);
                      } else {
                        Navigator.of(context).push(
                          moyuePageRoute<void>(
                            context: context,
                            builder: (_) => _FolderPage(
                              folder: _folder,
                              subPath: childPath,
                              initialDestinations: widget.initialDestinations,
                              titleHeroTag: subDirHeroTag,
                            ),
                          ),
                        );
                      }
                    },
                  ),
                );
              }
              final document = children.docs[index - children.dirs.length];
              final selected = _selectedIds.contains(document.id);
              final docHeroTag =
                  'doc-title:${_folder.id}:${widget.subPath}:${document.id}';
              return MoyueAnimatedListItem(
                key: ValueKey('folder-doc-row-${document.id}'),
                itemId: 'doc:${document.id}',
                tracker: _reorderTracker,
                child: _DraggableDocumentTile(
                  document: document,
                  progress: _progress.watch(document.id),
                  titleHeroTag: docHeroTag,
                  dragData: () => _dragSelection(document: document),
                  selected: selected,
                  selecting: _selecting,
                  onDragStarted: () => _selectForDrag(document),
                  onDragUpdate: _handleFolderDragUpdate,
                  onDragEnd: _finishDrag,
                  onTap: () {
                    if (_selecting) {
                      _toggleSelection(document);
                    } else {
                      Navigator.of(context).push(
                        readerDetailRoute(
                          context,
                          document,
                          titleHeroTag: docHeroTag,
                        ),
                      );
                    }
                  },
                ),
              );
            },
          );
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const Positioned.fill(child: MoyueBackdrop()),
          Positioned.fill(
            child: ValueListenableBuilder<double>(
              valueListenable: _expandSheetProgress,
              child: listContent,
              builder: (context, progress, child) {
                final scale = inkMode || reduced ? 1.0 : 1.0 - 0.06 * progress;
                final dimAlpha = inkMode ? 0.0 : 0.30 * progress;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    Transform.scale(scale: scale, child: child),
                    IgnorePointer(
                      child: ColoredBox(
                        color: Colors.black.withValues(alpha: dimAlpha),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          if (_dragging)
            Positioned(
              left: 12,
              right: 12,
              bottom: MediaQuery.paddingOf(context).bottom + 12,
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0, end: 1),
                duration: inkMode
                    ? Duration.zero
                    : reduced
                    ? MoyueMotion.reducedFade
                    : MoyueMotion.duration(
                        context,
                        const Duration(milliseconds: 240),
                      ),
                curve: MoyueMotion.continuityCurve,
                builder: (context, t, child) => Opacity(
                  opacity: t.clamp(0.0, 1.0),
                  alwaysIncludeSemantics: true,
                  child: inkMode || reduced
                      ? child
                      : Transform.translate(
                          offset: Offset(0, (1.0 - t) * 16.0),
                          child: child,
                        ),
                ),
                child: _FolderDropTray(
                  targets: _dropTargets,
                  onMove: _moveItems,
                  onExpand: _showExpandedDropTargets,
                ),
              ),
            ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: FloatingDocumentHeader(
                  title: _selecting
                      ? l10n.selectedItems(_selectionCount)
                      : currentName,
                  titleHeroTag: _selecting ? null : widget.titleHeroTag,
                  onBack: () => moyuePopCurrentRoute(context),
                  actionIcon: _selecting
                      ? Icons.more_horiz_rounded
                      : Icons.add_rounded,
                  actionLabel: _selecting
                      ? l10n.selectedItemActions
                      : l10n.newOrImportDocument,
                  onAction: _selecting ? _showSelectionActions : _showAddMenu,
                  // 只有包根目录支持重命名整个文件夹。
                  onTitleTap: _selecting || widget.subPath.isNotEmpty
                      ? null
                      : _renameFolder,
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: MediaQuery.sizeOf(context).height * 0.68,
            child: SizedBox(
              key: _expandedDropAreaKey,
              child: IgnorePointer(
                ignoring: _expandedDropSelection == null,
                child: MoyueBottomReveal(
                  visible: _expandedDropSelection != null,
                  progressNotifier: _expandSheetProgress,
                  child: BottomSheet(
                    key: const ValueKey('expanded-folder-drop-sheet'),
                    enableDrag: false,
                    backgroundColor: Colors.transparent,
                    onClosing: () {},
                    builder: (_) => _ExpandedFolderDropSheet(
                      targets: _dropTargets,
                      onAccept: _acceptExpandedDestination,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 计算当前子路径下的直系内容：子目录（含各自递归文档数）与直系文档。
  /// 使用逻辑路径还原用户看到的目录层级；物理路径可能带有用于同名隔离的
  /// `.documents/<id>/`，不能拿来构建界面目录。
  ({
    List<String> dirs,
    Map<String, int> dirDocCounts,
    Map<String, DateTime> dirLatestUpdated,
    List<ReadingDocument> docs,
  })
  _childrenOf(List<ReadingDocument> documents) {
    final prefix = widget.subPath.isEmpty
        ? const <String>[]
        : widget.subPath.split('/');
    final dirDocCounts = <String, int>{};
    final dirLatestUpdated = <String, DateTime>{};
    final docs = <ReadingDocument>[];
    for (final path in _folder.subfolderPaths) {
      final segments = path
          .split('/')
          .where((part) => part.isNotEmpty)
          .toList();
      if (segments.length <= prefix.length) continue;
      if (!_startsWithPath(segments, prefix)) continue;
      dirDocCounts.putIfAbsent(segments[prefix.length], () => 0);
    }
    for (final document in documents) {
      final logicalPath = document.logicalPath;
      final physicalSegments = document.relativePath?.split('/');
      final inner = logicalPath != null && logicalPath.isNotEmpty
          ? logicalPath.split('/')
          : physicalSegments != null && physicalSegments.length >= 3
          ? physicalSegments.sublist(2)
          : <String>[document.title];
      if (inner.length < prefix.length) continue;
      var matched = true;
      for (var i = 0; i < prefix.length; i++) {
        if (inner[i] != prefix[i]) {
          matched = false;
          break;
        }
      }
      if (!matched) continue;
      if (inner.length == prefix.length + 1) {
        docs.add(document);
      } else {
        final name = inner[prefix.length];
        dirDocCounts[name] = (dirDocCounts[name] ?? 0) + 1;
        final existing = dirLatestUpdated[name];
        if (existing == null || document.updatedAt.isAfter(existing)) {
          dirLatestUpdated[name] = document.updatedAt;
        }
      }
    }
    final dirs = dirDocCounts.keys.toList()..sort();
    docs.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return (
      dirs: dirs,
      dirDocCounts: dirDocCounts,
      dirLatestUpdated: dirLatestUpdated,
      docs: docs,
    );
  }

  bool _startsWithPath(List<String> path, List<String> prefix) {
    if (path.length < prefix.length) return false;
    for (var index = 0; index < prefix.length; index++) {
      if (path[index] != prefix[index]) return false;
    }
    return true;
  }

  void _toggleSelection(ReadingDocument document) {
    setState(() {
      if (!_selectedIds.add(document.id)) {
        _selectedIds.remove(document.id);
      }
    });
  }

  void _toggleDirectorySelection(String logicalPath) {
    setState(() {
      if (!_selectedDirectories.add(logicalPath)) {
        _selectedDirectories.remove(logicalPath);
      }
    });
  }

  void _selectForDrag(ReadingDocument document) {
    setState(() {
      _selectedIds.add(document.id);
      _dragging = true;
    });
    unawaited(_loadDropTargets());
  }

  void _selectDirectoryForDrag(String logicalPath) {
    setState(() {
      _selectedDirectories.add(logicalPath);
      _dragging = true;
    });
    unawaited(_loadDropTargets());
  }

  void _finishDrag() {
    if (!mounted) return;
    _cancelExpandedDropCollapse();
    _lastDragGlobalPosition = null;
    setState(() {
      _dragging = false;
      _expandedDropSelection = null;
    });
  }

  Future<void> _loadDropTargets() async {
    try {
      final folders = await MoyueStorageService.instance.loadFolders();
      if (!mounted) return;
      final destinations = folders.isEmpty
          ? widget.initialDestinations
          : folders;
      final currentMatches = destinations.where(
        (folder) => folder.id == _folder.id,
      );
      if (currentMatches.isNotEmpty) _folder = currentMatches.first;
      setState(
        () => _dropTargets = _buildMoveDestinations([
          _folder,
          ...destinations.where((folder) => folder.id != _folder.id),
        ]),
      );
    } on Object {
      // “阅读首页”目标不依赖数据库，即使其他文件夹加载失败，
      // 文档仍然可以从当前文件夹拖回首页。
    }
  }

  List<_MoveDestination> _buildMoveDestinations(List<LibraryFolder> folders) {
    final uniqueFolders = <String, LibraryFolder>{
      for (final folder in folders) folder.id: folder,
    }.values.toList(growable: false);
    return [
      const _MoveDestination.library(),
      for (final folder in uniqueFolders.skip(1))
        _MoveDestination.folder(folder),
      if (uniqueFolders.isNotEmpty)
        _MoveDestination.folder(uniqueFolders.first),
      for (final folder in uniqueFolders)
        for (final path in _logicalDirectoryPaths(folder))
          _MoveDestination.folder(folder, logicalPath: path),
    ];
  }

  List<String> _logicalDirectoryPaths(LibraryFolder folder) {
    final paths = <String>{...folder.subfolderPaths};
    void addParents(String value) {
      var current = value;
      while (current.isNotEmpty && current != '.') {
        paths.add(current);
        final slash = current.lastIndexOf('/');
        current = slash < 0 ? '' : current.substring(0, slash);
      }
    }

    for (final document in folder.documents) {
      final logicalPath = document.logicalPath;
      if (logicalPath == null || !logicalPath.contains('/')) continue;
      addParents(logicalPath.substring(0, logicalPath.lastIndexOf('/')));
    }
    return paths.toList()..sort();
  }

  Future<void> _showExpandedDropTargets(_FolderMovePayload selection) async {
    if (!mounted || !_dragging || _expandedDropSelection != null) return;
    _cancelExpandedDropCollapse();
    setState(() => _expandedDropSelection = selection);
  }

  Future<void> _acceptExpandedDestination(_MoveDestination target) async {
    final selection = _expandedDropSelection;
    if (selection == null) return;
    _cancelExpandedDropCollapse();
    if (mounted) setState(() => _expandedDropSelection = null);
    await _moveItems(selection, target);
  }

  void _handleFolderDragUpdate(DragUpdateDetails details) {
    _lastDragGlobalPosition = details.globalPosition;
    if (_expandedDropSelection == null) {
      _cancelExpandedDropCollapse();
      return;
    }
    final bounds = _expandedDropBounds;
    if (bounds == null) return;
    if (bounds.inflate(8).contains(details.globalPosition)) {
      _cancelExpandedDropCollapse();
      return;
    }
    if (_collapseExpandedTimer?.isActive ?? false) return;
    _collapseExpandedTimer = Timer(const Duration(milliseconds: 90), () {
      _collapseExpandedTimer = null;
      if (!mounted || !_dragging || _expandedDropSelection == null) return;
      final position = _lastDragGlobalPosition;
      final currentBounds = _expandedDropBounds;
      if (position == null ||
          currentBounds == null ||
          currentBounds.inflate(8).contains(position)) {
        return;
      }
      setState(() => _expandedDropSelection = null);
    });
  }

  Rect? get _expandedDropBounds {
    final renderObject = _expandedDropAreaKey.currentContext
        ?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return null;
    return renderObject.localToGlobal(Offset.zero) & renderObject.size;
  }

  void _cancelExpandedDropCollapse() {
    _collapseExpandedTimer?.cancel();
    _collapseExpandedTimer = null;
  }

  Future<void> _showSelectionActions() async {
    final selected = _folder.documents
        .where((document) => _selectedIds.contains(document.id))
        .toList(growable: false);
    final selection = _FolderMovePayload(
      sourceRoot: _folder,
      documents: selected,
      directories: _selectedDirectories.toList(growable: false),
    );
    final action = await showMoyueActionMenu<String>(
      context: context,
      title: context.l10n.selectedItems(_selectionCount),
      actions: [
        MoyueMenuAction(
          value: 'move',
          label: context.l10n.moveTo,
          icon: Icons.drive_file_move_outline,
        ),
        if (selected.isNotEmpty || _selectedDirectories.isNotEmpty)
          MoyueMenuAction(
            value: 'share',
            label: context.l10n.shareSelectedItems,
            icon: Icons.ios_share_rounded,
          ),
        if (_selectedDirectories.isEmpty && selected.isNotEmpty)
          MoyueMenuAction(
            value: 'share-folder',
            label: context.l10n.shareEntireFolder,
            icon: Icons.folder_zip_outlined,
          ),
        MoyueMenuAction(
          value: 'delete',
          label: context.l10n.delete,
          icon: Icons.delete_rounded,
          destructive: true,
        ),
      ],
    );
    if (!mounted || action == null) return;
    if (action == 'move') {
      await _chooseMoveDestination(selection);
    } else if (action == 'share') {
      await _shareSelectedFolderItems(
        selected,
        _selectedDirectories.toList(growable: false),
      );
    } else if (action == 'share-folder') {
      await _shareCurrentFolder();
    } else if (action == 'delete') {
      await _deleteSelected();
    }
  }

  Future<void> _chooseMoveDestination(_FolderMovePayload selection) async {
    if (!mounted) return;
    final List<LibraryFolder> folders;
    try {
      folders = await MoyueStorageService.instance.loadFolders();
    } on Object catch (error, stack) {
      logMoyueFailure('Load move destinations', error, stack);
      if (mounted) showMoyueSnackBar(context, context.l10n.libraryLoadFailed);
      return;
    }
    final currentMatches = folders.where((folder) => folder.id == _folder.id);
    if (currentMatches.isNotEmpty) _folder = currentMatches.first;
    final targets = _buildMoveDestinations([
      _folder,
      ...folders.where((folder) => folder.id != _folder.id),
    ]).where(selection.canMoveTo).toList(growable: false);
    if (!mounted) return;
    if (targets.isEmpty) {
      await _showNotice(
        context,
        context.l10n.noAvailableLocation,
        context.l10n.noAvailableLocationDescription,
      );
      return;
    }
    final target = await showMoyueActionMenu<_MoveDestination>(
      context: context,
      title: context.l10n.moveToTitle,
      actions: [
        for (final target in targets)
          MoyueMenuAction(
            value: target,
            label: target.label(context),
            icon: target.isLibrary ? Icons.home_outlined : Icons.folder_rounded,
          ),
      ],
    );
    if (target != null && mounted) await _moveItems(selection, target);
  }

  Future<void> _shareSelectedFolderItems(
    List<ReadingDocument> documents,
    List<String> directories,
  ) async {
    try {
      // A selected parent already contains every selected descendant. Export
      // only the highest selected directories to avoid duplicate packages.
      final topDirectories = directories
          .where((path) {
            return !directories.any(
              (other) => other != path && path.startsWith('$other/'),
            );
          })
          .toList(growable: false);
      final standaloneDocuments = documents
          .where((document) {
            final path = document.logicalPath;
            if (path == null) return true;
            return !topDirectories.any(
              (directory) => path.startsWith('$directory/'),
            );
          })
          .toList(growable: false);
      final exports = await Future.wait([
        for (final directory in topDirectories)
          MoyueStorageService.instance.exportSubfolder(_folder, directory),
      ]);
      if (!mounted) return;
      await SystemShareService.shareSelection(
        context,
        documents: standaloneDocuments,
        folders: exports,
      );
    } on Object catch (error, stack) {
      logMoyueFailure('Library operation', error, stack);
      if (mounted) {
        await _showNotice(
          context,
          context.l10n.shareFailed,
          documentFailureMessage(context, error),
        );
      }
    }
  }

  Future<void> _shareCurrentFolder() async {
    try {
      final export = await MoyueStorageService.instance.exportFolder(_folder);
      if (!mounted) return;
      await SystemShareService.shareMoyue(context, export);
    } on Object catch (error, stack) {
      logMoyueFailure('Library operation', error, stack);
      if (mounted) {
        await _showNotice(
          context,
          context.l10n.shareFailed,
          documentFailureMessage(context, error),
        );
      }
    }
  }

  Future<void> _moveItems(
    _FolderMovePayload selection,
    _MoveDestination target,
  ) async {
    try {
      await MoyueStorageService.instance.moveFolderItems(
        sourceRoot: selection.sourceRoot,
        documents: selection.documents,
        subfolderPaths: selection.directories,
        targetRoot: target.folder,
        targetParentPath: target.logicalPath,
      );
      if (!mounted) return;
      setState(() {
        _selectedIds.clear();
        _selectedDirectories.clear();
        _dragging = false;
        _expandedDropSelection = null;
      });
      final folders = await MoyueStorageService.instance.loadFolders();
      if (!mounted) return;
      final current = folders.where((folder) => folder.id == _folder.id);
      if (current.isEmpty) {
        moyuePopCurrentRoute(context);
      } else {
        setState(() => _folder = current.first);
      }
    } on Object catch (error, stack) {
      logMoyueFailure('Library operation', error, stack);
      if (!mounted) return;
      setState(() => _dragging = false);
      await _showNotice(
        context,
        context.l10n.moveFailed,
        documentFailureMessage(context, error),
      );
    }
  }

  Future<void> _reloadFolder() async {
    final generation = ++_reloadGeneration;
    final changed = MoyueStorageService.instance.changedDocument;
    if (changed != null && !_indexReloading) {
      if (mounted && changed.folderId == _folder.id) {
        setState(() => _folder = _folder.updateDocument(changed));
        unawaited(_progress.load(_childrenOf(_folder.documents).docs));
      }
      return;
    }
    _indexReloading = true;
    try {
      final folders = await MoyueStorageService.instance.loadFolders();
      final matches = folders.where((folder) => folder.id == _folder.id);
      if (mounted && generation == _reloadGeneration && matches.isNotEmpty) {
        setState(() => _folder = matches.first);
        unawaited(_progress.load(_childrenOf(_folder.documents).docs));
      }
    } on Object catch (error, stack) {
      logMoyueFailure('Load folder', error, stack);
      if (mounted &&
          generation == _reloadGeneration &&
          ModalRoute.of(context)?.isCurrent == true) {
        showMoyueSnackBar(context, context.l10n.libraryLoadFailed);
      }
    } finally {
      if (generation == _reloadGeneration) _indexReloading = false;
    }
  }

  Future<void> _deleteSelected() async {
    if (_deleting || !_selecting) return;
    final storage = MoyueStorageService.instance;
    final folder = _folder;
    final includesFolders = _selectedDirectories.isNotEmpty;
    final actions = <({Future<void> Function() delete, VoidCallback deselect})>[
      for (final document in folder.documents)
        if (_selectedIds.contains(document.id))
          (
            delete: () => storage.deleteDocument(document),
            deselect: () => _selectedIds.remove(document.id),
          ),
      for (final path in _selectedDirectories)
        (
          delete: () =>
              storage.deleteSubfolder(rootFolder: folder, logicalPath: path),
          deselect: () => _selectedDirectories.remove(path),
        ),
    ];
    if (actions.isEmpty) return;
    _deleting = true;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.l10n.deleteProjectsQuestion(actions.length)),
          content: Text(
            includesFolders
                ? context.l10n.deleteFoldersWarning
                : context.l10n.deleteDocumentsWarning,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.delete),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await _deleteLibraryItems(context, actions);
      if (!mounted) return;
      final folders = await MoyueStorageService.instance.loadFolders();
      if (!mounted) return;
      final matches = folders.where((folder) => folder.id == _folder.id);
      if (matches.isEmpty) {
        moyuePopCurrentRoute(context);
        return;
      }
      setState(() {
        _folder = matches.first;
      });
    } on Object catch (error, stack) {
      logMoyueFailure('Reload folder after deletion', error, stack);
      if (mounted) showMoyueSnackBar(context, context.l10n.libraryLoadFailed);
    } finally {
      _deleting = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _renameFolder() async {
    if (_selecting) return;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _FolderNameDialog(
        title: context.l10n.renameFolderTitle,
        actionLabel: context.l10n.save,
        initialValue: _folder.name,
      ),
    );
    if (name == null || name == _folder.name || !mounted) return;
    try {
      await MoyueStorageService.instance.renameFolder(_folder, name);
      if (mounted) setState(() => _folder = _folder.copyWith(name: name));
    } on Object catch (error, stack) {
      logMoyueFailure('Library operation', error, stack);
      if (mounted) {
        await _showNotice(
          context,
          context.l10n.renameFolderTitle,
          documentFailureMessage(context, error),
        );
      }
    }
  }

  Future<void> _showAddMenu() async {
    final action = await showMoyueCreateMenu(context: context);
    if (!mounted) return;
    if (action == MoyueCreateAction.markdown) await _createMarkdown();
    if (action == MoyueCreateAction.folder) await _createSubfolder();
    if (action == MoyueCreateAction.import) await _importDocument();
  }

  Future<void> _createSubfolder() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _FolderNameDialog(
        title: context.l10n.newFolder,
        actionLabel: context.l10n.create,
      ),
    );
    if (name == null || !mounted) return;
    try {
      await MoyueStorageService.instance.createSubfolder(
        rootFolder: _folder,
        parentPath: widget.subPath,
        name: name,
      );
      await _reloadFolder();
    } on Object catch (error, stack) {
      logMoyueFailure('Library operation', error, stack);
      if (mounted) {
        await _showNotice(
          context,
          context.l10n.newFolder,
          context.l10n.folderCreateFailed(
            documentFailureMessage(context, error),
          ),
        );
      }
    }
  }

  Future<void> _createMarkdown() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _FolderNameDialog(
        title: context.l10n.newMarkdown,
        actionLabel: context.l10n.create,
      ),
    );
    if (name == null || !mounted) return;
    try {
      final document = await MoyueStorageService.instance
          .createMarkdownInFolder(
            folder: _folder,
            title: name,
            logicalDirectory: widget.subPath,
          );
      await _reloadFolder();
      if (!mounted) return;
      Navigator.of(context).restorablePush<ReadingDocument?>(
        markdownEditorRoute,
        arguments: markdownEditorArguments(document),
      );
    } on Object catch (error, stack) {
      logMoyueFailure('Library operation', error, stack);
      if (mounted) {
        showMoyueSnackBar(
          context,
          context.l10n.createMarkdownFailed(
            documentFailureMessage(context, error),
          ),
        );
      }
    }
  }

  Future<void> _importDocument() async {
    final l10n = context.l10n;
    try {
      final file = await FilePicker.pickFile(type: FileType.any);
      if (file == null || !mounted) return;
      if (!DocumentImportPolicy.supportsFileName(file.name)) {
        await _showUnsupportedImportDialog(context, file.name);
        return;
      }
      final extension = DocumentImportPolicy.extensionOf(file.name);
      final bytes = await file.readAsBytes();
      if (DocumentImportPolicy.textExtensions.contains(extension) &&
          bytes.length > 8 * 1024 * 1024) {
        throw DocumentFailure(
          DocumentFailureReason.textTooLarge,
          l10n.documentTextLimit,
        );
      }
      await MoyueStorageService.instance.importDocumentPackageIntoFolder(
        folder: _folder,
        fileName: file.name,
        bytes: bytes,
        logicalDirectory: widget.subPath,
      );
      await _reloadFolder();
    } on Object catch (error, stack) {
      logMoyueFailure('Library operation', error, stack);
      if (mounted) {
        showMoyueSnackBar(
          context,
          context.l10n.importFailed(documentFailureMessage(context, error)),
        );
      }
    }
  }
}

/// 包内子目录横条：进入后展示该物理目录下的递归内容。
class _SubDirTile extends StatelessWidget {
  const _SubDirTile({
    required this.name,
    required this.docCount,
    this.latestUpdatedAt,
    required this.selected,
    required this.onTap,
    this.selecting = false,
    this.elevated = false,
    this.titleHeroTag,
  });

  final String name;
  final int docCount;
  final DateTime? latestUpdatedAt;
  final bool selected;
  final bool selecting;
  final VoidCallback onTap;
  final bool elevated;
  final Object? titleHeroTag;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final subtitle = [
      context.l10n.documentCount(docCount),
      if (latestUpdatedAt != null)
        _formatDocumentTime(context, latestUpdatedAt!),
    ].join(' · ');
    return _LibraryFolderRow(
      selected: selected,
      selecting: selecting,
      elevated: elevated,
      titleHeroTag: titleHeroTag,
      onTap: onTap,
      title: name,
      subtitle: subtitle,
      icon: Icon(
        selected ? Icons.folder_rounded : Icons.folder_outlined,
        size: 22,
        color: selected ? colors.onSurface : colors.onSurfaceVariant,
      ),
    );
  }
}

class _DraggableSubDirTile extends StatelessWidget {
  const _DraggableSubDirTile({
    required this.name,
    required this.docCount,
    this.latestUpdatedAt,
    required this.selected,
    this.selecting = false,
    required this.dragData,
    required this.onTap,
    required this.onDragStarted,
    required this.onDragUpdate,
    required this.onDragEnd,
    this.titleHeroTag,
  });

  final String name;
  final int docCount;
  final DateTime? latestUpdatedAt;
  final bool selected;
  final bool selecting;
  final _FolderMovePayload Function() dragData;
  final VoidCallback onTap;
  final VoidCallback onDragStarted;
  final ValueChanged<DragUpdateDetails> onDragUpdate;
  final VoidCallback onDragEnd;
  final Object? titleHeroTag;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width - 32;
    final tile = _SubDirTile(
      name: name,
      docCount: docCount,
      latestUpdatedAt: latestUpdatedAt,
      selected: selected,
      selecting: selecting,
      titleHeroTag: titleHeroTag,
      onTap: onTap,
    );
    return _DeferredLongPressDraggable<_FolderMovePayload>(
      buildData: dragData,
      hapticFeedbackOnStart: true,
      onDragStarted: onDragStarted,
      onDragUpdate: onDragUpdate,
      onDragEnd: (_) => onDragEnd(),
      feedback: _DragFeedbackScale(
        child: SizedBox(
          width: width,
          child: _SubDirTile(
            name: name,
            docCount: docCount,
            latestUpdatedAt: latestUpdatedAt,
            selected: true,
            selecting: true,
            elevated: true,
            onTap: () {},
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.35, child: tile),
      child: tile,
    );
  }
}

class _FolderNameDialog extends StatefulWidget {
  const _FolderNameDialog({
    required this.title,
    required this.actionLabel,
    this.initialValue = '',
  });

  final String title;
  final String actionLabel;
  final String initialValue;

  @override
  State<_FolderNameDialog> createState() => _FolderNameDialogState();
}

class _FolderNameDialogState extends State<_FolderNameDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _controller.text.length,
    );
  }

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

String _formatDocumentTime(BuildContext context, DateTime updatedAt) {
  final l10n = context.l10n;
  final local = updatedAt.toLocal();
  final now = DateTime.now();
  final diff = now.difference(local);
  if (diff.inSeconds >= 0 && diff.inMinutes < 1) return l10n.justNow;
  final today = DateTime.utc(now.year, now.month, now.day);
  final day = DateTime.utc(local.year, local.month, local.day);
  final dayDiff = today.difference(day).inDays;
  if (dayDiff == 0) {
    return l10n.todayAt(DateFormat('HH:mm').format(local));
  }
  if (dayDiff == 1) return l10n.yesterday;
  if (local.year == now.year) {
    return Localizations.localeOf(context).languageCode == 'zh'
        ? DateFormat('M月d日').format(local)
        : DateFormat('MMM d').format(local);
  }
  return DateFormat('yyyy-MM-dd').format(local);
}

String _documentActivityLabel(BuildContext context, ReadingDocument document) {
  final l10n = context.l10n;
  if (document.editedAt case final edited?) {
    return l10n.documentEditedAt(_formatDocumentTime(context, edited));
  }
  if (document.createdAt case final added?) {
    final time = _formatDocumentTime(context, added);
    return switch (document.origin) {
      DocumentOrigin.created => l10n.documentCreatedAt(time),
      DocumentOrigin.imported => l10n.documentImportedAt(time),
      null => l10n.documentAddedAt(time),
    };
  }
  return _formatDocumentTime(context, document.updatedAt);
}

class _DocumentTile extends StatelessWidget {
  const _DocumentTile({
    required this.document,
    required this.onTap,
    this.onLongPress,
    required this.selected,
    this.selecting = false,
    required this.progress,
    this.elevated = false,
    this.titleHeroTag,
  });
  final ReadingDocument document;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final bool selecting;
  final ValueNotifier<ReadingProgress?> progress;
  final bool elevated;
  final Object? titleHeroTag;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    final formatTag = document.kind == DocumentKind.markdown ? 'MD' : 'HTML';
    final metaStyle = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final showMark = selecting || selected;

    return PaperSelectableRow(
      selected: selected,
      elevated: elevated,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      onTap: onTap,
      onLongPress: onLongPress,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: MoyueTitleHero(
                          tag: elevated ? null : titleHeroTag,
                          title: document.title,
                          style: theme.textTheme.titleMedium,
                          child: ScrollingTitle(
                            document.title,
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5.5,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerHighest.withValues(
                            alpha: 0.75,
                          ),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          formatTag,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 10.5,
                            letterSpacing: 0.5,
                            fontWeight: FontWeight.w600,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _documentActivityLabel(context, document),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: metaStyle,
                        ),
                      ),
                      ValueListenableBuilder<ReadingProgress?>(
                        valueListenable: progress,
                        builder: (context, saved, _) {
                          final fraction = saved?.fraction ?? 0;
                          if (fraction <= 0) return const SizedBox.shrink();
                          final label = fraction >= 1
                              ? l10n.readingCompleted
                              : l10n.documentReadingProgress(
                                  (fraction * 100).round().clamp(1, 99),
                                );
                          return Padding(
                            padding: const EdgeInsetsDirectional.only(start: 8),
                            child: Text(label, style: metaStyle),
                          );
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (showMark) ...[
              const SizedBox(width: 12),
              PaperSelectionMark(selected: selected),
            ],
          ],
        ),
      ),
    );
  }
}

class _DraggableDocumentTile<T extends Object> extends StatelessWidget {
  const _DraggableDocumentTile({
    required this.document,
    required this.dragData,
    required this.onTap,
    required this.onDragStarted,
    required this.selected,
    this.selecting = false,
    required this.progress,
    this.onDragUpdate,
    this.onDragEnd,
    this.titleHeroTag,
  });

  final ReadingDocument document;
  final T Function() dragData;
  final VoidCallback onTap;
  final VoidCallback onDragStarted;
  final ValueChanged<DragUpdateDetails>? onDragUpdate;
  final VoidCallback? onDragEnd;
  final bool selected;
  final bool selecting;
  final ValueNotifier<ReadingProgress?> progress;
  final Object? titleHeroTag;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width - 32;
    final tile = _DocumentTile(
      document: document,
      progress: progress,
      titleHeroTag: titleHeroTag,
      onTap: onTap,
      // 交由 LongPressDraggable 独占长按手势，避免内层 InkWell 抢占
      // gesture arena 导致“能选择但拖不起来”。
      onLongPress: null,
      selected: selected,
      selecting: selecting,
    );
    return _DeferredLongPressDraggable<T>(
      buildData: dragData,
      hapticFeedbackOnStart: true,
      onDragStarted: onDragStarted,
      onDragUpdate: onDragUpdate,
      onDragEnd: (_) => onDragEnd?.call(),
      feedback: _DragFeedbackScale(
        child: SizedBox(
          width: width,
          child: _DocumentTile(
            document: document,
            progress: progress,
            onTap: () {},
            onLongPress: null,
            selected: true,
            selecting: true,
            elevated: true,
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.35, child: tile),
      child: tile,
    );
  }
}

/// Flutter reads [data] when it creates the drag avatar. Snapshot the current
/// selection then so building or scrolling a row needs no selection scan.
class _DeferredLongPressDraggable<T extends Object>
    extends LongPressDraggable<T> {
  const _DeferredLongPressDraggable({
    required this.buildData,
    required super.child,
    required super.feedback,
    super.childWhenDragging,
    super.hapticFeedbackOnStart,
    super.onDragStarted,
    super.onDragUpdate,
    super.onDragEnd,
  });

  final T Function() buildData;

  @override
  T get data => buildData();
}

/// Smoothly shrinks a lifted drag feedback card to 0.82 so drop targets stay
/// legible while maintaining 1:1 pointer tracking.
class _DragFeedbackScale extends StatelessWidget {
  const _DragFeedbackScale({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final disabled =
        moyueReduceMotionOf(context) || MoyueMotion.isInkModeOf(context);
    if (disabled) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 1.0, end: 0.82),
      duration: MoyueMotion.duration(
        context,
        const Duration(milliseconds: 220),
      ),
      curve: MoyueMotion.continuityCurve,
      builder: (context, scale, builtChild) =>
          Transform.scale(scale: scale, child: builtChild),
      child: child,
    );
  }
}

class _FolderDropTray extends StatefulWidget {
  const _FolderDropTray({
    required this.targets,
    required this.onMove,
    required this.onExpand,
  });

  final List<_MoveDestination> targets;
  final Future<void> Function(
    _FolderMovePayload selection,
    _MoveDestination target,
  )
  onMove;
  final Future<void> Function(_FolderMovePayload selection) onExpand;

  @override
  State<_FolderDropTray> createState() => _FolderDropTrayState();
}

class _FolderDropTrayState extends State<_FolderDropTray> {
  Timer? _expandTimer;

  @override
  void dispose() {
    _expandTimer?.cancel();
    super.dispose();
  }

  void _scheduleExpand(_FolderMovePayload selection) {
    if (_expandTimer?.isActive ?? false) return;
    _expandTimer = Timer(
      const Duration(milliseconds: 320),
      () => unawaited(widget.onExpand(selection)),
    );
  }

  void _cancelExpand() {
    _expandTimer?.cancel();
    _expandTimer = null;
  }

  @override
  Widget build(BuildContext context) => GlassContainer(
    height: 76,
    width: double.infinity,
    useOwnLayer: true,
    quality: GlassQuality.premium,
    settings: moyueGlassSettings(context),
    shape: const LiquidRoundedSuperellipse(borderRadius: 18),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    child: Row(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.drive_file_move_outline, size: 20),
              const SizedBox(height: 2),
              Text(
                context.l10n.moveToTitle,
                style: const TextStyle(fontSize: 11),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              const estimatedTargetWidth = 108.0;
              final capacity = (constraints.maxWidth / estimatedTargetWidth)
                  .floor()
                  .clamp(1, widget.targets.length);
              final overflow = widget.targets.length > capacity;
              final visibleCount = overflow
                  ? (capacity - 1).clamp(0, widget.targets.length)
                  : capacity;
              final visible = widget.targets.take(visibleCount).toList();
              return Row(
                children: [
                  for (var index = 0; index < visible.length; index++) ...[
                    Flexible(
                      child: _MoveTargetChip(
                        target: visible[index],
                        onAccept: widget.onMove,
                      ),
                    ),
                    if (index != visible.length - 1 || overflow)
                      const SizedBox(width: 8),
                  ],
                  if (overflow)
                    Expanded(
                      child: DragTarget<_FolderMovePayload>(
                        onWillAcceptWithDetails: (details) =>
                            widget.targets.any(details.data.canMoveTo),
                        onMove: (details) => _scheduleExpand(details.data),
                        onLeave: (_) => _cancelExpand(),
                        onAcceptWithDetails: (details) {
                          _cancelExpand();
                          unawaited(widget.onExpand(details.data));
                        },
                        builder: (context, candidates, _) => _MoveTargetSurface(
                          icon: Icons.more_horiz_rounded,
                          label: context.l10n.moreFolders,
                          active: candidates.isNotEmpty,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    ),
  );
}

class _MoveTargetChip extends StatelessWidget {
  const _MoveTargetChip({required this.target, required this.onAccept});

  final _MoveDestination target;
  final Future<void> Function(
    _FolderMovePayload selection,
    _MoveDestination target,
  )
  onAccept;

  @override
  Widget build(BuildContext context) => DragTarget<_FolderMovePayload>(
    onWillAcceptWithDetails: (details) => details.data.canMoveTo(target),
    onAcceptWithDetails: (details) => onAccept(details.data, target),
    builder: (context, candidates, _) => _MoveTargetSurface(
      icon: target.isLibrary ? Icons.home_outlined : Icons.folder_rounded,
      label: target.label(context),
      active: candidates.isNotEmpty,
    ),
  );
}

class _MoveTargetSurface extends StatelessWidget {
  const _MoveTargetSurface({
    required this.icon,
    required this.label,
    required this.active,
  });

  final IconData icon;
  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: moyueMotionDuration(context, const Duration(milliseconds: 140)),
      constraints: const BoxConstraints(minWidth: 88, minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: active
            ? colors.onSurface.withValues(alpha: 0.12)
            : colors.surface.withValues(alpha: 0.28),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: active
              ? colors.onSurface.withValues(alpha: 0.45)
              : colors.outlineVariant,
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18),
          const SizedBox(width: 7),
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
  }
}

class _ExpandedFolderDropSheet extends StatefulWidget {
  const _ExpandedFolderDropSheet({
    required this.targets,
    required this.onAccept,
  });

  final List<_MoveDestination> targets;
  final Future<void> Function(_MoveDestination target) onAccept;

  @override
  State<_ExpandedFolderDropSheet> createState() =>
      _ExpandedFolderDropSheetState();
}

class _ExpandedFolderDropSheetState extends State<_ExpandedFolderDropSheet> {
  final ScrollController _scrollController = ScrollController();
  Timer? _autoScrollTimer;

  @override
  void dispose() {
    _autoScrollTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _handleDragMove(DragTargetDetails<_FolderMovePayload> details) {
    final screenHeight = MediaQuery.sizeOf(context).height;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final nearBottom = details.offset.dy > screenHeight - bottomInset - 92;
    if (!nearBottom) {
      _stopAutoScroll();
      return;
    }
    _startAutoScroll();
  }

  void _startAutoScroll() {
    if (_autoScrollTimer?.isActive ?? false) return;
    _autoScrollTimer = Timer.periodic(const Duration(milliseconds: 32), (_) {
      if (!_scrollController.hasClients) return;
      final position = _scrollController.position;
      final next = (position.pixels + 14).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if (next == position.pixels) {
        _stopAutoScroll();
      } else {
        _scrollController.jumpTo(next);
      }
    });
  }

  void _stopAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
  }

  @override
  Widget build(BuildContext context) => MoyueMaterialSheet(
    expand: true,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              context.l10n.dragToDestination,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: GridView.builder(
              key: const ValueKey('expanded-folder-target-grid'),
              controller: _scrollController,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
                mainAxisExtent: 56,
              ),
              itemCount: widget.targets.length,
              itemBuilder: (context, index) {
                final target = widget.targets[index];
                return DragTarget<_FolderMovePayload>(
                  onWillAcceptWithDetails: (details) =>
                      details.data.canMoveTo(target),
                  onMove: _handleDragMove,
                  onAcceptWithDetails: (_) =>
                      unawaited(widget.onAccept(target)),
                  builder: (context, candidates, _) => _MoveTargetSurface(
                    icon: target.isLibrary
                        ? Icons.home_outlined
                        : Icons.folder_rounded,
                    label: target.label(context),
                    active: candidates.isNotEmpty,
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 56,
            width: double.infinity,
            child: DragTarget<_FolderMovePayload>(
              key: const ValueKey('expanded-folder-auto-scroll-target'),
              onWillAcceptWithDetails: (_) {
                _startAutoScroll();
                return true;
              },
              onMove: (_) => _startAutoScroll(),
              onLeave: (_) => _stopAutoScroll(),
              builder: (context, candidates, _) => AnimatedContainer(
                duration: moyueMotionDuration(
                  context,
                  const Duration(milliseconds: 120),
                ),
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: candidates.isEmpty
                      ? Colors.transparent
                      : Theme.of(context).colorScheme.primary
                            .withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(context.l10n.dragToScroll),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _MoveDestination {
  const _MoveDestination.library() : folder = null, logicalPath = '';
  const _MoveDestination.folder(this.folder, {this.logicalPath = ''});

  final LibraryFolder? folder;
  final String logicalPath;
  bool get isLibrary => folder == null;
  String label(BuildContext context) {
    if (isLibrary) return context.l10n.readingHome;
    if (logicalPath.isEmpty) return folder!.name;
    return '${folder!.name} / ${logicalPath.replaceAll('/', ' / ')}';
  }
}

class _FolderMovePayload {
  const _FolderMovePayload({
    required this.sourceRoot,
    this.documents = const [],
    this.directories = const [],
  });

  final LibraryFolder sourceRoot;
  final List<ReadingDocument> documents;
  final List<String> directories;

  bool canMoveTo(_MoveDestination target) {
    if (target.isLibrary) {
      // 子目录不能被拆散成首页单文档；若未来支持“提升为根文件夹”，
      // 应在存储层增加独立事务后再开放此目标。
      return directories.isEmpty && documents.isNotEmpty;
    }
    final targetFolder = target.folder!;
    if (targetFolder.id != sourceRoot.id) {
      return documents.isNotEmpty || directories.isNotEmpty;
    }
    for (final directory in directories) {
      if (target.logicalPath == directory ||
          target.logicalPath.startsWith('$directory/')) {
        return false;
      }
    }
    final hasMovableDirectory = directories.any((directory) {
      final slash = directory.lastIndexOf('/');
      final parent = slash < 0 ? '' : directory.substring(0, slash);
      return parent != target.logicalPath;
    });
    final hasMovableDocument = documents.any((document) {
      final logicalPath = document.logicalPath ?? '';
      final slash = logicalPath.lastIndexOf('/');
      final parent = slash < 0 ? '' : logicalPath.substring(0, slash);
      return document.folderId != targetFolder.id ||
          parent != target.logicalPath;
    });
    return hasMovableDirectory || hasMovableDocument;
  }
}

class _LibraryMovePayload {
  const _LibraryMovePayload({required this.documents, required this.folders});

  final List<ReadingDocument> documents;
  final List<LibraryFolder> folders;
}

Future<void> _deleteLibraryItems(
  BuildContext context,
  List<({Future<void> Function() delete, VoidCallback deselect})> actions,
) async {
  var failed = 0;
  for (final action in actions) {
    try {
      await action.delete();
      action.deselect();
    } on Object catch (error, stack) {
      failed++;
      logMoyueFailure('Delete library item', error, stack);
    }
  }
  if (!context.mounted || failed == 0) return;
  final completed = actions.length - failed;
  showMoyueSnackBar(
    context,
    completed == 0
        ? context.l10n.deleteOperationFailed
        : context.l10n.deletePartiallyFailed(completed, failed),
  );
}

Future<void> _showNotice(
  BuildContext context,
  String title,
  String message,
) async {
  showMoyueSnackBar(context, message, title: title);
}

class _LibraryEntranceItem extends StatelessWidget {
  const _LibraryEntranceItem({
    required this.animation,
    required this.index,
    required this.maxAnimatedItems,
    required this.reduced,
    required this.child,
    this.translate = true,
  });

  final Animation<double> animation;
  final int index;
  final int maxAnimatedItems;
  final bool reduced;
  final bool translate;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final step = maxAnimatedItems <= 1 ? 0.0 : 0.5 / (maxAnimatedItems - 1);
    final start = reduced ? 0.0 : (index * step).clamp(0.0, 0.5);
    final end = reduced ? 1.0 : (start + 0.5).clamp(0.0, 1.0);
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final raw = ((animation.value - start) / (end - start)).clamp(0.0, 1.0);
        final t = reduced ? raw : MoyueMotion.continuityCurve.transform(raw);
        final opacity = t.clamp(0.0, 1.0);
        final content = translate && !reduced
            ? Transform.translate(
                offset: Offset(0, 14.0 * (1.0 - t)),
                child: child,
              )
            : child!;
        return Opacity(
          opacity: opacity,
          alwaysIncludeSemantics: true,
          child: content,
        );
      },
    );
  }
}

class _LibraryLoadingPlaceholder extends StatelessWidget {
  const _LibraryLoadingPlaceholder();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: colors.onSurface.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(6),
      ),
    );
    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 4, 28, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final width in const [156.0, 195.0, 124.0, 178.0])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    bar(40, 40),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          bar(width, 12),
                          const SizedBox(height: 8),
                          bar(84, 8),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({
    required this.hasQuery,
    required this.creatingSample,
    required this.onOpenSample,
    required this.onCreate,
    required this.onImport,
  });
  final bool hasQuery;
  final bool creatingSample;
  final VoidCallback onOpenSample;
  final VoidCallback onCreate;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    if (hasQuery) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(22, 32, 22, 120),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.noMatchingDocuments, style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              l10n.tryAnotherKeyword,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 28, 22, 120),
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
          Text(l10n.noDocuments, style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Text(
              l10n.emptyLibraryNote,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            key: const ValueKey('open-sample-document-button'),
            onPressed: creatingSample ? null : onOpenSample,
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              side: BorderSide(color: colors.outlineVariant),
            ),
            icon: creatingSample
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.menu_book_outlined, size: 18),
            label: Text(l10n.createSampleDocument),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              TextButton.icon(
                onPressed: onCreate,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                ),
                icon: const Icon(Icons.edit_note_rounded, size: 18),
                label: Text(l10n.newMarkdown),
              ),
              TextButton.icon(
                onPressed: onImport,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                ),
                icon: const Icon(Icons.file_open_outlined, size: 18),
                label: Text(l10n.importFile),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
