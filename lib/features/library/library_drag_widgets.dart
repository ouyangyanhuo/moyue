import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show ValueListenable, kIsWeb;
import 'package:intl/intl.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/files/document_import_policy.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/navigation/moyue_route_registry.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/services/package_import_task.dart';
import 'package:moyue_application/services/reading_progress_service.dart';
import 'package:moyue_application/features/library/move_destination_sheet.dart';
import 'package:moyue_application/widgets/moyue_animated_list_item.dart';
import 'package:moyue_application/widgets/moyue_glass_surface.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';
import 'package:moyue_application/widgets/paper_list_selection.dart';
import 'package:moyue_application/widgets/reader/epub_cover_thumbnail.dart';
import 'package:moyue_application/widgets/scrolling_title.dart';

Route<void> libraryReaderRoute(
  BuildContext context,
  ReadingDocument document, {
  Object? titleHeroTag,
}) => MoyueRoutes.readerFor(
  context,
  document,
  titleHeroTag: titleHeroTag,
);

enum LibraryFolderDropZone { before, inside, after }

bool _selectingImport = false;

Future<void> pickAndImportLibraryDocument(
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
    unawaited(Navigator.of(context).push(libraryReaderRoute(context, singleImported)));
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
bool libraryWouldReorderGapChange<T, K>({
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

String libraryMoveSuccessMessage(
  BuildContext context, {
  required int count,
  required String destinationLabel,
}) => count <= 1
    ? context.l10n.movedToDestination(destinationLabel)
    : context.l10n.movedItemsToDestination(count, destinationLabel);

@immutable
class LibraryDragHoverState {
  const LibraryDragHoverState({
    this.folderKey,
    this.folderZone,
    this.partition,
    this.insertGapIndex,
    this.anchorIndex,
  });

  static const empty = LibraryDragHoverState();

  final String? folderKey;
  final LibraryFolderDropZone? folderZone;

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
      other is LibraryDragHoverState &&
      other.folderKey == folderKey &&
      other.folderZone == folderZone &&
      other.partition == partition &&
      other.insertGapIndex == insertGapIndex &&
      other.anchorIndex == anchorIndex;

  @override
  int get hashCode =>
      Object.hash(folderKey, folderZone, partition, insertGapIndex, anchorIndex);
}

class LibraryDragAvatarState {
  const LibraryDragAvatarState({
    this.compact = false,
    this.armedDelete = false,
    this.armedMove = false,
    this.tiltRad = 0.0,
  });

  static const initial = LibraryDragAvatarState();

  final bool compact;
  final bool armedDelete;
  final bool armedMove;
  final double tiltRad;

  LibraryDragAvatarState copyWith({
    bool? compact,
    bool? armedDelete,
    bool? armedMove,
    double? tiltRad,
  }) => LibraryDragAvatarState(
    compact: compact ?? this.compact,
    armedDelete: armedDelete ?? this.armedDelete,
    armedMove: armedMove ?? this.armedMove,
    tiltRad: tiltRad ?? this.tiltRad,
  );

  @override
  bool operator ==(Object other) =>
      other is LibraryDragAvatarState &&
      other.compact == compact &&
      other.armedDelete == armedDelete &&
      other.armedMove == armedMove &&
      (other.tiltRad - tiltRad).abs() < 0.002;

  @override
  int get hashCode =>
      Object.hash(compact, armedDelete, armedMove, (tiltRad * 500).round());
}


/// VSync-locked edge auto-scroller driven by [Ticker] so 60/90/120Hz screens
/// scroll smoothly without timer-phase jitter during long drags.
class LibraryDragEdgeAutoScroller {
  LibraryDragEdgeAutoScroller(this.controller, TickerProvider vsync) {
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
class LibraryReorderRowMotion extends StatefulWidget {
  const LibraryReorderRowMotion({
    required this.shift,
    required this.swell,
    required this.showLeadingLine,
    required this.showTrailingLine,
    required this.child,
    this.horizontal = false,
    super.key,
  });

  final double shift;
  final bool horizontal;
  final bool swell;
  final bool showLeadingLine;
  final bool showTrailingLine;
  final Widget child;

  @override
  State<LibraryReorderRowMotion> createState() => _ReorderRowMotionState();
}

class _ReorderRowMotionState extends State<LibraryReorderRowMotion>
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
        context.isInkMode || moyueReduceMotionOf(context);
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
  void didUpdateWidget(covariant LibraryReorderRowMotion oldWidget) {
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
    return LibraryReorderInsertionOverlay(
      showLeading: widget.showLeadingLine,
      showTrailing: widget.showTrailingLine,
      horizontal: widget.horizontal,
      child: MoyueCompositorTransform(
        listenable: _controller ?? kAlwaysCompleteAnimation,
        resolve: _resolveTransform,
        alwaysComposite: false,
        child: widget.child,
      ),
    );
  }
}

class LibraryReorderInsertionOverlay extends StatelessWidget {
  const LibraryReorderInsertionOverlay({
    required this.showLeading,
    required this.showTrailing,
    required this.child,
    this.horizontal = false,
    super.key,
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
    final inkMode = context.isInkMode;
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

/// Renders subtle stacked paper layers and a crisp count badge when dragging
/// multiple selected items together.
class LibraryDragFeedbackStack extends StatelessWidget {
  const LibraryDragFeedbackStack({
    required this.count,
    required this.child,
    this.danger = false,
    this.showBottomBar = true,
    this.borderRadius,
    super.key,
  });

  final int count;
  final bool danger;
  final bool showBottomBar;
  final BorderRadius? borderRadius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (count <= 1) return child;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = context.isInkMode;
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
                child: showBottomBar
                    ? Align(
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
                      )
                    : null,
              ),
            ),
          ),
        child,
        Positioned(
          top: -8,
          right: -6,
          child: AnimatedContainer(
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
class LibraryDeferredLongPressDraggable<T extends Object>
    extends LongPressDraggable<T> {
  LibraryDeferredLongPressDraggable({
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
    super.key,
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
           onDragStartMetrics?.call(aligned, width, position);
           return aligned;
         },
       );

  final T Function() buildData;
  final void Function(Offset offset, double? width, Offset globalPosition)?
  onDragStartMetrics;

  @override
  T get data => buildData();
}

/// Lifts a dragged card smoothly to `1.02x` with gentle horizontal velocity
/// micro-tilt, morphs into a compact paper slip pill when approaching the
/// bottom Drop Dock so drop targets stay unobstructed, and caches the card in
/// a [RepaintBoundary] for fluid fingertip tracking.
class LibraryDragFeedbackAvatar extends StatelessWidget {
  const LibraryDragFeedbackAvatar({
    required this.avatarState,
    required this.count,
    required this.fullWidth,
    required this.anchorOffset,
    required this.compactTitle,
    required this.buildFullCard,
    super.key,
  });

  final ValueListenable<LibraryDragAvatarState> avatarState;
  final int count;
  final double fullWidth;
  final Offset anchorOffset;
  final String compactTitle;
  final Widget Function(bool dangerBar) buildFullCard;

  static const double _compactWidth = 204.0;

  @override
  Widget build(BuildContext context) {
    final inkMode = context.isInkMode;
    final reduced = moyueReduceMotionOf(context);
    return ValueListenableBuilder<LibraryDragAvatarState>(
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
            ? LibraryCompactDragSlip(
                title: compactTitle,
                count: count,
                danger: state.armedDelete,
              )
            : SizedBox(
                width: fullWidth,
                child: buildFullCard(state.armedDelete),
              );

        final stacked = RepaintBoundary(
          child: LibraryDragFeedbackStack(
            count: count,
            danger: state.armedDelete,
            showBottomBar: !compact,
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

class LibraryCompactDragSlip extends StatelessWidget {
  const LibraryCompactDragSlip({
    required this.title,
    required this.count,
    required this.danger,
    super.key,
  });

  final String title;
  final int count;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final zh = context.isChinese;

    return Material(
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
        width: LibraryDragFeedbackAvatar._compactWidth,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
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
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Text(
                    zh ? '共 $count 项已打包' : '$count items bundled',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 11,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class LibraryDragBarReveal extends StatelessWidget {
  const LibraryDragBarReveal({
    required this.inkMode,
    required this.reduced,
    required this.child,
    super.key,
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

class LibraryHeaderGlassTextPill extends StatelessWidget {
  const LibraryHeaderGlassTextPill({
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

    return MoyueGlassSurface(
      height: 42,
      inkHeight: 40,
      inkMode: inkMode,
      wrapGlassMaterial: true,
      child: content,
    );
  }
}

class LibrarySelectionBarAction {
  const LibrarySelectionBarAction({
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
class LibrarySelectionGlassBar extends StatelessWidget {
  const LibrarySelectionGlassBar({
    required this.inkMode,
    required this.actions,
    super.key,
  });

  final bool inkMode;
  final List<LibrarySelectionBarAction> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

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

    return MoyueGlassSurface(
      height: 58,
      inkHeight: 54,
      inkMode: inkMode,
      inkBorderWidth: 1.2,
      holdMargin: const EdgeInsets.symmetric(vertical: 16),
      fallbackWidth: 280,
      child: row,
    );
  }
}

class LibraryMagneticDropZone extends StatelessWidget {
  const LibraryMagneticDropZone({
    required this.inkMode,
    required this.icon,
    required this.label,
    required this.active,
    this.proximity = false,
    this.destructive = false,
    this.height = 58,
    super.key,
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

    final capsule = inkMode
        ? inner
        : MoyueGlassSurface(
            height: height,
            inkMode: false,
            holdMargin: const EdgeInsets.symmetric(vertical: 16),
            fallbackWidth: 180,
            child: inner,
          );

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

class LibraryDragGlassPill extends StatelessWidget {
  const LibraryDragGlassPill({
    required this.inkMode,
    required this.children,
    this.height = 46,
    super.key,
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

    return MoyueGlassSurface(
      height: height,
      inkMode: inkMode,
      inkBorderRadius: 4,
      inkBorderWidth: 1.0,
      wrapInkMaterial: false,
      holdMargin: const EdgeInsets.symmetric(vertical: 16),
      fallbackWidth: 240,
      child: content,
    );
  }
}

class LibraryDragPillSegment extends StatelessWidget {
  const LibraryDragPillSegment({
    required this.icon,
    required this.label,
    required this.active,
    super.key,
  });

  final IconData icon;
  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = context.isInkMode;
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

class FolderMovePayload {
  const FolderMovePayload({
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

class LibraryMovePayload {
  const LibraryMovePayload({required this.documents, required this.folders});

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

void showLibraryDeleteFailureNotice(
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

Future<void> showLibraryNotice(
  BuildContext context,
  String title,
  String message,
) async {
  showMoyueSnackBar(context, message, title: title);
}

class LibraryLoadingPlaceholder extends StatelessWidget {
  const LibraryLoadingPlaceholder({this.horizontalInset = 28.0,
    super.key,
  });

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

DateTime? libraryLatestDocumentTime(Iterable<ReadingDocument> documents) {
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
class WideLibraryGridCell extends StatelessWidget {
  const WideLibraryGridCell({required this.inkMode, required this.child,
    super.key,
  });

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
/// Keeps a bare folder icon while locking row height to match [LibraryDocumentTile].
class LibraryFolderRow extends StatelessWidget {
  const LibraryFolderRow({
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
    super.key,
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
    final zh = context.isChinese;
    final subtitle = [
      context.l10n.documentCount(docCount),
      if (latestUpdatedAt != null) libraryFormatDocumentTime(context, latestUpdatedAt!),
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

String libraryFormatDocumentTime(BuildContext context, DateTime updatedAt) {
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
    return context.isChinese
        ? DateFormat('M月d日').format(local)
        : DateFormat('MMM d').format(local);
  }
  return DateFormat('yyyy-MM-dd').format(local);
}

String libraryDocumentActivityLabel(BuildContext context, ReadingDocument document) {
  final l10n = context.l10n;
  if (document.editedAt case final edited?) {
    return l10n.documentEditedAt(libraryFormatDocumentTime(context, edited));
  }
  if (document.createdAt case final added?) {
    final time = libraryFormatDocumentTime(context, added);
    return switch (document.origin) {
      DocumentOrigin.created => l10n.documentCreatedAt(time),
      DocumentOrigin.imported => l10n.documentImportedAt(time),
      null => l10n.documentAddedAt(time),
    };
  }
  return libraryFormatDocumentTime(context, document.updatedAt);
}

String libraryDocumentSubtitleLabel(BuildContext context, ReadingDocument document) {
  final zh = context.isChinese;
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
    return libraryDocumentActivityLabel(context, document);
  }
  if (document.kind == DocumentKind.txt) {
    final chars = document.bookTotalChars ?? 0;
    if (chars > 0) {
      return formatBookWordCount(chars, chinese: zh);
    }
  }
  return libraryDocumentActivityLabel(context, document);
}

class LibraryDocumentTile extends StatelessWidget {
  const LibraryDocumentTile({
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
    super.key,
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
                          libraryDocumentSubtitleLabel(context, document),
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
