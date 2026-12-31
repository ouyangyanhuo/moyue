import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/features/library/library_drag_widgets.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/reading_progress_service.dart';
import 'package:moyue_application/widgets/moyue_animated_list_item.dart';

// Both lists use the same drag coordinates, hover state and edge scrolling.
mixin LibraryDragMixin<T extends StatefulWidget> on State<T>, TickerProvider {
  // 首页用文件夹 ID，文件夹内用子目录路径，选中态和拖动快照各自独立。
  final Set<String> selectedIds = {};
  final Set<String> selectedFolderKeys = {};
  final Set<String> _activeDragDocumentIds = {};
  final Set<String> activeDragFolderKeys = {};
  final ValueNotifier<Set<String>> _chargingKeys = ValueNotifier<Set<String>>(
    const <String>{},
  );
  final ValueNotifier<LibraryDragAvatarState> avatarState =
      ValueNotifier<LibraryDragAvatarState>(LibraryDragAvatarState.initial);
  MoyueListReorderTracker get reorderTracker;
  late final progress = _DocumentListProgress(
    deferPublish: reorderTracker.animating,
  );
  bool dragging = false;
  bool _wasSelectingBeforeDrag = false;
  bool _dragMovedSignificantly = false;
  bool _dragAccepted = false;
  Set<String>? _pendingSelectTarget;
  String? _pendingSelectKey;
  Offset? _dragStartGlobalPosition;
  Timer? _pressChargeTimer;
  int? _pressPointerId;
  Offset? _pressStartPosition;

  bool get selecting =>
      selectedIds.isNotEmpty || selectedFolderKeys.isNotEmpty;
  int get selectionCount => selectedIds.length + selectedFolderKeys.length;
  bool get showSelectionVisuals =>
      selecting && (!dragging || _wasSelectingBeforeDrag);

  void onSelectionOrDragChanged() {}

  void finishDrag({bool accepted = false}) {
    _cancelPressCharge();
    _endDrag();
    if (!mounted) return;
    if (accepted) _dragAccepted = true;
    final enterSelectionInPlace =
        !_wasSelectingBeforeDrag &&
        !_dragMovedSignificantly &&
        !_dragAccepted &&
        _pendingSelectTarget != null &&
        _pendingSelectKey != null;
    if (!dragging &&
        _activeDragDocumentIds.isEmpty &&
        activeDragFolderKeys.isEmpty &&
        !enterSelectionInPlace) {
      return;
    }
    setState(() {
      if (enterSelectionInPlace) {
        _pendingSelectTarget!.add(_pendingSelectKey!);
      }
      dragging = false;
      _activeDragDocumentIds.clear();
      activeDragFolderKeys.clear();
      _wasSelectingBeforeDrag = false;
      _dragMovedSignificantly = false;
      _dragAccepted = false;
      _pendingSelectTarget = null;
      _pendingSelectKey = null;
      _dragStartGlobalPosition = null;
    });
    if (enterSelectionInPlace) {
      unawaited(HapticFeedback.selectionClick());
    }
    onSelectionOrDragChanged();
  }

  void _toggleSelection(Set<String> selection, String key) {
    if (dragging) finishDrag();
    setState(() {
      if (!selection.add(key)) selection.remove(key);
    });
    onSelectionOrDragChanged();
  }

  void _beginRowPointerDown(
    PointerDownEvent event, {
    required bool isFolder,
    required String id,
  }) {
    if (dragging) return;
    _pressChargeTimer?.cancel();
    _pressPointerId = event.pointer;
    _pressStartPosition = event.position;
    final chargeKey = isFolder ? 'folder:$id' : 'doc:$id';
    _pressChargeTimer = Timer(const Duration(milliseconds: 70), () {
      if (!mounted || dragging || _pressPointerId != event.pointer) return;
      final next = <String>{chargeKey};
      if (selecting) {
        for (final docId in selectedIds) {
          next.add('doc:$docId');
        }
        for (final folderKey in selectedFolderKeys) {
          next.add('folder:$folderKey');
        }
      }
      _chargingKeys.value = next;
    });
  }

  void _handleRowPointerMove(PointerMoveEvent event) {
    if (event.pointer != _pressPointerId || _pressStartPosition == null) return;
    if ((event.position - _pressStartPosition!).distance > 10.0) {
      _cancelPressCharge();
    }
  }

  void _cancelPressCharge() {
    _pressChargeTimer?.cancel();
    _pressChargeTimer = null;
    _pressPointerId = null;
    _pressStartPosition = null;
    if (_chargingKeys.value.isNotEmpty) {
      _chargingKeys.value = const <String>{};
    }
  }

  void _startDrag(
    Set<String> selection,
    String key, {
    required bool isFolder,
  }) {
    _cancelPressCharge();
    unawaited(HapticFeedback.mediumImpact());
    final wasSelecting = selecting;
    setState(() {
      _wasSelectingBeforeDrag = wasSelecting;
      _dragMovedSignificantly = false;
      _dragAccepted = false;
      _pendingSelectTarget = selection;
      _pendingSelectKey = key;
      _activeDragDocumentIds.clear();
      activeDragFolderKeys.clear();
      if (wasSelecting) {
        selection.add(key);
        _activeDragDocumentIds.addAll(selectedIds);
        activeDragFolderKeys.addAll(selectedFolderKeys);
      } else if (isFolder) {
        activeDragFolderKeys.add(key);
      } else {
        _activeDragDocumentIds.add(key);
      }
      dragging = true;
    });
    onSelectionOrDragChanged();
  }

  // 只有外层处理长按，避免列表项与拖拽手势竞争。拖动开始时再读取选区。
  Widget _draggableRow<P extends Object>({
    required P Function() dragData,
    required Set<String> selection,
    required String id,
    required bool isFolder,
    required bool dimmed,
    required String compactTitle,
    required VoidCallback onOpen,
    required Widget Function(
      bool feedback,
      bool slotPlaceholder,
      bool charging,
      bool dangerBar,
      VoidCallback onTap,
    )
    buildRow,
  }) {
    final count = selecting
        ? selectionCount + (selection.contains(id) ? 0 : 1)
        : 1;
    final chargeKey = isFolder ? 'folder:$id' : 'doc:$id';
    final row = ValueListenableBuilder<Set<String>>(
      valueListenable: _chargingKeys,
      builder: (context, chargingSet, _) {
        final isCharging = !dimmed && chargingSet.contains(chargeKey);
        return buildRow(false, dimmed, isCharging, false, () {
          if (selecting) {
            _toggleSelection(selection, id);
          } else {
            onOpen();
          }
        });
      },
    );
    final slotRow = buildRow(false, true, false, false, () {});
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) =>
          _beginRowPointerDown(event, isFolder: isFolder, id: id),
      onPointerMove: _handleRowPointerMove,
      onPointerUp: (_) => _cancelPressCharge(),
      onPointerCancel: (_) => _cancelPressCharge(),
      child: LibraryDeferredLongPressDraggable<P>(
        buildData: dragData,
        delay: const Duration(milliseconds: 280),
        hapticFeedbackOnStart: false,
        onDragStartMetrics: (offset, width, globalPosition) {
          _dragStartOffsetX = offset.dx;
          _dragStartOffsetY = offset.dy;
          _dragFeedbackWidth = width;
          _dragStartGlobalPosition = globalPosition;
        },
        onDragStarted: () => _startDrag(selection, id, isFolder: isFolder),
        onDragUpdate: _handleDragUpdate,
        onDragEnd: (details) => finishDrag(accepted: details.wasAccepted),
        onDragCompleted: () => finishDrag(accepted: true),
        onDraggableCanceled: (_, _) => finishDrag(),
        feedback: Builder(
          builder: (feedbackContext) {
            final fullWidth =
                _dragFeedbackWidth ??
                (MediaQuery.sizeOf(feedbackContext).width - 32);
            return LibraryDragFeedbackAvatar(
              avatarState: avatarState,
              count: count,
              fullWidth: fullWidth,
              anchorOffset: Offset(_dragStartOffsetX, _dragStartOffsetY),
              compactTitle: compactTitle,
              buildFullCard: (dangerBar) =>
                  buildRow(true, false, false, dangerBar, () {}),
            );
          },
        ),
        childWhenDragging: slotRow,
        child: row,
      ),
    );
  }

  Widget folderTile<P extends Object>({
    required String id,
    required String name,
    required int docCount,
    required DateTime? latestUpdatedAt,
    required Object titleHeroTag,
    required bool dimmed,
    required bool dropTarget,
    required P Function() dragData,
    required VoidCallback onOpen,
  }) => _draggableRow(
    dragData: dragData,
    selection: selectedFolderKeys,
    id: id,
    isFolder: true,
    dimmed: dimmed,
    compactTitle: name,
    onOpen: onOpen,
    buildRow: (feedback, slotPlaceholder, charging, dangerBar, onTap) =>
        LibraryFolderRow(
          title: name,
          docCount: docCount,
          latestUpdatedAt: latestUpdatedAt,
          titleHeroTag: feedback ? null : titleHeroTag,
          selected: !slotPlaceholder && selectedFolderKeys.contains(id),
          selecting: !feedback && showSelectionVisuals,
          elevated: feedback,
          slotPlaceholder: slotPlaceholder,
          pressing: charging,
          charging: charging,
          chargeBarLit: feedback || slotPlaceholder,
          chargeBarDanger: dangerBar,
          dropTarget: !feedback && dropTarget,
          onTap: onTap,
        ),
  );

  Widget documentTile<P extends Object>(
    BuildContext context, {
    required ReadingDocument document,
    required int docIndex,
    required String docHeroTag,
    required P Function() dragData,
    required bool Function(P) canAcceptDoc,
    required bool Function(P, int gapIndex) isValidReorderGap,
    required Future<void> Function(P, bool) reorder,
    bool horizontal = false,
  }) {
    final dimmed = dragging && _activeDragDocumentIds.contains(document.id);
    final docProgress = progress.watch(document.id);
    final sourceKey = 'doc:${document.id}';
    final inkMode = context.isInkMode;
    final draggableDoc = _draggableRow(
      dragData: dragData,
      selection: selectedIds,
      id: document.id,
      isFolder: false,
      dimmed: dimmed,
      compactTitle: document.title,
      onOpen: () => Navigator.of(context).push(
        libraryReaderRoute(context, document, titleHeroTag: docHeroTag),
      ),
      buildRow: (feedback, slotPlaceholder, charging, dangerBar, onTap) =>
          LibraryDocumentTile(
            document: document,
            progress: docProgress,
            deferCoverReveal: feedback ? null : reorderTracker.animating,
            titleHeroTag: feedback ? null : docHeroTag,
            onTap: onTap,
            selected: !slotPlaceholder && selectedIds.contains(document.id),
            selecting: !feedback && showSelectionVisuals,
            elevated: feedback,
            slotPlaceholder: slotPlaceholder,
            pressing: charging,
            charging: charging,
            chargeBarLit: feedback || slotPlaceholder,
            chargeBarDanger: dangerBar,
          ),
    );
    final cellChild = horizontal
        ? WideLibraryGridCell(inkMode: inkMode, child: draggableDoc)
        : draggableDoc;
    return Builder(
      builder: (rowContext) => DragTarget<P>(
        onWillAcceptWithDetails: (details) => canAcceptDoc(details.data),
        onMove: (details) {
          if (!canAcceptDoc(details.data)) return;
          final insertAfter = _resolveInsertAfter(
            rowContext,
            details.offset,
            horizontal: horizontal,
          );
          final gapIndex = insertAfter ? docIndex + 1 : docIndex;
          setHoverReorderGap(
            sourceKey: sourceKey,
            partition: 'doc',
            gapIndex: gapIndex,
            anchorIndex: docIndex,
            valid: isValidReorderGap(details.data, gapIndex),
          );
        },
        onLeave: (_) => clearHoverFrom(sourceKey),
        onAcceptWithDetails: (details) {
          final currentHover = hoverState.value;
          final insertAfter =
              currentHover.partition == 'doc' &&
                  currentHover.insertGapIndex != null
              ? currentHover.insertGapIndex! > docIndex
              : _resolveInsertAfter(
                  rowContext,
                  details.offset,
                  horizontal: horizontal,
                );
          clearHoverState();
          unawaited(reorder(details.data, insertAfter));
        },
        builder: (context, candidates, _) =>
            ValueListenableBuilder<LibraryDragHoverState>(
              valueListenable: hoverState,
              builder: (context, hover, child) {
                final shift = dimmed
                    ? 0.0
                    : hover.gapShiftFor(rowPartition: 'doc', index: docIndex);
                return LibraryReorderRowMotion(
                  shift: shift,
                  horizontal: horizontal,
                  swell: false,
                  showLeadingLine: hover.showsTopLineFor(
                    rowPartition: 'doc',
                    index: docIndex,
                    horizontal: horizontal,
                  ),
                  showTrailingLine: hover.showsBottomLineFor(
                    rowPartition: 'doc',
                    index: docIndex,
                    horizontal: horizontal,
                  ),
                  child: child!,
                );
              },
              child: cellChild,
            ),
      ),
    );
  }

  double get dragBottomInset;
  double _dragStartOffsetX = 0;
  double _dragStartOffsetY = 0;
  double? _dragFeedbackWidth;
  String? _hoverSourceKey;
  final ScrollController scrollController = ScrollController();
  late final LibraryDragEdgeAutoScroller _edgeAutoScroller = LibraryDragEdgeAutoScroller(
    scrollController,
    this,
  );
  final ValueNotifier<LibraryDragHoverState> hoverState = ValueNotifier(
    LibraryDragHoverState.empty,
  );
  int _lastTriggerMs = 0;

  void _selectionClick() {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastTriggerMs < 35) return;
    _lastTriggerMs = now;
    unawaited(HapticFeedback.selectionClick());
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    final padding = MediaQuery.paddingOf(context);
    final height = MediaQuery.sizeOf(context).height;
    final pos = details.globalPosition;
    _dragStartGlobalPosition ??= pos;
    if ((pos - _dragStartGlobalPosition!).distance >= 10.0) {
      _dragMovedSignificantly = true;
    }

    final bottomDist = height - pos.dy - padding.bottom;
    final nextCompact = bottomDist <= 170.0;
    final nextTilt = (details.delta.dx * 0.008).clamp(-0.04, 0.04);
    final currentAvatar = avatarState.value;
    final nextAvatar = currentAvatar.copyWith(
      compact: nextCompact,
      tiltRad: nextTilt,
    );
    if (nextAvatar != currentAvatar) {
      avatarState.value = nextAvatar;
    }

    // Pause edge auto-scrolling when the finger enters the bottom drop dock
    // corridor so aiming at Delete / Move never causes runaway scrolling.
    if (bottomDist <= 126.0) {
      _edgeAutoScroller.stop();
      return;
    }
    _edgeAutoScroller.update(
      globalY: pos.dy,
      topThreshold: padding.top + 88,
      bottomThreshold: height - padding.bottom - dragBottomInset,
    );
  }

  double _rowPointerFraction(
    BuildContext rowContext,
    Offset feedbackTopLeftGlobal, {
    bool horizontal = false,
  }) {
    final renderObject = rowContext.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return 0.5;
    if (horizontal) {
      final width = renderObject.size.width;
      if (width <= 0) return 0.5;
      final pointerX = feedbackTopLeftGlobal.dx + _dragStartOffsetX;
      final localX = renderObject.globalToLocal(Offset(pointerX, 0)).dx;
      return (localX / width).clamp(0.0, 1.0);
    }
    final height = renderObject.size.height;
    if (height <= 0) return 0.5;
    final pointerY = feedbackTopLeftGlobal.dy + _dragStartOffsetY;
    final localY = renderObject.globalToLocal(Offset(0, pointerY)).dy;
    return (localY / height).clamp(0.0, 1.0);
  }

  LibraryFolderDropZone resolveFolderDropZone(
    BuildContext rowContext,
    DragTargetDetails<Object> details, {
    required bool canReorder,
    bool canMoveInside = true,
    bool horizontal = false,
  }) {
    if (!canReorder) return LibraryFolderDropZone.inside;
    final fraction = _rowPointerFraction(
      rowContext,
      details.offset,
      horizontal: horizontal,
    );
    if (!canMoveInside) {
      return fraction < 0.5 ? LibraryFolderDropZone.before : LibraryFolderDropZone.after;
    }
    final edgeBand = horizontal ? 0.26 : 0.28;
    if (fraction < edgeBand) return LibraryFolderDropZone.before;
    if (fraction > 1.0 - edgeBand) return LibraryFolderDropZone.after;
    return LibraryFolderDropZone.inside;
  }

  bool _resolveInsertAfter(
    BuildContext rowContext,
    Offset feedbackTopLeftGlobal, {
    bool horizontal = false,
  }) =>
      _rowPointerFraction(
        rowContext,
        feedbackTopLeftGlobal,
        horizontal: horizontal,
      ) >=
      0.5;

  void setHoverFolderDropInside(String sourceKey, String folderId) {
    _hoverSourceKey = sourceKey;
    final next = LibraryDragHoverState(
      folderKey: folderId,
      folderZone: LibraryFolderDropZone.inside,
    );
    if (hoverState.value == next) return;
    hoverState.value = next;
  }

  void setHoverReorderGap({
    required String sourceKey,
    required String partition,
    required int gapIndex,
    required bool valid,
    int? anchorIndex,
  }) {
    _hoverSourceKey = sourceKey;
    if (!valid) {
      if (!hoverState.value.isEmpty) {
        hoverState.value = LibraryDragHoverState.empty;
      }
      return;
    }
    final next = LibraryDragHoverState(
      partition: partition,
      insertGapIndex: gapIndex,
      anchorIndex: anchorIndex,
    );
    if (hoverState.value == next) return;
    _selectionClick();
    hoverState.value = next;
  }

  void clearHoverFrom(String sourceKey) {
    if (_hoverSourceKey != sourceKey) return;
    _hoverSourceKey = null;
    if (!hoverState.value.isEmpty) {
      hoverState.value = LibraryDragHoverState.empty;
    }
  }

  void clearHoverState() {
    _hoverSourceKey = null;
    if (hoverState.value.isEmpty) return;
    hoverState.value = LibraryDragHoverState.empty;
  }

  int get activeDragCount =>
      math.max(1, _activeDragDocumentIds.length + activeDragFolderKeys.length);

  void setDropZoneArmed({bool? delete, bool? move}) {
    final current = avatarState.value;
    final nextDelete = delete ?? current.armedDelete;
    final nextMove = move ?? current.armedMove;
    if (nextDelete == current.armedDelete && nextMove == current.armedMove) {
      return;
    }
    if (nextDelete && !current.armedDelete) {
      unawaited(HapticFeedback.heavyImpact());
    } else if (nextMove && !current.armedMove) {
      _selectionClick();
    }
    avatarState.value = current.copyWith(
      armedDelete: nextDelete,
      armedMove: nextMove,
    );
  }

  void _endDrag() {
    _edgeAutoScroller.stop();
    _dragStartOffsetX = 0;
    _dragStartOffsetY = 0;
    _dragFeedbackWidth = null;
    _hoverSourceKey = null;
    hoverState.value = LibraryDragHoverState.empty;
    avatarState.value = LibraryDragAvatarState.initial;
  }

  /// Shared bottom selection glass bar wrapper for Library and Folder pages.
  Widget buildSelectionBottomOverlay(
    BuildContext context, {
    required bool inkMode,
    required bool reduced,
    required List<LibrarySelectionBarAction> actions,
    Key? barKey,
    double bottomOffset = 18,
  }) => Positioned(
    left: 16,
    right: 16,
    bottom: MediaQuery.paddingOf(context).bottom + bottomOffset,
    child: Center(
      child: LibraryDragBarReveal(
        inkMode: inkMode,
        reduced: reduced,
        child: LibrarySelectionGlassBar(
          key: barKey,
          inkMode: inkMode,
          actions: actions,
        ),
      ),
    ),
  );

  /// Shared bottom magnetic drop-dock shell for Library and Folder pages.
  Widget buildDragBottomDockOverlay(
    BuildContext context, {
    required bool inkMode,
    required bool reduced,
    double maxWidth = 420,
    double bottomOffset = 18,
    bool compactDeleteCopy = false,
    required Widget Function(
      BuildContext context,
      LibraryDragAvatarState avatar,
      String armedDeleteLabel,
    )
    builder,
  }) => Positioned(
    left: 16,
    right: 16,
    bottom: MediaQuery.paddingOf(context).bottom + bottomOffset,
    child: Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: LibraryDragBarReveal(
          inkMode: inkMode,
          reduced: reduced,
          child: ValueListenableBuilder<LibraryDragAvatarState>(
            valueListenable: avatarState,
            builder: (context, avatar, _) {
              final zh = context.isChinese;
              final dragCount = activeDragCount;
              final armedDeleteLabel = zh
                  ? (dragCount > 1
                        ? (compactDeleteCopy
                              ? '松手删 $dragCount 项'
                              : '松手删除 $dragCount 项')
                        : '松手删除')
                  : (dragCount > 1
                        ? (compactDeleteCopy
                              ? 'Delete $dragCount'
                              : 'Drop to delete $dragCount')
                        : 'Drop to delete');
              return builder(context, avatar, armedDeleteLabel);
            },
          ),
        ),
      ),
    ),
  );

  @override
  void dispose() {
    _pressChargeTimer?.cancel();
    _chargingKeys.dispose();
    avatarState.dispose();
    _edgeAutoScroller.dispose();
    hoverState.dispose();
    scrollController.dispose();
    super.dispose();
  }
}

class _DocumentListProgress {
  _DocumentListProgress({this.deferPublish}) {
    _service.updates.addListener(_onProgressSaved);
    deferPublish?.addListener(_onDeferChanged);
  }

  final _service = ReadingProgressService.instance;
  final ValueListenable<bool>? deferPublish;
  final _values = <String, ReadingProgress>{};
  final _rows = <String, ValueNotifier<ReadingProgress?>>{};
  final _pendingPublish = <String, ReadingProgress?>{};
  Set<String> _ids = const {};
  final _loaded = <String>{};
  Set<String>? _updatedWhileLoading;
  int _generation = 0;

  ValueNotifier<ReadingProgress?> watch(String id) =>
      _rows.putIfAbsent(id, () => ValueNotifier(_values[id]));

  Future<void> load(Iterable<ReadingDocument> documents) async {
    final ids = documents.map((document) => document.id).toSet();
    if (ids.length == _ids.length && _ids.containsAll(ids)) return;
    _ids = ids;
    _loaded.retainAll(ids);
    final generation = ++_generation;
    final updatedWhileLoading = _updatedWhileLoading = <String>{};
    _values.removeWhere((id, _) => !ids.contains(id));
    _pendingPublish.removeWhere((id, _) => !ids.contains(id));
    for (final id in _rows.keys.where((id) => !ids.contains(id)).toList()) {
      _rows.remove(id)?.dispose();
    }
    final requested = ids.difference(_loaded);
    final values = await _service.readMany(requested);
    if (_generation != generation) return;
    _loaded.addAll(requested);
    final defer = deferPublish?.value ?? false;
    for (final id in requested) {
      if (updatedWhileLoading.contains(id)) continue;
      if (defer) {
        _pendingPublish[id] = values[id];
      } else {
        _set(id, values[id]);
      }
    }
    _updatedWhileLoading = null;
  }

  void _onDeferChanged() {
    if (deferPublish?.value ?? false) return;
    if (_pendingPublish.isEmpty) return;
    final entries = Map<String, ReadingProgress?>.of(_pendingPublish);
    _pendingPublish.clear();
    for (final entry in entries.entries) {
      if (_ids.contains(entry.key)) {
        _set(entry.key, entry.value);
      }
    }
  }

  void _onProgressSaved() {
    final change = _service.updates.value;
    if (change == null || !_ids.contains(change.id)) return;
    _loaded.add(change.id);
    _updatedWhileLoading?.add(change.id);
    _pendingPublish.remove(change.id);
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
    _pendingPublish.clear();
    deferPublish?.removeListener(_onDeferChanged);
    _service.updates.removeListener(_onProgressSaved);
    for (final row in _rows.values) {
      row.dispose();
    }
  }
}

