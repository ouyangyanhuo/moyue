import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/display/moyue_responsive.dart';
import 'package:moyue_application/core/files/sample_document.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/widgets/empty_collection.dart';
import 'package:moyue_application/widgets/moyue_alert_dialog.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/core/navigation/moyue_route_registry.dart';
import 'package:moyue_application/widgets/moyue_animated_list_item.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/features/library/move_destination_sheet.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/services/system_share_service.dart';
import 'package:moyue_application/widgets/floating_page_shell.dart';
import 'package:moyue_application/widgets/moyue_create_menu.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';
import 'package:moyue_application/widgets/rename_document_dialog.dart';


import 'package:moyue_application/features/library/library_drag_widgets.dart';

export 'package:moyue_application/features/library/library_drag_widgets.dart'
    show reorderPartitionItems;

import 'package:moyue_application/features/library/library_folder_page.dart';
import 'package:moyue_application/features/library/library_interaction_mixin.dart';

class LibraryPage extends StatefulWidget {
  const LibraryPage({
    required this.documents,
    required this.loading,
    this.folders = const [],
    this.loadFailed = false,
    this.previewMode = false,
    this.onRetry,
    this.onBottomOverlayActiveChanged,
    super.key,
  });
  final List<ReadingDocument> documents;
  final List<LibraryFolder> folders;
  final bool loading;
  final bool loadFailed;
  final bool previewMode;
  final VoidCallback? onRetry;

  /// Notifies the parent shell when the bottom selection bar or drag drop dock
  /// is active so the main navigation dock can smoothly step aside.
  final ValueChanged<bool>? onBottomOverlayActiveChanged;

  @override
  State<LibraryPage> createState() => LibraryPageState();
}

class LibraryPageState extends State<LibraryPage>
    with TickerProviderStateMixin, LibraryDragMixin<LibraryPage> {
  String _query = '';
  final GlobalKey _guideFirstRowKey = GlobalKey();
  final GlobalKey _guideSecondRowKey = GlobalKey();

  @override
  double get dragBottomInset => 148;

  bool _creatingSample = false;
  bool _deleting = false;
  List<LibraryFolder>? _optimisticFolders;
  List<ReadingDocument>? _optimisticDocuments;
  List<LibraryFolder>? _retiringPreviewFolders;
  List<ReadingDocument>? _retiringPreviewDocuments;
  late final AnimationController _previewExit = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  )..addStatusListener(_onPreviewExitStatus);
  late final Animation<double> _previewExitOpacity = Tween<double>(
    begin: 1.0,
    end: 0.0,
  ).animate(CurvedAnimation(parent: _previewExit, curve: Curves.easeOutCubic));
  @override
  final MoyueListReorderTracker reorderTracker = MoyueListReorderTracker();
  String? _visibleQuery;
  String _lastSyncedQuery = '';
  bool _listInitialRevealDone = false;
  Map<Object, int> _exitingItemRanks = const <Object, int>{};
  late List<ReadingDocument> _visibleDocuments;
  late List<LibraryFolder> _visibleFolders;
  static const Duration _emptyRevealDuration = Duration(milliseconds: 280);
  late final _initialReveal = AnimationController(
    vsync: this,
    duration: _emptyRevealDuration,
    value: 0,
  );
  bool _emptyRevealPlayed = false;

  @override
  void initState() {
    super.initState();
    unawaited(progress.load(widget.documents));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _maybeStartInitialReveal();
  }

  @override
  void didUpdateWidget(covariant LibraryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.previewMode &&
        !widget.previewMode &&
        widget.documents.isEmpty &&
        widget.folders.isEmpty &&
        !context.isInkMode) {
      _retiringPreviewFolders = oldWidget.folders;
      _retiringPreviewDocuments = oldWidget.documents;
      _previewExit.duration = moyueReduceMotionOf(context)
          ? MoyueMotion.reducedFade
          : const Duration(milliseconds: 280);
      _previewExit.forward(from: 0);
    } else if (widget.documents.isNotEmpty || widget.folders.isNotEmpty) {
      _retiringPreviewFolders = null;
      _retiringPreviewDocuments = null;
    }
    if (oldWidget.folders != widget.folders) {
      _optimisticFolders = null;
    }
    if (oldWidget.documents != widget.documents) {
      _optimisticDocuments = null;
      unawaited(progress.load(widget.documents));
    }
    _visibleQuery = null;
    _maybeStartInitialReveal();
  }

  void _onPreviewExitStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    reorderTracker.resetForInitialReveal();
    _listInitialRevealDone = false;
    setState(() {
      _retiringPreviewFolders = null;
      _retiringPreviewDocuments = null;
      _visibleQuery = null;
    });
    _initialReveal.duration = moyueReduceMotionOf(context)
        ? MoyueMotion.reducedFade
        : _emptyRevealDuration;
    _initialReveal.forward(from: 0);
  }

  void _replayEmptyStateReveal() {
    final inkMode = context.isInkMode;
    if (inkMode) {
      _initialReveal.value = 1;
      return;
    }
    final reduced = moyueReduceMotionOf(context);
    _initialReveal.duration = reduced
        ? MoyueMotion.reducedFade
        : MoyueMotion.duration(context, _emptyRevealDuration);
    _initialReveal.forward(from: 0);
  }

  void _maybeStartInitialReveal() {
    if (widget.loading) return;
    if (widget.loadFailed) {
      if (_initialReveal.value < 1) _initialReveal.value = 1;
      return;
    }
    if (_emptyRevealPlayed) return;
    _emptyRevealPlayed = true;
    final inkMode = context.isInkMode;
    final reduced = moyueReduceMotionOf(context);
    if (inkMode) {
      _initialReveal.value = 1;
      return;
    }
    if (reduced) {
      _initialReveal.duration = MoyueMotion.reducedFade;
      _initialReveal.forward(from: 0);
      return;
    }
    _initialReveal.duration = MoyueMotion.duration(
      context,
      _emptyRevealDuration,
    );
    _initialReveal.forward(from: 0);
  }

  final Object _importToastOwner = Object();
  bool _reportedBottomOverlayActive = false;

  void _syncBottomOverlayActive() {
    final active = dragging || showSelectionVisuals;
    if (active == _reportedBottomOverlayActive) return;
    _reportedBottomOverlayActive = active;
    final callback = widget.onBottomOverlayActiveChanged;
    if (callback == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) callback(_reportedBottomOverlayActive);
    });
  }

  @override
  void onSelectionOrDragChanged() {
    _syncBottomOverlayActive();
  }

  void _clearSelection() {
    if (!selecting) return;
    setState(() {
      selectedIds.clear();
      selectedFolderKeys.clear();
    });
    _syncBottomOverlayActive();
  }

  void _toggleSelectAllVisible(
    List<LibraryFolder> folders,
    List<ReadingDocument> docs,
  ) {
    final totalVisible = folders.length + docs.length;
    final allSelected =
        totalVisible > 0 &&
        folders.every((f) => selectedFolderKeys.contains(f.id)) &&
        docs.every((d) => selectedIds.contains(d.id));
    setState(() {
      if (allSelected) {
        selectedFolderKeys.clear();
        selectedIds.clear();
      } else {
        for (final f in folders) {
          selectedFolderKeys.add(f.id);
        }
        for (final d in docs) {
          selectedIds.add(d.id);
        }
      }
    });
    _syncBottomOverlayActive();
  }

  @override
  void dispose() {
    if (_reportedBottomOverlayActive) {
      _reportedBottomOverlayActive = false;
      widget.onBottomOverlayActiveChanged?.call(false);
    }
    dismissMoyueOverlayMessage(owner: _importToastOwner);
    progress.dispose();
    reorderTracker.dispose();
    _initialReveal.dispose();
    _previewExit.removeStatusListener(_onPreviewExitStatus);
    _previewExit.dispose();
    super.dispose();
  }

  List<ReadingDocument> get _currentDocuments =>
      _retiringPreviewDocuments ?? _optimisticDocuments ?? widget.documents;

  List<LibraryFolder> get _currentFolders =>
      _retiringPreviewFolders ?? _optimisticFolders ?? widget.folders;

  void _updateVisibleEntries(String query) {
    if (_visibleQuery == query) return;
    _visibleQuery = query;
    final sourceDocs = _currentDocuments;
    final sourceFolders = _currentFolders;
    _visibleDocuments = query.isEmpty
        ? sourceDocs
        : sourceDocs
              .where((document) {
                return document.title.toLowerCase().contains(query) ||
                    document.kind.label.toLowerCase().contains(query) ||
                    (document.bookAuthor?.toLowerCase().contains(query) ??
                        false);
              })
              .toList(growable: false);
    _visibleFolders = query.isEmpty
        ? sourceFolders
        : sourceFolders
              .where((folder) => folder.name.toLowerCase().contains(query))
              .toList(growable: false);
    if (widget.loading || widget.loadFailed) return;
    final ids = <Object>[
      for (final folder in _visibleFolders) 'folder:${folder.id}',
      for (final document in _visibleDocuments) 'doc:${document.id}',
    ];
    final MoyueListChangeKind kind;
    if (!_listInitialRevealDone) {
      _listInitialRevealDone = true;
      kind = ids.isNotEmpty
          ? MoyueListChangeKind.initial
          : MoyueListChangeKind.mutation;
    } else if (query != _lastSyncedQuery) {
      kind = MoyueListChangeKind.filter;
    } else {
      kind = MoyueListChangeKind.mutation;
    }
    _lastSyncedQuery = query;
    reorderTracker.syncOrder(ids, kind: kind);
  }

  LibraryMovePayload _dragSelection({
    ReadingDocument? document,
    LibraryFolder? folder,
  }) => LibraryMovePayload(
    documents: [
      ..._currentDocuments.where((item) => selectedIds.contains(item.id)),
      if (document != null && !selectedIds.contains(document.id)) document,
    ],
    folders: [
      ..._currentFolders.where((item) => selectedFolderKeys.contains(item.id)),
      if (folder != null && !selectedFolderKeys.contains(folder.id)) folder,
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

    final selectingTitle = l10n.selectedItems(selectionCount);
    final inkMode = context.isInkMode;
    final reduced = moyueReduceMotionOf(context);
    final layout = MoyueLayoutMetrics.of(context);
    final shellMetrics = MoyueShellDockMetrics.maybeOf(context);
    final columns = layout.libraryColumns;
    final isGrid = columns > 1;
    final availableWidth = math.max(
      1.0,
      layout.width - (shellMetrics?.horizontalInset ?? 0.0),
    );
    final contentHorizontalInset = MoyueLayoutMetrics.centeredHorizontalInset(
      viewportWidth: availableWidth,
      maxWidth: layout.libraryMaxWidth,
      minInset: 16.0,
    );
    final titleHorizontalInset = math.max(22.0, contentHorizontalInset + 4.0);
    final bottomClearance = MoyueShellDockMetrics.bottomClearanceOf(context);
    final totalEntries = filteredFolders.length + filtered.length;

    final entryIndexByKey = <Key, int>{
      for (var i = 0; i < filteredFolders.length; i++)
        ValueKey('lib-folder-row-${filteredFolders[i].id}'): i,
      for (var i = 0; i < filtered.length; i++)
        ValueKey('lib-doc-row-${filtered[i].id}'): filteredFolders.length + i,
    };
    int? findEntryIndex(Key key) => entryIndexByKey[key];

    Widget wrapRowBody(int index, Widget tile) {
      final Widget guided = index == 0
          ? KeyedSubtree(key: _guideFirstRowKey, child: tile)
          : index == 1
          ? KeyedSubtree(key: _guideSecondRowKey, child: tile)
          : tile;
      if (isGrid || index >= totalEntries - 1) return guided;
      bool isSelectedAt(int i) => i < filteredFolders.length
          ? selectedFolderKeys.contains(filteredFolders[i].id)
          : selectedIds.contains(filtered[i - filteredFolders.length].id);
      final Widget separator;
      if (isSelectedAt(index) || isSelectedAt(index + 1)) {
        separator = const SizedBox(height: 2);
      } else {
        final divider = Divider(
          height: 2,
          thickness: 0.6,
          indent: 8,
          endIndent: 8,
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.55),
        );
        separator = dragging
            ? ValueListenableBuilder<LibraryDragHoverState>(
                valueListenable: hoverState,
                child: divider,
                builder: (context, hover, child) => hover.hidesSeparatorAt(
                  listIndex: index,
                  folderCount: filteredFolders.length,
                )
                    ? const SizedBox(height: 2)
                    : child!,
              )
            : divider;
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [guided, separator],
      );
    }

    Widget buildEntryItem(BuildContext context, int index) {
      final canReorder = query.isEmpty;
      if (index < filteredFolders.length) {
        final folder = filteredFolders[index];
        final dimmed =
            dragging && activeDragFolderKeys.contains(folder.id);
        final folderHeroTag = 'folder-title:root:${folder.id}';
        final sourceKey = 'folder:${folder.id}';
        bool canAcceptFolder(LibraryMovePayload data) =>
            !data.folders.any((item) => item.id == folder.id) &&
            (data.documents.any(
                  (document) => document.folderId != folder.id,
                ) ||
                data.folders.isNotEmpty);
        final folderTile = Builder(
          builder: (rowContext) => DragTarget<LibraryMovePayload>(
            onWillAcceptWithDetails: (details) =>
                canAcceptFolder(details.data),
            onMove: (details) {
              if (!canAcceptFolder(details.data)) return;
              final reorderable =
                  canReorder &&
                  details.data.documents.isEmpty &&
                  details.data.folders.isNotEmpty;
              final zone = resolveFolderDropZone(
                rowContext,
                details,
                canReorder: reorderable,
                horizontal: isGrid,
              );
              if (zone == LibraryFolderDropZone.inside) {
                setHoverFolderDropInside(sourceKey, folder.id);
              } else {
                final gapIndex = zone == LibraryFolderDropZone.after
                    ? index + 1
                    : index;
                final valid =
                    libraryWouldReorderGapChange<LibraryFolder, String>(
                      current: _currentFolders,
                      movingKeys: {
                        for (final item in details.data.folders) item.id,
                      },
                      keyOf: (item) => item.id,
                      gapIndex: gapIndex,
                    );
                setHoverReorderGap(
                  sourceKey: sourceKey,
                  partition: 'folder',
                  gapIndex: gapIndex,
                  anchorIndex: index,
                  valid: valid,
                );
              }
            },
            onLeave: (_) => clearHoverFrom(sourceKey),
            onAcceptWithDetails: (details) {
              final currentHover = hoverState.value;
              final reorderable =
                  canReorder &&
                  details.data.documents.isEmpty &&
                  details.data.folders.isNotEmpty;
              final LibraryFolderDropZone zone;
              if (currentHover.folderKey == folder.id &&
                  currentHover.folderZone == LibraryFolderDropZone.inside) {
                zone = LibraryFolderDropZone.inside;
              } else if (reorderable &&
                  currentHover.partition == 'folder' &&
                  currentHover.insertGapIndex != null) {
                zone = currentHover.insertGapIndex! > index
                    ? LibraryFolderDropZone.after
                    : LibraryFolderDropZone.before;
              } else {
                zone = resolveFolderDropZone(
                  rowContext,
                  details,
                  canReorder: reorderable,
                  horizontal: isGrid,
                );
              }
              clearHoverState();
              if (zone == LibraryFolderDropZone.before ||
                  zone == LibraryFolderDropZone.after) {
                unawaited(
                  _reorderFolders(
                    details.data.folders,
                    folder,
                    insertAfter: zone == LibraryFolderDropZone.after,
                  ),
                );
              } else {
                unawaited(_moveLibraryItems(details.data, folder));
              }
            },
            builder: (context, candidates, _) =>
                ValueListenableBuilder<LibraryDragHoverState>(
                  valueListenable: hoverState,
                  builder: (context, hover, _) {
                    final canReorderCandidate =
                        canReorder &&
                        candidates.any(
                          (c) =>
                              c != null &&
                              c.documents.isEmpty &&
                              c.folders.isNotEmpty,
                        );
                    final dropInside =
                        candidates.isNotEmpty &&
                        (!canReorderCandidate ||
                            (hover.folderKey == folder.id &&
                                hover.folderZone ==
                                    LibraryFolderDropZone.inside));
                    final shift = dimmed
                        ? 0.0
                        : hover.gapShiftFor(
                            rowPartition: 'folder',
                            index: index,
                          );
                    final folderWidget = this.folderTile(
                      id: folder.id,
                      name: folder.name,
                      docCount: folder.documents.length,
                      latestUpdatedAt: libraryLatestDocumentTime(folder.documents),
                      titleHeroTag: folderHeroTag,
                      dragData: () => _dragSelection(folder: folder),
                      dimmed: dimmed,
                      dropTarget: dropInside,
                      onOpen: () {
                        Navigator.of(context).push(
                          moyuePageRoute<void>(
                            context: context,
                            builder: (_) => LibraryFolderPage(
                              folder: folder,
                              initialDestinations: _currentFolders,
                              titleHeroTag: folderHeroTag,
                            ),
                          ),
                        );
                      },
                    );
                    return LibraryReorderRowMotion(
                      shift: shift,
                      horizontal: isGrid,
                      swell: dropInside,
                      showLeadingLine: hover.showsTopLineFor(
                        rowPartition: 'folder',
                        index: index,
                        horizontal: isGrid,
                      ),
                      showTrailingLine: hover.showsBottomLineFor(
                        rowPartition: 'folder',
                        index: index,
                        horizontal: isGrid,
                      ),
                      child: isGrid
                          ? WideLibraryGridCell(
                              inkMode: inkMode,
                              child: folderWidget,
                            )
                          : folderWidget,
                    );
                  },
                ),
          ),
        );
        final folderItemId = 'folder:${folder.id}';
        final exitRank = _exitingItemRanks[folderItemId];
        return MoyueAnimatedListItem(
          key: ValueKey('lib-folder-row-${folder.id}'),
          itemId: folderItemId,
          tracker: reorderTracker,
          exiting: exitRank != null,
          exitRank: exitRank ?? 0,
          child: wrapRowBody(index, folderTile),
        );
      }
      final docIndex = index - filteredFolders.length;
      final document = filtered[docIndex];
      final docTile = documentTile<LibraryMovePayload>(
        context,
        document: document,
        docIndex: docIndex,
        docHeroTag: 'doc-title:root:${document.id}',
        horizontal: isGrid,
        dragData: () => _dragSelection(document: document),
        canAcceptDoc: (data) =>
            canReorder &&
            data.folders.isEmpty &&
            data.documents.isNotEmpty &&
            !data.documents.any((item) => item.id == document.id),
        isValidReorderGap: (data, gapIndex) =>
            libraryWouldReorderGapChange<ReadingDocument, String>(
              current: _currentDocuments,
              movingKeys: {for (final item in data.documents) item.id},
              keyOf: (item) => item.id,
              gapIndex: gapIndex,
            ),
        reorder: (data, after) => _reorderDocuments(
          data.documents,
          document,
          insertAfter: after,
        ),
      );
      final docItemId = 'doc:${document.id}';
      final docExitRank = _exitingItemRanks[docItemId];
      return MoyueAnimatedListItem(
        key: ValueKey('lib-doc-row-${document.id}'),
        itemId: docItemId,
        tracker: reorderTracker,
        exiting: docExitRank != null,
        exitRank: docExitRank ?? 0,
        child: wrapRowBody(index, docTile),
      );
    }

    // 标题随页面滚动正常收起；玻璃按钮固定在视口之外的浮层里
    // （与阅读页浮动头部一致），获得完全相同的 premium 按压效果。
    _syncBottomOverlayActive();
    final zh = l10n.localeName.startsWith('zh');
    final allVisibleSelected =
        totalEntries > 0 &&
        filteredFolders.every((f) => selectedFolderKeys.contains(f.id)) &&
        filtered.every((d) => selectedIds.contains(d.id));

    return Stack(
      children: [
        FloatingPageShell(
          searchHint: l10n.searchDocuments,
          onSearch: (value) => setState(() => _query = value),
          showSearch: !showSelectionVisuals,
          actionsHorizontalInset: math.max(18.0, contentHorizontalInset),
          trailingActionCount: showSelectionVisuals ? 2 : 0,
          trailing: showSelectionVisuals
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LibraryHeaderGlassTextPill(
                      key: const ValueKey('library-select-all'),
                      label: allVisibleSelected
                          ? (zh ? '取消全选' : 'Clear all')
                          : (zh ? '全选' : 'Select all'),
                      inkMode: inkMode,
                      onPressed: () =>
                          _toggleSelectAllVisible(filteredFolders, filtered),
                    ),
                    const SizedBox(width: 8),
                    MoyueGlassIconButton(
                      key: const ValueKey('library-cancel-selection'),
                      icon: const Icon(Icons.close_rounded),
                      onPressed: _clearSelection,
                      semanticLabel: l10n.cancel,
                      size: 42,
                      useOwnLayer: true,
                    ),
                  ],
                )
              : null,
          child: CustomScrollView(
        key: const PageStorageKey('library-scroll'),
        controller: scrollController,
        slivers: [
          SliverToBoxAdapter(
            child: FloatingPageTitle(
              title: showSelectionVisuals ? selectingTitle : l10n.libraryTitle,
              horizontalInset: titleHorizontalInset,
            ),
          ),
          if (widget.loadFailed)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: math.max(0.0, contentHorizontalInset - 16.0),
                ),
                child: ListTile(
                  leading: const Icon(Icons.error_outline_rounded),
                  title: Text(l10n.libraryLoadFailed),
                  trailing: TextButton(
                    onPressed: widget.onRetry,
                    child: Text(l10n.retryOperation),
                  ),
                ),
              ),
            ),
          if (widget.loading)
            SliverToBoxAdapter(
              child: LibraryLoadingPlaceholder(
                horizontalInset: titleHorizontalInset,
              ),
            )
          else if (widget.loadFailed &&
              filtered.isEmpty &&
              filteredFolders.isEmpty)
            const SliverToBoxAdapter(child: SizedBox.shrink())
          else if (filtered.isEmpty && filteredFolders.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: AnimatedBuilder(
                animation: _initialReveal,
                child: _emptyLibrary(
                  query.isNotEmpty,
                  horizontalInset: titleHorizontalInset,
                  bottomInset: bottomClearance,
                ),
                builder: (context, child) {
                  final raw = _initialReveal.value.clamp(0.0, 1.0);
                  final t = inkMode || reduced
                      ? raw
                      : MoyueMotion.inPlaceCurve.transform(raw);
                  final dy = inkMode || reduced ? 0.0 : 14.0 * (1.0 - t);
                  return Transform.translate(
                    offset: Offset(0, dy),
                    child: Opacity(
                      opacity: inkMode ? 1.0 : t.clamp(0.0, 1.0),
                      alwaysIncludeSemantics: true,
                      child: child,
                    ),
                  );
                },
              ),
            )
          else
            SliverFadeTransition(
              opacity: _retiringPreviewDocuments != null
                  ? _previewExitOpacity
                  : const AlwaysStoppedAnimation<double>(1.0),
              sliver: SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  contentHorizontalInset,
                  4,
                  contentHorizontalInset,
                  bottomClearance,
                ),
                sliver: isGrid
                    ? SliverGrid.builder(
                        gridDelegate:
                            SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: columns,
                              mainAxisSpacing: 10,
                              crossAxisSpacing: 12,
                              mainAxisExtent: 88,
                            ),
                        itemCount: totalEntries,
                        findChildIndexCallback: findEntryIndex,
                        itemBuilder: buildEntryItem,
                      )
                    : SliverList.builder(
                        itemCount: totalEntries,
                        findChildIndexCallback: findEntryIndex,
                        itemBuilder: buildEntryItem,
                      ),
              ),
            ),
        ],
      ),
        ),
        if (showSelectionVisuals && !dragging)
          buildSelectionBottomOverlay(
            context,
            inkMode: inkMode,
            reduced: reduced,
            barKey: const ValueKey('library-selection-bottom-bar'),
            actions: [
              if (selectionCount == 1)
                LibrarySelectionBarAction(
                  key: const ValueKey('library-rename-selected'),
                  icon: Icons.drive_file_rename_outline,
                  label: zh ? '重命名' : 'Rename',
                  semanticLabel: zh ? '重命名所选项目' : 'Rename selected item',
                  onPressed: _renameSelected,
                ),
              LibrarySelectionBarAction(
                icon: Icons.drive_file_move_outline,
                label: zh ? '移动' : 'Move',
                semanticLabel: l10n.moveSelectedItems,
                onPressed: _moveSelected,
              ),
              LibrarySelectionBarAction(
                icon: Icons.ios_share_rounded,
                label: zh ? '分享' : 'Share',
                semanticLabel: l10n.shareSelectedItems,
                onPressed: _shareSelected,
              ),
              LibrarySelectionBarAction(
                icon: Icons.delete_rounded,
                label: l10n.delete,
                semanticLabel: l10n.deleteSelectedItems,
                destructive: true,
                onPressed: _deleteSelected,
              ),
            ],
          ),
        if (dragging)
          buildDragBottomDockOverlay(
            context,
            inkMode: inkMode,
            reduced: reduced,
            builder: (context, avatar, armedDeleteLabel) {
              final armedMoveLabel = zh ? '松手选择目录' : 'Drop to move';
              return Row(
                        children: [
                          Expanded(
                            flex: avatar.armedMove ? 13 : 10,
                            child: DragTarget<LibraryMovePayload>(
                              key: const ValueKey('library-drag-choose-target'),
                              onWillAcceptWithDetails: (details) =>
                                  details.data.documents.isNotEmpty ||
                                  details.data.folders.isNotEmpty,
                              onMove: (_) => setDropZoneArmed(
                                move: true,
                                delete: false,
                              ),
                              onLeave: (_) => setDropZoneArmed(move: false),
                              onAcceptWithDetails: (details) {
                                setDropZoneArmed(move: false, delete: false);
                                unawaited(
                                  _chooseLibraryDestination(details.data),
                                );
                              },
                              builder: (context, candidates, _) =>
                                  LibraryMagneticDropZone(
                                    inkMode: inkMode,
                                    icon: Icons.folder_open_outlined,
                                    label: candidates.isNotEmpty
                                        ? armedMoveLabel
                                        : l10n.moveTo,
                                    active: candidates.isNotEmpty,
                                    proximity:
                                        avatar.compact && candidates.isEmpty,
                                  ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: avatar.armedDelete ? 13 : 10,
                            child: DragTarget<LibraryMovePayload>(
                              key: const ValueKey('library-drag-delete'),
                              onWillAcceptWithDetails: (details) =>
                                  details.data.documents.isNotEmpty ||
                                  details.data.folders.isNotEmpty,
                              onMove: (_) => setDropZoneArmed(
                                delete: true,
                                move: false,
                              ),
                              onLeave: (_) => setDropZoneArmed(delete: false),
                              onAcceptWithDetails: (details) {
                                setDropZoneArmed(move: false, delete: false);
                                unawaited(_deleteDragPayload(details.data));
                              },
                              builder: (context, candidates, _) =>
                                  LibraryMagneticDropZone(
                                    inkMode: inkMode,
                                    icon: Icons.delete_outline_rounded,
                                    label: candidates.isNotEmpty
                                        ? armedDeleteLabel
                                        : l10n.delete,
                                    active: candidates.isNotEmpty,
                                    proximity:
                                        avatar.compact && candidates.isEmpty,
                                    destructive: true,
                                  ),
                            ),
                          ),
                        ],
                      );
            },
          ),
      ],
    );
  }

  Rect? _rectOf(GlobalKey key, RenderObject? ancestor) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return null;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: ancestor);
    return topLeft & box.size;
  }

  Rect? guideFirstItemRect(RenderObject? ancestor) =>
      _rectOf(_guideSecondRowKey, ancestor) ??
      _rectOf(_guideFirstRowKey, ancestor);

  Rect? guideListAreaRect(RenderObject? ancestor) {
    final first = _rectOf(_guideFirstRowKey, ancestor);
    if (first == null) return null;
    final second = _rectOf(_guideSecondRowKey, ancestor);
    return second == null ? first : first.expandToInclude(second);
  }

  Future<void> _reorderFolders(
    List<LibraryFolder> movingFolders,
    LibraryFolder target, {
    required bool insertAfter,
  }) async {
    final current = _currentFolders;
    final targetIndex = current.indexWhere((item) => item.id == target.id);
    final reordered = reorderPartitionItems<LibraryFolder, String>(
      current: current,
      movingKeys: {for (final item in movingFolders) item.id},
      keyOf: (item) => item.id,
      targetIndex: targetIndex,
      insertAfter: insertAfter,
    );
    if (reordered == null) return;
    final withOrder = [
      for (var i = 0; i < reordered.length; i++)
        reordered[i].copyWith(sortOrder: i),
    ];
    setState(() {
      _optimisticFolders = withOrder;
      _visibleQuery = null;
      selectedIds.clear();
      selectedFolderKeys.clear();
    });
    try {
      await MoyueStorageService.instance.reorderRootFolders([
        for (final folder in withOrder) folder.id,
      ]);
    } on Object catch (error, stack) {
      logMoyueFailure('Reorder folders', error, stack);
    }
  }

  Future<void> _reorderDocuments(
    List<ReadingDocument> movingDocs,
    ReadingDocument target, {
    required bool insertAfter,
  }) async {
    final current = _currentDocuments;
    final targetIndex = current.indexWhere((item) => item.id == target.id);
    final reordered = reorderPartitionItems<ReadingDocument, String>(
      current: current,
      movingKeys: {for (final item in movingDocs) item.id},
      keyOf: (item) => item.id,
      targetIndex: targetIndex,
      insertAfter: insertAfter,
    );
    if (reordered == null) return;
    final withOrder = [
      for (var i = 0; i < reordered.length; i++)
        reordered[i].copyWith(sortOrder: i),
    ];
    setState(() {
      _optimisticDocuments = withOrder;
      _visibleQuery = null;
      selectedIds.clear();
      selectedFolderKeys.clear();
    });
    try {
      await MoyueStorageService.instance.reorderDocuments([
        for (final doc in withOrder) doc.id,
      ]);
    } on Object catch (error, stack) {
      logMoyueFailure('Reorder documents', error, stack);
    }
  }

  Future<void> _moveSelected() async {
    final payload = _dragSelection();
    if (payload.documents.isEmpty && payload.folders.isEmpty) return;
    await _chooseLibraryDestination(payload);
  }

  Future<void> _renameSelected() async {
    if (selectionCount != 1) return;
    if (selectedFolderKeys.length == 1) {
      final folderId = selectedFolderKeys.first;
      final folder = _currentFolders.where((f) => f.id == folderId).firstOrNull;
      if (folder == null) return;
      final nextName = await showRenameDocumentDialog(
        context,
        title: context.l10n.renameFolderTitle,
        saveLabel: context.l10n.save,
        cancelLabel: context.l10n.cancel,
        initialValue: folder.name,
        hintText: context.l10n.folderName,
        helperText: '',
        maxLength: 80,
      );
      if (nextName == null || nextName == folder.name || !mounted) return;
      try {
        await MoyueStorageService.instance.renameFolder(folder, nextName);
        if (mounted) {
          setState(() {
            selectedFolderKeys.clear();
          });
        }
      } on Object catch (error, stack) {
        logMoyueFailure('Rename folder', error, stack);
        if (mounted) {
          await showLibraryNotice(
            context,
            context.l10n.renameFolderTitle,
            documentFailureMessage(context, error),
          );
        }
      }
      return;
    }

    if (selectedIds.length == 1) {
      final docId = selectedIds.first;
      final doc = _currentDocuments.where((d) => d.id == docId).firstOrNull;
      if (doc == null) return;
      final renamed = await renameReadingDocument(context, doc, fromLibrary: true);
      if (mounted && renamed != null) setState(selectedIds.clear);
    }
  }

  Future<void> _chooseLibraryDestination(LibraryMovePayload payload) async {
    if (!mounted) return;
    final destination = await showMoveDestinationSheet(
      context: context,
      initialFolders: widget.folders,
      canMoveTo: payload.canMoveTo,
      isBlockedSubtree: payload.isBlockedSubtree,
    );
    if (!mounted || destination == null || destination.folder == null) return;
    await _moveLibraryItems(
      payload,
      destination.folder!,
      targetParentPath: destination.logicalPath,
    );
  }

  Future<void> _shareSelected() async {
    final selectedDocuments = widget.documents
        .where((document) => selectedIds.contains(document.id))
        .toList(growable: false);
    final selectedFolders = widget.folders
        .where((folder) => selectedFolderKeys.contains(folder.id))
        .toList(growable: false);
    await _shareSelectedItems(selectedDocuments, selectedFolders);
  }

  Future<void> _moveLibraryItems(
    LibraryMovePayload payload,
    LibraryFolder target, {
    String targetParentPath = '',
  }) async {
    try {
      await MoyueStorageService.instance.moveLibraryItems(
        documents: payload.documents,
        folders: payload.folders,
        target: target,
        targetParentPath: targetParentPath,
      );
      if (mounted) {
        setState(() {
          selectedIds.clear();
          selectedFolderKeys.clear();
        });
        final movedCount = payload.documents.length + payload.folders.length;
        final targetLabel = targetParentPath.isNotEmpty
            ? targetParentPath.split('/').last
            : target.name;
        showMoyueSnackBar(
          context,
          libraryMoveSuccessMessage(
            context,
            count: movedCount,
            destinationLabel: targetLabel,
          ),
        );
      }
    } on Object catch (error, stack) {
      logMoyueFailure('Library operation', error, stack);
      if (mounted) {
        if (error is PartialMoveFailure) {
          setState(() {
            selectedIds.clear();
            selectedFolderKeys.clear();
          });
        }
        await showLibraryNotice(
          context,
          context.l10n.moveFailed,
          error is PartialMoveFailure
              ? context.l10n.movePartial(error.completed, error.remaining)
              : documentFailureMessage(context, error),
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
        await showLibraryNotice(
          context,
          context.l10n.shareFailed,
          documentFailureMessage(context, error),
        );
      }
    }
  }

  Future<void> _deleteSelected() async {
    if (_deleting || !selecting) return;
    final payload = LibraryMovePayload(
      documents: widget.documents
          .where((document) => selectedIds.contains(document.id))
          .toList(growable: false),
      folders: widget.folders
          .where((folder) => selectedFolderKeys.contains(folder.id))
          .toList(growable: false),
    );
    await _deleteDragPayload(payload);
  }

  Future<void> _deleteDragPayload(LibraryMovePayload payload) async {
    if (_deleting) return;
    finishDrag();
    final total = payload.documents.length + payload.folders.length;
    if (total == 0) return;
    final storage = MoyueStorageService.instance;
    _deleting = true;
    try {
      final confirmed = await showMoyueDialog<bool>(
        context: context,
        builder: (context) => moyueAlertDialog(
          title: Text(context.l10n.deleteItemsQuestion(total)),
          content: Text(context.l10n.deleteItemsWarning),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.cancel),
            ),
            FilledButton(
              style: moyueDestructiveButtonStyle(context),
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.delete),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;

      final deleteDocIds = {for (final d in payload.documents) d.id};
      final deleteFolderIds = {for (final f in payload.folders) f.id};
      final ranks = <Object, int>{};
      var nextRank = 0;
      for (final folder in _currentFolders) {
        if (deleteFolderIds.contains(folder.id)) {
          ranks['folder:${folder.id}'] = nextRank++;
        }
      }
      for (final doc in _currentDocuments) {
        if (deleteDocIds.contains(doc.id)) {
          ranks['doc:${doc.id}'] = nextRank++;
        }
      }

      final exitDuration = moyueListExitDuration(context, ranks.length);
      if (exitDuration > Duration.zero && ranks.isNotEmpty) {
        setState(() {
          selectedIds.removeAll(deleteDocIds);
          selectedFolderKeys.removeAll(deleteFolderIds);
          _exitingItemRanks = ranks;
        });
        await Future<void>.delayed(exitDuration);
        if (!mounted) return;
      }

      final remainingFolders = _currentFolders
          .where((folder) => !deleteFolderIds.contains(folder.id))
          .toList(growable: false);
      final remainingDocs = _currentDocuments
          .where((doc) => !deleteDocIds.contains(doc.id))
          .toList(growable: false);
      final becameEmpty = remainingFolders.isEmpty && remainingDocs.isEmpty;

      setState(() {
        selectedIds.removeAll(deleteDocIds);
        selectedFolderKeys.removeAll(deleteFolderIds);
        _exitingItemRanks = const <Object, int>{};
        _optimisticFolders = remainingFolders;
        _optimisticDocuments = remainingDocs;
        _visibleQuery = null;
      });
      if (becameEmpty) {
        _replayEmptyStateReveal();
      }

      final failed = await storage.deleteLibraryItems(
        documents: payload.documents,
        folders: payload.folders,
      );
      if (!mounted) return;
      if (failed > 0) {
        setState(() {
          _optimisticFolders = null;
          _optimisticDocuments = null;
          _visibleQuery = null;
        });
        showLibraryDeleteFailureNotice(context, total: total, failed: failed);
      }
    } finally {
      _deleting = false;
      if (mounted && _exitingItemRanks.isNotEmpty) {
        setState(() => _exitingItemRanks = const <Object, int>{});
      } else if (mounted) {
        setState(() {});
      }
    }
  }

  Future<void> showAddMenu() async {
    final action = await showMoyueCreateMenu(context: context);
    if (action == MoyueCreateAction.markdown) await createMarkdown();
    if (action == MoyueCreateAction.folder) await _createFolder();
    if (action == MoyueCreateAction.import) await _importDocument();
  }

  Future<void> _createFolder() async {
    final name = await showNewFolderDialog(context);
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

  Future<void> createMarkdown() async {
    Navigator.of(context).restorablePush<ReadingDocument?>(moyueDocumentEditorRoute);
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
      await Navigator.of(
        context,
      ).push(MoyueRoutes.documentReader(context, document));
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

  Widget _emptyLibrary(
    bool hasQuery, {
    double horizontalInset = 22.0,
    double bottomInset = 120.0,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    if (hasQuery) {
      return Padding(
        padding: EdgeInsets.fromLTRB(
          horizontalInset,
          32,
          horizontalInset,
          bottomInset,
        ),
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

    return buildEmptyCollection(
      context,
      title: l10n.noDocuments,
      description: l10n.emptyLibraryNote,
      actionKey: const ValueKey('open-sample-document-button'),
      onPressed: _creatingSample ? null : _openSampleDocument,
      label: l10n.createSampleDocument,
      horizontalInset: horizontalInset,
      bottomInset: bottomInset,
      icon: _creatingSample
          ? const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.menu_book_outlined, size: 18),
      extraActions: Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          TextButton.icon(
            onPressed: createMarkdown,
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
            onPressed: _importDocument,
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
    );
  }

  Future<void> _importDocument() => pickAndImportLibraryDocument(context, _importToastOwner);
}

