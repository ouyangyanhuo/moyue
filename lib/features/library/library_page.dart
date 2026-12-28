import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb, ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/display/moyue_responsive.dart';
import 'package:moyue_application/core/files/document_import_policy.dart';
import 'package:moyue_application/core/files/sample_document.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/widgets/empty_collection.dart';
import 'package:moyue_application/widgets/moyue_alert_dialog.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/widgets/moyue_animated_list_item.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/features/reader/epub/epub_cover_thumbnail.dart';
import 'package:moyue_application/features/reader/epub/epub_reader_page.dart';
import 'package:moyue_application/features/editor/document_editor_page.dart';
import 'package:moyue_application/features/library/move_destination_sheet.dart';
import 'package:moyue_application/features/reader/document/document_reader_page.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/services/package_import_task.dart';
import 'package:moyue_application/services/reading_progress_service.dart';
import 'package:moyue_application/services/system_share_service.dart';
import 'package:moyue_application/widgets/moyue_action_menu.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:moyue_application/widgets/floating_page_shell.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';
import 'package:moyue_application/widgets/moyue_create_menu.dart';
import 'package:moyue_application/widgets/moyue_guide_overlay.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';
import 'package:moyue_application/widgets/paper_list_selection.dart';
import 'package:moyue_application/widgets/rename_document_dialog.dart';
import 'package:moyue_application/widgets/scrolling_title.dart';

Route<void> _libraryReaderRoute(
  BuildContext context,
  ReadingDocument document, {
  Object? titleHeroTag,
}) => document.kind == DocumentKind.epub
    ? epubReaderRoute(context, document, titleHeroTag: titleHeroTag)
    : documentReaderRoute(context, document, titleHeroTag: titleHeroTag);

enum _FolderDropZone { before, inside, after }

bool _selectingImport = false;

Future<void> _pickAndImport(
  BuildContext context,
  Object toastOwner, {
  LibraryFolder? folder,
  String logicalDirectory = '',
}) async {
  final l10n = context.l10n;
  if (_selectingImport) {
    showMoyueSnackBar(context, l10n.importBusy);
    return;
  }
  _selectingImport = true;
  try {
    // Android SAF can hide Markdown files when a MIME filter is applied.
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty || !context.mounted) return;

    final storage = MoyueStorageService.instance;
    final total = files.length;
    final isBatch = total > 1;
    var showingProgress = false;
    var succeeded = 0;
    ReadingDocument? singleImported;
    ImportCancelled? cancelled;

    try {
      for (var i = 0; i < total; i++) {
        final file = files[i];
        final extension = DocumentImportPolicy.supportedExtensionOf(file.name);
        if (extension == null) continue;
        final isPackage = DocumentImportPolicy.packageExtensions.contains(
          extension,
        );
        if (!context.mounted) break;
        final isEpub = extension == 'epub';
        final task = isPackage || isEpub ? PackageImportTask(isEpub: isEpub) : null;
        VoidCallback? hideProgress;
        try {
          if (task != null) {
            hideProgress = showPackageImportProgress(
              Overlay.of(context, rootOverlay: true),
              task,
              batch: isBatch ? l10n.importingFilesProgress(i + 1, total) : null,
            );
          } else if (isBatch) {
            showingProgress = true;
            showMoyueSnackBar(
              context,
              l10n.importingFilesProgress(i + 1, total),
              autoDismiss: false,
              owner: toastOwner,
            );
          }
          final length = task == null
              ? await file.length()
              : await task.read(file.length());
          task?.check();
          final ReadingDocument document;
          // Unknown or large archives use the bounded streaming path.
          if (isPackage && (length == null || length >= 64 * 1024)) {
            final path = kIsWeb ? null : file.path;
            document = await storage.importArchive(
              fileName: file.name,
              task: task,
              path: path,
              input: path == null
                  ? file.readAsByteStream()
                  : const Stream.empty(),
              folder: folder,
              logicalDirectory: logicalDirectory,
            );
          } else {
            if (length != null) {
              DocumentImportPolicy.checkSize(extension, length);
            }
            final bytes = task == null
                ? await file.readAsBytes()
                : await task.read(file.readAsBytes());
            task?.check();
            if (length != bytes.length) {
              DocumentImportPolicy.checkSize(extension, bytes.length);
            }
            document = await storage.importDocumentPackage(
              fileName: file.name,
              task: task,
              bytes: bytes,
              folder: folder,
              logicalDirectory: logicalDirectory,
            );
          }
          succeeded++;
          if (!isBatch) singleImported = document;
        } on ImportCancelled catch (reason) {
          cancelled = reason;
          break;
        } on Object catch (error, stack) {
          logMoyueFailure('Import document', error, stack);
        } finally {
          hideProgress?.call();
          task?.dispose();
        }
      }
    } finally {
      if (showingProgress) dismissMoyueOverlayMessage(owner: toastOwner);
    }

    if (!context.mounted) return;
    if (cancelled != null) {
      showMoyueSnackBar(
        context,
        cancelled.timedOut ? l10n.importTimedOut : l10n.importCancelled,
        title: succeeded > 0 ? l10n.importMultipleSucceeded(succeeded) : null,
      );
      return;
    }
    final summary = switch (succeeded) {
      0 => l10n.importFailedPlain,
      _ when succeeded < total =>
        l10n.importPartiallySucceeded(succeeded, total - succeeded),
      1 => l10n.importSucceeded,
      _ => l10n.importMultipleSucceeded(succeeded),
    };
    showMoyueSnackBar(context, summary);

    // Folder pages already reload from the storage notification; multi-file
    // imports stay on the list so the user sees all imported items and toast.
    if (folder != null || singleImported == null) return;
    unawaited(Navigator.of(context).push(_libraryReaderRoute(context, singleImported)));
  } on Object catch (error, stack) {
    logMoyueFailure('Import document', error, stack);
    if (context.mounted) {
      showMoyueSnackBar(context, l10n.importFailedPlain);
    }
  } finally {
    _selectingImport = false;
  }
}

/// Reorders a single partition (folders-only or documents-only) by moving all
/// items matching [movingKeys] — preserving their original relative order —
/// before or after the item at [targetIndex]. Returns `null` when the drop is a
/// no-op (e.g. target is in [movingKeys] or resulting order is unchanged).
@visibleForTesting
List<T>? reorderPartitionItems<T, K>({
  required List<T> current,
  required Set<K> movingKeys,
  required K Function(T item) keyOf,
  required int targetIndex,
  required bool insertAfter,
}) {
  if (movingKeys.isEmpty ||
      targetIndex < 0 ||
      targetIndex >= current.length) {
    return null;
  }
  final targetKey = keyOf(current[targetIndex]);
  if (movingKeys.contains(targetKey)) return null;

  final moving = <T>[];
  final remaining = <T>[];
  for (final item in current) {
    if (movingKeys.contains(keyOf(item))) {
      moving.add(item);
    } else {
      remaining.add(item);
    }
  }
  if (moving.isEmpty) return null;

  final remainingTargetIndex = remaining.indexWhere(
    (item) => keyOf(item) == targetKey,
  );
  if (remainingTargetIndex < 0) return null;

  final insertIndex = insertAfter
      ? remainingTargetIndex + 1
      : remainingTargetIndex;
  final next = <T>[
    ...remaining.sublist(0, insertIndex),
    ...moving,
    ...remaining.sublist(insertIndex),
  ];

  var changed = false;
  for (var i = 0; i < current.length; i++) {
    if (keyOf(current[i]) != keyOf(next[i])) {
      changed = true;
      break;
    }
  }
  return changed ? next : null;
}

/// Checks whether moving [movingKeys] into the partition gap [gapIndex]
/// (`0..current.length`) actually changes the order, so hover feedback never
/// renders meaningless no-op insertion lines beside the dragged items.
bool _wouldReorderGapChange<T, K>({
  required List<T> current,
  required Set<K> movingKeys,
  required K Function(T item) keyOf,
  required int gapIndex,
}) {
  if (movingKeys.isEmpty || gapIndex < 0 || gapIndex > current.length) {
    return false;
  }
  final before = <K>[];
  final moving = <K>[];
  final after = <K>[];
  for (var i = 0; i < current.length; i++) {
    final key = keyOf(current[i]);
    if (movingKeys.contains(key)) {
      moving.add(key);
    } else if (i < gapIndex) {
      before.add(key);
    } else {
      after.add(key);
    }
  }
  if (moving.isEmpty) return false;
  var pos = 0;
  for (final key in before) {
    if (keyOf(current[pos++]) != key) return true;
  }
  for (final key in moving) {
    if (keyOf(current[pos++]) != key) return true;
  }
  for (final key in after) {
    if (keyOf(current[pos++]) != key) return true;
  }
  return false;
}

String _moveSuccessMessage(
  BuildContext context, {
  required int count,
  required String destinationLabel,
}) => count <= 1
    ? context.l10n.movedToDestination(destinationLabel)
    : context.l10n.movedItemsToDestination(count, destinationLabel);

@immutable
class _DragHoverState {
  const _DragHoverState({
    this.folderKey,
    this.folderZone,
    this.partition,
    this.insertGapIndex,
    this.anchorIndex,
  });

  static const empty = _DragHoverState();

  final String? folderKey;
  final _FolderDropZone? folderZone;

  /// `'folder'` or `'doc'` when hovering a valid reorder gap, `null` otherwise.
  final String? partition;

  /// Partition index immediately AFTER the active insertion gap (`0..len`).
  /// Single-owner rule:
  /// - In vertical lists: `gap == 0` draws on row 0's top; `gap == k` (`k >= 1`)
  ///   draws on row `k - 1`'s bottom.
  /// - In multi-column grids: [anchorIndex] keeps the single vertical bar on
  ///   the hovered card's edge even across row wraps (never drawing two bars).
  final int? insertGapIndex;
  final int? anchorIndex;

  bool get isEmpty => folderKey == null && insertGapIndex == null;

  bool showsTopLineFor({
    required String rowPartition,
    required int index,
    bool horizontal = false,
  }) {
    if (partition != rowPartition || insertGapIndex == null) return false;
    if (horizontal && anchorIndex != null) {
      return insertGapIndex == index && anchorIndex == index;
    }
    return insertGapIndex == 0 && index == 0;
  }

  bool showsBottomLineFor({
    required String rowPartition,
    required int index,
    bool horizontal = false,
  }) {
    if (partition != rowPartition || insertGapIndex == null) return false;
    if (horizontal && anchorIndex != null) {
      return insertGapIndex == index + 1 && anchorIndex == index;
    }
    return insertGapIndex == index + 1;
  }

  bool hidesSeparatorAt({required int listIndex, required int folderCount}) {
    final gap = insertGapIndex;
    if (gap == null) return false;
    if (partition == 'folder') {
      return listIndex < folderCount - 1 && gap == listIndex + 1;
    }
    if (partition == 'doc') {
      return listIndex >= folderCount && gap == (listIndex - folderCount) + 1;
    }
    return false;
  }

  double gapShiftFor({required String rowPartition, required int index}) {
    if (partition != rowPartition || insertGapIndex == null) return 0;
    if (index == insertGapIndex! - 1) return -8.0;
    if (index == insertGapIndex) return 8.0;
    return 0;
  }

  @override
  bool operator ==(Object other) =>
      other is _DragHoverState &&
      other.folderKey == folderKey &&
      other.folderZone == folderZone &&
      other.partition == partition &&
      other.insertGapIndex == insertGapIndex &&
      other.anchorIndex == anchorIndex;

  @override
  int get hashCode =>
      Object.hash(folderKey, folderZone, partition, insertGapIndex, anchorIndex);
}

class _DragAvatarState {
  const _DragAvatarState({
    this.compact = false,
    this.armedDelete = false,
    this.armedMove = false,
    this.tiltRad = 0.0,
  });

  static const initial = _DragAvatarState();

  final bool compact;
  final bool armedDelete;
  final bool armedMove;
  final double tiltRad;

  _DragAvatarState copyWith({
    bool? compact,
    bool? armedDelete,
    bool? armedMove,
    double? tiltRad,
  }) => _DragAvatarState(
    compact: compact ?? this.compact,
    armedDelete: armedDelete ?? this.armedDelete,
    armedMove: armedMove ?? this.armedMove,
    tiltRad: tiltRad ?? this.tiltRad,
  );

  @override
  bool operator ==(Object other) =>
      other is _DragAvatarState &&
      other.compact == compact &&
      other.armedDelete == armedDelete &&
      other.armedMove == armedMove &&
      (other.tiltRad - tiltRad).abs() < 0.002;

  @override
  int get hashCode =>
      Object.hash(compact, armedDelete, armedMove, (tiltRad * 500).round());
}

// Both lists use the same drag coordinates, hover state and edge scrolling.
mixin _LibraryDrag<T extends StatefulWidget> on State<T>, TickerProvider {
  // 首页用文件夹 ID，文件夹内用子目录路径，选中态和拖动快照各自独立。
  final Set<String> _selectedIds = {};
  final Set<String> _selectedFolderKeys = {};
  final Set<String> _activeDragDocumentIds = {};
  final Set<String> _activeDragFolderKeys = {};
  final ValueNotifier<Set<String>> _chargingKeys = ValueNotifier<Set<String>>(
    const <String>{},
  );
  final ValueNotifier<_DragAvatarState> _avatarState =
      ValueNotifier<_DragAvatarState>(_DragAvatarState.initial);
  MoyueListReorderTracker get _reorderTracker;
  late final _progress = _DocumentListProgress(
    deferPublish: _reorderTracker.animating,
  );
  bool _dragging = false;
  bool _wasSelectingBeforeDrag = false;
  bool _dragMovedSignificantly = false;
  bool _dragAccepted = false;
  Set<String>? _pendingSelectTarget;
  String? _pendingSelectKey;
  Offset? _dragStartGlobalPosition;
  Timer? _pressChargeTimer;
  int? _pressPointerId;
  Offset? _pressStartPosition;

  bool get _selecting =>
      _selectedIds.isNotEmpty || _selectedFolderKeys.isNotEmpty;
  int get _selectionCount => _selectedIds.length + _selectedFolderKeys.length;
  bool get _showSelectionVisuals =>
      _selecting && (!_dragging || _wasSelectingBeforeDrag);

  void _onSelectionOrDragChanged() {}

  void _finishDrag() {
    _cancelPressCharge();
    _endDrag();
    if (!mounted) return;
    final enterSelectionInPlace =
        !_wasSelectingBeforeDrag &&
        !_dragMovedSignificantly &&
        !_dragAccepted &&
        _pendingSelectTarget != null &&
        _pendingSelectKey != null;
    if (!_dragging &&
        _activeDragDocumentIds.isEmpty &&
        _activeDragFolderKeys.isEmpty &&
        !enterSelectionInPlace) {
      return;
    }
    setState(() {
      if (enterSelectionInPlace) {
        _pendingSelectTarget!.add(_pendingSelectKey!);
      }
      _dragging = false;
      _activeDragDocumentIds.clear();
      _activeDragFolderKeys.clear();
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
    _onSelectionOrDragChanged();
  }

  void _toggleSelection(Set<String> selection, String key) {
    if (_dragging) _finishDrag();
    setState(() {
      if (!selection.add(key)) selection.remove(key);
    });
    _onSelectionOrDragChanged();
  }

  void _beginRowPointerDown(
    PointerDownEvent event, {
    required bool isFolder,
    required String id,
  }) {
    if (_dragging) return;
    _pressChargeTimer?.cancel();
    _pressPointerId = event.pointer;
    _pressStartPosition = event.position;
    final chargeKey = isFolder ? 'folder:$id' : 'doc:$id';
    _pressChargeTimer = Timer(const Duration(milliseconds: 70), () {
      if (!mounted || _dragging || _pressPointerId != event.pointer) return;
      final next = <String>{chargeKey};
      if (_selecting) {
        for (final docId in _selectedIds) {
          next.add('doc:$docId');
        }
        for (final folderKey in _selectedFolderKeys) {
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
    final wasSelecting = _selecting;
    setState(() {
      _wasSelectingBeforeDrag = wasSelecting;
      _dragMovedSignificantly = false;
      _dragAccepted = false;
      _dragStartGlobalPosition = null;
      _pendingSelectTarget = selection;
      _pendingSelectKey = key;
      _activeDragDocumentIds.clear();
      _activeDragFolderKeys.clear();
      if (wasSelecting) {
        selection.add(key);
        _activeDragDocumentIds.addAll(_selectedIds);
        _activeDragFolderKeys.addAll(_selectedFolderKeys);
      } else if (isFolder) {
        _activeDragFolderKeys.add(key);
      } else {
        _activeDragDocumentIds.add(key);
      }
      _dragging = true;
    });
    _onSelectionOrDragChanged();
  }

  // 只有外层处理长按，避免列表项与拖拽手势竞争。拖动开始时再读取选区。
  Widget _draggableRow<P extends Object>({
    required P Function() dragData,
    required Set<String> selection,
    required String id,
    required bool isFolder,
    required bool dimmed,
    required String compactTitle,
    required IconData compactIcon,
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
    final count = _selecting
        ? _selectionCount + (selection.contains(id) ? 0 : 1)
        : 1;
    final chargeKey = isFolder ? 'folder:$id' : 'doc:$id';
    final row = ValueListenableBuilder<Set<String>>(
      valueListenable: _chargingKeys,
      builder: (context, chargingSet, _) {
        final isCharging = !dimmed && chargingSet.contains(chargeKey);
        return buildRow(false, dimmed, isCharging, false, () {
          if (_selecting) {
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
      child: _DeferredLongPressDraggable<P>(
        buildData: dragData,
        delay: const Duration(milliseconds: 280),
        hapticFeedbackOnStart: false,
        onDragStartMetrics: (offset, width) {
          _dragStartOffsetX = offset.dx;
          _dragStartOffsetY = offset.dy;
          _dragFeedbackWidth = width;
        },
        onDragStarted: () => _startDrag(selection, id, isFolder: isFolder),
        onDragUpdate: _handleDragUpdate,
        onDragEnd: (_) => _finishDrag(),
        onDragCompleted: () {
          _dragAccepted = true;
          _finishDrag();
        },
        onDraggableCanceled: (_, _) => _finishDrag(),
        feedback: Builder(
          builder: (feedbackContext) {
            final fullWidth =
                _dragFeedbackWidth ??
                (MediaQuery.sizeOf(feedbackContext).width - 32);
            return _DragFeedbackAvatar(
              avatarState: _avatarState,
              count: count,
              fullWidth: fullWidth,
              anchorOffset: Offset(_dragStartOffsetX, _dragStartOffsetY),
              compactTitle: compactTitle,
              compactIcon: compactIcon,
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

  Widget _folderTile<P extends Object>({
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
    selection: _selectedFolderKeys,
    id: id,
    isFolder: true,
    dimmed: dimmed,
    compactTitle: name,
    compactIcon: Icons.folder_rounded,
    onOpen: onOpen,
    buildRow: (feedback, slotPlaceholder, charging, dangerBar, onTap) =>
        _LibraryFolderRow(
          title: name,
          docCount: docCount,
          latestUpdatedAt: latestUpdatedAt,
          titleHeroTag: feedback ? null : titleHeroTag,
          selected: !slotPlaceholder && _selectedFolderKeys.contains(id),
          selecting: !feedback && _showSelectionVisuals,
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

  Widget _documentTile<P extends Object>(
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
    final dimmed = _dragging && _activeDragDocumentIds.contains(document.id);
    final progress = _progress.watch(document.id);
    final sourceKey = 'doc:${document.id}';
    final inkMode = MoyueMotion.isInkModeOf(context);
    final draggableDoc = _draggableRow(
      dragData: dragData,
      selection: _selectedIds,
      id: document.id,
      isFolder: false,
      dimmed: dimmed,
      compactTitle: document.title,
      compactIcon: document.kind == DocumentKind.epub
          ? Icons.menu_book_rounded
          : Icons.description_outlined,
      onOpen: () => Navigator.of(context).push(
        _libraryReaderRoute(context, document, titleHeroTag: docHeroTag),
      ),
      buildRow: (feedback, slotPlaceholder, charging, dangerBar, onTap) =>
          _DocumentTile(
            document: document,
            progress: progress,
            deferCoverReveal: feedback ? null : _reorderTracker.animating,
            titleHeroTag: feedback ? null : docHeroTag,
            onTap: onTap,
            selected: !slotPlaceholder && _selectedIds.contains(document.id),
            selecting: !feedback && _showSelectionVisuals,
            elevated: feedback,
            slotPlaceholder: slotPlaceholder,
            pressing: charging,
            charging: charging,
            chargeBarLit: feedback || slotPlaceholder,
            chargeBarDanger: dangerBar,
          ),
    );
    final cellChild = horizontal
        ? _WideLibraryGridCell(inkMode: inkMode, child: draggableDoc)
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
          _setHoverReorderGap(
            sourceKey: sourceKey,
            partition: 'doc',
            gapIndex: gapIndex,
            anchorIndex: docIndex,
            valid: isValidReorderGap(details.data, gapIndex),
          );
        },
        onLeave: (_) => _clearHoverFrom(sourceKey),
        onAcceptWithDetails: (details) {
          final currentHover = _hoverState.value;
          final insertAfter =
              currentHover.partition == 'doc' &&
                  currentHover.insertGapIndex != null
              ? currentHover.insertGapIndex! > docIndex
              : _resolveInsertAfter(
                  rowContext,
                  details.offset,
                  horizontal: horizontal,
                );
          _clearHoverState();
          unawaited(reorder(details.data, insertAfter));
        },
        builder: (context, candidates, _) =>
            ValueListenableBuilder<_DragHoverState>(
              valueListenable: _hoverState,
              builder: (context, hover, child) {
                final shift = dimmed
                    ? 0.0
                    : hover.gapShiftFor(rowPartition: 'doc', index: docIndex);
                return _ReorderRowMotion(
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

  double get _dragBottomInset;
  double _dragStartOffsetX = 0;
  double _dragStartOffsetY = 0;
  double? _dragFeedbackWidth;
  String? _hoverSourceKey;
  final ScrollController _scrollController = ScrollController();
  late final _DragEdgeAutoScroller _edgeAutoScroller = _DragEdgeAutoScroller(
    _scrollController,
    this,
  );
  final ValueNotifier<_DragHoverState> _hoverState = ValueNotifier(
    _DragHoverState.empty,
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
    final currentAvatar = _avatarState.value;
    final nextAvatar = currentAvatar.copyWith(
      compact: nextCompact,
      tiltRad: nextTilt,
    );
    if (nextAvatar != currentAvatar) {
      _avatarState.value = nextAvatar;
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
      bottomThreshold: height - padding.bottom - _dragBottomInset,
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

  _FolderDropZone _resolveFolderDropZone(
    BuildContext rowContext,
    DragTargetDetails<Object> details, {
    required bool canReorder,
    bool canMoveInside = true,
    bool horizontal = false,
  }) {
    if (!canReorder) return _FolderDropZone.inside;
    final fraction = _rowPointerFraction(
      rowContext,
      details.offset,
      horizontal: horizontal,
    );
    if (!canMoveInside) {
      return fraction < 0.5 ? _FolderDropZone.before : _FolderDropZone.after;
    }
    final edgeBand = horizontal ? 0.26 : 0.28;
    if (fraction < edgeBand) return _FolderDropZone.before;
    if (fraction > 1.0 - edgeBand) return _FolderDropZone.after;
    return _FolderDropZone.inside;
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

  void _setHoverFolderDropInside(String sourceKey, String folderId) {
    _hoverSourceKey = sourceKey;
    final next = _DragHoverState(
      folderKey: folderId,
      folderZone: _FolderDropZone.inside,
    );
    if (_hoverState.value == next) return;
    _hoverState.value = next;
  }

  void _setHoverReorderGap({
    required String sourceKey,
    required String partition,
    required int gapIndex,
    required bool valid,
    int? anchorIndex,
  }) {
    _hoverSourceKey = sourceKey;
    if (!valid) {
      if (!_hoverState.value.isEmpty) {
        _hoverState.value = _DragHoverState.empty;
      }
      return;
    }
    final next = _DragHoverState(
      partition: partition,
      insertGapIndex: gapIndex,
      anchorIndex: anchorIndex,
    );
    if (_hoverState.value == next) return;
    _selectionClick();
    _hoverState.value = next;
  }

  void _clearHoverFrom(String sourceKey) {
    if (_hoverSourceKey != sourceKey) return;
    _hoverSourceKey = null;
    if (!_hoverState.value.isEmpty) {
      _hoverState.value = _DragHoverState.empty;
    }
  }

  void _clearHoverState() {
    _hoverSourceKey = null;
    if (_hoverState.value.isEmpty) return;
    _hoverState.value = _DragHoverState.empty;
  }

  int get _activeDragCount =>
      math.max(1, _activeDragDocumentIds.length + _activeDragFolderKeys.length);

  void _setDropZoneArmed({bool? delete, bool? move}) {
    final current = _avatarState.value;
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
    _avatarState.value = current.copyWith(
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
    _hoverState.value = _DragHoverState.empty;
    _avatarState.value = _DragAvatarState.initial;
  }

  @override
  void dispose() {
    _pressChargeTimer?.cancel();
    _chargingKeys.dispose();
    _avatarState.dispose();
    _edgeAutoScroller.dispose();
    _hoverState.dispose();
    _scrollController.dispose();
    super.dispose();
  }
}

/// VSync-locked edge auto-scroller driven by [Ticker] so 60/90/120Hz screens
/// scroll smoothly without timer-phase jitter during long drags.
class _DragEdgeAutoScroller {
  _DragEdgeAutoScroller(this.controller, TickerProvider vsync) {
    _ticker = vsync.createTicker(_onTick);
  }

  final ScrollController controller;
  late final Ticker _ticker;
  Duration? _lastElapsed;
  double _velocityPxPerSec = 0;

  void update({
    required double globalY,
    required double topThreshold,
    required double bottomThreshold,
  }) {
    const zoneExtent = 68.0;
    const maxVelocity = 720.0;
    if (globalY < topThreshold) {
      final ratio = ((topThreshold - globalY) / zoneExtent).clamp(0.25, 1.0);
      _velocityPxPerSec = -maxVelocity * ratio;
    } else if (globalY > bottomThreshold) {
      final ratio = ((globalY - bottomThreshold) / zoneExtent).clamp(0.25, 1.0);
      _velocityPxPerSec = maxVelocity * ratio;
    } else {
      stop();
      return;
    }
    if (!_ticker.isActive) {
      _lastElapsed = null;
      _ticker.start();
    }
  }

  void _onTick(Duration elapsed) {
    final previous = _lastElapsed;
    _lastElapsed = elapsed;
    if (previous == null || !controller.hasClients || _velocityPxPerSec == 0) {
      return;
    }
    final dt = ((elapsed - previous).inMicroseconds / 1000000.0).clamp(
      0.0,
      0.05,
    );
    if (dt <= 0) return;
    final position = controller.position;
    final next = (position.pixels + _velocityPxPerSec * dt).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((next - position.pixels).abs() >= 0.25) {
      controller.jumpTo(next);
    }
  }

  void stop() {
    if (_ticker.isActive) _ticker.stop();
    _lastElapsed = null;
    _velocityPxPerSec = 0;
  }

  void dispose() {
    _ticker.dispose();
  }
}

/// Pure GPU-composited micro-motion for rows reacting to an active drag:
/// - Neighbors around an insertion gap gently part (±3px via TransformLayer)
/// - Folder targeted for drop-inside softly swells to 1.015x (TransformLayer)
/// - Animated insertion hairline fades and extends cleanly without layout reflow
///
/// Allocates zero [AnimationController]s and zero compositor layers on idle
/// rows while keeping the widget tree shape strictly constant so an active
/// [LongPressDraggable] is never unmounted.
class _ReorderRowMotion extends StatefulWidget {
  const _ReorderRowMotion({
    required this.shift,
    required this.swell,
    required this.showLeadingLine,
    required this.showTrailingLine,
    required this.child,
    this.horizontal = false,
  });

  final double shift;
  final bool horizontal;
  final bool swell;
  final bool showLeadingLine;
  final bool showTrailingLine;
  final Widget child;

  @override
  State<_ReorderRowMotion> createState() => _ReorderRowMotionState();
}

class _ReorderRowMotionState extends State<_ReorderRowMotion>
    with SingleTickerProviderStateMixin {
  static const Duration _motionDuration = Duration(milliseconds: 120);

  AnimationController? _controller;
  double _fromShift = 0.0;
  double _toShift = 0.0;
  double _fromScale = 1.0;
  double _toScale = 1.0;
  bool _initialized = false;

  double _currentShift() {
    final controller = _controller;
    if (controller == null || !controller.isAnimating) return _toShift;
    final t = Curves.easeOutCubic.transform(controller.value);
    return _fromShift + (_toShift - _fromShift) * t;
  }

  double _currentScale() {
    final controller = _controller;
    if (controller == null || !controller.isAnimating) return _toScale;
    final t = Curves.easeOutCubic.transform(controller.value);
    return _fromScale + (_toScale - _fromScale) * t;
  }

  void _syncTargets({required bool animate}) {
    final motionDisabled =
        MoyueMotion.isInkModeOf(context) || moyueReduceMotionOf(context);
    final targetShift = motionDisabled ? 0.0 : widget.shift;
    final targetScale = (!motionDisabled && widget.swell) ? 1.02 : 1.0;
    if (targetShift == _toShift && targetScale == _toScale) return;

    if (!animate || motionDisabled) {
      _fromShift = _toShift = targetShift;
      _fromScale = _toScale = targetScale;
      _controller?.value = 1;
      return;
    }

    _fromShift = _currentShift();
    _fromScale = _currentScale();
    _toShift = targetShift;
    _toScale = targetScale;
    final controller = _controller ??= AnimationController(
      vsync: this,
      duration: _motionDuration,
    );
    controller.forward(from: 0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTargets(animate: _initialized);
    _initialized = true;
  }

  @override
  void didUpdateWidget(covariant _ReorderRowMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.shift != widget.shift ||
        oldWidget.swell != widget.swell ||
        oldWidget.horizontal != widget.horizontal) {
      _syncTargets(animate: true);
    }
  }

  ({Offset offset, double scale}) _resolveTransform() {
    final shift = _currentShift();
    final scale = _currentScale();
    if (shift == 0.0 && scale == 1.0) {
      return const (offset: Offset.zero, scale: 1.0);
    }
    return (
      offset: widget.horizontal ? Offset(shift, 0) : Offset(0, shift),
      scale: scale,
    );
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _ReorderInsertionOverlay(
      showLeading: widget.showLeadingLine,
      showTrailing: widget.showTrailingLine,
      horizontal: widget.horizontal,
      child: _ReorderCompositorTransform(
        listenable: _controller ?? kAlwaysCompleteAnimation,
        resolve: _resolveTransform,
        child: widget.child,
      ),
    );
  }
}

class _ReorderCompositorTransform extends SingleChildRenderObjectWidget {
  const _ReorderCompositorTransform({
    required this.listenable,
    required this.resolve,
    required super.child,
  });

  final Listenable listenable;
  final ({Offset offset, double scale}) Function() resolve;

  @override
  _RenderReorderCompositorTransform createRenderObject(BuildContext context) =>
      _RenderReorderCompositorTransform(listenable, resolve);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderReorderCompositorTransform renderObject,
  ) {
    renderObject
      ..listenable = listenable
      ..resolve = resolve;
  }
}

class _RenderReorderCompositorTransform extends RenderProxyBox {
  _RenderReorderCompositorTransform(this._listenable, this._resolve);

  final LayerHandle<TransformLayer> _transformLayer =
      LayerHandle<TransformLayer>();

  Listenable _listenable;
  set listenable(Listenable value) {
    if (identical(_listenable, value)) return;
    if (attached) {
      _listenable.removeListener(markNeedsPaint);
      value.addListener(markNeedsPaint);
    }
    _listenable = value;
    markNeedsPaint();
  }

  ({Offset offset, double scale}) Function() _resolve;
  set resolve(({Offset offset, double scale}) Function() value) {
    _resolve = value;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _listenable.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _listenable.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void dispose() {
    _transformLayer.layer = null;
    super.dispose();
  }

  Matrix4? _buildMatrix(({Offset offset, double scale}) state) {
    final dx = state.offset.dx;
    final dy = state.offset.dy;
    final scale = state.scale;
    if (dx == 0.0 && dy == 0.0 && scale == 1.0) return null;
    final matrix = Matrix4.identity();
    if (dx != 0.0 || dy != 0.0) {
      matrix.translateByDouble(dx, dy, 0.0, 1.0);
    }
    if (scale != 1.0) {
      final cx = size.width * 0.5;
      final cy = size.height * 0.5;
      matrix
        ..translateByDouble(cx, cy, 0.0, 1.0)
        ..scaleByDouble(scale, scale, 1.0, 1.0)
        ..translateByDouble(-cx, -cy, 0.0, 1.0);
    }
    return matrix;
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final matrix = _buildMatrix(_resolve());
    if (matrix == null) return super.hitTest(result, position: position);
    return result.addWithPaintTransform(
      transform: matrix,
      position: position,
      hitTest: (BoxHitTestResult result, Offset position) =>
          super.hitTest(result, position: position),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final matrix = _buildMatrix(_resolve());
    if (matrix != null) {
      transform.multiply(matrix);
    }
    super.applyPaintTransform(child, transform);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    final matrix = _buildMatrix(_resolve());
    if (matrix == null) {
      _transformLayer.layer = null;
      context.paintChild(child!, offset);
      return;
    }
    _transformLayer.layer = context.pushTransform(
      needsCompositing,
      offset,
      matrix,
      (context, offset) => context.paintChild(child!, offset),
      oldLayer: _transformLayer.layer,
    );
  }
}

class _ReorderInsertionOverlay extends StatelessWidget {
  const _ReorderInsertionOverlay({
    required this.showLeading,
    required this.showTrailing,
    required this.child,
    this.horizontal = false,
  });

  final bool showLeading;
  final bool showTrailing;
  final bool horizontal;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!showLeading && !showTrailing) {
      // Always keep the same Stack wrapper around child so toggling insertion
      // lines never reparents or unmounts stateful descendants.
      return Stack(clipBehavior: Clip.none, children: [child]);
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    final lineColor = inkMode ? colors.onSurface : colors.primary;

    Widget dot() => Container(
      width: 6.5,
      height: 6.5,
      decoration: BoxDecoration(color: lineColor, shape: BoxShape.circle),
    );

    Widget indicator({required bool leading}) {
      if (horizontal) {
        final bar = Column(
          key: ValueKey(
            leading ? 'reorder-insert-line-left' : 'reorder-insert-line-right',
          ),
          children: [
            if (!inkMode) dot(),
            Expanded(
              child: Container(
                width: 2.5,
                decoration: BoxDecoration(
                  color: lineColor,
                  borderRadius: BorderRadius.circular(1.5),
                ),
              ),
            ),
            if (!inkMode) dot(),
          ],
        );
        return Positioned(
          top: 8,
          bottom: 8,
          left: leading ? -8.5 : null,
          right: leading ? null : -8.5,
          child: IgnorePointer(
            child: inkMode || reduced
                ? bar
                : TweenAnimationBuilder<double>(
                    key: ValueKey(
                      leading ? 'anim-line-left' : 'anim-line-right',
                    ),
                    tween: Tween<double>(begin: 0.0, end: 1.0),
                    duration: const Duration(milliseconds: 120),
                    curve: Curves.easeOutCubic,
                    builder: (context, t, built) => Opacity(
                      opacity: t,
                      child: Transform.scale(
                        scaleY: 0.78 + 0.22 * t,
                        alignment: Alignment.center,
                        child: built,
                      ),
                    ),
                    child: bar,
                  ),
          ),
        );
      }
      final bar = Row(
        key: ValueKey(
          leading ? 'reorder-insert-line-top' : 'reorder-insert-line-bottom',
        ),
        children: [
          if (!inkMode) dot(),
          Expanded(
            child: Container(
              height: 2.5,
              decoration: BoxDecoration(
                color: lineColor,
                borderRadius: BorderRadius.circular(1.5),
              ),
            ),
          ),
          if (!inkMode) dot(),
        ],
      );
      return Positioned(
        left: 10,
        right: 10,
        top: leading ? -2 : null,
        bottom: leading ? null : -3,
        child: IgnorePointer(
          child: inkMode || reduced
              ? bar
              : TweenAnimationBuilder<double>(
                  key: ValueKey(leading ? 'anim-line-top' : 'anim-line-bottom'),
                  tween: Tween<double>(begin: 0.0, end: 1.0),
                  duration: const Duration(milliseconds: 120),
                  curve: Curves.easeOutCubic,
                  builder: (context, t, built) => Opacity(
                    opacity: t,
                    child: Transform.scale(
                      scaleX: 0.84 + 0.16 * t,
                      alignment: Alignment.center,
                      child: built,
                    ),
                  ),
                  child: bar,
                ),
        ),
      );
    }

    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        if (showLeading) indicator(leading: true),
        if (showTrailing) indicator(leading: false),
      ],
    );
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
    with TickerProviderStateMixin, _LibraryDrag<LibraryPage> {
  String _query = '';
  final GlobalKey _guideFirstRowKey = GlobalKey();
  final GlobalKey _guideSecondRowKey = GlobalKey();

  @override
  double get _dragBottomInset => 148;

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
  final MoyueListReorderTracker _reorderTracker = MoyueListReorderTracker();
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
    if (oldWidget.previewMode &&
        !widget.previewMode &&
        widget.documents.isEmpty &&
        widget.folders.isEmpty &&
        !MoyueMotion.isInkModeOf(context)) {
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
      unawaited(_progress.load(widget.documents));
    }
    _visibleQuery = null;
    _maybeStartInitialReveal();
  }

  void _onPreviewExitStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    _reorderTracker.resetForInitialReveal();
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
    final inkMode = MoyueMotion.isInkModeOf(context);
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
    final inkMode = MoyueMotion.isInkModeOf(context);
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
    final active = _dragging || _showSelectionVisuals;
    if (active == _reportedBottomOverlayActive) return;
    _reportedBottomOverlayActive = active;
    final callback = widget.onBottomOverlayActiveChanged;
    if (callback == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) callback(_reportedBottomOverlayActive);
    });
  }

  @override
  void _onSelectionOrDragChanged() {
    _syncBottomOverlayActive();
  }

  void _clearSelection() {
    if (!_selecting) return;
    setState(() {
      _selectedIds.clear();
      _selectedFolderKeys.clear();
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
        folders.every((f) => _selectedFolderKeys.contains(f.id)) &&
        docs.every((d) => _selectedIds.contains(d.id));
    setState(() {
      if (allSelected) {
        _selectedFolderKeys.clear();
        _selectedIds.clear();
      } else {
        for (final f in folders) {
          _selectedFolderKeys.add(f.id);
        }
        for (final d in docs) {
          _selectedIds.add(d.id);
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
    _progress.dispose();
    _reorderTracker.dispose();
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
    _reorderTracker.syncOrder(ids, kind: kind);
  }

  _LibraryMovePayload _dragSelection({
    ReadingDocument? document,
    LibraryFolder? folder,
  }) => _LibraryMovePayload(
    documents: [
      ..._currentDocuments.where((item) => _selectedIds.contains(item.id)),
      if (document != null && !_selectedIds.contains(document.id)) document,
    ],
    folders: [
      ..._currentFolders.where((item) => _selectedFolderKeys.contains(item.id)),
      if (folder != null && !_selectedFolderKeys.contains(folder.id)) folder,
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
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    final layout = MoyueLayoutMetrics.of(context);
    final shellMetrics = MoyueShellDockMetrics.maybeOf(context);
    final columns = layout.libraryColumns;
    final isGrid = columns > 1;
    final availableWidth = math.max(
      1.0,
      layout.width - (shellMetrics?.leftInset ?? 0.0),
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
          ? _selectedFolderKeys.contains(filteredFolders[i].id)
          : _selectedIds.contains(filtered[i - filteredFolders.length].id);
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
        separator = _dragging
            ? ValueListenableBuilder<_DragHoverState>(
                valueListenable: _hoverState,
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
            _dragging && _activeDragFolderKeys.contains(folder.id);
        final folderHeroTag = 'folder-title:root:${folder.id}';
        final sourceKey = 'folder:${folder.id}';
        bool canAcceptFolder(_LibraryMovePayload data) =>
            !data.folders.any((item) => item.id == folder.id) &&
            (data.documents.any(
                  (document) => document.folderId != folder.id,
                ) ||
                data.folders.isNotEmpty);
        final folderTile = Builder(
          builder: (rowContext) => DragTarget<_LibraryMovePayload>(
            onWillAcceptWithDetails: (details) =>
                canAcceptFolder(details.data),
            onMove: (details) {
              if (!canAcceptFolder(details.data)) return;
              final reorderable =
                  canReorder &&
                  details.data.documents.isEmpty &&
                  details.data.folders.isNotEmpty;
              final zone = _resolveFolderDropZone(
                rowContext,
                details,
                canReorder: reorderable,
                horizontal: isGrid,
              );
              if (zone == _FolderDropZone.inside) {
                _setHoverFolderDropInside(sourceKey, folder.id);
              } else {
                final gapIndex = zone == _FolderDropZone.after
                    ? index + 1
                    : index;
                final valid =
                    _wouldReorderGapChange<LibraryFolder, String>(
                      current: _currentFolders,
                      movingKeys: {
                        for (final item in details.data.folders) item.id,
                      },
                      keyOf: (item) => item.id,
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
              final currentHover = _hoverState.value;
              final reorderable =
                  canReorder &&
                  details.data.documents.isEmpty &&
                  details.data.folders.isNotEmpty;
              final _FolderDropZone zone;
              if (currentHover.folderKey == folder.id &&
                  currentHover.folderZone == _FolderDropZone.inside) {
                zone = _FolderDropZone.inside;
              } else if (reorderable &&
                  currentHover.partition == 'folder' &&
                  currentHover.insertGapIndex != null) {
                zone = currentHover.insertGapIndex! > index
                    ? _FolderDropZone.after
                    : _FolderDropZone.before;
              } else {
                zone = _resolveFolderDropZone(
                  rowContext,
                  details,
                  canReorder: reorderable,
                  horizontal: isGrid,
                );
              }
              _clearHoverState();
              if (zone == _FolderDropZone.before ||
                  zone == _FolderDropZone.after) {
                unawaited(
                  _reorderFolders(
                    details.data.folders,
                    folder,
                    insertAfter: zone == _FolderDropZone.after,
                  ),
                );
              } else {
                unawaited(_moveLibraryItems(details.data, folder));
              }
            },
            builder: (context, candidates, _) =>
                ValueListenableBuilder<_DragHoverState>(
                  valueListenable: _hoverState,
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
                                    _FolderDropZone.inside));
                    final shift = dimmed
                        ? 0.0
                        : hover.gapShiftFor(
                            rowPartition: 'folder',
                            index: index,
                          );
                    final folderWidget = _folderTile(
                      id: folder.id,
                      name: folder.name,
                      docCount: folder.documents.length,
                      latestUpdatedAt: _latestDocumentTime(folder.documents),
                      titleHeroTag: folderHeroTag,
                      dragData: () => _dragSelection(folder: folder),
                      dimmed: dimmed,
                      dropTarget: dropInside,
                      onOpen: () {
                        Navigator.of(context).push(
                          moyuePageRoute<void>(
                            context: context,
                            builder: (_) => _FolderPage(
                              folder: folder,
                              initialDestinations: _currentFolders,
                              titleHeroTag: folderHeroTag,
                            ),
                          ),
                        );
                      },
                    );
                    return _ReorderRowMotion(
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
                          ? _WideLibraryGridCell(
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
          tracker: _reorderTracker,
          opacityKey: const ValueKey('library-entrance-opacity'),
          exiting: exitRank != null,
          exitRank: exitRank ?? 0,
          child: wrapRowBody(index, folderTile),
        );
      }
      final docIndex = index - filteredFolders.length;
      final document = filtered[docIndex];
      final docTile = _documentTile<_LibraryMovePayload>(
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
            _wouldReorderGapChange<ReadingDocument, String>(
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
        tracker: _reorderTracker,
        opacityKey: const ValueKey('library-entrance-opacity'),
        exiting: docExitRank != null,
        exitRank: docExitRank ?? 0,
        child: wrapRowBody(index, docTile),
      );
    }

    // 标题随页面滚动正常收起；玻璃按钮固定在视口之外的浮层里
    // （与阅读页浮动头部一致），获得完全相同的 premium 按压效果。
    _syncBottomOverlayActive();
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final allVisibleSelected =
        totalEntries > 0 &&
        filteredFolders.every((f) => _selectedFolderKeys.contains(f.id)) &&
        filtered.every((d) => _selectedIds.contains(d.id));

    return Stack(
      children: [
        FloatingPageShell(
          searchHint: l10n.searchDocuments,
          onSearch: (value) => setState(() => _query = value),
          showSearch: !_showSelectionVisuals,
          actionsHorizontalInset: math.max(18.0, contentHorizontalInset),
          trailingActionCount: _showSelectionVisuals ? 2 : 0,
          trailing: _showSelectionVisuals
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _HeaderGlassTextPill(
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
        controller: _scrollController,
        slivers: [
          SliverToBoxAdapter(
            child: FloatingPageTitle(
              title: _showSelectionVisuals ? selectingTitle : l10n.libraryTitle,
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
              child: _LibraryLoadingPlaceholder(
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
                      key: const ValueKey('library-empty-opacity'),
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
        if (_showSelectionVisuals && !_dragging)
          Positioned(
            left: 16,
            right: 16,
            bottom: MediaQuery.paddingOf(context).bottom + 18,
            child: Center(
              child: _DragBarReveal(
                inkMode: inkMode,
                reduced: reduced,
                child: _SelectionGlassBar(
                  key: const ValueKey('library-selection-bottom-bar'),
                  inkMode: inkMode,
                  actions: [
                    if (_selectionCount == 1)
                      _SelectionBarAction(
                        key: const ValueKey('library-rename-selected'),
                        icon: Icons.drive_file_rename_outline,
                        label: zh ? '重命名' : 'Rename',
                        semanticLabel: zh ? '重命名所选项目' : 'Rename selected item',
                        onPressed: _renameSelected,
                      ),
                    _SelectionBarAction(
                      icon: Icons.drive_file_move_outline,
                      label: zh ? '移动' : 'Move',
                      semanticLabel: l10n.moveSelectedItems,
                      onPressed: _moveSelected,
                    ),
                    _SelectionBarAction(
                      icon: Icons.ios_share_rounded,
                      label: zh ? '分享' : 'Share',
                      semanticLabel: l10n.shareSelectedItems,
                      onPressed: _shareSelected,
                    ),
                    _SelectionBarAction(
                      icon: Icons.delete_rounded,
                      label: l10n.delete,
                      semanticLabel: l10n.deleteSelectedItems,
                      destructive: true,
                      onPressed: _deleteSelected,
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (_dragging)
          Positioned(
            left: 16,
            right: 16,
            bottom: MediaQuery.paddingOf(context).bottom + 18,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: _DragBarReveal(
                  inkMode: inkMode,
                  reduced: reduced,
                  child: ValueListenableBuilder<_DragAvatarState>(
                    valueListenable: _avatarState,
                    builder: (context, avatar, _) {
                      final zh =
                          Localizations.localeOf(context).languageCode == 'zh';
                      final dragCount = _activeDragCount;
                      final armedDeleteLabel = zh
                          ? (dragCount > 1 ? '松手删除 $dragCount 项' : '松手删除')
                          : (dragCount > 1
                                ? 'Drop to delete $dragCount'
                                : 'Drop to delete');
                      final armedMoveLabel = zh ? '松手选择目录' : 'Drop to move';
                      return Row(
                        children: [
                          Expanded(
                            flex: avatar.armedMove ? 13 : 10,
                            child: DragTarget<_LibraryMovePayload>(
                              key: const ValueKey('library-drag-choose-target'),
                              onWillAcceptWithDetails: (details) =>
                                  details.data.documents.isNotEmpty ||
                                  details.data.folders.isNotEmpty,
                              onMove: (_) => _setDropZoneArmed(
                                move: true,
                                delete: false,
                              ),
                              onLeave: (_) => _setDropZoneArmed(move: false),
                              onAcceptWithDetails: (details) {
                                _setDropZoneArmed(move: false, delete: false);
                                unawaited(
                                  _chooseLibraryDestination(details.data),
                                );
                              },
                              builder: (context, candidates, _) =>
                                  _MagneticDropZone(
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
                            child: DragTarget<_LibraryMovePayload>(
                              key: const ValueKey('library-drag-delete'),
                              onWillAcceptWithDetails: (details) =>
                                  details.data.documents.isNotEmpty ||
                                  details.data.folders.isNotEmpty,
                              onMove: (_) => _setDropZoneArmed(
                                delete: true,
                                move: false,
                              ),
                              onLeave: (_) => _setDropZoneArmed(delete: false),
                              onAcceptWithDetails: (details) {
                                _setDropZoneArmed(move: false, delete: false);
                                unawaited(_deleteDragPayload(details.data));
                              },
                              builder: (context, candidates, _) =>
                                  _MagneticDropZone(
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
                ),
              ),
            ),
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
      _selectedIds.clear();
      _selectedFolderKeys.clear();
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
      _selectedIds.clear();
      _selectedFolderKeys.clear();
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
    if (_selectionCount != 1) return;
    if (_selectedFolderKeys.length == 1) {
      final folderId = _selectedFolderKeys.first;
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
            _selectedFolderKeys.clear();
          });
        }
      } on Object catch (error, stack) {
        logMoyueFailure('Rename folder', error, stack);
        if (mounted) {
          await _showNotice(
            context,
            context.l10n.renameFolderTitle,
            documentFailureMessage(context, error),
          );
        }
      }
      return;
    }

    if (_selectedIds.length == 1) {
      final docId = _selectedIds.first;
      final doc = _currentDocuments.where((d) => d.id == docId).firstOrNull;
      if (doc == null) return;
      final renamed = await renameReadingDocument(context, doc, fromLibrary: true);
      if (mounted && renamed != null) setState(_selectedIds.clear);
    }
  }

  Future<void> _chooseLibraryDestination(_LibraryMovePayload payload) async {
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
        .where((document) => _selectedIds.contains(document.id))
        .toList(growable: false);
    final selectedFolders = widget.folders
        .where((folder) => _selectedFolderKeys.contains(folder.id))
        .toList(growable: false);
    await _shareSelectedItems(selectedDocuments, selectedFolders);
  }

  Future<void> _moveLibraryItems(
    _LibraryMovePayload payload,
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
          _selectedIds.clear();
          _selectedFolderKeys.clear();
        });
        final movedCount = payload.documents.length + payload.folders.length;
        final targetLabel = targetParentPath.isNotEmpty
            ? targetParentPath.split('/').last
            : target.name;
        showMoyueSnackBar(
          context,
          _moveSuccessMessage(
            context,
            count: movedCount,
            destinationLabel: targetLabel,
          ),
        );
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
    final payload = _LibraryMovePayload(
      documents: widget.documents
          .where((document) => _selectedIds.contains(document.id))
          .toList(growable: false),
      folders: widget.folders
          .where((folder) => _selectedFolderKeys.contains(folder.id))
          .toList(growable: false),
    );
    await _deleteDragPayload(payload);
  }

  Future<void> _deleteDragPayload(_LibraryMovePayload payload) async {
    if (_deleting) return;
    _finishDrag();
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
          _selectedIds.removeAll(deleteDocIds);
          _selectedFolderKeys.removeAll(deleteFolderIds);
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
        _selectedIds.removeAll(deleteDocIds);
        _selectedFolderKeys.removeAll(deleteFolderIds);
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
        _showDeleteFailureNotice(context, total: total, failed: failed);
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
    Navigator.of(context).restorablePush<ReadingDocument?>(documentEditorRoute);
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
      await Navigator.of(context).push(documentReaderRoute(context, document));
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

  Future<void> _importDocument() => _pickAndImport(context, _importToastOwner);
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

/// Quiet paper card frame used for 2-3 column Library & Folder grids on wide
/// screens while keeping the exact inner selectable row geometry.
class _WideLibraryGridCell extends StatelessWidget {
  const _WideLibraryGridCell({required this.inkMode, required this.child});

  final bool inkMode;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: inkMode ? colors.surface : colors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(inkMode ? 4 : 16),
        border: Border.all(
          color: inkMode
              ? colors.outline
              : colors.outlineVariant.withValues(alpha: 0.55),
          width: inkMode ? 1.0 : 0.8,
        ),
      ),
      child: Center(child: child),
    );
  }
}

/// Unified list row frame shared by root folders and subfolders.
/// Keeps a bare folder icon while locking row height to match [_DocumentTile].
class _LibraryFolderRow extends StatelessWidget {
  const _LibraryFolderRow({
    required this.docCount,
    required this.title,
    required this.latestUpdatedAt,
    required this.selected,
    required this.onTap,
    this.selecting = false,
    this.dropTarget = false,
    this.elevated = false,
    this.slotPlaceholder = false,
    this.pressing = false,
    this.charging = false,
    this.chargeBarLit = false,
    this.chargeBarDanger = false,
    this.titleHeroTag,
  });

  final int docCount;
  final String title;
  final DateTime? latestUpdatedAt;
  final bool selected;
  final bool selecting;
  final bool dropTarget;
  final bool elevated;
  final bool slotPlaceholder;
  final bool pressing;
  final bool charging;
  final bool chargeBarLit;
  final bool chargeBarDanger;
  final Object? titleHeroTag;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final showMark = selecting || selected;
    final emphasized = dropTarget || selected;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final subtitle = [
      context.l10n.documentCount(docCount),
      if (latestUpdatedAt != null) _formatDocumentTime(context, latestUpdatedAt!),
    ].join('  ');
    return PaperSelectableRow(
      selected: selected,
      dropTarget: dropTarget,
      elevated: elevated,
      slotPlaceholder: slotPlaceholder,
      pressing: pressing,
      charging: charging,
      chargeBarLit: chargeBarLit,
      chargeBarDanger: chargeBarDanger,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Icon(
              emphasized ? Icons.folder_rounded : Icons.folder_outlined,
              size: 22,
              color: dropTarget
                  ? colors.primary
                  : emphasized
                  ? colors.onSurface
                  : colors.onSurfaceVariant,
            ),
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
                    child: elevated || showMark
                        ? Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium,
                          )
                        : ScrollingTitle(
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
            if (dropTarget) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  zh ? '移入' : 'Move in',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ] else ...[
              if (!showMark) ...[
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: colors.onSurfaceVariant.withValues(alpha: 0.65),
                ),
              ],
              PaperSelectionMarkSlot(visible: showMark, selected: selected),
            ],
          ],
        ),
      ),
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
    final inkMode = MoyueMotion.isInkModeOf(context);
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
    final inkMode = MoyueMotion.isInkModeOf(context);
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
            ? ValueListenableBuilder<_DragHoverState>(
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
        bool canAcceptSubDir(_FolderMovePayload data) {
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
              builder: (rowContext) => DragTarget<_FolderMovePayload>(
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
                if (zone == _FolderDropZone.inside) {
                  _setHoverFolderDropInside(sourceKey, childPath);
                } else {
                  final gapIndex = zone == _FolderDropZone.after
                      ? index + 1
                      : index;
                  final movingNames = {
                    for (final path in details.data.directories)
                      path.split('/').last,
                  };
                  final valid = _wouldReorderGapChange<String, String>(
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
                final _FolderDropZone zone;
                if (currentHover.folderKey == childPath &&
                    currentHover.folderZone == _FolderDropZone.inside) {
                  zone = _FolderDropZone.inside;
                } else if (canReorder &&
                    currentHover.partition == 'folder' &&
                    currentHover.insertGapIndex != null) {
                  zone = currentHover.insertGapIndex! > index
                      ? _FolderDropZone.after
                      : _FolderDropZone.before;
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
                if (zone == _FolderDropZone.before ||
                    zone == _FolderDropZone.after) {
                  unawaited(
                    _reorderSubfolders(
                      children.dirs,
                      details.data.directories,
                      name,
                      insertAfter: zone == _FolderDropZone.after,
                    ),
                  );
                } else if (details.data.canMoveTo(subDirDestination)) {
                  unawaited(_moveItems(details.data, subDirDestination));
                }
              },
              builder: (context, candidates, _) =>
                  ValueListenableBuilder<_DragHoverState>(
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
                                      _FolderDropZone.inside));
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
                      return _ReorderRowMotion(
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
                            ? _WideLibraryGridCell(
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
          _documentTile<_FolderMovePayload>(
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
                _wouldReorderGapChange<ReadingDocument, String>(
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
                child: _DragBarReveal(
                  inkMode: inkMode,
                  reduced: reduced,
                  child: Builder(
                    builder: (context) {
                      final zh =
                          Localizations.localeOf(context).languageCode == 'zh';
                      final selectedDocs = _folder.documents
                          .where((doc) => _selectedIds.contains(doc.id))
                          .toList(growable: false);
                      final selectedDirs = _selectedFolderKeys.toList(
                        growable: false,
                      );
                      final selectionPayload = _FolderMovePayload(
                        sourceRoot: _folder,
                        documents: selectedDocs,
                        directories: selectedDirs,
                      );
                      return _SelectionGlassBar(
                        key: const ValueKey('folder-selection-bottom-bar'),
                        inkMode: inkMode,
                        actions: [
                          if (_selectionCount == 1)
                            _SelectionBarAction(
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
                          _SelectionBarAction(
                            icon: Icons.drive_file_move_outline,
                            label: zh ? '移动' : 'Move',
                            semanticLabel: l10n.moveSelectedItems,
                            onPressed: () =>
                                unawaited(_chooseMoveDestination(selectionPayload)),
                          ),
                          _SelectionBarAction(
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
                          _SelectionBarAction(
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
                  child: _DragBarReveal(
                    inkMode: inkMode,
                    reduced: reduced,
                    child: ValueListenableBuilder<_DragAvatarState>(
                      valueListenable: _avatarState,
                      builder: (context, avatar, _) {
                        final zh =
                            Localizations.localeOf(context).languageCode ==
                            'zh';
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
                              child: _DragGlassPill(
                                inkMode: inkMode,
                                height: 56,
                                children: [
                                  DragTarget<_FolderMovePayload>(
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
                                        _DragPillSegment(
                                          icon: Icons.home_outlined,
                                          label: parentDestination == null
                                              ? l10n.readingHome
                                              : l10n.dragHomeShort,
                                          active: candidates.isNotEmpty,
                                        ),
                                  ),
                                  if (parentDestination != null)
                                    DragTarget<_FolderMovePayload>(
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
                                          _DragPillSegment(
                                            icon: Icons
                                                .drive_folder_upload_outlined,
                                            label: l10n.dragParentShort,
                                            active: candidates.isNotEmpty,
                                          ),
                                    ),
                                  DragTarget<_FolderMovePayload>(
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
                                        _DragPillSegment(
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
                              child: DragTarget<_FolderMovePayload>(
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
                                    _MagneticDropZone(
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
    final selection = _FolderMovePayload(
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
    final zh = Localizations.localeOf(context).languageCode == 'zh';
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

  Future<void> _chooseMoveDestination(_FolderMovePayload selection) async {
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
        _moveSuccessMessage(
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
        unawaited(_progress.load(_children.docs));
      }
      return;
    }
    _indexReloading = true;
    try {
      final folders = await MoyueStorageService.instance.loadFolders();
      final matches = folders.where((folder) => folder.id == _folder.id);
      if (mounted && generation == _reloadGeneration && matches.isNotEmpty) {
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
    final payload = _FolderMovePayload(
      sourceRoot: _folder,
      documents: _folder.documents
          .where((document) => _selectedIds.contains(document.id))
          .toList(growable: false),
      directories: _selectedFolderKeys.toList(growable: false),
    );
    await _deleteDragPayload(payload);
  }

  Future<void> _deleteDragPayload(_FolderMovePayload payload) async {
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
        _showDeleteFailureNotice(context, total: total, failed: failed);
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
        final inkMode = MoyueMotion.isInkModeOf(context);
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
        await _showNotice(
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
    Navigator.of(context).restorablePush<ReadingDocument?>(
      documentEditorRoute,
      arguments: markdownEditorArguments(
        null,
        targetFolder: _folder,
        targetLogicalDirectory: _subPath,
      ),
    );
  }

  Future<void> _importDocument() => _pickAndImport(
    context,
    _importToastOwner,
    folder: _folder,
    logicalDirectory: _subPath,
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

String _documentSubtitleLabel(BuildContext context, ReadingDocument document) {
  final zh = Localizations.localeOf(context).languageCode == 'zh';
  if (document.kind == DocumentKind.epub) {
    final parts = <String>[];
    final author = document.bookAuthor?.trim();
    if (author != null && author.isNotEmpty) {
      parts.add(author);
    }
    final chapters = document.bookChapterCount ?? 0;
    if (parts.isEmpty && chapters > 0) {
      parts.add(zh ? '共 $chapters 章' : '$chapters chapters');
    }
    if (parts.isNotEmpty) return parts.join('  ');
    return _documentActivityLabel(context, document);
  }
  if (document.kind == DocumentKind.txt) {
    final chars = document.bookTotalChars ?? 0;
    if (chars > 0) {
      return formatBookWordCount(chars, chinese: zh);
    }
  }
  return _documentActivityLabel(context, document);
}

class _DocumentTile extends StatelessWidget {
  const _DocumentTile({
    required this.document,
    required this.onTap,
    required this.selected,
    this.selecting = false,
    required this.progress,
    this.deferCoverReveal,
    this.elevated = false,
    this.slotPlaceholder = false,
    this.pressing = false,
    this.charging = false,
    this.chargeBarLit = false,
    this.chargeBarDanger = false,
    this.titleHeroTag,
  });
  final ReadingDocument document;
  final VoidCallback onTap;
  final bool selected;
  final bool selecting;
  final ValueNotifier<ReadingProgress?> progress;
  final ValueListenable<bool>? deferCoverReveal;
  final bool elevated;
  final bool slotPlaceholder;
  final bool pressing;
  final bool charging;
  final bool chargeBarLit;
  final bool chargeBarDanger;
  final Object? titleHeroTag;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    final formatTag = switch (document.kind) {
      DocumentKind.markdown => 'MD',
      DocumentKind.html => 'HTML',
      DocumentKind.epub => 'EPUB',
      DocumentKind.txt => 'TXT',
    };
    final isEpub = document.kind == DocumentKind.epub;
    final metaStyle = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final showMark = selecting || selected;

    return PaperSelectableRow(
      selected: selected,
      elevated: elevated,
      slotPlaceholder: slotPlaceholder,
      pressing: pressing,
      charging: charging,
      chargeBarLit: chargeBarLit,
      chargeBarDanger: chargeBarDanger,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: isEpub ? 58 : 48),
        child: Row(
          children: [
            if (isEpub) ...[
              EpubCoverThumbnail(
                title: document.title,
                coverBlobPath: document.bookCoverBlobPath,
                width: 42,
                height: 58,
                deferReveal: deferCoverReveal,
              ),
              const SizedBox(width: 12),
            ],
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
                          child: elevated || showMark
                              ? Text(
                                  document.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium,
                                )
                              : ScrollingTitle(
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
                          _documentSubtitleLabel(context, document),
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
            PaperSelectionMarkSlot(visible: showMark, selected: selected),
          ],
        ),
      ),
    );
  }
}

/// Renders subtle stacked paper layers and a crisp count badge when dragging
/// multiple selected items together.
class _DragFeedbackStack extends StatelessWidget {
  const _DragFeedbackStack({
    required this.count,
    required this.child,
    this.danger = false,
    this.borderRadius,
  });

  final int count;
  final bool danger;
  final BorderRadius? borderRadius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (count <= 1) return child;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final layers = math.min(count - 1, 2);
    final layerRadius = borderRadius ?? BorderRadius.circular(inkMode ? 4 : 12);
    final barColor = danger && !inkMode
        ? colors.error
        : inkMode
        ? colors.onSurface
        : colors.primary;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (var i = layers; i >= 1; i--)
          Positioned.fill(
            child: Transform.translate(
              offset: Offset(i * 4.5, i * 5.5),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: inkMode
                      ? colors.surface
                      : colors.surfaceContainerHigh.withValues(
                          alpha: i == 1 ? 0.92 : 0.78,
                        ),
                  borderRadius: layerRadius,
                  border: Border.all(
                    color: inkMode
                        ? colors.onSurface.withValues(alpha: 0.5)
                        : colors.outlineVariant.withValues(alpha: 0.65),
                    width: 0.8,
                  ),
                ),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 2),
                    child: Container(
                      height: 2,
                      decoration: BoxDecoration(
                        color: barColor.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        child,
        Positioned(
          top: -8,
          right: -6,
          child: AnimatedContainer(
            key: const ValueKey('drag-selection-count-badge'),
            duration: inkMode
                ? Duration.zero
                : const Duration(milliseconds: 160),
            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: danger && !inkMode
                  ? colors.error
                  : inkMode
                  ? colors.onSurface
                  : colors.primary,
              borderRadius: BorderRadius.circular(13),
              boxShadow: inkMode
                  ? null
                  : [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.16),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
            ),
            alignment: Alignment.center,
            child: Text(
              '$count',
              style: theme.textTheme.labelMedium?.copyWith(
                color: danger && !inkMode
                    ? colors.onError
                    : inkMode
                    ? colors.surface
                    : colors.onPrimary,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Flutter reads [data] when it creates the drag avatar. Snapshot the current
/// selection then so building or scrolling a row needs no selection scan.
class _DeferredLongPressDraggable<T extends Object>
    extends LongPressDraggable<T> {
  _DeferredLongPressDraggable({
    required this.buildData,
    required super.child,
    required super.feedback,
    this.onDragStartMetrics,
    super.delay = const Duration(milliseconds: 280),
    super.childWhenDragging,
    super.hapticFeedbackOnStart,
    super.onDragStarted,
    super.onDragUpdate,
    super.onDragEnd,
    super.onDragCompleted,
    super.onDraggableCanceled,
    super.maxSimultaneousDrags = 1,
  }) : super(
         dragAnchorStrategy: (draggable, context, position) {
           final raw = childDragAnchorStrategy(draggable, context, position);
           final box = context.findRenderObject();
           final width = box is RenderBox && box.hasSize
               ? box.size.width
               : null;
           // Compensate for PaperSelectableRow's 3px vertical outer padding so
           // the elevated feedback card spawns at the exact visual Y of the row.
           final aligned = Offset(raw.dx, math.max(0.0, raw.dy - 3.0));
           onDragStartMetrics?.call(aligned, width);
           return aligned;
         },
       );

  final T Function() buildData;
  final void Function(Offset offset, double? width)? onDragStartMetrics;

  @override
  T get data => buildData();
}

/// Lifts a dragged card smoothly to `1.02x` with gentle horizontal velocity
/// micro-tilt, morphs into a compact paper slip pill when approaching the
/// bottom Drop Dock so drop targets stay unobstructed, and caches the card in
/// a [RepaintBoundary] for fluid fingertip tracking.
class _DragFeedbackAvatar extends StatelessWidget {
  const _DragFeedbackAvatar({
    required this.avatarState,
    required this.count,
    required this.fullWidth,
    required this.anchorOffset,
    required this.compactTitle,
    required this.compactIcon,
    required this.buildFullCard,
  });

  final ValueListenable<_DragAvatarState> avatarState;
  final int count;
  final double fullWidth;
  final Offset anchorOffset;
  final String compactTitle;
  final IconData compactIcon;
  final Widget Function(bool dangerBar) buildFullCard;

  static const double _compactWidth = 204.0;

  @override
  Widget build(BuildContext context) {
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    return ValueListenableBuilder<_DragAvatarState>(
      valueListenable: avatarState,
      builder: (context, state, _) {
        final compact = !inkMode && state.compact;
        final targetScale = inkMode || reduced
            ? 1.0
            : state.armedDelete
            ? 0.88
            : state.armedMove
            ? 0.92
            : compact
            ? 0.96
            : 1.02;
        final compactDx = compact
            ? (anchorOffset.dx - _compactWidth * 0.5)
                  .clamp(0.0, math.max(0.0, fullWidth - _compactWidth))
                  .toDouble()
            : 0.0;
        final compactDy = compact
            ? (anchorOffset.dy - 36.0).clamp(-20.0, 48.0).toDouble()
            : 0.0;

        final cardBody = compact
            ? _CompactDragSlip(
                title: compactTitle,
                icon: compactIcon,
                count: count,
                danger: state.armedDelete,
              )
            : SizedBox(
                width: fullWidth,
                child: buildFullCard(state.armedDelete),
              );

        final stacked = RepaintBoundary(
          key: const ValueKey('drag-feedback-repaint-boundary'),
          child: _DragFeedbackStack(
            count: count,
            danger: state.armedDelete,
            borderRadius: compact ? BorderRadius.circular(24) : null,
            child: cardBody,
          ),
        );

        if (inkMode || reduced) {
          return stacked;
        }

        return TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 1.0, end: targetScale),
          duration: MoyueMotion.duration(
            context,
            const Duration(milliseconds: 170),
          ),
          curve: Curves.easeOutCubic,
          builder: (context, scale, child) => AnimatedContainer(
            duration: MoyueMotion.duration(
              context,
              const Duration(milliseconds: 180),
            ),
            curve: Curves.easeOutCubic,
            transform: Matrix4.identity()
              ..translateByDouble(compactDx, compactDy, 0.0, 1.0),
            child: Transform.rotate(
              angle: state.tiltRad,
              child: Transform.scale(scale: scale, child: child),
            ),
          ),
          child: stacked,
        );
      },
    );
  }
}

class _CompactDragSlip extends StatelessWidget {
  const _CompactDragSlip({
    required this.title,
    required this.icon,
    required this.count,
    required this.danger,
  });

  final String title;
  final IconData icon;
  final int count;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final accent = danger ? colors.error : colors.primary;

    return Material(
      key: const ValueKey('drag-compact-slip'),
      color: dark ? colors.surfaceContainerHigh : colors.surfaceContainerLowest,
      elevation: 8,
      shadowColor: danger
          ? colors.error.withValues(alpha: 0.26)
          : Colors.black.withValues(alpha: 0.18),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(
          color: danger
              ? colors.error
              : colors.onSurface.withValues(alpha: dark ? 0.20 : 0.15),
          width: danger ? 1.25 : 0.9,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: _DragFeedbackAvatar._compactWidth,
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(11, 9, 14, 11),
              child: Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(icon, size: 16, color: accent),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (count > 1)
                          Text(
                            zh ? '共 $count 项已打包' : '$count items bundled',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 11,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 2,
              child: Container(
                height: 2.5,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DragBarReveal extends StatelessWidget {
  const _DragBarReveal({
    required this.inkMode,
    required this.reduced,
    required this.child,
  });

  final bool inkMode;
  final bool reduced;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (inkMode) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: reduced
          ? MoyueMotion.reducedFade
          : MoyueMotion.duration(context, const Duration(milliseconds: 220)),
      curve: MoyueMotion.continuityCurve,
      builder: (context, t, builtChild) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        alwaysIncludeSemantics: true,
        child: reduced
            ? builtChild
            : Transform.translate(
                offset: Offset(0, (1.0 - t) * 14.0),
                child: builtChild,
              ),
      ),
      child: child,
    );
  }
}

class _HeaderGlassTextPill extends StatelessWidget {
  const _HeaderGlassTextPill({
    required this.label,
    required this.inkMode,
    required this.onPressed,
    super.key,
  });

  final String label;
  final bool inkMode;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final radius = BorderRadius.circular(inkMode ? 6 : 21);
    final content = InkWell(
      onTap: onPressed,
      borderRadius: radius,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Center(
          child: Text(
            label,
            maxLines: 1,
            style: theme.textTheme.labelLarge?.copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: colors.onSurface,
            ),
          ),
        ),
      ),
    );

    if (inkMode) {
      return Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: colors.onSurface, width: 1.1),
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(height: 40, child: content),
      );
    }

    return SizedBox(
      height: 42,
      child: prism.LiquidGlass(
        style: moyuePrismRegularStyle(context),
        borderRadius: radius,
        steadyFrost: true,
        child: Material(
          color: Colors.transparent,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: content,
        ),
      ),
    );
  }
}

class _SelectionBarAction {
  const _SelectionBarAction({
    this.key,
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.onPressed,
    this.destructive = false,
  });

  final Key? key;
  final IconData icon;
  final String label;
  final String semanticLabel;
  final VoidCallback onPressed;
  final bool destructive;
}

/// Thumb-reachable bottom Liquid Glass action bar shown in multi-select mode,
/// anchored in the exact same bottom slot as the Dock and Magnetic Drop Dock.
class _SelectionGlassBar extends StatelessWidget {
  const _SelectionGlassBar({
    required this.inkMode,
    required this.actions,
    super.key,
  });

  final bool inkMode;
  final List<_SelectionBarAction> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final height = inkMode ? 54.0 : 58.0;
    final radius = BorderRadius.circular(inkMode ? 6 : height * 0.5);

    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final action in actions)
            Semantics(
              key: action.key,
              button: true,
              label: action.semanticLabel,
              excludeSemantics: true,
              child: Tooltip(
                message: action.semanticLabel,
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(inkMode ? 4 : 22),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: action.onPressed,
                    borderRadius: BorderRadius.circular(inkMode ? 4 : 22),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            action.icon,
                            size: 18,
                            color: action.destructive && !inkMode
                                ? colors.error
                                : colors.onSurface,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            action.label,
                            maxLines: 1,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: action.destructive && !inkMode
                                  ? colors.error
                                  : colors.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    if (inkMode) {
      return Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: colors.onSurface, width: 1.2),
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(height: height, child: row),
      );
    }

    final ancestorHold = MoyueGlassMotionHold.of(context);
    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, constraints) => prism.LiquidGlass(
          style: moyuePrismRegularStyle(context),
          borderRadius: radius,
          hold: MoyueGlassMotionHold.resolveRect(
            size: Size(
              constraints.hasBoundedWidth ? constraints.maxWidth : 280,
              height,
            ),
            localMargin: const EdgeInsets.symmetric(vertical: 16),
            ancestorMargin: ancestorHold,
          ),
          steadyFrost: true,
          child: ClipRRect(borderRadius: radius, child: row),
        ),
      ),
    );
  }
}

class _MagneticDropZone extends StatelessWidget {
  const _MagneticDropZone({
    required this.inkMode,
    required this.icon,
    required this.label,
    required this.active,
    this.proximity = false,
    this.destructive = false,
    this.height = 58,
  });

  final bool inkMode;
  final IconData icon;
  final String label;
  final bool active;
  final bool proximity;
  final bool destructive;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reduced = moyueReduceMotionOf(context);
    final radiusValue = inkMode ? 6.0 : height * 0.5;
    final radius = BorderRadius.circular(radiusValue);
    final duration = inkMode || reduced
        ? Duration.zero
        : moyueMotionDuration(context, const Duration(milliseconds: 170));

    final Color foreground;
    final Color fillOverlay;
    final Color borderColor;
    if (inkMode) {
      foreground = active ? colors.surface : colors.onSurface;
      fillOverlay = active ? colors.onSurface : colors.surface;
      borderColor = colors.onSurface;
    } else if (destructive) {
      foreground = active ? colors.onError : colors.error;
      fillOverlay = active ? colors.error : Colors.transparent;
      borderColor = active
          ? colors.error
          : colors.error.withValues(alpha: proximity ? 0.42 : 0.24);
    } else {
      foreground = active ? colors.primary : colors.onSurface;
      fillOverlay = active
          ? colors.primary.withValues(alpha: 0.16)
          : Colors.transparent;
      borderColor = active ? colors.primary : Colors.transparent;
    }

    final inner = AnimatedContainer(
      duration: duration,
      curve: Curves.easeOutCubic,
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: fillOverlay,
        borderRadius: radius,
        border: Border.all(
          color: borderColor,
          width: inkMode ? 1.2 : (active || destructive ? 1.1 : 0.0),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          AnimatedRotation(
            turns: destructive && !inkMode && !reduced
                ? (active ? -0.045 : (proximity ? -0.02 : 0.0))
                : 0.0,
            duration: duration,
            curve: Curves.easeOutCubic,
            child: Icon(icon, size: 19, color: foreground),
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge?.copyWith(
                fontSize: 13.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                color: foreground,
              ),
            ),
          ),
        ],
      ),
    );

    final Widget capsule;
    if (inkMode) {
      capsule = inner;
    } else {
      final ancestorHold = MoyueGlassMotionHold.of(context);
      capsule = SizedBox(
        height: height,
        child: LayoutBuilder(
          builder: (context, constraints) => prism.LiquidGlass(
            style: moyuePrismRegularStyle(context),
            borderRadius: radius,
            hold: MoyueGlassMotionHold.resolveRect(
              size: Size(
                constraints.hasBoundedWidth ? constraints.maxWidth : 180,
                height,
              ),
              localMargin: const EdgeInsets.symmetric(vertical: 16),
              ancestorMargin: ancestorHold,
            ),
            steadyFrost: true,
            child: ClipRRect(borderRadius: radius, child: inner),
          ),
        ),
      );
    }

    final targetScale = inkMode || reduced
        ? 1.0
        : active
        ? 1.045
        : proximity
        ? 1.02
        : 1.0;

    return AnimatedScale(
      scale: targetScale,
      duration: duration,
      curve: Curves.easeOutCubic,
      child: capsule,
    );
  }
}

class _DragGlassPill extends StatelessWidget {
  const _DragGlassPill({
    required this.inkMode,
    required this.children,
    this.height = 46,
  });

  final bool inkMode;
  final List<Widget> children;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dividerColor = inkMode
        ? colors.onSurface.withValues(alpha: 0.35)
        : colors.outlineVariant.withValues(alpha: 0.65);

    final rowChildren = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        rowChildren.add(
          Center(child: Container(width: 0.6, height: 18, color: dividerColor)),
        );
      }
      rowChildren.add(children[i]);
    }
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rowChildren,
    );

    if (inkMode) {
      return Container(
        height: height,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: colors.onSurface, width: 1.0),
        ),
        child: content,
      );
    }

    final radius = BorderRadius.circular(height * 0.5);
    final ancestorHold = MoyueGlassMotionHold.of(context);
    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, constraints) => prism.LiquidGlass(
          style: moyuePrismRegularStyle(context),
          borderRadius: radius,
          hold: MoyueGlassMotionHold.resolveRect(
            size: Size(
              constraints.hasBoundedWidth ? constraints.maxWidth : 240,
              height,
            ),
            localMargin: const EdgeInsets.symmetric(vertical: 16),
            ancestorMargin: ancestorHold,
          ),
          steadyFrost: true,
          child: ClipRRect(borderRadius: radius, child: content),
        ),
      ),
    );
  }
}

class _DragPillSegment extends StatelessWidget {
  const _DragPillSegment({
    required this.icon,
    required this.label,
    required this.active,
  });

  final IconData icon;
  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final foreground = active && !inkMode ? colors.primary : colors.onSurface;
    final iconColor = active
        ? (inkMode ? colors.onSurface : colors.primary)
        : colors.onSurfaceVariant;
    final activeBg = inkMode
        ? colors.onSurface.withValues(alpha: 0.14)
        : colors.primary.withValues(alpha: 0.14);
    return AnimatedContainer(
      duration: inkMode
          ? Duration.zero
          : moyueMotionDuration(context, const Duration(milliseconds: 120)),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      color: active ? activeBg : Colors.transparent,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 17, color: iconColor),
          const SizedBox(width: 6),
          Text(
            label,
            maxLines: 1,
            style: theme.textTheme.labelLarge?.copyWith(
              fontSize: 13.5,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              color: foreground,
            ),
          ),
        ],
      ),
    );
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

  bool isBlockedSubtree(LibraryFolder root, String logicalPath) {
    if (root.id != sourceRoot.id) return false;
    for (final directory in directories) {
      if (logicalPath == directory || logicalPath.startsWith('$directory/')) {
        return true;
      }
    }
    return false;
  }

  bool canMoveTo(MoveDestination target) {
    if (target.isLibrary) {
      return documents.isNotEmpty || directories.isNotEmpty;
    }
    final targetFolder = target.folder!;
    if (targetFolder.id != sourceRoot.id) {
      return documents.isNotEmpty || directories.isNotEmpty;
    }
    if (isBlockedSubtree(targetFolder, target.logicalPath)) return false;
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

  bool isBlockedSubtree(LibraryFolder root, String logicalPath) =>
      folders.any((folder) => folder.id == root.id);

  bool canMoveTo(MoveDestination target) {
    if (target.isLibrary) return false;
    final targetFolder = target.folder!;
    if (isBlockedSubtree(targetFolder, target.logicalPath)) return false;
    return documents.isNotEmpty || folders.isNotEmpty;
  }
}

void _showDeleteFailureNotice(
  BuildContext context, {
  required int total,
  required int failed,
}) {
  if (!context.mounted || failed <= 0) return;
  final completed = total - failed;
  showMoyueSnackBar(
    context,
    completed <= 0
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

class _LibraryLoadingPlaceholder extends StatelessWidget {
  const _LibraryLoadingPlaceholder({this.horizontalInset = 28.0});

  final double horizontalInset;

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
        padding: EdgeInsets.fromLTRB(
          horizontalInset,
          4,
          horizontalInset,
          12,
        ),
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
