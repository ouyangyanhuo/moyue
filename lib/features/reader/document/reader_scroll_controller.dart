import 'package:flutter/widgets.dart';
import 'package:moyue_application/services/reading_progress_service.dart';

/// Restores an offset as part of viewport layout, before the frame is painted.
class ReaderScrollController extends ScrollController {
  ReaderScrollController() : super(keepScrollOffset: false);

  ({ReadingProgress progress, String layout})? _pending;
  double? _pendingAnchorPixels;

  bool get hasPendingRestore =>
      _pending != null || _pendingAnchorPixels != null;

  void restore(ReadingProgress progress, String layout) {
    _pendingAnchorPixels = null;
    if (progress.offset > 0) _pending = (progress: progress, layout: layout);
  }

  /// Restores a signed scroll offset relative to a bidirectional `center`
  /// sliver (e.g. `sectionOffset - topInset`), allowing Frame-0 positioning
  /// without laying out chunks above the center anchor.
  void restoreAnchor(double targetPixels) {
    _pending = null;
    _pendingAnchorPixels = targetPixels;
  }

  void cancelRestore() {
    _pending = null;
    _pendingAnchorPixels = null;
  }

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    final anchor = _pendingAnchorPixels;
    final pending = _pending;
    final double initialPixels;
    if (anchor != null) {
      initialPixels = anchor;
    } else if (pending != null && pending.progress.layout == pending.layout) {
      initialPixels = pending.progress.offset;
    } else {
      initialPixels = 0;
    }
    return _ReaderScrollPosition(
      controller: this,
      physics: physics,
      context: context,
      oldPosition: oldPosition,
      initialPixels: initialPixels,
    );
  }
}

class _ReaderScrollPosition extends ScrollPositionWithSingleContext {
  _ReaderScrollPosition({
    required this.controller,
    required super.physics,
    required super.context,
    required super.initialPixels,
    super.oldPosition,
  }) : super(keepScrollOffset: false);

  final ReaderScrollController controller;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    var corrected = false;
    if (hasViewportDimension && viewportDimension > 0) {
      if (controller._pendingAnchorPixels case final anchorPixels?) {
        controller.cancelRestore();
        final target = anchorPixels.clamp(minScrollExtent, maxScrollExtent);
        if ((pixels - target).abs() > 0.5) {
          correctPixels(target);
          corrected = true;
        }
      } else if (controller._pending case final pending?) {
        // The ready body has laid out. Any later size changes belong to normal
        // scrolling, so consume the saved position even for a short document.
        controller.cancelRestore();
        final target = pending.progress.target(maxScrollExtent, pending.layout);
        if ((pixels - target).abs() > 0.5) {
          correctPixels(target);
          corrected = true;
        }
      }
    }
    final accepted = super.applyContentDimensions(
      minScrollExtent,
      maxScrollExtent,
    );
    return accepted && !corrected;
  }
}
