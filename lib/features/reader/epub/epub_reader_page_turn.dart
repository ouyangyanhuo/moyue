part of 'epub_reader_page.dart';

const double _dragEdgeDeadZone = 20.0;
const double _dragLockMinDx = 14.0;
const double _dragHorizontalBias = 1.5;
const double _dragCommitDistanceRatio = 0.28;
const double _dragCommitMinVelocity = 520.0;
const double _dragCommitMinVelocityDx = 36.0;
const double _tapEdgeDeadZoneX = 14.0;
const double _tapTurnZoneRatio = 0.22;
const double _leftHandedNextZoneRatio = 0.32;
const Duration _tapMaxDuration = Duration(milliseconds: 260);
const double _tapMaxDrift = 10.0;

extension _EpubReaderPageTurn on _EpubReaderPageState {
  bool get _activeTurnNeedsTargetSnapshot =>
      _activeTurnStyle == EpubPageTurnStyle.curl ||
      _activeTurnStyle == EpubPageTurnStyle.inkWash;

  void _disposeTurnSnapshot() {
    _targetCaptureToken++;
    _turnSnapshot?.dispose();
    _turnSnapshot = null;
    _turnTargetSnapshot?.dispose();
    _turnTargetSnapshot = null;
    _turnTouchStart = null;
    _curlDrag = null;
  }

  // EPUB 插图可能独立重绘，翻页时截取当前帧。
  ui.Image? _captureCurrentPageSnapshot() {
    final ctx = _pageCaptureKey.currentContext;
    final layer = ctx?.findRenderObject();
    if (layer is! RenderRepaintBoundary ||
        !layer.hasSize ||
        layer.size.isEmpty) {
      return null;
    }
    final ratio = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.5);
    final scale = math.min(
      ratio,
      math.sqrt(1500000 / layer.size.width / layer.size.height),
    );
    try {
      return layer.toImageSync(pixelRatio: scale);
    } on Object {
      return null;
    }
  }

  void _finishOrClearTurnAnimation() {
    _turnAnim.stop();
    _turnAnim.value = 0.0;
    _draggingPage = false;
    _turnDirection = 0;
    _dragDx = 0.0;
    _dragEdgeBounce = false;
    _dragOrigin = null;
    _disposeTurnSnapshot();
  }

  void _scheduleTargetSnapshotCapture({
    Future<void>? pendingMove,
    VoidCallback? onReady,
  }) {
    final token = ++_targetCaptureToken;
    unawaited(() async {
      if (pendingMove != null) {
        await pendingMove;
      }
      if (!mounted || token != _targetCaptureToken) return;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || token != _targetCaptureToken) return;
      final captured = _captureCurrentPageSnapshot();
      if (captured == null) {
        if (onReady != null) {
          _updateState(_finishOrClearTurnAnimation);
        }
        return;
      }
      _turnTargetSnapshot?.dispose();
      _turnTargetSnapshot = captured;
      _turnRepaint.value++;
      onReady?.call();
    }());
  }

  void _startPageTurnAnimation(
    ui.Image snapshot, {
    required int direction,
    Offset? tapPosition,
  }) {
    final style = _settings.value.pageTurnStyle;
    _disposeTurnSnapshot();
    _turnSnapshot = snapshot;
    _activeTurnStyle = style;
    _turnDirection = direction;
    _turnNoAnim = false;
    _dragEdgeBounce = false;
    _dragDx = 0.0;
    _turnTouchStart = tapPosition;
    _turnAnim.value = 0.0;
    _updateState(() {});

    void launchAnimation() {
      if (!mounted || !identical(_turnSnapshot, snapshot)) return;
      final duration = switch (style) {
        EpubPageTurnStyle.curl => const Duration(milliseconds: 360),
        EpubPageTurnStyle.inkWash => const Duration(milliseconds: 380),
        EpubPageTurnStyle.cover ||
        EpubPageTurnStyle.slide => const Duration(milliseconds: 260),
      };
      final curve = style == EpubPageTurnStyle.curl
          ? Curves.easeInOutCubic
          : Curves.easeOutCubic;
      unawaited(
        _turnAnim
            .animateTo(1.0, duration: duration, curve: curve)
            .whenComplete(() {
              if (!mounted) return;
              if (identical(_turnSnapshot, snapshot)) {
                _updateState(() {
                  _disposeTurnSnapshot();
                  _turnAnim.value = 0.0;
                });
              }
            }),
      );
    }

    if (_activeTurnNeedsTargetSnapshot) {
      _scheduleTargetSnapshotCapture(onReady: launchAnimation);
    } else {
      launchAnimation();
    }
  }

  InkPageTurnPlan? _computeEpubPagePlan(int direction) {
    if (!_scrollController.hasClients || direction == 0) return null;
    final pos = _scrollController.position;
    if (_isEpubPagedMode) {
      final viewport = pos.viewportDimension;
      if (viewport <= 0) return null;
      final dir = direction > 0 ? 1 : -1;
      if (dir > 0) {
        final pageBreak = _epubClipBox?.measurePageBreak();
        final step = (pageBreak != null && pageBreak.clipHeight >= 24.0)
            ? pageBreak.clipHeight
            : viewport;
        final remainingFromTop = pos.maxScrollExtent - pos.pixels;
        final hasBelow =
            pageBreak?.hasContentBelow ?? (remainingFromTop > step + 1.0);
        if ((!hasBelow && remainingFromTop <= step + 18.0) ||
            remainingFromTop <= 1.0) {
          return null;
        }
        final target = (pos.pixels + step)
            .clamp(pos.minScrollExtent, pos.maxScrollExtent)
            .toDouble();
        if (target - pos.pixels < 1.0) return null;
        return (targetPixels: target, guideY: 4.0, direction: 1);
      } else {
        if (pos.pixels <= pos.minScrollExtent + 1.0) return null;
        double? historyTarget;
        for (var i = _epubPageHistory.length - 1; i >= 0; i--) {
          if (_epubPageHistory[i] < pos.pixels - 1.0) {
            historyTarget = _epubPageHistory[i];
            break;
          }
        }
        final target =
            (historyTarget ?? (pos.pixels - math.max(96.0, viewport - 28.0)))
                .clamp(pos.minScrollExtent, pos.maxScrollExtent)
                .toDouble();
        if (pos.pixels - target < 1.0) return null;
        return (targetPixels: target, guideY: viewport - 4.0, direction: -1);
      }
    }
    return computeInkPageTurnPlan(
      currentPixels: pos.pixels,
      minScrollExtent: pos.minScrollExtent,
      maxScrollExtent: pos.maxScrollExtent,
      viewportDimension: pos.viewportDimension,
      topObstacle: 0,
      bottomObstacle: 0,
      textScale: _epubTextScale,
      direction: direction,
      boundaryAllowance: _epubBoundaryAllowance(pos.viewportDimension),
    );
  }

  bool _hasAdjacentChapter(int direction) {
    final target = _chapterIndex + direction;
    return target >= 0 && target < _engine!.chapterCount;
  }

  void _showTurnBoundary(int direction) {
    final first = _isChinese ? '已是第一页' : 'First page';
    final last = _isChinese ? '已读至全书末尾' : 'End of book';
    showMoyueSnackBar(context, direction > 0 ? last : first);
  }

  void _resetEpubTurns() {
    if (_epubTurnPending || _draggingPage) _openChapterGeneration++;
    _epubTurnGeneration++;
    _epubTurns.clear();
    _epubTurnPending = false;
    _deferredDragDx = null;
    _dragChapterChange = null;
    if (_draggingPage || _turnSnapshot != null || _turnAnim.isAnimating) {
      _dragSessionId++;
      _finishOrClearTurnAnimation();
    }
  }

  void _requestPageTurn(int direction, {Offset? tapPosition}) {
    if (!_isEpubPagedMode) {
      unawaited(_turnPage(direction, tapPosition));
      return;
    }
    _epubTurns.addLast((direction, tapPosition));
    _drainEpubTurns();
  }

  void _drainEpubTurns() {
    if (_epubTurnPending || _draggingPage || _epubTurns.isEmpty) return;
    final (direction, tapPosition) = _epubTurns.removeFirst();
    _epubTurnPending = true;
    _pendingEpubAnchor = null;
    unawaited(_afterEpubLayout(_turnPage(direction, tapPosition)));
  }

  // jumpTo updates pixels synchronously, but the line and image boxes still
  // belong to the previous page until layout. Chapter entry and top snapping
  // can each move the viewport again in a post-frame callback. Wait for the
  // actual geometry, independently of the page-turn animation duration.
  Future<void> _afterEpubLayout(Future<void>? move) async {
    final generation = _epubTurnGeneration;
    try {
      if (move != null) await move;
      while (mounted && generation == _epubTurnGeneration) {
        final revision = _epubScrollRevision;
        await WidgetsBinding.instance.endOfFrame;
        if (revision == _epubScrollRevision) break;
      }
    } finally {
      if (mounted && generation == _epubTurnGeneration) {
        _epubTurnPending = false;
        _drainEpubTurns();
      }
    }
  }

  void _onViewportPointerDown(PointerDownEvent event, double viewportWidth) {
    _activePointers.add(event.pointer);
    if (_activePointers.length == 1) {
      _primaryPointerId = event.pointer;
      _multiTouchInGesture = false;
      _lastTapWasMultiTouch = false;
      _pointerDownAt = DateTime.now();
      _pointerDownPos = event.localPosition;
      _pointerTotalDx = 0.0;
      _pointerTotalDy = 0.0;
      _pointerMaxDrift = 0.0;
      _lastTapDuration = Duration.zero;
      _lastTapMaxDrift = 0.0;
      _dragLastDeltaX = 0.0;
      _dragRejectedAsVertical = false;
      _dragIgnoredByEdge =
          event.localPosition.dx < _dragEdgeDeadZone ||
          event.localPosition.dx > viewportWidth - _dragEdgeDeadZone;
    } else {
      _multiTouchInGesture = true;
      _lastTapWasMultiTouch = true;
      _onPageDragCancel();
    }
  }

  void _onViewportPointerMove(PointerMoveEvent event) {
    if (event.pointer != _primaryPointerId) return;
    _pointerTotalDx += event.delta.dx;
    _pointerTotalDy += event.delta.dy;
    final downPos = _pointerDownPos;
    if (downPos != null) {
      final drift = (event.localPosition - downPos).distance;
      if (drift > _pointerMaxDrift) _pointerMaxDrift = drift;
    }
    if (event.delta.dx.abs() > 0.2) {
      _dragLastDeltaX = event.delta.dx;
    }
  }

  void _onViewportPointerUp(PointerUpEvent event) {
    if (event.pointer == _primaryPointerId) {
      final downAt = _pointerDownAt;
      _lastTapDuration = downAt == null
          ? Duration.zero
          : DateTime.now().difference(downAt);
      _lastTapMaxDrift = _pointerMaxDrift;
      _lastTapWasMultiTouch = _multiTouchInGesture;
      _primaryPointerId = null;
    }
    _activePointers.remove(event.pointer);
  }

  void _onViewportPointerCancel(PointerCancelEvent event) {
    if (event.pointer == _primaryPointerId) {
      _primaryPointerId = null;
    }
    _activePointers.remove(event.pointer);
    _onPageDragCancel();
  }

  void _onPageDragStart(DragStartDetails details) {
    final engine = _engine;
    if (engine == null ||
        _loading ||
        _multiTouchInGesture ||
        _dragIgnoredByEdge) {
      return;
    }
    if (_pointerTotalDy.abs() > 10.0 &&
        _pointerTotalDx.abs() < _pointerTotalDy.abs() * _dragHorizontalBias) {
      _dragRejectedAsVertical = true;
      return;
    }
    if (_isEpubPagedMode && _epubTurnPending) {
      _deferredDragDx = 0;
      return;
    }
    _dragChapterChange = null;
    _pendingEpubAnchor = null;
    _clearPendingScrollTarget();
    _stopScrollChase();
    if (_turnSnapshot != null || _turnAnim.isAnimating) {
      _updateState(_finishOrClearTurnAnimation);
    }
    _dragSessionId++;
    _dragOrigin = (
      chapterIndex: _chapterIndex,
      content: _visibleContentPosition(),
      scrollPixels: _scrollController.hasClients
          ? _scrollController.position.pixels
          : 0.0,
      chapterFraction: _chapterFraction,
    );
    _pinnedContent = null;
    _turnNoAnim = moyueReduceMotionOf(context);
    _activeTurnStyle = _settings.value.pageTurnStyle;
    _turnTouchStart = details.localPosition;
    _curlDrag = null;
    _draggingPage = true;
    _turnDirection = 0;
    _dragDx = 0.0;
    _dragEdgeBounce = false;
    _turnAnim.value = 0.0;
  }

  void _onPageDragUpdate(DragUpdateDetails details, Size viewport) {
    if (_multiTouchInGesture || _dragIgnoredByEdge || _dragRejectedAsVertical) {
      return;
    }
    if (_deferredDragDx case final dx?) {
      _deferredDragDx = dx + details.delta.dx;
      return;
    }
    if (!_draggingPage) return;
    _dragDx += details.delta.dx;
    if (details.delta.dx.abs() > 0.2) {
      _dragLastDeltaX = details.delta.dx;
    }
    if (_turnDirection == 0) {
      final absDx = math.max(_dragDx.abs(), _pointerTotalDx.abs());
      final absDy = _pointerTotalDy.abs();
      if (absDy > 10.0 && absDx < absDy * _dragHorizontalBias) {
        _dragRejectedAsVertical = true;
        _draggingPage = false;
        _dragOrigin = null;
        return;
      }
      if (absDx >= _dragLockMinDx && absDx >= absDy * _dragHorizontalBias) {
        final effectiveDx = _dragDx.abs() >= 1.0 ? _dragDx : _pointerTotalDx;
        final dir = effectiveDx < 0 ? 1 : -1;
        _turnDirection = dir;
        final plan = _computeEpubPagePlan(dir);
        if (plan == null && !_hasAdjacentChapter(dir)) {
          _dragEdgeBounce = true;
          _disposeTurnSnapshot();
        } else if (!_turnNoAnim) {
          // Capture before changing the page, but only after a valid turn.
          _turnSnapshot = _captureCurrentPageSnapshot();
          _prepareTargetPageForDrag(dir, plan);
          if (_activeTurnNeedsTargetSnapshot) {
            _scheduleTargetSnapshotCapture(pendingMove: _dragChapterChange);
          }
        }
        _updateState(() {});
      }
    }
    if (_turnDirection == 0) return;
    if (_dragEdgeBounce && !_turnNoAnim) {
      final clampedBounce = (_dragDx * 0.16).clamp(-48.0, 48.0);
      _dragDx = clampedBounce / 0.16;
      _turnAnim.value = clampedBounce.abs() / 48;
      return;
    }
    // 松手时沿用最后一帧的卷页位置，避免重复推算起点。
    if (!_turnNoAnim && _activeTurnStyle == EpubPageTurnStyle.curl) {
      _curlDrag = EpubCurlGeometry.dragPoints(
        viewport,
        _turnTouchStart!,
        details.localPosition,
        isForward: _turnDirection > 0,
      );
      _turnRepaint.value++;
    }
    final raw = -_turnDirection * _dragDx;
    _turnAnim.value = (raw / viewport.width).clamp(0.0, 1.0);
  }

  void _prepareTargetPageForDrag(int direction, InkPageTurnPlan? plan) {
    if (plan != null) {
      _scrollController.jumpTo(plan.targetPixels);
      _syncEpubMetrics();
      return;
    }
    _dragChapterChange = _openChapter(
      _chapterIndex + direction,
      pageTurn: true,
      jumpToLastPage: direction < 0,
      recordProgress: false,
    );
  }

  Future<void> _restoreDragOrigin() async {
    final origin = _dragOrigin;
    if (origin == null || !mounted) return;
    if (origin.chapterIndex != _chapterIndex) {
      await _openChapter(
        origin.chapterIndex,
        pageTurn: true,
        initialFraction: origin.chapterFraction,
        contentPosition: origin.content,
        recordProgress: false,
      );
      return;
    }
    if (_scrollController.hasClients) {
      final pos = _scrollController.position;
      _scrollController.jumpTo(
        origin.scrollPixels.clamp(pos.minScrollExtent, pos.maxScrollExtent),
      );
      _pinnedContent = origin.content;
      _queueContentRestore();
      _syncEpubMetrics();
    }
  }

  void _onPageDragEnd(
    DragEndDetails details,
    double viewportWidth, {
    bool cancelled = false,
  }) {
    if (_deferredDragDx case final dx?) {
      _deferredDragDx = null;
      final velocity = details.primaryVelocity ?? 0.0;
      final absDx = math.max(dx.abs(), _pointerTotalDx.abs());
      final absDy = _pointerTotalDy.abs();
      final horizontalEnough =
          absDx >= _dragLockMinDx && absDx >= absDy * _dragHorizontalBias;
      final direction = dx < 0 ? 1 : -1;
      final sameFinalDir = direction > 0
          ? _dragLastDeltaX <= 0.5
          : _dragLastDeltaX >= -0.5;
      final commitDistance = dx.abs() > viewportWidth * _dragCommitDistanceRatio;
      final commitVelocity =
          -direction * velocity > _dragCommitMinVelocity &&
          absDx >= _dragCommitMinVelocityDx &&
          sameFinalDir;
      if (!cancelled &&
          !_multiTouchInGesture &&
          !_dragIgnoredByEdge &&
          horizontalEnough &&
          (commitDistance || commitVelocity)) {
        _requestPageTurn(direction);
      }
      return;
    }
    if (!_draggingPage) return;
    final dir = _turnDirection;
    final edgeBounce = _dragEdgeBounce;
    final velocity = details.primaryVelocity ?? 0.0;
    final sessionId = _dragSessionId;
    _draggingPage = false;

    if (dir == 0 || edgeBounce) {
      _updateState(_finishOrClearTurnAnimation);
      _drainEpubTurns();
      if (edgeBounce && velocity.abs() > 360) {
        _showTurnBoundary(dir);
      }
      return;
    }

    final netDx = math.max(_dragDx.abs(), _pointerTotalDx.abs());
    final sameFinalDir = dir > 0
        ? _dragLastDeltaX <= 0.5
        : _dragLastDeltaX >= -0.5;
    final commitByVelocity =
        (dir > 0
            ? velocity < -_dragCommitMinVelocity
            : velocity > _dragCommitMinVelocity) &&
        netDx >= _dragCommitMinVelocityDx &&
        sameFinalDir;
    final commitByDistance = _turnAnim.value > _dragCommitDistanceRatio;
    final shouldCommit =
        !cancelled &&
        !_multiTouchInGesture &&
        (commitByVelocity || commitByDistance);

    if (_turnNoAnim) {
      _updateState(_finishOrClearTurnAnimation);
      if (shouldCommit) {
        _requestPageTurn(dir);
      }
      return;
    }

    if (_curlDrag != null) {
      _curlSettlingCommit = shouldCommit;
      _curlSettleStartProgress = _turnAnim.value;
    }

    if (_isEpubPagedMode) _epubTurnPending = true;
    if (shouldCommit) {
      _noteManualTurn();
      final origin = _dragOrigin;
      if (_isEpubPagedMode &&
          origin != null &&
          _dragChapterChange == null &&
          origin.chapterIndex == _chapterIndex &&
          _scrollController.hasClients) {
        _recordPageMove(
          dir,
          origin.scrollPixels,
          _scrollController.position.pixels,
        );
        _syncEpubMetrics();
      }
      if (_isEpubPagedMode) unawaited(_afterEpubLayout(_dragChapterChange));
    } else {
      // 取消预览时，先让未完成的跨章读取失效。
      _openChapterGeneration++;
    }

    final progress = _turnAnim.value;
    final ms = shouldCommit ? 110 + (1 - progress) * 130 : 90 + progress * 120;
    unawaited(
      _turnAnim
          .animateTo(
            shouldCommit ? 1.0 : 0.0,
            duration: Duration(milliseconds: ms.round()),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() async {
            if (!mounted || sessionId != _dragSessionId) return;
            if (!shouldCommit) {
              await _restoreDragOrigin();
              if (!mounted || sessionId != _dragSessionId) return;
              if (_isEpubPagedMode) unawaited(_afterEpubLayout(null));
            }
            _updateState(_finishOrClearTurnAnimation);
            if (shouldCommit) _scheduleProgressSave();
          }),
    );
  }

  void _onPageDragCancel() {
    if (!_draggingPage && _deferredDragDx == null) return;
    _onPageDragEnd(DragEndDetails(), 400.0, cancelled: true);
  }

  void _recordPageMove(int direction, double before, double target) {
    if (direction > 0) {
      _recordEpubPageForward(before);
      return;
    }
    final hadHistory = _epubPageHistory.any((p) => (p - target).abs() <= 1.5);
    _trimEpubPageHistoryTo(target);
    if (_isEpubPagedMode &&
        !hadHistory &&
        target > _scrollController.position.minScrollExtent + 1.0) {
      _scheduleEpubTopSnap(preferDown: false);
    }
  }

  Future<void> _turnPage(int direction, Offset? tapPosition) async {
    _pinnedContent = null;
    if (_engine == null) return;
    _clearPendingScrollTarget();

    // 分页测量会遍历可见的文本和图片，同一次翻页只测量一次。
    final plan = _computeEpubPagePlan(direction);
    if (plan == null && !_hasAdjacentChapter(direction)) {
      _showTurnBoundary(direction);
      return;
    }
    _noteManualTurn();
    if (_turnSnapshot != null || _turnAnim.isAnimating) {
      _finishOrClearTurnAnimation();
    }
    final snapshot = moyueReduceMotionOf(context)
        ? null
        : _captureCurrentPageSnapshot();
    if (plan != null) {
      final before = _scrollController.position.pixels;
      _scrollController.jumpTo(plan.targetPixels);
      _recordPageMove(direction, before, plan.targetPixels);
      _syncEpubMetrics();
      if (!_isEpubPagedMode && context.isInkMode) {
        _pageTurnGuide.show(plan);
      }
    } else {
      final generation = _epubTurnGeneration;
      final target = _chapterIndex + direction;
      await _openChapter(target, jumpToLastPage: direction < 0, pageTurn: true);
      if (!mounted ||
          generation != _epubTurnGeneration ||
          _chapterIndex != target) {
        snapshot?.dispose();
        return;
      }
    }

    if (snapshot != null) {
      _startPageTurnAnimation(
        snapshot,
        direction: direction,
        tapPosition: tapPosition,
      );
    }
  }

  void _handleViewportTapUp(
    TapUpDetails details,
    double viewportWidth,
    double viewportHeight,
  ) {
    if (_lastTapWasMultiTouch) return;
    final settings = _settings.value;
    // Allow left/right tap paging even when the floating toolbars are open,
    // while enforcing edge dead zones and tap crispness to prevent accidental turns.
    if (settings.readingMode == EpubReadingMode.paged &&
        settings.tapToTurnPage) {
      final validTap =
          _lastTapDuration <= _tapMaxDuration &&
          _lastTapMaxDrift <= _tapMaxDrift;
      final x = details.localPosition.dx;
      final y = details.localPosition.dy;
      final padding = MediaQuery.paddingOf(context);
      final rawTopDead = padding.top + (_chromeVisible ? 68.0 : 28.0);
      final rawBottomDead = padding.bottom + (_chromeVisible ? 140.0 : 28.0);
      final maxEachDead = viewportHeight * 0.30;
      final topDead = math.min(rawTopDead, maxEachDead);
      final bottomDead = math.min(rawBottomDead, maxEachDead);
      final insideVerticalBand =
          y >= topDead && y <= viewportHeight - bottomDead;
      final insideHorizontalSafe =
          x >= _tapEdgeDeadZoneX && x <= viewportWidth - _tapEdgeDeadZoneX;

      if (!insideHorizontalSafe || !insideVerticalBand) {
        // Ignore palm/edge touches in the outer dead zones without flipping.
        return;
      }

      final leftHanded = DisplayPreferencesScope.isLeftHandedOf(context);
      final leftZoneRatio = leftHanded
          ? _leftHandedNextZoneRatio
          : _tapTurnZoneRatio;
      final relX = x / math.max(1.0, viewportWidth);
      if (relX < leftZoneRatio) {
        if (validTap) {
          _requestPageTurn(
            leftHanded ? 1 : -1,
            tapPosition: details.localPosition,
          );
        }
        return;
      }
      if (relX > 1.0 - _tapTurnZoneRatio) {
        if (validTap) {
          _requestPageTurn(
            leftHanded ? -1 : 1,
            tapPosition: details.localPosition,
          );
        }
        return;
      }
    }
    _toggleChrome();
  }

  void _prepareTurnShader(EpubPageTurnStyle? style) {
    if (_requestedShader == style) return;
    _requestedShader = style;
    if (style == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _requestedShader == style) {
        unawaited(EpubPageTurnShaders.warmUp(style));
      }
    });
  }
}
