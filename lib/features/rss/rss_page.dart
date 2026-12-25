import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/display/moyue_responsive.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/widgets/empty_collection.dart';
import 'package:moyue_application/widgets/moyue_alert_dialog.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/features/rss/rss_article_reader_page.dart';
import 'package:moyue_application/features/rss/rss_feed_articles_page.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/services/feed_icon_service.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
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
    this.storage,
    this.iconService,
    this.autoRefresh = true,
    this.clock,
    super.key,
  });

  /// 智能自动刷新阈值（10 倍长周期，减少无谓请求与电量消耗）：
  /// - 全局冷却：2.5 小时内不重复触发自动刷新；
  /// - 单源新鲜度：距上次成功刷新满 5 小时（或从未成功拉取）才自动刷新；
  /// - 失败退避：单源刷新失败后 5 小时内不再自动重试（手动下拉仍可立即重试）。
  static const Duration autoRefreshCooldown = Duration(minutes: 150);
  static const Duration sourceStaleThreshold = Duration(minutes: 300);
  static const Duration failureBackoffDuration = Duration(minutes: 300);
  static const Duration _autoRefreshSettleDelay = Duration(milliseconds: 350);

  final List<FeedSource> initialSources;
  final RssService? rssService;
  final MoyueStorageService? storage;
  final FeedIconService? iconService;
  final bool autoRefresh;
  final DateTime Function()? clock;

  @override
  State<RssPage> createState() => RssPageState();
}

class RssPageState extends State<RssPage>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  static final ValueNotifier<FeedRefreshProgress?> _idleProgress =
      ValueNotifier<FeedRefreshProgress?>(null);

  late final RssService _rssService;
  late final FeedIconService _iconService;
  late final RssFeedDirectoryBridge _directoryBridge;
  final List<FeedSource> _sources = [];
  final Map<String, Uint8List> _sourceIcons = {};
  List<FeedArticle> _articles = [];
  String _query = '';
  String? _selectedArticleId;
  String? _loadingSourceId;
  final ValueNotifier<FeedRefreshProgress?> _loadingProgress =
      ValueNotifier<FeedRefreshProgress?>(null);
  final ValueNotifier<int> _directoryVersion = ValueNotifier<int>(0);
  Timer? _completionHoldTimer;
  final Set<String> _selectedSourceIds = {};
  final Map<String, FeedLoadFailure> _failedSources = {};
  final Map<String, DateTime> _failedAt = {};
  bool _storedFeedsFailed = false;
  bool _readingStoredFeeds = false;
  final Set<String> _pendingDeletes = {};
  Future<void>? _refreshCompletion;
  bool _deleting = false;
  bool _modalOpen = false;
  bool _wasTabActive = false;
  bool _isTabActive = false;
  bool _autoRefreshing = false;
  DateTime? _lastAutoRefreshAt;
  Timer? _autoRefreshTimer;
  int _revision = 0;
  Future<void>? _storedFeedLoad;
  final MoyueListReorderTracker _sourceReorderTracker =
      MoyueListReorderTracker();
  final MoyueListReorderTracker _articleReorderTracker =
      MoyueListReorderTracker();
  MoyueStorageService get _storage =>
      widget.storage ?? MoyueStorageService.instance;
  DateTime _now() => widget.clock?.call() ?? DateTime.now();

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
    WidgetsBinding.instance.addObserver(this);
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
      onRefreshAll: _refreshAll,
      onRefreshSource: refreshSource,
      onEditSource: _showEditSource,
      onDeleteSource: _deleteSingleSource,
      onOpenArticle: _openArticleFrom,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = TickerMode.valuesOf(context).enabled;
    final becameActive = active && !_wasTabActive;
    _wasTabActive = active;
    _isTabActive = active;
    if (active) {
      final loadFuture = _ensureStoredFeedLoad();
      if (becameActive) {
        unawaited(
          loadFuture.whenComplete(() {
            if (mounted && _isTabActive) {
              _scheduleAutoRefresh();
            }
          }),
        );
      }
    } else {
      _autoRefreshTimer?.cancel();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted && _isTabActive) {
      _scheduleAutoRefresh();
    }
  }

  void _scheduleAutoRefresh() {
    if (!widget.autoRefresh || !mounted || !_isTabActive) return;
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = Timer(
      RssPage._autoRefreshSettleDelay,
      () => unawaited(_maybeAutoRefresh()),
    );
  }

  bool _canAutoRefreshNow() =>
      mounted &&
      widget.autoRefresh &&
      _isTabActive &&
      !_selecting &&
      _query.trim().isEmpty &&
      !_modalOpen &&
      !_deleting &&
      !_readingStoredFeeds;

  Future<void> _maybeAutoRefresh() async {
    if (_autoRefreshing || _refreshCompletion != null || !_canAutoRefreshNow()) {
      return;
    }
    if (_sources.isEmpty) return;
    final now = _now();
    final lastAuto = _lastAutoRefreshAt;
    if (lastAuto != null &&
        now.difference(lastAuto) < RssPage.autoRefreshCooldown) {
      return;
    }
    final staleSources = <FeedSource>[];
    for (final source in List<FeedSource>.of(_sources)) {
      final failedTime = _failedAt[source.id];
      if (failedTime != null &&
          now.difference(failedTime) < RssPage.failureBackoffDuration) {
        continue;
      }
      final refreshedAt = source.lastRefreshedAt;
      final isStale =
          refreshedAt == null ||
          now.difference(refreshedAt) >= RssPage.sourceStaleThreshold;
      if (isStale) {
        staleSources.add(source);
      }
    }
    if (staleSources.isEmpty) return;

    _autoRefreshing = true;
    _lastAutoRefreshAt = now;
    try {
      for (final source in staleSources) {
        if (!_canAutoRefreshNow()) break;
        final current = _findSourceById(source.id);
        if (current == null) continue;
        await refreshSource(current, silent: true);
      }
    } finally {
      _autoRefreshing = false;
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
    WidgetsBinding.instance.removeObserver(this);
    _autoRefreshTimer?.cancel();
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
    String? initialQuery,
    Object? titleHeroTag,
  }) {
    Navigator.of(context).push(
      moyuePageRoute<void>(
        context: context,
        builder: (_) => RssFeedArticlesPage(
          bridge: _directoryBridge,
          sourceId: source?.id,
          initialTitle: source?.title,
          initialQuery: initialQuery,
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
    final matchedArticles = isSearching
        ? _articles
              .where((article) {
                return article.title.toLowerCase().contains(query) ||
                    article.summary.toLowerCase().contains(query) ||
                    article.sourceTitle.toLowerCase().contains(query) ||
                    (article.author?.toLowerCase().contains(query) ?? false);
              })
              .toList(growable: false)
        : _articles;
    final previewArticles = matchedArticles.take(3).toList(growable: false);
    final countsBySource = _articleCountsBySource();

    _sourceReorderTracker.syncOrder([
      for (final source in sources) 'src:${source.id}',
    ]);
    _articleReorderTracker.syncOrder([
      for (final article in previewArticles) 'art:${article.id}',
    ]);

    final selectingTitle = l10n.selectedItems(_selectedSourceIds.length);
    final singleSelectedSource = _selectedSourceIds.length == 1
        ? _findSourceById(_selectedSourceIds.first)
        : null;
    final layout = MoyueLayoutMetrics.of(context);
    final shellMetrics = MoyueShellDockMetrics.maybeOf(context);
    final bottomClearance = MoyueShellDockMetrics.bottomClearanceOf(context);
    final availableWidth = math.max(
      1.0,
      layout.width - (shellMetrics?.leftInset ?? 0.0),
    );
    final dualPane = layout.supportsDualPane && _sources.isNotEmpty;
    final contentInset = dualPane
        ? 16.0
        : MoyueLayoutMetrics.centeredHorizontalInset(
            viewportWidth: availableWidth,
            maxWidth: layout.singlePaneListMaxWidth,
            minInset: 16.0,
          );
    final extraHorizontal = math.max(0.0, contentInset - 16.0);
    final FeedArticle? selectedDetailArticle = dualPane
        ? (matchedArticles
                  .where((a) => a.id == _selectedArticleId)
                  .firstOrNull ??
              matchedArticles.firstOrNull)
        : null;

    final feedListShell = FloatingPageShell(
      searchHint: l10n.searchSubscriptions,
      onSearch: (value) => setState(() => _query = value),
      showSearch: !_selecting,
      actionsHorizontalInset: dualPane ? 18.0 : math.max(18.0, contentInset),
      trailingActionCount: _selecting
          ? (singleSelectedSource != null ? 2 : 1)
          : 0,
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
                horizontalInset: 22.0 + extraHorizontal,
              ),
            ),
            if (_storedFeedsFailed)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: extraHorizontal),
                  child: ListTile(
                    leading: const Icon(Icons.error_outline_rounded),
                    title: Text(l10n.rssStoredFeedsFailed),
                    trailing: TextButton(
                      onPressed: _readingStoredFeeds
                          ? null
                          : () =>
                                unawaited(_storedFeedLoad = _loadStoredFeeds()),
                      child: Text(l10n.retryOperation),
                    ),
                  ),
                ),
              ),
            if (_sources.isEmpty && !isSearching && !_storedFeedsFailed)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _emptySources(
                  false,
                  horizontalInset: 22.0 + extraHorizontal,
                  bottomInset: bottomClearance,
                ),
              )
            else if (!_storedFeedsFailed || _sources.isNotEmpty) ...[
              // 最近更新 / 搜索匹配文章区块：长按多选订阅源时保持原位占位仅轻微降不透明度，
              // 避免下方订阅源列表突兀上移。
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: extraHorizontal),
                  child: IgnorePointer(
                    ignoring: _selecting,
                  child: AnimatedOpacity(
                    opacity: _selecting && !inkMode ? 0.45 : 1.0,
                    duration: inkMode
                        ? Duration.zero
                        : moyueMotionDuration(
                            context,
                            const Duration(milliseconds: 160),
                          ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SectionLabel(
                          isSearching
                              ? l10n.searchResults
                              : l10n.latestArticles,
                          action: Text(
                            '${matchedArticles.length}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        if (previewArticles.isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(22, 6, 22, 10),
                            child: Text(
                              isSearching
                                  ? l10n.noMatchingArticles
                                  : l10n.pullToRefreshSources,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          )
                        else
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Column(
                              children: [
                                for (
                                  var i = 0;
                                  i < previewArticles.length;
                                  i++
                                ) ...[
                                  if (i > 0)
                                    Divider(
                                      height: 1,
                                      thickness: 0.6,
                                      indent: 6,
                                      endIndent: 6,
                                      color: colors.outlineVariant.withValues(
                                        alpha: inkMode ? 0.75 : 0.5,
                                      ),
                                    ),
                                  MoyueAnimatedListItem(
                                    key: ValueKey(
                                      'rss-article-row-${previewArticles[i].id}',
                                    ),
                                    itemId: 'art:${previewArticles[i].id}',
                                    tracker: _articleReorderTracker,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color:
                                            dualPane &&
                                                selectedDetailArticle?.id ==
                                                    previewArticles[i].id
                                            ? (inkMode
                                                  ? colors.onSurface.withValues(
                                                      alpha: 0.08,
                                                    )
                                                  : colors.primary.withValues(
                                                      alpha: 0.10,
                                                    ))
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(
                                          inkMode ? 4 : 12,
                                        ),
                                      ),
                                      child: RssArticleRow(
                                        article: previewArticles[i],
                                        showSource: true,
                                        sourceIconBytes:
                                            _sourceIcons[previewArticles[i]
                                                .sourceId],
                                        titleHeroTag: dualPane
                                            ? null
                                            : 'rss-title:${previewArticles[i].id}',
                                        onTap: () {
                                          if (dualPane) {
                                            setState(
                                              () => _selectedArticleId =
                                                  previewArticles[i].id,
                                            );
                                          } else {
                                            _openArticleFrom(
                                              context,
                                              previewArticles[i],
                                              heroTag:
                                                  'rss-title:${previewArticles[i].id}',
                                            );
                                          }
                                        },
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        if (!isSearching)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
                            child: Column(
                              children: [
                                if (previewArticles.isNotEmpty)
                                  Divider(
                                    height: 1,
                                    thickness: 0.6,
                                    indent: 6,
                                    endIndent: 6,
                                    color: colors.outlineVariant.withValues(
                                      alpha: inkMode ? 0.75 : 0.45,
                                    ),
                                  ),
                                _ViewMoreRow(
                                  key: const ValueKey('rss-view-more-updates'),
                                  label: l10n.viewMoreUpdates,
                                  count: _articles.length,
                                  inkMode: inkMode,
                                  onTap: () => _openFeedPage(),
                                ),
                              ],
                            ),
                          )
                        else if (matchedArticles.length > 3)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
                            child: Column(
                              children: [
                                Divider(
                                  height: 1,
                                  thickness: 0.6,
                                  indent: 6,
                                  endIndent: 6,
                                  color: colors.outlineVariant.withValues(
                                    alpha: inkMode ? 0.75 : 0.45,
                                  ),
                                ),
                                _ViewMoreRow(
                                  key: const ValueKey(
                                    'rss-view-more-search-results',
                                  ),
                                  label: l10n.viewMoreMatchingArticles(
                                    matchedArticles.length,
                                  ),
                                  inkMode: inkMode,
                                  onTap: () => _openFeedPage(
                                    initialQuery: _query.trim(),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: extraHorizontal),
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
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  contentInset,
                  0,
                  contentInset,
                  bottomClearance,
                ),
                sliver: sources.isEmpty
                    ? SliverToBoxAdapter(
                        child: _emptySources(isSearching),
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
                            height: 2,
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
            ],
          ],
        ),
      ),
    );

    if (!dualPane) return feedListShell;

    final dualOuterInset = layout.hasVerticalHinge
        ? 0.0
        : MoyueLayoutMetrics.centeredHorizontalInset(
            viewportWidth: availableWidth,
            maxWidth: 1180.0,
            minInset: 0.0,
          );
    final effectiveDualWidth = math.max(
      1.0,
      availableWidth - dualOuterInset * 2,
    );
    final masterWidth = (effectiveDualWidth * 0.42).clamp(300.0, 380.0);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: dualOuterInset),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: masterWidth, child: feedListShell),
          if (layout.hasVerticalHinge)
            SizedBox(width: layout.centerSeamGap)
          else
            VerticalDivider(
              width: 1,
              thickness: 0.8,
              color: colors.outlineVariant.withValues(alpha: 0.65),
            ),
          Expanded(
            child: _RssDualPanePreview(
              article: selectedDetailArticle,
              inkMode: inkMode,
              onOpenFullReader: selectedDetailArticle == null
                  ? null
                  : () => _openArticleFrom(context, selectedDetailArticle),
            ),
          ),
        ],
      ),
    );
  }

  Future<bool> refreshSource(
    FeedSource source, {
    bool silent = false,
  }) {
    if (_refreshCompletion != null || !_canRefresh(source.id)) {
      return Future.value(false);
    }
    _revision++;
    final future = _refreshSourceImpl(source, silent: silent);
    _refreshCompletion = future.whenComplete(() {
      _refreshCompletion = null;
    });
    return future;
  }

  Future<bool> _refreshSourceImpl(
    FeedSource source, {
    bool silent = false,
  }) async {
    _completionHoldTimer?.cancel();
    _completionHoldTimer = null;
    var holdCompletion = false;
    var succeeded = false;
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
      if (!mounted || !_canRefresh(source.id)) return false;
      if (result.failure case final failure?) {
        _failedAt[source.id] = _now();
        if (!silent) {
          _setDirectoryState(() => _failedSources[source.id] = failure);
          final message = _localizedFailureMessage(context, failure);
          showMoyueSnackBar(
            context,
            context.l10n.refreshSourceFailed(source.title, message),
          );
        }
        return false;
      }
      final latestSource = _findSourceById(source.id) ?? source;
      final keepCustomTitle = latestSource.hasCustomTitle;
      final resolvedTitle = keepCustomTitle ? latestSource.title : result.title;
      final refreshedAt = _now();
      final updatedSource = latestSource.copyWith(
        title: resolvedTitle,
        unreadCount: result.articles.length,
        siteUrl: result.siteUrl,
        iconUrl: result.iconUrl,
        hasCustomTitle: keepCustomTitle,
        lastRefreshedAt: refreshedAt,
      );
      final stored = await _storage.saveFeedXml(updatedSource, result.rawBody);
      if (!_canRefresh(source.id)) return false;
      final refreshedSource = stored.copyWith(
        title: resolvedTitle,
        unreadCount: result.articles.length,
        siteUrl: result.siteUrl,
        iconUrl: result.iconUrl,
        hasCustomTitle: keepCustomTitle,
        lastRefreshedAt: refreshedAt,
      );
      final normalizedArticles = [
        for (final item in result.articles)
          FeedArticle(
            id: item.id,
            sourceId: source.id,
            sourceTitle: resolvedTitle,
            title: item.title,
            summary: item.summary,
            link: item.link,
            publishedAt: item.publishedAt,
            contentHtml: item.contentHtml,
            author: item.author,
          ),
      ];
      unawaited(_indexFeed(refreshedSource, normalizedArticles));
      final sourceIndex = _sources.indexWhere((item) => item.id == source.id);
      if (sourceIndex >= 0) {
        _sources[sourceIndex] = refreshedSource;
      }
      _loadingProgress.value = const FeedRefreshProgress(
        phase: FeedRefreshPhase.completed,
        fraction: 1.0,
      );
      _failedAt.remove(source.id);
      _setDirectoryState(() {
        _failedSources.remove(source.id);
        _articles = _sortArticlesByDate([
          ...normalizedArticles,
          ..._articles.where((article) => article.sourceId != source.id),
        ]);
      });
      succeeded = true;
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
      return succeeded;
    } on Object catch (error, stack) {
      logMoyueFailure('Refresh RSS subscription', error, stack);
      if (mounted && _canRefresh(source.id)) {
        _failedAt[source.id] = _now();
        if (!silent) {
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
      }
      return false;
    } finally {
      if (mounted && !holdCompletion) {
        _loadingProgress.value = null;
        _setDirectoryState(() => _loadingSourceId = null);
      }
    }
  }

  Future<bool> _refreshAll() async {
    var anySucceeded = false;
    for (final source in List<FeedSource>.of(_sources)) {
      if (!mounted) break;
      if (await refreshSource(source)) {
        anySucceeded = true;
      }
    }
    return anySucceeded;
  }

  Future<void> _openArticleFrom(
    BuildContext navContext,
    FeedArticle article, {
    Object? heroTag,
  }) async {
    if (article.indexedBody != null) {
      final html = await _readBody(article);
      if (!mounted || !navContext.mounted) return;
      if (html != null) article = article.withBody(html);
    }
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
        storage: _storage,
        titleHeroTag: heroTag,
      ),
    );
  }

  Future<void> showAddSource() async {
    if (!mounted) return;
    _modalOpen = true;
    final _FeedFormResult? result;
    try {
      result = await showModalBottomSheet<_FeedFormResult>(
        context: context,
        sheetAnimationStyle: moyueSheetAnimationStyle(context),
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => const _FeedSourceFormSheet(),
      );
    } finally {
      _modalOpen = false;
    }
    if (result == null || !mounted) return;
    final source = FeedSource(
      id: 'feed-${DateTime.now().microsecondsSinceEpoch}',
      title: result.title,
      url: result.url,
      hasCustomTitle: result.hasCustomTitle,
    );
    // Opening the form needs no disk access. Only merging/persisting its
    // result requires the previous subscriptions to have finished loading.
    await _ensureStoredFeedLoad();
    if (!mounted) return;
    try {
      final stored = await _storage.addFeed(source);
      if (!mounted) return;
      final added = stored.copyWith(hasCustomTitle: result.hasCustomTitle);
      _revision++;
      _setDirectoryState(() => _sources.insert(0, added));
      await refreshSource(added);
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
    _modalOpen = true;
    final _FeedFormResult? result;
    try {
      result = await showModalBottomSheet<_FeedFormResult>(
        context: hostContext,
        sheetAnimationStyle: moyueSheetAnimationStyle(hostContext),
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => _FeedSourceFormSheet(initialSource: source),
      );
    } finally {
      _modalOpen = false;
    }
    if (result == null || !mounted) return;
    await _ensureStoredFeedLoad();
    if (!mounted) return;

    final current = _findSourceById(source.id);
    if (current == null) return;
    final urlChanged = result.url.toString() != current.url.toString();
    final titleChanged =
        result.title != current.title ||
        result.hasCustomTitle != current.hasCustomTitle;
    if (!urlChanged && !titleChanged) return;

    try {
      _revision++;
      if (!urlChanged) {
        final revertedToFeedTitle =
            current.hasCustomTitle && !result.hasCustomTitle;
        final existingXml = await _storage.readFeedXml(current) ?? '';
        if (!mounted) return;
        final updated = current.copyWith(
          title: result.title,
          hasCustomTitle: result.hasCustomTitle,
        );
        final stored = await _storage.saveFeedXml(updated, existingXml);
        if (!mounted) return;
        final synced = stored.copyWith(
          unreadCount: current.unreadCount,
          siteUrl: current.siteUrl,
          iconUrl: current.iconUrl,
          hasCustomTitle: result.hasCustomTitle,
          lastRefreshedAt: current.lastRefreshedAt,
          clearLastRefreshedAt: current.lastRefreshedAt == null,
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
                  indexedBody: article.indexedBody,
                  author: article.author,
                )
              else
                article,
          ];
        });
        if (revertedToFeedTitle) {
          await refreshSource(synced);
        }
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
        hasCustomTitle: result.hasCustomTitle,
      );
      final stored = await _storage.saveFeedXml(resetSource, '');
      if (!mounted) return;
      final savedReset = stored.copyWith(
        hasCustomTitle: result.hasCustomTitle,
        clearLastRefreshedAt: true,
      );
      final index = _sources.indexWhere((item) => item.id == current.id);
      if (index < 0) return;
      _iconService.evict(current.id);
      _failedAt.remove(current.id);
      _setDirectoryState(() {
        _sources[index] = savedReset;
        _failedSources.remove(current.id);
        _sourceIcons.remove(current.id);
        _articles = _articles
            .where((article) => article.sourceId != current.id)
            .toList(growable: false);
      });
      await refreshSource(savedReset);
    } on Object catch (error, stack) {
      logMoyueFailure('Update RSS subscription', error, stack);
      if (mounted) {
        showMoyueSnackBar(context, context.l10n.storageOperationFailed);
      }
    }
  }

  Future<void> _indexFeed(FeedSource source, List<FeedArticle> articles) async {
    if (source.indexHash == null) return;
    try {
      await _storage.indexFeed(source, articles);
    } on Object catch (error, stack) {
      logMoyueFailure('Index feed', error, stack);
    }
  }

  Future<String?> _readBody(FeedArticle article) async {
    try {
      final body = await _storage.indexedBody(article);
      if (body != null) return body;
    } on Object catch (error, stack) {
      logMoyueFailure('Load indexed article', error, stack);
    }
    // An index can be evicted during a rename or a concurrent refresh.
    final source = _findSourceById(article.sourceId);
    if (source == null || source.indexHash != article.indexedBody?.hash) return null;
    try {
      final xml = await _storage.readFeedXml(source);
      if (xml == null || xml.isEmpty) return null;
      final feed = await _rssService.parseAsync(source, xml);
      unawaited(_indexFeed(source, feed.articles));
      final ordinal = article.indexedBody!.ordinal;
      if (ordinal < feed.articles.length && feed.articles[ordinal].id == article.id) {
        return feed.articles[ordinal].contentHtml;
      }
    } on Object catch (error, stack) {
      logMoyueFailure('Load article from XML', error, stack);
    }
    return null;
  }

  Future<void> _loadStoredFeeds() async {
    if (_readingStoredFeeds) return;
    _readingStoredFeeds = true;
    final revision = _revision;
    try {
      final sources = await _storage.loadFeedSources();
      if (!mounted || revision != _revision) return;
      Map<String, IndexedFeed> cachedFeeds = const {};
      if (sources.any((s) => s.indexHash != null)) {
        try {
          cachedFeeds = await _storage.indexedFeeds(sources);
        } on Object catch (error, stack) {
          logMoyueFailure('Load feed index', error, stack);
        }
        if (!mounted || revision != _revision) return;
      }
      final hydratedSources = <FeedSource>[];
      final articles = <FeedArticle>[];
      for (final source in sources) {
        final cached = cachedFeeds[source.id];
        if (cached != null) {
          hydratedSources.add(cached.source);
          articles.addAll(cached.articles);
          continue;
        }
        try {
          final xml = await _storage.readFeedXml(source);
          if (!mounted || revision != _revision) return;
          if (xml == null || xml.isEmpty) {
            hydratedSources.add(source);
            continue;
          }
          final parsed = await _rssService.parseAsync(source, xml);
          if (!mounted || revision != _revision) return;
          final hydrated = source.copyWith(siteUrl: parsed.siteUrl, iconUrl: parsed.iconUrl);
          hydratedSources.add(hydrated);
          unawaited(_indexFeed(hydrated, parsed.articles));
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
      final confirmed = await showMoyueDialog<bool>(
        context: hostContext,
        builder: (context) => moyueAlertDialog(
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
              style: moyueDestructiveButtonStyle(context),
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
        _failedAt.remove(source.id);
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

  Widget _emptySources(
    bool hasQuery, {
    double horizontalInset = 22.0,
    double bottomInset = 120.0,
  }) {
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
    return buildEmptyCollection(
      context,
      title: l10n.noSubscriptions,
      description: l10n.emptySourcesNote,
      icon: const Icon(Icons.add_rounded, size: 18),
      label: l10n.addRssSubscription,
      onPressed: showAddSource,
      horizontalInset: horizontalInset,
      bottomInset: bottomInset,
    );
  }
}

class _FeedFormResult {
  const _FeedFormResult({
    required this.url,
    required this.title,
    required this.hasCustomTitle,
  });

  final Uri url;
  final String title;
  final bool hasCustomTitle;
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
    final bool hasCustomTitle;
    if (rawTitle.isEmpty) {
      // 清空名称表示恢复跟随源站标题。
      hasCustomTitle = false;
    } else if (initial == null) {
      hasCustomTitle = true;
    } else if (rawTitle != initial.title) {
      hasCustomTitle = true;
    } else {
      hasCustomTitle = initial.hasCustomTitle;
    }
    Navigator.pop(
      context,
      _FeedFormResult(
        url: uri,
        title: rawTitle.isEmpty ? uri.host : rawTitle,
        hasCustomTitle: hasCustomTitle,
      ),
    );
  }
}

class _ViewMoreRow extends StatelessWidget {
  const _ViewMoreRow({
    required this.label,
    required this.inkMode,
    required this.onTap,
    this.count,
    super.key,
  });

  final String label;
  final int? count;
  final bool inkMode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(inkMode ? 4 : 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(inkMode ? 4 : 10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              if (count != null && count! > 0) ...[
                const SizedBox(width: 8),
                Text(
                  '$count',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
              const SizedBox(width: 4),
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

class _RssDualPanePreview extends StatelessWidget {
  const _RssDualPanePreview({
    required this.article,
    required this.inkMode,
    required this.onOpenFullReader,
  });

  final FeedArticle? article;
  final bool inkMode;
  final VoidCallback? onOpenFullReader;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomClearance = MoyueShellDockMetrics.bottomClearanceOf(context);
    final current = article;

    if (current == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            zh ? '从左侧选择一篇文章开始阅读' : 'Select an article from the left to read',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    final summaryText = current.summary.trim();
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        28,
        topInset + 24,
        28,
        bottomClearance + 16,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      current.sourceTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: inkMode ? colors.onSurface : colors.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (current.author != null &&
                      current.author!.trim().isNotEmpty) ...[
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        current.author!.trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              Text(
                current.title,
                style: theme.textTheme.headlineMedium?.copyWith(height: 1.3),
              ),
              const SizedBox(height: 18),
              Divider(
                height: 1,
                color: colors.outlineVariant.withValues(alpha: 0.6),
              ),
              const SizedBox(height: 18),
              if (summaryText.isNotEmpty)
                SelectableText(
                  summaryText,
                  style: theme.textTheme.bodyLarge?.copyWith(height: 1.82),
                ),
              const SizedBox(height: 24),
              FilledButton.tonalIcon(
                onPressed: onOpenFullReader,
                icon: const Icon(Icons.menu_book_rounded, size: 18),
                label: Text(zh ? '展开沉浸全文阅读' : 'Open full reader'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
