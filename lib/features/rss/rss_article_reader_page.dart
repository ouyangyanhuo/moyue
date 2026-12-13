import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:http/http.dart' as http;
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_markdown_style.dart';
import 'package:moyue_application/core/display/moyue_markdown_theme_registry.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/features/reader/markdown_math.dart';
import 'package:moyue_application/features/reader/reader_detail_page.dart';
import 'package:moyue_application/features/reader/reader_overlay_tone_sampler.dart';
import 'package:moyue_application/features/rss/rss_webview_extractor.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/models/rss_reader_models.dart';
import 'package:moyue_application/services/image_compression_service.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/services/rss_article_cache_service.dart';
import 'package:moyue_application/services/rss_article_extractor.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:moyue_application/widgets/ink_page_turn_guide.dart';
import 'package:moyue_application/widgets/moyue_floating_glass_motion.dart';
import 'package:moyue_application/widgets/image_lightbox.dart';
import 'package:moyue_application/widgets/moyue_action_menu.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';
import 'package:moyue_application/widgets/reader_top_edge_scrim.dart';
import 'package:moyue_application/widgets/stable_reader_image.dart';

Route<void> rssArticleReaderRoute(
  BuildContext context,
  FeedArticle article, {
  RssArticleExtractor? extractor,
  RssArticleCacheService? cache,
  MoyueStorageService? storage,
  http.Client? imageClient,
  Future<RssWebViewExtractResult?> Function(Uri url)? webViewExtractorOverride,
  Object? titleHeroTag,
}) => moyuePageRoute<void>(
  context: context,
  allowSnapshotting: false,
  builder: (_) => RssArticleReaderPage(
    article: article,
    extractor: extractor,
    cache: cache,
    storage: storage,
    imageClient: imageClient,
    webViewExtractorOverride: webViewExtractorOverride,
    titleHeroTag: titleHeroTag,
  ),
);

enum _RssReaderMenuAction {
  toggleTextOnly,
  increaseFont,
  decreaseFont,
  resetFont,
  saveToLibrary,
  openInLibrary,
  updateLibraryCopy,
  deepExtract,
  refreshExtract,
  openInBrowser,
}

enum _ExtractionStage { idle, httpExtracting, webViewExtracting }

/// Native browser-style Reader Mode page for RSS articles.
///
/// Combines:
/// - L0: Local LRU cache for instant offline reopen
/// - L1: Full-text embedded RSS/Atom HTML (zero extra network requests)
/// - L2: Pure-Dart Readability-lite HTTP extraction
/// - L3: On-demand offscreen WebView + `assets/scripts/readability.js` fallback
///   for JS-rendered/SPA web pages
/// - L4: Graceful RSS summary fallback + open in external browser
class RssArticleReaderPage extends StatefulWidget {
  const RssArticleReaderPage({
    required this.article,
    this.extractor,
    this.cache,
    this.storage,
    this.imageClient,
    this.webViewExtractorOverride,
    this.titleHeroTag,
    super.key,
  });

  final FeedArticle article;
  final RssArticleExtractor? extractor;
  final RssArticleCacheService? cache;
  final MoyueStorageService? storage;
  final http.Client? imageClient;
  final Future<RssWebViewExtractResult?> Function(Uri url)?
  webViewExtractorOverride;
  final Object? titleHeroTag;

  @override
  State<RssArticleReaderPage> createState() => _RssArticleReaderPageState();
}

class _RssArticleReaderPageState extends State<RssArticleReaderPage> {
  late final RssArticleExtractor _extractor;
  late final bool _ownsExtractor;
  late final http.Client _imageClient;
  late final bool _ownsImageClient;
  late final RssArticleCacheService _cache;
  late final MoyueStorageService _storage;

  final ScrollController _scrollController = ScrollController();
  final ReaderImageSessionCache _imageCache = ReaderImageSessionCache();
  final ValueNotifier<bool> _chromeVisible = ValueNotifier<bool>(true);
  final ValueNotifier<double> _scrollProgress = ValueNotifier<double>(0);
  final InkPageTurnGuideController _inkPageGuide = InkPageTurnGuideController();
  final ValueNotifier<ReaderOverlayTone?> _overlayTone =
      ValueNotifier<ReaderOverlayTone?>(null);

  late RssReaderArticle _readerArticle;
  _ExtractionStage _stage = _ExtractionStage.idle;
  bool _textOnly = false;
  bool _chromeInitialized = false;
  bool _savingToLibrary = false;
  bool _extractionFailed = false;
  ReadingDocument? _savedLibraryDocument;
  double _textScale = 1.0;
  int _extractGeneration = 0;

  // Mounted only while running L3 offscreen WebView + Readability.js extraction.
  Uri? _activeWebViewUrl;
  int _activeWebViewRunId = 0;
  Completer<RssWebViewExtractResult?>? _activeWebViewCompleter;

  // Tap tracking for immersive chrome toggle and Ink Mode instant page step.
  int? _tapPointerId;
  Offset? _tapDownPosition;
  DateTime? _tapDownAt;
  bool _tapMoved = false;
  bool _hasActiveSelection = false;
  bool _pointerHitInteractive = false;
  bool _userScrolling = false;
  bool _scrolledPastTop = false;
  double? _scrollHideAnchor;

  @override
  void initState() {
    super.initState();
    _ownsExtractor = widget.extractor == null;
    _extractor = widget.extractor ?? RssArticleExtractor();
    _ownsImageClient = widget.imageClient == null;
    _imageClient = widget.imageClient ?? http.Client();
    _cache = widget.cache ?? RssArticleCacheService.instance;
    _storage = widget.storage ?? MoyueStorageService.instance;

    _readerArticle = RssReaderArticle.fromSummaryFallback(widget.article);

    _scrollController.addListener(_onScrollChanged);
    unawaited(_initPreferencesAndLoad());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_chromeInitialized) {
      _chromeInitialized = true;
      final inkMode = DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false;
      if (inkMode) _chromeVisible.value = false;
    }
  }

  @override
  void dispose() {
    _extractGeneration++;
    _cancelWebViewExtraction();
    _scrollController.removeListener(_onScrollChanged);
    _scrollController.dispose();
    _chromeVisible.dispose();
    _scrollProgress.dispose();
    _inkPageGuide.dispose();
    dismissMoyueOverlayMessage(owner: this);
    _overlayTone.dispose();
    _imageCache.clear();
    if (_ownsExtractor) _extractor.dispose();
    if (_ownsImageClient) _imageClient.close();
    super.dispose();
  }

  void _onScrollChanged() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final maxExtent = position.maxScrollExtent;
    final progress = maxExtent <= 0
        ? 0.0
        : (position.pixels / maxExtent).clamp(0.0, 1.0);
    if ((progress - _scrollProgress.value).abs() >= 0.005 ||
        progress == 0 ||
        progress == 1) {
      _scrollProgress.value = progress;
    }
  }

  String get _articleIndexKey => RssArticleCacheService.articleIndexKey(
    articleId: widget.article.id,
    link: widget.article.link,
  );

  Future<void> _initPreferencesAndLoad() => Future.wait<void>([
    _loadReaderPreferences(),
    _loadArticle(forceRefresh: false, preferDeepExtract: false),
  ]);

  Future<void> _loadReaderPreferences() async {
    final textOnly = await _cache.readTextOnlyMode();
    if (!mounted) return;
    if (textOnly != _textOnly) {
      setState(() => _textOnly = textOnly);
    }
    unawaited(_refreshSavedDocumentLink());
  }

  Future<PreparedFeedContent>? _embeddedContent;

  Future<PreparedFeedContent> _prepareEmbedded() => _embeddedContent ??=
      _extractor.prepareEmbedded(widget.article).onError((error, stack) {
        logMoyueFailure('Prepare embedded RSS article', error!, stack);
        return (article: null, substantial: false);
      });

  Future<ReadingDocument?> _findLibraryDocumentById(String documentId) async {
    try {
      final documents = await _storage.loadDocuments();
      for (final doc in documents) {
        if (doc.id == documentId) return doc;
      }
      final folders = await _storage.loadFolders();
      for (final folder in folders) {
        for (final doc in folder.documents) {
          if (doc.id == documentId) return doc;
        }
      }
    } on Object {
      // Storage index unavailable or mocked without folder/doc listing.
    }
    return null;
  }

  Future<void> _refreshSavedDocumentLink() async {
    final docId = await _cache.readSavedDocumentId(_articleIndexKey);
    if (!mounted) return;
    if (docId == null) {
      if (_savedLibraryDocument != null) {
        setState(() => _savedLibraryDocument = null);
      }
      return;
    }
    final existing = await _findLibraryDocumentById(docId);
    if (!mounted) return;
    if (existing == null) {
      await _cache.unlinkByArticleKey(_articleIndexKey);
      if (mounted && _savedLibraryDocument != null) {
        setState(() => _savedLibraryDocument = null);
      }
      return;
    }
    if (_savedLibraryDocument?.id != existing.id ||
        _savedLibraryDocument?.updatedAt != existing.updatedAt) {
      setState(() => _savedLibraryDocument = existing);
    }
  }

  bool get _canRunWebViewExtract =>
      widget.article.link != null &&
      (widget.webViewExtractorOverride != null ||
          isRssWebViewExtractorSupported);

  Future<void> _loadArticle({
    required bool forceRefresh,
    required bool preferDeepExtract,
  }) async {
    final generation = ++_extractGeneration;
    _cancelWebViewExtraction();

    // L0: Local cache (unless refreshing or explicitly requesting deep extract).
    if (!forceRefresh && !preferDeepExtract) {
      final cached = await _cache.readArticle(widget.article.id);
      if (!mounted || generation != _extractGeneration) return;
      if (cached != null && cached.isSubstantial) {
        setState(() {
          _readerArticle = cached;
          _stage = _ExtractionStage.idle;
          _extractionFailed = false;
        });
        return;
      }

      // L1: RSS/Atom embedded full text.
      final prepared = await _prepareEmbedded();
      if (!mounted || generation != _extractGeneration) return;
      if (prepared.article case final embedded? when prepared.substantial) {
        setState(() {
          _readerArticle = embedded;
          _stage = _ExtractionStage.idle;
          _extractionFailed = false;
        });
        unawaited(_cache.writeArticle(embedded));
        return;
      }
    }

    final link = widget.article.link;
    if (link == null) {
      final fallback = (await _prepareEmbedded()).article;
      if (mounted && generation == _extractGeneration) {
        setState(() {
          if (fallback != null &&
              (fallback.blocks.length > 1 || fallback.imageCount > 0)) {
            _readerArticle = fallback.copyWith(
              origin: RssContentOrigin.summaryFallback,
            );
          }
          _stage = _ExtractionStage.idle;
          _extractionFailed = _readerArticle.blocks.isEmpty;
        });
      }
      return;
    }

    RssReaderArticle? bestResult;

    // L2: Pure-Dart HTTP Readability extraction.
    if (!preferDeepExtract) {
      if (mounted && generation == _extractGeneration) {
        setState(() {
          _stage = _ExtractionStage.httpExtracting;
          _extractionFailed = false;
        });
      }
      final httpResult = await _extractor.fetchAndExtract(widget.article);
      if (!mounted || generation != _extractGeneration) return;
      if (httpResult != null && httpResult.textLength > 0) {
        bestResult = httpResult;
      }
      if (httpResult != null && httpResult.isSubstantial) {
        setState(() {
          _readerArticle = httpResult;
          _stage = _ExtractionStage.idle;
          _extractionFailed = false;
        });
        unawaited(_cache.writeArticle(httpResult));
        return;
      }
    }

    // L3: Offscreen WebView + Readability.js fallback (for JS/SPA pages or
    // explicit deep extraction request).
    if (_canRunWebViewExtract) {
      if (mounted && generation == _extractGeneration) {
        setState(() {
          _stage = _ExtractionStage.webViewExtracting;
          _extractionFailed = false;
        });
      }
      final webPayload = await _runWebViewExtraction(link, generation);
      if (!mounted || generation != _extractGeneration) return;
      if (webPayload != null && webPayload.contentHtml.trim().isNotEmpty) {
        final webArticle = _extractor.extractFromFragmentHtml(
          html: webPayload.contentHtml,
          baseUrl: webPayload.finalUrl ?? link,
          fallbackArticle: widget.article,
          origin: RssContentOrigin.webViewReadability,
          titleOverride: webPayload.title,
          authorOverride: webPayload.byline,
        );
        if (webArticle.textLength > (bestResult?.textLength ?? 0)) {
          bestResult = webArticle;
        }
        if (webArticle.isSubstantial) {
          setState(() {
            _readerArticle = webArticle;
            _stage = _ExtractionStage.idle;
            _extractionFailed = false;
          });
          unawaited(_cache.writeArticle(webArticle));
          return;
        }
      }
    }

    // L4: Keep the best non-empty extraction if it beats the feed summary;
    // otherwise gracefully fall back to the RSS structured content or summary.
    if (!mounted || generation != _extractGeneration) return;
    final embeddedFallback = (await _prepareEmbedded()).article;
    if (!mounted || generation != _extractGeneration) return;
    final summaryFallback =
        (embeddedFallback != null &&
            (embeddedFallback.blocks.length > 1 ||
                embeddedFallback.imageCount > 0))
        ? embeddedFallback.copyWith(origin: RssContentOrigin.summaryFallback)
        : RssReaderArticle.fromSummaryFallback(widget.article);
    final chosen =
        bestResult != null &&
            bestResult.blocks.isNotEmpty &&
            bestResult.textLength >= math.max(80, summaryFallback.textLength)
        ? bestResult
        : (_readerArticle.origin == RssContentOrigin.feedFullText &&
              !forceRefresh)
        ? _readerArticle
        : summaryFallback;

    setState(() {
      _readerArticle = chosen;
      _stage = _ExtractionStage.idle;
      _extractionFailed = chosen.origin == RssContentOrigin.summaryFallback;
    });
    if (chosen.origin != RssContentOrigin.summaryFallback) {
      unawaited(_cache.writeArticle(chosen));
    }
  }

  Future<RssWebViewExtractResult?> _runWebViewExtraction(
    Uri url,
    int generation,
  ) async {
    final override = widget.webViewExtractorOverride;
    if (override != null) {
      try {
        return await override(url);
      } on Object {
        return null;
      }
    }
    if (!isRssWebViewExtractorSupported || !mounted) return null;

    final completer = Completer<RssWebViewExtractResult?>();
    final runId = ++_activeWebViewRunId;
    _activeWebViewCompleter = completer;
    setState(() => _activeWebViewUrl = url);

    try {
      return await completer.future;
    } finally {
      if (mounted && _activeWebViewRunId == runId) {
        setState(() => _activeWebViewUrl = null);
      }
      if (identical(_activeWebViewCompleter, completer)) {
        _activeWebViewCompleter = null;
      }
      if (generation != _extractGeneration) {
        // Ignore late completion from an older generation.
      }
    }
  }

  void _handleWebViewCompleted(int runId, RssWebViewExtractResult? result) {
    if (runId != _activeWebViewRunId) return;
    final completer = _activeWebViewCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete(result);
    }
    if (mounted) {
      setState(() => _activeWebViewUrl = null);
    }
  }

  void _cancelWebViewExtraction() {
    final completer = _activeWebViewCompleter;
    _activeWebViewCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(null);
    }
    _activeWebViewUrl = null;
  }

  Future<void> _toggleTextOnly() async {
    final next = !_textOnly;
    setState(() => _textOnly = next);
    // Persist asynchronously without blocking UI rebuild/snackbar or
    // competing with Ink Mode image decoding on Android's main thread.
    unawaited(_cache.writeTextOnlyMode(next));
    if (!mounted) return;
    final l10n = context.l10n;
    showMoyueSnackBar(
      context,
      next ? l10n.rssTextOnlyEnabled : l10n.rssImagesEnabled,
      duration: const Duration(milliseconds: 1600),
      owner: this,
    );
  }

  Future<void> _openSavedDocument(ReadingDocument document) async {
    if (!mounted) return;
    await Navigator.of(context).push(readerDetailRoute(context, document));
    if (mounted) {
      await _refreshSavedDocumentLink();
    }
  }

  Future<void> _openInLibrary() async {
    final current = _savedLibraryDocument;
    if (current == null) return;
    final verified = await _findLibraryDocumentById(current.id);
    if (!mounted) return;
    if (verified == null) {
      await _cache.unlinkByArticleKey(_articleIndexKey);
      if (mounted) setState(() => _savedLibraryDocument = null);
      return;
    }
    await _openSavedDocument(verified);
  }

  Future<void> _saveToLibrary({bool updateExisting = false}) async {
    if (_savingToLibrary) return;
    setState(() => _savingToLibrary = true);
    final l10n = context.l10n;
    final saveImagesLocally =
        DisplayPreferencesScope.maybeOf(context)?.saveRssImagesLocally ?? true;
    try {
      ReadingDocument? existing;
      if (updateExisting) {
        final tracked = _savedLibraryDocument;
        if (tracked != null) {
          existing = await _findLibraryDocumentById(tracked.id);
          if (existing == null) {
            await _cache.unlinkByArticleKey(_articleIndexKey);
          }
        }
      }
      final title = _readerArticle.title.trim().isEmpty
          ? _readerArticle.sourceTitle
          : _readerArticle.title.trim();

      var imageUrlOverrides = const <String, String>{};
      var attachedImages = const <String, Uint8List>{};
      var attachedImageQualities = const <String, int?>{};
      var failedImageCount = 0;
      if (saveImagesLocally && !_textOnly) {
        final collected = await _collectOfflineImagesForSave();
        imageUrlOverrides = collected.overrides;
        attachedImages = collected.files;
        attachedImageQualities = collected.compressionQualities;
        failedImageCount = collected.failedCount;
      }

      final markdown = _readerArticle.toMarkdown(
        includeImages: !_textOnly,
        imageUrlOverrides: imageUrlOverrides,
      );
      final saved = await _storage.saveDocument(
        title: title,
        content: markdown,
        kind: DocumentKind.markdown,
        existingDocument: existing,
        attachedImages: attachedImages,
        cleanupUnusedImages: existing != null,
        compressAttachedImages: false,
        attachedImageCompressionQualities: attachedImageQualities,
      );
      await _cache.linkSavedDocument(
        articleKey: _articleIndexKey,
        documentId: saved.id,
      );
      if (!mounted) return;
      setState(() => _savedLibraryDocument = saved);
      final feedback = existing != null
          ? (failedImageCount > 0
                ? l10n.rssLibraryCopyUpdatedPartialImages(failedImageCount)
                : l10n.rssLibraryCopyUpdated)
          : (failedImageCount > 0
                ? l10n.rssSavedToLibraryPartialImages(failedImageCount)
                : l10n.rssSavedToLibrary);
      showMoyueSnackBar(
        context,
        feedback,
        duration: const Duration(seconds: 2),
        owner: this,
      );
    } on Object catch (error, stack) {
      logMoyueFailure('Save RSS article to library', error, stack);
      if (!mounted) return;
      showMoyueSnackBar(
        context,
        l10n.rssSaveToLibraryFailed,
        duration: const Duration(seconds: 2),
        owner: this,
      );
    } finally {
      if (mounted) setState(() => _savingToLibrary = false);
    }
  }

  static const int _maxOfflineImageBytes = 12 * 1024 * 1024;
  static const int _offlineImageConcurrency = 3;

  Future<
    ({
      Map<String, String> overrides,
      Map<String, Uint8List> files,
      Map<String, int?> compressionQualities,
      int failedCount,
    })
  >
  _collectOfflineImagesForSave() async {
    final urls = <String>[];
    final seen = <String>{};
    for (final block in _readerArticle.blocks) {
      if (block.type != RssBlockType.image) continue;
      final url = block.imageUrl?.trim();
      if (url == null || url.isEmpty) continue;
      final uri = Uri.tryParse(url);
      if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
        continue;
      }
      if (seen.add(url)) urls.add(url);
    }
    if (urls.isEmpty) {
      return (
        overrides: const <String, String>{},
        files: const <String, Uint8List>{},
        compressionQualities: const <String, int?>{},
        failedCount: 0,
      );
    }

    final overrides = <String, String>{};
    final files = <String, Uint8List>{};
    final compressionQualities = <String, int?>{};
    var failedCount = 0;
    var nextIndex = 0;

    Future<void> worker() async {
      while (true) {
        final index = nextIndex++;
        if (index >= urls.length) return;
        final url = urls[index];
        final result = await _resolveImageForOfflineSave(url);
        if (result == null) {
          failedCount++;
          continue;
        }
        final compressed = await ImageCompressionService.instance.compress(
          bytes: result.bytes,
          extension: result.extension,
        );
        final digest = sha256
            .convert(utf8.encode(url))
            .toString()
            .substring(0, 10);
        final localPath = 'images/rss_$digest.${compressed.extension}';
        overrides[url] = localPath;
        files[localPath] = compressed.bytes;
        compressionQualities[localPath] = compressed.compressionQuality;
      }
    }

    final workerCount = math.min(_offlineImageConcurrency, urls.length);
    await Future.wait([for (var i = 0; i < workerCount; i++) worker()]);
    return (
      overrides: overrides,
      files: files,
      compressionQualities: compressionQualities,
      failedCount: failedCount,
    );
  }

  Future<({Uint8List bytes, String extension})?> _resolveImageForOfflineSave(
    String url,
  ) async {
    final cached = _imageCache.cachedBytesFor(url);
    if (cached != null &&
        cached.isNotEmpty &&
        cached.length <= _maxOfflineImageBytes) {
      final ext = _detectImageExtension(cached, url: url, trustedImage: true);
      if (ext != null) return (bytes: cached, extension: ext);
    }
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    try {
      final referer = _readerArticle.link?.origin ?? uri.origin;
      final response = await _imageClient
          .get(
            uri,
            headers: {
              'user-agent':
                  'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36',
              'referer': '$referer/',
              'accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
            },
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }
      final bytes = response.bodyBytes;
      if (bytes.isEmpty || bytes.length > _maxOfflineImageBytes) {
        return null;
      }
      final contentType = response.headers['content-type'];
      final ext = _detectImageExtension(
        bytes,
        contentType: contentType,
        url: url,
        trustedImage: false,
      );
      if (ext == null) return null;
      return (bytes: bytes, extension: ext);
    } on Object {
      return null;
    }
  }

  static String? _detectImageExtension(
    Uint8List bytes, {
    String? contentType,
    String? url,
    required bool trustedImage,
  }) {
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return 'png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'jpg';
    }
    if (bytes.length >= 6 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) {
      return 'gif';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'webp';
    }
    if (bytes.length >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return 'bmp';
    }
    if (bytes.length >= 12 &&
        bytes[4] == 0x66 &&
        bytes[5] == 0x74 &&
        bytes[6] == 0x79 &&
        bytes[7] == 0x70) {
      final brand = String.fromCharCodes(bytes.sublist(8, 12));
      if (brand == 'avif' || brand == 'avis') return 'avif';
    }

    final mime = contentType?.split(';').first.trim().toLowerCase();
    final fromMime = switch (mime) {
      'image/png' => 'png',
      'image/jpeg' || 'image/jpg' => 'jpg',
      'image/gif' => 'gif',
      'image/webp' => 'webp',
      'image/bmp' || 'image/x-ms-bmp' => 'bmp',
      'image/avif' => 'avif',
      _ => null,
    };
    if (fromMime != null) return fromMime;

    if (mime != null && !mime.startsWith('image/') && !trustedImage) {
      // Reject non-image HTTP payloads (e.g. HTML anti-hotlink error pages).
      return null;
    }

    const supported = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'avif'};
    if (url != null) {
      final uri = Uri.tryParse(url);
      if (uri != null) {
        for (final key in const ['wx_fmt', 'format', 'fmt']) {
          final param = uri.queryParameters[key]?.toLowerCase();
          if (param != null && supported.contains(param)) {
            return param == 'jpeg' ? 'jpg' : param;
          }
        }
        final path = uri.path.toLowerCase();
        final dot = path.lastIndexOf('.');
        if (dot >= 0 && dot < path.length - 1) {
          final ext = path.substring(dot + 1);
          if (supported.contains(ext)) return ext == 'jpeg' ? 'jpg' : ext;
        }
      }
    }
    return trustedImage || (mime != null && mime.startsWith('image/'))
        ? 'jpg'
        : null;
  }

  Future<void> _openInBrowser() async {
    final link = _readerArticle.link ?? widget.article.link;
    if (link == null) {
      showMoyueSnackBar(context, context.l10n.articleHasNoLink);
      return;
    }
    await openMoyueExternalLink(context, link);
  }

  Future<Uint8List?> _loadRemoteImage(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    try {
      final referer = _readerArticle.link?.origin ?? uri.origin;
      final response = await _imageClient
          .get(
            uri,
            headers: {
              'user-agent':
                  'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36',
              'referer': '$referer/',
              'accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
            },
          )
          .timeout(const Duration(seconds: 12));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }
      if (response.bodyBytes.isEmpty) return null;
      return response.bodyBytes;
    } on Object {
      return null;
    }
  }

  Future<void> _showReaderMenu() async {
    final l10n = context.l10n;
    final hasLink = (_readerArticle.link ?? widget.article.link) != null;
    final action = await showMoyueActionMenu<_RssReaderMenuAction>(
      context: context,
      title: l10n.rssReaderTitle,
      enableDrag: true,
      actions: [
        MoyueMenuAction(
          value: _RssReaderMenuAction.toggleTextOnly,
          label: _textOnly
              ? l10n.rssSwitchToWithImages
              : l10n.rssSwitchToTextOnly,
          icon: _textOnly
              ? Icons.image_outlined
              : Icons.notes_rounded,
        ),
        if (_savedLibraryDocument != null) ...[
          MoyueMenuAction(
            value: _RssReaderMenuAction.openInLibrary,
            label: l10n.rssOpenInLibrary,
            icon: Icons.menu_book_outlined,
          ),
          MoyueMenuAction(
            value: _RssReaderMenuAction.updateLibraryCopy,
            label: l10n.rssUpdateLibraryCopy,
            icon: Icons.sync_rounded,
          ),
        ] else
          MoyueMenuAction(
            value: _RssReaderMenuAction.saveToLibrary,
            label: l10n.rssSaveToLibrary,
            icon: Icons.bookmark_add_outlined,
          ),
        MoyueMenuAction(
          value: _RssReaderMenuAction.increaseFont,
          label: l10n.rssIncreaseFontSize,
          icon: Icons.text_increase_rounded,
        ),
        MoyueMenuAction(
          value: _RssReaderMenuAction.decreaseFont,
          label: l10n.rssDecreaseFontSize,
          icon: Icons.text_decrease_rounded,
        ),
        if ((_textScale - 1.0).abs() > 0.01)
          MoyueMenuAction(
            value: _RssReaderMenuAction.resetFont,
            label: l10n.rssResetFontSize,
            icon: Icons.restart_alt_rounded,
          ),
        if (hasLink)
          MoyueMenuAction(
            value: _RssReaderMenuAction.refreshExtract,
            label: l10n.rssRefreshExtractAction,
            icon: Icons.refresh_rounded,
          ),
        if (hasLink && _canRunWebViewExtract)
          MoyueMenuAction(
            value: _RssReaderMenuAction.deepExtract,
            label: l10n.rssDeepExtractAction,
            icon: Icons.auto_fix_high_outlined,
          ),
        if (hasLink)
          MoyueMenuAction(
            value: _RssReaderMenuAction.openInBrowser,
            label: l10n.rssOpenInBrowser,
            icon: Icons.open_in_browser_rounded,
          ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _RssReaderMenuAction.toggleTextOnly:
        await _toggleTextOnly();
      case _RssReaderMenuAction.increaseFont:
        setState(() => _textScale = (_textScale + 0.1).clamp(0.85, 1.45));
      case _RssReaderMenuAction.decreaseFont:
        setState(() => _textScale = (_textScale - 0.1).clamp(0.85, 1.45));
      case _RssReaderMenuAction.resetFont:
        setState(() => _textScale = 1.0);
      case _RssReaderMenuAction.saveToLibrary:
        await _saveToLibrary();
      case _RssReaderMenuAction.openInLibrary:
        await _openInLibrary();
      case _RssReaderMenuAction.updateLibraryCopy:
        await _saveToLibrary(updateExisting: true);
      case _RssReaderMenuAction.refreshExtract:
        unawaited(_loadArticle(forceRefresh: true, preferDeepExtract: false));
      case _RssReaderMenuAction.deepExtract:
        unawaited(_loadArticle(forceRefresh: true, preferDeepExtract: true));
      case _RssReaderMenuAction.openInBrowser:
        await _openInBrowser();
    }
  }

  void _stepInkPage(int direction) {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (!position.hasContentDimensions) return;
    final padding = MediaQuery.paddingOf(context);
    final plan = computeInkPageTurnPlan(
      currentPixels: position.pixels,
      minScrollExtent: position.minScrollExtent,
      maxScrollExtent: position.maxScrollExtent,
      viewportDimension: position.viewportDimension,
      topObstacle: padding.top,
      // _RssInkFooter is ~36px + bottom safe area.
      bottomObstacle: 36.0 + padding.bottom,
      textScale: _textScale,
      direction: direction,
    );
    if (plan == null) return;
    _scrollController.jumpTo(plan.targetPixels);
    _inkPageGuide.show(plan);
  }

  void _handleBodyTap(Offset position, Size viewport, bool inkMode) {
    if (_pointerHitInteractive) {
      _pointerHitInteractive = false;
      return;
    }
    if (_hasActiveSelection) return;
    if (inkMode) {
      final relX = viewport.width <= 0 ? 0.5 : position.dx / viewport.width;
      final relY = viewport.height <= 0 ? 0.5 : position.dy / viewport.height;
      if (relX < 0.28 || relY < 0.22) {
        _chromeVisible.value = false;
        _stepInkPage(-1);
        return;
      }
      if (relX > 0.72 || relY > 0.78) {
        _chromeVisible.value = false;
        _stepInkPage(1);
        return;
      }
      _inkPageGuide.clear();
    }
    _chromeVisible.value = !_chromeVisible.value;
  }

  String _originLabel(BuildContext context, RssContentOrigin origin) {
    final l10n = context.l10n;
    return switch (origin) {
      RssContentOrigin.cache => l10n.rssOriginCache,
      RssContentOrigin.feedFullText => l10n.rssOriginFeedFull,
      RssContentOrigin.httpReadability => l10n.rssOriginReader,
      RssContentOrigin.webViewReadability => l10n.rssOriginDeepReader,
      RssContentOrigin.summaryFallback => l10n.rssOriginSummary,
    };
  }

  String _formatDate(DateTime date) {
    final local = date.toLocal();
    final mm = local.month.toString().padLeft(2, '0');
    final dd = local.day.toString().padLeft(2, '0');
    return '${local.year}-$mm-$dd';
  }

  Color _overlayForeground(BuildContext context, Brightness background) {
    final ink = Theme.of(context).extension<MoyueInkTheme>();
    if (ink?.enabled ?? false) {
      return background == Brightness.dark
          ? ink!.grayRamp[14]
          : ink!.grayRamp[0];
    }
    return moyueGlassForeground(context, background);
  }

  void _updateOverlayTone(ReaderOverlayTone tone) {
    if (!mounted || _overlayTone.value == tone) return;
    _overlayTone.value = tone;
  }

  static const double _chromeScrollHideDistance = 108;
  static const double _chromeTopSafeZone = 64;

  bool _onRssScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    final inkMode = DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false;
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _inkPageGuide.clear();
      _userScrolling = true;
      _scrollHideAnchor = notification.metrics.pixels;
    } else if (notification is UserScrollNotification &&
        notification.direction != ScrollDirection.idle) {
      _userScrolling = true;
      _scrollHideAnchor ??= notification.metrics.pixels;
    } else if (notification is ScrollUpdateNotification &&
        (_userScrolling || notification.dragDetails != null)) {
      final pixels = notification.metrics.pixels;
      if (pixels > _chromeTopSafeZone) _scrolledPastTop = true;
      if (pixels <= 12 && _scrolledPastTop) {
        _scrolledPastTop = false;
        _scrollHideAnchor = pixels;
        if (!inkMode && !_chromeVisible.value) {
          _chromeVisible.value = true;
        }
      } else if (_chromeVisible.value) {
        final anchor = _scrollHideAnchor ?? pixels;
        if (pixels < anchor) {
          _scrollHideAnchor = pixels;
        } else if (pixels > _chromeTopSafeZone &&
            pixels - anchor >= _chromeScrollHideDistance) {
          _chromeVisible.value = false;
        }
      }
    } else if (notification is ScrollEndNotification) {
      if (_userScrolling &&
          notification.metrics.pixels <= 12 &&
          _scrolledPastTop &&
          !inkMode) {
        _scrolledPastTop = false;
        _chromeVisible.value = true;
      }
      _userScrolling = false;
      _scrollHideAnchor = null;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final display = DisplayPreferencesScope.maybeOf(context);
    final inkMode = display?.isInkMode ?? false;
    final adaptivePaper = usesAdaptiveReaderPaper(context);
    final palette = moyueMarkdownPaletteOf(context);
    final theme = Theme.of(context);
    final mediaQuery = MediaQuery.of(context);
    final fallbackBrightness = ThemeData.estimateBrightnessForColor(
      palette.surface,
    );
    final viewportWidth = math.max(1.0, mediaQuery.size.width);
    final topLeadingXRatio = ((16.0 + 22.0) / viewportWidth).clamp(0.03, 0.35);
    final topActionXRatio = ((viewportWidth - 16.0 - 22.0) / viewportWidth)
        .clamp(0.65, 0.97);
    final topInset = mediaQuery.padding.top + (inkMode ? 22 : 76);
    final bottomInset = mediaQuery.padding.bottom + (inkMode ? 54 : 72);
    final visibleBlocks = <({int sourceIndex, RssContentBlock block})>[
      for (var i = 0; i < _readerArticle.blocks.length; i++)
        if (!_textOnly || !_readerArticle.blocks[i].isImage)
          (sourceIndex: i, block: _readerArticle.blocks[i]),
    ];
    final headerTitle = _readerArticle.title.trim().isEmpty
        ? _readerArticle.sourceTitle
        : _readerArticle.title.trim();

    final readerScrollBody = NotificationListener<ScrollNotification>(
      onNotification: _onRssScroll,
      child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (event) {
                _tapPointerId = event.pointer;
                _tapDownPosition = event.position;
                _tapDownAt = DateTime.now();
                _tapMoved = false;
              },
              onPointerMove: (event) {
                if (event.pointer != _tapPointerId || _tapDownPosition == null) {
                  return;
                }
                if ((event.position - _tapDownPosition!).distance > 12) {
                  _tapMoved = true;
                }
              },
              onPointerUp: (event) {
                if (event.pointer != _tapPointerId) return;
                final downAt = _tapDownAt;
                final moved = _tapMoved;
                final pos = event.position;
                _tapPointerId = null;
                _tapDownPosition = null;
                _tapDownAt = null;
                _tapMoved = false;
                if (moved || downAt == null) {
                  _pointerHitInteractive = false;
                  return;
                }
                if (DateTime.now().difference(downAt) >
                    const Duration(milliseconds: 280)) {
                  _pointerHitInteractive = false;
                  return;
                }
                _handleBodyTap(pos, mediaQuery.size, inkMode);
              },
              onPointerCancel: (_) {
                _tapPointerId = null;
                _tapDownPosition = null;
                _tapDownAt = null;
                _tapMoved = false;
                _pointerHitInteractive = false;
              },
              child: MediaQuery(
                data: mediaQuery.copyWith(
                  textScaler: TextScaler.linear(_textScale),
                ),
                child: SelectionArea(
                  onSelectionChanged: (content) {
                    _hasActiveSelection =
                        content?.plainText.trim().isNotEmpty ?? false;
                  },
                  child: CustomScrollView(
                    controller: _scrollController,
                    scrollCacheExtent: const ScrollCacheExtent.pixels(600),
                    physics: inkMode
                        ? const ClampingScrollPhysics()
                        : const BouncingScrollPhysics(
                            parent: AlwaysScrollableScrollPhysics(),
                          ),
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          math.max(
                            inkMode ? 26.0 : 24.0,
                            (viewportWidth - 680.0) / 2,
                          ),
                          topInset,
                          math.max(
                            inkMode ? 26.0 : 24.0,
                            (viewportWidth - 680.0) / 2,
                          ),
                          0,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _ArticleEditorialHeader(
                                article: _readerArticle,
                                palette: palette,
                                inkMode: inkMode,
                                textOnly: _textOnly,
                                originLabel: _originLabel(
                                  context,
                                  _readerArticle.origin,
                                ),
                                formattedDate:
                                    _readerArticle.publishedAt == null
                                    ? null
                                    : _formatDate(_readerArticle.publishedAt!),
                                onInteractiveDown: () =>
                                    _pointerHitInteractive = true,
                                onToggleTextOnly: () =>
                                    unawaited(_toggleTextOnly()),
                              ),
                              if (_stage != _ExtractionStage.idle) ...[
                                const SizedBox(height: 14),
                                _ExtractionStatusStrip(
                                  stage: _stage,
                                  palette: palette,
                                  inkMode: inkMode,
                                ),
                              ],
                              const SizedBox(height: 20),
                            ],
                          ),
                        ),
                      ),
                      if (visibleBlocks.isEmpty)
                        SliverPadding(
                          padding: EdgeInsets.symmetric(
                            horizontal: math.max(
                              inkMode ? 26.0 : 24.0,
                              (viewportWidth - 680.0) / 2,
                            ),
                          ),
                          sliver: SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              child: Text(
                                l10n.rssEmptyArticleNotice,
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  color: palette.mutedForeground,
                                  height: 1.75,
                                ),
                              ),
                            ),
                          ),
                        )
                      else
                        SliverPadding(
                          padding: EdgeInsets.symmetric(
                            horizontal: math.max(
                              inkMode ? 26.0 : 24.0,
                              (viewportWidth - 680.0) / 2,
                            ),
                          ),
                          sliver: SliverList.builder(
                            itemCount: visibleBlocks.length,
                            itemBuilder: (context, index) {
                              final entry = visibleBlocks[index];
                              return KeyedSubtree(
                                key: ValueKey<int>(entry.sourceIndex),
                                child: Align(
                                  alignment: AlignmentDirectional.topStart,
                                  child: _RssBlockWidget(
                                    block: entry.block,
                                    palette: palette,
                                    inkMode: inkMode,
                                    imageCache: _imageCache,
                                    imageLoader: _loadRemoteImage,
                                    onInteractiveDown: () =>
                                        _pointerHitInteractive = true,
                                    onImageTap: (payload) => unawaited(
                                      ImageLightbox.show(
                                        context,
                                        payload.bytes,
                                        sourceRect: payload.sourceRect,
                                        intrinsicSize: payload.intrinsicSize,
                                        previewCacheWidth:
                                            payload.previewCacheWidth,
                                        sourceBorderRadius:
                                            BorderRadius.circular(
                                              inkMode ? 2 : 12,
                                            ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          math.max(
                            inkMode ? 26.0 : 24.0,
                            (viewportWidth - 680.0) / 2,
                          ),
                          0,
                          math.max(
                            inkMode ? 26.0 : 24.0,
                            (viewportWidth - 680.0) / 2,
                          ),
                          bottomInset,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (_extractionFailed &&
                                  _stage == _ExtractionStage.idle) ...[
                                const SizedBox(height: 20),
                                _FallbackNoticeCard(
                                  palette: palette,
                                  inkMode: inkMode,
                                  hasLink:
                                      (_readerArticle.link ??
                                          widget.article.link) !=
                                      null,
                                  onInteractiveDown: () =>
                                      _pointerHitInteractive = true,
                                  onRetry: () => unawaited(
                                    _loadArticle(
                                      forceRefresh: true,
                                      preferDeepExtract: false,
                                    ),
                                  ),
                                  onOpenBrowser: () =>
                                      unawaited(_openInBrowser()),
                                ),
                              ],
                              if ((_readerArticle.link ??
                                          widget.article.link) !=
                                      null &&
                                  !_extractionFailed &&
                                  _stage == _ExtractionStage.idle) ...[
                                const SizedBox(height: 28),
                                Divider(
                                  height: 1,
                                  thickness: inkMode ? 0.9 : 0.6,
                                  color: palette.outline.withValues(
                                    alpha: inkMode ? 0.8 : 0.45,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 8,
                                  children: [
                                    if (_savedLibraryDocument != null) ...[
                                      _QuietFooterAction(
                                        icon: Icons.menu_book_outlined,
                                        label: l10n.rssOpenInLibrary,
                                        palette: palette,
                                        inkMode: inkMode,
                                        onInteractiveDown: () =>
                                            _pointerHitInteractive = true,
                                        onTap: () =>
                                            unawaited(_openInLibrary()),
                                      ),
                                      _QuietFooterAction(
                                        icon: Icons.sync_rounded,
                                        label: l10n.rssUpdateLibraryCopy,
                                        palette: palette,
                                        inkMode: inkMode,
                                        busy: _savingToLibrary,
                                        onInteractiveDown: () =>
                                            _pointerHitInteractive = true,
                                        onTap: () => unawaited(
                                          _saveToLibrary(updateExisting: true),
                                        ),
                                      ),
                                    ] else
                                      _QuietFooterAction(
                                        icon: Icons.bookmark_add_outlined,
                                        label: l10n.rssSaveToLibrary,
                                        palette: palette,
                                        inkMode: inkMode,
                                        busy: _savingToLibrary,
                                        onInteractiveDown: () =>
                                            _pointerHitInteractive = true,
                                        onTap: () =>
                                            unawaited(_saveToLibrary()),
                                      ),
                                    _QuietFooterAction(
                                      icon: Icons.open_in_browser_rounded,
                                      label: l10n.rssOpenInBrowser,
                                      palette: palette,
                                      inkMode: inkMode,
                                      onInteractiveDown: () =>
                                          _pointerHitInteractive = true,
                                      onTap: () => unawaited(_openInBrowser()),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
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
    return Scaffold(
      backgroundColor: palette.surface,
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (inkMode) ...[
            Positioned.fill(
              child: ColoredBox(
                color: palette.surface,
                child: readerScrollBody,
              ),
            ),
            const Positioned.fill(child: MoyueInkPaperTexture()),
            Positioned.fill(
              child: InkPageTurnGuideOverlay(
                controller: _inkPageGuide,
                horizontalInset: 26,
              ),
            ),
          ] else
            Positioned.fill(
              child: ReaderOverlayToneSampler(
                backgroundColor: palette.surface,
                enabledListenable: _chromeVisible,
                topSampleY: mediaQuery.padding.top + 30,
                bottomSampleY: mediaQuery.size.height - 32,
                topLeadingXRatio: topLeadingXRatio,
                topActionXRatio: topActionXRatio,
                bottomSlotXRatios: const [],
                onChanged: _updateOverlayTone,
                child: MoyuePaperSurface(
                  color: palette.surface,
                  useAppBackdrop: adaptivePaper,
                  child: readerScrollBody,
                ),
              ),
            ),
            if (inkMode)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: ValueListenableBuilder<double>(
                  valueListenable: _scrollProgress,
                  builder: (context, progress, _) => _RssInkFooter(
                    title: headerTitle,
                    progress: progress,
                    textOnly: _textOnly,
                    palette: palette,
                  ),
                ),
              ),
            if (!inkMode)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: ReaderTopEdgeScrim(
                  surfaceColor: palette.surface,
                  topPadding: mediaQuery.padding.top,
                ),
              ),
            if (inkMode)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: ValueListenableBuilder<bool>(
                  valueListenable: _chromeVisible,
                  builder: (context, visible, _) {
                    if (!visible) return const SizedBox.shrink();
                    return _RssInkReaderHeader(
                      key: const ValueKey('rss-ink-reader-header'),
                      title: headerTitle,
                      onBack: () => Navigator.of(context).maybePop(),
                      onAction: _showReaderMenu,
                    );
                  },
                ),
              )
            else
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: ValueListenableBuilder<bool>(
                  valueListenable: _chromeVisible,
                  builder: (context, visible, child) => MoyueFloatingGlassMotion(
                    key: const ValueKey('rss-reader-chrome-header'),
                    visible: visible,
                    hiddenOffset: const Offset(0, -1.2),
                    duration: chromeShowDuration,
                    reverseDuration: chromeHideDuration,
                    child: child!,
                  ),
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: ValueListenableBuilder<ReaderOverlayTone?>(
                        valueListenable: _overlayTone,
                        builder: (context, tone, _) {
                          final titleColor = _overlayForeground(
                            context,
                            tone?.topTitle ?? fallbackBrightness,
                          );
                          return FloatingDocumentHeader(
                            title: headerTitle,
                            titleHeroTag: widget.titleHeroTag,
                            shareBackdrop: true,
                            onBack: () => Navigator.of(context).maybePop(),
                            actionIcon: Icons.more_horiz_rounded,
                            actionLabel: l10n.rssReaderTitle,
                            onAction: _showReaderMenu,
                            foregroundColor: titleColor,
                            leadingForegroundColor: _overlayForeground(
                              context,
                              tone?.topLeading ?? fallbackBrightness,
                            ),
                            titleForegroundColor: titleColor,
                            actionForegroundColor: _overlayForeground(
                              context,
                              tone?.topAction ?? fallbackBrightness,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            if (_activeWebViewUrl case final url?)
              Positioned(
                left: 0,
                top: 0,
                child: RssWebViewExtractorHost(
                  key: ValueKey('rss-wv-$_activeWebViewRunId'),
                  url: url,
                  onCompleted: (result) =>
                      _handleWebViewCompleted(_activeWebViewRunId, result),
                ),
              ),
          ],
        ),
    );
  }
}

class _ArticleEditorialHeader extends StatelessWidget {
  const _ArticleEditorialHeader({
    required this.article,
    required this.palette,
    required this.inkMode,
    required this.textOnly,
    required this.originLabel,
    required this.formattedDate,
    required this.onInteractiveDown,
    required this.onToggleTextOnly,
  });

  final RssReaderArticle article;
  final MoyueMarkdownPalette palette;
  final bool inkMode;
  final bool textOnly;
  final String originLabel;
  final String? formattedDate;
  final VoidCallback onInteractiveDown;
  final VoidCallback onToggleTextOnly;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final metaParts = <String>[
      if (article.sourceTitle.trim().isNotEmpty) article.sourceTitle.trim(),
      if (article.author != null && article.author!.trim().isNotEmpty)
        article.author!.trim(),
      ?formattedDate,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (metaParts.isNotEmpty)
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              for (final part in metaParts)
                Text(
                  part,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: palette.mutedForeground,
                    letterSpacing: 0.2,
                  ),
                ),
            ],
          ),
        const SizedBox(height: 8),
        MoyueRichMathText(
          text: article.title.trim().isEmpty
              ? article.sourceTitle
              : article.title,
          style:
              (theme.textTheme.headlineSmall ?? const TextStyle(fontSize: 22))
                  .copyWith(
                    color: palette.heading,
                    fontWeight: FontWeight.w700,
                    height: 1.32,
                  ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Text(
              originLabel,
              style: theme.textTheme.labelSmall?.copyWith(
                color: palette.mutedForeground,
              ),
            ),
            const Spacer(),
            Listener(
              onPointerDown: (_) => onInteractiveDown(),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  key: const ValueKey('rss-text-only-toggle'),
                  onTap: onToggleTextOnly,
                  borderRadius: BorderRadius.circular(inkMode ? 4 : 8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: textOnly
                          ? palette.foreground.withValues(
                              alpha: inkMode ? 0.12 : 0.08,
                            )
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(inkMode ? 4 : 8),
                      border: Border.all(
                        color: textOnly
                            ? palette.foreground.withValues(
                                alpha: inkMode ? 0.85 : 0.45,
                              )
                            : palette.outline.withValues(
                                alpha: inkMode ? 0.75 : 0.55,
                              ),
                        width: inkMode ? 1.0 : 0.8,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          textOnly ? Icons.notes_rounded : Icons.image_outlined,
                          size: 14,
                          color: textOnly
                              ? palette.foreground
                              : palette.mutedForeground,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          textOnly
                              ? l10n.rssTextOnlyMode
                              : l10n.rssWithImagesMode,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: textOnly
                                ? palette.foreground
                                : palette.mutedForeground,
                            fontWeight: textOnly
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Divider(
          height: 1,
          thickness: inkMode ? 0.9 : 0.6,
          color: palette.outline.withValues(alpha: inkMode ? 0.8 : 0.45),
        ),
      ],
    );
  }
}

class _ExtractionStatusStrip extends StatelessWidget {
  const _ExtractionStatusStrip({
    required this.stage,
    required this.palette,
    required this.inkMode,
  });

  final _ExtractionStage stage;
  final MoyueMarkdownPalette palette;
  final bool inkMode;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final label = stage == _ExtractionStage.webViewExtracting
        ? l10n.rssDeepExtractingBody
        : l10n.rssExtractingBody;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: palette.blockquoteSurface,
        borderRadius: BorderRadius.circular(inkMode ? 4 : 8),
        border: Border.all(
          color: palette.outline.withValues(alpha: inkMode ? 0.8 : 0.45),
          width: inkMode ? 0.9 : 0.6,
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: palette.mutedForeground,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: palette.mutedForeground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RssBlockWidget extends StatelessWidget {
  const _RssBlockWidget({
    required this.block,
    required this.palette,
    required this.inkMode,
    required this.imageCache,
    required this.imageLoader,
    required this.onInteractiveDown,
    required this.onImageTap,
  });

  final RssContentBlock block;
  final MoyueMarkdownPalette palette;
  final bool inkMode;
  final ReaderImageSessionCache imageCache;
  final Future<Uint8List?> Function(String url) imageLoader;
  final VoidCallback onInteractiveDown;
  final ValueChanged<ReaderImageTapPayload> onImageTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bodyStyle = (theme.textTheme.bodyLarge ?? const TextStyle(fontSize: 16))
        .copyWith(
          color: palette.foreground,
          height: inkMode ? 1.9 : 1.76,
          letterSpacing: inkMode ? 0.15 : 0.05,
        );

    switch (block.type) {
      case RssBlockType.heading:
        final headingStyle = switch (block.level) {
          1 => theme.textTheme.headlineLarge?.copyWith(
            color: palette.heading,
            height: inkMode ? 1.28 : 1.2,
            fontWeight: inkMode ? FontWeight.w700 : FontWeight.w800,
            letterSpacing: inkMode ? 0 : -0.65,
          ),
          2 => theme.textTheme.headlineMedium?.copyWith(
            color: palette.heading,
            height: inkMode ? 1.32 : 1.27,
            fontWeight: FontWeight.w700,
            letterSpacing: inkMode ? 0 : -0.38,
          ),
          3 => theme.textTheme.titleLarge?.copyWith(
            color: palette.heading,
            height: 1.34,
            fontWeight: FontWeight.w700,
          ),
          _ => theme.textTheme.titleMedium?.copyWith(
            color: palette.heading,
            height: 1.4,
            fontWeight: FontWeight.w700,
          ),
        };
        final headingPadding = switch (block.level) {
          1 => const EdgeInsets.only(top: 22, bottom: 9),
          2 => const EdgeInsets.only(top: 18, bottom: 8),
          3 => const EdgeInsets.only(top: 14, bottom: 6),
          _ => const EdgeInsets.only(top: 11, bottom: 5),
        };
        return Padding(
          padding: headingPadding,
          child: MoyueRichMathText(
            text: block.text,
            style:
                headingStyle ??
                TextStyle(
                  fontSize: 18,
                  color: palette.heading,
                  fontWeight: FontWeight.w700,
                  height: 1.34,
                ),
          ),
        );

      case RssBlockType.paragraph:
        return Padding(
          padding: EdgeInsets.only(bottom: inkMode ? 18 : 16),
          child: MoyueRichMathText(text: block.text, style: bodyStyle),
        );

      case RssBlockType.blockquote:
        return Padding(
          padding: EdgeInsets.only(top: 4, bottom: inkMode ? 18 : 16),
          child: Container(
            width: double.infinity,
            padding: inkMode
                ? const EdgeInsets.fromLTRB(18, 10, 14, 10)
                : const EdgeInsets.fromLTRB(16, 12, 16, 12),
            decoration: inkMode
                ? BoxDecoration(
                    color: Colors.transparent,
                    border: Border.symmetric(
                      horizontal: BorderSide(
                        color: palette.outline.withValues(alpha: 0.8),
                        width: 0.8,
                      ),
                    ),
                  )
                : BoxDecoration(
                    color: palette.blockquoteSurface,
                    border: Border.all(
                      color: palette.outline.withValues(alpha: 0.45),
                      width: 0.7,
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
            child: MoyueRichMathText(
              text: block.text,
              style: bodyStyle.copyWith(
                color: palette.mutedForeground,
                height: inkMode ? 1.8 : 1.72,
                fontStyle: inkMode ? FontStyle.italic : null,
              ),
            ),
          ),
        );

      case RssBlockType.listItem:
        final marker = block.ordered ? '${block.level}.' : '•';
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: block.ordered ? 27 : 20,
                child: Text(
                  marker,
                  style: bodyStyle.copyWith(
                    color: palette.accent,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Expanded(
                child: MoyueRichMathText(text: block.text, style: bodyStyle),
              ),
            ],
          ),
        );

      case RssBlockType.codeBlock:
        return Padding(
          padding: EdgeInsets.only(top: 4, bottom: inkMode ? 18 : 16),
          child: Listener(
            onPointerDown: (_) => onInteractiveDown(),
            child: buildMoyueCodeBlockWidget(
              context,
              source: block.text,
              language: block.language,
            ),
          ),
        );

      case RssBlockType.mathBlock:
        return Padding(
          padding: EdgeInsets.only(top: 2, bottom: inkMode ? 18 : 16),
          child: MoyueMathBlockWidget(
            expression: block.text,
            style: bodyStyle,
            inkMode: inkMode,
          ),
        );

      case RssBlockType.image:
        final url = block.imageUrl;
        if (url == null || url.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Listener(
                onPointerDown: (_) => onInteractiveDown(),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(inkMode ? 2 : 12),
                  child: StableReaderImage(
                    loader: () => imageLoader(url),
                    cacheKey: url,
                    sessionCache: imageCache,
                    semanticLabel: block.text.isEmpty ? null : block.text,
                    onTapImage: onImageTap,
                    errorBuilder: (context) => Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 16,
                      ),
                      decoration: BoxDecoration(
                        color: palette.blockquoteSurface,
                        borderRadius: BorderRadius.circular(inkMode ? 2 : 12),
                        border: Border.all(
                          color: palette.outline.withValues(alpha: 0.5),
                          width: 0.7,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.broken_image_outlined,
                            size: 16,
                            color: palette.mutedForeground,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            context.l10n.rssImageLoadFailed,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: palette.mutedForeground,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (block.text.trim().isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  block.text.trim(),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: palette.mutedForeground,
                    height: 1.45,
                  ),
                ),
              ],
            ],
          ),
        );

      case RssBlockType.divider:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Divider(
            height: 1,
            thickness: inkMode ? 0.9 : 0.8,
            color: palette.outline.withValues(alpha: 0.82),
          ),
        );
    }
  }
}

class _FallbackNoticeCard extends StatelessWidget {
  const _FallbackNoticeCard({
    required this.palette,
    required this.inkMode,
    required this.hasLink,
    required this.onInteractiveDown,
    required this.onRetry,
    required this.onOpenBrowser,
  });

  final MoyueMarkdownPalette palette;
  final bool inkMode;
  final bool hasLink;
  final VoidCallback onInteractiveDown;
  final VoidCallback onRetry;
  final VoidCallback onOpenBrowser;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.blockquoteSurface,
        borderRadius: BorderRadius.circular(inkMode ? 4 : 10),
        border: Border.all(
          color: palette.outline.withValues(alpha: inkMode ? 0.85 : 0.5),
          width: inkMode ? 0.9 : 0.7,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.rssSummaryFallbackNotice,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: palette.mutedForeground,
              height: 1.55,
            ),
          ),
          if (hasLink) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                _QuietFooterAction(
                  icon: Icons.refresh_rounded,
                  label: l10n.rssRetryExtract,
                  palette: palette,
                  inkMode: inkMode,
                  onInteractiveDown: onInteractiveDown,
                  onTap: onRetry,
                ),
                _QuietFooterAction(
                  icon: Icons.open_in_browser_rounded,
                  label: l10n.rssOpenInBrowser,
                  palette: palette,
                  inkMode: inkMode,
                  onInteractiveDown: onInteractiveDown,
                  onTap: onOpenBrowser,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _QuietFooterAction extends StatelessWidget {
  const _QuietFooterAction({
    required this.icon,
    required this.label,
    required this.palette,
    required this.inkMode,
    required this.onInteractiveDown,
    required this.onTap,
    this.busy = false,
  });

  final IconData icon;
  final String label;
  final MoyueMarkdownPalette palette;
  final bool inkMode;
  final VoidCallback onInteractiveDown;
  final VoidCallback onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => onInteractiveDown(),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: busy ? null : onTap,
          borderRadius: BorderRadius.circular(inkMode ? 4 : 8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(inkMode ? 4 : 8),
              border: Border.all(
                color: palette.outline.withValues(alpha: inkMode ? 0.85 : 0.6),
                width: inkMode ? 0.9 : 0.7,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (busy)
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.8,
                      color: palette.foreground,
                    ),
                  )
                else
                  Icon(icon, size: 15, color: palette.foreground),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: palette.foreground,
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

class _RssInkReaderHeader extends StatelessWidget {
  const _RssInkReaderHeader({
    required this.title,
    required this.onBack,
    required this.onAction,
    super.key,
  });

  final String title;
  final VoidCallback onBack;
  final VoidCallback onAction;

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
          border: Border(bottom: BorderSide(color: colors.onSurface, width: 1)),
        ),
        child: SafeArea(
          bottom: false,
          child: SizedBox(
            height: 52,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left_rounded, size: 24),
                    tooltip: l10n.back,
                    color: colors.onSurface,
                    onPressed: onBack,
                  ),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.more_horiz_rounded, size: 22),
                    tooltip: l10n.rssReaderTitle,
                    color: colors.onSurface,
                    onPressed: onAction,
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

class _RssInkFooter extends StatelessWidget {
  const _RssInkFooter({
    required this.title,
    required this.progress,
    required this.textOnly,
    required this.palette,
  });

  final String title;
  final double progress;
  final bool textOnly;
  final MoyueMarkdownPalette palette;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final percent = (progress * 100).round().clamp(0, 100);
    final statusText = percent >= 99
        ? l10n.readingCompleted
        : l10n.readingProgressPercent(percent);
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    return Container(
      color: palette.surface,
      padding: EdgeInsets.fromLTRB(24, 6, 24, bottomPadding + 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            height: 0.8,
            color: palette.outline.withValues(alpha: 0.75),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: palette.mutedForeground,
                  ),
                ),
              ),
              if (textOnly) ...[
                const SizedBox(width: 8),
                Text(
                  l10n.rssTextOnlyMode,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: palette.foreground,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(width: 10),
              Text(
                statusText,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: palette.mutedForeground,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
