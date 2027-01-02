part of 'epub_reader_page.dart';

extension _EpubReaderPosition on _EpubReaderPageState {
  double _effectiveMaxScrollExtent(ScrollMetrics metrics) {
    if (!_isEpubPagedMode) return metrics.maxScrollExtent;
    return math.max(
      metrics.minScrollExtent,
      metrics.maxScrollExtent - _epubTailSpacerHeight,
    );
  }

  void _recordEpubPageForward(double previousPixels) {
    if (!_isEpubPagedMode) return;
    if (_epubPageHistory.isEmpty ||
        (previousPixels - _epubPageHistory.last).abs() > 1.0) {
      _epubPageHistory.add(previousPixels);
    }
  }

  void _trimEpubPageHistoryTo(double targetPixels) {
    while (_epubPageHistory.isNotEmpty &&
        _epubPageHistory.last >= targetPixels - 1.0) {
      _epubPageHistory.removeLast();
    }
  }

  void _scheduleEpubTopSnap({required bool preferDown}) {
    final generation = _openChapterGeneration;
    final revision = _epubScrollRevision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          revision != _epubScrollRevision ||
          generation != _openChapterGeneration ||
          !_isEpubPagedMode ||
          !_scrollController.hasClients) {
        return;
      }
      final crossing = _epubClipBox?.measureTopCrossing();
      if (crossing == null) return;
      final pos = _scrollController.position;
      // Avoid skipping a full-viewport tall strip that legitimately spans
      // multiple screens.
      if (crossing.isImage &&
          (crossing.bottom - crossing.top) > pos.viewportDimension * 0.95) {
        return;
      }
      final delta = preferDown ? crossing.bottom : crossing.top;
      if (delta.abs() < 0.5) return;
      final next = (pos.pixels + delta)
          .clamp(pos.minScrollExtent, pos.maxScrollExtent)
          .toDouble();
      if (preferDown && pos.maxScrollExtent - next < 16.0) return;
      if ((next - pos.pixels).abs() < 0.5) return;
      _applyingPendingScroll = true;
      try {
        _scrollController.jumpTo(next);
      } finally {
        _applyingPendingScroll = false;
      }
      _syncEpubMetrics();
    });
  }

  void _clearPendingScrollTarget() {
    _pendingScrollSettleTimer?.cancel();
    _pendingScrollSettleTimer = null;
    _pendingScrollTargetFraction = null;
  }

  void _armPendingScrollTarget(double fraction, int generation) {
    _pendingScrollSettleTimer?.cancel();
    _pendingScrollTargetFraction = fraction.clamp(0.0, 1.0);
    _pendingScrollTargetGeneration = generation;
    _pendingScrollSettleTimer = Timer(const Duration(milliseconds: 450), () {
      if (_pendingScrollTargetGeneration == generation) {
        _pendingScrollTargetFraction = null;
      }
      _pendingScrollSettleTimer = null;
    });
  }

  void _applyPendingScrollTarget() {
    final targetFraction = _pendingScrollTargetFraction;
    if (!mounted ||
        targetFraction == null ||
        _pendingScrollTargetGeneration != _openChapterGeneration ||
        !_scrollController.hasClients) {
      return;
    }
    final pos = _scrollController.position;
    final min = pos.minScrollExtent;
    final effMax = _effectiveMaxScrollExtent(pos);
    if (effMax <= min) return;
    final targetPixels = _pixelsAtFraction(pos, targetFraction);
    if ((pos.pixels - targetPixels).abs() > 0.5) {
      _applyingPendingScroll = true;
      try {
        _scrollController.jumpTo(targetPixels);
      } finally {
        _applyingPendingScroll = false;
      }
      if (_isEpubPagedMode && targetFraction > 0.0) {
        _scheduleEpubTopSnap(preferDown: targetFraction >= 0.999);
      }
    }
    final engine = _engine;
    final (pageIdx, totalPages) = _scrollPageMetrics(pos);
    final bookFrac = engine == null
        ? _bookFraction
        : engine.index.bookFractionFor(
            chapterIndex: _chapterIndex,
            chapterFraction: targetFraction,
          );
    if ((bookFrac - _bookFraction).abs() > 0.0005 ||
        (targetFraction - _chapterFraction).abs() > 0.0005 ||
        pageIdx != _epubPageIndex ||
        totalPages != _epubTotalPages) {
      _chapterFraction = targetFraction;
      _bookFraction = bookFrac;
      _epubPageIndex = pageIdx;
      _epubTotalPages = totalPages;
      _notifyReadingPosition();
    }
  }

  double _scrollFraction(ScrollMetrics metrics) {
    final effMax = _effectiveMaxScrollExtent(metrics);
    final extent = effMax - metrics.minScrollExtent;
    return extent > 0
        ? ((metrics.pixels - metrics.minScrollExtent) / extent).clamp(0.0, 1.0)
        : 0.0;
  }

  double _pixelsAtFraction(ScrollMetrics metrics, double fraction) {
    final effMax = _effectiveMaxScrollExtent(metrics);
    return metrics.minScrollExtent +
        (effMax - metrics.minScrollExtent) * fraction.clamp(0.0, 1.0);
  }

  BookContentPosition? _visibleContentPosition() =>
      _pinnedContent ?? _scrollAnchors.capture();

  void _queueContentRestore() {
    if (!mounted ||
        _pinnedContent == null ||
        _userScrolling ||
        _contentRestoreQueued) {
      return;
    }
    _contentRestoreQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _contentRestoreQueued = false;
      if (mounted) _restoreBookViewport();
    });
  }

  bool _restoreBookViewport() {
    if (_restoreContentPosition()) return true;
    if (!_userScrolling) {
      _pendingEpubAnchor ??= _pinnedContent?.blockId;
      if (_pendingEpubAnchor != null) {
        unawaited(_applyPendingEpubAnchor());
        return true;
      }
    }
    return false;
  }

  bool _restoreContentPosition() {
    final content = _pinnedContent;
    if (content == null ||
        _userScrolling ||
        _scrollController.positions.length != 1) {
      return false;
    }
    final scroll = _scrollController.position;
    final pixels = _scrollAnchors.pixelsFor(content, scroll);
    if (pixels == null) return false;
    _pendingEpubAnchor = null;
    _clearPendingScrollTarget();
    if ((scroll.pixels - pixels).abs() > 0.5 &&
        !_contentCorrectionPendingLayout) {
      // The rendered block still has its old transform after jumpTo, until
      // the next layout. Applying the same delta twice would overshoot.
      _contentCorrectionPendingLayout = true;
      SchedulerBinding.instance.scheduleFrameCallback((_) {
        _contentCorrectionPendingLayout = false;
      });
      _applyingPendingScroll = true;
      try {
        scroll.jumpTo(pixels);
      } finally {
        _applyingPendingScroll = false;
      }
      _onScrollChanged();
    }
    return true;
  }

  void _publishPosition() {
    final footer = (
      (_bookFraction * 1000).round(),
      _epubPageIndex,
      _epubTotalPages,
    );
    if (footer != _footerState) {
      _footerState = footer;
      _positionChanges.value++;
    }
    if (!_chromeVisible) return;
    final preview = _sliderPreviewFraction;
    // While actively scrubbing, GlassSlider tracks its own internal drag value
    // at 60/120fps; skip rebuilding the slider and bottom dock on every pixel.
    if (preview == null) {
      _toolbarProgress.value++;
      if (!_userScrolling) _bookmarkUpdates.value++;
    }
    _toolbarTitle.value = preview == null
        ? _currentChapterTitle()
        : _chapterTitleForFraction(preview);
    _toolbarPercent.value = ((preview ?? _bookFraction) * 1000).round();
  }

  void _notifyReadingPosition() {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_positionUpdateQueued) return;
      _positionUpdateQueued = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _positionUpdateQueued = false;
        if (mounted) _publishPosition();
      });
    } else {
      _publishPosition();
    }
  }

  bool _pinBookmark(BookContentPosition? position, BookChapterContent chapter) {
    if (position == null || !chapter.epubPositionIds.contains(position.blockId)) {
      return false;
    }
    _pinnedContent = position;
    _pendingEpubAnchor = position.blockId;
    if (identical(_chapter, chapter) && chapter.epubSections.isNotEmpty) {
      _centerEpub(chapter, position.blockId);
    }
    return true;
  }

  Future<void> _applyPendingEpubAnchor() async {
    final anchor = _pendingEpubAnchor;
    final html = _epubHtmlKey.currentState;
    if (anchor == null || html == null || _applyingEpubAnchor) return;
    if (_pinnedContent?.blockId == anchor && _restoreContentPosition()) return;
    final generation = _openChapterGeneration;
    _applyingEpubAnchor = true;
    try {
      final found = await html.scrollToAnchor(anchor);
      if (found && mounted && generation == _openChapterGeneration) {
        _pendingEpubAnchor = null;
        _clearPendingScrollTarget();
        _restoreContentPosition();
        _scheduleProgressSave();
      }
    } on Object catch (error, stack) {
      logMoyueFailure('Jump to EPUB anchor', error, stack);
    } finally {
      _applyingEpubAnchor = false;
      if (mounted && generation != _openChapterGeneration) {
        unawaited(_applyPendingEpubAnchor());
      }
    }
  }

  String? _decodeEpubAnchor(String? anchor) {
    if (anchor == null || anchor.isEmpty) return null;
    try {
      return Uri.decodeComponent(anchor);
    } on FormatException {
      return anchor;
    }
  }

  Future<bool> _handleEpubLink(String url, BookChapterContent chapter) async {
    if (url.startsWith('moyue-footnote://')) {
      final id = _decodeEpubAnchor(url.substring('moyue-footnote://'.length));
      final note = chapter.footnotes[id];
      if (note != null) {
        unawaited(showEpubFootnoteCard(context: context, footnote: note));
      }
      return true;
    }
    if (!_applyingEpubAnchor &&
        url.startsWith('#') &&
        chapter.epubSections.isNotEmpty) {
      final anchor = _decodeEpubAnchor(url.substring(1));
      if (anchor != null && chapter.epubAnchorSections.containsKey(anchor)) {
        _recordJumpOrigin();
        await _openChapter(_chapterIndex, epubAnchor: anchor);
        return true;
      }
    }
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    if (uri.scheme == 'http' || uri.scheme == 'https') {
      return openMoyueExternalLink(context, uri);
    }
    if (uri.hasScheme || uri.hasAuthority || uri.path.isEmpty) return false;
    final target = resolveEpubHref(chapter.baseDir, uri.path);
    final spine = _engine?.index.spine;
    if (target.path == null || spine == null) return false;
    final index = spine.indexWhere((item) => item.href == target.path);
    if (index < 0) return false;
    _recordJumpOrigin();
    await _openChapter(index, epubAnchor: _decodeEpubAnchor(uri.fragment));
    return true;
  }

  double get _epubTextScale => (_settings.value.fontSize / 17.0).clamp(0.8, 1.5);

  // Spend at most half the usual overlap to include a short chapter tail
  // in the last turn, without skipping any part of the final illustration.
  double _epubBoundaryAllowance(double viewport) {
    final step = inkPageTurnStep(viewport, _epubTextScale);
    return math.max(0.0, (viewport - step) / 2);
  }

  (int, int) _scrollPageMetrics(ScrollMetrics pos) {
    final viewport = pos.viewportDimension;
    if (_isEpubPagedMode) {
      if (viewport <= 0) return (0, 1);
      final contentHeight = pos.maxScrollExtent - pos.minScrollExtent;
      if (contentHeight <= viewport + 18.0) return (0, 1);
      final pageBreak = _epubClipBox?.measurePageBreak();
      final measuredClip = pageBreak?.clipHeight ?? viewport;
      final avgStep =
          (measuredClip >= viewport * 0.68 && measuredClip <= viewport)
          ? measuredClip
          : math.max(96.0, viewport * 0.94);
      final remainingFromTop = pos.maxScrollExtent - pos.pixels;
      final atEnd =
          remainingFromTop <= measuredClip + 18.0 &&
          !(pageBreak?.hasContentBelow ?? false);
      final totalPages = math.max(2, (contentHeight / avgStep).ceil());
      if (atEnd) {
        final finalTotal = math.max(totalPages, _epubPageHistory.length + 1);
        return (finalTotal - 1, finalTotal);
      }
      final offset = (pos.pixels - pos.minScrollExtent).clamp(
        0.0,
        contentHeight,
      );
      final estimatedIndex = _epubPageHistory.isNotEmpty
          ? _epubPageHistory.length
          : (offset / avgStep).round();
      final finalTotal = math.max(totalPages, estimatedIndex + 2);
      return (estimatedIndex.clamp(0, finalTotal - 2), finalTotal);
    }
    final extent = pos.maxScrollExtent - pos.minScrollExtent;
    if (viewport <= 0 || extent < 1) return (0, 1);
    final step = inkPageTurnStep(viewport, _epubTextScale);
    final allowance = _epubBoundaryAllowance(viewport);
    final last = math.max(1, ((extent - allowance) / step).ceil());
    final offset = pos.pixels - pos.minScrollExtent;
    final index = extent - offset < 1
        ? last
        : (offset / step).round().clamp(0, last - 1);
    return (index, last + 1);
  }

  void _onScrollChanged() {
    if (_isEpubPagedMode) _epubScrollRevision++;
    final engine = _engine;
    if (engine == null ||
        !_scrollController.hasClients ||
        _applyingPendingScroll) {
      return;
    }
    final pos = _scrollController.position;
    final extent = pos.maxScrollExtent - pos.minScrollExtent;
    if (_pendingScrollTargetFraction != null && extent <= 0) return;
    final fraction = _scrollFraction(pos);
    final (pageIdx, totalPages) = _scrollPageMetrics(pos);
    final bookFrac = engine.index.bookFractionFor(
      chapterIndex: _chapterIndex,
      chapterFraction: fraction,
    );
    if ((bookFrac - _bookFraction).abs() > 0.0005 ||
        pageIdx != _epubPageIndex ||
        totalPages != _epubTotalPages) {
      _chapterFraction = fraction;
      _bookFraction = bookFrac;
      _epubPageIndex = pageIdx;
      _epubTotalPages = totalPages;
      _notifyReadingPosition();
      if (_sliderPreviewFraction == null) _scheduleProgressSave();
    }
  }

  void _syncEpubMetrics() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final (pageIdx, totalPages) = _scrollPageMetrics(pos);
    if (totalPages != _epubTotalPages || pageIdx != _epubPageIndex) {
      _epubTotalPages = totalPages;
      _epubPageIndex = pageIdx;
      _notifyReadingPosition();
    }
  }

  void _scheduleProgressSave() => _recordProgress(flush: false);

  void _flushProgressNow() => _recordProgress(flush: true);

  void _recordProgress({required bool flush}) {
    if (_engine == null ||
        _loading ||
        _chapter == null ||
        _dragOrigin != null) {
      return;
    }
    _progressSession.record(
      ReadingProgress(
        offset: _chapterFraction * 1000.0,
        extent: 1000.0,
        layout: 'book:${_settings.value.readingMode.name}',
        textScale: 1.0,
        sectionIndex: _chapterIndex,
        savedFraction: _bookFraction,
        sectionAnchor: (flush ? _visibleContentPosition() : _pinnedContent)
            ?.encode(),
      ),
    );
    if (flush) unawaited(_progressSession.flush());
  }

  void _recordJumpOrigin() {
    _undoJumpTarget ??= (
      chapterIndex: _chapterIndex,
      chapterFraction: _chapterFraction,
    );
    _turnsSinceJump = 0;
    if (!_hasUndoJump.value) _hasUndoJump.value = true;
  }

  void _noteManualTurn() {
    if (_undoJumpTarget == null) return;
    _turnsSinceJump++;
    if (_turnsSinceJump >= 4) {
      _undoJumpTarget = null;
      _hasUndoJump.value = false;
    }
  }

  Future<void> _undoLastJump() async {
    final target = _undoJumpTarget;
    if (target == null) return;
    _undoJumpTarget = null;
    _hasUndoJump.value = false;
    await _openChapter(
      target.chapterIndex,
      initialFraction: target.chapterFraction,
    );
    if (mounted) {
      showMoyueSnackBar(
        context,
        _isChinese ? '已返回跳转前位置' : 'Returned to previous position',
      );
    }
  }

  Widget _wrapScrollAnchorListeners(Widget child) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (notification) {
          if (notification.depth == 0) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              if (_restoreBookViewport()) return;
              if (_pendingScrollTargetFraction != null) {
                _applyPendingScrollTarget();
              } else {
                _syncEpubMetrics();
                if (!_userScrolling) {
                  _pinnedContent ??= _scrollAnchors.capture();
                }
              }
            });
          }
          return false;
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification.depth != 0 ||
                _applyingPendingScroll ||
                _applyingEpubAnchor) {
              return false;
            }
            if (notification is UserScrollNotification &&
                notification.direction != ScrollDirection.idle) {
              _userScrolling = true;
              _pinnedContent = null;
              _clearPendingScrollTarget();
              _stopScrollChase();
              _pendingEpubAnchor = null;
            } else if (notification is ScrollEndNotification) {
              _userScrolling = false;
              final generation = _openChapterGeneration;
              // jumpTo emits ScrollEnd before the new sliver layout is visible.
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted ||
                    generation != _openChapterGeneration ||
                    _userScrolling ||
                    _pendingEpubAnchor != null ||
                    _pendingScrollTargetFraction != null) {
                  return;
                }
                _pinnedContent ??= _scrollAnchors.capture();
                _notifyReadingPosition();
                if (_sliderPreviewFraction == null) _scheduleProgressSave();
              });
            }
            return false;
          },
          child: child,
        ),
      );
}
