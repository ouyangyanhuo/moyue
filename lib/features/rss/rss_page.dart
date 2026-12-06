import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/widgets/moyue_animated_list_item.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/features/rss/rss_article_reader_page.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/services/feed_icon_service.dart';
import 'package:moyue_application/services/rss_article_extractor.dart';
import 'package:moyue_application/services/rss_service.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/widgets/floating_page_shell.dart';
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
  final List<FeedSource> _sources = [];
  final Map<String, Uint8List> _sourceIcons = {};
  List<FeedArticle> _articles = [];
  String _query = '';
  String? _loadingSourceId;
  final ValueNotifier<FeedRefreshProgress?> _loadingProgress =
      ValueNotifier<FeedRefreshProgress?>(null);
  Timer? _completionHoldTimer;
  final Set<String> _selectedSourceIds = {};
  final Set<String> _failedSourceIds = {};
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
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (TickerMode.valuesOf(context).enabled) {
      unawaited(_ensureStoredFeedLoad());
    }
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
    setState(() => _sourceIcons[source.id] = bytes);
  }

  @override
  void dispose() {
    _completionHoldTimer?.cancel();
    _loadingProgress.dispose();
    if (widget.rssService == null) _rssService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = context.l10n;
    final query = _query.trim().toLowerCase();
    final sources = _sources
        .where((source) {
          return query.isEmpty ||
              source.title.toLowerCase().contains(query) ||
              source.url.toString().toLowerCase().contains(query);
        })
        .toList(growable: false);
    final articles = _articles
        .where((article) {
          return query.isEmpty ||
              article.title.toLowerCase().contains(query) ||
              article.summary.toLowerCase().contains(query) ||
              article.sourceTitle.toLowerCase().contains(query);
        })
        .toList(growable: false);

    _sourceReorderTracker.syncOrder([
      for (final source in sources) 'src:${source.id}',
    ]);
    _articleReorderTracker.syncOrder([
      for (final article in articles) 'art:${article.id}',
    ]);

    final selectingTitle = l10n.selectedItems(_selectedSourceIds.length);
    final selectingSubtitle = l10n.tapToContinueSelection;

    // 标题随列表滚动正常收起；玻璃按钮固定在视口之外的浮层里
    // （与阅读页浮动头部一致），获得完全相同的 premium 按压效果。
    return FloatingPageShell(
      searchHint: l10n.searchSubscriptions,
      onSearch: (value) => setState(() => _query = value),
      showSearch: !_selecting,
      trailing: _selecting
          ? Builder(
              builder: (context) => MoyueGlassIconButton(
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
            )
          : null,
      child: RefreshIndicator(
        onRefresh: _refreshAll,
        child: CustomScrollView(
          key: const PageStorageKey('rss-scroll'),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: FloatingPageTitle(
                title: _selecting ? selectingTitle : l10n.subscriptionsTitle,
                subtitle: _selecting
                    ? selectingSubtitle
                    : _sources.isEmpty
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
            if (_sources.isEmpty && query.isEmpty && !_storedFeedsFailed)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _EmptySources(hasQuery: false, onAdd: _showAddSource),
              )
            else if (!_storedFeedsFailed || _sources.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: SectionLabel(
                  l10n.sourcesSection,
                  action: Text(
                    l10n.tapToRefresh,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: sources.isEmpty
                    ? SliverToBoxAdapter(
                        child: _EmptySources(
                          hasQuery: query.isNotEmpty,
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
                            indent: 8,
                            endIndent: 8,
                            color: Theme.of(context).colorScheme.outlineVariant
                                .withValues(alpha: 0.45),
                          );
                        },
                        itemBuilder: (context, index) {
                          final source = sources[index];
                          final isLoading = _loadingSourceId == source.id;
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
                                    refreshFailed: _failedSourceIds.contains(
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
                                    onLongPress: () =>
                                        _toggleSourceSelection(source),
                                    onTap: () => _selecting
                                        ? _toggleSourceSelection(source)
                                        : _refreshSource(source),
                                  ),
                            ),
                          );
                        },
                      ),
              ),
              SliverToBoxAdapter(
                child: SectionLabel(
                  query.isEmpty ? l10n.latestArticles : l10n.searchResults,
                  action: Text(
                    '${articles.length}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              if (articles.isEmpty)
                SliverToBoxAdapter(
                  child: _EmptyArticles(hasQuery: query.isNotEmpty),
                )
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
                      color: Theme.of(context).colorScheme.outlineVariant
                          .withValues(alpha: 0.55),
                    ),
                    itemBuilder: (context, index) {
                      final article = articles[index];
                      final heroTag = 'rss-title:${article.id}';
                      return MoyueAnimatedListItem(
                        key: ValueKey('rss-article-row-${article.id}'),
                        itemId: 'art:${article.id}',
                        tracker: _articleReorderTracker,
                        child: _ArticleCard(
                          article: article,
                          titleHeroTag: heroTag,
                          onTap: () => _openArticle(article, heroTag: heroTag),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> showAddSource() => _showAddSource();

  Future<void> _refreshSource(FeedSource source) {
    if (_refreshCompletion != null || !_canRefresh(source.id)) {
      return Future.value();
    }
    _revision++;
    return _refreshCompletion = _refreshSourceImpl(source).whenComplete(() {
      _refreshCompletion = null;
    });
  }

  Future<void> _refreshSourceImpl(FeedSource source) async {
    _completionHoldTimer?.cancel();
    _completionHoldTimer = null;
    var holdCompletion = false;
    _loadingProgress.value = const FeedRefreshProgress(
      phase: FeedRefreshPhase.connecting,
    );
    setState(() => _loadingSourceId = source.id);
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
        setState(() => _failedSourceIds.add(source.id));
        final l10n = context.l10n;
        final message = switch (failure) {
          FeedLoadFailure.notFound => l10n.rssFeedNotFound,
          FeedLoadFailure.accessDenied => l10n.rssFeedAccessDenied,
          FeedLoadFailure.server => l10n.rssFeedServerError,
          FeedLoadFailure.timeout => l10n.rssFeedTimeout,
          FeedLoadFailure.tooLarge => l10n.rssFeedTooLarge,
          FeedLoadFailure.invalidFeed => l10n.rssFeedInvalid,
          FeedLoadFailure.network => l10n.rssFeedNetworkError,
        };
        showMoyueSnackBar(
          context,
          l10n.refreshSourceFailed(source.title, message),
        );
        return;
      }
      final updatedSource = source.copyWith(
        title: result.title,
        unreadCount: result.articles.length,
        siteUrl: result.siteUrl,
        iconUrl: result.iconUrl,
      );
      final stored = await _storage.saveFeedXml(updatedSource, result.rawBody);
      if (!_canRefresh(source.id)) return;
      final refreshedSource = stored.copyWith(
        title: result.title,
        unreadCount: result.articles.length,
        siteUrl: result.siteUrl,
        iconUrl: result.iconUrl,
      );
      final sourceIndex = _sources.indexWhere((item) => item.id == source.id);
      if (sourceIndex >= 0) {
        _sources[sourceIndex] = refreshedSource;
      }
      _loadingProgress.value = const FeedRefreshProgress(
        phase: FeedRefreshPhase.completed,
        fraction: 1.0,
      );
      setState(() {
        _failedSourceIds.remove(source.id);
        _articles = [
          ...result.articles,
          ..._articles.where((article) => article.sourceId != source.id),
        ];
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
            setState(() => _loadingSourceId = null);
          });
        }
      }
    } on Object catch (error, stack) {
      logMoyueFailure('Refresh RSS subscription', error, stack);
      if (mounted && _canRefresh(source.id)) {
        setState(() => _failedSourceIds.add(source.id));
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
        setState(() => _loadingSourceId = null);
      }
    }
  }

  Future<void> _refreshAll() async {
    for (final source in List<FeedSource>.of(_sources)) {
      if (!mounted) break;
      await _refreshSource(source);
    }
  }

  Future<void> _openArticle(FeedArticle article, {Object? heroTag}) async {
    final hasEmbeddedContent =
        (article.contentHtml?.trim().isNotEmpty ?? false) ||
        article.summary.trim().isNotEmpty;
    if (article.link == null && !hasEmbeddedContent) {
      showMoyueSnackBar(context, context.l10n.articleHasNoLink);
      return;
    }
    await Navigator.of(context).push(
      rssArticleReaderRoute(
        context,
        article,
        extractor: widget.articleExtractor,
        storage: _storage,
        titleHeroTag: heroTag,
      ),
    );
  }

  Future<void> _showAddSource() async {
    if (!mounted) return;
    final source = await showModalBottomSheet<FeedSource>(
      context: context,
      sheetAnimationStyle: moyueSheetAnimationStyle(context),
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _AddFeedSheet(),
    );
    if (source == null || !mounted) return;
    // Opening the form needs no disk access. Only merging/persisting its
    // result requires the previous subscriptions to have finished loading.
    await _ensureStoredFeedLoad();
    if (!mounted) return;
    try {
      final stored = await _storage.addFeed(source);
      if (!mounted) return;
      _revision++;
      setState(() => _sources.insert(0, stored));
      await _refreshSource(stored);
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
        setState(() {
          _storedFeedsFailed = false;
          _sources
            ..clear()
            ..addAll(hydratedSources);
          for (final source in hydratedSources) {
            final cached = _iconService.peekCached(source.id);
            if (cached != null) _sourceIcons[source.id] = cached;
          }
          _articles = articles;
        });
        unawaited(_prefetchIcons(hydratedSources));
      }
    } on Object catch (error, stack) {
      logMoyueFailure('Load subscriptions', error, stack);
      if (mounted && revision == _revision) {
        setState(() => _storedFeedsFailed = true);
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

  Future<void> _deleteSelectedSources() async {
    if (_deleting || !mounted || _selectedSourceIds.isEmpty) return;
    _deleting = true;
    try {
      final selected = _sources
          .where((source) => _selectedSourceIds.contains(source.id))
          .toList(growable: false);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            context.l10n.deleteSubscriptionsQuestion(selected.length),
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
      if (confirmed != true || !mounted) return;
      _revision++;
      final ids = selected.map((source) => source.id).toSet();
      _pendingDeletes.addAll(ids);
      // Let any already-started write finish before removing its files. Network
      // responses for these IDs are ignored and cannot recreate deleted data.
      await _refreshCompletion;
      if (!mounted) return;
      for (final source in selected) {
        await _storage.deleteFeed(source);
        _sources.removeWhere((item) => item.id == source.id);
        _failedSourceIds.remove(source.id);
        _sourceIcons.remove(source.id);
        _iconService.evict(source.id);
        _articles.removeWhere((item) => item.sourceId == source.id);
        _selectedSourceIds.remove(source.id);
        if (!mounted) return;
      }
    } on Object {
      if (mounted) {
        showMoyueSnackBar(context, context.l10n.storageOperationFailed);
      }
    } finally {
      _pendingDeletes.clear();
      _deleting = false;
      if (mounted) setState(() {});
    }
  }
}

class _AddFeedSheet extends StatefulWidget {
  const _AddFeedSheet();

  @override
  State<_AddFeedSheet> createState() => _AddFeedSheetState();
}

class _AddFeedSheetState extends State<_AddFeedSheet> {
  final _title = TextEditingController();
  final _url = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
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
            context.l10n.addRssSubscription,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            autofocus: true,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: context.l10n.subscriptionAddress,
              hintText: 'https://example.com/feed.xml',
              errorText: _error,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _title,
            decoration: InputDecoration(labelText: context.l10n.optionalName),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _submit,
            child: Text(context.l10n.addSubscription),
          ),
        ],
      ),
    ),
  );

  void _submit() {
    final uri = Uri.tryParse(_url.text.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      setState(() => _error = context.l10n.invalidHttpsAddress);
      return;
    }
    Navigator.pop(
      context,
      FeedSource(
        id: 'feed-${DateTime.now().microsecondsSinceEpoch}',
        title: _title.text.trim().isEmpty ? uri.host : _title.text.trim(),
        url: uri,
      ),
    );
  }
}

class _FeedSourceTile extends StatelessWidget {
  const _FeedSourceTile({
    required this.source,
    required this.refreshFailed,
    required this.loading,
    required this.onTap,
    required this.onLongPress,
    required this.selected,
    this.iconBytes,
    this.refreshProgress,
    this.selecting = false,
  });
  final FeedSource source;
  final bool refreshFailed;
  final Uint8List? iconBytes;
  final bool loading;
  final FeedRefreshProgress? refreshProgress;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final bool selected;
  final bool selecting;

  String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '$bytes B';
  }

  String _subtitleText(BuildContext context) {
    if (!loading) {
      if (refreshFailed) return context.l10n.rssRefreshRetry;
      return source.url.host.isEmpty ? source.url.toString() : source.url.host;
    }
    final l10n = context.l10n;
    final progress = refreshProgress;
    if (progress == null) return l10n.rssStatusConnecting;
    return switch (progress.phase) {
      FeedRefreshPhase.connecting => l10n.rssStatusConnecting,
      FeedRefreshPhase.downloading => () {
        if (progress.fraction == null) return l10n.rssStatusUpdating;
        final percent = (progress.fraction! * 100).round().clamp(1, 99);
        if (progress.totalBytes != null && progress.totalBytes! > 0) {
          return l10n.rssStatusDownloadingTotal(
            percent,
            _formatBytes(progress.totalBytes!),
          );
        }
        if (progress.receivedBytes > 0) {
          return l10n.rssStatusDownloadingReceived(
            percent,
            _formatBytes(progress.receivedBytes),
          );
        }
        return l10n.rssStatusDownloading(percent);
      }(),
      FeedRefreshPhase.parsing => l10n.rssStatusParsing,
      FeedRefreshPhase.completed => l10n.rssStatusUpdated,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false;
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
        : _SiteIconAvatar(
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
                Text(
                  source.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 3),
                AnimatedSwitcher(
                  duration: inkMode
                      ? Duration.zero
                      : moyueMotionDuration(
                          context,
                          const Duration(milliseconds: 180),
                        ),
                  layoutBuilder: (currentChild, previousChildren) => Stack(
                    alignment: Alignment.centerLeft,
                    children: [...previousChildren, ?currentChild],
                  ),
                  child: loading
                      ? Container(
                          key: const ValueKey('rss-progress-pill'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: inkMode
                                ? Colors.transparent
                                : colors.surfaceContainerHighest.withValues(
                                    alpha: 0.78,
                                  ),
                            borderRadius: BorderRadius.circular(
                              inkMode ? 4 : 999,
                            ),
                            border: inkMode
                                ? Border.all(color: colors.outline, width: 0.8)
                                : null,
                          ),
                          child: Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              color: colors.onSurface,
                            ),
                          ),
                        )
                      : Text(
                          subtitle,
                          key: const ValueKey('rss-host-subtitle'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                ),
              ],
            ),
          ),
          if (showMark) ...[
            const SizedBox(width: 12),
            PaperSelectionMark(selected: selected),
          ],
        ],
      ),
    );
  }
}

class _SiteIconAvatar extends StatelessWidget {
  const _SiteIconAvatar({
    required this.bytes,
    required this.borderRadius,
    required this.inkMode,
    required this.fallback,
    super.key,
  });

  static const _inkGrayscale = ColorFilter.matrix(<double>[
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0, 0, 0, 1, 0,
  ]);

  final Uint8List bytes;
  final double borderRadius;
  final bool inkMode;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final image = Image.memory(
      bytes,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      errorBuilder: (context, error, stackTrace) => Center(child: fallback),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: inkMode
          ? ColorFiltered(colorFilter: _inkGrayscale, child: image)
          : image,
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

class _ArticleCard extends StatelessWidget {
  const _ArticleCard({
    required this.article,
    required this.onTap,
    this.titleHeroTag,
  });
  final FeedArticle article;
  final VoidCallback onTap;
  final Object? titleHeroTag;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      article.sourceTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    _relativeTime(context, article.publishedAt),
                    maxLines: 1,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      letterSpacing: 0.2,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              MoyueTitleHero(
                tag: titleHeroTag,
                title: article.title.trim().isEmpty
                    ? context.l10n.untitledArticle
                    : article.title,
                style: theme.textTheme.titleMedium?.copyWith(height: 1.38),
                child: Text(
                  article.title.trim().isEmpty
                      ? context.l10n.untitledArticle
                      : article.title,
                  style: theme.textTheme.titleMedium?.copyWith(height: 1.38),
                ),
              ),
              if (article.summary.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  article.summary,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.55,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String _relativeTime(BuildContext context, DateTime? time) {
    if (time == null) {
      return context.l10n.unknownTime;
    }
    final difference = DateTime.now().difference(time);
    if (difference.inMinutes < 60) {
      return context.l10n.minutesAgo(difference.inMinutes.clamp(1, 59).toInt());
    }
    if (difference.inHours < 24) {
      return context.l10n.hoursAgo(difference.inHours);
    }
    return context.l10n.daysAgo(difference.inDays);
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
