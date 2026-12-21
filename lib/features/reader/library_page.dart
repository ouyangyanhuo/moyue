import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/files/document_import_policy.dart';
import 'package:moyue_application/core/files/sample_document.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/widgets/moyue_alert_dialog.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/widgets/moyue_animated_list_item.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/features/book/book_cover_thumbnail.dart';
import 'package:moyue_application/features/book/book_reader_page.dart';
import 'package:moyue_application/features/editor/editor_page.dart';
import 'package:moyue_application/features/reader/move_destination_sheet.dart';
import 'package:moyue_application/features/reader/reader_detail_page.dart';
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
        final task = isPackage ? PackageImportTask() : null;
        VoidCallback? hideProgress;
        try {
          if (task != null) {
            hideProgress = showPackageImportProgress(
              Overlay.of(context, rootOverlay: true),
              task,
              batch: isBatch ? l10n.importingFilesProgress(i + 1, total) : null,
            );
          } else if (isBatch || extension == 'epub') {
            showingProgress = true;
            showMoyueSnackBar(
              context,
              isBatch
                  ? l10n.importingFilesProgress(i + 1, total)
                  : l10n.importingBook,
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
    unawaited(
      Navigator.of(context).push<void>(
        singleImported.kind.usesBookReader
            ? bookReaderRoute(context, singleImported)
            : readerDetailRoute(context, singleImported),
      ),
    );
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

@immutable
class _DragHoverState {
  const _DragHoverState({
    this.folderKey,
    this.folderZone,
    this.docId,
    this.docAfter = false,
    this.partition,
    this.insertGapIndex,
  });

  static const empty = _DragHoverState();

  final String? folderKey;
  final _FolderDropZone? folderZone;
  final String? docId;
  final bool docAfter;

  /// `'folder'` or `'doc'` when hovering a reorder gap, `null` otherwise.
  final String? partition;

  /// Partition index immediately AFTER the active insertion gap (`0..len`).
  /// Neighbor at `insertGapIndex - 1` nudges up (-4px);
  /// neighbor at `insertGapIndex` nudges down (+4px).
  final int? insertGapIndex;

  bool get isEmpty => folderKey == null && docId == null;

  double gapShiftFor({required String rowPartition, required int index}) {
    if (partition != rowPartition || insertGapIndex == null) return 0;
    if (index == insertGapIndex! - 1) return -4.0;
    if (index == insertGapIndex) return 4.0;
    return 0;
  }

  @override
  bool operator ==(Object other) =>
      other is _DragHoverState &&
      other.folderKey == folderKey &&
      other.folderZone == folderZone &&
      other.docId == docId &&
      other.docAfter == docAfter &&
      other.partition == partition &&
      other.insertGapIndex == insertGapIndex;

  @override
  int get hashCode => Object.hash(
    folderKey,
    folderZone,
    docId,
    docAfter,
    partition,
    insertGapIndex,
  );
}

// Both lists use the same drag coordinates, hover state and edge scrolling.
mixin _LibraryDrag<T extends StatefulWidget> on State<T>, TickerProvider {
  double get _dragBottomInset;
  double _dragStartOffsetY = 0;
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
    final media = MediaQuery.of(context);
    _edgeAutoScroller.update(
      globalY: details.globalPosition.dy,
      topThreshold: media.padding.top + 88,
      bottomThreshold:
          media.size.height - media.padding.bottom - _dragBottomInset,
    );
  }

  double _rowPointerFraction(BuildContext rowContext, double feedbackTopGlobalY) {
    final renderObject = rowContext.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return 0.5;
    final height = renderObject.size.height;
    if (height <= 0) return 0.5;
    final pointerY = feedbackTopGlobalY + _dragStartOffsetY;
    final localY = renderObject.globalToLocal(Offset(0, pointerY)).dy;
    return (localY / height).clamp(0.0, 1.0);
  }

  _FolderDropZone _resolveFolderDropZone(
    BuildContext rowContext,
    DragTargetDetails<Object> details, {
    required bool canReorder,
    bool canMoveInside = true,
  }) {
    if (!canReorder) return _FolderDropZone.inside;
    final fraction = _rowPointerFraction(rowContext, details.offset.dy);
    if (!canMoveInside) {
      return fraction < 0.5 ? _FolderDropZone.before : _FolderDropZone.after;
    }
    if (fraction < 0.28) return _FolderDropZone.before;
    if (fraction > 0.72) return _FolderDropZone.after;
    return _FolderDropZone.inside;
  }

  bool _resolveInsertAfter(BuildContext rowContext, double fallbackGlobalY) =>
      _rowPointerFraction(rowContext, fallbackGlobalY) >= 0.5;

  void _setHoverFolder(String folderId, _FolderDropZone zone, int folderIndex) {
    final next = _DragHoverState(
      folderKey: folderId,
      folderZone: zone,
      partition: zone == _FolderDropZone.inside ? null : 'folder',
      insertGapIndex: zone == _FolderDropZone.inside
          ? null
          : zone == _FolderDropZone.after
          ? folderIndex + 1
          : folderIndex,
    );
    if (_hoverState.value == next) return;
    if (zone != _FolderDropZone.inside) {
      _selectionClick();
    }
    _hoverState.value = next;
  }

  void _clearHoverFolder(String folderId) {
    if (_hoverState.value.folderKey != folderId) return;
    _hoverState.value = _DragHoverState.empty;
  }

  void _setHoverDoc(String docId, bool insertAfter, int docIndex) {
    final next = _DragHoverState(
      docId: docId,
      docAfter: insertAfter,
      partition: 'doc',
      insertGapIndex: insertAfter ? docIndex + 1 : docIndex,
    );
    if (_hoverState.value == next) return;
    _selectionClick();
    _hoverState.value = next;
  }

  void _clearHoverDoc(String docId) {
    if (_hoverState.value.docId != docId) return;
    _hoverState.value = _DragHoverState.empty;
  }

  void _clearHoverState() {
    if (_hoverState.value.isEmpty) return;
    _hoverState.value = _DragHoverState.empty;
  }


  void _endDrag() {
    _edgeAutoScroller.stop();
    _dragStartOffsetY = 0;
    _hoverState.value = _DragHoverState.empty;
  }

  @override
  void dispose() {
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
/// - Neighbors around an insertion gap gently part (±4px via Transform.translate)
/// - Folder targeted for drop-inside softly swells to 1.015x (Transform.scale)
/// - Animated insertion hairline fades and extends cleanly without layout reflow
class _ReorderRowMotion extends StatelessWidget {
  const _ReorderRowMotion({
    required this.shiftY,
    required this.swell,
    required this.showTopLine,
    required this.showBottomLine,
    required this.child,
  });

  final double shiftY;
  final bool swell;
  final bool showTopLine;
  final bool showBottomLine;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    final motionDisabled = inkMode || reduced;
    final targetScale = (!motionDisabled && swell) ? 1.015 : 1.0;
    final targetShift = motionDisabled ? 0.0 : shiftY;
    final duration = motionDisabled
        ? Duration.zero
        : const Duration(milliseconds: 120);

    // Keep widget tree shape strictly constant (TweenAnimationBuilder ->
    // Transform.translate -> TweenAnimationBuilder -> Transform.scale -> child)
    // so hovering/animating never unmounts an active LongPressDraggable.
    final movedChild = TweenAnimationBuilder<double>(
      tween: Tween<double>(end: targetShift),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (context, dy, inner) =>
          Transform.translate(offset: Offset(0, dy), child: inner),
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: targetScale),
        duration: duration,
        curve: Curves.easeOutCubic,
        builder: (context, scale, inner) =>
            Transform.scale(scale: scale, child: inner),
        child: child,
      ),
    );

    return _ReorderInsertionOverlay(
      showTop: showTopLine,
      showBottom: showBottomLine,
      child: movedChild,
    );
  }
}

class _ReorderInsertionOverlay extends StatelessWidget {
  const _ReorderInsertionOverlay({
    required this.showTop,
    required this.showBottom,
    required this.child,
  });

  final bool showTop;
  final bool showBottom;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!showTop && !showBottom) {
      // Always keep the same Stack wrapper around child so toggling insertion
      // lines never reparents or unmounts stateful descendants.
      return Stack(clipBehavior: Clip.none, children: [child]);
    }
    final colors = Theme.of(context).colorScheme;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    final lineColor = inkMode ? colors.onSurface : colors.primary;

    Widget indicator({required bool top}) {
      final line = Row(
        key: ValueKey(
          top ? 'reorder-insert-line-top' : 'reorder-insert-line-bottom',
        ),
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: lineColor,
              shape: BoxShape.circle,
            ),
          ),
          Expanded(
            child: Container(
              height: 2,
              decoration: BoxDecoration(
                color: lineColor,
                borderRadius: BorderRadius.circular(1),
              ),
            ),
          ),
        ],
      );
      return Positioned(
        left: 6,
        right: 6,
        top: top ? 0 : null,
        bottom: top ? null : 0,
        child: IgnorePointer(
          child: inkMode || reduced
              ? line
              : TweenAnimationBuilder<double>(
                  key: ValueKey(top ? 'anim-line-top' : 'anim-line-bottom'),
                  tween: Tween<double>(begin: 0.0, end: 1.0),
                  duration: const Duration(milliseconds: 110),
                  curve: Curves.easeOutCubic,
                  builder: (context, t, built) => Opacity(
                    opacity: t,
                    child: Transform.scale(
                      scaleX: 0.90 + 0.10 * t,
                      alignment: Alignment.centerLeft,
                      child: built,
                    ),
                  ),
                  child: line,
                ),
        ),
      );
    }

    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        if (showTop) indicator(top: true),
        if (showBottom) indicator(top: false),
      ],
    );
  }
}

class _DocumentListProgress {
  _DocumentListProgress() {
    _service.updates.addListener(_onProgressSaved);
  }

  final _service = ReadingProgressService.instance;
  final _values = <String, ReadingProgress>{};
  final _rows = <String, ValueNotifier<ReadingProgress?>>{};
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
    for (final id in _rows.keys.where((id) => !ids.contains(id)).toList()) {
      _rows.remove(id)?.dispose();
    }
    final requested = ids.difference(_loaded);
    final values = await _service.readMany(requested);
    if (_generation != generation) return;
    _loaded.addAll(requested);
    for (final id in requested) {
      if (!updatedWhileLoading.contains(id)) _set(id, values[id]);
    }
    _updatedWhileLoading = null;
  }

  void _onProgressSaved() {
    final change = _service.updates.value;
    if (change == null || !_ids.contains(change.id)) return;
    _loaded.add(change.id);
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
    this.previewMode = false,
    this.onRetry,
    super.key,
  });
  final List<ReadingDocument> documents;
  final List<LibraryFolder> folders;
  final bool loading;
  final bool loadFailed;
  final bool previewMode;
  final VoidCallback? onRetry;

  @override
  State<LibraryPage> createState() => LibraryPageState();
}

class LibraryPageState extends State<LibraryPage>
    with TickerProviderStateMixin, _LibraryDrag<LibraryPage> {
  String _query = '';
  final Set<String> _selectedIds = {};
  final Set<String> _selectedFolderIds = {};
  final Set<String> _activeDragDocumentIds = {};
  final Set<String> _activeDragFolderIds = {};
  final _progress = _DocumentListProgress();
  final GlobalKey _guideFirstRowKey = GlobalKey();
  final GlobalKey _guideSecondRowKey = GlobalKey();

  @override
  double get _dragBottomInset => 148;

  bool _creatingSample = false;
  bool _deleting = false;
  bool _dragging = false;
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
  bool _entranceSettled = false;

  bool get _selecting =>
      _selectedIds.isNotEmpty || _selectedFolderIds.isNotEmpty;
  int get _selectionCount => _selectedIds.length + _selectedFolderIds.length;
  bool get _entranceActive =>
      !widget.loading && !widget.loadFailed && !_entranceSettled;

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
    setState(() {
      _retiringPreviewFolders = null;
      _retiringPreviewDocuments = null;
      _visibleQuery = null;
      _entranceSettled = false;
    });
    _initialReveal.duration = moyueReduceMotionOf(context)
        ? MoyueMotion.reducedFade
        : const Duration(milliseconds: 300);
    _initialReveal.forward(from: 0);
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
      _entranceSettled = true;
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
    if (status == AnimationStatus.completed && mounted && !_dragging) {
      setState(() => _entranceSettled = true);
    }
  }

  final Object _importToastOwner = Object();

  @override
  void dispose() {
    dismissMoyueOverlayMessage(owner: _importToastOwner);
    _progress.dispose();
    _initialReveal.removeStatusListener(_onInitialRevealStatus);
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
      ..._currentDocuments.where((item) => _selectedIds.contains(item.id)),
      if (document != null && !_selectedIds.contains(document.id)) document,
    ],
    folders: [
      ..._currentFolders.where((item) => _selectedFolderIds.contains(item.id)),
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
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);

    // 标题随页面滚动正常收起；玻璃按钮固定在视口之外的浮层里
    // （与阅读页浮动头部一致），获得完全相同的 premium 按压效果。
    return Stack(
      children: [
        FloatingPageShell(
          searchHint: l10n.searchDocuments,
          onSearch: (value) => setState(() => _query = value),
          showSearch: !_selecting,
          trailing: _selecting
              ? Builder(
                  builder: (context) => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_selectionCount == 1) ...[
                        MoyueGlassIconButton(
                          key: const ValueKey('library-rename-selected'),
                          icon: const Icon(Icons.drive_file_rename_outline),
                          onPressed: _renameSelected,
                          semanticLabel:
                              Localizations.localeOf(context).languageCode ==
                                  'zh'
                              ? '重命名所选项目'
                              : 'Rename selected item',
                          size: 44,
                          useOwnLayer: true,
                          settings: moyueGlassSettings(context),
                        ),
                        const SizedBox(width: 8),
                      ],
                      MoyueGlassIconButton(
                        icon: const Icon(Icons.drive_file_move_outline),
                        onPressed: _moveSelected,
                        semanticLabel: l10n.moveSelectedItems,
                        size: 44,
                        useOwnLayer: true,
                        settings: moyueGlassSettings(context),
                      ),
                      const SizedBox(width: 8),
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
        controller: _scrollController,
        slivers: [
          SliverToBoxAdapter(
            child: FloatingPageTitle(
              title: _selecting ? selectingTitle : l10n.libraryTitle,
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
                  onCreate: createMarkdown,
                  onImport: _importDocument,
                ),
              ),
            )
          else
            SliverFadeTransition(
              opacity: _retiringPreviewDocuments != null
                  ? _previewExitOpacity
                  : const AlwaysStoppedAnimation<double>(1.0),
              sliver: SliverPadding(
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
                  final canReorder = query.isEmpty;
                  if (index < filteredFolders.length) {
                    final folder = filteredFolders[index];
                    final selected = _selectedFolderIds.contains(folder.id);
                    final dimmed =
                        _dragging && _activeDragFolderIds.contains(folder.id);
                    final feedbackCount = selected
                        ? _selectionCount
                        : (_selecting ? _selectionCount + 1 : 1);
                    final folderHeroTag = 'folder-title:root:${folder.id}';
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
                          final zone = _resolveFolderDropZone(
                            rowContext,
                            details,
                            canReorder:
                                canReorder &&
                                details.data.documents.isEmpty &&
                                details.data.folders.isNotEmpty,
                          );
                          _setHoverFolder(folder.id, zone, index);
                        },
                        onLeave: (_) => _clearHoverFolder(folder.id),
                        onAcceptWithDetails: (details) {
                          final currentHover = _hoverState.value;
                          final zone =
                              (currentHover.folderKey == folder.id
                                  ? currentHover.folderZone
                                  : null) ??
                              _resolveFolderDropZone(
                                rowContext,
                                details,
                                canReorder:
                                    canReorder &&
                                    details.data.documents.isEmpty &&
                                    details.data.folders.isNotEmpty,
                              );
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
                                final hoveringThis =
                                    candidates.isNotEmpty &&
                                    hover.folderKey == folder.id;
                                final zone =
                                    hoveringThis ? hover.folderZone : null;
                                final dropInside =
                                    candidates.isNotEmpty &&
                                    (zone == null ||
                                        zone == _FolderDropZone.inside);
                                final shiftY = dimmed
                                    ? 0.0
                                    : hover.gapShiftFor(
                                        rowPartition: 'folder',
                                        index: index,
                                      );
                                return _ReorderRowMotion(
                                  shiftY: shiftY,
                                  swell: dropInside,
                                  showTopLine: zone == _FolderDropZone.before,
                                  showBottomLine: zone == _FolderDropZone.after,
                                  child: _DraggableFolderTile(
                                    folder: folder,
                                    titleHeroTag: folderHeroTag,
                                    dragData: () =>
                                        _dragSelection(folder: folder),
                                    selected: selected,
                                    selecting: _selecting,
                                    dimmed: dimmed,
                                    feedbackCount: feedbackCount,
                                    dropTarget: dropInside,
                                    onDragStarted: () =>
                                        _selectFolderForDrag(folder),
                                    onDragStartOffset: (offset) =>
                                        _dragStartOffsetY = offset.dy,
                                    onDragUpdate: _handleDragUpdate,
                                    onDragEnd: _finishDrag,
                                    onTap: () {
                                      if (_selecting) {
                                        _toggleFolderSelection(folder);
                                      } else {
                                        Navigator.of(context).push(
                                          moyuePageRoute<void>(
                                            context: context,
                                            builder: (_) => _FolderPage(
                                              folder: folder,
                                              initialDestinations:
                                                  _currentFolders,
                                              titleHeroTag: folderHeroTag,
                                            ),
                                          ),
                                        );
                                      }
                                    },
                                  ),
                                );
                              },
                            ),
                      ),
                    );
                    final row = MoyueAnimatedListItem(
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
                    if (index == 0) {
                      return KeyedSubtree(key: _guideFirstRowKey, child: row);
                    }
                    if (index == 1) {
                      return KeyedSubtree(key: _guideSecondRowKey, child: row);
                    }
                    return row;
                  }
                  final docIndex = index - filteredFolders.length;
                  final document = filtered[docIndex];
                  final selected = _selectedIds.contains(document.id);
                  final dimmed =
                      _dragging && _activeDragDocumentIds.contains(document.id);
                  final feedbackCount = selected
                      ? _selectionCount
                      : (_selecting ? _selectionCount + 1 : 1);
                  final docHeroTag = 'doc-title:root:${document.id}';
                  final draggableDoc = _DraggableDocumentTile(
                    document: document,
                    titleHeroTag: docHeroTag,
                    progress: _progress.watch(document.id),
                    dragData: () => _dragSelection(document: document),
                    selected: selected,
                    selecting: _selecting,
                    dimmed: dimmed,
                    feedbackCount: feedbackCount,
                    onDragStarted: () => _selectForDrag(document),
                    onDragStartOffset: (offset) =>
                        _dragStartOffsetY = offset.dy,
                    onDragUpdate: _handleDragUpdate,
                    onDragEnd: _finishDrag,
                    onTap: () {
                      if (_selecting) {
                        _toggleSelection(document);
                      } else {
                        Navigator.of(context).push(
                          document.kind.usesBookReader
                              ? bookReaderRoute(
                                  context,
                                  document,
                                  titleHeroTag: docHeroTag,
                                )
                              : readerDetailRoute(
                                  context,
                                  document,
                                  titleHeroTag: docHeroTag,
                                ),
                        );
                      }
                    },
                  );
                  bool canAcceptDoc(_LibraryMovePayload data) =>
                      canReorder &&
                      data.folders.isEmpty &&
                      data.documents.isNotEmpty &&
                      !data.documents.any((item) => item.id == document.id);
                  final docTile = Builder(
                    builder: (rowContext) => DragTarget<_LibraryMovePayload>(
                      onWillAcceptWithDetails: (details) =>
                          canAcceptDoc(details.data),
                      onMove: (details) {
                        if (!canAcceptDoc(details.data)) return;
                        final insertAfter = _resolveInsertAfter(
                          rowContext,
                          details.offset.dy,
                        );
                        _setHoverDoc(document.id, insertAfter, docIndex);
                      },
                      onLeave: (_) => _clearHoverDoc(document.id),
                      onAcceptWithDetails: (details) {
                        final currentHover = _hoverState.value;
                        final insertAfter = currentHover.docId == document.id
                            ? currentHover.docAfter
                            : _resolveInsertAfter(
                                rowContext,
                                details.offset.dy,
                              );
                        _clearHoverState();
                        unawaited(
                          _reorderDocuments(
                            details.data.documents,
                            document,
                            insertAfter: insertAfter,
                          ),
                        );
                      },
                      builder: (context, candidates, _) =>
                          ValueListenableBuilder<_DragHoverState>(
                            valueListenable: _hoverState,
                            builder: (context, hover, child) {
                              final hoveringThis =
                                  candidates.isNotEmpty &&
                                  hover.docId == document.id;
                              final shiftY = dimmed
                                  ? 0.0
                                  : hover.gapShiftFor(
                                      rowPartition: 'doc',
                                      index: docIndex,
                                    );
                              return _ReorderRowMotion(
                                shiftY: shiftY,
                                swell: false,
                                showTopLine: hoveringThis && !hover.docAfter,
                                showBottomLine: hoveringThis && hover.docAfter,
                                child: child!,
                              );
                            },
                            child: draggableDoc,
                          ),
                    ),
                  );
                  final row = MoyueAnimatedListItem(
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
                  if (index == 0) {
                    return KeyedSubtree(key: _guideFirstRowKey, child: row);
                  }
                  if (index == 1) {
                    return KeyedSubtree(key: _guideSecondRowKey, child: row);
                  }
                  return row;
                },
              ),
              ),
            ),
        ],
      ),
        ),
        if (_dragging)
          Positioned(
            left: 16,
            right: 16,
            bottom: MediaQuery.paddingOf(context).bottom + 88,
            child: Center(
              child: _DragBarReveal(
                inkMode: inkMode,
                reduced: reduced,
                child: _DragGlassPill(
                  inkMode: inkMode,
                  children: [
                    DragTarget<_LibraryMovePayload>(
                      key: const ValueKey('library-drag-choose-target'),
                      onWillAcceptWithDetails: (details) =>
                          details.data.documents.isNotEmpty ||
                          details.data.folders.isNotEmpty,
                      onAcceptWithDetails: (details) =>
                          unawaited(_chooseLibraryDestination(details.data)),
                      builder: (context, candidates, _) => _DragPillSegment(
                        icon: Icons.folder_open_outlined,
                        label: l10n.moveTo,
                        active: candidates.isNotEmpty,
                      ),
                    ),
                    DragTarget<_LibraryMovePayload>(
                      key: const ValueKey('library-drag-delete'),
                      onWillAcceptWithDetails: (details) =>
                          details.data.documents.isNotEmpty ||
                          details.data.folders.isNotEmpty,
                      onAcceptWithDetails: (details) =>
                          unawaited(_deleteDragPayload(details.data)),
                      builder: (context, candidates, _) => _DragPillSegment(
                        icon: Icons.delete_outline_rounded,
                        label: l10n.delete,
                        active: candidates.isNotEmpty,
                        destructive: true,
                      ),
                    ),
                  ],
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

  void _selectForDrag(ReadingDocument document) {
    setState(() {
      _selectedIds.add(document.id);
      _activeDragDocumentIds
        ..clear()
        ..addAll(_selectedIds);
      _activeDragFolderIds
        ..clear()
        ..addAll(_selectedFolderIds);
      _dragging = true;
    });
  }

  void _toggleSelection(ReadingDocument document) {
    if (_dragging) _finishDrag();
    setState(() {
      if (!_selectedIds.add(document.id)) _selectedIds.remove(document.id);
    });
  }

  void _toggleFolderSelection(LibraryFolder folder) {
    if (_dragging) _finishDrag();
    setState(() {
      if (!_selectedFolderIds.add(folder.id)) {
        _selectedFolderIds.remove(folder.id);
      }
    });
  }

  void _selectFolderForDrag(LibraryFolder folder) {
    setState(() {
      _selectedFolderIds.add(folder.id);
      _activeDragDocumentIds
        ..clear()
        ..addAll(_selectedIds);
      _activeDragFolderIds
        ..clear()
        ..addAll(_selectedFolderIds);
      _dragging = true;
    });
  }

  void _finishDrag() {
    _endDrag();
    if (!mounted) return;
    final shouldSettleEntrance =
        !_entranceSettled &&
        _initialReveal.status == AnimationStatus.completed;
    if (!_dragging &&
        _activeDragDocumentIds.isEmpty &&
        _activeDragFolderIds.isEmpty &&
        !shouldSettleEntrance) {
      return;
    }
    setState(() {
      _dragging = false;
      _activeDragDocumentIds.clear();
      _activeDragFolderIds.clear();
      if (shouldSettleEntrance) _entranceSettled = true;
    });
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
      _selectedFolderIds.clear();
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
      _selectedFolderIds.clear();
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
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    if (_selectedFolderIds.length == 1) {
      final folderId = _selectedFolderIds.first;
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
            _selectedFolderIds.clear();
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
      final nextName = await showRenameDocumentDialog(
        context,
        title: zh ? '重命名文件' : 'Rename file',
        saveLabel: context.l10n.save,
        cancelLabel: context.l10n.cancel,
        initialValue: doc.title,
        hintText: zh ? '文件名称' : 'File name',
      );
      if (nextName == null || nextName == doc.title || !mounted) return;
      try {
        await MoyueStorageService.instance.renameDocument(doc, nextName);
        if (mounted) {
          setState(() {
            _selectedIds.clear();
          });
        }
      } on Object catch (error, stack) {
        logMoyueFailure('Rename document', error, stack);
        if (mounted) {
          await _showNotice(
            context,
            zh ? '重命名文件' : 'Rename file',
            documentFailureMessage(context, error),
          );
        }
      }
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
        .where((folder) => _selectedFolderIds.contains(folder.id))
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
    final payload = _LibraryMovePayload(
      documents: widget.documents
          .where((document) => _selectedIds.contains(document.id))
          .toList(growable: false),
      folders: widget.folders
          .where((folder) => _selectedFolderIds.contains(folder.id))
          .toList(growable: false),
    );
    await _deleteDragPayload(payload);
  }

  Future<void> _deleteDragPayload(_LibraryMovePayload payload) async {
    if (_deleting) return;
    _finishDrag();
    final storage = MoyueStorageService.instance;
    final actions = <({Future<void> Function() delete, VoidCallback deselect})>[
      for (final document in payload.documents)
        (
          delete: () => storage.deleteDocument(document),
          deselect: () => _selectedIds.remove(document.id),
        ),
      for (final folder in payload.folders)
        (
          delete: () => storage.deleteFolder(folder),
          deselect: () => _selectedFolderIds.remove(folder.id),
        ),
    ];
    if (actions.isEmpty) return;
    _deleting = true;
    try {
      final confirmed = await showMoyueDialog<bool>(
        context: context,
        builder: (context) => moyueAlertDialog(
          title: Text(context.l10n.deleteItemsQuestion(actions.length)),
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
      await _deleteLibraryItems(context, actions);
    } finally {
      _deleting = false;
      if (mounted) setState(() {});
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
    ].join('  ');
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
    this.dimmed = false,
    this.feedbackCount = 1,
    required this.dropTarget,
    required this.onTap,
    required this.onDragStarted,
    this.onDragStartOffset,
    this.onDragUpdate,
    this.onDragEnd,
    this.titleHeroTag,
  });

  final LibraryFolder folder;
  final _LibraryMovePayload Function() dragData;
  final bool selected;
  final bool selecting;
  final bool dimmed;
  final int feedbackCount;
  final bool dropTarget;
  final VoidCallback onTap;
  final VoidCallback onDragStarted;
  final ValueChanged<Offset>? onDragStartOffset;
  final ValueChanged<DragUpdateDetails>? onDragUpdate;
  final VoidCallback? onDragEnd;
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
      onDragStartOffset: onDragStartOffset,
      hapticFeedbackOnStart: true,
      onDragStarted: onDragStarted,
      onDragUpdate: onDragUpdate,
      onDragEnd: (_) => onDragEnd?.call(),
      onDragCompleted: onDragEnd,
      onDraggableCanceled: (_, _) => onDragEnd?.call(),
      feedback: _DragFeedbackScale(
        child: _DragFeedbackStack(
          count: feedbackCount,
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
      ),
      childWhenDragging: Opacity(opacity: 0.35, child: tile),
      child: Opacity(opacity: dimmed ? 0.35 : 1.0, child: tile),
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
    with SingleTickerProviderStateMixin, _LibraryDrag<_FolderPage> {
  late LibraryFolder _folder;
  late String _subPath = widget.subPath;
  final _progress = _DocumentListProgress();
  final GlobalKey _guideFirstRowKey = GlobalKey();
  final GlobalKey _guideSecondRowKey = GlobalKey();

  @override
  double get _dragBottomInset => 96;

  int _reloadGeneration = 0;
  bool _indexReloading = false;
  bool _deleting = false;
  final Set<String> _selectedIds = {};
  final Set<String> _selectedDirectories = {};
  final Set<String> _activeDragDocumentIds = {};
  final Set<String> _activeDragDirectories = {};
  bool _dragging = false;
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
    final itemCount = children.dirs.length + children.docs.length;
    final currentName = _subPath.isEmpty
        ? _folder.name
        : _subPath.split('/').last;
    final listContent = itemCount == 0
        ? Padding(
            padding: EdgeInsets.only(top: topInset),
            child: Center(child: Text(l10n.emptyDirectory)),
          )
        : ListView.separated(
            controller: _scrollController,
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
                  final childPath = _subPath.isEmpty ? name : '$_subPath/$name';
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
                final childPath = _subPath.isEmpty ? name : '$_subPath/$name';
                final selected = _selectedDirectories.contains(childPath);
                final dimmed =
                    _dragging && _activeDragDirectories.contains(childPath);
                final feedbackCount = selected
                    ? _selectionCount
                    : (_selecting ? _selectionCount + 1 : 1);
                final subDirHeroTag = 'folder-title:${_folder.id}:$childPath';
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
                return MoyueAnimatedListItem(
                  key: ValueKey('sub-dir-row-$childPath'),
                  itemId: 'dir:$name',
                  tracker: _reorderTracker,
                  child: Builder(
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
                          canMoveInside: details.data.canMoveTo(
                            subDirDestination,
                          ),
                        );
                        _setHoverFolder(childPath, zone, index);
                      },
                      onLeave: (_) => _clearHoverFolder(childPath),
                      onAcceptWithDetails: (details) {
                        final canReorder =
                            details.data.documents.isEmpty &&
                            details.data.directories.isNotEmpty;
                        final currentHover = _hoverState.value;
                        final zone =
                            (currentHover.folderKey == childPath
                                ? currentHover.folderZone
                                : null) ??
                            _resolveFolderDropZone(
                              rowContext,
                              details,
                              canReorder: canReorder,
                              canMoveInside: details.data.canMoveTo(
                                subDirDestination,
                              ),
                            );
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
                              final hoveringThis =
                                  candidates.isNotEmpty &&
                                  hover.folderKey == childPath;
                              final zone =
                                  hoveringThis ? hover.folderZone : null;
                              final dropInside =
                                  candidates.isNotEmpty &&
                                  (zone == null ||
                                      zone == _FolderDropZone.inside);
                              final shiftY = dimmed
                                  ? 0.0
                                  : hover.gapShiftFor(
                                      rowPartition: 'folder',
                                      index: index,
                                    );
                              return _ReorderRowMotion(
                                shiftY: shiftY,
                                swell: dropInside,
                                showTopLine: zone == _FolderDropZone.before,
                                showBottomLine: zone == _FolderDropZone.after,
                                child: _DraggableSubDirTile(
                                  name: name,
                                  titleHeroTag: subDirHeroTag,
                                  docCount: children.dirDocCounts[name] ?? 0,
                                  latestUpdatedAt:
                                      children.dirLatestUpdated[name],
                                  selected: selected,
                                  selecting: _selecting,
                                  dimmed: dimmed,
                                  feedbackCount: feedbackCount,
                                  dropTarget: dropInside,
                                  dragData: () =>
                                      _dragSelection(directory: childPath),
                                  onDragStarted: () =>
                                      _selectDirectoryForDrag(childPath),
                                  onDragStartOffset: (offset) =>
                                      _dragStartOffsetY = offset.dy,
                                  onDragUpdate: _handleDragUpdate,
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
                                            initialDestinations:
                                                widget.initialDestinations,
                                            titleHeroTag: subDirHeroTag,
                                          ),
                                        ),
                                      );
                                    }
                                  },
                                ),
                              );
                            },
                          ),
                    ),
                  ),
                );
              }
              final docIndex = index - children.dirs.length;
              final document = children.docs[docIndex];
              final selected = _selectedIds.contains(document.id);
              final dimmed =
                  _dragging && _activeDragDocumentIds.contains(document.id);
              final feedbackCount = selected
                  ? _selectionCount
                  : (_selecting ? _selectionCount + 1 : 1);
              final docHeroTag =
                  'doc-title:${_folder.id}:$_subPath:${document.id}';
              final draggableDoc = _DraggableDocumentTile(
                document: document,
                progress: _progress.watch(document.id),
                titleHeroTag: docHeroTag,
                dragData: () => _dragSelection(document: document),
                selected: selected,
                selecting: _selecting,
                dimmed: dimmed,
                feedbackCount: feedbackCount,
                onDragStarted: () => _selectForDrag(document),
                onDragStartOffset: (offset) => _dragStartOffsetY = offset.dy,
                onDragUpdate: _handleDragUpdate,
                onDragEnd: _finishDrag,
                onTap: () {
                  if (_selecting) {
                    _toggleSelection(document);
                  } else {
                    Navigator.of(context).push(
                      document.kind.usesBookReader
                          ? bookReaderRoute(
                              context,
                              document,
                              titleHeroTag: docHeroTag,
                            )
                          : readerDetailRoute(
                              context,
                              document,
                              titleHeroTag: docHeroTag,
                            ),
                    );
                  }
                },
              );
              bool canAcceptDoc(_FolderMovePayload data) =>
                  data.directories.isEmpty &&
                  data.documents.isNotEmpty &&
                  !data.documents.any((item) => item.id == document.id);
              return MoyueAnimatedListItem(
                key: ValueKey('folder-doc-row-${document.id}'),
                itemId: 'doc:${document.id}',
                tracker: _reorderTracker,
                child: Builder(
                  builder: (rowContext) => DragTarget<_FolderMovePayload>(
                    onWillAcceptWithDetails: (details) =>
                        canAcceptDoc(details.data),
                    onMove: (details) {
                      if (!canAcceptDoc(details.data)) return;
                      final insertAfter = _resolveInsertAfter(
                        rowContext,
                        details.offset.dy,
                      );
                      _setHoverDoc(document.id, insertAfter, docIndex);
                    },
                    onLeave: (_) => _clearHoverDoc(document.id),
                    onAcceptWithDetails: (details) {
                      final currentHover = _hoverState.value;
                      final insertAfter = currentHover.docId == document.id
                          ? currentHover.docAfter
                          : _resolveInsertAfter(rowContext, details.offset.dy);
                      _clearHoverState();
                      unawaited(
                        _reorderFolderDocuments(
                          children.docs,
                          details.data.documents,
                          document,
                          insertAfter: insertAfter,
                        ),
                      );
                    },
                    builder: (context, candidates, _) =>
                        ValueListenableBuilder<_DragHoverState>(
                          valueListenable: _hoverState,
                          builder: (context, hover, child) {
                            final hoveringThis =
                                candidates.isNotEmpty &&
                                hover.docId == document.id;
                            final shiftY = dimmed
                                ? 0.0
                                : hover.gapShiftFor(
                                    rowPartition: 'doc',
                                    index: docIndex,
                                  );
                            return _ReorderRowMotion(
                              shiftY: shiftY,
                              swell: false,
                              showTopLine: hoveringThis && !hover.docAfter,
                              showBottomLine: hoveringThis && hover.docAfter,
                              child: child!,
                            );
                          },
                          child: draggableDoc,
                        ),
                  ),
                ),
              );
            },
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
          if (_dragging)
            Positioned(
              left: 16,
              right: 16,
              bottom: MediaQuery.paddingOf(context).bottom + 14,
              child: Center(
                child: _DragBarReveal(
                  inkMode: inkMode,
                  reduced: reduced,
                  child: _DragGlassPill(
                    inkMode: inkMode,
                    children: [
                      DragTarget<_FolderMovePayload>(
                        key: const ValueKey('folder-drag-to-home'),
                        onWillAcceptWithDetails: (details) =>
                            details.data.canMoveTo(
                              const MoveDestination.library(),
                            ),
                        onAcceptWithDetails: (details) => _moveItems(
                          details.data,
                          const MoveDestination.library(),
                        ),
                        builder: (context, candidates, _) => _DragPillSegment(
                          icon: Icons.home_outlined,
                          label: parentDestination == null
                              ? l10n.readingHome
                              : l10n.dragHomeShort,
                          active: candidates.isNotEmpty,
                        ),
                      ),
                      if (parentDestination != null)
                        DragTarget<_FolderMovePayload>(
                          key: const ValueKey('folder-drag-to-parent'),
                          onWillAcceptWithDetails: (details) =>
                              details.data.canMoveTo(parentDestination),
                          onAcceptWithDetails: (details) =>
                              _moveItems(details.data, parentDestination),
                          builder: (context, candidates, _) => _DragPillSegment(
                            icon: Icons.drive_folder_upload_outlined,
                            label: l10n.dragParentShort,
                            active: candidates.isNotEmpty,
                          ),
                        ),
                      DragTarget<_FolderMovePayload>(
                        key: const ValueKey('folder-drag-choose-other'),
                        onWillAcceptWithDetails: (details) =>
                            details.data.documents.isNotEmpty ||
                            details.data.directories.isNotEmpty,
                        onAcceptWithDetails: (details) =>
                            unawaited(_chooseMoveDestination(details.data)),
                        builder: (context, candidates, _) => _DragPillSegment(
                          icon: Icons.folder_open_outlined,
                          label: l10n.moreLocations,
                          active: candidates.isNotEmpty,
                        ),
                      ),
                      DragTarget<_FolderMovePayload>(
                        key: const ValueKey('folder-drag-delete'),
                        onWillAcceptWithDetails: (details) =>
                            details.data.documents.isNotEmpty ||
                            details.data.directories.isNotEmpty,
                        onAcceptWithDetails: (details) =>
                            unawaited(_deleteDragPayload(details.data)),
                        builder: (context, candidates, _) => _DragPillSegment(
                          icon: Icons.delete_outline_rounded,
                          label: l10n.delete,
                          active: candidates.isNotEmpty,
                          destructive: true,
                        ),
                      ),
                    ],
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
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: FloatingDocumentHeader(
                  titleKey: _folderTitleKey,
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
                  onActionLongPress: _selecting ? null : _createMarkdown,
                  // 根文件夹与任意深度的嵌套子文件夹均支持点击标题重命名。
                  onTitleTap: _selecting ? null : _renameFolder,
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

  void _toggleSelection(ReadingDocument document) {
    if (_dragging) _finishDrag();
    setState(() {
      if (!_selectedIds.add(document.id)) {
        _selectedIds.remove(document.id);
      }
    });
  }

  void _toggleDirectorySelection(String logicalPath) {
    if (_dragging) _finishDrag();
    setState(() {
      if (!_selectedDirectories.add(logicalPath)) {
        _selectedDirectories.remove(logicalPath);
      }
    });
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

  void _selectForDrag(ReadingDocument document) {
    setState(() {
      _selectedIds.add(document.id);
      _activeDragDocumentIds
        ..clear()
        ..addAll(_selectedIds);
      _activeDragDirectories
        ..clear()
        ..addAll(_selectedDirectories);
      _dragging = true;
    });
  }

  void _selectDirectoryForDrag(String logicalPath) {
    setState(() {
      _selectedDirectories.add(logicalPath);
      _activeDragDocumentIds
        ..clear()
        ..addAll(_selectedIds);
      _activeDragDirectories
        ..clear()
        ..addAll(_selectedDirectories);
      _dragging = true;
    });
  }

  void _finishDrag() {
    _endDrag();
    if (!mounted) return;
    if (!_dragging &&
        _activeDragDocumentIds.isEmpty &&
        _activeDragDirectories.isEmpty) {
      return;
    }
    setState(() {
      _dragging = false;
      _activeDragDocumentIds.clear();
      _activeDragDirectories.clear();
    });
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
      _selectedDirectories.clear();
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
      _selectedDirectories.clear();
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
      directories: _selectedDirectories.toList(growable: false),
    );
    final singleSubfolder =
        selected.isEmpty && _selectedDirectories.length == 1
        ? _selectedDirectories.first
        : null;
    final singleDocument =
        selected.length == 1 && _selectedDirectories.isEmpty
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
    if (action == 'rename-subfolder' && singleSubfolder != null) {
      await _renameSubfolderPath(singleSubfolder);
    } else if (action == 'rename-document' && singleDocument != null) {
      await _renameFolderDocument(singleDocument);
    } else if (action == 'move') {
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
        _selectedDirectories.clear();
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
      directories: _selectedDirectories.toList(growable: false),
    );
    await _deleteDragPayload(payload);
  }

  Future<void> _deleteDragPayload(_FolderMovePayload payload) async {
    if (_deleting) return;
    _finishDrag();
    final storage = MoyueStorageService.instance;
    final folder = payload.sourceRoot;
    final includesFolders = payload.directories.isNotEmpty;
    final actions = <({Future<void> Function() delete, VoidCallback deselect})>[
      for (final document in payload.documents)
        (
          delete: () => storage.deleteDocument(document),
          deselect: () => _selectedIds.remove(document.id),
        ),
      for (final path in payload.directories)
        (
          delete: () =>
              storage.deleteSubfolder(rootFolder: folder, logicalPath: path),
          deselect: () => _selectedDirectories.remove(path),
        ),
    ];
    if (actions.isEmpty) return;
    _deleting = true;
    try {
      final confirmed = await showMoyueDialog<bool>(
        context: context,
        builder: (context) => moyueAlertDialog(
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
              style: moyueDestructiveButtonStyle(context),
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
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final name = await showRenameDocumentDialog(
      context,
      title: zh ? '重命名文件' : 'Rename file',
      saveLabel: context.l10n.save,
      cancelLabel: context.l10n.cancel,
      initialValue: document.title,
      hintText: zh ? '文件名称' : 'File name',
    );
    if (name == null || name == document.title || !mounted) return;
    try {
      await MoyueStorageService.instance.renameDocument(document, name);
      if (!mounted) return;
      setState(() {
        _selectedIds.remove(document.id);
      });
      await _reloadFolder();
    } on Object catch (error, stack) {
      logMoyueFailure('Rename folder document', error, stack);
      if (mounted) {
        await _showNotice(
          context,
          zh ? '重命名文件' : 'Rename file',
          documentFailureMessage(context, error),
        );
      }
    }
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
        _selectedDirectories.remove(logicalPath);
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
      markdownEditorRoute,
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

/// 包内子目录横条：进入后展示该物理目录下的递归内容。
class _SubDirTile extends StatelessWidget {
  const _SubDirTile({
    required this.name,
    required this.docCount,
    this.latestUpdatedAt,
    required this.selected,
    required this.onTap,
    this.selecting = false,
    this.dropTarget = false,
    this.elevated = false,
    this.titleHeroTag,
  });

  final String name;
  final int docCount;
  final DateTime? latestUpdatedAt;
  final bool selected;
  final bool selecting;
  final VoidCallback onTap;
  final bool dropTarget;
  final bool elevated;
  final Object? titleHeroTag;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final emphasized = dropTarget || selected;
    final subtitle = [
      context.l10n.documentCount(docCount),
      if (latestUpdatedAt != null)
        _formatDocumentTime(context, latestUpdatedAt!),
    ].join('  ');
    return _LibraryFolderRow(
      selected: selected,
      selecting: selecting,
      dropTarget: dropTarget,
      elevated: elevated,
      titleHeroTag: titleHeroTag,
      onTap: onTap,
      title: name,
      subtitle: subtitle,
      icon: Icon(
        emphasized ? Icons.folder_rounded : Icons.folder_outlined,
        size: 22,
        color: emphasized ? colors.onSurface : colors.onSurfaceVariant,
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
    this.dimmed = false,
    this.feedbackCount = 1,
    this.dropTarget = false,
    required this.dragData,
    required this.onTap,
    required this.onDragStarted,
    this.onDragStartOffset,
    this.onDragUpdate,
    required this.onDragEnd,
    this.titleHeroTag,
  });

  final String name;
  final int docCount;
  final DateTime? latestUpdatedAt;
  final bool selected;
  final bool selecting;
  final bool dimmed;
  final int feedbackCount;
  final bool dropTarget;
  final _FolderMovePayload Function() dragData;
  final VoidCallback onTap;
  final VoidCallback onDragStarted;
  final ValueChanged<Offset>? onDragStartOffset;
  final ValueChanged<DragUpdateDetails>? onDragUpdate;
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
      dropTarget: dropTarget,
      titleHeroTag: titleHeroTag,
      onTap: onTap,
    );
    return _DeferredLongPressDraggable<_FolderMovePayload>(
      buildData: dragData,
      onDragStartOffset: onDragStartOffset,
      hapticFeedbackOnStart: true,
      onDragStarted: onDragStarted,
      onDragUpdate: onDragUpdate,
      onDragEnd: (_) => onDragEnd(),
      onDragCompleted: onDragEnd,
      onDraggableCanceled: (_, _) => onDragEnd(),
      feedback: _DragFeedbackScale(
        child: _DragFeedbackStack(
          count: feedbackCount,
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
      ),
      childWhenDragging: Opacity(opacity: 0.35, child: tile),
      child: Opacity(opacity: dimmed ? 0.35 : 1.0, child: tile),
    );
  }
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
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      onTap: onTap,
      onLongPress: onLongPress,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: isEpub ? 58 : 48),
        child: Row(
          children: [
            if (isEpub) ...[
              BookCoverThumbnail(
                title: document.title,
                coverBlobPath: document.bookCoverBlobPath,
                width: 42,
                height: 58,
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
    this.dimmed = false,
    this.feedbackCount = 1,
    required this.progress,
    this.onDragStartOffset,
    this.onDragUpdate,
    this.onDragEnd,
    this.titleHeroTag,
  });

  final ReadingDocument document;
  final T Function() dragData;
  final VoidCallback onTap;
  final VoidCallback onDragStarted;
  final ValueChanged<Offset>? onDragStartOffset;
  final ValueChanged<DragUpdateDetails>? onDragUpdate;
  final VoidCallback? onDragEnd;
  final bool selected;
  final bool selecting;
  final bool dimmed;
  final int feedbackCount;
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
      onDragStartOffset: onDragStartOffset,
      hapticFeedbackOnStart: true,
      onDragStarted: onDragStarted,
      onDragUpdate: onDragUpdate,
      onDragEnd: (_) => onDragEnd?.call(),
      onDragCompleted: onDragEnd,
      onDraggableCanceled: (_, _) => onDragEnd?.call(),
      feedback: _DragFeedbackScale(
        child: _DragFeedbackStack(
          count: feedbackCount,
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
      ),
      childWhenDragging: Opacity(opacity: 0.35, child: tile),
      child: Opacity(opacity: dimmed ? 0.35 : 1.0, child: tile),
    );
  }
}

/// Renders subtle stacked paper layers and a crisp count badge when dragging
/// multiple selected items together.
class _DragFeedbackStack extends StatelessWidget {
  const _DragFeedbackStack({required this.count, required this.child});

  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (count <= 1) return child;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final layers = math.min(count - 1, 2);
    final layerRadius = BorderRadius.circular(inkMode ? 4 : 16);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (var i = layers; i >= 1; i--)
          Positioned.fill(
            child: Transform.translate(
              offset: Offset(i * 4.0, i * 5.0),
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
              ),
            ),
          ),
        child,
        Positioned(
          top: -8,
          right: -6,
          child: Container(
            key: const ValueKey('drag-selection-count-badge'),
            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: inkMode ? colors.onSurface : colors.primary,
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
                color: inkMode ? colors.surface : colors.onPrimary,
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
    this.onDragStartOffset,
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
           final offset = childDragAnchorStrategy(draggable, context, position);
           onDragStartOffset?.call(offset);
           return offset;
         },
       );

  final T Function() buildData;
  final ValueChanged<Offset>? onDragStartOffset;

  @override
  T get data => buildData();
}

/// Gently lifts a dragged card to 0.96x (tight fingertip tracking) and caches
/// its rasterized texture inside a [RepaintBoundary] so per-frame pointer moves
/// are pure GPU transforms with zero shadow/text re-rasterization.
class _DragFeedbackScale extends StatelessWidget {
  const _DragFeedbackScale({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cached = RepaintBoundary(
      key: const ValueKey('drag-feedback-repaint-boundary'),
      child: child,
    );
    if (moyueReduceMotionOf(context)) return cached;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 1.0, end: 0.96),
      duration: MoyueMotion.duration(
        context,
        const Duration(milliseconds: 160),
      ),
      curve: Curves.easeOutCubic,
      builder: (context, scale, builtChild) =>
          Transform.scale(scale: scale, child: builtChild),
      child: cached,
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

class _DragGlassPill extends StatelessWidget {
  const _DragGlassPill({required this.inkMode, required this.children});

  final bool inkMode;
  final List<Widget> children;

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
        height: 44,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: colors.onSurface, width: 1.0),
        ),
        child: content,
      );
    }

    return GlassContainer(
      height: 46,
      useOwnLayer: true,
      quality: GlassQuality.premium,
      settings: moyueGlassSettings(context),
      shape: const LiquidRoundedSuperellipse(borderRadius: 23),
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(23),
        child: content,
      ),
    );
  }
}

class _DragPillSegment extends StatelessWidget {
  const _DragPillSegment({
    required this.icon,
    required this.label,
    required this.active,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final bool active;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final foreground = destructive && !inkMode
        ? colors.error
        : colors.onSurface;
    final iconColor = destructive && !inkMode
        ? colors.error
        : active
        ? colors.onSurface
        : colors.onSurfaceVariant;
    final activeBg = destructive && !inkMode
        ? colors.error.withValues(alpha: 0.14)
        : colors.onSurface.withValues(alpha: inkMode ? 0.14 : 0.09);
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
          key: const ValueKey('library-entrance-opacity'),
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
