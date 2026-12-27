import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_markdown_style.dart';
import 'package:moyue_application/core/display/moyue_responsive.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/widgets/moyue_alert_dialog.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/features/editor/document_editor_page.dart';
import 'package:moyue_application/features/reader/document/chunked_markdown_view.dart';
import 'package:moyue_application/features/reader/document/chunked_txt_view.dart';
import 'package:moyue_application/services/book/txt_reader_source.dart';
import 'package:moyue_application/features/reader/shared/document_media_bindings.dart';
import 'package:moyue_application/services/document_media.dart';
import 'package:moyue_application/features/reader/document/markdown_chunk_preparation.dart';
import 'package:moyue_application/features/reader/document/markdown_chunker.dart';
import 'package:moyue_application/features/reader/document/markdown_math.dart';
import 'package:moyue_application/features/reader/document/native_html_view.dart';
import 'package:moyue_application/features/reader/shared/reader_overlay_tone_sampler.dart';
import 'package:moyue_application/features/reader/document/reader_scroll_controller.dart';
import 'package:moyue_application/features/reader/document/webview_html_view.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/services/ink_image_processor.dart';
import 'package:moyue_application/services/png_vertical_stitcher.dart';
import 'package:moyue_application/services/rss_article_cache_service.dart';
import 'package:moyue_application/services/system_share_service.dart';
import 'package:moyue_application/services/reading_progress_service.dart';
import 'package:moyue_application/services/text_decoder.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:moyue_application/widgets/floating_media_overlay.dart';
import 'package:moyue_application/widgets/moyue_glass_strip.dart';
import 'package:moyue_application/widgets/image_lightbox.dart';
import 'package:moyue_application/widgets/ink_page_turn_guide.dart';
import 'package:moyue_application/widgets/moyue_action_menu.dart';
import 'package:moyue_application/widgets/moyue_glass_action_group.dart';
import 'package:moyue_application/widgets/moyue_floating_glass_motion.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';
import 'package:moyue_application/widgets/reader_top_edge_scrim.dart';
import 'package:moyue_application/widgets/rename_document_dialog.dart';
import 'package:moyue_application/widgets/stable_reader_image.dart';
import 'package:moyue_application/widgets/missing_resource_placeholder.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';

class DocumentReaderPage extends StatefulWidget {
  const DocumentReaderPage({
    required this.document,
    this.titleHeroTag,
    this.initialProgress,
    this.initialDocument,
    this.initialTxtSource,
    this.readOnly = false,
    this.onRenameDocument,
    super.key,
  });
  final ReadingDocument document;
  final Object? titleHeroTag;
  final Future<ReadingProgress?>? initialProgress;
  final Future<ReadingDocument>? initialDocument;
  final Future<TxtReaderSource?>? initialTxtSource;
  final bool readOnly;
  final RenameDocument? onRenameDocument;

  @override
  State<DocumentReaderPage> createState() => _DocumentReaderPageState();
}

// 小文件直接展示。旧书可能没有文件大小，打开时再查询索引。
bool _useTxtBlocks(ReadingDocument document) =>
    document.kind == DocumentKind.txt &&
    document.folderId != null &&
    (document.bookFileSizeBytes ?? backgroundDocumentTextThreshold) >=
        backgroundDocumentTextThreshold;

/// 禁用路由快照，让阅读器和实时玻璃层一起转场。
///
/// 在路由推入瞬间并行预取阅读进度与未加载的正文，始终直接挂载
/// [DocumentReaderPage]，避免加载态切换卸载重建 `FloatingDocumentHeader`
/// 导致标题 Hero 飞行中断，同时配合分块懒解析让正文随转场立即出现。
Route<void> documentReaderRoute(
  BuildContext context,
  ReadingDocument document, {
  Object? titleHeroTag,
  bool readOnly = false,
}) {
  // Prefetch reading progress and document bytes in parallel before the first
  // frame of the route builds.
  final progress = readOnly
      ? null
      : ReadingProgressService.instance.read(
          document.id,
          reuseRecent: true,
        );
  Future<ReadingDocument>? loadedDocument;
  Future<TxtReaderSource?>? txtSource;
  if (!document.contentLoaded) {
    final storage = MoyueStorageService.instance;
    if (_useTxtBlocks(document)) {
      txtSource = storage.openTxtReader(document);
    } else {
      loadedDocument = storage.readDocument(document);
    }
  }
  return moyuePageRoute<void>(
    context: context,
    allowSnapshotting: false,
    builder: (_) => DocumentReaderPage(
      document: document,
      titleHeroTag: titleHeroTag,
      initialProgress: progress,
      initialDocument: loadedDocument,
      initialTxtSource: txtSource,
      readOnly: readOnly,
    ),
  );
}

class _DocumentReaderPageState extends State<DocumentReaderPage>
    with WidgetsBindingObserver, ReaderOverlayToneState {
  double _textScale = 1;
  late ReadingDocument _document;
  final _scrollController = ReaderScrollController();
  final GlobalKey<NativeHtmlViewState> _htmlKey =
      GlobalKey<NativeHtmlViewState>();
  final GlobalKey<WebViewHtmlViewState> _webViewKey =
      GlobalKey<WebViewHtmlViewState>();
  final GlobalKey<ChunkedMarkdownViewState> _chunkedMarkdownKey =
      GlobalKey<ChunkedMarkdownViewState>();
  final _txtKey = GlobalKey<ChunkedTxtViewState>();
  TxtReaderSource? _txtSource;
  final Map<int, GlobalKey> _markdownHeadingKeys = {};
  String? _chunkedContent;
  MarkdownChunkDocument? _chunkDocument;
  bool _chunksPending = false;
  int _initialChunkIndex = 0;
  final ReaderImageSessionCache _imageCache = ReaderImageSessionCache();
  final _readerMenuVisible = ValueNotifier<bool>(false);
  final _chromeVisible = ValueNotifier<bool>(true);
  final _chromeBackdrop = ReaderBackdrop();
  final _scrollProgress = ValueNotifier<double>(0);
  bool _txtProgressVisible = false;
  final _inkPageGuide = InkPageTurnGuideController();
  final _readerMessage = ValueNotifier<String?>(null);
  bool _chromeInitialized = false;
  int? _tapPointerId;
  Offset? _tapDownPosition;
  DateTime? _tapDownAt;
  bool _tapMoved = false;
  bool _suppressNextChromeToggle = false;
  bool _hasActiveSelection = false;
  bool _userScrolling = false;
  bool _scrolledPastTop = false;
  double? _scrollHideAnchor;
  Timer? _readerMessageTimer;
  String? _headingsContent;
  DocumentKind? _headingsKind;
  Future<List<_DocumentHeading>>? _cachedHeadings;
  bool _showingContents = false;
  late ReadingProgressSession _progressSession;
  late Future<ReadingProgress?> _progressFuture;
  ReadingProgress? _restoreProgress;
  bool _progressReady = false;
  bool _userNavigated = false;
  bool _usesWebView = false;
  bool _inkDocumentLayout = false;
  bool _useNativeHtmlForDocument = false;
  Timer? _scrollRecordTimer;
  static const Duration _scrollRecordThrottle = Duration(milliseconds: 200);
  bool _expandedMarkdownSelection = false;
  ReadingProgress? _beforeSelectAll;
  int _selectionGeneration = 0;

  void _markdownSelectionChanged(bool selected) {
    if (!selected && !_hasActiveSelection) return;
    _hasActiveSelection = selected;
    final generation = ++_selectionGeneration;
    if (selected || !_expandedMarkdownSelection) return;
    // Let selection handles and the platform copy action finish first.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _selectionGeneration ||
          !_expandedMarkdownSelection || _hasActiveSelection) {
        return;
      }
      setState(() {
        _expandedMarkdownSelection = false;
        _restoreProgress = _beforeSelectAll;
        _beforeSelectAll = null;
        _prepareMarkdownChunks();
      });
    });
    WidgetsBinding.instance.scheduleFrame();
  }
  String _layout = '';
  late String _contentHash;
  int _reloadGeneration = 0;
  ReadingDocument? _pendingRevision;
  bool _covered = false;
  bool _leaving = false;
  bool _documentLoadFailed = false;
  int _contentLoadGeneration = 0;
  bool _inkMode = false;
  Future<void> _checkboxSaveChain = Future<void>.value();

  void _toggleMarkdownTaskCheckbox(int charOffset, bool checked) {
    if (widget.readOnly || _document.kind != DocumentKind.markdown) return;
    final content = _document.content;
    if (charOffset < 0 || charOffset >= content.length) return;
    final currentChar = content[charOffset];
    if (currentChar != ' ' && currentChar != 'x' && currentChar != 'X') return;
    final nextChar = checked ? 'x' : ' ';
    if ((currentChar != ' ') == checked) return;

    final docId = _document.id;
    final nextContent = content.replaceRange(charOffset, charOffset + 1, nextChar);
    final nextHash = readingContentFingerprint(nextContent);
    HapticFeedback.selectionClick();
    setState(() {
      _document = _document.copyWith(
        content: nextContent,
        contentFingerprint: nextHash,
      );
      _contentHash = nextHash;
      if (_chunkDocument != null) {
        _chunkDocument = _chunkDocument!.replaceCharInChunk(charOffset, nextChar);
        _chunkedContent = nextContent;
      }
    });

    _checkboxSaveChain = _checkboxSaveChain.then((_) async {
      if (!mounted || _document.id != docId) return;
      try {
        final saved = await MoyueStorageService.instance.saveDocument(
          title: _document.title,
          content: _document.content,
          kind: DocumentKind.markdown,
          existingDocument: _document,
        );
        if (mounted &&
            _document.id == saved.id &&
            _document.content == saved.content) {
          _document = saved;
        }
      } on Object catch (error, stack) {
        logMoyueFailure('Toggle Markdown checkbox', error, stack);
        if (!mounted || _document.id != docId) return;
        final reverted = _document.content;
        if (charOffset < reverted.length && reverted[charOffset] == nextChar) {
          final restored = reverted.replaceRange(
            charOffset,
            charOffset + 1,
            currentChar,
          );
          final restoredHash = readingContentFingerprint(restored);
          setState(() {
            _document = _document.copyWith(
              content: restored,
              contentFingerprint: restoredHash,
            );
            _contentHash = restoredHash;
            if (_chunkDocument != null) {
              _chunkDocument = _chunkDocument!.replaceCharInChunk(
                charOffset,
                currentChar,
              );
              _chunkedContent = restored;
            }
          });
        }
        showMoyueSnackBar(context, documentFailureMessage(context, error));
      }
    });
  }

  void _prepareMarkdownChunks() {
    final document = _document;
    final content = document.content;
    if (_expandedMarkdownSelection ||
        document.kind != DocumentKind.markdown ||
        !document.contentLoaded ||
        content.length < markdownChunkMinimumLength ||
        _chunkedContent == content) {
      return;
    }
    _chunkedContent = content;
    if (content.length < backgroundDocumentTextThreshold) {
      _chunkDocument = splitMarkdownIntoChunks(content);
      return;
    }
    _chunksPending = true;
    final pending = prepareMarkdownChunks(_contentHash, content);
    bool isCurrent() =>
        mounted && document.id == _document.id && _chunkedContent == content;
    unawaited(
      pending.then<void>(
        (chunks) {
          if (!isCurrent()) return;
          setState(() {
            _chunksPending = false;
            _chunkDocument = chunks;
          });
        },
        onError: (Object error, StackTrace stack) {
          if (!isCurrent()) return;
          logMoyueFailure('Prepare Markdown chunks', error, stack);
          setState(() => _chunksPending = false);
        },
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _document = widget.document;
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_onScrollChanged);
    _initializeProgress();
    if (!_document.contentLoaded) {
      unawaited(_loadDocumentContent(initial: true));
    }
    MoyueStorageService.instance.addListener(_reloadDocument);
  }

  Future<void> _loadDocumentContent({bool initial = false}) async {
    final generation = ++_contentLoadGeneration;
    final storage = MoyueStorageService.instance;
    final prefetched = initial ? widget.initialDocument : null;
    if (_documentLoadFailed && mounted) {
      setState(() => _documentLoadFailed = false);
    }
    try {
      if (prefetched == null && _useTxtBlocks(_document)) {
        final pending = initial ? widget.initialTxtSource : null;
        final source = await (pending ?? storage.openTxtReader(_document));
        if (!mounted || generation != _contentLoadGeneration) return;
        if (source != null) {
          await _showTxtBlocks(source, generation);
          return;
        }
      }
      final loaded = await (prefetched ?? storage.readDocument(_document));
      if (!mounted || generation != _contentLoadGeneration) return;
      final nextHash =
          loaded.contentFingerprint ?? readingContentFingerprint(loaded.content);
      setState(() {
        _document = loaded;
        _documentLoadFailed = false;
        _contentHash = nextHash;
        _resetMarkdownChunks();
        _prepareMarkdownChunks();
      });
    } on Object {
      if (!mounted || generation != _contentLoadGeneration) return;
      setState(() => _documentLoadFailed = true);
    }
  }

  Future<void> _showTxtBlocks(TxtReaderSource source, int generation) async {
    await _progressFuture;
    if (!mounted || generation != _contentLoadGeneration) return;
    final progress = _restoreProgress;
    final sameBook = progress?.layout.startsWith('${source.fingerprint}:') ?? false;
    final saved = sameBook ? progress?.sectionIndex : null;
    final target = saved?.clamp(0, source.count - 1) ??
        source.indexForFraction(progress?.fraction ?? 0);

    // 等目标块就绪再挂载列表，首次布局就使用真实文字高度。
    await source.load(target);
    if (!mounted || generation != _contentLoadGeneration) return;
    setState(() {
      _txtSource = source;
      _initialChunkIndex = target;
      _contentHash = source.fingerprint;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _inkMode = DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false;
    _prepareMarkdownChunks();
    if (!_chromeInitialized) {
      _chromeInitialized = true;
      if (_inkMode) _chromeVisible.value = false;
    }
  }

  void _initializeProgress() {
    _contentHash =
        _document.contentFingerprint ??
        readingContentFingerprint(_document.content);
    _progressSession = ReadingProgressSession(
      _document.id,
      ReadingProgressService.instance,
    );
    if (widget.readOnly) {
      _progressReady = true;
      _progressFuture = Future<ReadingProgress?>.value(null);
      return;
    }
    _progressFuture = _loadProgress(
      widget.initialProgress ??
          ReadingProgressService.instance.read(_document.id),
    );
  }

  Future<ReadingProgress?> _loadProgress(
    Future<ReadingProgress?> pending,
  ) async {
    final session = _progressSession;
    ReadingProgress? progress;
    try {
      progress = await pending;
    } on Object {
      progress = null;
    }
    if (!mounted || !identical(_progressSession, session)) return null;
    final restore = _userNavigated ? null : progress;
    setState(() {
      _progressReady = true;
      _restoreProgress = restore;
      if (restore != null) _textScale = restore.textScale;
    });
    return restore;
  }

  // HTML 需要等正文索引就绪后才能把旧进度映射到分块。
  ReadingProgress? _takeHtmlProgress() {
    final progress = _restoreProgress;
    _restoreProgress = null;
    return progress;
  }

  void _prepareTextRestore({
    required MarkdownChunkDocument? chunkDoc,
    required double topInset,
  }) {
    final progress = _restoreProgress;
    if (progress == null) return;
    _restoreProgress = null;
    if (_txtSource != null) {
      final offset = progress.layout == _layout ? progress.sectionOffset : 0.0;
      _scrollController.restoreAnchor(
        _initialChunkIndex == 0 ? offset : offset - topInset,
      );
      return;
    }
    if (chunkDoc != null && chunkDoc.isMultiChunk) {
      final int targetIndex;
      final double targetSectionOffset;
      if (progress.sectionIndex != null) {
        targetIndex = progress.sectionIndex!.clamp(
          0,
          chunkDoc.chunks.length - 1,
        );
        targetSectionOffset = progress.layout == _layout
            ? progress.sectionOffset
            : 0.0;
      } else if (progress.fraction > 0) {
        targetIndex = chunkDoc.chunkIndexForFraction(progress.fraction);
        targetSectionOffset = 0.0;
      } else {
        targetIndex = 0;
        targetSectionOffset = 0.0;
      }
      _initialChunkIndex = targetIndex;
      final anchorPixels = targetIndex == 0
          ? math.max(0.0, targetSectionOffset)
          : targetSectionOffset - topInset;
      _scrollController.restoreAnchor(anchorPixels);
      return;
    }
    _scrollController.restore(progress, _layout);
  }

  ReaderChunkAnchor? _captureTextAnchor() =>
      _htmlKey.currentState?.captureAnchor() ??
      _txtKey.currentState?.captureAnchor() ??
      _chunkedMarkdownKey.currentState?.captureAnchor();

  void _onScrollChanged() {
    if (_inkDocumentLayout) {
      final anchor = _captureTextAnchor();
      _updateScrollProgress(anchor: anchor);
      _scheduleThrottledRecord();
      return;
    }
    _scheduleThrottledRecord();
  }

  void _scheduleThrottledRecord() {
    if (!_progressReady ||
        !_userNavigated ||
        _usesWebView ||
        !_scrollController.hasClients) {
      return;
    }
    _scrollRecordTimer ??= Timer(_scrollRecordThrottle, () {
      _scrollRecordTimer = null;
      if (mounted) _recordNativePosition();
    });
  }

  void _updateScrollProgress({required ReaderChunkAnchor? anchor}) {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (!position.hasContentDimensions) return;
    final double fraction;
    if (anchor != null) {
      fraction = anchor.fraction;
    } else {
      final span = position.maxScrollExtent - position.minScrollExtent;
      fraction = span <= 0
          ? 1.0
          : ((position.pixels - position.minScrollExtent) / span).clamp(
              0.0,
              1.0,
            );
    }
    if ((_scrollProgress.value - fraction).abs() > 0.004 ||
        fraction == 0 || fraction == 1) {
      _scrollProgress.value = fraction;
    }
  }

  void _stepPage(int direction) {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (!position.hasContentDimensions) return;
    _takeOverReading();
    final moved = _inkPageGuide.step(
      position,
      padding: MediaQuery.paddingOf(context),
      footerHeight: 31, // 30 像素页脚和分隔线
      textScale: _textScale,
      direction: direction,
    );
    if (!moved) return;
    _scrollRecordTimer?.cancel();
    _scrollRecordTimer = null;
    final anchor = _captureTextAnchor();
    if (_inkDocumentLayout) _updateScrollProgress(anchor: anchor);
    _recordNativePosition(anchor: anchor);
    unawaited(_progressSession.flush());
  }

  void _takeOverReading() {
    _userNavigated = true;
    _restoreProgress = null;
    _scrollController.cancelRestore();
  }

  void _recordNativePosition({ReaderChunkAnchor? anchor}) {
    if (_expandedMarkdownSelection ||
        _htmlKey.currentState?.selectingAll == true) {
      return;
    }
    // Reuse the throttled reading anchor. A scroll tick must not trigger
    // an extra walk through a large TXT document.
    if (_txtProgressVisible && _scrollController.hasClients) {
      anchor ??= _captureTextAnchor();
      _updateScrollProgress(anchor: anchor);
    }
    if (widget.readOnly ||
        !_progressReady ||
        !_userNavigated ||
        _usesWebView ||
        !_scrollController.hasClients) {
      return;
    }
    final position = _scrollController.position;
    if (!position.hasContentDimensions) return;
    final resolvedAnchor = anchor ?? _captureTextAnchor();
    if (resolvedAnchor != null) {
      final span = math.max(
        1.0,
        position.maxScrollExtent - position.minScrollExtent,
      );
      final useDirectPixels = position.minScrollExtent == 0;
      final savedExtent = useDirectPixels ? position.maxScrollExtent : span;
      final savedOffset = useDirectPixels
          ? position.pixels.clamp(0.0, position.maxScrollExtent).toDouble()
          : (resolvedAnchor.fraction * span).clamp(0.0, span).toDouble();
      _progressSession.record(
        ReadingProgress(
          offset: savedOffset,
          extent: savedExtent,
          layout: _layout,
          textScale: _textScale,
          sectionIndex: resolvedAnchor.sectionIndex,
          sectionOffset: resolvedAnchor.sectionOffset,
          savedFraction: resolvedAnchor.fraction,
        ),
      );
      return;
    }
    _progressSession.record(
      ReadingProgress(
        offset: position.pixels.clamp(0, position.maxScrollExtent),
        extent: position.maxScrollExtent,
        layout: _layout,
        textScale: _textScale,
      ),
    );
  }

  static const double _chromeScrollHideDistance = 108;
  static const double _chromeTopSafeZone = 64;

  bool _onReaderScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    final inkMode =
        DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false;
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _inkPageGuide.clear();
      _takeOverReading();
      _userScrolling = true;
      _scrollHideAnchor = notification.metrics.pixels;
    } else if (notification is UserScrollNotification &&
        notification.direction != ScrollDirection.idle) {
      _takeOverReading();
      _userScrolling = true;
      _scrollHideAnchor ??= notification.metrics.pixels;
    } else if (notification is ScrollUpdateNotification) {
      if (!_userNavigated &&
          !_scrollController.hasPendingRestore &&
          (notification.dragDetails != null ||
              (notification.scrollDelta?.abs() ?? 0) > 0.5)) {
        _takeOverReading();
      }
      if (_userScrolling || notification.dragDetails != null) {
        final pixels = notification.metrics.pixels;
        final distFromTop = pixels - notification.metrics.minScrollExtent;
        if (distFromTop > _chromeTopSafeZone) _scrolledPastTop = true;
        if (distFromTop <= 12 && _scrolledPastTop) {
          _scrolledPastTop = false;
          _scrollHideAnchor = pixels;
          if (!inkMode && !_chromeVisible.value) {
            _chromeVisible.value = true;
          }
        } else if (_chromeVisible.value) {
          final anchor = _scrollHideAnchor ?? pixels;
          if (pixels < anchor) {
            _scrollHideAnchor = pixels;
          } else if (distFromTop > _chromeTopSafeZone &&
              pixels - anchor >= _chromeScrollHideDistance) {
            _chromeVisible.value = false;
          }
        }
      }
    } else if (notification is ScrollEndNotification) {
      final distFromTop =
          notification.metrics.pixels - notification.metrics.minScrollExtent;
      if (_userScrolling && distFromTop <= 12 && _scrolledPastTop && !inkMode) {
        _scrolledPastTop = false;
        _chromeVisible.value = true;
      }
      _scrollRecordTimer?.cancel();
      _scrollRecordTimer = null;
      _recordNativePosition();
      unawaited(_progressSession.flush());
      // A fast drag can end before RenderSliverList mounts the newly-entered
      // chunk; re-capture after layout so sectionIndex/sectionOffset are exact.
      if (_userNavigated &&
          (_txtSource != null ||
              _chunkedMarkdownKey.currentState != null ||
              _htmlKey.currentState != null)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_userNavigated) return;
          _recordNativePosition();
          unawaited(_progressSession.flush());
        });
      }
      _userScrolling = false;
      _scrollHideAnchor = null;
    }
    return false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      unawaited(_saveReadingPosition());
    }
  }

  Future<void> _saveReadingPosition() async {
    _scrollRecordTimer?.cancel();
    _scrollRecordTimer = null;
    if (widget.readOnly) return;
    _recordNativePosition();
    await _webViewKey.currentState?.reportReadingPosition();
    await _progressSession.flush();
  }

  Future<void> _leaveReader() async {
    final route = ModalRoute.of(context);
    if (_leaving || route?.isCurrent != true || route!.popGestureInProgress) {
      return;
    }
    _leaving = true;
    try {
      await _saveReadingPosition();
      // System back may already have popped this route during the save.
      if (mounted && route.isCurrent && !route.popGestureInProgress) {
        Navigator.of(context).pop();
      }
    } finally {
      if (mounted && route.isCurrent) _leaving = false;
    }
  }

  @override
  void didUpdateWidget(covariant DocumentReaderPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.document.id != widget.document.id) {
      _scrollRecordTimer?.cancel();
      _scrollRecordTimer = null;
      _useNativeHtmlForDocument = false;
      _progressSession.dispose();
      _scrollController.cancelRestore();
      _contentLoadGeneration++;
      _txtSource = null;
      _document = widget.document;
      _pendingRevision = null;
      _expandedMarkdownSelection = false;
      _progressReady = _userNavigated = false;
      _restoreProgress = null;
      _textScale = 1;
      _imageCache.clear();
      _markdownHeadingKeys.clear();
      _resetMarkdownChunks();
      _initialChunkIndex = 0;
      _scrollProgress.value = 0;
      _inkPageGuide.clear();
      _userScrolling = false;
      _scrolledPastTop = false;
      _scrollHideAnchor = null;
      _chromeVisible.value =
          !(DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false);
      _chromeBackdrop.update(
        header: _chromeVisible.value,
        toolbar: _chromeVisible.value,
      );
      _documentLoadFailed = false;
      _initializeProgress();
      _prepareMarkdownChunks();
      if (!_document.contentLoaded) {
        unawaited(_loadDocumentContent(initial: true));
      }
    }
  }

  bool _exportingShareImage = false;
  final Object _shareExportToastOwner = Object();

  @override
  void dispose() {
    dismissMoyueOverlayMessage(owner: _shareExportToastOwner);
    WidgetsBinding.instance.removeObserver(this);
    _scrollRecordTimer?.cancel();
    _scrollRecordTimer = null;
    _recordNativePosition();
    _progressSession.dispose();
    MoyueStorageService.instance.removeListener(_reloadDocument);
    _readerMessageTimer?.cancel();
    _readerMenuVisible.dispose();
    _chromeVisible.dispose();
    _chromeBackdrop.dispose();
    _scrollProgress.dispose();
    _inkPageGuide.dispose();
    _readerMessage.dispose();
    _scrollController.dispose();
    _imageCache.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Keep the route dependency on a lightweight wrapper. Showing a menu
    // must not rebuild the rendered document.
    final page = _buildReader(context);
    return Builder(builder: (routeContext) {
      _covered = ModalRoute.isCurrentOf(routeContext) == false;
      if (!_covered && _pendingRevision != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _covered) return;
          final revision = _pendingRevision;
          _pendingRevision = null;
          if (revision != null && revision.id == _document.id) {
            _applyUpdatedDocument(revision, fromEditor: true);
          }
        });
      }
      return page;
    });
  }

  Widget _buildReader(BuildContext context) {
    final theme = Theme.of(context);
    final display = DisplayPreferencesScope.maybeOf(context);
    final inkMode = display?.isInkMode ?? false;
    final useWebView =
        _document.kind == DocumentKind.html &&
        !_useNativeHtmlForDocument &&
        (display?.htmlWebViewEnabled ?? false);
    final inkDocumentLayout = inkMode && !useWebView;
    final mediaSize = MediaQuery.sizeOf(context);
    final layout = MoyueLayoutMetrics.of(context);
    final readerTopInset =
        MediaQuery.paddingOf(context).top + (inkDocumentLayout ? 22 : 72);
    _txtProgressVisible = _document.kind == DocumentKind.txt &&
        (display?.glassFusion ?? false) &&
        !moyueReduceMotionOf(context);
    final progressHeight =
        _txtProgressVisible ? _DocumentToolbar.progressHeight : 0.0;
    final readerBottomInset =
        MediaQuery.paddingOf(context).bottom + (inkDocumentLayout ? 52 : 92);
    final horizontalInset = MoyueLayoutMetrics.centeredHorizontalInset(
      viewportWidth: mediaSize.width,
      maxWidth: layout.readingMaxWidth,
      minInset: inkDocumentLayout ? 26.0 : 24.0,
    );
    final adaptivePaper = usesAdaptiveReaderPaper(context);
    final readerSurface =
        _document.kind == DocumentKind.markdown ||
            _document.kind == DocumentKind.txt
        ? moyueMarkdownPaletteOf(context).surface
        : theme.colorScheme.surface;
    final fallbackBrightness = ThemeData.estimateBrightnessForColor(
      readerSurface,
    );
    final mediaPadding = MediaQuery.paddingOf(context);
    final chromeHorizontalInset = layout.isWide
        ? MoyueLayoutMetrics.centeredHorizontalInset(
            viewportWidth: mediaSize.width,
            maxWidth: layout.readingMaxWidth + 120.0,
            minInset: 12.0,
          )
        : 12.0;
    _usesWebView = useWebView;
    _inkDocumentLayout = inkDocumentLayout;
    _layout = [
      _contentHash,
      useWebView
          ? 'web'
          : _document.kind == DocumentKind.html
          ? 'html'
          : _document.kind == DocumentKind.txt
          ? 'txt'
          : _expandedMarkdownSelection
          ? 'expanded'
          : 'segmented',
      mediaSize.width,
      mediaSize.height,
      readerTopInset,
      readerBottomInset,
      _textScale,
      display?.effectiveAppFontFamily.name,
      display?.effectiveAppFontScale,
      display?.effectiveMarkdownThemeId,
      display?.effectiveCodeThemeId,
    ].join(':');
    final leftHanded = DisplayPreferencesScope.isLeftHandedOf(context);
    final viewportWidth = math.max(1.0, mediaSize.width);
    final topLeadingXRatio =
        ((chromeHorizontalInset + 22.0) / viewportWidth).clamp(0.03, 0.45);
    final topActionXRatio = leftHanded
        ? ((chromeHorizontalInset + 52.0 + 22.0) / viewportWidth).clamp(
            0.08,
            0.55,
          )
        : ((viewportWidth - chromeHorizontalInset - 22.0) / viewportWidth)
            .clamp(0.55, 0.97);
    final bottomSlotXRatios = useWebView
        ? <double>[
            ((chromeHorizontalInset + 4.0 + 22.0) / viewportWidth).clamp(
              0.03,
              0.97,
            ),
            ((chromeHorizontalInset + 4.0 + 44.0 + 22.0) / viewportWidth).clamp(
              0.03,
              0.97,
            ),
          ]
        : <double>[
            ((chromeHorizontalInset + 4.0 + 22.0) / viewportWidth).clamp(
              0.03,
              0.97,
            ),
            ((chromeHorizontalInset + 4.0 + 44.0 + 22.0) / viewportWidth).clamp(
              0.03,
              0.97,
            ),
            ((chromeHorizontalInset + 4.0 + 44.0 * 2 + 22.0) / viewportWidth)
                .clamp(0.03, 0.97),
            ((chromeHorizontalInset + 4.0 + 44.0 * 3 + 22.0) / viewportWidth)
                .clamp(0.03, 0.97),
          ];
    final bodyReady = (_document.contentLoaded || _txtSource != null) &&
        _progressReady &&
        (_expandedMarkdownSelection || !_chunksPending);
    final chunkDoc = bodyReady ? _chunkDocument : null;
    final useChunkedMarkdown =
        !_expandedMarkdownSelection &&
        chunkDoc != null &&
        chunkDoc.isMultiChunk;
    if (bodyReady &&
        (_document.kind == DocumentKind.markdown ||
            _document.kind == DocumentKind.txt)) {
      _prepareTextRestore(
        chunkDoc: _document.kind == DocumentKind.markdown && useChunkedMarkdown
            ? chunkDoc
            : null,
        topInset: readerTopInset,
      );
    }
    final nativeContent = _DocumentTextScaleScope(
      key: ValueKey('reader-content-${_document.id}'),
      textScale: _textScale,
      child: _document.kind == DocumentKind.markdown
          ? _MarkdownView(
              data: _document.content,
              document: _document,
              topInset: readerTopInset,
              horizontalInset: horizontalInset,
              controller: _scrollController,
              headingKeys: _markdownHeadingKeys,
              bottomInset: readerBottomInset,
              imageCache: _imageCache,
              chunkDocument: useChunkedMarkdown ? chunkDoc : null,
              chunkedMarkdownKey: _chunkedMarkdownKey,
              initialChunkIndex: _initialChunkIndex,
              onInteractiveTap: _suppressChromeToggle,
              onToggleTaskCheckbox: widget.readOnly
                  ? null
                  : _toggleMarkdownTaskCheckbox,
              onSelectionChanged: _markdownSelectionChanged,
              clearAfterCopy: _expandedMarkdownSelection,
              expandedForSelectAll: _expandedMarkdownSelection,
              onSelectAllFromSegmented: (region) {
                if (_expandedMarkdownSelection) {
                  region.selectAll(SelectionChangedCause.toolbar);
                  return;
                }
                // The segmented ListView only mounts nearby paragraphs. A
                // selection spanning missing children is invalid. Materialize
                // the full document for this explicit Select All action.
                final anchor = _chunkedMarkdownKey.currentState?.captureAnchor();
                final position = _scrollController.position;
                _beforeSelectAll = ReadingProgress(
                  offset: math.max(0, position.pixels),
                  extent: math.max(0, position.maxScrollExtent),
                  layout: _layout,
                  textScale: _textScale,
                  sectionIndex: anchor?.sectionIndex,
                  sectionOffset: anchor?.sectionOffset ?? 0,
                  savedFraction: anchor?.fraction,
                );
                region.clearSelection();
                _hasActiveSelection = false;
                setState(() => _expandedMarkdownSelection = true);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  // The replacement body needs a layout frame and a separate
                  // selection-registration frame before Select All is valid.
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted && region.mounted) {
                        region.selectAll(SelectionChangedCause.toolbar);
                      }
                    });
                    WidgetsBinding.instance.scheduleFrame();
                  });
                  WidgetsBinding.instance.scheduleFrame();
                });
              },
            )
          : _txtSource != null
          ? ChunkedTxtView(
              key: _txtKey,
              source: _txtSource!,
              initialIndex: _initialChunkIndex,
              topInset: readerTopInset,
              horizontalInset: horizontalInset,
              bottomInset: readerBottomInset + progressHeight,
              controller: _scrollController,
              onSelectionChanged: (selected) => _hasActiveSelection = selected,
            )
          : _document.kind == DocumentKind.txt
          ? _PlainTextView(
              data: _document.content,
              topInset: readerTopInset,
              horizontalInset: horizontalInset,
              bottomInset: readerBottomInset + progressHeight,
              controller: _scrollController,
              onSelectionChanged: (hasSelection) =>
                  _hasActiveSelection = hasSelection,
            )
          : useWebView
          ? WebViewHtmlView(
              key: _webViewKey,
              mediaLoader: (source) =>
                  MoyueStorageService.instance.linkedMedia(_document, source),
              onOpenNativeReader: () {
                setState(() {
                  _useNativeHtmlForDocument = true;
                  overlayTone.value = null;
                });
              },
              data: _document.content,
              resourceLoader: (source) => MoyueStorageService.instance
                  .readLinkedResource(_document, source),
              topInset: readerTopInset,
              bottomInset: readerBottomInset,
              textScale: _textScale,
              fallbackSurfaceColor: readerSurface,
              topLeadingXRatio: topLeadingXRatio,
              topActionXRatio: topActionXRatio,
              bottomSlotXRatios: bottomSlotXRatios,
              onOverlayBrightnessChanged: updateOverlayTone,
              initialProgress: _progressFuture,
              progressLayout: _layout,
              onReadingPosition: (progress) {
                if (!mounted) return;
                _progressSession.record(progress);
                if (WidgetsBinding.instance.lifecycleState !=
                    AppLifecycleState.resumed) {
                  unawaited(_progressSession.flush());
                }
              },
            )
          : NativeHtmlView(
              key: _htmlKey,
              controller: _scrollController,
              padding: EdgeInsets.fromLTRB(
                horizontalInset,
                readerTopInset,
                horizontalInset,
                readerBottomInset,
              ),
              layout: _layout,
              takeProgress: _takeHtmlProgress,
              onSelectionChanged: (value) => _hasActiveSelection = value,
              onNavigate: _takeOverReading,
              data: _document.content,
              documentId: _document.folderId == null ? null : _document.id,
              fingerprint: _contentHash,
              resourceCacheKey: _document.id,
              mediaLoader: (source) =>
                  MoyueStorageService.instance.linkedMedia(_document, source),
              onMediaInteraction: _suppressChromeToggle,
              imageCache: _imageCache,
              resourceLoader: (source) => MoyueStorageService.instance
                  .readLinkedResource(_document, source),
            ),
    );
    final interactiveContent = useWebView
        ? nativeContent
        : Listener(
            key: const ValueKey('reader-immersive-tap-area'),
            behavior: HitTestBehavior.translucent,
            onPointerDown: _handlePointerDown,
            onPointerMove: _handlePointerMove,
            onPointerUp: _handlePointerUp,
            onPointerCancel: _handlePointerCancel,
            child: nativeContent,
          );
    final readerContent = NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) {
        if (notification.depth == 0 &&
            notification.metrics.axis == Axis.vertical) {
          final anchor = _captureTextAnchor();
          _updateScrollProgress(anchor: anchor);
          if (_userNavigated) _recordNativePosition(anchor: anchor);
        }
        return false;
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: _onReaderScroll,
        child: _documentLoadFailed
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(context.l10n.documentReadFailed),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: () => unawaited(_loadDocumentContent()),
                      child: Text(context.l10n.retryOperation),
                    ),
                  ],
                ),
              )
            : !bodyReady
            ? const SizedBox.expand()
            : interactiveContent,
      ),
    );
    final chromeShowDuration = moyueMotionDuration(
      context,
      const Duration(milliseconds: 300),
    );
    final chromeHideDuration = moyueMotionDuration(
      context,
      const Duration(milliseconds: 380),
    );
    // 墨模式下前景色固定由纸墨灰阶决定，跳过逐帧采样以省电。
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) unawaited(_saveReadingPosition());
      },
      child: RepaintBoundary(
        child: Scaffold(
          backgroundColor: readerSurface,
          resizeToAvoidBottomInset: false,
          body: MoyueFloatingMediaHost(
            onCaptureReturnAnchor: _captureFloatingMediaReturnAnchor,
            onJumpToReturnAnchor: _jumpToFloatingMediaReturnAnchor,
            onInteraction: _suppressChromeToggle,
            child: Stack(
              fit: StackFit.expand,
              children: [
              if (inkDocumentLayout) ...[
                Positioned.fill(
                  child: ColoredBox(color: readerSurface, child: readerContent),
                ),
                if ((display?.isInkMode ?? false) && !useWebView)
                  const Positioned.fill(child: MoyueInkPaperTexture()),
                Positioned.fill(
                  child: InkPageTurnGuideOverlay(
                    controller: _inkPageGuide,
                    horizontalInset: horizontalInset,
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ListenableBuilder(
                    listenable: Listenable.merge([
                      _chromeVisible,
                      _readerMenuVisible,
                    ]),
                    builder: (context, _) {
                      if (_chromeVisible.value || _readerMenuVisible.value) {
                        return const SizedBox.shrink();
                      }
                      return _DocumentInkFooter(
                        key: const ValueKey('ink-book-footer'),
                        title: _document.title,
                        progress: _scrollProgress,
                      );
                    },
                  ),
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: ValueListenableBuilder<bool>(
                    valueListenable: _chromeVisible,
                    builder: (context, visible, _) {
                      if (!visible) return const SizedBox.shrink();
                      final canRename =
                          !widget.readOnly && _document.folderId != null;
                      return InkDocumentHeader(
                        key: const ValueKey('ink-reader-header'),
                        title: _document.title,
                        onBack: _leaveReader,
                        onTitleTap: canRename ? _renameCurrentDocument : null,
                        trailing: !widget.readOnly && _document.kind.isEditable
                            ? IconButton(
                                icon: const Icon(Icons.edit_outlined, size: 20),
                                tooltip: _document.kind == DocumentKind.txt
                                    ? context.l10n.editTxt
                                    : context.l10n.editMarkdown,
                                color: Theme.of(context).colorScheme.onSurface,
                                onPressed: _editDocument,
                              )
                            : null,
                      );
                    },
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ListenableBuilder(
                    listenable: Listenable.merge([
                      _chromeVisible,
                      _readerMenuVisible,
                    ]),
                    builder: (context, _) {
                      if (!_chromeVisible.value || _readerMenuVisible.value) {
                        return const SizedBox.shrink();
                      }
                      return _DocumentInkToolbar(
                        key: const ValueKey('ink-reader-toolbar'),
                        textScale: _textScale,
                        onTableOfContents: () =>
                            _showTableOfContents(ModalRoute.of(context)),
                        onDecreaseText: () => setState(
                          () => _textScale = (_textScale - 0.1).clamp(0.8, 1.4),
                        ),
                        onIncreaseText: () => setState(
                          () => _textScale = (_textScale + 0.1).clamp(0.8, 1.4),
                        ),
                        onShare: _shareDocument,
                      );
                    },
                  ),
                ),
              ] else
                // Single screen-level hoisted backdrop group shared by both the
                // top header and bottom toolbar: cuts full-screen Impeller blur
                // captures in half (2 passes total instead of 4) and disables
                // completely once chrome finishes sliding off-screen.
                Positioned.fill(
                  child: ListenableBuilder(
                    listenable: Listenable.merge([
                      _chromeVisible,
                      _chromeBackdrop,
                    ]),
                    child: Positioned.fill(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Positioned.fill(
                            child: useWebView || inkMode
                                ? MoyuePaperSurface(
                                    color: readerSurface,
                                    useAppBackdrop: adaptivePaper,
                                    child: readerContent,
                                  )
                                : ReaderOverlayToneSampler(
                                    backgroundColor: readerSurface,
                                    enabledListenable: _chromeVisible,
                                    topSampleY: readerTopInset - 43,
                                    bottomSampleY:
                                        mediaSize.height -
                                        readerBottomInset +
                                        48,
                                    topLeadingXRatio: topLeadingXRatio,
                                    topActionXRatio: topActionXRatio,
                                    bottomSlotXRatios: bottomSlotXRatios,
                                    onChanged: updateOverlayTone,
                                    child: MoyuePaperSurface(
                                      color: readerSurface,
                                      useAppBackdrop: adaptivePaper,
                                      child: readerContent,
                                    ),
                                  ),
                          ),
                          if (!useWebView && !inkMode)
                            Positioned(
                              top: 0,
                              left: 0,
                              right: 0,
                              child: ReaderTopEdgeScrim(
                                surfaceColor: readerSurface,
                                topPadding: mediaPadding.top,
                              ),
                            ),
                        ],
                      ),
                    ),
                    builder: (context, backdrop) => Stack(
                      key: const ValueKey('reader-chrome-backdrop-group'),
                      fit: StackFit.expand,
                      children: [
                        backdrop!,
                        Positioned.fill(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                                Positioned(
                                  top: 0,
                                  left: 0,
                                  right: 0,
                                  child: ValueListenableBuilder<bool>(
                                    valueListenable: _chromeVisible,
                                    builder: (context, visible, child) {
                                      final showHeader = useWebView || visible;
                                      return MoyueFloatingGlassMotion(
                                        key: const ValueKey(
                                          'reader-chrome-header',
                                        ),
                                        visible: showHeader,
                                        hiddenOffset: const Offset(0, -1.2),
                                        duration: chromeShowDuration,
                                        reverseDuration: chromeHideDuration,
                                        onBackdropNeededChanged: (needed) =>
                                            _chromeBackdrop.update(
                                              header: needed,
                                            ),
                                        child: child!,
                                      );
                                    },
                                    child: SafeArea(
                                      bottom: false,
                                      child: Padding(
                                        padding: EdgeInsets.fromLTRB(
                                          chromeHorizontalInset,
                                          8,
                                          chromeHorizontalInset,
                                          0,
                                        ),
                                        child: ValueListenableBuilder<
                                          ReaderOverlayTone?
                                        >(
                                          valueListenable: overlayTone,
                                          builder: (context, tone, _) {
                                            final titleColor =
                                                moyueGlassForeground(
                                                  context,
                                                  tone?.topTitle ??
                                                      fallbackBrightness,
                                                );
                                              final canEdit =
                                                  !widget.readOnly &&
                                                  _document.kind.isEditable;
                                              final canRename =
                                                  !widget.readOnly &&
                                                  _document.folderId != null;
                                              return FloatingDocumentHeader(
                                                title: _document.title,
                                                titleHeroTag:
                                                    widget.titleHeroTag,
                                                shareBackdrop: false,
                                                onBack: _leaveReader,
                                                onTitleTap: canRename
                                                    ? _renameCurrentDocument
                                                    : null,
                                                actionIcon: canEdit
                                                    ? Icons.edit_outlined
                                                    : null,
                                                actionLabel: canEdit
                                                    ? (_document.kind ==
                                                              DocumentKind.txt
                                                          ? context.l10n.editTxt
                                                          : context
                                                                .l10n
                                                                .editMarkdown)
                                                    : null,
                                                onAction: canEdit
                                                    ? _editDocument
                                                    : null,
                                                foregroundColor: titleColor,
                                                leadingForegroundColor:
                                                    moyueGlassForeground(
                                                      context,
                                                      tone?.topLeading ??
                                                          fallbackBrightness,
                                                    ),
                                                titleForegroundColor:
                                                    titleColor,
                                                actionForegroundColor:
                                                    moyueGlassForeground(
                                                      context,
                                                      tone?.topAction ??
                                                          fallbackBrightness,
                                                    ),
                                              );
                                          },
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  left: chromeHorizontalInset,
                                  right: chromeHorizontalInset,
                                  bottom:
                                      MediaQuery.paddingOf(context).bottom + 12,
                                  height: 64 + progressHeight,
                                  child: ListenableBuilder(
                                    listenable: Listenable.merge([
                                      _chromeVisible,
                                      _readerMenuVisible,
                                    ]),
                                    builder: (context, child) {
                                      if (_readerMenuVisible.value) {
                                        return const SizedBox.shrink();
                                      }
                                      final showToolbar =
                                          useWebView || _chromeVisible.value;
                                      return MoyueFloatingGlassMotion(
                                        key: const ValueKey(
                                          'reader-chrome-toolbar',
                                        ),
                                        visible: showToolbar,
                                        hiddenOffset: const Offset(0, 1.35),
                                        duration: chromeShowDuration,
                                        reverseDuration: chromeHideDuration,
                                        onBackdropNeededChanged: (needed) =>
                                            _chromeBackdrop.update(
                                              toolbar: needed,
                                            ),
                                        child: child!,
                                      );
                                    },
                                    child: ValueListenableBuilder<
                                      ReaderOverlayTone?
                                    >(
                                      valueListenable: overlayTone,
                                      builder: (context, tone, _) {
                                        final shareSlot = useWebView ? 1 : 3;
                                        return _DocumentToolbar(
                                          txtProgress: _txtProgressVisible
                                              ? _scrollProgress
                                              : null,
                                          showTextControls: !useWebView,
                                          onTableOfContents: () =>
                                              _showTableOfContents(
                                                ModalRoute.of(context),
                                              ),
                                          onDecreaseText: () => setState(
                                            () => _textScale =
                                                (_textScale - 0.1).clamp(
                                                  0.8,
                                                  1.4,
                                                ),
                                          ),
                                          onIncreaseText: () => setState(
                                            () => _textScale =
                                                (_textScale + 0.1).clamp(
                                                  0.8,
                                                  1.4,
                                                ),
                                          ),
                                          onShare: _shareDocument,
                                          tocForegroundColor:
                                              moyueGlassForeground(
                                                context,
                                                tone?.bottomAt(0) ??
                                                    fallbackBrightness,
                                              ),
                                          decreaseForegroundColor:
                                              moyueGlassForeground(
                                                context,
                                                tone?.bottomAt(1) ??
                                                    fallbackBrightness,
                                              ),
                                          increaseForegroundColor:
                                              moyueGlassForeground(
                                                context,
                                                tone?.bottomAt(2) ??
                                                    fallbackBrightness,
                                              ),
                                          shareForegroundColor:
                                              moyueGlassForeground(
                                                context,
                                                tone?.bottomAt(shareSlot) ??
                                                    fallbackBrightness,
                                              ),
                                        );
                                      },
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                  ),
                ),
              Positioned.fill(
                child: ValueListenableBuilder<String?>(
                  valueListenable: _readerMessage,
                  builder: (context, message, _) =>
                      MoyueTransientMessageOverlay(
                        message: message,
                        bottomInset: MediaQuery.paddingOf(context).bottom + 88,
                        onDismiss: _dismissMessage,
                      ),
                ),
              ),
            ],
          ),
          ),
        ),
      ),
    );
  }

  Object? _captureFloatingMediaReturnAnchor() {
    final chunked = _htmlKey.currentState?.captureAnchor() ??
        _chunkedMarkdownKey.currentState?.captureAnchor();
    if (chunked != null) return chunked;
    if (_scrollController.hasClients) return _scrollController.offset;
    return null;
  }

  Future<void> _jumpToFloatingMediaReturnAnchor(Object? anchor) async {
    if (anchor is ReaderChunkAnchor) {
      final html = _htmlKey.currentState;
      if (html != null) {
        html.jumpToSection(
          anchor.sectionIndex,
          sectionOffset: anchor.sectionOffset,
        );
        return;
      }
      _chunkedMarkdownKey.currentState?.jumpToSection(
        anchor.sectionIndex,
        sectionOffset: anchor.sectionOffset,
      );
      return;
    }
    if (anchor is double && _scrollController.hasClients) {
      final position = _scrollController.position;
      final target = anchor.clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      final duration = moyueMotionDuration(
        context,
        const Duration(milliseconds: 340),
      );
      if (duration == Duration.zero) {
        _scrollController.jumpTo(target);
      } else {
        await _scrollController.animateTo(
          target,
          duration: duration,
          curve: Curves.easeOutCubic,
        );
      }
    }
  }

  void _suppressChromeToggle() {
    _suppressNextChromeToggle = true;
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (_tapPointerId != null) {
      // Multi-touch cancels single-tap toggle.
      _tapMoved = true;
      return;
    }
    _tapPointerId = event.pointer;
    _tapDownPosition = event.position;
    _tapDownAt = DateTime.now();
    _tapMoved = false;
    _suppressNextChromeToggle = _hasActiveSelection;
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (event.pointer != _tapPointerId || _tapDownPosition == null) return;
    if ((event.position - _tapDownPosition!).distance > 10) {
      _tapMoved = true;
    }
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (event.pointer != _tapPointerId) return;
    _tapPointerId = null;
    _tapDownPosition = null;
    _tapDownAt = null;
    _tapMoved = false;
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (event.pointer != _tapPointerId) return;
    final downAt = _tapDownAt;
    final moved = _tapMoved;
    final position = event.position;
    _tapPointerId = null;
    _tapDownPosition = null;
    _tapDownAt = null;
    _tapMoved = false;
    if (moved || downAt == null) return;
    if (DateTime.now().difference(downAt) > const Duration(milliseconds: 280)) {
      return;
    }
    scheduleMicrotask(() {
      if (!mounted) return;
      final suppressed = _suppressNextChromeToggle;
      _suppressNextChromeToggle = false;
      if (suppressed) return;
      final inkMode =
          DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false;
      if (inkMode && !_usesWebView) {
        if (_chromeVisible.value) {
          _chromeVisible.value = false;
          return;
        }
        final size = MediaQuery.sizeOf(context);
        final leftHanded = DisplayPreferencesScope.isLeftHandedOf(context);
        if (leftHanded) {
          if (position.dx > size.width * 0.78) {
            _stepPage(-1);
            return;
          }
          if (position.dx < size.width * 0.22 ||
              position.dy > size.height * 0.75) {
            _stepPage(1);
            return;
          }
        } else {
          if (position.dx < size.width * 0.22) {
            _stepPage(-1);
            return;
          }
          if (position.dx > size.width * 0.78 ||
              position.dy > size.height * 0.75) {
            _stepPage(1);
            return;
          }
        }
      }
      _toggleChrome();
    });
  }

  void _toggleChrome() {
    if (_readerMenuVisible.value) return;
    _inkPageGuide.clear();
    _chromeVisible.value = !_chromeVisible.value;
  }

  Future<void> _renameCurrentDocument() async {
    if (widget.readOnly || _document.folderId == null) return;
    final renamed = await renameReadingDocument(
      context,
      _document,
      rename: widget.onRenameDocument,
    );
    if (mounted && renamed != null) setState(() => _document = renamed);
  }

  Future<void> _editDocument() async {
    final hasRssLink = await RssArticleCacheService.instance
        .hasRssLinkForDocument(_document.id);
    if (!mounted) return;
    if (hasRssLink) {
      final l10n = context.l10n;
      final confirmed = await showMoyueDialog<bool>(
        context: context,
        builder: (dialogContext) => moyueAlertDialog(
          title: Text(l10n.rssEditWarningTitle),
          content: Text(l10n.rssEditWarningBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(l10n.continueEditing),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    _recordNativePosition();
    unawaited(_progressSession.flush());
    Navigator.of(context).restorablePush<ReadingDocument?>(
      documentEditorRoute,
      arguments: markdownEditorArguments(_document),
    );
  }

  Future<void> _reloadDocument() async {
    final changed = MoyueStorageService.instance.changedDocument;
    if (changed != null && changed.id != _document.id) return;
    final generation = ++_reloadGeneration;
    if (changed != null) {
      // A covered reader does not need to parse each intermediate autosave.
      if (mounted && _covered) {
        _pendingRevision = changed;
      } else if (mounted) {
        _pendingRevision = null;
        _applyUpdatedDocument(changed, fromEditor: true);
      }
      return;
    }
    _pendingRevision = null;
    try {
      final documents = await MoyueStorageService.instance.loadDocuments();
      final folders = await MoyueStorageService.instance.loadFolders();
      final allDocuments = [
        ...documents,
        ...folders.expand((folder) => folder.documents),
      ];
      final matches = allDocuments.where((item) => item.id == _document.id);
      if (mounted && generation == _reloadGeneration && matches.isNotEmpty) {
        if (_useTxtBlocks(matches.first)) {
          final next = matches.first;
          if (next.updatedAt != _document.updatedAt ||
              next.bookEncoding != _document.bookEncoding ||
              next.relativePath != _document.relativePath) {
            _applyUpdatedDocument(next);
          }
          return;
        }
        final next = await MoyueStorageService.instance.readDocument(
          matches.first,
        );
        if (!mounted || generation != _reloadGeneration) return;
        _applyUpdatedDocument(next);
      }
    } on Object {
      // Keep the already-open content if an external file disappeared.
    }
  }

  void _applyUpdatedDocument(ReadingDocument next, {bool fromEditor = false}) {
    if (_txtSource != null || _useTxtBlocks(next)) {
      // 编辑或切换编码后旧偏移失效，按原阅读比例定位新版正文。
      final anchor = _captureTextAnchor();
      if (anchor != null) {
        _restoreProgress = ReadingProgress(
          offset: 0,
          extent: 0,
          layout: _layout,
          textScale: _textScale,
          sectionIndex: anchor.sectionIndex,
          sectionOffset: anchor.sectionOffset,
          savedFraction: anchor.fraction,
        );
      }
      setState(() {
        _document = next.metadata;
        _txtSource = null;
      });
      unawaited(_loadDocumentContent());
      return;
    }
    final contentChanged =
        next.content != _document.content || next.kind != _document.kind;
    if (next.content != _document.content ||
        next.updatedAt != _document.updatedAt) {
      // Editor attachments have unique names. A text change does not
      // invalidate the bytes or dimensions of unchanged image references.
      if (!fromEditor) _imageCache.clear();
      if (next.content != _document.content) {
        _contentHash =
            next.contentFingerprint ?? readingContentFingerprint(next.content);
      }
    }
    setState(() {
      _document = next;
      _expandedMarkdownSelection = false;
      if (contentChanged) _resetMarkdownChunks();
      _prepareMarkdownChunks();
    });
  }

  void _resetMarkdownChunks() {
    _chunkedContent = null;
    _chunkDocument = null;
    _chunksPending = false;
  }

  Future<List<_DocumentHeading>> get _headings {
    if (_cachedHeadings == null ||
        _headingsContent != _document.content ||
        _headingsKind != _document.kind) {
      _headingsContent = _document.content;
      _headingsKind = _document.kind;
      final input = (_document.kind, _document.content);
      _cachedHeadings =
          _document.content.length < backgroundDocumentTextThreshold
          ? Future.sync(() => _parseHeadings(input))
          : compute(
              _parseHeadings,
              input,
              debugLabel: 'Read document headings',
            );
    }
    return _cachedHeadings!;
  }

  static List<_DocumentHeading> _parseHeadings((DocumentKind, String) input) {
    final (kind, content) = input;
    if (kind == DocumentKind.txt) {
      return const <_DocumentHeading>[];
    }
    if (kind == DocumentKind.markdown) {
      final nodes = md.Document(
        extensionSet: md.ExtensionSet.gitHubWeb,
        blockSyntaxes: [MediaBlockSyntax(), ...buildMoyueMarkdownBlockSyntaxes()],
        inlineSyntaxes: [MediaInlineSyntax(), ...buildMoyueMarkdownInlineSyntaxes()],
      ).parseLines(content.split('\n'));
      final headingElements = <md.Element>[];
      void collect(md.Node node) {
        if (node is! md.Element) return;
        if (RegExp(r'^h[1-6]$').hasMatch(node.tag)) {
          headingElements.add(node);
          return;
        }
        for (final child in node.children ?? const <md.Node>[]) {
          collect(child);
        }
      }

      for (final node in nodes) {
        collect(node);
      }
      var index = 0;
      var searchOffset = 0;
      return headingElements
          .map((element) {
            final title = element.textContent.trim();
            final offset = content.indexOf(title, searchOffset);
            if (offset >= 0) searchOffset = offset + title.length;
            return _DocumentHeading(
              index: index++,
              level: int.parse(element.tag.substring(1)),
              title: title,
              offset: offset < 0 ? 0 : offset,
            );
          })
          .toList(growable: false);
    }
    final matches = RegExp(
      r'<h([1-6])(?:\s[^>]*)?>([\s\S]*?)</h\1>',
      caseSensitive: false,
    ).allMatches(content);
    return matches.indexed
        .map(
          (entry) => _DocumentHeading(
            index: entry.$1,
            level: int.parse(entry.$2.group(1)!),
            title: entry.$2.group(2)!.replaceAll(RegExp(r'<[^>]+>'), '').trim(),
            offset: entry.$2.start,
          ),
        )
        .where((heading) => heading.title.isNotEmpty)
        .toList(growable: false);
  }

  Future<void> _showTableOfContents(ModalRoute<dynamic>? route) async {
    if (_showingContents) return;
    _showingContents = true;
    try {
      final document = _document;
      final pending = _headings;
      List<_DocumentHeading> headings;
      try {
        headings = await pending;
      } on Object catch (error, stack) {
        if (identical(_cachedHeadings, pending)) _cachedHeadings = null;
        logMoyueFailure('Read document headings', error, stack);
        if (mounted && route?.isCurrent != false) {
          _message(context.l10n.operationRetryHint);
        }
        return;
      }
      if (!mounted ||
          route?.isCurrent == false ||
          document.id != _document.id ||
          document.kind != _document.kind ||
          document.content != _document.content) {
        return;
      }
      await _openContentsMenu(headings);
    } finally {
      _showingContents = false;
    }
  }

  Future<void> _openContentsMenu(List<_DocumentHeading> headings) async {
    if (headings.isEmpty) {
      _message(context.l10n.documentHasNoHeadings);
      return;
    }
    final selected = await _showReaderActionMenu<_DocumentHeading>(
      title: context.l10n.tableOfContents,
      message: context.l10n.chooseHeadingToJump,
      actions: [
        for (final heading in headings)
          MoyueMenuAction(
            value: heading,
            label: heading.title,
            icon: heading.level <= 2
                ? Icons.segment_rounded
                : Icons.subdirectory_arrow_right_rounded,
            indentLevel: heading.level - 1,
          ),
      ],
    );
    if (selected != null && mounted) await _scrollToHeading(selected);
  }

  Future<void> _scrollToHeading(_DocumentHeading heading) async {
    _takeOverReading();
    final reduceMotion =
        DisplayPreferencesScope.maybeOf(context)?.effectiveReduceMotion ??
        false;
    if (_document.kind == DocumentKind.html) {
      if ((DisplayPreferencesScope.maybeOf(context)?.htmlWebViewEnabled ??
              false) &&
          await _webViewKey.currentState?.scrollToHeading(heading.index) ==
              true) {
        return;
      }
      if (await _htmlKey.currentState?.scrollToHeading(heading.index) == true) {
        return;
      }
    } else {
      final headingContext =
          _markdownHeadingKeys[heading.index]?.currentContext;
      if (headingContext != null) {
        final duration = moyueMotionDuration(
          context,
          const Duration(milliseconds: 320),
        );
        await Scrollable.ensureVisible(
          headingContext,
          duration: duration,
          curve: Curves.easeOutCubic,
          alignment: 0.04,
        );
        return;
      }
      final chunkedState = _chunkedMarkdownKey.currentState;
      final chunkDoc = _chunkDocument;
      if (chunkedState != null && chunkDoc != null && chunkDoc.isMultiChunk) {
        final targetChunk = chunkDoc.chunkIndexForCharOffset(heading.offset);
        chunkedState.jumpToSection(targetChunk);
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
        final alignedContext =
            _markdownHeadingKeys[heading.index]?.currentContext;
        if (alignedContext != null && alignedContext.mounted) {
          await Scrollable.ensureVisible(
            alignedContext,
            duration: Duration.zero,
            alignment: 0.04,
          );
        }
        final anchor = _captureTextAnchor();
        _updateScrollProgress(anchor: anchor);
        _recordNativePosition(anchor: anchor);
        return;
      }
    }
    if (!_scrollController.hasClients) return;
    final length = _document.content.length;
    final ratio = length == 0 ? 0.0 : heading.offset / length;
    final position = _scrollController.position;
    final offset = position.minScrollExtent +
        (position.maxScrollExtent - position.minScrollExtent) * ratio;
    if (reduceMotion) {
      _scrollController.jumpTo(offset);
    } else {
      await _scrollController.animateTo(
        offset,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _shareDocument() async {
    var capturingImage = false;
    try {
      if (_document.kind == DocumentKind.html) {
        await SystemShareService.shareDocument(context, _document);
        return;
      }
      final isTxt = _document.kind == DocumentKind.txt;
      final option = await _showReaderActionMenu<_MarkdownShareOption>(
        title: isTxt
            ? context.l10n.shareTxt
            : context.l10n.shareMarkdown,
        message: context.l10n.chooseMarkdownShareFormat,
        actions: [
          MoyueMenuAction(
            value: _MarkdownShareOption.file,
            label: isTxt
                ? context.l10n.shareAsTxtFile
                : context.l10n.shareAsFile,
            icon: Icons.description_outlined,
          ),
          MoyueMenuAction(
            value: _MarkdownShareOption.text,
            label: context.l10n.shareAsText,
            icon: Icons.text_snippet_outlined,
          ),
          MoyueMenuAction(
            value: _MarkdownShareOption.image,
            label: context.l10n.shareAsImage,
            icon: Icons.image_outlined,
          ),
        ],
      );
      if (option == null || !mounted) return;
      // 分享文件直接使用原文件，只有复制全文和长图才需要完整解码。
      final content = _txtSource != null && option != _MarkdownShareOption.file
          ? (await MoyueStorageService.instance.readDocument(_document)).content
          : _document.content;
      if (!mounted) return;
      switch (option) {
        case _MarkdownShareOption.file:
          await SystemShareService.shareDocument(context, _document);
          return;
        case _MarkdownShareOption.text:
          await SystemShareService.shareText(
            context,
            text: content,
            subject: _document.title,
          );
          return;
        case _MarkdownShareOption.image:
          if (_exportingShareImage) return;
          _exportingShareImage = true;
          capturingImage = true;
          final progressMessage = ValueNotifier<String>(
            context.l10n.exportingShareImage,
          );
          showMoyueSnackBar(
            context,
            progressMessage.value,
            autoDismiss: false,
            owner: _shareExportToastOwner,
            messageListenable: progressMessage,
          );
          late final Uint8List bytes;
          try {
            bytes = await _captureEntireMarkdown(
              content: content,
              onProgress: (current, total) {
                if (!mounted) return;
                progressMessage.value = context.l10n
                    .exportingShareImageProgress(current, total);
              },
            );
          } finally {
            _exportingShareImage = false;
            dismissMoyueOverlayMessage(owner: _shareExportToastOwner);
            progressMessage.dispose();
          }
          capturingImage = false;
          if (!mounted) return;
          await SystemShareService.shareMarkdownImage(
            context,
            bytes: bytes,
            title: _document.title,
          );
          return;
      }
    } on Object catch (error, stack) {
      logMoyueFailure('Share document', error, stack);
      if (!mounted) return;
      final l10n = context.l10n;
      _message(switch (error) {
        _ShareImageTooLarge() => l10n.shareImageTooLarge,
        _ when capturingImage => l10n.shareImageRetryAsFile,
        _ => l10n.shareDocumentFailed(documentFailureMessage(context, error)),
      });
    }
  }

  Future<T?> _showReaderActionMenu<T>({
    required List<MoyueMenuAction<T>> actions,
    String? title,
    String? message,
  }) async {
    if (_readerMenuVisible.value) return null;
    _readerMenuVisible.value = true;
    try {
      return await showMoyueActionMenu<T>(
        context: context,
        title: title,
        message: message,
        actions: actions,
      );
    } finally {
      if (mounted) _readerMenuVisible.value = false;
    }
  }

  /// 单次分片渲染的最大物理像素高度。
  /// 2000 同时是 2.0 与 2.5 倍率的整除数（对应 1000dp / 800dp），确保分片边界
  /// 精确落在整数物理像素线上、无 1px 接缝，且单片 GPU 纹理与内存占用极低。
  static const int _maxShareSlicePixels = 2000;

  /// 单张拼接长图的物理像素总高安全上限（约 180+ 屏手机阅读高度）。
  static const int _maxShareTotalPixelHeight = 150000;

  Future<Uint8List> _captureEntireMarkdown({
    required String content,
    void Function(int current, int total)? onProgress,
  }) async {
    final errorMessage = context.l10n.cannotCreateShareImage;
    final rootOverlay = Overlay.of(context, rootOverlay: true);
    final boundaryKey = GlobalKey();
    final captureWidth = (MediaQuery.sizeOf(context).width - 32).clamp(
      320.0,
      680.0,
    );
    // 锁死最低清晰度为 2.0x（高分屏 2.5x），并量化到 0.5 步进，避免长文因
    // 压低 pixelRatio 导致文字发糊，同时让分片坐标对齐整数物理像素。
    final pixelRatio =
        (MediaQuery.devicePixelRatioOf(context).clamp(2.0, 2.5) * 2).round() /
        2.0;
    final isTxt = _document.kind == DocumentKind.txt;
    final loadedImages = isTxt
        ? const <String, ui.Image>{}
        : await _loadMarkdownShareImages();
    if (!mounted) {
      for (final image in loadedImages.values) {
        image.dispose();
      }
      throw StateError(errorMessage);
    }

    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (overlayContext) => Positioned.fill(
        child: IgnorePointer(
          child: Opacity(
            // RenderOpacity quantizes alpha to 8 bits. Keep it just above the
            // zero-alpha paint cutoff so the temporary boundary is genuinely
            // painted while remaining visually imperceptible.
            opacity: 1 / 255,
            child: SingleChildScrollView(
              clipBehavior: Clip.none,
              child: Align(
                alignment: Alignment.topCenter,
                child: _ShareCaptureBoundary(
                  key: boundaryKey,
                  child: MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: TextScaler.linear(_textScale)),
                    child: Material(
                      color: moyueMarkdownPaletteOf(context).surface,
                      child: SizedBox(
                        width: captureWidth,
                        child: isTxt
                            ? _PlainTextShareCanvas(data: content)
                            : _MarkdownShareCanvas(
                                data: _document.content,
                                images: loadedImages,
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    rootOverlay.insert(entry);
    try {
      final boundary = await _waitForPaintedBoundary(boundaryKey, errorMessage);
      final size = boundary.size;
      final totalPixelWidth = (size.width * pixelRatio).ceil();
      final totalPixelHeight = (size.height * pixelRatio).ceil();
      if (totalPixelWidth <= 0 || totalPixelHeight <= 0) {
        throw StateError(errorMessage);
      }
      if (totalPixelHeight > _maxShareTotalPixelHeight) {
        throw const _ShareImageTooLarge();
      }

      // 短文档直接单次截取，避免不必要的分片与重编码开销。
      if (totalPixelHeight <= _maxShareSlicePixels) {
        final image = await boundary.toImage(pixelRatio: pixelRatio);
        try {
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          if (data == null) throw StateError(errorMessage);
          return data.buffer.asUint8List();
        } finally {
          image.dispose();
        }
      }

      // 长文档按安全高度分片高清渲染，并流式纵向拼接为一张完整高清 PNG。
      final sliceCount = (totalPixelHeight / _maxShareSlicePixels).ceil();
      final stitcher = PngVerticalStitcher(width: totalPixelWidth);
      var pixelTop = 0;
      for (var sliceIndex = 0; sliceIndex < sliceCount; sliceIndex++) {
        if (!mounted) throw StateError(errorMessage);
        onProgress?.call(sliceIndex + 1, sliceCount);
        await Future<void>.delayed(Duration.zero);
        final remainingPixels = totalPixelHeight - pixelTop;
        if (remainingPixels <= 0) break;
        final expectedSlicePixels = math.min(
          _maxShareSlicePixels,
          remainingPixels,
        );
        final bounds = Rect.fromLTWH(
          0,
          pixelTop / pixelRatio,
          size.width,
          expectedSlicePixels / pixelRatio,
        );
        final sliceImage = await boundary.captureRect(
          bounds,
          pixelRatio: pixelRatio,
        );
        if (sliceImage == null) throw StateError(errorMessage);
        try {
          final raw = await sliceImage.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          if (raw == null) throw StateError(errorMessage);
          stitcher.addRgbaSlice(
            rgbaBytes: raw.buffer.asUint8List(
              raw.offsetInBytes,
              raw.lengthInBytes,
            ),
            sliceWidth: sliceImage.width,
            sliceHeight: sliceImage.height,
            maxRows: expectedSlicePixels,
          );
        } finally {
          sliceImage.dispose();
        }
        pixelTop += expectedSlicePixels;
      }
      return stitcher.finish();
    } finally {
      entry.remove();
      // Unmount the temporary canvas before disposing the static image frames
      // referenced by RawImage widgets inside it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final loadedImage in loadedImages.values) {
          loadedImage.dispose();
        }
      });
      WidgetsBinding.instance.scheduleFrame();
    }
  }

  Future<_RenderShareCaptureBoundary> _waitForPaintedBoundary(
    GlobalKey boundaryKey,
    String errorMessage,
  ) async {
    // Markdown layout and image decoding can each request an additional frame.
    // Explicitly schedule fresh frames because awaiting endOfFrame twice can
    // otherwise observe the same already-completed frame.
    for (var attempt = 0; attempt < 8; attempt++) {
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
      final renderObject = boundaryKey.currentContext?.findRenderObject();
      if (renderObject is _RenderShareCaptureBoundary &&
          renderObject.hasSize &&
          !renderObject.debugNeedsLayout &&
          !renderObject.debugNeedsPaint) {
        return renderObject;
      }
    }
    throw StateError(errorMessage);
  }

  Future<Map<String, ui.Image>> _loadMarkdownShareImages() async {
    final sources = <String>{};
    final nodes = md.Document(extensionSet: md.ExtensionSet.gitHubWeb)
        .parseLines(_document.content.split('\n'));
    void collect(md.Node node) {
      if (node is! md.Element) return;
      if (node.tag == 'img') {
        final source = node.attributes['src'];
        if (source != null &&
            source.isNotEmpty &&
            DocumentMediaKind.fromUri(Uri.tryParse(source)) == null) {
          sources.add(source);
        }
      }
      for (final child in node.children ?? const <md.Node>[]) {
        collect(child);
      }
    }

    for (final node in nodes) {
      collect(node);
    }
    final result = <String, ui.Image>{};
    final display = DisplayPreferencesScope.maybeOf(context);
    final inkMode = display?.isInkMode ?? false;
    try {
      for (final source in sources) {
        final bytes = await MoyueStorageService.instance.readLinkedResource(
          _document,
          source,
        );
        if (bytes == null) continue;
        if (inkMode) {
          final image = await InkImageProcessor.process(
            bytes,
            maximumDimension: 2048,
          );
          if (image == null) throw StateError('墨模式图片转换失败');
          result[source] = image;
          continue;
        }
        ui.Codec? codec;
        try {
          // Freeze animated GIF/WebP images at their first frame. Otherwise the
          // animation continuously dirties the RepaintBoundary during capture.
          codec = await ui.instantiateImageCodec(bytes);
          final frame = await codec.getNextFrame();
          result[source] = frame.image;
        } on Object {
          // Broken images keep a stable placeholder in the shared layout.
        } finally {
          codec?.dispose();
        }
      }
      return result;
    } on Object {
      // 尚未交给截图画布，加载中断时由这里释放已生成的图片。
      for (final image in result.values) {
        image.dispose();
      }
      rethrow;
    }
  }

  void _message(String message) {
    _readerMessageTimer?.cancel();
    _readerMessage.value = message;
    _readerMessageTimer = Timer(const Duration(seconds: 4), _dismissMessage);
  }

  void _dismissMessage() {
    _readerMessageTimer?.cancel();
    _readerMessageTimer = null;
    if (!mounted || _readerMessage.value == null) return;
    _readerMessage.value = null;
  }
}

class _DocumentHeading {
  const _DocumentHeading({
    required this.index,
    required this.level,
    required this.title,
    required this.offset,
  });

  final int index;
  final int level;
  final String title;
  final int offset;
}

enum _MarkdownShareOption { file, text, image }

class _DocumentInkFooter extends StatelessWidget {
  const _DocumentInkFooter({
    required this.title,
    required this.progress,
    super.key,
  });

  final String title;
  final ValueNotifier<double> progress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surface,
      elevation: 0,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: colors.outlineVariant, width: 0.7),
          ),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 30,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 26),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 11.5,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  ValueListenableBuilder<double>(
                    valueListenable: progress,
                    builder: (context, value, _) {
                      final percent = (value * 100).round().clamp(0, 100);
                      return Text(
                        '$percent%',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 11.5,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: colors.onSurfaceVariant,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DocumentInkToolbar extends StatelessWidget {
  const _DocumentInkToolbar({
    required this.textScale,
    required this.onTableOfContents,
    required this.onDecreaseText,
    required this.onIncreaseText,
    required this.onShare,
    super.key,
  });

  final double textScale;
  final VoidCallback onTableOfContents;
  final VoidCallback onDecreaseText;
  final VoidCallback onIncreaseText;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    return Material(
      color: colors.surface,
      elevation: 0,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: colors.onSurface, width: 1)),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 56,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.format_list_bulleted_rounded),
                    tooltip: l10n.tableOfContents,
                    color: colors.onSurface,
                    onPressed: onTableOfContents,
                  ),
                  const Spacer(),
                  _scaleButton(
                    context,
                    icon: Icons.text_decrease_rounded,
                    tooltip: l10n.decreaseFontSize,
                    onPressed: onDecreaseText,
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(
                      '${(textScale * 100).round()}%',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                  _scaleButton(
                    context,
                    icon: Icons.text_increase_rounded,
                    tooltip: l10n.increaseFontSize,
                    onPressed: onIncreaseText,
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.ios_share_rounded, size: 20),
                    tooltip: l10n.shareDocument,
                    color: colors.onSurface,
                    onPressed: onShare,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _scaleButton(
    BuildContext context, {
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: tooltip,
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(4),
          side: BorderSide(color: colors.outline, width: 1),
        ),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
            width: 38,
            height: 34,
            child: Icon(icon, size: 18, color: colors.onSurface),
          ),
        ),
      ),
    );
  }
}

class _DocumentToolbar extends StatelessWidget {
  static const progressHeight = 36.0;
  const _DocumentToolbar({
    required this.txtProgress,
    required this.showTextControls,
    required this.onTableOfContents,
    required this.onDecreaseText,
    required this.onIncreaseText,
    required this.onShare,
    required this.tocForegroundColor,
    required this.decreaseForegroundColor,
    required this.increaseForegroundColor,
    required this.shareForegroundColor,
  });

  final ValueNotifier<double>? txtProgress;
  final bool showTextControls;
  final VoidCallback onTableOfContents;
  final VoidCallback onDecreaseText;
  final VoidCallback onIncreaseText;
  final VoidCallback onShare;
  final Color tocForegroundColor;
  final Color decreaseForegroundColor;
  final Color increaseForegroundColor;
  final Color shareForegroundColor;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final actions = <MoyueGlassGroupAction>[
      MoyueGlassGroupAction(
        icon: const Icon(Icons.format_list_bulleted_rounded),
        semanticLabel: l10n.tableOfContents,
        onPressed: onTableOfContents,
        foregroundColor: tocForegroundColor,
      ),
      if (showTextControls) ...[
        MoyueGlassGroupAction(
          icon: const Icon(Icons.text_decrease_rounded),
          semanticLabel: l10n.decreaseFontSize,
          onPressed: onDecreaseText,
          foregroundColor: decreaseForegroundColor,
        ),
        MoyueGlassGroupAction(
          icon: const Icon(Icons.text_increase_rounded),
          semanticLabel: l10n.increaseFontSize,
          onPressed: onIncreaseText,
          foregroundColor: increaseForegroundColor,
        ),
      ],
      MoyueGlassGroupAction(
        icon: const Icon(Icons.ios_share_rounded),
        semanticLabel: l10n.shareDocument,
        onPressed: onShare,
        foregroundColor: shareForegroundColor,
      ),
    ];
    final progress = txtProgress;
    final bar = MoyueGlassActionGroup(
      key: const ValueKey('reader-toolbar-pill'),
      actions: actions,
      connectAbove: progress != null,
      height: 48,
      itemWidth: 44,
      iconSize: 22,
      horizontalPadding: 4,
      useOwnLayer: true,
    );
    Widget controls = bar;
    if (progress != null) {
      controls = MoyueGlassStrip(
        axis: Axis.vertical,
        experimentOnly: true,
        child: SizedBox(
          width: bar.itemWidth * actions.length + bar.horizontalPadding * 2,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildProgressPill(context, progress),
              const SizedBox(height: 8),
              bar,
            ],
          ),
        ),
      );
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: controls,
      ),
    );
  }

  Widget _buildProgressPill(BuildContext context, ValueNotifier<double> progress) {
    final labelStyle = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: shareForegroundColor,
      shadows: moyueGlassContrastShadows(shareForegroundColor),
    );
    return MoyueGlassSlot(
      key: const ValueKey('txt-progress-pill'),
      style: moyuePrismRegularStyle(context),
      panelRadius: 14,
      child: SizedBox(
        height: progressHeight - 8,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: ValueListenableBuilder<double>(
            valueListenable: progress,
            builder: (context, value, _) => Row(
              children: [
                Expanded(
                  child: LinearProgressIndicator(
                    value: value,
                    minHeight: 3,
                    borderRadius: BorderRadius.circular(2),
                    color: tocForegroundColor,
                    backgroundColor: tocForegroundColor.withValues(alpha: 0.20),
                    semanticsLabel: context.l10n.readingTab,
                  ),
                ),
                const SizedBox(width: 10),
                ExcludeSemantics(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('${(value * 100).round()}%', style: labelStyle),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MarkdownView extends StatelessWidget {
  const _MarkdownView({
    required this.data,
    required this.document,
    required this.topInset,
    this.horizontalInset = 24,
    required this.controller,
    required this.headingKeys,
    required this.bottomInset,
    required this.imageCache,
    required this.expandedForSelectAll,
    required this.onSelectAllFromSegmented,
    required this.clearAfterCopy,
    this.chunkDocument,
    this.chunkedMarkdownKey,
    this.initialChunkIndex = 0,
    this.onInteractiveTap,
    this.onToggleTaskCheckbox,
    this.onSelectionChanged,
  });
  final String data;
  final ReadingDocument document;
  final double topInset;
  final double horizontalInset;
  final ReaderScrollController controller;
  final Map<int, GlobalKey> headingKeys;
  final double bottomInset;
  final ReaderImageSessionCache imageCache;
  final bool expandedForSelectAll;
  final ValueChanged<SelectableRegionState> onSelectAllFromSegmented;
  final bool clearAfterCopy;
  final MarkdownChunkDocument? chunkDocument;
  final GlobalKey<ChunkedMarkdownViewState>? chunkedMarkdownKey;
  final int initialChunkIndex;
  final VoidCallback? onInteractiveTap;
  final void Function(int charOffset, bool checked)? onToggleTaskCheckbox;
  final ValueChanged<bool>? onSelectionChanged;

  @override
  Widget build(BuildContext context) {
    final styleSheet = buildMoyueMarkdownStyleSheet(context);
    final media = DocumentMediaBindings.forDocument(
      document,
      onInteraction: onInteractiveTap,
    );
    final blockSyntaxes = [
      MediaBlockSyntax(),
      ...buildMoyueMarkdownBlockSyntaxes(),
    ];
    final inlineSyntaxes = [
      MediaInlineSyntax(),
      ...buildMoyueMarkdownInlineSyntaxes(),
    ];
    Map<String, MarkdownElementBuilder> buildElementBuilders({
      int headingStartIndex = 0,
      String mediaScope = 'doc',
    }) {
      final headingAllocator = _MarkdownHeadingAllocator(
        headingKeys,
        startIndex: headingStartIndex,
      );
      return <String, MarkdownElementBuilder>{
        ...media.buildersForScope(mediaScope),
        ...buildMoyueMarkdownMathBuilders(),
        'pre': buildMoyueCodeBlockBuilder(context),
        for (final tag in const ['h1', 'h2', 'h3', 'h4', 'h5', 'h6'])
          tag: _MarkdownHeadingBuilder(headingAllocator),
      };
    }

    MarkdownImageBuilder buildImageBuilder(String mediaScope) {
      var mediaIndex = 0;
      return (Uri uri, String? title, String? alt) =>
          media.fromUri(
            uri,
            alt ?? title,
            instanceKey: '$mediaScope:img:${mediaIndex++}',
          ) ??
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: StableReaderImage(
              cacheKey: '${document.id}:${uri.toString()}',
              sessionCache: imageCache,
              loader: () => MoyueStorageService.instance.readLinkedResource(
                document,
                uri.toString(),
              ),
              fit: BoxFit.contain,
              semanticLabel: alt,
              onTapImage: (payload) {
                onInteractiveTap?.call();
                unawaited(
                  ImageLightbox.show(
                    context,
                    payload.bytes,
                    sourceRect: payload.sourceRect,
                    intrinsicSize: payload.intrinsicSize,
                    sourceBorderRadius: BorderRadius.circular(12),
                    previewCacheWidth: payload.previewCacheWidth,
                  ),
                );
              },
            ),
          );
    }

    final imageBuilder = buildImageBuilder('doc');
    void onTapLink(String text, String? href, String _) {
      final uri = href == null ? null : Uri.tryParse(href);
      unawaited(media.openLink(context, uri, title: text));
    }

    MarkdownCheckboxBuilder buildCheckboxBuilder(
      String source, {
      int baseOffset = 0,
    }) {
      final toggle = onToggleTaskCheckbox;
      final offsets = toggle == null
          ? const <int>[]
          : _findMarkdownTaskCheckboxOffsets(source, baseOffset: baseOffset);
      final palette = moyueMarkdownPaletteOf(context);
      final inkMode =
          DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false;
      final reducedMotion = moyueReduceMotionOf(context);
      final bodyStyle = styleSheet.p ?? const TextStyle(fontSize: 17);
      final scaledFontSize = MediaQuery.textScalerOf(
        context,
      ).scale(bodyStyle.fontSize ?? 17.0);
      final boxSize = (scaledFontSize * 0.96).clamp(15.5, 23.0);
      final checkColor = inkMode
          ? palette.surface
          : (ThemeData.estimateBrightnessForColor(palette.accent) ==
                    Brightness.dark
                ? Colors.white
                : const Color(0xFF1A1A1A));
      final fillColor = inkMode ? palette.heading : palette.accent;
      final borderColor = inkMode
          ? palette.heading
          : palette.mutedForeground.withValues(alpha: 0.65);
      final uncheckedFill = inkMode
          ? Colors.transparent
          : palette.foreground.withValues(alpha: 0.03);
      final radius = BorderRadius.circular(
        inkMode ? 2.5 : (boxSize * 0.28).clamp(4.0, 6.5),
      );
      final duration = (inkMode || reducedMotion)
          ? Duration.zero
          : const Duration(milliseconds: 140);
      var cursor = 0;
      return (bool checked) {
        final offset = toggle != null && cursor < offsets.length
            ? offsets[cursor++]
            : null;
        final box = AnimatedContainer(
          duration: duration,
          curve: Curves.easeOutCubic,
          width: boxSize,
          height: boxSize,
          decoration: BoxDecoration(
            color: checked ? fillColor : uncheckedFill,
            borderRadius: radius,
            border: Border.all(
              color: checked ? fillColor : borderColor,
              width: inkMode ? 1.5 : 1.4,
            ),
          ),
          child: checked
              ? CustomPaint(painter: _TaskCheckmarkPainter(checkColor))
              : null,
        );
        return SelectionContainer.disabled(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: offset == null
                ? null
                : () {
                    onInteractiveTap?.call();
                    toggle!(offset, !checked);
                  },
            child: Padding(
              padding: const EdgeInsets.only(right: 7),
              child: Text.rich(
                TextSpan(
                  style: bodyStyle,
                  children: [
                    const TextSpan(text: '\u200B'),
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: box,
                    ),
                  ],
                ),
                textAlign: TextAlign.right,
                maxLines: 1,
                softWrap: false,
              ),
            ),
          ),
        );
      };
    }

    final Widget markdown;
    if (expandedForSelectAll) {
      markdown = SingleChildScrollView(
        key: const ValueKey('markdown-select-all-expanded-renderer'),
        controller: controller,
        padding: EdgeInsets.fromLTRB(
          horizontalInset,
          topInset,
          horizontalInset,
          bottomInset,
        ),
        child: MarkdownBody(
          data: data,
          // Temporary full tree only while handling Select All on a segmented
          // Markdown document so SelectionArea can span unmounted chunks.
          selectable: false,
          blockSyntaxes: blockSyntaxes,
          inlineSyntaxes: inlineSyntaxes,
          builders: buildElementBuilders(),
          checkboxBuilder: buildCheckboxBuilder(data),
          imageBuilder: imageBuilder,
          onTapLink: onTapLink,
          styleSheet: styleSheet,
        ),
      );
    } else if (chunkDocument != null && chunkDocument!.isMultiChunk) {
      markdown = ChunkedMarkdownView(
        key: chunkedMarkdownKey,
        chunkDocument: chunkDocument!,
        controller: controller,
        topInset: topInset,
        bottomInset: bottomInset,
        horizontalInset: horizontalInset,
        styleSheet: styleSheet,
        blockSyntaxes: blockSyntaxes,
        inlineSyntaxes: inlineSyntaxes,
        buildersForChunk: (chunk) => buildElementBuilders(
          headingStartIndex: chunk.firstHeadingIndex,
          mediaScope: 'chunk:${chunk.index}',
        ),
        checkboxBuilderForChunk: (chunk) => buildCheckboxBuilder(
          chunk.text,
          baseOffset: chunk.startChar,
        ),
        imageBuilder: imageBuilder,
        imageBuilderForChunk: (chunk) =>
            buildImageBuilder('chunk:${chunk.index}'),
        onTapLink: onTapLink,
        initialSectionIndex: initialChunkIndex,
      );
    } else {
      markdown = Markdown(
        key: const ValueKey('markdown-segmented-renderer'),
        data: data,
        controller: controller,
        // A page-level SelectionArea lets one selection span the Markdown
        // blocks that the lazy list has currently built.
        selectable: false,
        blockSyntaxes: blockSyntaxes,
        inlineSyntaxes: inlineSyntaxes,
        padding: EdgeInsets.fromLTRB(
          horizontalInset,
          topInset,
          horizontalInset,
          bottomInset,
        ),
        builders: buildElementBuilders(),
        checkboxBuilder: buildCheckboxBuilder(data),
        imageBuilder: imageBuilder,
        onTapLink: onTapLink,
        styleSheet: styleSheet,
      );
    }
    return SelectionArea(
      key: const ValueKey('markdown-document-selection-area'),
      onSelectionChanged: onSelectionChanged == null
          ? null
          : (content) =>
                onSelectionChanged!(content?.plainText.isNotEmpty ?? false),
      contextMenuBuilder: (context, region) {
        return AdaptiveTextSelectionToolbar.buttonItems(
          anchors: _markdownSelectionMenuAnchors(context, region),
          buttonItems: [
            for (final item in region.contextMenuButtonItems)
              !expandedForSelectAll &&
                      item.type == ContextMenuButtonType.selectAll
                  ? ContextMenuButtonItem(
                      type: ContextMenuButtonType.selectAll,
                      onPressed: () => onSelectAllFromSegmented(region),
                    )
                  : clearAfterCopy && item.type == ContextMenuButtonType.copy
                  ? ContextMenuButtonItem(
                      type: item.type,
                      label: item.label,
                      onPressed: () {
                        item.onPressed?.call();
                        if (region.mounted) region.clearSelection();
                        onSelectionChanged?.call(false);
                      },
                    )
                  : item,
          ],
        );
      },
      child: markdown,
    );
  }
}

class _ShareCaptureBoundary extends RepaintBoundary {
  const _ShareCaptureBoundary({super.key, required super.child});

  @override
  _RenderShareCaptureBoundary createRenderObject(BuildContext context) =>
      _RenderShareCaptureBoundary();
}

class _RenderShareCaptureBoundary extends RenderRepaintBoundary {
  Future<ui.Image?> captureRect(
    Rect bounds, {
    required double pixelRatio,
  }) async {
    if (!attached ||
        !hasSize ||
        debugNeedsPaint ||
        bounds.isEmpty ||
        pixelRatio <= 0) {
      return null;
    }
    final currentLayer = layer;
    if (currentLayer is! OffsetLayer) return null;
    return currentLayer.toImage(bounds, pixelRatio: pixelRatio);
  }
}

class _ShareImageTooLarge implements Exception {
  const _ShareImageTooLarge();
}

TextSelectionToolbarAnchors _markdownSelectionMenuAnchors(
  BuildContext context,
  SelectableRegionState region,
) {
  try {
    return region.contextMenuAnchors;
  } on TypeError catch (error) {
    if (!error.toString().contains('Null check operator')) rethrow;
    // Flutter's selection endpoints may be null after Select All when the
    // beginning or end of a long document is outside the viewport. The
    // default anchor getter force-unwraps both endpoints.
    final selectionBox = region.context.findRenderObject();
    if (selectionBox is RenderBox && selectionBox.hasSize) {
      final global = selectionBox.localToGlobal(
        Offset(
          selectionBox.size.width / 2,
          math.min(selectionBox.size.height / 3, 180.0),
        ),
      );
      final overlayBox = Overlay.maybeOf(context)?.context.findRenderObject();
      return TextSelectionToolbarAnchors(
        primaryAnchor: overlayBox is RenderBox
            ? overlayBox.globalToLocal(global)
            : global,
      );
    }
    return TextSelectionToolbarAnchors(
      primaryAnchor: Offset(
        MediaQuery.sizeOf(context).width / 2,
        MediaQuery.paddingOf(context).top + 140,
      ),
    );
  }
}

class _PlainTextView extends StatefulWidget {
  const _PlainTextView({
    required this.data,
    required this.topInset,
    required this.horizontalInset,
    required this.bottomInset,
    required this.controller,
    required this.onSelectionChanged,
  });

  final String data;
  final double topInset;
  final double horizontalInset;
  final double bottomInset;
  final ScrollController controller;
  final ValueChanged<bool> onSelectionChanged;

  @override
  State<_PlainTextView> createState() => _PlainTextViewState();
}

class _PlainTextViewState extends State<_PlainTextView> {
  static const int _chunkTargetChars = 2400;
  String? _cachedData;
  List<String> _chunks = const [];

  List<String> get _resolvedChunks {
    if (_cachedData == widget.data) return _chunks;
    _cachedData = widget.data;
    _chunks = _splitPlainTextChunks(widget.data);
    return _chunks;
  }

  static List<String> _splitPlainTextChunks(String text) {
    if (text.length <= _chunkTargetChars) return [text];
    final result = <String>[];
    final lines = text.split('\n');
    final buffer = StringBuffer();
    for (var i = 0; i < lines.length; i++) {
      if (buffer.isNotEmpty) buffer.write('\n');
      buffer.write(lines[i]);
      if (buffer.length >= _chunkTargetChars && i < lines.length - 1) {
        result.add(buffer.toString());
        buffer.clear();
      }
    }
    if (buffer.isNotEmpty || result.isEmpty) {
      result.add(buffer.toString());
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final styleSheet = buildMoyueMarkdownStyleSheet(context);
    final textStyle =
        styleSheet.p ??
        Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.75);
    final chunks = _resolvedChunks;
    final padding = EdgeInsets.fromLTRB(
      widget.horizontalInset,
      widget.topInset,
      widget.horizontalInset,
      widget.bottomInset,
    );
    final Widget body;
    if (chunks.length <= 1) {
      body = SingleChildScrollView(
        controller: widget.controller,
        padding: padding,
        child: SizedBox(
          width: double.infinity,
          child: Text(widget.data, style: textStyle),
        ),
      );
    } else {
      body = ListView.builder(
        controller: widget.controller,
        padding: padding,
        itemCount: chunks.length,
        itemBuilder: (context, index) => Padding(
          padding: EdgeInsets.only(bottom: index == chunks.length - 1 ? 0 : 12),
          child: Text(chunks[index], style: textStyle),
        ),
      );
    }
    return SelectionArea(
      onSelectionChanged: (selection) => widget.onSelectionChanged(
        selection != null && selection.plainText.isNotEmpty,
      ),
      child: body,
    );
  }
}

class _PlainTextShareCanvas extends StatelessWidget {
  const _PlainTextShareCanvas({required this.data});

  final String data;

  @override
  Widget build(BuildContext context) {
    final styleSheet = buildMoyueMarkdownStyleSheet(context);
    final textStyle =
        styleSheet.p ??
        Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.75);
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 34, 32, 38),
      child: Text(data, style: textStyle),
    );
  }
}

class _MarkdownShareCanvas extends StatelessWidget {
  const _MarkdownShareCanvas({required this.data, required this.images});

  final String data;
  final Map<String, ui.Image> images;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(32, 34, 32, 38),
    child: MarkdownBody(
      data: data,
      selectable: false,
      blockSyntaxes: [MediaBlockSyntax(), ...buildMoyueMarkdownBlockSyntaxes()],
      inlineSyntaxes: [
        MediaInlineSyntax(),
        ...buildMoyueMarkdownInlineSyntaxes(),
      ],
      builders: {
        ...const DocumentMediaBindings().builders,
        ...buildMoyueMarkdownMathBuilders(),
        'pre': buildMoyueCodeBlockBuilder(context),
      },
      styleSheet: buildMoyueMarkdownStyleSheet(context),
      imageBuilder: (uri, title, alt) {
        final media = const DocumentMediaBindings().fromUri(uri, alt ?? title);
        if (media != null) return media;
        final image = images[uri.toString()];
        if (image == null) {
          return Container(
            height: 120,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const MissingResourcePlaceholder(),
          );
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: RawImage(image: image, fit: BoxFit.contain),
        );
      },
    ),
  );
}

class _MarkdownHeadingAllocator {
  _MarkdownHeadingAllocator(this.keys, {int startIndex = 0})
    : _next = startIndex;
  final Map<int, GlobalKey> keys;
  int _next;
  // Allocate during rendering; opening a reader no longer needs a second
  // full Markdown parse just to enumerate heading keys ahead of time.
  GlobalKey take() => keys.putIfAbsent(_next++, GlobalKey.new);
}

class _MarkdownHeadingBuilder extends MarkdownElementBuilder {
  _MarkdownHeadingBuilder(this.allocator);
  final _MarkdownHeadingAllocator allocator;

  @override
  bool isBlockElement() => true;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) => KeyedSubtree(
    key: allocator.take(),
    child: Text(element.textContent, style: preferredStyle),
  );
}

/// Applies the reader's [textScale] while normalizing [MediaQueryData.viewInsets]
/// to zero so opening the soft keyboard over a modal rename dialog never causes
/// the heavy Markdown/HTML reader subtree underneath to rebuild or relayout.
class _DocumentTextScaleScope extends StatelessWidget {
  const _DocumentTextScaleScope({
    required this.textScale,
    required this.child,
    super.key,
  });

  final double textScale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final data = MediaQuery.of(context);
    return MediaQuery(
      data: data.copyWith(
        textScaler: TextScaler.linear(textScale),
        viewInsets: EdgeInsets.zero,
      ),
      child: child,
    );
  }
}

final RegExp _kTaskQuotePrefix = RegExp(r'^(?:[ \t]{0,3}>[ \t]?)*');
final RegExp _kTaskFenceLine = RegExp(r'^[ \t]{0,3}(`{3,}|~{3,})');
final RegExp _kTaskListMarker = RegExp(
  r'^([ \t]*(?:[-*+]|\d{1,9}[.)])[ \t]+\[)([ xX])\](?:[ \t]|$)',
);
final RegExp _kAnyListMarker = RegExp(r'^[ \t]*(?:[-*+]|\d{1,9}[.)])[ \t]+');

/// Finds the exact character offset of each task-list checkbox state character
/// (`' '`, `'x'`, `'X'`) in [source], matching GFM list order while skipping
/// fenced and top-level indented code blocks.
List<int> _findMarkdownTaskCheckboxOffsets(String source, {int baseOffset = 0}) {
  final offsets = <int>[];
  String? fenceChar;
  var fenceLen = 0;
  var inList = false;
  var pos = 0;
  final length = source.length;
  while (pos < length) {
    final nl = source.indexOf('\n', pos);
    final rawEnd = nl < 0 ? length : nl;
    final lineEnd = rawEnd > pos && source.codeUnitAt(rawEnd - 1) == 0x0D
        ? rawEnd - 1
        : rawEnd;
    final line = source.substring(pos, lineEnd);
    final quoteLen = _kTaskQuotePrefix.firstMatch(line)?.end ?? 0;
    final body = line.substring(quoteLen);

    if (fenceChar != null) {
      final close = _kTaskFenceLine.firstMatch(body);
      if (close != null &&
          close.group(1)![0] == fenceChar &&
          close.group(1)!.length >= fenceLen &&
          body.substring(close.end).trim().isEmpty) {
        fenceChar = null;
        fenceLen = 0;
      }
    } else {
      final open = _kTaskFenceLine.firstMatch(body);
      if (open != null) {
        fenceChar = open.group(1)![0];
        fenceLen = open.group(1)!.length;
        inList = false;
      } else if (body.trim().isEmpty) {
        inList = false;
      } else {
        final isIndentedCode =
            !inList && (body.startsWith('    ') || body.startsWith('\t'));
        if (!isIndentedCode) {
          final task = _kTaskListMarker.firstMatch(body);
          if (task != null) {
            offsets.add(baseOffset + pos + quoteLen + task.group(1)!.length);
            inList = true;
          } else if (_kAnyListMarker.hasMatch(body)) {
            inList = true;
          } else if (!body.startsWith('  ') && !body.startsWith('\t')) {
            inList = false;
          }
        }
      }
    }
    pos = nl < 0 ? length : nl + 1;
  }
  return offsets;
}

class _TaskCheckmarkPainter extends CustomPainter {
  const _TaskCheckmarkPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (size.width * 0.125).clamp(1.7, 2.4)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path()
      ..moveTo(size.width * 0.24, size.height * 0.52)
      ..lineTo(size.width * 0.43, size.height * 0.71)
      ..lineTo(size.width * 0.77, size.height * 0.31);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_TaskCheckmarkPainter oldDelegate) =>
      oldDelegate.color != color;
}
