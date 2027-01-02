part of 'epub_reader_page.dart';

extension _EpubReaderScrub on _EpubReaderPageState {
  void _stopScrollChase() {
    _scrollChaseTicker?.stop();
    _scrubTargetScrollFraction = null;
    _lastScrollChaseElapsed = null;
    _scrollChaseReleaseElapsed = null;
  }

  void _startScrollChase(double chapterFraction) {
    final engine = _engine;
    if (engine == null || _chapter == null) return;
    final clamped = chapterFraction.clamp(0.0, 1.0);
    _chapterFraction = clamped;
    _bookFraction = engine.index.bookFractionFor(
      chapterIndex: _chapterIndex,
      chapterFraction: clamped,
    );

    final inkMode = context.isInkMode;
    final reduced = moyueReduceMotionOf(context);
    if (inkMode || reduced || !_scrollController.hasClients) {
      _stopScrollChase();
      unawaited(
        _openChapter(
          _chapterIndex,
          initialFraction: clamped,
          recordProgress: false,
        ),
      );
      return;
    }

    _scrubTargetScrollFraction = clamped;
    if (_sliderPreviewFraction != null) {
      _scrollChaseReleaseElapsed = null;
    }
    final ticker = _scrollChaseTicker ??= _createTicker(_onScrollChaseTick);
    if (!ticker.isActive) {
      _lastScrollChaseElapsed = null;
      _scrollChaseReleaseElapsed = null;
      ticker.start();
    }
  }

  void _onScrollChaseTick(Duration elapsed) {
    if (!mounted) {
      _stopScrollChase();
      return;
    }
    final targetFraction = _scrubTargetScrollFraction;
    if (targetFraction == null || !_scrollController.hasClients) {
      _stopScrollChase();
      return;
    }
    final scroll = _scrollController.position;
    if (_effectiveMaxScrollExtent(scroll) <= scroll.minScrollExtent) {
      _stopScrollChase();
      return;
    }

    final isReleased = _sliderPreviewFraction == null;
    if (isReleased) {
      _scrollChaseReleaseElapsed ??= elapsed;
    } else {
      _scrollChaseReleaseElapsed = null;
    }

    final dtMs = _lastScrollChaseElapsed == null
        ? 16.67
        : ((elapsed - _lastScrollChaseElapsed!).inMicroseconds / 1000.0).clamp(
            6.0,
            50.0,
          );
    _lastScrollChaseElapsed = elapsed;

    final targetPixels = _pixelsAtFraction(scroll, targetFraction);
    final prevPixels = scroll.pixels;
    final delta = targetPixels - prevPixels;
    final releaseTimedOut =
        isReleased &&
        _scrollChaseReleaseElapsed != null &&
        (elapsed - _scrollChaseReleaseElapsed!) >=
            const Duration(milliseconds: 420);

    if (delta.abs() <= 0.8 || releaseTimedOut) {
      _applyingPendingScroll = true;
      try {
        if ((scroll.pixels - targetPixels).abs() > 0.01) {
          _scrollController.jumpTo(targetPixels);
        }
      } finally {
        _applyingPendingScroll = false;
      }
      _syncEpubMetrics();
      if (isReleased) {
        _stopScrollChase();
      }
      return;
    }

    // Frame-rate independent exponential damping (~0.34 per 60Hz frame).
    final alpha = 1.0 - math.pow(1.0 - 0.34, dtMs / 16.67).toDouble();
    final nextPixels = (prevPixels + delta * alpha).clamp(
      scroll.minScrollExtent,
      scroll.maxScrollExtent,
    );
    _applyingPendingScroll = true;
    try {
      _scrollController.jumpTo(nextPixels);
    } finally {
      _applyingPendingScroll = false;
    }
    _syncEpubMetrics();
    // Guard against lazy sliver extent clamping preventing further progress.
    if (isReleased && (scroll.pixels - prevPixels).abs() < 0.05) {
      _stopScrollChase();
    }
  }

  void _triggerScrubContentTransition({
    required int direction,
    required bool vertical,
  }) {
    if (!mounted || direction == 0) return;
    if (moyueReduceMotionOf(context)) {
      return;
    }
    _scrubMotionDirection = direction > 0 ? 1 : -1;
    _scrubMotionVertical = vertical;
    unawaited(_scrubSlideAnim.forward(from: 0.0));
  }

  void _onSliderChangeStart(double value, {bool fromTap = false}) {
    _resetEpubTurns();
    _pinnedContent = null;
    _clearPendingScrollTarget();
    _finishOrClearTurnAnimation();
    _stopScrollChase();
    _recordJumpOrigin();
    _scrubThrottleTimer?.cancel();
    _scrubThrottleTimer = null;
    _pendingScrubFraction = null;
    _lastScrubFraction = value;
    _sliderPreviewFraction = value;
    if (!fromTap && !context.isInkMode && !moyueReduceMotionOf(context)) {
      unawaited(_scrubRecedeAnim.forward());
    }
    _notifyReadingPosition();
  }

  void _applyInChapterScrub(double chapterFraction, {required int direction}) {
    final engine = _engine;
    if (engine == null || _chapter == null) return;
    final isPaged = _settings.value.readingMode == EpubReadingMode.paged;
    if (isPaged && _scrollController.hasClients) {
      final scroll = _scrollController.position;
      if (_effectiveMaxScrollExtent(scroll) > scroll.minScrollExtent &&
          _epubTotalPages > 1) {
        final targetPage = (chapterFraction * (_epubTotalPages - 1))
            .round()
            .clamp(0, _epubTotalPages - 1);
        if (targetPage == _epubPageIndex) return;
        final pageDir = targetPage > _epubPageIndex ? 1 : -1;
        final snappedFraction = targetPage / (_epubTotalPages - 1);
        unawaited(
          _openChapter(
            _chapterIndex,
            initialFraction: snappedFraction,
            recordProgress: false,
          ),
        );
        _triggerScrubContentTransition(direction: pageDir, vertical: false);
        return;
      }
    }
    if (!isPaged) {
      _startScrollChase(chapterFraction);
      return;
    }
    unawaited(
      _openChapter(
        _chapterIndex,
        initialFraction: chapterFraction,
        recordProgress: false,
      ),
    );
    _triggerScrubContentTransition(direction: direction, vertical: false);
  }

  void _onSliderChanged(double value) {
    final delta = value - _lastScrubFraction;
    if (delta.abs() > 0.0002) {
      _scrubMotionDirection = delta > 0 ? 1 : -1;
      _lastScrubFraction = value;
    }
    final dir = _scrubMotionDirection == 0 ? 1 : _scrubMotionDirection;
    _sliderPreviewFraction = value;
    _notifyReadingPosition();
    final engine = _engine;
    if (engine == null || engine.chapterCount == 0) return;
    final located = engine.index.locateFraction(value);
    if (located.chapterIndex == _chapterIndex && _chapter != null) {
      _pendingScrubFraction = null;
      _scrubThrottleTimer?.cancel();
      _scrubThrottleTimer = null;
      _applyInChapterScrub(located.chapterFraction, direction: dir);
      return;
    }
    _stopScrollChase();
    // Cross-chapter: coalesce to latest target with light throttling so rapid
    // drags across many chapters stay fluid and never show stale chapters.
    _pendingScrubFraction = value;
    if (_scrubInFlight || (_scrubThrottleTimer?.isActive ?? false)) return;
    _dispatchPendingCrossChapterScrub();
  }

  void _dispatchPendingCrossChapterScrub() {
    final target = _pendingScrubFraction;
    final engine = _engine;
    if (target == null || engine == null || !mounted) return;
    _pendingScrubFraction = null;
    final prevChapter = _chapterIndex;
    final located = engine.index.locateFraction(target);
    final chapterDir = located.chapterIndex == prevChapter
        ? (_scrubMotionDirection == 0 ? 1 : _scrubMotionDirection)
        : (located.chapterIndex > prevChapter ? 1 : -1);
    final isVertical = _settings.value.readingMode != EpubReadingMode.paged;
    _scrubInFlight = true;
    _scrubThrottleTimer?.cancel();
    _scrubThrottleTimer = Timer(const Duration(milliseconds: 48), () {
      _scrubThrottleTimer = null;
      if (!_scrubInFlight && _pendingScrubFraction != null) {
        _dispatchPendingCrossChapterScrub();
      }
    });
    unawaited(
      _openChapter(
            located.chapterIndex,
            initialFraction: located.chapterFraction,
            recordProgress: false,
          )
          .then((_) {
            if (mounted && located.chapterIndex != prevChapter) {
              _triggerScrubContentTransition(
                direction: chapterDir,
                vertical: isVertical,
              );
            }
          })
          .whenComplete(() {
            _scrubInFlight = false;
            if (!mounted) return;
            if (_pendingScrubFraction != null &&
                !(_scrubThrottleTimer?.isActive ?? false)) {
              _dispatchPendingCrossChapterScrub();
            }
          }),
    );
  }

  void _onSliderChangeEnd(double value) {
    _scrubThrottleTimer?.cancel();
    _scrubThrottleTimer = null;
    _pendingScrubFraction = null;
    if (_scrubRecedeAnim.value > 0 ||
        _scrubRecedeAnim.status == AnimationStatus.forward) {
      unawaited(_scrubRecedeAnim.reverse());
    }
    final engine = _engine;
    _sliderPreviewFraction = null;
    _notifyReadingPosition();
    if (engine == null) return;
    _recordJumpOrigin();
    final located = engine.index.locateFraction(value);
    final isPaged = _settings.value.readingMode == EpubReadingMode.paged;
    final sameChapterScroll =
        !isPaged &&
        located.chapterIndex == _chapterIndex &&
        _chapter != null &&
        _scrollController.hasClients &&
        !context.isInkMode &&
        !moyueReduceMotionOf(context);
    if (sameChapterScroll) {
      // Let the damped scroll chase glide smoothly to the exact release target
      // instead of snapping abruptly, and schedule progress persistence right away.
      _startScrollChase(located.chapterFraction);
      _scheduleProgressSave();
      return;
    }
    _stopScrollChase();
    final prevChapter = _chapterIndex;
    unawaited(
      _openChapter(
        located.chapterIndex,
        initialFraction: located.chapterFraction,
        recordProgress: true,
      ).then((_) {
        if (mounted && located.chapterIndex != prevChapter) {
          _triggerScrubContentTransition(
            direction: located.chapterIndex > prevChapter ? 1 : -1,
            vertical: !isPaged,
          );
        }
      }),
    );
  }
}
