import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/services/rss_service.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/widgets/floating_page_shell.dart';
import 'package:moyue_application/widgets/section_label.dart';
import 'package:url_launcher/url_launcher.dart';

class RssPage extends StatefulWidget {
  const RssPage({
    this.initialSources = const [],
    this.rssService,
    this.storage,
    super.key,
  });

  final List<FeedSource> initialSources;
  final RssService? rssService;
  final MoyueStorageService? storage;

  @override
  State<RssPage> createState() => RssPageState();
}

class RssPageState extends State<RssPage> with AutomaticKeepAliveClientMixin {
  late final RssService _rssService;
  final List<FeedSource> _sources = [];
  List<FeedArticle> _articles = [];
  String _query = '';
  String? _loadingSourceId;
  final Set<String> _selectedSourceIds = {};
  final Set<String> _pendingDeletes = {};
  Future<void>? _refreshCompletion;
  bool _deleting = false;
  int _revision = 0;
  late final Future<void> _initialLoad;
  Future<void> _sourceWrites = Future.value();
  MoyueStorageService get _storage =>
      widget.storage ?? MoyueStorageService.instance;
  Future<void> _saveSources() {
    final snapshot = List<FeedSource>.of(_sources);
    final write = _sourceWrites.then((_) => _storage.saveFeedSources(snapshot));
    _sourceWrites = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return write;
  }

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
    _sources.addAll(widget.initialSources);
    _initialLoad = _loadStoredFeeds();
  }

  @override
  void dispose() {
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

    final selectingTitle = l10n.selectedItems(_selectedSourceIds.length);
    final selectingSubtitle = l10n.tapToContinueSelection;

    // 标题随列表滚动正常收起；玻璃按钮固定在视口之外的浮层里
    // （与阅读页浮动头部一致），获得完全相同的 premium 按压效果。
    return FloatingPageShell(
      searchHint: l10n.searchSubscriptions,
      onSearch: (value) => setState(() => _query = value),
      showSearch: !_selecting,
      trailing: _selecting
          ? MoyueGlassIconButton(
              icon: Icon(
                Icons.delete_rounded,
                color: Theme.of(context).colorScheme.error,
              ),
              onPressed: _deleteSelectedSources,
              semanticLabel: l10n.deleteSelectedSubscriptions,
              size: 44,
              useOwnLayer: true,
              settings: moyueGlassSettings(context),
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
                    : l10n.subscriptionCountRefresh(_sources.length),
              ),
            ),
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
              padding: const EdgeInsets.symmetric(horizontal: 18),
              sliver: sources.isEmpty
                  ? SliverToBoxAdapter(
                      child: _EmptySources(
                        hasQuery: query.isNotEmpty,
                        onAdd: _showAddSource,
                      ),
                    )
                  : SliverList.separated(
                      itemCount: sources.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, index) {
                        final source = sources[index];
                        return _FeedSourceTile(
                          source: source,
                          loading: _loadingSourceId == source.id,
                          selected: _selectedSourceIds.contains(source.id),
                          onLongPress: () => _toggleSourceSelection(source),
                          onTap: () => _selecting
                              ? _toggleSourceSelection(source)
                              : _refreshSource(source),
                        );
                      },
                    ),
            ),
            SliverToBoxAdapter(
              child: SectionLabel(
                query.isEmpty ? l10n.latestArticles : l10n.searchResults,
                action: Text(
                  '${articles.length}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
            if (articles.isEmpty)
              SliverToBoxAdapter(
                child: _EmptyArticles(hasQuery: query.isNotEmpty),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 118),
                sliver: SliverList.separated(
                  itemCount: articles.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) => _ArticleCard(
                    article: articles[index],
                    onTap: () => _openArticle(articles[index]),
                  ),
                ),
              ),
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
    setState(() => _loadingSourceId = source.id);
    try {
      final result = await _rssService.load(source);
      if (!mounted || !_canRefresh(source.id)) return;
      if (result.errorMessage case final message?) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
        return;
      }
      final stored = await _storage.saveFeedXml(source, result.rawBody);
      if (!_canRefresh(source.id)) return;
      final sourceIndex = _sources.indexWhere((item) => item.id == source.id);
      if (sourceIndex >= 0) {
        _sources[sourceIndex] = stored.copyWith(
          title: result.title,
          unreadCount: result.articles.length,
        );
      }
      setState(() {
        _articles = [
          ...result.articles,
          ..._articles.where((article) => article.sourceId != source.id),
        ];
      });
      await _saveSources();
    } on Object catch (error) {
      if (mounted && _canRefresh(source.id)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.l10n.refreshSourceFailed(source.title, '$error'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingSourceId = null);
    }
  }

  Future<void> _refreshAll() async {
    for (final source in List<FeedSource>.of(_sources)) {
      if (!mounted) break;
      await _refreshSource(source);
    }
  }

  Future<void> _openArticle(FeedArticle article) async {
    final link = article.link;
    if (link == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.articleHasNoLink)));
      return;
    }
    await launchUrl(link, mode: LaunchMode.externalApplication);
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
    await _initialLoad;
    if (!mounted) return;
    _revision++;
    setState(() => _sources.insert(0, source));
    try {
      await _saveSources();
      await _refreshSource(source);
    } on Object catch (error) {
      _sources.removeWhere((item) => item.id == source.id);
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.addSubscriptionFailed('$error'))),
        );
      }
    }
  }

  Future<void> _loadStoredFeeds() async {
    final revision = _revision;
    try {
      final sources = await _storage.loadFeedSources();
      if (!mounted || revision != _revision) return;
      final articles = <FeedArticle>[];
      for (final source in sources) {
        final xml = await _storage.readFeedXml(source);
        if (!mounted || revision != _revision) return;
        if (xml == null || xml.isEmpty) continue;
        try {
          articles.addAll(_rssService.parse(source, xml).articles);
        } on Object {
          // Keep the subscription even if a previously saved feed is malformed.
        }
      }
      if (mounted && revision == _revision) {
        setState(() {
          _sources
            ..clear()
            ..addAll(sources);
          _articles = articles;
        });
      }
    } on Object {
      // The empty-state remains usable if local index initialization fails.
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
        _articles.removeWhere((item) => item.sourceId == source.id);
        _selectedSourceIds.remove(source.id);
        // Persist each successful deletion so a later failure cannot restore it.
        await _saveSources();
        if (!mounted) return;
      }
    } on Object {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.storageOperationFailed)),
        );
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
    required this.loading,
    required this.onTap,
    required this.onLongPress,
    required this.selected,
  });
  final FeedSource source;
  final bool loading;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = [
      const Color(0xFFA94642),
      const Color(0xFF4B8883),
      const Color(0xFF7A654D),
      const Color(0xFF747C68),
    ];
    final color = colors[source.id.hashCode.abs() % colors.length];
    return Material(
      color: selected
          ? theme.colorScheme.primaryContainer.withValues(alpha: 0.72)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: color,
                foregroundColor: Colors.white,
                child: loading
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        source.title.characters.first.toUpperCase(),
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: Colors.white,
                        ),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(source.title, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(
                      source.url.toString(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (selected)
                Icon(
                  Icons.check_circle_rounded,
                  color: theme.colorScheme.primary,
                ),
            ],
          ),
        ),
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 30),
      child: Column(
        children: [
          Icon(
            hasQuery ? Icons.search_off_rounded : Icons.rss_feed_rounded,
            size: 44,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(height: 12),
          Text(
            hasQuery
                ? context.l10n.noMatchingSubscriptions
                : context.l10n.noSubscriptions,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Text(
            hasQuery
                ? context.l10n.subscriptionsTryAnotherKeyword
                : context.l10n.subscriptionsEmptyHint,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (!hasQuery) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add_rounded),
              label: Text(context.l10n.addRssSubscription),
            ),
          ],
        ],
      ),
    );
  }
}

class _ArticleCard extends StatelessWidget {
  const _ArticleCard({required this.article, required this.onTap});
  final FeedArticle article;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      article.title.trim().isEmpty
                          ? context.l10n.untitledArticle
                          : article.title,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${article.sourceTitle} · ${_relativeTime(context, article.publishedAt)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      article.summary.isEmpty
                          ? context.l10n.readOriginal
                          : article.summary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  Icons.rss_feed_rounded,
                  color: theme.colorScheme.primary,
                ),
              ),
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
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 42, 24, 120),
    child: Column(
      children: [
        Icon(
          Icons.rss_feed_rounded,
          size: 44,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(height: 12),
        Text(
          hasQuery
              ? context.l10n.noMatchingArticles
              : context.l10n.pullToRefreshSources,
        ),
      ],
    ),
  );
}
