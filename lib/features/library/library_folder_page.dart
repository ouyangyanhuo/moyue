part of 'library_page.dart';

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

typedef _FolderChildren = ({
  List<String> dirs,
  Map<String, int> dirDocCounts,
  Map<String, DateTime> dirLatestUpdated,
  List<ReadingDocument> docs,
});

class _FolderPageState extends State<_FolderPage>
    with TickerProviderStateMixin, _LibraryDrag<_FolderPage> {
  late LibraryFolder _folder;
  late String _subPath = widget.subPath;

  @override
  double get _dragBottomInset => 96;

  int _reloadGeneration = 0;
  bool _indexReloading = false;
  bool _deleting = false;
  @override
  final MoyueListReorderTracker _reorderTracker = MoyueListReorderTracker();
  Map<Object, int> _exitingItemRanks = const <Object, int>{};
  late final AnimationController _emptyReveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    value: 1,
  );

  FolderMovePayload _dragSelection({
    ReadingDocument? document,
    String? directory,
  }) => FolderMovePayload(
    sourceRoot: _folder,
    documents: [
      ..._folder.documents.where((item) => _selectedIds.contains(item.id)),
      if (document != null && !_selectedIds.contains(document.id)) document,
    ],
    directories: [
      ..._selectedFolderKeys,
      if (directory != null && !_selectedFolderKeys.contains(directory))
        directory,
    ],
  );

  String get _parentSubPath {
    final slash = _subPath.lastIndexOf('/');
    return slash < 0 ? '' : _subPath.substring(0, slash);
  }

  final GlobalKey _folderTitleKey = GlobalKey();
  bool _showFolderGuide = false;
  bool _folderGuideChecked = false;

  @override
  void initState() {
    super.initState();
    _folder = widget.folder;
    unawaited(_progress.load(_children.docs));
    MoyueStorageService.instance.addListener(_reloadFolder);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_maybeShowFolderGuide());
    });
  }

  Future<void> _maybeShowFolderGuide() async {
    if (_folderGuideChecked || !mounted) return;
    _folderGuideChecked = true;
    final shouldShow = await MoyueGuidePreferences.shouldShowFolderGuide();
    if (!shouldShow || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _selecting) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      setState(() => _showFolderGuide = true);
    });
  }

  void _dismissFolderGuide() {
    if (!_showFolderGuide) return;
    setState(() => _showFolderGuide = false);
    unawaited(MoyueGuidePreferences.markFolderGuideSeen());
  }

  RRect? _resolveFolderTitleSpot() {
    final ancestor = context.findRenderObject();
    final box = _folderTitleKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return null;
    final rect =
        (box.localToGlobal(Offset.zero, ancestor: ancestor) & box.size).inflate(
          5,
        );
    final inkMode = context.isInkMode;
    return RRect.fromRectAndRadius(
      rect,
      Radius.circular(inkMode ? 6 : rect.height / 2),
    );
  }

  final Object _importToastOwner = Object();

  @override
  void dispose() {
    dismissMoyueOverlayMessage(owner: _importToastOwner);
    _progress.dispose();
    _reorderTracker.dispose();
    _emptyReveal.dispose();
    MoyueStorageService.instance.removeListener(_reloadFolder);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final inkMode = context.isInkMode;
    final reduced = moyueReduceMotionOf(context);
    // 与阅读页一致：列表视口铺满全屏，顶部留白放进滚动 padding，
    // 让文档横条从浮动头部的玻璃后方穿过（沉浸式）。
    final topInset = MediaQuery.paddingOf(context).top + 72;
    final children = _children;
    _reorderTracker.syncOrder([
      for (final name in children.dirs) 'dir:$name',
      for (final doc in children.docs) 'doc:${doc.id}',
    ]);
    final layout = MoyueLayoutMetrics.of(context);
    final columns = layout.libraryColumns;
    final isGrid = columns > 1;
    final horizontalInset = MoyueLayoutMetrics.centeredHorizontalInset(
      viewportWidth: layout.width,
      maxWidth: layout.libraryMaxWidth,
      minInset: 16.0,
    );
    final itemCount = children.dirs.length + children.docs.length;
    final currentName = _subPath.isEmpty
        ? _folder.name
        : _subPath.split('/').last;
    final folderEntryIndexByKey = <Key, int>{
      for (var i = 0; i < children.dirs.length; i++)
        ValueKey(
          'sub-dir-row-${_subPath.isEmpty ? children.dirs[i] : '$_subPath/${children.dirs[i]}'}',
        ): i,
      for (var i = 0; i < children.docs.length; i++)
        ValueKey('folder-doc-row-${children.docs[i].id}'):
            children.dirs.length + i,
    };
    int? findFolderEntryIndex(Key key) => folderEntryIndexByKey[key];

    Widget wrapFolderRow(int index, Widget tile) {
      if (isGrid || index >= itemCount - 1) return tile;
      bool isSelectedAt(int i) {
        if (i < children.dirs.length) {
          final name = children.dirs[i];
          final childPath = _subPath.isEmpty ? name : '$_subPath/$name';
          return _selectedFolderKeys.contains(childPath);
        }
        return _selectedIds.contains(
          children.docs[i - children.dirs.length].id,
        );
      }

      final Widget separator;
      if (isSelectedAt(index) || isSelectedAt(index + 1)) {
        separator = const SizedBox(height: 2);
      } else {
        final divider = Divider(
          height: 2,
          thickness: 0.6,
          indent: 8,
          endIndent: 8,
          color: Theme.of(context).colorScheme.outlineVariant
              .withValues(alpha: 0.55),
        );
        separator = _dragging
            ? ValueListenableBuilder<LibraryDragHoverState>(
                valueListenable: _hoverState,
                child: divider,
                builder: (context, hover, child) => hover.hidesSeparatorAt(
                  listIndex: index,
                  folderCount: children.dirs.length,
                )
                    ? const SizedBox(height: 2)
                    : child!,
              )
            : divider;
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [tile, separator],
      );
    }

    Widget buildFolderEntry(BuildContext context, int index) {
      if (index < children.dirs.length) {
        final name = children.dirs[index];
        final childPath = _subPath.isEmpty ? name : '$_subPath/$name';
        final dimmed =
            _dragging && _activeDragFolderKeys.contains(childPath);
        final subDirHeroTag = 'folder-title:${_folder.id}:$childPath';
        final sourceKey = 'dir:$childPath';
        final subDirDestination = MoveDestination.folder(
          _folder,
          logicalPath: childPath,
        );
        bool canAcceptSubDir(FolderMovePayload data) {
          if (data.directories.contains(childPath)) {
            return false;
          }
          final canReorder =
              data.documents.isEmpty && data.directories.isNotEmpty;
          return canReorder || data.canMoveTo(subDirDestination);
        }
        final dirItemId = 'dir:$name';
        final dirExitRank = _exitingItemRanks[dirItemId];
        return MoyueAnimatedListItem(
          key: ValueKey('sub-dir-row-$childPath'),
          itemId: dirItemId,
          tracker: _reorderTracker,
          exiting: dirExitRank != null,
          exitRank: dirExitRank ?? 0,
          child: wrapFolderRow(
            index,
            Builder(
              builder: (rowContext) => DragTarget<FolderMovePayload>(
              onWillAcceptWithDetails: (details) =>
                  canAcceptSubDir(details.data),
              onMove: (details) {
                if (!canAcceptSubDir(details.data)) return;
                final canReorder =
                    details.data.documents.isEmpty &&
                    details.data.directories.isNotEmpty;
                final zone = _resolveFolderDropZone(
                  rowContext,
                  details,
                  canReorder: canReorder,
                  canMoveInside: details.data.canMoveTo(subDirDestination),
                  horizontal: isGrid,
                );
                if (zone == LibraryFolderDropZone.inside) {
                  _setHoverFolderDropInside(sourceKey, childPath);
                } else {
                  final gapIndex = zone == LibraryFolderDropZone.after
                      ? index + 1
                      : index;
                  final movingNames = {
                    for (final path in details.data.directories)
                      path.split('/').last,
                  };
                  final valid = libraryWouldReorderGapChange<String, String>(
                    current: children.dirs,
                    movingKeys: movingNames,
                    keyOf: (dirName) => dirName,
                    gapIndex: gapIndex,
                  );
                  _setHoverReorderGap(
                    sourceKey: sourceKey,
                    partition: 'folder',
                    gapIndex: gapIndex,
                    anchorIndex: index,
                    valid: valid,
                  );
                }
              },
              onLeave: (_) => _clearHoverFrom(sourceKey),
              onAcceptWithDetails: (details) {
                final canReorder =
                    details.data.documents.isEmpty &&
                    details.data.directories.isNotEmpty;
                final currentHover = _hoverState.value;
                final LibraryFolderDropZone zone;
                if (currentHover.folderKey == childPath &&
                    currentHover.folderZone == LibraryFolderDropZone.inside) {
                  zone = LibraryFolderDropZone.inside;
                } else if (canReorder &&
                    currentHover.partition == 'folder' &&
                    currentHover.insertGapIndex != null) {
                  zone = currentHover.insertGapIndex! > index
                      ? LibraryFolderDropZone.after
                      : LibraryFolderDropZone.before;
                } else {
                  zone = _resolveFolderDropZone(
                    rowContext,
                    details,
                    canReorder: canReorder,
                    canMoveInside: details.data.canMoveTo(subDirDestination),
                    horizontal: isGrid,
                  );
                }
                _clearHoverState();
                if (zone == LibraryFolderDropZone.before ||
                    zone == LibraryFolderDropZone.after) {
                  unawaited(
                    _reorderSubfolders(
                      children.dirs,
                      details.data.directories,
                      name,
                      insertAfter: zone == LibraryFolderDropZone.after,
                    ),
                  );
                } else if (details.data.canMoveTo(subDirDestination)) {
                  unawaited(_moveItems(details.data, subDirDestination));
                }
              },
              builder: (context, candidates, _) =>
                  ValueListenableBuilder<LibraryDragHoverState>(
                    valueListenable: _hoverState,
                    builder: (context, hover, _) {
                      final canReorderCandidate = candidates.any(
                        (c) =>
                            c != null &&
                            c.documents.isEmpty &&
                            c.directories.isNotEmpty,
                      );
                      final dropInside =
                          candidates.isNotEmpty &&
                          (!canReorderCandidate ||
                              (hover.folderKey == childPath &&
                                  hover.folderZone ==
                                      LibraryFolderDropZone.inside));
                      final shift = dimmed
                          ? 0.0
                          : hover.gapShiftFor(
                              rowPartition: 'folder',
                              index: index,
                            );
                      final subFolderWidget = _folderTile(
                        id: childPath,
                        name: name,
                        titleHeroTag: subDirHeroTag,
                        docCount: children.dirDocCounts[name] ?? 0,
                        latestUpdatedAt: children.dirLatestUpdated[name],
                        dimmed: dimmed,
                        dropTarget: dropInside,
                        dragData: () => _dragSelection(directory: childPath),
                        onOpen: () {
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
                        },
                      );
                      return LibraryReorderRowMotion(
                        shift: shift,
                        horizontal: isGrid,
                        swell: dropInside,
                        showLeadingLine: hover.showsTopLineFor(
                          rowPartition: 'folder',
                          index: index,
                        ),
                        showTrailingLine: hover.showsBottomLineFor(
                          rowPartition: 'folder',
                          index: index,
                        ),
                        child: isGrid
                            ? WideLibraryGridCell(
                                inkMode: inkMode,
                                child: subFolderWidget,
                              )
                            : subFolderWidget,
                      );
                    },
                  ),
              ),
            ),
          ),
        );
      }
      final docIndex = index - children.dirs.length;
      final document = children.docs[docIndex];
      final docItemId = 'doc:${document.id}';
      final docExitRank = _exitingItemRanks[docItemId];
      return MoyueAnimatedListItem(
        key: ValueKey('folder-doc-row-${document.id}'),
        itemId: docItemId,
        tracker: _reorderTracker,
        exiting: docExitRank != null,
        exitRank: docExitRank ?? 0,
        child: wrapFolderRow(
          index,
          _documentTile<FolderMovePayload>(
            context,
            document: document,
            docIndex: docIndex,
            docHeroTag: 'doc-title:${_folder.id}:$_subPath:${document.id}',
            horizontal: isGrid,
            dragData: () => _dragSelection(document: document),
            canAcceptDoc: (data) =>
                data.directories.isEmpty &&
                data.documents.isNotEmpty &&
                !data.documents.any((item) => item.id == document.id),
            isValidReorderGap: (data, gapIndex) =>
                libraryWouldReorderGapChange<ReadingDocument, String>(
                  current: children.docs,
                  movingKeys: {for (final item in data.documents) item.id},
                  keyOf: (item) => item.id,
                  gapIndex: gapIndex,
                ),
            reorder: (data, after) => _reorderFolderDocuments(
              children.docs,
              data.documents,
              document,
              insertAfter: after,
            ),
          ),
        ),
      );
    }

    final listContent = itemCount == 0
        ? Padding(
            padding: EdgeInsets.only(top: topInset),
            child: AnimatedBuilder(
              animation: _emptyReveal,
              child: Center(child: Text(l10n.emptyDirectory)),
              builder: (context, child) {
                final raw = _emptyReveal.value.clamp(0.0, 1.0);
                final t = inkMode || reduced
                    ? raw
                    : MoyueMotion.inPlaceCurve.transform(raw);
                final dy = inkMode || reduced ? 0.0 : 12.0 * (1.0 - t);
                return Transform.translate(
                  offset: Offset(0, dy),
                  child: Opacity(
                    opacity: inkMode ? 1.0 : t.clamp(0.0, 1.0),
                    child: child,
                  ),
                );
              },
            ),
          )
        : isGrid
        ? GridView.builder(
            controller: _scrollController,
            padding: EdgeInsets.fromLTRB(
              horizontalInset,
              topInset,
              horizontalInset,
              MediaQuery.paddingOf(context).bottom + 24,
            ),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 10,
              crossAxisSpacing: 12,
              mainAxisExtent: 88,
            ),
            itemCount: itemCount,
            findChildIndexCallback: findFolderEntryIndex,
            itemBuilder: buildFolderEntry,
          )
        : ListView.builder(
            controller: _scrollController,
            padding: EdgeInsets.fromLTRB(
              horizontalInset,
              topInset,
              horizontalInset,
              MediaQuery.paddingOf(context).bottom + 24,
            ),
            itemCount: itemCount,
            findChildIndexCallback: findFolderEntryIndex,
            itemBuilder: buildFolderEntry,
          );
    final parentDestination = _subPath.isNotEmpty
        ? MoveDestination.folder(_folder, logicalPath: _parentSubPath)
        : null;
    return PopScope<void>(
      canPop: !_showFolderGuide,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _showFolderGuide) _dismissFolderGuide();
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        resizeToAvoidBottomInset: false,
        body: Stack(
        children: [
          const Positioned.fill(child: MoyueBackdrop()),
          Positioned.fill(child: listContent),
          if (_showSelectionVisuals && !_dragging)
            Positioned(
              left: 16,
              right: 16,
              bottom: MediaQuery.paddingOf(context).bottom + 16,
              child: Center(
                child: LibraryDragBarReveal(
                  inkMode: inkMode,
                  reduced: reduced,
                  child: Builder(
                    builder: (context) {
                      final zh = l10n.localeName.startsWith('zh');
                      final selectedDocs = _folder.documents
                          .where((doc) => _selectedIds.contains(doc.id))
                          .toList(growable: false);
                      final selectedDirs = _selectedFolderKeys.toList(
                        growable: false,
                      );
                      final selectionPayload = FolderMovePayload(
                        sourceRoot: _folder,
                        documents: selectedDocs,
                        directories: selectedDirs,
                      );
                      return LibrarySelectionGlassBar(
                        key: const ValueKey('folder-selection-bottom-bar'),
                        inkMode: inkMode,
                        actions: [
                          if (_selectionCount == 1)
                            LibrarySelectionBarAction(
                              icon: Icons.drive_file_rename_outline,
                              label: zh ? '重命名' : 'Rename',
                              semanticLabel: zh
                                  ? '重命名所选项目'
                                  : 'Rename selected item',
                              onPressed: () {
                                if (selectedDirs.length == 1 &&
                                    selectedDocs.isEmpty) {
                                  unawaited(
                                    _renameSubfolderPath(selectedDirs.first),
                                  );
                                } else if (selectedDocs.length == 1 &&
                                    selectedDirs.isEmpty) {
                                  unawaited(
                                    _renameFolderDocument(selectedDocs.first),
                                  );
                                }
                              },
                            ),
                          LibrarySelectionBarAction(
                            icon: Icons.drive_file_move_outline,
                            label: zh ? '移动' : 'Move',
                            semanticLabel: l10n.moveSelectedItems,
                            onPressed: () =>
                                unawaited(_chooseMoveDestination(selectionPayload)),
                          ),
                          LibrarySelectionBarAction(
                            icon: Icons.ios_share_rounded,
                            label: zh ? '分享' : 'Share',
                            semanticLabel: l10n.shareSelectedItems,
                            onPressed: () => unawaited(
                              _shareSelectedFolderItems(
                                selectedDocs,
                                selectedDirs,
                              ),
                            ),
                          ),
                          LibrarySelectionBarAction(
                            icon: Icons.delete_rounded,
                            label: l10n.delete,
                            semanticLabel: l10n.deleteSelectedItems,
                            destructive: true,
                            onPressed: _deleteSelected,
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          if (_dragging)
            Positioned(
              left: 16,
              right: 16,
              bottom: MediaQuery.paddingOf(context).bottom + 16,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: LibraryDragBarReveal(
                    inkMode: inkMode,
                    reduced: reduced,
                    child: ValueListenableBuilder<LibraryDragAvatarState>(
                      valueListenable: _avatarState,
                      builder: (context, avatar, _) {
                        final zh = l10n.localeName.startsWith('zh');
                        final dragCount = _activeDragCount;
                        final armedDeleteLabel = zh
                            ? (dragCount > 1 ? '松手删 $dragCount 项' : '松手删除')
                            : (dragCount > 1
                                  ? 'Delete $dragCount'
                                  : 'Drop to delete');
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              flex: 15,
                              child: LibraryDragGlassPill(
                                inkMode: inkMode,
                                height: 56,
                                children: [
                                  DragTarget<FolderMovePayload>(
                                    key: const ValueKey('folder-drag-to-home'),
                                    onWillAcceptWithDetails: (details) =>
                                        details.data.canMoveTo(
                                          const MoveDestination.library(),
                                        ),
                                    onMove: (_) => _setDropZoneArmed(
                                      move: true,
                                      delete: false,
                                    ),
                                    onLeave: (_) =>
                                        _setDropZoneArmed(move: false),
                                    onAcceptWithDetails: (details) {
                                      _setDropZoneArmed(
                                        move: false,
                                        delete: false,
                                      );
                                      unawaited(
                                        _moveItems(
                                          details.data,
                                          const MoveDestination.library(),
                                        ),
                                      );
                                    },
                                    builder: (context, candidates, _) =>
                                        LibraryDragPillSegment(
                                          icon: Icons.home_outlined,
                                          label: parentDestination == null
                                              ? l10n.readingHome
                                              : l10n.dragHomeShort,
                                          active: candidates.isNotEmpty,
                                        ),
                                  ),
                                  if (parentDestination != null)
                                    DragTarget<FolderMovePayload>(
                                      key: const ValueKey(
                                        'folder-drag-to-parent',
                                      ),
                                      onWillAcceptWithDetails: (details) =>
                                          details.data.canMoveTo(
                                            parentDestination,
                                          ),
                                      onMove: (_) => _setDropZoneArmed(
                                        move: true,
                                        delete: false,
                                      ),
                                      onLeave: (_) =>
                                          _setDropZoneArmed(move: false),
                                      onAcceptWithDetails: (details) {
                                        _setDropZoneArmed(
                                          move: false,
                                          delete: false,
                                        );
                                        unawaited(
                                          _moveItems(
                                            details.data,
                                            parentDestination,
                                          ),
                                        );
                                      },
                                      builder: (context, candidates, _) =>
                                          LibraryDragPillSegment(
                                            icon: Icons
                                                .drive_folder_upload_outlined,
                                            label: l10n.dragParentShort,
                                            active: candidates.isNotEmpty,
                                          ),
                                    ),
                                  DragTarget<FolderMovePayload>(
                                    key: const ValueKey(
                                      'folder-drag-choose-other',
                                    ),
                                    onWillAcceptWithDetails: (details) =>
                                        details.data.documents.isNotEmpty ||
                                        details.data.directories.isNotEmpty,
                                    onMove: (_) => _setDropZoneArmed(
                                      move: true,
                                      delete: false,
                                    ),
                                    onLeave: (_) =>
                                        _setDropZoneArmed(move: false),
                                    onAcceptWithDetails: (details) {
                                      _setDropZoneArmed(
                                        move: false,
                                        delete: false,
                                      );
                                      unawaited(
                                        _chooseMoveDestination(details.data),
                                      );
                                    },
                                    builder: (context, candidates, _) =>
                                        LibraryDragPillSegment(
                                          icon: Icons.folder_open_outlined,
                                          label: l10n.moreLocations,
                                          active: candidates.isNotEmpty,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: avatar.armedDelete ? 132 : 104,
                              child: DragTarget<FolderMovePayload>(
                                key: const ValueKey('folder-drag-delete'),
                                onWillAcceptWithDetails: (details) =>
                                    details.data.documents.isNotEmpty ||
                                    details.data.directories.isNotEmpty,
                                onMove: (_) => _setDropZoneArmed(
                                  delete: true,
                                  move: false,
                                ),
                                onLeave: (_) =>
                                    _setDropZoneArmed(delete: false),
                                onAcceptWithDetails: (details) {
                                  _setDropZoneArmed(move: false, delete: false);
                                  unawaited(_deleteDragPayload(details.data));
                                },
                                builder: (context, candidates, _) =>
                                    LibraryMagneticDropZone(
                                      inkMode: inkMode,
                                      height: 56,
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
                  ),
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
                padding: EdgeInsets.fromLTRB(
                  math.max(12.0, horizontalInset),
                  8,
                  math.max(12.0, horizontalInset),
                  0,
                ),
                child: FloatingDocumentHeader(
                  titleKey: _folderTitleKey,
                  title: _showSelectionVisuals
                      ? l10n.selectedItems(_selectionCount)
                      : currentName,
                  titleHeroTag: _showSelectionVisuals
                      ? null
                      : widget.titleHeroTag,
                  onBack: () => moyuePopCurrentRoute(context),
                  actionIcon: _showSelectionVisuals
                      ? Icons.more_horiz_rounded
                      : Icons.add_rounded,
                  actionLabel: _showSelectionVisuals
                      ? l10n.selectedItemActions
                      : l10n.newOrImportDocument,
                  onAction: _showSelectionVisuals
                      ? _showSelectionActions
                      : _showAddMenu,
                  onActionLongPress: _showSelectionVisuals
                      ? null
                      : _createMarkdown,
                  // 根文件夹与任意深度的嵌套子文件夹均支持点击标题重命名。
                  onTitleTap: _showSelectionVisuals ? null : _renameFolder,
                ),
              ),
            ),
          ),
          if (_showFolderGuide)
            Positioned.fill(
              child: MoyueFolderGuideOverlay(
                resolveTitlePillRect: _resolveFolderTitleSpot,
                onDismiss: _dismissFolderGuide,
              ),
            ),
        ],
      ),
      ),
    );
  }

  /// 计算当前子路径下的直系内容：子目录（含各自递归文档数）与直系文档。
  /// 使用逻辑路径还原用户看到的目录层级；物理路径可能带有用于同名隔离的
  /// `.documents/<id>/`，不能拿来构建界面目录。
  _FolderChildren get _children {
    if (!identical(_cachedFolder, _folder) || _cachedPath != _subPath) {
      _cachedChildren = _childrenOf(_folder.documents);
      _cachedFolder = _folder;
      _cachedPath = _subPath;
    }
    return _cachedChildren;
  }

  LibraryFolder? _cachedFolder;
  String? _cachedPath;
  late _FolderChildren _cachedChildren;

  _FolderChildren _childrenOf(List<ReadingDocument> documents) {
    final prefix = _subPath.isEmpty ? const <String>[] : _subPath.split('/');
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
    int? sortOrderOfDir(String name) {
      final fullPath = _subPath.isEmpty ? name : '$_subPath/$name';
      return _folder.subfolderSortOrders[fullPath];
    }

    final dirs = dirDocCounts.keys.toList()
      ..sort((a, b) {
        final ao = sortOrderOfDir(a);
        final bo = sortOrderOfDir(b);
        if (ao == null && bo != null) return -1;
        if (ao != null && bo == null) return 1;
        if (ao != null && bo != null && ao != bo) return ao.compareTo(bo);
        return a.compareTo(b);
      });
    docs.sort((a, b) {
      final ao = a.sortOrder;
      final bo = b.sortOrder;
      if (ao == null && bo != null) return -1;
      if (ao != null && bo == null) return 1;
      if (ao != null && bo != null && ao != bo) return ao.compareTo(bo);
      return b.updatedAt.compareTo(a.updatedAt);
    });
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

  Future<void> _reorderSubfolders(
    List<String> currentDirNames,
    List<String> movingPaths,
    String targetName, {
    required bool insertAfter,
  }) async {
    final fullPaths = [
      for (final name in currentDirNames)
        _subPath.isEmpty ? name : '$_subPath/$name',
    ];
    final targetPath = _subPath.isEmpty ? targetName : '$_subPath/$targetName';
    final targetIndex = fullPaths.indexOf(targetPath);
    final reorderedPaths = reorderPartitionItems<String, String>(
      current: fullPaths,
      movingKeys: movingPaths.toSet(),
      keyOf: (path) => path,
      targetIndex: targetIndex,
      insertAfter: insertAfter,
    );
    if (reorderedPaths == null) return;

    final nextOrders = Map<String, int>.of(_folder.subfolderSortOrders);
    for (var i = 0; i < reorderedPaths.length; i++) {
      nextOrders[reorderedPaths[i]] = i;
    }
    final nextSubfolderPaths = <String>{
      ..._folder.subfolderPaths,
      ...reorderedPaths,
    }.toList(growable: false);

    setState(() {
      _folder = _folder.copyWith(
        subfolderPaths: nextSubfolderPaths,
        subfolderSortOrders: Map.unmodifiable(nextOrders),
      );
      _selectedIds.clear();
      _selectedFolderKeys.clear();
    });
    try {
      await MoyueStorageService.instance.reorderSubfolders(
        rootFolder: _folder,
        orderedSubfolderPaths: reorderedPaths,
      );
    } on Object catch (error, stack) {
      logMoyueFailure('Reorder subfolders', error, stack);
    }
  }

  Future<void> _reorderFolderDocuments(
    List<ReadingDocument> currentDocs,
    List<ReadingDocument> movingDocs,
    ReadingDocument target, {
    required bool insertAfter,
  }) async {
    final targetIndex = currentDocs.indexWhere((item) => item.id == target.id);
    final reordered = reorderPartitionItems<ReadingDocument, String>(
      current: currentDocs,
      movingKeys: {for (final doc in movingDocs) doc.id},
      keyOf: (doc) => doc.id,
      targetIndex: targetIndex,
      insertAfter: insertAfter,
    );
    if (reordered == null) return;

    final orderById = <String, int>{
      for (var i = 0; i < reordered.length; i++) reordered[i].id: i,
    };
    final updatedAllDocs = [
      for (final doc in _folder.documents)
        orderById.containsKey(doc.id)
            ? doc.copyWith(sortOrder: orderById[doc.id])
            : doc,
    ];
    setState(() {
      _folder = _folder.copyWith(documents: updatedAllDocs);
      _selectedIds.clear();
      _selectedFolderKeys.clear();
    });
    try {
      await MoyueStorageService.instance.reorderDocuments([
        for (final doc in reordered) doc.id,
      ]);
    } on Object catch (error, stack) {
      logMoyueFailure('Reorder folder documents', error, stack);
    }
  }

  Future<void> _showSelectionActions() async {
    final selected = _folder.documents
        .where((document) => _selectedIds.contains(document.id))
        .toList(growable: false);
    final selection = FolderMovePayload(
      sourceRoot: _folder,
      documents: selected,
      directories: _selectedFolderKeys.toList(growable: false),
    );
    final singleSubfolder =
        selected.isEmpty && _selectedFolderKeys.length == 1
        ? _selectedFolderKeys.first
        : null;
    final singleDocument =
        selected.length == 1 && _selectedFolderKeys.isEmpty
        ? selected.first
        : null;
    final zh = context.isChinese;
    final action = await showMoyueActionMenu<String>(
      context: context,
      title: context.l10n.selectedItems(_selectionCount),
      actions: [
        if (singleSubfolder != null)
          MoyueMenuAction(
            value: 'rename-subfolder',
            label: context.l10n.renameFolder,
            icon: Icons.drive_file_rename_outline,
          ),
        if (singleDocument != null)
          MoyueMenuAction(
            value: 'rename-document',
            label: zh ? '重命名' : 'Rename',
            icon: Icons.drive_file_rename_outline,
          ),
        MoyueMenuAction(
          value: 'move',
          label: context.l10n.moveTo,
          icon: Icons.drive_file_move_outline,
        ),
        if (selected.isNotEmpty || _selectedFolderKeys.isNotEmpty)
          MoyueMenuAction(
            value: 'share',
            label: context.l10n.shareSelectedItems,
            icon: Icons.ios_share_rounded,
          ),
        if (_selectedFolderKeys.isEmpty && selected.isNotEmpty)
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
    if (action == 'rename-subfolder' && singleSubfolder != null) {
      await _renameSubfolderPath(singleSubfolder);
    } else if (action == 'rename-document' && singleDocument != null) {
      await _renameFolderDocument(singleDocument);
    } else if (action == 'move') {
      await _chooseMoveDestination(selection);
    } else if (action == 'share') {
      await _shareSelectedFolderItems(
        selected,
        _selectedFolderKeys.toList(growable: false),
      );
    } else if (action == 'share-folder') {
      await _shareCurrentFolder();
    } else if (action == 'delete') {
      await _deleteSelected();
    }
  }

  Future<void> _chooseMoveDestination(FolderMovePayload selection) async {
    if (!mounted) return;
    final folders = <LibraryFolder>[
      _folder,
      ...widget.initialDestinations.where((folder) => folder.id != _folder.id),
    ];
    final target = await showMoveDestinationSheet(
      context: context,
      initialFolders: folders,
      canMoveTo: selection.canMoveTo,
      isBlockedSubtree: selection.isBlockedSubtree,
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
        await showLibraryNotice(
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
        await showLibraryNotice(
          context,
          context.l10n.shareFailed,
          documentFailureMessage(context, error),
        );
      }
    }
  }

  Future<void> _moveItems(
    FolderMovePayload selection,
    MoveDestination target,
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
      _finishDrag();
      setState(() {
        _selectedIds.clear();
        _selectedFolderKeys.clear();
      });
      final movedCount =
          selection.documents.length + selection.directories.length;
      final targetLabel = target.isLibrary
          ? context.l10n.readingHome
          : target.logicalPath.isNotEmpty
          ? target.logicalPath.split('/').last
          : target.folder!.name;
      showMoyueSnackBar(
        context,
        libraryMoveSuccessMessage(
          context,
          count: movedCount,
          destinationLabel: targetLabel,
        ),
      );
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
      _finishDrag();
      if (error is PartialMoveFailure) {
        setState(() {
          _selectedIds.clear();
          _selectedFolderKeys.clear();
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

  final _pendingEdits = <String, ReadingDocument>{};
  bool _routeVisible = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeVisible = ModalRoute.isCurrentOf(context) ?? true;
    if (_routeVisible) _publishEdits();
  }

  void _publishEdits() {
    for (final changed in _pendingEdits.values) {
      _folder = _folder.updateDocument(changed);
    }
    _pendingEdits.clear();
  }

  Future<void> _reloadFolder() async {
    final generation = ++_reloadGeneration;
    final changed = MoyueStorageService.instance.changedDocument;
    if (changed != null && !_indexReloading) {
      if (mounted && changed.folderId == _folder.id) {
        _pendingEdits[changed.id] = changed.metadata;
        if (_routeVisible) setState(_publishEdits);
      }
      return;
    }
    _indexReloading = true;
    try {
      final folders = await MoyueStorageService.instance.loadFolders();
      final matches = folders.where((folder) => folder.id == _folder.id);
      if (mounted && generation == _reloadGeneration && matches.isNotEmpty) {
        _pendingEdits.clear();
        setState(() => _folder = matches.first);
        unawaited(_progress.load(_children.docs));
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
    final payload = FolderMovePayload(
      sourceRoot: _folder,
      documents: _folder.documents
          .where((document) => _selectedIds.contains(document.id))
          .toList(growable: false),
      directories: _selectedFolderKeys.toList(growable: false),
    );
    await _deleteDragPayload(payload);
  }

  Future<void> _deleteDragPayload(FolderMovePayload payload) async {
    if (_deleting) return;
    _finishDrag();
    final total = payload.documents.length + payload.directories.length;
    if (total == 0) return;
    final storage = MoyueStorageService.instance;
    final folder = payload.sourceRoot;
    final includesFolders = payload.directories.isNotEmpty;
    _deleting = true;
    try {
      final confirmed = await showMoyueDialog<bool>(
        context: context,
        builder: (context) => moyueAlertDialog(
          title: Text(context.l10n.deleteProjectsQuestion(total)),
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
              style: moyueDestructiveButtonStyle(context),
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.delete),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;

      final deleteDocIds = {for (final d in payload.documents) d.id};
      final deleteDirPaths = payload.directories.toSet();
      final visible = _children;
      final ranks = <Object, int>{};
      var nextRank = 0;
      for (final name in visible.dirs) {
        final full = _subPath.isEmpty ? name : '$_subPath/$name';
        if (deleteDirPaths.contains(full)) {
          ranks['dir:$name'] = nextRank++;
        }
      }
      for (final doc in visible.docs) {
        if (deleteDocIds.contains(doc.id)) {
          ranks['doc:${doc.id}'] = nextRank++;
        }
      }

      final exitDuration = moyueListExitDuration(context, ranks.length);
      if (exitDuration > Duration.zero && ranks.isNotEmpty) {
        setState(() {
          _selectedIds.removeAll(deleteDocIds);
          _selectedFolderKeys.removeAll(deleteDirPaths);
          _exitingItemRanks = ranks;
        });
        await Future<void>.delayed(exitDuration);
        if (!mounted) return;
      } else {
        setState(() {
          _selectedIds.removeAll(deleteDocIds);
          _selectedFolderKeys.removeAll(deleteDirPaths);
        });
      }

      final failed = await storage.deleteFolderItems(
        rootFolder: folder,
        documents: payload.documents,
        directoryPaths: payload.directories,
      );
      if (!mounted) return;
      if (failed > 0) {
        showLibraryDeleteFailureNotice(context, total: total, failed: failed);
      }
      final folders = await MoyueStorageService.instance.loadFolders();
      if (!mounted) return;
      final matches = folders.where((item) => item.id == _folder.id);
      if (matches.isEmpty) {
        moyuePopCurrentRoute(context);
        return;
      }
      final nextFolder = matches.first;
      setState(() {
        _exitingItemRanks = const <Object, int>{};
        _folder = nextFolder;
      });
      final nextVisible = _children;
      if (nextVisible.dirs.isEmpty && nextVisible.docs.isEmpty) {
        final inkMode = context.isInkMode;
        if (inkMode) {
          _emptyReveal.value = 1;
        } else {
          final reduced = moyueReduceMotionOf(context);
          _emptyReveal.duration = reduced
              ? MoyueMotion.reducedFade
              : MoyueMotion.duration(context, const Duration(milliseconds: 280));
          _emptyReveal.forward(from: 0);
        }
      }
    } on Object catch (error, stack) {
      logMoyueFailure('Reload folder after deletion', error, stack);
      if (mounted) showMoyueSnackBar(context, context.l10n.libraryLoadFailed);
    } finally {
      _deleting = false;
      if (mounted && _exitingItemRanks.isNotEmpty) {
        setState(() => _exitingItemRanks = const <Object, int>{});
      } else if (mounted) {
        setState(() {});
      }
    }
  }

  Future<void> _renameFolder() async {
    if (_selecting) return;
    if (_subPath.isNotEmpty) {
      await _renameSubfolderPath(_subPath, updateCurrentSubPath: true);
      return;
    }
    final name = await showRenameDocumentDialog(
      context,
      title: context.l10n.renameFolderTitle,
      saveLabel: context.l10n.save,
      cancelLabel: context.l10n.cancel,
      initialValue: _folder.name,
      hintText: context.l10n.folderName,
      helperText: '',
      maxLength: 80,
    );
    if (name == null || name == _folder.name || !mounted) return;
    try {
      await MoyueStorageService.instance.renameFolder(_folder, name);
      if (mounted) setState(() => _folder = _folder.copyWith(name: name));
    } on Object catch (error, stack) {
      logMoyueFailure('Library operation', error, stack);
      if (mounted) {
        await showLibraryNotice(
          context,
          context.l10n.renameFolderTitle,
          documentFailureMessage(context, error),
        );
      }
    }
  }

  Future<void> _renameFolderDocument(ReadingDocument document) async {
    final renamed = await renameReadingDocument(context, document, fromLibrary: true);
    if (!mounted || renamed == null) return;
    setState(() => _selectedIds.remove(document.id));
    await _reloadFolder();
  }

  Future<void> _renameSubfolderPath(
    String logicalPath, {
    bool updateCurrentSubPath = false,
  }) async {
    final currentSegment = logicalPath.split('/').last;
    final name = await showRenameDocumentDialog(
      context,
      title: context.l10n.renameFolderTitle,
      saveLabel: context.l10n.save,
      cancelLabel: context.l10n.cancel,
      initialValue: currentSegment,
      hintText: context.l10n.folderName,
      helperText: '',
      maxLength: 80,
    );
    if (name == null || name == currentSegment || !mounted) return;
    try {
      final nextPath = await MoyueStorageService.instance.renameSubfolder(
        rootFolder: _folder,
        logicalPath: logicalPath,
        newName: name,
      );
      if (!mounted) return;
      setState(() {
        if (updateCurrentSubPath) {
          _subPath = nextPath;
        }
        _selectedFolderKeys.remove(logicalPath);
      });
      await _reloadFolder();
    } on Object catch (error, stack) {
      logMoyueFailure('Library operation', error, stack);
      if (mounted) {
        await showLibraryNotice(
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
    final name = await showNewFolderDialog(context);
    if (name == null || !mounted) return;
    try {
      await MoyueStorageService.instance.createSubfolder(
        rootFolder: _folder,
        parentPath: _subPath,
        name: name,
      );
      await _reloadFolder();
    } on Object catch (error, stack) {
      logMoyueFailure('Library operation', error, stack);
      if (mounted) {
        await showLibraryNotice(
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
    Navigator.of(context).restorablePush<ReadingDocument?>(
      moyueDocumentEditorRoute,
      arguments: moyueMarkdownEditorArguments(
        null,
        targetFolder: _folder,
        targetLogicalDirectory: _subPath,
      ),
    );
  }

  Future<void> _importDocument() => pickAndImportLibraryDocument(
    context,
    _importToastOwner,
    folder: _folder,
    logicalDirectory: _subPath,
  );
}
