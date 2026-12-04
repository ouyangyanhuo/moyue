import 'package:flutter/widgets.dart';
import 'package:moyue_application/services/reading_progress_service.dart';

/// Restores an offset as part of viewport layout, before the frame is painted.
class ReaderScrollController extends ScrollController {
  ReaderScrollController() : super(keepScrollOffset: false);

  ({ReadingProgress progress, String layout})? _pending;

  bool get hasPendingRestore => _pending != null;

  void restore(ReadingProgress progress, String layout) {
    if (progress.offset > 0) _pending = (progress: progress, layout: layout);
  }

  void cancelRestore() => _pending = null;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    final pending = _pending;
    return _ReaderScrollPosition(
      controller: this,
      physics: physics,
      context: context,
      oldPosition: oldPosition,
      initialPixels:
          pending != null && pending.progress.layout == pending.layout
          ? pending.progress.offset
          : 0,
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
    if (controller._pending case final pending?) {
      if (hasViewportDimension && viewportDimension > 0) {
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
