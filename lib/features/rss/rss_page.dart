import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/features/rss/rss_article_reader_page.dart';
import 'package:moyue_application/features/rss/rss_feed_articles_page.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/services/feed_icon_service.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/services/rss_article_extractor.dart';
import 'package:moyue_application/services/rss_service.dart';
import 'package:moyue_application/widgets/floating_page_shell.dart';
import 'package:moyue_application/widgets/moyue_animated_list_item.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';
import 'package:moyue_application/widgets/paper_list_selection.dart';
import 'package:moyue_application/widgets/play_download_progress_icon.dart';
import 'package:moyue_application/widgets/section_label.dart';

class RssPage extends StatefulWidget {
  const RssPage({
    this.initialSources = const [],
    this.rssService,
    this.articleExtractor,
    this.storage,
    this.iconService,
    super.key,
  });

  final List<FeedSource> initialSources;
  final RssService? rssService;
  final RssArticleExtractor? articleExtractor;
  final MoyueStorageService? storage;
  final FeedIconService? iconService;

  @override
  State<RssPage> createState() => RssPageState();
}

class RssPageState extends State<RssPage> with AutomaticKeepAliveClientMixin {
  static final ValueNotifier<FeedRefreshProgress?> _idleProgress =
      ValueNotifier<FeedRefreshProgress?>(null);

  late final RssService _rssService;
  late final FeedIconService _iconService;
  late final RssFeedDirectoryBridge _directoryBridge;
  final List<FeedSource> _sources = [];
  final Map<String, Uint8List> _sourceIcons = {};
  List<FeedArticle> _articles = [];
  String _query = '';
  String? _loadingSourceId;
  final ValueNotifier<FeedRefreshProgress?> _loadingProgress =
      ValueNotifier<FeedRefreshProgress?>(null);
  final ValueNotifier<int> _directoryVersion = ValueNotifier<int>(0);
  Timer? _completionHoldTimer;
  final Set<String> _selectedSourceIds = {};
  final Map<String, FeedLoadFailure> _failedSources = {};
  bool _storedFeedsFailed = false;
  bool _readingStoredFeeds = false;
  final Set<String> _pendingDeletes = {};
  Future<void>? _refreshCompletion;
  bool _deleting = false;
  int _revision = 0;
  Future<void>? _storedFeedLoad;
  final MoyueListReorderTracker _sourceReorderTracker =
      MoyueListReorderTracker();
  final MoyueListReorderTracker _articleReorderTracker =
      MoyueListReorderTracker();
  MoyueStorageService get _storage =>
      widget.storage ?? MoyueStorageService.instance;

  bool _canRefresh(String id) =>
      mounted &&
      !_pendingDeletes.contains(id) &&
      _sources.any((source) => source.id == id);

  bool get _selecting => _selectedSourceIds.isNotEmpty;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _rssService = widget.rssService ?? RssService();
    _iconService = widget.iconService ?? FeedIconService.instance;
    _sources.addAll(widget.initialSources);
    for (final source in _sources) {
      final cached = _iconService.peekCached(source.id);
      if (cached != null) _sourceIcons[source.id] = cached;
    }
    _directoryBridge = RssFeedDirectoryBridge(
      listenable: _directoryVersion,
      sourceById: _findSourceById,
      articlesFor: _articlesForSource,
      iconFor: (sourceId) => _sourceIcons[sourceId],
      failureMessageFor: _failureMessageFor,
      isLoadingSource: (sourceId) => sourceId == null
          ? _loadingSourceId != null
          : _loadingSourceId == sourceId,
      loadingProgress: _loadingProgress,
      onRefreshAll: _refreshAll,
      onRefreshSource: _refreshSource,
      onEditSource: _showEditSource,
      onDeleteSource: _deleteSingleSource,
      onOpenArticle: _openArticleFrom,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (TickerMode.valuesOf(context).enabled) {
      unawaited(_ensureStoredFeedLoad());
    }
  }

  void _notifyDirectoryChanged() {
    if (!mounted) return;
    _directoryVersion.value++;
  }

  void _setDirectoryState(VoidCallback fn) {
    if (!mounted) return;
    setState(fn);
    _directoryVersion.value++;
  }

  FeedSource? _findSourceById(String id) {
    for (final source in _sources) {
      if (source.id == id) return source;
    }
    return null;
  }

  List<FeedArticle> _articlesForSource(String? sourceId) {
    if (sourceId == null) return List<FeedArticle>.unmodifiable(_articles);
    return List<FeedArticle>.unmodifiable(
      _articles.where((article) => article.sourceId == sourceId),
    );
  }

  String? _failureMessageFor(BuildContext context, String sourceId) {
    final failure = _failedSources[sourceId];
    if (failure == null) return null;
    return _localizedFailureMessage(context, failure);
  }

  String _localizedFailureMessage(
    BuildContext context,
    FeedLoadFailure failure,
  ) {
    final l10n = context.l10n;
    return switch (failure) {
      FeedLoadFailure.notFound => l10n.rssFeedNotFound,
      FeedLoadFailure.accessDenied => l10n.rssFeedAccessDenied,
      FeedLoadFailure.server => l10n.rssFeedServerError,
      FeedLoadFailure.timeout => l10n.rssFeedTimeout,
      FeedLoadFailure.tooLarge => l10n.rssFeedTooLarge,
      FeedLoadFailure.invalidFeed => l10n.rssFeedInvalid,
      FeedLoadFailure.network => l10n.rssFeedNetworkError,
    };
  }

  static List<FeedArticle> _sortArticlesByDate(List<FeedArticle> items) {
    final sorted = List<FeedArticle>.of(items);
    sorted.sort((a, b) {
      final at = a.publishedAt;
      final bt = b.publishedAt;
      if (at == null && bt == null) return 0;
      if (at == null) return 1;
      if (bt == null) return -1;
      return bt.compareTo(at);
    });
    return sorted;
  }

  Future<void> _ensureStoredFeedLoad() {
    final pending = _storedFeedLoad;
    if (pending != null) return pending;
    if (_sources.isNotEmpty) {
      unawaited(_prefetchIcons(_sources));
    }
    return _storedFeedLoad = _loadStoredFeeds();
  }

  Future<Uint8List?> _readFeedIconSafe(FeedSource source) async {
    try {
      return await _storage.readFeedIcon(source);
    } on Object {
      return null;
    }
  }

  Future<void> _writeFeedIconSafe(FeedSource source, Uint8List bytes) async {
    try {
      await _storage.saveFeedIcon(source, bytes);
    } on Object {
      // Best-effort local icon cache.
    }
  }

  Future<void> _prefetchIcons(Iterable<FeedSource> sources) async {
    for (final source in List<FeedSource>.of(sources)) {
      if (!mounted) return;
      await _ensureSourceIcon(source);
    }
  }

  Future<void> _ensureSourceIcon(
    FeedSource source, {
    bool forceRefresh = false,
  }) async {
    final bytes = await _iconService.resolveIcon(
      source,
      forceRefresh: forceRefresh,
      readDiskCache: _readFeedIconSafe,
      writeDiskCache: _writeFeedIconSafe,
    );
    if (!mounted || bytes == null) return;
    if (!_sources.any((item) => item.id == source.id)) return;
    if (identical(_sourceIcons[source.id], bytes)) return;
    _setDirectoryState(() => _sourceIcons[source.id] = bytes);
  }

  @override
  void dispose() {
    _completionHoldTimer?.cancel();
    _loadingProgress.dispose();
    _directoryVersion.dispose();
    if (widget.rssService == null) _rssService.dispose();
    super.dispose();
  }

  Map<String, int> _articleCountsBySource() {
    final counts = <String, int>{};
    for (final article in _articles) {
      counts[article.sourceId] = (counts[article.sourceId] ?? 0) + 1;
    }
    return counts;
  }

  void _openFeedPage({
    FeedSource? source,
    Object? titleHeroTag,
  }) {
    Navigator.of(context).push(
      moyuePageRoute<void>(
        context: context,
        builder: (_) => RssFeedArticlesPage(
          bridge: _directoryBridge,
          sourceId: source?.id,
          initialTitle: source?.title,
          titleHeroTag: titleHeroTag,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    final inkMode =
        (DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false) ||
        (theme.extension<MoyueInkTheme>()?.enabled ?? false);
    final query = _query.trim().toLowerCase();
    final isSearching = query.isNotEmpty;
    final sources = _sources
        .where((source) {
          return !isSearching ||
              source.title.toLowerCase().contains(query) ||
              source.url.toString().toLowerCase().contains(query);
        })
        .toList(growable: false);
    final articles = isSearching
        ? _articles
              .where((article) {
                return article.title.toLowerCase().contains(query) ||
                    article.summary.toLowerCase().contains(query) ||
                    article.sourceTitle.toLowerCase().contains(query);
              })
              .toList(growable: false)
        : const <FeedArticle>[];
    final countsBySource = _articleCountsBySource();

    _sourceReorderTracker.syncOrder([
      for (final source in sources) 'src:${source.id}',
    ]);
    _articleReorderTracker.syncOrder([
      for (final article in articles) 'art:${article.id}',
    ]);

    final selectingTitle = l10n.selectedItems(_selectedSourceIds.length);
    final singleSelectedSource = _selectedSourceIds.length == 1
        ? _findSourceById(_selectedSourceIds.first)
        : null;

    return FloatingPageShell(
      searchHint: l10n.searchSubscriptions,
      onSearch: (value) => setState(() => _query = value),
      showSearch: !_selecting,
      trailing: _selecting
          ? Builder(
              builder: (context) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (singleSelectedSource != null) ...[
                    MoyueGlassIconButton(
                      key: const ValueKey('rss-edit-selected-button'),
                      icon: const Icon(Icons.edit_outlined, size: 21),
                      onPressed: () {
                        setState(() => _selectedSourceIds.clear());
                        unawaited(_showEditSource(singleSelectedSource));
                      },
                      semanticLabel: l10n.editRssSubscription,
                      size: 44,
                      useOwnLayer: true,
                      settings: moyueGlassSettings(context),
                    ),
                    const SizedBox(width: 8),
                  ],
                  MoyueGlassIconButton(
                    icon: Icon(
                      Icons.delete_rounded,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    onPressed: _deleteSelectedSources,
                    semanticLabel: l10n.deleteSelectedSubscriptions,
                    size: 44,
                    useOwnLayer: true,
                    settings: moyueGlassSettings(context),
                  ),
                ],
              ),
            )
          : null,
      child: RefreshIndicator(
        onRefresh: _refreshAll,
        child: CustomScrollView(
          key: const PageStorageKey('rss-scroll'),
          physics: inkMode
              ? const ClampingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                )
              : const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
          slivers: [
            SliverToBoxAdapter(
              child: FloatingPageTitle(
                title: _selecting ? selectingTitle : l10n.subscriptionsTitle,
                subtitle: _sources.isEmpty
                    ? null
                    : l10n.subscriptionCountRefresh(_sources.length),
              ),
            ),
            if (_storedFeedsFailed)
              SliverToBoxAdapter(
                child: ListTile(
                  leading: const Icon(Icons.error_outline_rounded),
                  title: Text(l10n.rssStoredFeedsFailed),
                  trailing: TextButton(
                    onPressed: _readingStoredFeeds
                        ? null
                        : () => unawaited(_storedFeedLoad = _loadStoredFeeds()),
                    child: Text(l10n.retryOperation),
                  ),
                ),
              ),
            if (_sources.isEmpty && !isSearching && !_storedFeedsFailed)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _EmptySources(hasQuery: false, onAdd: _showAddSource),
              )
            else if (!_storedFeedsFailed || _sources.isNotEmpty) ...[
              if (!isSearching && !_selecting)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      children: [
                        _AllUpdatesRow(
                          articleCount: _articles.length,
                          inkMode: inkMode,
                          titleHeroTag: 'rss-all-updates',
                          onTap: () =>
                              _openFeedPage(titleHeroTag: 'rss-all-updates'),
                        ),
                        const SizedBox(height: 2),
                        Divider(
                          height: 1,
                          thickness: 0.6,
                          indent: 12,
                          endIndent: 12,
                          color: colors.outlineVariant.withValues(
                            alpha: inkMode ? 0.75 : 0.45,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              SliverToBoxAdapter(
                child: SectionLabel(
                  l10n.sourcesSection,
                  action: Text(
                    '${sources.length}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  0,
                  16,
                  isSearching ? 8 : 118,
                ),
                sliver: sources.isEmpty
                    ? SliverToBoxAdapter(
                        child: _EmptySources(
                          hasQuery: isSearching,
                          onAdd: _showAddSource,
                        ),
                      )
                    : SliverList.separated(
                        itemCount: sources.length,
                        separatorBuilder: (context, index) {
                          final adjacentSelected =
                              _selectedSourceIds.contains(sources[index].id) ||
                              _selectedSourceIds.contains(
                                sources[index + 1].id,
                              );
                          if (adjacentSelected) return const SizedBox(height: 2);
                          return Divider(
                            height: 1,
                            thickness: 0.6,
                            indent: 76,
                            endIndent: 12,
                            color: colors.outlineVariant.withValues(
                              alpha: inkMode ? 0.75 : 0.45,
                            ),
                          );
                        },
                        itemBuilder: (context, index) {
                          final source = sources[index];
                          final isLoading = _loadingSourceId == source.id;
                          final heroTag = 'rss-source-title:${source.id}';
                          return MoyueAnimatedListItem(
                            key: ValueKey('rss-source-row-${source.id}'),
                            itemId: 'src:${source.id}',
                            tracker: _sourceReorderTracker,
                            child: ValueListenableBuilder<FeedRefreshProgress?>(
                              valueListenable: isLoading
                                  ? _loadingProgress
                                  : _idleProgress,
                              builder: (context, progress, _) =>
                                  _FeedSourceTile(
                                    source: source,
                                    articleCount:
                                        countsBySource[source.id] ?? 0,
                                    refreshFailed: _failedSources.containsKey(
                                      source.id,
                                    ),
                                    iconBytes: _sourceIcons[source.id],
                                    loading: isLoading,
                                    refreshProgress: isLoading
                                        ? progress
                                        : null,
                                    selected: _selectedSourceIds.contains(
                                      source.id,
                                    ),
                                    selecting: _selecting,
                                    titleHeroTag: _selecting ? null : heroTag,
                                    onLongPress: () =>
                                        _toggleSourceSelection(source),
                                    onTap: () => _selecting
                                        ? _toggleSourceSelection(source)
                                        : _openFeedPage(
                                            source: source,
                                            titleHeroTag: heroTag,
                                          ),
                                  ),
                            ),
                          );
                        },
                      ),
              ),
              if (isSearching) ...[
                SliverToBoxAdapter(
                  child: SectionLabel(
                    l10n.searchResults,
                    action: Text(
                      '${articles.length}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
                if (articles.isEmpty)
                  SliverToBoxAdapter(child: _EmptyArticles(hasQuery: true))
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 118),
                    sliver: SliverList.separated(
                      itemCount: articles.length,
                      separatorBuilder: (context, _) => Divider(
                        height: 1,
                        thickness: 0.6,
                        indent: 6,
                        endIndent: 6,
                        color: colors.outlineVariant.withValues(
                          alpha: inkMode ? 0.75 : 0.5,
                        ),
                      ),
                      itemBuilder: (context, index) {
                        final article = articles[index];
                        final heroTag = 'rss-title:${article.id}';
                        return MoyueAnimatedListItem(
                          key: ValueKey('rss-article-row-${article.id}'),
                          itemId: 'art:${article.id}',
                          tracker: _articleReorderTracker,
                          child: RssArticleRow(
                            article: article,
                            showSource: true,
                            sourceIconBytes: _sourceIcons[article.sourceId],
                            titleHeroTag: heroTag,
                            onTap: () => _openArticleFrom(
                              context,
                              article,
                              heroTag: heroTag,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Future<void> showAddSource() => _showAddSource();

  Future<void> refreshSource(FeedSource source) => _refreshSource(source);

  Future<void> refreshAll() => _refreshAll();

  Future<void> _refreshSource(
    FeedSource source, {
    bool preserveTitle = false,
  }) {
    if (_refreshCompletion != null || !_canRefresh(source.id)) {
      return Future.value();
    }
    _revision++;
    return _refreshCompletion = _refreshSourceImpl(
      source,
      preserveTitle: preserveTitle,
    ).whenComplete(() {
      _refreshCompletion = null;
    });
  }

  Future<void> _refreshSourceImpl(
    FeedSource source, {
    bool preserveTitle = false,
  }) async {
    _completionHoldTimer?.cancel();
    _completionHoldTimer = null;
    var holdCompletion = false;
    _loadingProgress.value = const FeedRefreshProgress(
      phase: FeedRefreshPhase.connecting,
    );
    _setDirectoryState(() => _loadingSourceId = source.id);
    try {
      final result = await _rssService.load(
        source,
        onProgress: (progress) {
          if (!mounted ||
              !_canRefresh(source.id) ||
              _loadingSourceId != source.id) {
            return;
          }
          _loadingProgress.value = progress;
        },
      );
      if (!mounted || !_canRefresh(source.id)) return;
      if (result.failure case final failure?) {
        _setDirectoryState(() => _failedSources[source.id] = failure);
        final message = _localizedFailureMessage(context, failure);
        showMoyueSnackBar(
          context,
          context.l10n.refreshSourceFailed(source.title, message),
        );
        return;
      }
      final resolvedTitle = preserveTitle ? source.title : result.title;
      final updatedSource = source.copyWith(
        title: resolvedTitle,
        unreadCount: result.articles.length,
        siteUrl: result.siteUrl,
        iconUrl: result.iconUrl,
      );
      final stored = await _storage.saveFeedXml(updatedSource, result.rawBody);
      if (!_canRefresh(source.id)) return;
      final refreshedSource = stored.copyWith(
        title: resolvedTitle,
        unreadCount: result.articles.length,
        siteUrl: result.siteUrl,
        iconUrl: result.iconUrl,
      );
      final normalizedArticles = preserveTitle
          ? [
              for (final item in result.articles)
                FeedArticle(
                  id: item.id,
                  sourceId: item.sourceId,
                  sourceTitle: resolvedTitle,
                  title: item.title,
                  summary: item.summary,
                  link: item.link,
                  publishedAt: item.publishedAt,
                  contentHtml: item.contentHtml,
                  author: item.author,
                ),
            ]
          : result.articles;
      final sourceIndex = _sources.indexWhere((item) => item.id == source.id);
      if (sourceIndex >= 0) {
        _sources[sourceIndex] = refreshedSource;
      }
      _loadingProgress.value = const FeedRefreshProgress(
        phase: FeedRefreshPhase.completed,
        fraction: 1.0,
      );
      _setDirectoryState(() {
        _failedSources.remove(source.id);
        _articles = _sortArticlesByDate([
          ...normalizedArticles,
          ..._articles.where((article) => article.sourceId != source.id),
        ]);
      });
      unawaited(
        _ensureSourceIcon(
          refreshedSource,
          forceRefresh:
              !_sourceIcons.containsKey(source.id) ||
              result.iconUrl != source.iconUrl,
        ),
      );
      if (mounted && _canRefresh(source.id)) {
        final hold = moyueMotionDuration(
          context,
          const Duration(milliseconds: 460),
        );
        if (hold > Duration.zero) {
          holdCompletion = true;
          final completedId = source.id;
          _completionHoldTimer = Timer(hold, () {
            _completionHoldTimer = null;
            if (!mounted || _loadingSourceId != completedId) return;
            _loadingProgress.value = null;
            _setDirectoryState(() => _loadingSourceId = null);
          });
        }
      }
    } on Object catch (error, stack) {
      logMoyueFailure('Refresh RSS subscription', error, stack);
      if (mounted && _canRefresh(source.id)) {
        _setDirectoryState(
          () => _failedSources[source.id] = FeedLoadFailure.network,
        );
        showMoyueSnackBar(
          context,
          context.l10n.refreshSourceFailed(
            source.title,
            context.l10n.operationRetryHint,
          ),
        );
      }
    } finally {
      if (mounted && !holdCompletion) {
        _loadingProgress.value = null;
        _setDirectoryState(() => _loadingSourceId = null);
      }
    }
  }

  Future<void> _refreshAll() async {
    for (final source in List<FeedSource>.of(_sources)) {
      if (!mounted) break;
      await _refreshSource(source);
    }
  }

  Future<void> _openArticleFrom(
    BuildContext navContext,
    FeedArticle article, {
    Object? heroTag,
  }) async {
    final hasEmbeddedContent =
        (article.contentHtml?.trim().isNotEmpty ?? false) ||
        article.summary.trim().isNotEmpty;
    if (article.link == null && !hasEmbeddedContent) {
      showMoyueSnackBar(navContext, navContext.l10n.articleHasNoLink);
      return;
    }
    await Navigator.of(navContext).push(
      rssArticleReaderRoute(
        navContext,
        article,
        extractor: widget.articleExtractor,
        storage: _storage,
        titleHeroTag: heroTag,
      ),
    );
  }

  Future<void> _showAddSource() async {
    if (!mounted) return;
    final result = await showModalBottomSheet<_FeedFormResult>(
      context: context,
      sheetAnimationStyle: moyueSheetAnimationStyle(context),
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _FeedSourceFormSheet(),
    );
    if (result == null || !mounted) return;
    final source = FeedSource(
      id: 'feed-${DateTime.now().microsecondsSinceEpoch}',
      title: result.title,
      url: result.url,
    );
    // Opening the form needs no disk access. Only merging/persisting its
    // result requires the previous subscriptions to have finished loading.
    await _ensureStoredFeedLoad();
    if (!mounted) return;
    try {
      final stored = await _storage.addFeed(source);
      if (!mounted) return;
      _revision++;
      _setDirectoryState(() => _sources.insert(0, stored));
      await _refreshSource(stored, preserveTitle: result.customTitle);
    } on Object catch (error, stack) {
      logMoyueFailure('Save RSS subscription', error, stack);
      if (mounted) {
        showMoyueSnackBar(
          context,
          context.l10n.addSubscriptionFailed(context.l10n.operationRetryHint),
        );
      }
    }
  }

  Future<void> _showEditSource(
    FeedSource source, {
    BuildContext? sheetContext,
  }) async {
    final hostContext = sheetContext ?? context;
    if (!mounted || !hostContext.mounted) return;
    final result = await showModalBottomSheet<_FeedFormResult>(
      context: hostContext,
      sheetAnimationStyle: moyueSheetAnimationStyle(hostContext),
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _FeedSourceFormSheet(initialSource: source),
    );
    if (result == null || !mounted) return;
    await _ensureStoredFeedLoad();
    if (!mounted) return;

    final current = _findSourceById(source.id);
    if (current == null) return;
    final urlChanged = result.url.toString() != current.url.toString();
    final titleChanged = result.title != current.title;
    if (!urlChanged && !titleChanged) return;

    try {
      _revision++;
      if (!urlChanged) {
        final existingXml = await _storage.readFeedXml(current) ?? '';
        if (!mounted) return;
        final updated = current.copyWith(title: result.title);
        final stored = await _storage.saveFeedXml(updated, existingXml);
        if (!mounted) return;
        final synced = stored.copyWith(
          unreadCount: current.unreadCount,
          siteUrl: current.siteUrl,
          iconUrl: current.iconUrl,
        );
        final index = _sources.indexWhere((item) => item.id == current.id);
        if (index < 0) return;
        _setDirectoryState(() {
          _sources[index] = synced;
          _articles = [
            for (final article in _articles)
              if (article.sourceId == current.id)
                FeedArticle(
                  id: article.id,
                  sourceId: article.sourceId,
                  sourceTitle: synced.title,
                  title: article.title,
                  summary: article.summary,
                  link: article.link,
                  publishedAt: article.publishedAt,
                  contentHtml: article.contentHtml,
                  author: article.author,
                )
              else
                article,
          ];
        });
        return;
      }

      // URL changed: wait for any in-flight refresh, clear old cached feed &
      // site icon under the same source ID, persist the new URL, then refresh.
      await _refreshCompletion;
      if (!mounted || _findSourceById(current.id) == null) return;
      final resetSource = FeedSource(
        id: current.id,
        title: result.title,
        url: result.url,
      );
      final stored = await _storage.saveFeedXml(resetSource, '');
      if (!mounted) return;
      final index = _sources.indexWhere((item) => item.id == current.id);
      if (index < 0) return;
      _iconService.evict(current.id);
      _setDirectoryState(() {
        _sources[index] = stored;
        _failedSources.remove(current.id);
        _sourceIcons.remove(current.id);
        _articles = _articles
            .where((article) => article.sourceId != current.id)
            .toList(growable: false);
      });
      await _refreshSource(stored, preserveTitle: result.customTitle);
    } on Object catch (error, stack) {
      logMoyueFailure('Update RSS subscription', error, stack);
      if (mounted) {
        showMoyueSnackBar(context, context.l10n.storageOperationFailed);
      }
    }
  }

  Future<void> _loadStoredFeeds() async {
    if (_readingStoredFeeds) return;
    _readingStoredFeeds = true;
    final revision = _revision;
    try {
      final sources = await _storage.loadFeedSources();
      if (!mounted || revision != _revision) return;
      final hydratedSources = <FeedSource>[];
      final articles = <FeedArticle>[];
      for (final source in sources) {
        try {
          final xml = await _storage.readFeedXml(source);
          if (!mounted || revision != _revision) return;
          if (xml == null || xml.isEmpty) {
            hydratedSources.add(source);
            continue;
          }
          final parsed = await _rssService.parseAsync(source, xml);
          if (!mounted || revision != _revision) return;
          hydratedSources.add(
            source.copyWith(siteUrl: parsed.siteUrl, iconUrl: parsed.iconUrl),
          );
          articles.addAll(parsed.articles);
        } on Object catch (error, stack) {
          logMoyueFailure('Read cached feed', error, stack);
          if (!mounted || revision != _revision) return;
          hydratedSources.add(source);
        }
      }
      if (mounted && revision == _revision) {
        _setDirectoryState(() {
          _storedFeedsFailed = false;
          _sources
            ..clear()
            ..addAll(hydratedSources);
          for (final source in hydratedSources) {
            final cached = _iconService.peekCached(source.id);
            if (cached != null) _sourceIcons[source.id] = cached;
          }
          _articles = _sortArticlesByDate(articles);
        });
        unawaited(_prefetchIcons(hydratedSources));
      }
    } on Object catch (error, stack) {
      logMoyueFailure('Load subscriptions', error, stack);
      if (mounted && revision == _revision) {
        _setDirectoryState(() => _storedFeedsFailed = true);
      }
    } finally {
      _readingStoredFeeds = false;
    }
  }

  void _toggleSourceSelection(FeedSource source) {
    setState(() {
      if (!_selectedSourceIds.add(source.id)) {
        _selectedSourceIds.remove(source.id);
      }
    });
  }

  Future<bool> _deleteSingleSource(
    FeedSource source, {
    BuildContext? dialogContext,
  }) => _deleteSources([source], dialogContext: dialogContext);

  Future<void> _deleteSelectedSources() async {
    if (_selectedSourceIds.isEmpty) return;
    final selected = _sources
        .where((source) => _selectedSourceIds.contains(source.id))
        .toList(growable: false);
    await _deleteSources(selected);
  }

  Future<bool> _deleteSources(
    List<FeedSource> targets, {
    BuildContext? dialogContext,
  }) async {
    final hostContext = dialogContext ?? context;
    if (_deleting || !mounted || !hostContext.mounted || targets.isEmpty) {
      return false;
    }
    _deleting = true;
    var deletedAny = false;
    try {
      final confirmed = await showDialog<bool>(
        context: hostContext,
        builder: (context) => AlertDialog(
          title: Text(
            context.l10n.deleteSubscriptionsQuestion(targets.length),
          ),
          content: Text(context.l10n.deleteSubscriptionsWarning),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.delete),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return false;
      _revision++;
      final ids = targets.map((source) => source.id).toSet();
      _pendingDeletes.addAll(ids);
      // Let any already-started write finish before removing its files. Network
      // responses for these IDs are ignored and cannot recreate deleted data.
      await _refreshCompletion;
      if (!mounted) return false;
      for (final source in targets) {
        await _storage.deleteFeed(source);
        _sources.removeWhere((item) => item.id == source.id);
        _failedSources.remove(source.id);
        _sourceIcons.remove(source.id);
        _iconService.evict(source.id);
        _articles.removeWhere((item) => item.sourceId == source.id);
        _selectedSourceIds.remove(source.id);
        deletedAny = true;
        if (!mounted) return deletedAny;
      }
      return deletedAny;
    } on Object {
      if (mounted) {
        showMoyueSnackBar(context, context.l10n.storageOperationFailed);
      }
      return false;
    } finally {
      _pendingDeletes.clear();
      _deleting = false;
      if (mounted) {
        setState(() {});
        _notifyDirectoryChanged();
      }
    }
  }
}

class _FeedFormResult {
  const _FeedFormResult({
    required this.url,
    required this.title,
    required this.customTitle,
  });

  final Uri url;
  final String title;
  final bool customTitle;
}

class _FeedSourceFormSheet extends StatefulWidget {
  const _FeedSourceFormSheet({this.initialSource});

  final FeedSource? initialSource;

  @override
  State<_FeedSourceFormSheet> createState() => _FeedSourceFormSheetState();
}

class _FeedSourceFormSheetState extends State<_FeedSourceFormSheet> {
  late final TextEditingController _title = TextEditingController(
    text: widget.initialSource?.title ?? '',
  );
  late final TextEditingController _url = TextEditingController(
    text: widget.initialSource?.url.toString() ?? '',
  );
  String? _error;

  bool get _isEditing => widget.initialSource != null;

  @override
  void dispose() {
    _title.dispose();
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          4,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _isEditing ? l10n.editRssSubscription : l10n.addRssSubscription,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 18),
            TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.next,
              autofocus: true,
              autocorrect: false,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: InputDecoration(
                labelText: l10n.subscriptionAddress,
                hintText: 'https://example.com/feed.xml',
                errorText: _error,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _title,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(labelText: l10n.optionalName),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _submit,
              child: Text(_isEditing ? l10n.save : l10n.addSubscription),
            ),
          ],
        ),
      ),
    );
  }

  void _submit() {
    final uri = Uri.tryParse(_url.text.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      setState(() => _error = context.l10n.invalidHttpsAddress);
      return;
    }
    final rawTitle = _title.text.trim();
    final initial = widget.initialSource;
    final hasCustomTitle =
        rawTitle.isNotEmpty &&
        (initial == null || rawTitle != initial.title);
    Navigator.pop(
      context,
      _FeedFormResult(
        url: uri,
        title: rawTitle.isEmpty ? uri.host : rawTitle,
        customTitle: hasCustomTitle,
      ),
    );
  }
}

class _AllUpdatesRow extends StatelessWidget {
  const _AllUpdatesRow({
    required this.articleCount,
    required this.inkMode,
    required this.titleHeroTag,
    required this.onTap,
  });

  final int articleCount;
  final bool inkMode;
  final Object titleHeroTag;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(inkMode ? 4 : 12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('rss-all-updates-row'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(inkMode ? 4 : 12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              SizedBox.square(
                dimension: 52,
                child: Center(
                  child: Container(
                    width: 38,
                    height: 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: inkMode
                          ? Colors.transparent
                          : colors.surfaceContainerHighest.withValues(
                              alpha: 0.72,
                            ),
                      borderRadius: BorderRadius.circular(inkMode ? 4 : 10),
                      border: inkMode
                          ? Border.all(color: colors.onSurface, width: 1)
                          : null,
                    ),
                    child: Icon(
                      Icons.article_outlined,
                      size: 20,
                      color: colors.onSurface,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MoyueTitleHero(
                      tag: titleHeroTag,
                      title: l10n.allUpdates,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      child: Text(
                        l10n.allUpdates,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      l10n.allUpdatesSubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (articleCount > 0) ...[
                Text(
                  '$articleCount',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 4),
              ],
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeedSourceTile extends StatelessWidget {
  const _FeedSourceTile({
    required this.source,
    required this.articleCount,
    required this.refreshFailed,
    required this.loading,
    required this.onTap,
    required this.onLongPress,
    required this.selected,
    this.iconBytes,
    this.refreshProgress,
    this.selecting = false,
    this.titleHeroTag,
  });

  final FeedSource source;
  final int articleCount;
  final bool refreshFailed;
  final Uint8List? iconBytes;
  final bool loading;
  final FeedRefreshProgress? refreshProgress;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final bool selected;
  final bool selecting;
  final Object? titleHeroTag;

  String _subtitleText(BuildContext context) {
    if (loading) return formatRssRefreshStatus(context, refreshProgress);
    return source.url.host.isEmpty ? source.url.toString() : source.url.host;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode =
        (DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false) ||
        (theme.extension<MoyueInkTheme>()?.enabled ?? false);
    final monogram = source.title.trim().isEmpty
        ? 'R'
        : source.title.trim().characters.first.toUpperCase();
    final showMark = selecting || selected;
    final subtitle = _subtitleText(context);
    final monogramWidget = Text(
      monogram,
      style: theme.textTheme.labelLarge?.copyWith(color: colors.onSurface),
    );
    final avatarChild = iconBytes == null
        ? monogramWidget
        : RssSiteIconAvatar(
            key: ValueKey('rss-site-icon-${source.id}'),
            bytes: iconBytes!,
            borderRadius: inkMode ? 3 : (loading ? 11 : 9),
            inkMode: inkMode,
            fallback: monogramWidget,
          );

    return PaperSelectableRow(
      selected: selected,
      onTap: onTap,
      onLongPress: onLongPress,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          PlayDownloadProgressIcon(
            active: loading,
            progress: loading ? refreshProgress?.fraction : null,
            child: avatarChild,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MoyueTitleHero(
                  tag: titleHeroTag,
                  title: source.title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                  child: Text(
                    source.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  key: loading
                      ? const ValueKey('rss-refresh-status')
                      : const ValueKey('rss-host-subtitle'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: loading ? colors.onSurface : colors.onSurfaceVariant,
                    fontFeatures: loading
                        ? const [FontFeature.tabularFigures()]
                        : null,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (showMark)
            PaperSelectionMark(selected: selected)
          else ...[
            if (refreshFailed && !loading) ...[
              Text(
                context.l10n.rssRefreshFailedShort,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.error,
                ),
              ),
              const SizedBox(width: 4),
            ] else if (articleCount > 0) ...[
              Text(
                '$articleCount',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 4),
            ],
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: colors.onSurfaceVariant,
            ),
          ],
        ],
      ),
    );
  }
}

class _EmptySources extends StatelessWidget {
  const _EmptySources({required this.hasQuery, required this.onAdd});
  final bool hasQuery;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    if (hasQuery) {
      final separator = Localizations.localeOf(context).languageCode == 'zh'
          ? '，'
          : ', ';
      return Padding(
        padding: const EdgeInsets.fromLTRB(6, 12, 6, 18),
        child: Text(
          '${l10n.noMatchingSubscriptions}$separator${l10n.subscriptionsTryAnotherKeyword}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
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
          Text(l10n.noSubscriptions, style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Text(
              l10n.emptySourcesNote,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 22),
          OutlinedButton.icon(
            onPressed: onAdd,
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              side: BorderSide(color: colors.outlineVariant),
            ),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(l10n.addRssSubscription),
          ),
        ],
      ),
    );
  }
}

class _EmptyArticles extends StatelessWidget {
  const _EmptyArticles({required this.hasQuery});
  final bool hasQuery;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 14, 22, 120),
      child: Text(
        hasQuery
            ? context.l10n.noMatchingArticles
            : context.l10n.pullToRefreshSources,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
