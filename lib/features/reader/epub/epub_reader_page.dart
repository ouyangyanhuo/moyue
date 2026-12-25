import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/display/moyue_responsive.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/features/reader/epub/epub_sheets.dart';
import 'package:moyue_application/features/reader/epub/epub_scroll_anchors.dart';
import 'package:moyue_application/features/reader/shared/reader_overlay_tone_sampler.dart';
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/book/epub_reader_engine.dart';
import 'package:moyue_application/services/book/epub_book_parser.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/services/reading_progress_service.dart';
import 'package:moyue_application/services/system_share_service.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:moyue_application/widgets/image_lightbox.dart';
import 'package:moyue_application/widgets/ink_page_turn_guide.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';
import 'package:moyue_application/widgets/moyue_floating_glass_motion.dart';
import 'package:moyue_application/widgets/moyue_guide_overlay.dart';
import 'package:moyue_application/widgets/moyue_glass_action_group.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';
import 'package:moyue_application/widgets/reader_top_edge_scrim.dart';
import 'package:moyue_application/widgets/rename_document_dialog.dart';
import 'package:moyue_application/widgets/stable_reader_image.dart';

Future<(Uint8List?, BookIndexData?, String?)> _readEpubOpeningData(
  ReadingDocument document,
) async {
  final storage = MoyueStorageService.instance;
  if (document.folderId != null) {
    final (index, path) = await (
      storage.loadBookIndex(document),
      storage.localBookPath(document),
    ).wait;
    if (path != null && index != null && index.spine.isNotEmpty) {
      return (null, index, path);
    }
    return (await storage.readDocumentBytes(document), index, null);
  }
  return (await storage.readDocumentBytes(document), null, null);
}

Route<void> epubReaderRoute(
  BuildContext context,
  ReadingDocument document, {
  Object? titleHeroTag,
}) {
  final data = _readEpubOpeningData(document);
  // The route can build on the next frame, after a file error has arrived.
  // The reader still observes that error through the original future.
  data.ignore();
  return moyuePageRoute<void>(
    context: context,
    allowSnapshotting: false,
    builder: (_) => EpubReaderPage(
      document: document,
      titleHeroTag: titleHeroTag,
      initialData: data,
    ),
  );
}

class EpubReaderPage extends StatefulWidget {
  const EpubReaderPage({
    required this.document,
    this.titleHeroTag,
    this.initialBytes,
    this.initialIndex,
    this._initialData,
    this.onRenameDocument,
    super.key,
  });

  final ReadingDocument document;
  final Object? titleHeroTag;
  final Uint8List? initialBytes;
  final BookIndexData? initialIndex;
  final Future<(Uint8List?, BookIndexData?, String?)>? _initialData;
  final RenameDocument? onRenameDocument;

  @override
  State<EpubReaderPage> createState() => _EpubReaderPageState();
}

class _EpubReaderPageState extends State<EpubReaderPage>
    with WidgetsBindingObserver, TickerProviderStateMixin, ReaderOverlayToneState {
  final _settings = EpubReaderPreferences.instance.notifier;
  final _imageCache = ReaderImageSessionCache(
    maxEncodedBytes: 24 * 1024 * 1024,
  );
  final _scrollController = ScrollController(keepScrollOffset: false);
  late final _scrollAnchors = EpubScrollAnchors(_queueContentRestore);
  var _epubHtmlKey = GlobalKey<HtmlWidgetState>();
  int _epubPivot = 0;
  int _epubViewportGeneration = 0;

  void _centerEpub(BookChapterContent chapter, String? anchor) {
    _epubPivot = chapter.epubAnchorSections[anchor] ?? 0;
    _epubViewportGeneration++;
    _epubHtmlKey = GlobalKey<HtmlWidgetState>();
  }

  final _pageTurnGuide = InkPageTurnGuideController();

  late ReadingDocument _document = widget.document;
  EpubReaderEngine? _engine;
  BookChapterContent? _chapter;
  List<BookBookmark> _bookmarks = const [];
  bool _loading = true;
  String? _error;

  // Open EPUB with chrome visible by default, matching Markdown reader.
  bool _chromeVisible = true;
  final _chromeVisibleNotifier = ValueNotifier<bool>(true);
  final _chromeBackdrop = ReaderBackdrop();
  final _positionChanges = ValueNotifier<int>(0);
  final _toolbarProgress = ValueNotifier<int>(0);
  final _toolbarTitle = ValueNotifier<String>('');
  final _toolbarPercent = ValueNotifier<int>(-1);
  final _bookmarkUpdates = ValueNotifier<int>(0);
  (int, int, int)? _footerState;
  List<BookBookmark>? _indexedBookmarks;
  final _bookmarksByChapter = <int, List<BookBookmark>>{};
  bool _positionUpdateQueued = false;

  int _chapterIndex = 0;
  int _epubPageIndex = 0;
  int _epubTotalPages = 1;
  final GlobalKey _epubPageClipKey = GlobalKey();
  final List<double> _epubPageHistory = <double>[];
  double _epubTailSpacerHeight = 0.0;
  double _chapterFraction = 0.0;
  double _bookFraction = 0.0;

  bool get _isEpubPagedMode =>
      _settings.value.readingMode == EpubReadingMode.paged;

  RenderEpubPageClipBox? get _epubClipBox =>
      _epubPageClipKey.currentContext?.findRenderObject()
          as RenderEpubPageClipBox?;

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

  // Unified paper-sheet cover page-turn animation + interactive drag state
  final GlobalKey _pageCaptureKey = GlobalKey();
  late final AnimationController _coverTurnAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    value: 0.0,
  );
  ui.Image? _turnSnapshot;
  int _turnDirection = 1; // +1 = next page, -1 = previous page
  bool _turnReduced = false;
  bool _draggingPage = false;
  int _dragDirection = 0;
  double _dragDx = 0.0;
  bool _dragEdgeBounce = false;
  int _dragSessionId = 0;
  final Set<int> _activePointers = <int>{};
  int? _primaryPointerId;
  bool _multiTouchInGesture = false;
  bool _lastTapWasMultiTouch = false;
  DateTime? _pointerDownAt;
  Offset? _pointerDownPos;
  double _pointerTotalDx = 0.0;
  double _pointerTotalDy = 0.0;
  double _pointerMaxDrift = 0.0;
  Duration _lastTapDuration = Duration.zero;
  double _lastTapMaxDrift = 0.0;
  double _dragLastDeltaX = 0.0;
  bool _dragIgnoredByEdge = false;
  bool _dragRejectedAsVertical = false;
  static const double _dragEdgeDeadZone = 20.0;
  static const double _dragLockMinDx = 14.0;
  static const double _dragHorizontalBias = 1.5;
  static const double _dragCommitDistanceRatio = 0.28;
  static const double _dragCommitMinVelocity = 520.0;
  static const double _dragCommitMinVelocityDx = 36.0;
  static const double _tapEdgeDeadZoneX = 14.0;
  static const double _tapTurnZoneRatio = 0.22;
  static const double _leftHandedNextZoneRatio = 0.32;
  static const Duration _tapMaxDuration = Duration(milliseconds: 260);
  static const double _tapMaxDrift = 10.0;
  final _epubTurns = Queue<int>();
  bool _epubTurnPending = false;
  int _epubTurnGeneration = 0;
  int _epubScrollRevision = 0;
  double? _deferredDragDx;
  Future<void>? _dragChapterChange;
  ({
    int chapterIndex,
    double scrollPixels,
    BookContentPosition? content,
    double chapterFraction,
    double bookFraction,
  })?
  _dragOrigin;

  // Multi-frame scroll target anchor so cross-chapter bookmark / progress jumps
  // land accurately even when EPUB HtmlWidget or images finish sizing after frame 1.
  double? _pendingScrollTargetFraction;
  int _pendingScrollTargetGeneration = 0;
  Timer? _pendingScrollSettleTimer;
  bool _applyingPendingScroll = false;
  String? _pendingEpubAnchor;
  bool _applyingEpubAnchor = false;
  BookContentPosition? _pinnedContent;
  bool _contentRestoreQueued = false;
  bool _contentCorrectionPendingLayout = false;
  bool _userScrolling = false;

  // Progress slider live scrubbing + undo-jump anchor
  double? _sliderPreviewFraction;
  double? _lastGlassSliderLocalX;
  double _lastScrubFraction = 0.0;
  int _scrubMotionDirection = 0;
  bool _scrubMotionVertical = false;
  late final AnimationController _scrubSlideAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 125),
    value: 1.0,
  );
  late final AnimationController _scrubRecedeAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
    reverseDuration: const Duration(milliseconds: 210),
  );
  Ticker? _scrollChaseTicker;
  double? _scrubTargetScrollFraction;
  Duration? _lastScrollChaseElapsed;
  Duration? _scrollChaseReleaseElapsed;
  Timer? _scrubThrottleTimer;
  double? _pendingScrubFraction;
  bool _scrubInFlight = false;
  int _openChapterGeneration = 0;
  Timer? _chapterPrefetch;
  ({int chapterIndex, double chapterFraction})? _undoJumpTarget;
  final ValueNotifier<bool> _hasUndoJump = ValueNotifier(false);
  int _turnsSinceJump = 0;

  bool _showEpubGuide = false;
  bool _epubGuideChecked = false;

  late final ReadingProgressSession _progressSession = ReadingProgressSession(
    widget.document.id,
    ReadingProgressService.instance,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_onScrollChanged);
    _settings.addListener(_onSettingsChanged);
    unawaited(_bootstrap());
  }

  @override
  void dispose() {
    _scrubThrottleTimer?.cancel();
    _stopScrollChase();
    _scrollChaseTicker?.dispose();
    _scrollChaseTicker = null;
    _scrubSlideAnim.dispose();
    _scrubRecedeAnim.dispose();
    _pendingScrollSettleTimer?.cancel();
    _chapterPrefetch?.cancel();
    _flushProgressNow();
    _progressSession.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _scrollController.removeListener(_onScrollChanged);
    _scrollController.dispose();
    _toolbarProgress.dispose();
    _toolbarTitle.dispose();
    _toolbarPercent.dispose();
    _bookmarkUpdates.dispose();
    _hasUndoJump.dispose();
    _pageTurnGuide.dispose();
    _disposeTurnSnapshot();
    _coverTurnAnim.dispose();
    _chromeVisibleNotifier.dispose();
    _chromeBackdrop.dispose();
    _positionChanges.dispose();
    _settings.removeListener(_onSettingsChanged);
    _engine?.dispose();
    _imageCache.clear();
    super.dispose();
  }

  void _disposeTurnSnapshot() {
    _turnSnapshot?.dispose();
    _turnSnapshot = null;
  }

  void _clearPendingScrollTarget() {
    _pendingScrollSettleTimer?.cancel();
    _pendingScrollSettleTimer = null;
    _pendingScrollTargetFraction = null;
  }

  Future<void> _maybeShowEpubGuide() async {
    if (_epubGuideChecked || !mounted) return;
    _epubGuideChecked = true;
    final shouldShow = await MoyueGuidePreferences.shouldShowEpubGuide();
    if (!shouldShow || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      setState(() => _showEpubGuide = true);
    });
  }

  void _dismissEpubGuide() {
    if (!_showEpubGuide) return;
    setState(() => _showEpubGuide = false);
    unawaited(MoyueGuidePreferences.markEpubGuideSeen());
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

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _flushProgressNow();
    }
  }

  bool get _isChinese => Localizations.localeOf(context).languageCode == 'zh';

  Future<void> _bootstrap() async {
    try {
      final hasStorageRecord =
          _document.folderId != null && widget.initialBytes == null;
      final dataFuture =
          widget._initialData ??
          (widget.initialBytes != null
              ? Future<(Uint8List?, BookIndexData?, String?)>.value((
                  widget.initialBytes,
                  widget.initialIndex,
                  null,
                ))
              : _readEpubOpeningData(_document));
      final progressFuture = ReadingProgressService.instance.read(
        _document.id,
        reuseRecent: true,
      );
      final bookmarksFuture = hasStorageRecord
          ? MoyueStorageService.instance
                .loadBookBookmarks(_document.id)
                .catchError((Object _) => const <BookBookmark>[])
          : Future<List<BookBookmark>>.value(const <BookBookmark>[]);

      final ((bytes, savedIndex, epubPath), _) = await (
        dataFuture,
        EpubReaderPreferences.instance.load(),
      ).wait;
      final storage = MoyueStorageService.instance;
      final engine = epubPath != null
          ? EpubReaderEngine.openLocalEpub(
              savedIndex!,
              epubPath,
              cache: storage.readerCache,
            )
          : await EpubReaderEngine.open(
              document: _document,
              rawBytes: bytes!,
              existingIndex: widget.initialIndex ?? savedIndex,
            );
      if (!mounted) {
        engine.dispose();
        return;
      }
      final savedProgress = await progressFuture;
      if (!mounted) {
        engine.dispose();
        return;
      }
      _engine = engine;
      unawaited(
        bookmarksFuture.then((bookmarks) {
          if (!mounted || bookmarks.isEmpty) return;
          setState(() {
            final byId = {for (final item in bookmarks) item.id: item};
            for (final item in _bookmarks) {
              byId[item.id] = item;
            }
            _bookmarks = byId.values.toList();
          });
        }),
      );

      var startChapter = 0;
      var startFraction = 0.0;
      if (savedProgress != null) {
        if (savedProgress.sectionIndex != null) {
          startChapter = savedProgress.sectionIndex!.clamp(
            0,
            math.max(0, engine.chapterCount - 1),
          );
          if (savedProgress.extent > 0) {
            startFraction = (savedProgress.offset / savedProgress.extent).clamp(
              0.0,
              1.0,
            );
          }
        } else if (savedProgress.fraction > 0) {
          final located = engine.index.locateFraction(savedProgress.fraction);
          startChapter = located.chapterIndex;
          startFraction = located.chapterFraction;
        }
      }

      await _openChapter(
        startChapter,
        initialFraction: startFraction,
        recordProgress: false,
        contentPosition: BookContentPosition.decode(
          savedProgress?.sectionAnchor,
        ),
      );
      if (mounted) {
        setState(() => _loading = false);
        unawaited(_maybeShowEpubGuide());
      }
    } on Object catch (error, stack) {
      logMoyueFailure('Open book', error, stack);
      if (mounted) {
        setState(() {
          _loading = false;
          _error = documentFailureMessage(context, error);
        });
      }
    }
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    _resetEpubTurns();
    final content = _visibleContentPosition();
    final chapter = _chapter;
    _epubPageHistory.clear();
    if (chapter != null && content != null) {
      _pinnedContent = content;
      _pendingEpubAnchor = content.blockId;
      if (chapter.epubSections.isNotEmpty) {
        _centerEpub(chapter, content.blockId);
      }
    }
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_restoreBookViewport()) return;
      if (_pendingScrollTargetFraction != null) {
        _applyPendingScrollTarget();
      } else {
        _syncEpubMetrics();
      }
    });
  }

  Future<void> _openChapter(
    int index, {
    bool pageTurn = false,
    double initialFraction = 0.0,
    bool jumpToLastPage = false,
    bool recordProgress = true,
    String? epubAnchor,
    BookContentPosition? contentPosition,
  }) async {
    final engine = _engine;
    if (engine == null || engine.chapterCount == 0) return;
    if (!pageTurn) _resetEpubTurns();
    final generation = ++_openChapterGeneration;
    _chapterPrefetch?.cancel();
    _clearPendingScrollTarget();
    _pendingEpubAnchor = epubAnchor;
    _pinnedContent = null;
    _userScrolling = false;
    final clamped = index.clamp(0, engine.chapterCount - 1);
    final sameChapter = clamped == _chapterIndex && _chapter != null;
    final resolvedFraction = jumpToLastPage ? 1.0 : initialFraction.clamp(0.0, 1.0);

    // Fast in-chapter jump (e.g. clicking a bookmark or dragging the progress
    // slider in a single-chapter / multi-page book).
    if (sameChapter) {
      _pageTurnGuide.clear();
      if (epubAnchor != null) {
        if (_chapter!.epubAnchorSections.containsKey(epubAnchor)) {
          setState(() => _centerEpub(_chapter!, epubAnchor));
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && generation == _openChapterGeneration) {
              unawaited(_applyPendingEpubAnchor());
            }
          });
          return;
        }
        await _applyPendingEpubAnchor();
        return;
      }
      if (_pinBookmark(contentPosition, _chapter!)) {
        setState(() {});
        _queueContentRestore();
        if (_pendingEpubAnchor != null) {
          unawaited(_applyPendingEpubAnchor());
        }
        return;
      }

      final bookFrac = engine.index.bookFractionFor(
        chapterIndex: clamped,
        chapterFraction: resolvedFraction,
      );
      _chapterFraction = resolvedFraction;
      _bookFraction = bookFrac;
      _notifyReadingPosition();
      if (_scrollController.hasClients) {
        final scroll = _scrollController.position;
        final effMax = _effectiveMaxScrollExtent(scroll);
        if (effMax > scroll.minScrollExtent) {
          _epubPageHistory.clear();
          final target = _pixelsAtFraction(scroll, resolvedFraction);
          _applyingPendingScroll = true;
          try {
            _scrollController.jumpTo(target);
          } finally {
            _applyingPendingScroll = false;
          }
          if (_isEpubPagedMode && resolvedFraction > 0.0) {
            _scheduleEpubTopSnap(preferDown: jumpToLastPage);
          }
          _syncEpubMetrics();
        } else if (jumpToLastPage || resolvedFraction > 0) {
          _armPendingScrollTarget(resolvedFraction, generation);
        }
      } else if (jumpToLastPage || resolvedFraction > 0) {
        _armPendingScrollTarget(resolvedFraction, generation);
      }
      if (recordProgress) _scheduleProgressSave();
      return;
    }

    final BookChapterContent chapter;
    try {
      chapter = await engine.loadChapter(clamped);
    } on Object catch (error, stack) {
      if (!mounted || generation != _openChapterGeneration) return;
      if (_chapter == null) rethrow;
      _pendingEpubAnchor = null;
      logMoyueFailure('Load book chapter', error, stack);
      showMoyueSnackBar(context, documentFailureMessage(context, error));
      return;
    }
    if (!mounted || generation != _openChapterGeneration) return;

    _pageTurnGuide.clear();
    _epubPageHistory.clear();
    _centerEpub(chapter, epubAnchor ?? contentPosition?.blockId);
    final pinned = _pinBookmark(contentPosition, chapter);
    if (!pinned && resolvedFraction > 0) {
      _armPendingScrollTarget(resolvedFraction, generation);
    }
    setState(() {
      _chapterIndex = clamped;
      _chapter = chapter;
      _epubPageIndex = 0;
      _epubTotalPages = 1;
      _chapterFraction = resolvedFraction;
      _bookFraction = engine.index.bookFractionFor(
        chapterIndex: clamped,
        chapterFraction: resolvedFraction,
      );
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _openChapterGeneration) return;
      _chapterPrefetch = Timer(const Duration(milliseconds: 140), () {
        if (mounted && generation == _openChapterGeneration) {
          engine.prefetchAdjacent(clamped);
        }
      });
      if (_restoreContentPosition()) return;
      if (_pendingEpubAnchor != null) {
        unawaited(_applyPendingEpubAnchor());
      } else if (_pendingScrollTargetFraction != null) {
        _applyPendingScrollTarget();
      } else if (_scrollController.hasClients && !pinned) {
        _scrollController.jumpTo(_scrollController.position.minScrollExtent);
        _syncEpubMetrics();
      }
    });

    if (recordProgress) _scheduleProgressSave();
  }

  bool _pinBookmark(
    BookContentPosition? position,
    BookChapterContent chapter,
  ) {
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

    final inkMode = MoyueMotion.isInkModeOf(context);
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
    final ticker = _scrollChaseTicker ??= createTicker(_onScrollChaseTick);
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
    if (!fromTap &&
        !MoyueMotion.isInkModeOf(context) &&
        !moyueReduceMotionOf(context)) {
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
      ).then((_) {
        if (mounted && located.chapterIndex != prevChapter) {
          _triggerScrubContentTransition(
            direction: chapterDir,
            vertical: isVertical,
          );
        }
      }).whenComplete(() {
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
        !MoyueMotion.isInkModeOf(context) &&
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

  // EPUB 插图可能独立重绘，翻页时截取当前帧。
  ui.Image? _captureCurrentPageSnapshot() {
    final ctx = _pageCaptureKey.currentContext;
    final layer = ctx?.findRenderObject();
    if (layer is! RenderRepaintBoundary || !layer.hasSize || layer.size.isEmpty) {
      return null;
    }
    final ratio = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.5);
    final scale = math.min(ratio, math.sqrt(1500000 / layer.size.width / layer.size.height));
    try {
      return layer.toImageSync(pixelRatio: scale);
    } on Object {
      return null;
    }
  }

  void _finishOrClearTurnAnimation() {
    _coverTurnAnim.stop();
    _coverTurnAnim.value = 0.0;
    _draggingPage = false;
    _dragDirection = 0;
    _dragDx = 0.0;
    _dragEdgeBounce = false;
    _dragOrigin = null;
    _disposeTurnSnapshot();
  }

  void _startCoverTurnAnimation(
    ui.Image? snapshot, {
    required int direction,
    required bool reduced,
  }) {
    if (snapshot == null || !mounted) {
      snapshot?.dispose();
      return;
    }
    _disposeTurnSnapshot();
    _turnSnapshot = snapshot;
    _turnDirection = direction >= 0 ? 1 : -1;
    _turnReduced = reduced;
    _dragEdgeBounce = false;
    _dragDx = 0.0;
    _coverTurnAnim.value = 0.0;
    setState(() {});
    final duration = reduced
        ? MoyueMotion.reducedFade
        : const Duration(milliseconds: 260);
    unawaited(
      _coverTurnAnim
          .animateTo(1.0, duration: duration, curve: Curves.easeOutCubic)
          .whenComplete(() {
            if (!mounted) return;
            if (identical(_turnSnapshot, snapshot)) {
              setState(() {
                _disposeTurnSnapshot();
                _coverTurnAnim.value = 0.0;
              });
            }
          }),
    );
  }

  double get _epubTextScale =>
      (_settings.value.fontSize / 17.0).clamp(0.8, 1.5);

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
      final avgStep = (measuredClip >= viewport * 0.68 && measuredClip <= viewport)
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
        final target = (historyTarget ?? (pos.pixels - math.max(96.0, viewport - 28.0)))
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

  bool _canTurnInDirection(int direction) {
    final engine = _engine;
    if (engine == null || engine.chapterCount == 0) return false;
    if (_computeEpubPagePlan(direction) != null) return true;
    return direction > 0
        ? _chapterIndex + 1 < engine.chapterCount
        : _chapterIndex > 0;
  }

  bool _reduceCoverTurnOf(BuildContext context) {
    final display = DisplayPreferencesScope.maybeOf(context);
    if (display != null) {
      // Ink Mode intentionally keeps the tactile cover page-turn animation;
      // only honor an explicit user reduce-motion setting outside Ink Mode.
      return !display.isInkMode && display.reduceMotion;
    }
    return MediaQuery.disableAnimationsOf(context);
  }

  void _resetEpubTurns() {
    if (_epubTurnPending || _draggingPage) _openChapterGeneration++;
    _epubTurnGeneration++;
    _epubTurns.clear();
    _epubTurnPending = false;
    _deferredDragDx = null;
    _dragChapterChange = null;
    if (_draggingPage || _turnSnapshot != null || _coverTurnAnim.isAnimating) {
      _dragSessionId++;
      _finishOrClearTurnAnimation();
    }
  }

  void _requestPageTurn(int direction) {
    if (!_isEpubPagedMode) {
      unawaited(direction > 0 ? _turnNextPage() : _turnPreviousPage());
      return;
    }
    _epubTurns.addLast(direction);
    _drainEpubTurns();
  }

  void _drainEpubTurns() {
    if (_epubTurnPending || _draggingPage || _epubTurns.isEmpty) return;
    final direction = _epubTurns.removeFirst();
    _epubTurnPending = true;
    _pendingEpubAnchor = null;
    unawaited(_afterEpubLayout(
      direction > 0 ? _turnNextPage() : _turnPreviousPage(),
    ));
  }

  // jumpTo updates pixels synchronously, but the line and image boxes still
  // belong to the previous page until layout. Chapter entry and top snapping
  // can each move the viewport again in a post-frame callback. Wait for the
  // actual geometry, independently of the duration of the cover animation.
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
    if (_turnSnapshot != null || _coverTurnAnim.isAnimating) {
      setState(_finishOrClearTurnAnimation);
    }
    _dragSessionId++;
    _dragOrigin = (
      chapterIndex: _chapterIndex,
      content: _visibleContentPosition(),
      scrollPixels: _scrollController.hasClients
          ? _scrollController.position.pixels
          : 0.0,
      chapterFraction: _chapterFraction,
      bookFraction: _bookFraction,
    );
    _pinnedContent = null;
    _turnReduced = _reduceCoverTurnOf(context);
    _draggingPage = true;
    _dragDirection = 0;
    _dragDx = 0.0;
    _dragEdgeBounce = false;
    _coverTurnAnim.value = 0.0;
  }

  void _onPageDragUpdate(DragUpdateDetails details, double viewportWidth) {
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
    if (_dragDirection == 0) {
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
        _dragDirection = dir;
        _turnDirection = dir;
        if (!_canTurnInDirection(dir)) {
          _dragEdgeBounce = true;
          _disposeTurnSnapshot();
        } else {
          // Capture before changing the page, but only after a valid turn.
          _turnSnapshot = _captureCurrentPageSnapshot();
          _prepareTargetPageForDrag(dir);
        }
        setState(() {});
      }
    }
    if (_dragDirection == 0) return;
    if (_dragEdgeBounce) {
      final clampedBounce = (_dragDx * 0.16).clamp(-48.0, 48.0);
      _dragDx = clampedBounce / 0.16;
      _coverTurnAnim.value = clampedBounce.abs() / 48;
      return;
    }
    final raw = _dragDirection > 0 ? -_dragDx : _dragDx;
    _coverTurnAnim.value = (raw / math.max(1.0, viewportWidth)).clamp(0.0, 1.0);
  }

  void _prepareTargetPageForDrag(int direction) {
    final engine = _engine;
    if (engine == null) return;
    final plan = _computeEpubPagePlan(direction);
    if (plan != null && _scrollController.hasClients) {
      _scrollController.jumpTo(plan.targetPixels);
      _syncEpubMetrics();
      return;
    }
    final target = _chapterIndex + direction;
    if (target >= 0 && target < engine.chapterCount) {
      _dragChapterChange = _openChapter(
        target,
        pageTurn: true,
        jumpToLastPage: direction < 0,
        recordProgress: false,
      );
    }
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
    final dir = _dragDirection;
    final edgeBounce = _dragEdgeBounce;
    final velocity = details.primaryVelocity ?? 0.0;
    final sessionId = _dragSessionId;
    _draggingPage = false;

    if (dir == 0 || edgeBounce) {
      setState(() {
        _dragEdgeBounce = false;
        _dragDx = 0.0;
        _dragDirection = 0;
        _dragOrigin = null;
        _disposeTurnSnapshot();
      });
      _drainEpubTurns();
      if (edgeBounce && velocity.abs() > 360) {
        showMoyueSnackBar(
          context,
          dir > 0
              ? (_isChinese ? '已读至全书末尾' : 'End of book')
              : (_isChinese ? '已是第一页' : 'First page'),
        );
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
    final commitByDistance = _coverTurnAnim.value > _dragCommitDistanceRatio;
    final shouldCommit =
        !cancelled && !_multiTouchInGesture && (commitByVelocity || commitByDistance);

    if (_isEpubPagedMode) _epubTurnPending = true;
    if (shouldCommit) {
      _noteManualTurn();
      final origin = _dragOrigin;
      if (_isEpubPagedMode &&
          origin != null &&
          _dragChapterChange == null &&
          origin.chapterIndex == _chapterIndex &&
          _scrollController.hasClients) {
        final current = _scrollController.position.pixels;
        if (dir > 0) {
          _recordEpubPageForward(origin.scrollPixels);
        } else {
          final hadHistory = _epubPageHistory.any(
            (p) => (p - current).abs() <= 1.5,
          );
          _trimEpubPageHistoryTo(current);
          if (!hadHistory && current > _scrollController.position.minScrollExtent + 1.0) {
            _scheduleEpubTopSnap(preferDown: false);
          }
        }
        _syncEpubMetrics();
      }
      if (_isEpubPagedMode) unawaited(_afterEpubLayout(_dragChapterChange));
      final remaining = (1.0 - _coverTurnAnim.value).clamp(0.0, 1.0);
      final ms = (110 + remaining * 130).round();
      unawaited(
        _coverTurnAnim
            .animateTo(
              1.0,
              duration: Duration(milliseconds: ms),
              curve: Curves.easeOutCubic,
            )
            .whenComplete(() {
              if (!mounted || sessionId != _dragSessionId) return;
              setState(() {
                _disposeTurnSnapshot();
                _coverTurnAnim.value = 0.0;
                _dragDirection = 0;
                _dragDx = 0.0;
                _dragOrigin = null;
              });
              _scheduleProgressSave();
            }),
      );
    } else {
      // Invalidate a speculative chapter read before the reverse animation.
      _openChapterGeneration++;
      final elapsed = _coverTurnAnim.value.clamp(0.0, 1.0);
      final ms = (90 + elapsed * 120).round();
      unawaited(
        _coverTurnAnim
            .animateTo(
              0.0,
              duration: Duration(milliseconds: ms),
              curve: Curves.easeOutCubic,
            )
            .whenComplete(() async {
              if (!mounted || sessionId != _dragSessionId) return;
              await _restoreDragOrigin();
              if (!mounted || sessionId != _dragSessionId) return;
              if (_isEpubPagedMode) unawaited(_afterEpubLayout(null));
              setState(() {
                _disposeTurnSnapshot();
                _coverTurnAnim.value = 0.0;
                _dragDirection = 0;
                _dragDx = 0.0;
                _dragOrigin = null;
              });
            }),
      );
    }
  }

  void _onPageDragCancel() {
    if (!_draggingPage && _deferredDragDx == null) return;
    _onPageDragEnd(DragEndDetails(), 400.0, cancelled: true);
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

  void _toggleChrome() {
    setState(() {
      _chromeVisible = !_chromeVisible;
      _chromeVisibleNotifier.value = _chromeVisible;
      _sliderPreviewFraction = null;
    });
  }

  Future<void> _turnPreviousPage() async {
    _pinnedContent = null;
    final engine = _engine;
    if (engine == null) return;
    _clearPendingScrollTarget();
    if (!_canTurnInDirection(-1)) {
      showMoyueSnackBar(context, _isChinese ? '已是第一页' : 'First page');
      return;
    }
    _noteManualTurn();
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = _reduceCoverTurnOf(context);
    if (_turnSnapshot != null || _coverTurnAnim.isAnimating) {
      _finishOrClearTurnAnimation();
    }
    final snapshot = _captureCurrentPageSnapshot();

    final plan = _computeEpubPagePlan(-1);
    if (plan != null && _scrollController.hasClients) {
      final hadHistory = _epubPageHistory.any(
        (p) => (p - plan.targetPixels).abs() <= 1.5,
      );
      _trimEpubPageHistoryTo(plan.targetPixels);
      _scrollController.jumpTo(plan.targetPixels);
      if (_isEpubPagedMode &&
          !hadHistory &&
          plan.targetPixels > _scrollController.position.minScrollExtent + 1.0) {
        _scheduleEpubTopSnap(preferDown: false);
      }
      _syncEpubMetrics();
      if (inkMode && !_isEpubPagedMode) _pageTurnGuide.show(plan);
      if (mounted) {
        _startCoverTurnAnimation(snapshot, direction: -1, reduced: reduced);
      } else {
        snapshot?.dispose();
      }
      return;
    }
    if (_chapterIndex > 0) {
      final generation = _epubTurnGeneration;
      final target = _chapterIndex - 1;
      await _openChapter(target, jumpToLastPage: true, pageTurn: true);
      if (mounted && generation == _epubTurnGeneration && _chapterIndex == target) {
        _startCoverTurnAnimation(snapshot, direction: -1, reduced: reduced);
      } else {
        snapshot?.dispose();
      }
    } else {
      snapshot?.dispose();
    }
  }

  Future<void> _turnNextPage() async {
    _pinnedContent = null;
    final engine = _engine;
    if (engine == null) return;
    _clearPendingScrollTarget();
    if (!_canTurnInDirection(1)) {
      showMoyueSnackBar(context, _isChinese ? '已读至全书末尾' : 'End of book');
      return;
    }
    _noteManualTurn();
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = _reduceCoverTurnOf(context);
    if (_turnSnapshot != null || _coverTurnAnim.isAnimating) {
      _finishOrClearTurnAnimation();
    }
    final snapshot = _captureCurrentPageSnapshot();

    final plan = _computeEpubPagePlan(1);
    if (plan != null && _scrollController.hasClients) {
      final beforePixels = _scrollController.position.pixels;
      _recordEpubPageForward(beforePixels);
      _scrollController.jumpTo(plan.targetPixels);
      _syncEpubMetrics();
      if (inkMode && !_isEpubPagedMode) _pageTurnGuide.show(plan);
      if (mounted) {
        _startCoverTurnAnimation(snapshot, direction: 1, reduced: reduced);
      } else {
        snapshot?.dispose();
      }
      return;
    }
    if (_chapterIndex + 1 < engine.chapterCount) {
      final generation = _epubTurnGeneration;
      final target = _chapterIndex + 1;
      await _openChapter(target, pageTurn: true);
      if (mounted && generation == _epubTurnGeneration && _chapterIndex == target) {
        _startCoverTurnAnimation(snapshot, direction: 1, reduced: reduced);
      } else {
        snapshot?.dispose();
      }
    } else {
      snapshot?.dispose();
    }
  }

  int _currentBookmarkAnchorOffset() {
    // EPUB 书签使用万分比保存章内位置。
    double fraction = _chapterFraction;
    if (_scrollController.hasClients) {
      final pos = _scrollController.position;
      if (pos.maxScrollExtent > pos.minScrollExtent) {
        fraction = _scrollFraction(pos);
      }
    }
    return (fraction * 10000).round().clamp(0, 10000);
  }

  BookBookmark? _matchingCurrentBookmark([BookContentPosition? content]) {
    final anchor = _currentBookmarkAnchorOffset();
    const tolerance = 180;
    content ??= _pinnedContent;
    if (!identical(_bookmarks, _indexedBookmarks)) {
      _indexedBookmarks = _bookmarks;
      _bookmarksByChapter.clear();
      for (final bm in _bookmarks) {
        (_bookmarksByChapter[bm.chapterIndex] ??= []).add(bm);
      }
    }
    for (final bm
        in _bookmarksByChapter[_chapterIndex] ?? const <BookBookmark>[]) {
      final saved = bm.contentPosition;
      if (saved != null && content != null) {
        if (saved.blockId != content.blockId) continue;
        if (saved.imageFraction != null || content.imageFraction != null) {
          // Different pages of the same illustration all have text offset 0.
          final delta =
              (saved.imageFraction ?? 0) - (content.imageFraction ?? 0);
          if (delta.abs() < 0.00001) return bm;
        } else if ((saved.textOffset - content.textOffset).abs() <= 40) {
          return bm;
        }
      } else if ((bm.charOffset - anchor).abs() <= tolerance) {
        return bm;
      }
    }
    return null;
  }

  String _currentExcerpt() => _scrollAnchors.excerpt(_visibleContentPosition());

  Future<void> _toggleBookmark() async {
    final contentPosition = _visibleContentPosition();
    final existing = _matchingCurrentBookmark(contentPosition);
    final hasStorageRecord = _document.folderId != null;
    if (existing != null) {
      if (hasStorageRecord) {
        try {
          await MoyueStorageService.instance.deleteBookBookmark(existing.id);
        } on Object {
          // Allow in-memory removal when running standalone widget tests.
        }
      }
      if (!mounted) return;
      setState(() {
        _bookmarks = _bookmarks.where((b) => b.id != existing.id).toList();
      });
      showMoyueSnackBar(context, _isChinese ? '已移除书签' : 'Bookmark removed');
      return;
    }

    final chapterTitle = _currentChapterTitle();
    final excerpt = _currentExcerpt();
    final anchorOffset = _currentBookmarkAnchorOffset();
    BookBookmark created;
    if (hasStorageRecord) {
      try {
        created = await MoyueStorageService.instance.addBookBookmark(
          documentId: _document.id,
          chapterIndex: _chapterIndex,
          charOffset: anchorOffset,
          fraction: _bookFraction,
          chapterTitle: chapterTitle,
          excerpt: excerpt,
          contentPosition: contentPosition,
        );
      } on Object {
        created = BookBookmark(
          id: 'mem-${DateTime.now().microsecondsSinceEpoch}',
          documentId: _document.id,
          chapterIndex: _chapterIndex,
          charOffset: anchorOffset,
          fraction: _bookFraction,
          chapterTitle: chapterTitle,
          excerpt: excerpt,
          createdAt: DateTime.now(),
          contentPosition: contentPosition,
        );
      }
    } else {
      created = BookBookmark(
        id: 'mem-${DateTime.now().microsecondsSinceEpoch}',
        documentId: _document.id,
        chapterIndex: _chapterIndex,
        charOffset: anchorOffset,
        fraction: _bookFraction,
        chapterTitle: chapterTitle,
        excerpt: excerpt,
        createdAt: DateTime.now(),
        contentPosition: contentPosition,
      );
    }
    if (!mounted) return;
    setState(() => _bookmarks = [created, ..._bookmarks]);
    showMoyueSnackBar(context, _isChinese ? '已添加书签' : 'Bookmark added');
  }

  Future<void> _openTocSheet() async {
    final engine = _engine;
    if (engine == null) return;
    final selection = await showEpubTocAndBookmarksSheet(
      context: context,
      index: engine.index,
      currentChapterIndex: _chapterIndex,
      bookmarks: _bookmarks,
      onDeleteBookmark: (bm) async {
        if (_document.folderId != null) {
          try {
            await MoyueStorageService.instance.deleteBookBookmark(bm.id);
          } on Object {
            // Ignore in standalone tests.
          }
        }
        if (mounted) {
          setState(() {
            _bookmarks = _bookmarks.where((item) => item.id != bm.id).toList();
          });
        }
      },
    );
    if (!mounted || selection == null) return;
    _recordJumpOrigin();
    switch (selection) {
      case EpubTocSelection(:final entry):
        await _openChapter(
          entry.chapterIndex,
          epubAnchor: _decodeEpubAnchor(entry.anchor),
        );
      case EpubBookmarkSelection(:final bookmark):
        await _openChapter(
          bookmark.chapterIndex,
          initialFraction: (bookmark.charOffset / 10000.0).clamp(0.0, 1.0),
          contentPosition: bookmark.contentPosition,
        );
    }
  }

  Future<void> _openTypographySheet() async {
    await showEpubTypographySheet(
      context: context,
      settingsListenable: _settings,
      onSettingsChanged: (next) =>
          unawaited(EpubReaderPreferences.instance.update(next)),
    );
  }

  Future<void> _openEpubDetails() async {
    final action = await showEpubDetailsSheet(
      context: context,
      document: _document,
      index: _engine?.index,
      progressFraction: _bookFraction,
      canRename: _document.folderId != null,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case EpubDetailsAction.rename:
        await _renameCurrentDocument();
      case EpubDetailsAction.exportOriginal:
        await _exportOriginal();
    }
  }

  Future<void> _renameCurrentDocument() async {
    if (_document.folderId == null) return;
    final renamed = await renameReadingDocument(
      context,
      _document,
      rename: widget.onRenameDocument,
    );
    if (mounted && renamed != null) setState(() => _document = renamed);
  }

  Future<void> _exportOriginal() async {
    try {
      await SystemShareService.shareDocument(context, _document);
    } on Object catch (error, stack) {
      logMoyueFailure('Export book', error, stack);
      if (mounted) {
        showMoyueSnackBar(context, documentFailureMessage(context, error));
      }
    }
  }

  String _currentChapterTitle() {
    final engine = _engine;
    if (engine == null || engine.index.spine.isEmpty) {
      return _document.title;
    }
    final idx = _chapterIndex.clamp(0, engine.index.spine.length - 1);
    return engine.index.spine[idx].title;
  }

  String _chapterTitleForFraction(double fraction) {
    final engine = _engine;
    if (engine == null || engine.index.spine.isEmpty) {
      return _document.title;
    }
    final located = engine.index.locateFraction(fraction);
    final chapterTitle = engine.index.spine[located.chapterIndex].title;
    // For single-chapter multi-page books, also show the target page preview!
    if (engine.chapterCount == 1 &&
        _settings.value.readingMode == EpubReadingMode.paged) {
      final totalPages = math.max(1, _epubTotalPages);
      if (totalPages > 1) {
        final targetPage = (fraction.clamp(0.0, 1.0) * (totalPages - 1))
            .round()
            .clamp(0, totalPages - 1);
        return '$chapterTitle  ${targetPage + 1} / $totalPages';
      }
    }
    return chapterTitle;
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
      final insideVerticalBand = y >= topDead && y <= viewportHeight - bottomDead;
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
        if (validTap) _requestPageTurn(leftHanded ? 1 : -1);
        return;
      }
      if (relX > 1.0 - _tapTurnZoneRatio) {
        if (validTap) _requestPageTurn(leftHanded ? -1 : 1);
        return;
      }
    }
    _toggleChrome();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    final settings = _settings.value;
    final padding = MediaQuery.paddingOf(context);
    final viewportSize = MediaQuery.sizeOf(context);
    final layout = MoyueLayoutMetrics.of(context);
    final effectiveHorizontalPadding =
        MoyueLayoutMetrics.centeredHorizontalInset(
          viewportWidth: viewportSize.width,
          maxWidth: layout.readingMaxWidth,
          minInset: settings.horizontalPadding,
        );
    final zh = _isChinese;
    final fallbackBrightness = ThemeData.estimateBrightnessForColor(
      colors.surface,
    );

    final bodyStyle = (theme.textTheme.bodyLarge ?? const TextStyle()).copyWith(
      fontSize: settings.fontSize,
      height: settings.lineHeight,
      color: colors.onSurface,
      letterSpacing: 0.15,
    );
    final titleStyle = (theme.textTheme.titleLarge ?? const TextStyle())
        .copyWith(
          fontSize: (settings.fontSize + 3.5).clamp(18.0, 30.0),
          fontWeight: FontWeight.w600,
          height: 1.38,
          color: colors.onSurface,
        );

    final topInset = padding.top;
    final bottomInset = padding.bottom;
    final chromeShowDuration = inkMode
        ? Duration.zero
        : reduced
        ? MoyueMotion.reducedFade
        : MoyueMotion.duration(context, const Duration(milliseconds: 240));
    final chromeHideDuration = inkMode
        ? Duration.zero
        : reduced
        ? MoyueMotion.reducedFade
        : MoyueMotion.duration(context, const Duration(milliseconds: 200));

    final canCoverDrag =
        !_loading &&
        _error == null &&
        settings.readingMode == EpubReadingMode.paged;
    final isDark = theme.brightness == Brightness.dark;

    final pageSurface = RepaintBoundary(
      key: _pageCaptureKey,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const Positioned.fill(child: MoyueBackdrop()),
          Positioned.fill(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 16),
                          OutlinedButton(
                            onPressed: () => moyuePopCurrentRoute(context),
                            child: Text(zh ? '返回' : 'Back'),
                          ),
                        ],
                      ),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(height: topInset + 6),
                      if (settings.showHeaderFooter)
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            effectiveHorizontalPadding,
                            2,
                            effectiveHorizontalPadding,
                            8,
                          ),
                          child: Text(
                            _currentChapterTitle(),
                            key: const ValueKey('book-running-header'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.onSurfaceVariant.withValues(
                                alpha: inkMode ? 0.85 : 0.68,
                              ),
                            ),
                          ),
                        ),
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            AnimatedBuilder(
                              key: const ValueKey('book-scrub-motion-layer'),
                              animation: Listenable.merge([
                                _scrubSlideAnim,
                                _scrubRecedeAnim,
                              ]),
                              child: _buildReaderContent(
                                settings: settings,
                                bodyStyle: bodyStyle,
                                titleStyle: titleStyle,
                                horizontalPadding: effectiveHorizontalPadding,
                              ),
                              builder: (context, content) {
                                final recedeRaw = (inkMode || reduced)
                                    ? 0.0
                                    : _scrubRecedeAnim.value;
                                final slideAnimating =
                                    !inkMode &&
                                    !reduced &&
                                    _scrubSlideAnim.value < 1.0 &&
                                    _scrubMotionDirection != 0;
                                double scale = 1.0;
                                double dx = 0.0;
                                double dy = 0.0;
                                double opacity = 1.0;
                                if (recedeRaw > 0.0005) {
                                  final recedeT = Curves.easeOutCubic.transform(
                                    recedeRaw.clamp(0.0, 1.0),
                                  );
                                  scale = 1.0 - 0.015 * recedeT;
                                }
                                if (slideAnimating) {
                                  final slideT = Curves.easeOutCubic.transform(
                                    _scrubSlideAnim.value.clamp(0.0, 1.0),
                                  );
                                  final remaining = 1.0 - slideT;
                                  if (_scrubMotionVertical) {
                                    dy =
                                        _scrubMotionDirection *
                                        18.0 *
                                        remaining;
                                  } else {
                                    dx =
                                        _scrubMotionDirection *
                                        20.0 *
                                        remaining;
                                  }
                                  opacity = (0.74 + 0.26 * slideT).clamp(
                                    0.0,
                                    1.0,
                                  );
                                }
                                // Keep fixed tree depth so CustomScrollView /
                                // HtmlWidget / ScrollController never remount
                                // when scrub animations start or settle.
                                final matrix = (scale == 1.0 && dx == 0.0 && dy == 0.0)
                                    ? Matrix4.identity()
                                    : (Matrix4.translationValues(dx, dy, 0.0)
                                        ..multiply(
                                          Matrix4.diagonal3Values(
                                            scale,
                                            scale,
                                            1.0,
                                          ),
                                        ));
                                return Opacity(
                                  opacity: opacity,
                                  child: Transform(
                                    alignment: Alignment.center,
                                    transform: matrix,
                                    child: content,
                                  ),
                                );
                              },
                            ),
                            Positioned.fill(
                              child: InkPageTurnGuideOverlay(
                                controller: _pageTurnGuide,
                                horizontalInset: effectiveHorizontalPadding,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (settings.showHeaderFooter)
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            effectiveHorizontalPadding,
                            6,
                            effectiveHorizontalPadding,
                            bottomInset + 10,
                          ),
                          child: ListenableBuilder(
                            listenable: _positionChanges,
                            builder: (context, _) => Row(
                              children: [
                                Text(
                                  _pageIndicatorText(settings),
                                  key: const ValueKey('book-page-indicator'),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.onSurfaceVariant.withValues(
                                      alpha: inkMode ? 0.85 : 0.68,
                                    ),
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  '${(_bookFraction * 100).toStringAsFixed(1)}%',
                                  key: const ValueKey('book-progress-footer'),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.onSurfaceVariant.withValues(
                                      alpha: inkMode ? 0.85 : 0.68,
                                    ),
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        SizedBox(height: bottomInset + 10),
                    ],
                  ),
          ),
        ],
      ),
    );

    final readerViewportStack = Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: LayoutBuilder(
            builder: (context, box) {
              final width = math.max(1.0, box.maxWidth);
              final height = math.max(1.0, box.maxHeight);
              // Once the horizontal recognizer wins, PointerCancel can also
              // reach onHorizontalDragEnd. Roll back before it can commit.
              return Listener(
                onPointerDown: (event) => _onViewportPointerDown(event, width),
                onPointerMove: _onViewportPointerMove,
                onPointerUp: _onViewportPointerUp,
                onPointerCancel: _onViewportPointerCancel,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTapUp: _loading || _error != null
                      ? null
                      : (details) =>
                            _handleViewportTapUp(details, width, height),
                  onHorizontalDragStart: canCoverDrag ? _onPageDragStart : null,
                  onHorizontalDragUpdate: canCoverDrag
                      ? (details) => _onPageDragUpdate(details, width)
                      : null,
                  onHorizontalDragEnd: canCoverDrag
                      ? (details) => _onPageDragEnd(details, width)
                      : null,
                  onHorizontalDragCancel: canCoverDrag
                      ? _onPageDragCancel
                      : null,
                  child: AnimatedBuilder(
                    animation: _coverTurnAnim,
                    child: pageSurface,
                    builder: (context, livePage) {
                      final snapshot = _turnSnapshot;
                      final t = _coverTurnAnim.value.clamp(0.0, 1.0);
                      final activeTurn =
                          snapshot != null && (t > 0.0 || _draggingPage);
                      final isForward = _turnDirection >= 0;

                      final double liveOffsetX;
                      if (_dragEdgeBounce) {
                        liveOffsetX = (_dragDx * 0.16).clamp(-48.0, 48.0);
                      } else if (activeTurn && !isForward && !_turnReduced) {
                        liveOffsetX = -width * (1.0 - t);
                      } else {
                        liveOffsetX = 0.0;
                      }

                      final shadowFade =
                          (1.0 - ((t - 0.82).clamp(0.0, 0.18) / 0.18));
                      final shadowAlpha = (shadowFade * (isDark ? 0.34 : 0.14))
                          .clamp(0.0, 0.4);

                      Widget buildEdgeShadow(double edgeX) => inkMode
                          ? Positioned(
                              left: edgeX,
                              top: 0,
                              bottom: 0,
                              width: 1.2,
                              child: IgnorePointer(
                                child: ColoredBox(
                                  color: colors.onSurface.withValues(
                                    alpha: (0.72 * shadowFade).clamp(0.0, 0.72),
                                  ),
                                ),
                              ),
                            )
                          : Positioned(
                              left: edgeX,
                              top: 0,
                              bottom: 0,
                              width: 18,
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [
                                        Colors.black.withValues(
                                          alpha: shadowAlpha,
                                        ),
                                        Colors.transparent,
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );

                      Widget buildSnapshotLayer() => IgnorePointer(
                        child: RawImage(
                          key: const ValueKey('book-cover-turn-snapshot'),
                          image: snapshot,
                          fit: BoxFit.fill,
                          width: width,
                          height: height,
                        ),
                      );

                      return Stack(
                        fit: StackFit.expand,
                        clipBehavior: Clip.hardEdge,
                        children: [
                          // Bottom layer: departing page stays underneath during backward turn.
                          if (activeTurn && !isForward)
                            Positioned.fill(child: buildSnapshotLayer()),
                          // Fixed middle slot: livePage never changes tree depth so
                          // ScrollController / PageController / HtmlWidget stay mounted.
                          Positioned.fill(
                            child: Transform.translate(
                              key: const ValueKey('book-cover-live-transform'),
                              offset: Offset(liveOffsetX, 0),
                              child: _turnReduced && activeTurn && !isForward
                                  ? Opacity(opacity: t, child: livePage!)
                                  : livePage!,
                            ),
                          ),
                          if (activeTurn &&
                              !isForward &&
                              !_turnReduced &&
                              shadowAlpha > 0.005)
                            buildEdgeShadow(width * t),
                          // Top layer: departing page slides left off-screen during forward turn.
                          if (activeTurn && isForward)
                            Positioned.fill(
                              child: _turnReduced
                                  ? Opacity(
                                      opacity: 1.0 - t,
                                      child: buildSnapshotLayer(),
                                    )
                                  : Transform.translate(
                                      key: const ValueKey(
                                        'book-cover-snapshot-transform',
                                      ),
                                      offset: Offset(-width * t, 0),
                                      child: buildSnapshotLayer(),
                                    ),
                            ),
                          if (activeTurn &&
                              isForward &&
                              !_turnReduced &&
                              shadowAlpha > 0.005)
                            buildEdgeShadow(width * (1.0 - t)),
                        ],
                      );
                    },
                  ),
                ),
              );
            },
          ),
        ),
        if (!inkMode)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ReaderTopEdgeScrim(
              surfaceColor: colors.surface,
              topPadding: topInset,
            ),
          ),
      ],
    );

    final leftHanded = DisplayPreferencesScope.isLeftHandedOf(context);
    final viewportWidth = math.max(1.0, viewportSize.width);
    final headerHorizontalInset = layout.isWide
        ? MoyueLayoutMetrics.centeredHorizontalInset(
            viewportWidth: viewportSize.width,
            maxWidth: layout.readingMaxWidth + 120.0,
            minInset: 12.0,
          )
        : 12.0;
    final topLeadingXRatio =
        ((headerHorizontalInset + 22.0) / viewportWidth).clamp(0.03, 0.45);
    final topActionXRatio =
        ((viewportWidth - headerHorizontalInset - 22.0) / viewportWidth)
            .clamp(0.55, 0.97);
    final bottomBarWidth = math.min(520.0, math.max(1.0, viewportWidth - 28.0));
    final bottomBarLeft = (viewportWidth - bottomBarWidth) / 2;
    final bottomSlotXRatios = [
      for (final slot in const [0.16, 0.39, 0.61, 0.84])
        ((bottomBarLeft + bottomBarWidth * slot) / viewportWidth).clamp(
          0.03,
          0.97,
        ),
    ];
    final dockSampleY = (viewportSize.height - bottomInset - 14 - 28).clamp(
      0.0,
      viewportSize.height,
    );
    final progressSampleY =
        (viewportSize.height - bottomInset - 14 - 56 - 10 - 38).clamp(
          0.0,
          viewportSize.height,
        );
    final sampleRevision =
        '$_chapterIndex:$_epubPageIndex:'
        '${_chapterFraction.toStringAsFixed(2)}:'
        '${settings.readingMode.name}:${_loading ? 0 : 1}';

    final Widget readerBackdrop = inkMode
        ? readerViewportStack
        : ReaderOverlayToneSampler(
            key: const ValueKey('book-overlay-tone-sampler'),
            backgroundColor: colors.surface,
            enabledListenable: _chromeVisibleNotifier,
            topSampleY: topInset + 8 + 22,
            bottomSampleY: dockSampleY,
            secondaryBottomSampleY: progressSampleY,
            sampleRevision: sampleRevision,
            topLeadingXRatio: topLeadingXRatio,
            topActionXRatio: topActionXRatio,
            bottomSlotXRatios: bottomSlotXRatios,
            onChanged: updateOverlayTone,
            child: readerViewportStack,
          );

    final chromeOverlay = Positioned.fill(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: MoyueFloatingGlassMotion(
              key: const ValueKey('book-chrome-header'),
              visible: _chromeVisible,
              hiddenOffset: const Offset(0, -1.2),
              duration: chromeShowDuration,
              reverseDuration: chromeHideDuration,
              onBackdropNeededChanged: (needed) =>
                  _chromeBackdrop.update(header: needed),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    headerHorizontalInset,
                    8,
                    headerHorizontalInset,
                    0,
                  ),
                  child: ValueListenableBuilder<ReaderOverlayTone?>(
                    valueListenable: overlayTone,
                    builder: (context, tone, _) {
                      final titleFg = moyueGlassForeground(
                        context,
                        tone?.topTitle ?? fallbackBrightness,
                      );
                      return FloatingDocumentHeader(
                        title: _document.title,
                        titleHeroTag: widget.titleHeroTag,
                        onBack: () => moyuePopCurrentRoute(context),
                        onTitleTap: _document.folderId == null
                            ? null
                            : _renameCurrentDocument,
                        foregroundColor: titleFg,
                        leadingForegroundColor: moyueGlassForeground(
                          context,
                          tone?.topLeading ?? fallbackBrightness,
                        ),
                        titleForegroundColor: titleFg,
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 14,
            right: 14,
            bottom: bottomInset + 14,
            child: MoyueFloatingGlassMotion(
              key: const ValueKey('book-chrome-toolbar'),
              visible: _chromeVisible,
              hiddenOffset: const Offset(0, 1.35),
              duration: chromeShowDuration,
              reverseDuration: chromeHideDuration,
              onBackdropNeededChanged: (needed) =>
                  _chromeBackdrop.update(toolbar: needed),
              child: ListenableBuilder(
                listenable: overlayTone,
                builder: (context, _) {
                  final tone = overlayTone.value;
                  final progressFg = inkMode
                      ? colors.onSurface
                      : moyueGlassForeground(
                          context,
                          tone?.secondaryBottom ??
                              tone?.bottom ??
                              fallbackBrightness,
                        );
                  final progressMuted = inkMode
                      ? colors.onSurfaceVariant
                      : progressFg.withValues(alpha: 0.78);
                  final progressShadows =
                      inkMode ? null : moyueGlassContrastShadows(progressFg);
                  Color dockSlotFg(int slot) => inkMode
                      ? colors.onSurface
                      : moyueGlassForeground(
                          context,
                          tone?.bottomAt(slot) ?? fallbackBrightness,
                        );

                  return Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                      _EpubFloatingSurface(
                        inkMode: inkMode,
                        borderRadius: inkMode ? 4 : 20,
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Builder(
                              builder: (_) {
                                final undoJumpPill =
                                    ValueListenableBuilder<bool>(
                                      valueListenable: _hasUndoJump,
                                      builder: (_, hasUndo, _) {
                                        if (!hasUndo) {
                                          return const SizedBox.shrink();
                                        }
                                        return Padding(
                                          padding: leftHanded
                                              ? const EdgeInsets.only(right: 8)
                                              : const EdgeInsets.only(left: 8),
                                          child: InkWell(
                                            key: const ValueKey(
                                              'book-undo-jump-button',
                                            ),
                                            onTap: _undoLastJump,
                                            borderRadius: BorderRadius.circular(
                                              inkMode ? 2 : 999,
                                            ),
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 8,
                                                    vertical: 2.5,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: inkMode
                                                    ? colors.surface
                                                    : progressFg.withValues(
                                                        alpha: 0.14,
                                                      ),
                                                borderRadius:
                                                    BorderRadius.circular(
                                                      inkMode ? 2 : 999,
                                                    ),
                                                border: inkMode
                                                    ? Border.all(
                                                        color: colors.onSurface,
                                                      )
                                                    : null,
                                              ),
                                              child: Text(
                                                zh ? '返回原处' : 'Undo jump',
                                                style: theme
                                                    .textTheme
                                                    .labelSmall
                                                    ?.copyWith(
                                                      color: progressFg,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      shadows: progressShadows,
                                                    ),
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    );
                                return Row(
                                  children: [
                                    if (leftHanded) undoJumpPill,
                                    Expanded(
                                      child: ListenableBuilder(
                                        listenable: _toolbarTitle,
                                        builder: (_, _) {
                                          final displayChapterTitle =
                                              _sliderPreviewFraction == null
                                              ? _currentChapterTitle()
                                              : _chapterTitleForFraction(
                                                  _sliderPreviewFraction!,
                                                );
                                          return Text(
                                            displayChapterTitle,
                                            key: const ValueKey(
                                              'book-toolbar-chapter-title',
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.labelMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                  color: progressFg,
                                                  shadows: progressShadows,
                                                ),
                                          );
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    ListenableBuilder(
                                      listenable: _toolbarPercent,
                                      builder: (_, _) {
                                        final displayFraction =
                                            _sliderPreviewFraction ??
                                            _bookFraction;
                                        return Text(
                                          '${(displayFraction * 100).toStringAsFixed(1)}%',
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color: progressMuted,
                                                shadows: progressShadows,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                        );
                                      },
                                    ),
                                    if (!leftHanded) undoJumpPill,
                                  ],
                                );
                              },
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                IconButton(
                                  key: const ValueKey(
                                    'book-prev-chapter-button',
                                  ),
                                  icon: Icon(
                                    Icons.chevron_left_rounded,
                                    size: 20,
                                    shadows: progressShadows,
                                  ),
                                  color: progressFg,
                                  disabledColor: progressFg.withValues(
                                    alpha: 0.34,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 28,
                                    height: 28,
                                  ),
                                  onPressed: _chapterIndex <= 0
                                      ? null
                                      : () {
                                          _recordJumpOrigin();
                                          unawaited(
                                            _openChapter(_chapterIndex - 1),
                                          );
                                        },
                                ),
                                Expanded(
                                  child: ListenableBuilder(
                                    listenable: _toolbarProgress,
                                    builder: (_, _) {
                                      final displayFraction =
                                          (_sliderPreviewFraction ??
                                                  _bookFraction)
                                              .clamp(0.0, 1.0);
                                      if (inkMode) {
                                        return SliderTheme(
                                          data: SliderTheme.of(context).copyWith(
                                            trackHeight: 2.8,
                                            activeTrackColor: progressFg,
                                            inactiveTrackColor: progressFg
                                                .withValues(alpha: 0.24),
                                            thumbColor: progressFg,
                                            overlayColor: progressFg.withValues(
                                              alpha: 0.14,
                                            ),
                                            thumbShape:
                                                const RoundSliderThumbShape(
                                                  enabledThumbRadius: 6.5,
                                                ),
                                            overlayShape:
                                                const RoundSliderOverlayShape(
                                                  overlayRadius: 14,
                                                ),
                                          ),
                                          child: Slider(
                                            key: const ValueKey(
                                              'book-progress-slider',
                                            ),
                                            value: displayFraction,
                                            onChangeStart: _onSliderChangeStart,
                                            onChanged: _onSliderChanged,
                                            onChangeEnd: _onSliderChangeEnd,
                                          ),
                                        );
                                      }
                                      const thumbRadius = 14.0;
                                      final overDarkImageInLight =
                                          !isDark &&
                                          progressFg.computeLuminance() > 0.5;
                                      final sliderActiveColor =
                                          overDarkImageInLight
                                          ? Colors.white
                                          : colors.primary;
                                      final sliderInactiveColor =
                                          overDarkImageInLight
                                          ? Colors.white.withValues(alpha: 0.28)
                                          : colors.outlineVariant.withValues(
                                              alpha: 0.45,
                                            );
                                      return Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 2,
                                        ),
                                        child: LayoutBuilder(
                                          builder: (context, constraints) {
                                            double fractionForLocalX(
                                              double localX,
                                            ) {
                                              final trackWidth = math.max(
                                                1.0,
                                                constraints.maxWidth -
                                                    thumbRadius * 2,
                                              );
                                              final isRtl =
                                                  Directionality.of(context) ==
                                                  TextDirection.rtl;
                                              final raw =
                                                  ((localX - thumbRadius) /
                                                          trackWidth)
                                                      .clamp(0.0, 1.0);
                                              return isRtl ? 1.0 - raw : raw;
                                            }

                                            return Listener(
                                              behavior: HitTestBehavior.opaque,
                                              onPointerDown: (e) =>
                                                  _lastGlassSliderLocalX =
                                                      e.localPosition.dx,
                                              onPointerMove: (e) =>
                                                  _lastGlassSliderLocalX =
                                                      e.localPosition.dx,
                                              child: GestureDetector(
                                                key: const ValueKey(
                                                  'book-progress-slider',
                                                ),
                                                behavior:
                                                    HitTestBehavior.opaque,
                                                onTapUp: (details) {
                                                  final target =
                                                      fractionForLocalX(
                                                        details
                                                            .localPosition
                                                            .dx,
                                                      );
                                                  _onSliderChangeStart(
                                                    displayFraction,
                                                    fromTap: true,
                                                  );
                                                  _onSliderChanged(target);
                                                  _onSliderChangeEnd(target);
                                                },
                                                child: GlassSlider(
                                                  value: displayFraction,
                                                  label: zh
                                                      ? '阅读进度'
                                                      : 'Reading progress',
                                                  semanticFormatterCallback:
                                                      (v) =>
                                                          '${(v * 100).toStringAsFixed(1)}%',
                                                  activeColor:
                                                      sliderActiveColor,
                                                  inactiveColor:
                                                      sliderInactiveColor,
                                                  thumbColor: Colors.white,
                                                  trackHeight: 6,
                                                  thumbRadius: thumbRadius,
                                                  useOwnLayer: true,
                                                  settings: moyueGlassSettings(
                                                    context,
                                                  ),
                                                  interactionBehavior: reduced
                                                      ? GlassInteractionBehavior
                                                            .none
                                                      : GlassInteractionBehavior
                                                            .full,
                                                  onChangeStart: (v) {
                                                    _onSliderChangeStart(v);
                                                    final localX =
                                                        _lastGlassSliderLocalX;
                                                    if (localX != null) {
                                                      final initialTarget =
                                                          fractionForLocalX(
                                                            localX,
                                                          );
                                                      _onSliderChanged(
                                                        initialTarget,
                                                      );
                                                      // Sync GlassSlider's value once on drag start for
                                                      // single-step drags where onUpdate hasn't fired yet.
                                                      _toolbarProgress.value++;
                                                    }
                                                  },
                                                  onChanged: _onSliderChanged,
                                                  onChangeEnd: (v) {
                                                    _lastGlassSliderLocalX =
                                                        null;
                                                    _onSliderChangeEnd(v);
                                                  },
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      );
                                    },
                                  ),
                                ),
                                IconButton(
                                  key: const ValueKey(
                                    'book-next-chapter-button',
                                  ),
                                  icon: Icon(
                                    Icons.chevron_right_rounded,
                                    size: 20,
                                    shadows: progressShadows,
                                  ),
                                  color: progressFg,
                                  disabledColor: progressFg.withValues(
                                    alpha: 0.34,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 28,
                                    height: 28,
                                  ),
                                  onPressed:
                                      _engine == null ||
                                          _chapterIndex + 1 >=
                                              _engine!.chapterCount
                                      ? null
                                      : () {
                                          _recordJumpOrigin();
                                          unawaited(
                                            _openChapter(_chapterIndex + 1),
                                          );
                                        },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      ListenableBuilder(
                        listenable: _bookmarkUpdates,
                        builder: (_, _) {
                          final isBookmarked =
                              _matchingCurrentBookmark() != null;
                          final dockActions = [
                            MoyueGlassGroupAction(
                              key: const ValueKey('book-dock-toc'),
                              icon: const Icon(
                                Icons.format_list_bulleted_rounded,
                              ),
                              label: zh ? '目录' : 'Contents',
                              semanticLabel: zh ? '目录' : 'Contents',
                              foregroundColor: dockSlotFg(0),
                              onPressed: _openTocSheet,
                            ),
                            MoyueGlassGroupAction(
                              key: const ValueKey('book-dock-typography'),
                              icon: const Icon(Icons.text_fields_rounded),
                              label: zh ? '排版' : 'Layout',
                              semanticLabel: zh ? '排版' : 'Layout',
                              foregroundColor: dockSlotFg(1),
                              onPressed: _openTypographySheet,
                            ),
                            MoyueGlassGroupAction(
                              key: const ValueKey('book-dock-bookmark'),
                              icon: Icon(
                                isBookmarked
                                    ? Icons.bookmark_rounded
                                    : Icons.bookmark_outline_rounded,
                              ),
                              label: zh ? '书签' : 'Bookmark',
                              semanticLabel: zh ? '书签' : 'Bookmark',
                              active: isBookmarked,
                              foregroundColor: dockSlotFg(2),
                              onPressed: _toggleBookmark,
                            ),
                            MoyueGlassGroupAction(
                              key: const ValueKey('book-dock-more'),
                              icon: const Icon(Icons.more_horiz_rounded),
                              label: zh ? '更多' : 'More',
                              semanticLabel: zh ? '更多' : 'More',
                              foregroundColor: dockSlotFg(3),
                              onPressed: _openEpubDetails,
                            ),
                          ];
                          return MoyueGlassActionGroup(
                            key: const ValueKey('book-chrome-dock'),
                            expandSlots: true,
                            height: 54,
                            iconSize: 19,
                            horizontalPadding: 6,
                            borderRadius: 27,
                            useOwnLayer: true,
                            actions: dockActions,
                          );
                        },
                      ),
                    ],
                  ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );

    final body = ValueListenableBuilder<bool>(
      valueListenable: _chromeBackdrop,
      child: readerBackdrop,
      builder: (context, backdropActive, backdrop) =>
          GlassBackdropGroup.hoisted(
            key: const ValueKey('book-chrome-backdrop-group'),
            enabled: !inkMode && (_chromeVisible || backdropActive),
            backdrop: backdrop!,
            overlay: chromeOverlay,
          ),
    );

    return Scaffold(
      backgroundColor: Colors.transparent,
      resizeToAvoidBottomInset: false,
      body: _showEpubGuide
          ? Stack(
              fit: StackFit.expand,
              children: [
                body,
                Positioned.fill(
                  child: MoyueEpubGuideOverlay(onDismiss: _dismissEpubGuide),
                ),
              ],
            )
          : body,
    );
  }

  Widget _buildReaderContent({
    required EpubReaderSettings settings,
    required TextStyle bodyStyle,
    required TextStyle titleStyle,
    required double horizontalPadding,
  }) {
    final chapter = _chapter;
    if (chapter == null) return const SizedBox.shrink();

    final isPaged = settings.readingMode == EpubReadingMode.paged;
    final sections = chapter.epubSections;
    final pivot = _epubPivot;
    const center = ValueKey('epub-center');
    return LayoutBuilder(
      builder: (context, viewportConstraints) {
        final viewportHeight = viewportConstraints.maxHeight.isFinite
            ? viewportConstraints.maxHeight
            : MediaQuery.sizeOf(context).height;
        final tailSpacer = isPaged ? math.max(0.0, viewportHeight) : 0.0;
        _epubTailSpacerHeight = tailSpacer;
        final maxImageHeight = isPaged
            ? math.max(180.0, viewportHeight - 24.0)
            : null;

        Widget html(String htmlContent, {int? section}) => HtmlWidget(
          htmlContent,
          key: section == null || section == pivot
              ? _epubHtmlKey
              : ValueKey(section),
          renderMode: section == null
              ? RenderMode.sliverList
              : RenderMode.column,
          factoryBuilder: () => EpubPositionFactory(
            _scrollAnchors,
            (id) => _chapter?.epubPositionIds.contains(id) ?? false,
          ),
          textStyle: bodyStyle,
          customStylesBuilder: (element) {
            if (element.localName == 'p') {
              return {
                'margin':
                    '0 0 ${(settings.fontSize * 0.65).toStringAsFixed(1)}px 0',
                'text-align': 'justify',
                if (settings.firstLineIndent) 'text-indent': '2em',
              };
            }
            if (element.localName == 'h1' ||
                element.localName == 'h2' ||
                element.localName == 'h3') {
              return {'font-weight': '600', 'margin': '14px 0 12px 0'};
            }
            if (element.localName == 'blockquote') {
              return {
                'margin': '10px 0 14px 12px',
                'padding': '4px 0 4px 12px',
              };
            }
            return null;
          },
          customWidgetBuilder: (element) {
            if (element.localName != 'img') return null;
            final src = element.attributes['src'];
            if (src == null || src.isEmpty) return null;
            final sourceType = src.toLowerCase();
            if (sourceType.startsWith('http://') ||
                sourceType.startsWith('https://') ||
                sourceType.startsWith('data:')) {
              return null;
            }
            final width = double.tryParse(element.attributes['width'] ?? '');
            final height = double.tryParse(element.attributes['height'] ?? '');
            final ratio = (width ?? 0) / (height ?? 0);
            // Custom widgets bypass the HTML factory's buildImage hook.
            return EpubScrollMarker(
              anchors: _scrollAnchors,
              blockId: element.id,
              isImage: true,
              child: _EpubInlineImage(
                placeholderRatio: ratio.isFinite && ratio > 0 ? ratio : null,
                maxHeight: maxImageHeight,
                archivePath: src,
                engine: _engine!,
                cache: _imageCache,
              ),
            );
          },
          onTapUrl: (url) => _handleEpubLink(url, chapter),
        );
        Widget block(int index) => Padding(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            index == 0 ? 8 : 0,
            horizontalPadding,
            index == sections.length - 1 && isPaged ? 16 : 0,
          ),
          child: html(sections[index], section: index),
        );
        return KeyedSubtree(
          key: ValueKey('epub-scroll-view-$_chapterIndex'),
          child: EpubPageClipBox(
            key: _epubPageClipKey,
            enabled: isPaged,
            child: _wrapScrollAnchorListeners(
              CustomScrollView(
                key: ValueKey((_chapterIndex, _epubViewportGeneration)),
                controller: _scrollController,
                center: sections.isEmpty ? null : center,
                physics: isPaged
                    ? const NeverScrollableScrollPhysics()
                    : const BouncingScrollPhysics(),
                slivers: [
                  if (sections.isNotEmpty) ...[
                    if (pivot > 0)
                      SliverList.builder(
                        itemCount: pivot,
                        itemBuilder: (_, i) => block(pivot - 1 - i),
                      ),
                    SliverList.builder(
                      key: center,
                      itemCount: sections.length - pivot,
                      itemBuilder: (_, i) => block(pivot + i),
                    ),
                  ] else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        horizontalPadding,
                        8,
                        horizontalPadding,
                        isPaged ? 16 : 0,
                      ),
                      sliver: (chapter.html ?? '').trim().isEmpty
                          ? SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 40,
                                ),
                                child: Text(
                                  chapter.title,
                                  style: titleStyle,
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            )
                          : html(chapter.html!),
                    ),
                  if (isPaged)
                    SliverToBoxAdapter(
                      child: SizedBox(height: tailSpacer),
                    )
                  else
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          settings.horizontalPadding,
                          0,
                          settings.horizontalPadding,
                          48,
                        ),
                        child: _buildChapterFooterNav(),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  String _pageIndicatorText(EpubReaderSettings settings) {
    if (settings.readingMode == EpubReadingMode.scroll) {
      return _isChinese ? '上下滚动' : 'Scroll';
    }
    return '${_epubPageIndex + 1} / $_epubTotalPages';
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

  Widget _buildChapterFooterNav() {
    final engine = _engine;
    final zh = _isChinese;
    final colors = Theme.of(context).colorScheme;
    final hasPrev = _chapterIndex > 0;
    final hasNext = engine != null && _chapterIndex + 1 < engine.chapterCount;

    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 16),
      child: Column(
        children: [
          Divider(
            height: 1,
            thickness: 0.6,
            color: colors.outlineVariant.withValues(alpha: 0.55),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: hasPrev
                      ? () => unawaited(_openChapter(_chapterIndex - 1))
                      : null,
                  child: Text(zh ? '上一章' : 'Previous'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: hasNext
                      ? () => unawaited(_openChapter(_chapterIndex + 1))
                      : null,
                  child: Text(zh ? '下一章' : 'Next chapter'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EpubInlineImage extends StatelessWidget {
  const _EpubInlineImage({
    required this.archivePath,
    this.placeholderRatio,
    this.maxHeight,
    required this.engine,
    required this.cache,
  });

  final String archivePath;
  final double? placeholderRatio;
  final double? maxHeight;
  final EpubReaderEngine engine;
  final ReaderImageSessionCache cache;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: StableReaderImage(
          loader: () => engine.loadResource(archivePath),
          placeholderAspectRatio: placeholderRatio ?? 16 / 9,
          maxHeight: maxHeight,
          prepareDimensions: placeholderRatio == null,
          cacheKey: 'epub:$archivePath',
          sessionCache: cache,
          onTapImage: (payload) {
            unawaited(
              ImageLightbox.show(
                context,
                payload.bytes,
                sourceRect: payload.sourceRect,
                intrinsicSize: payload.intrinsicSize,
                previewCacheWidth: payload.previewCacheWidth,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _EpubFloatingSurface extends StatelessWidget {
  const _EpubFloatingSurface({
    required this.inkMode,
    required this.borderRadius,
    required this.padding,
    required this.child,
  });

  final bool inkMode;
  final double borderRadius;
  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (inkMode) {
      return Container(
        padding: padding,
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(borderRadius),
          border: Border.all(color: colors.onSurface, width: 1.1),
        ),
        child: child,
      );
    }
    // Render the glass plate as a sibling behind [child] instead of wrapping
    // [child] inside GlassContainer: GlassContainer sets
    // InheritedLiquidGlass.avoidsRefraction = true on its entire subtree, which
    // degrades interactive descendants like GlassSlider to a flat vibrancy fill
    // without specular refraction and clips the 1.55x lifted jelly thumb.
    final surfaceSettings = moyueGlassSettings(
      context,
    ).copyWith(shadowElevation: 0, shadow: const []);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: GlassContainer(
              useOwnLayer: true,
              quality: GlassQuality.premium,
              settings: surfaceSettings,
              shape: LiquidRoundedSuperellipse(borderRadius: borderRadius),
              padding: EdgeInsets.zero,
              child: const SizedBox.expand(),
            ),
          ),
        ),
        Padding(padding: padding, child: child),
      ],
    );
  }
}
