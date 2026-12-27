import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/features/rss/rss_page.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/services/rss_service.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';

final source = FeedSource(
  id: 'test',
  title: '测试源',
  url: Uri.parse('https://example.com/rss'),
);
const result = FeedLoadResult(
  title: '更新源',
  rawBody: '<rss/>',
  articles: [
    FeedArticle(
      id: 'article',
      sourceId: 'test',
      sourceTitle: '更新源',
      title: '新文章',
      summary: '',
      link: null,
      publishedAt: null,
    ),
  ],
);

class FakeRss extends RssService {
  final response = Completer<FeedLoadResult>();
  int loads = 0;
  @override
  Future<FeedLoadResult> load(
    FeedSource source, {
    void Function(FeedRefreshProgress progress)? onProgress,
  }) {
    loads++;
    onProgress?.call(
      const FeedRefreshProgress(phase: FeedRefreshPhase.connecting),
    );
    return response.future;
  }
}

class FakeStorage implements MoyueStorageService {
  List<FeedSource> sources = [source];
  Completer<List<FeedSource>>? readGate;
  Completer<void>? xmlGate;
  bool failDelete = false;
  int sourceReads = 0;
  int xmlWrites = 0;
  final deleted = <String>[];
  final added = <FeedSource>[];
  @override
  Future<List<FeedSource>> loadFeedSources() async {
    sourceReads++;
    return readGate == null ? sources : await readGate!.future;
  }

  @override
  Future<String?> readFeedXml(FeedSource source) async => null;
  @override
  Future<FeedSource> saveFeedXml(FeedSource source, String xml) async {
    xmlWrites++;
    await xmlGate?.future;
    return source;
  }

  @override
  Future<FeedSource> addFeed(FeedSource source) async {
    added.add(source);
    return source;
  }

  @override
  Future<void> deleteFeed(FeedSource source) async {
    if (failDelete) throw StateError('disk unavailable');
    deleted.add(source.id);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget page(FakeRss rss, FakeStorage store, {bool autoRefresh = false}) =>
    MaterialApp(
      home: Scaffold(
        body: RssPage(
          initialSources: [source],
          rssService: rss,
          storage: store,
          autoRefresh: autoRefresh,
        ),
      ),
    );

Future<void> deleteSource(WidgetTester tester) async {
  await tester.longPress(find.text('测试源'));
  await tester.pump();
  await tester.tap(find.byIcon(Icons.delete_rounded));
  // Refresh may have an indeterminate spinner: do not pumpAndSettle yet.
  await tester.pump(const Duration(milliseconds: 400));
  await tester.tap(find.widgetWithText(FilledButton, '删除'));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('loads stored feeds once on first tab activation', (
    tester,
  ) async {
    final rss = FakeRss();
    addTearDown(rss.dispose);
    final store = FakeStorage();
    final rssPage = RssPage(
      rssService: rss,
      storage: store,
      autoRefresh: false,
    );

    Future<void> showTab({required bool active}) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TickerMode(enabled: active, child: rssPage),
        ),
      ),
    );

    await showTab(active: false);
    expect(store.sourceReads, 0);
    await showTab(active: true);
    await tester.pump();
    expect(store.sourceReads, 1);
    expect(find.text(source.title), findsOneWidget);
    await showTab(active: false);
    await showTab(active: true);
    expect(store.sourceReads, 1);
  });

  testWidgets(
    'show add form during initial read, merge only after it completes',
    (tester) async {
      final rss = FakeRss();
      addTearDown(rss.dispose);
      final store = FakeStorage()..readGate = Completer<List<FeedSource>>();
      await tester.pumpWidget(page(rss, store));
      final add = tester
          .state<RssPageState>(find.byType(RssPage))
          .showAddSource();
      await tester.pumpAndSettle();
      expect(find.text('订阅地址'), findsOneWidget);
      await tester.enterText(
        find.byType(TextField).first,
        'https://example.com/new',
      );
      await tester.tap(find.widgetWithText(FilledButton, '添加订阅'));
      await tester.pumpAndSettle();
      expect(store.added, isEmpty);
      rss.response.complete(result);
      store.readGate!.complete([source]);
      await add;
      await tester.pumpAndSettle();
      expect(store.added.map((s) => s.url.toString()), [
        'https://example.com/new',
      ]);
      expect(find.text('测试源'), findsOneWidget);
    },
  );
  testWidgets(
    'refresh-all stops after disposal even with an XML write pending',
    (tester) async {
      final rss = FakeRss();
      addTearDown(rss.dispose);
      final store = FakeStorage()
        ..xmlGate = Completer<void>()
        ..sources = [
          source,
          FeedSource(
            id: 'second',
            title: '第二源',
            url: Uri.parse('https://example.com/second'),
          ),
        ];
      await tester.pumpWidget(page(rss, store));
      await tester.pump();
      final refresh = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh();
      rss.response.complete(result);
      await tester.pump();
      expect(store.xmlWrites, 1);
      await tester.pumpWidget(const SizedBox());
      store.xmlGate!.complete();
      await refresh;
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(store.added, isEmpty);
      expect(rss.loads, 1);
    },
  );

  testWidgets(
    'deleting during a network request never restores articles/files',
    (tester) async {
      final rss = FakeRss();
      addTearDown(rss.dispose);
      final store = FakeStorage();
      await tester.pumpWidget(page(rss, store));
      await tester.pump();
      final state = tester.state<RssPageState>(find.byType(RssPage));
      unawaited(state.refreshSource(source));
      await tester.pump();
      await deleteSource(tester);
      rss.response.complete(result);
      await tester.pumpAndSettle();
      expect(store.xmlWrites, 0);
      expect(store.deleted, ['test']);
      expect(store.added, isEmpty);
      expect(find.text('新文章'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a late initial load cannot overwrite refreshed sources', (
    tester,
  ) async {
    final rss = FakeRss();
    addTearDown(rss.dispose);
    final store = FakeStorage()..readGate = Completer<List<FeedSource>>();
    await tester.pumpWidget(page(rss, store));
    await tester.pump();
    final state = tester.state<RssPageState>(find.byType(RssPage));
    unawaited(state.refreshSource(source));
    rss.response.complete(result);
    await tester.pumpAndSettle();
    store.readGate!.complete([source]);
    await tester.pumpAndSettle();
    expect(find.text('测试源'), findsNothing);
    expect(find.text('更新源'), findsWidgets);
    expect(find.text('新文章'), findsOneWidget);
  });

  testWidgets('failed deletion is handled and can be retried', (tester) async {
    final rss = FakeRss();
    addTearDown(rss.dispose);
    final store = FakeStorage()..failDelete = true;
    await tester.pumpWidget(page(rss, store));
    await tester.pump();
    await deleteSource(tester);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('测试源'), findsOneWidget);
    store.failDelete = false;
    await tester.tap(find.byIcon(Icons.delete_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(store.deleted, ['test']);
  });

  testWidgets('editing feed URL persists new URL, clears old articles, and reloads from new URL', (
    tester,
  ) async {
    final rss = FakeRss();
    addTearDown(rss.dispose);
    final store = FakeStorage();
    await tester.pumpWidget(page(rss, store));
    await tester.pumpAndSettle();

    // Long-press single source -> edit button appears alongside delete.
    await tester.longPress(find.text('测试源'));
    await tester.pump();
    expect(find.byKey(const ValueKey('rss-edit-selected-button')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('rss-edit-selected-button')));
    await tester.pumpAndSettle();
    expect(find.text('编辑订阅源'), findsOneWidget);

    // 1. Rename only (URL unchanged) -> saves without triggering a network load.
    await tester.enterText(find.byType(TextField).last, '我的周刊');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(rss.loads, 0);
    expect(find.text('我的周刊'), findsOneWidget);
    expect(store.xmlWrites, 1);

    // 2. Drill into feed page -> open action sheet -> edit URL -> triggers refresh.
    await tester.tap(find.text('我的周刊'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rss-source-actions-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '编辑订阅源'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://new.example.com/atom.xml',
    );
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pump();
    rss.response.complete(result);
    await tester.pumpAndSettle();

    expect(rss.loads, 1);
    expect(find.text('新文章'), findsOneWidget);
    // Custom name set earlier is preserved across URL edit & refresh.
    expect(find.text('我的周刊'), findsWidgets);
    // Navigate back to directory -> updated host and preserved custom name are displayed.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('new.example.com'), findsOneWidget);
    expect(find.text('我的周刊'), findsWidgets);
  });

  testWidgets(
    'shows top 3 recent updates + view more, preserves layout on long-press, supports search handoff and pull-style refresh toast',
    (tester) async {
      final now = DateTime.now();
      final multiArticles = List.generate(
        5,
        (i) => FeedArticle(
          id: 'art-$i',
          sourceId: source.id,
          sourceTitle: source.title,
          title: '墨阅专题文章 $i',
          summary: '摘要内容 $i',
          link: Uri.parse('https://example.com/a/$i'),
          publishedAt: now.subtract(Duration(hours: i)),
        ),
      );
      final rss = FakeRss();
      addTearDown(rss.dispose);
      final store = FakeStorage();
      await tester.pumpWidget(page(rss, store));
      await tester.pump();

      final state = tester.state<RssPageState>(find.byType(RssPage));
      unawaited(state.refreshSource(source));
      rss.response.complete(
        FeedLoadResult(
          title: source.title,
          rawBody: '<rss/>',
          articles: multiArticles,
        ),
      );
      await tester.pumpAndSettle();

      // 1. 仅展示最近 3 条文章 + 查看更多更新
      expect(find.text('墨阅专题文章 0'), findsOneWidget);
      expect(find.text('墨阅专题文章 1'), findsOneWidget);
      expect(find.text('墨阅专题文章 2'), findsOneWidget);
      expect(find.text('墨阅专题文章 3'), findsNothing);
      expect(find.text('查看更多更新'), findsOneWidget);

      // 2. 长按订阅源进入多选：上方区块不消失，订阅源行位置不跳动
      final sourceRowFinder = find.byKey(
        ValueKey('rss-source-row-${source.id}'),
      );
      final dyBeforeLongPress = tester.getTopLeft(sourceRowFinder).dy;
      await tester.longPress(sourceRowFinder);
      await tester.pumpAndSettle();
      expect(find.text('查看更多更新'), findsOneWidget);
      expect(
        tester.getTopLeft(sourceRowFinder).dy,
        closeTo(dyBeforeLongPress, 0.5),
      );
      // 取消选择恢复正常态
      await tester.tap(sourceRowFinder);
      await tester.pumpAndSettle();

      // 3. 首页搜索同时匹配源与文章，文章最多显示 3 篇，点击更多传参进入全部更新页
      await tester.tap(find.byKey(const ValueKey('round-search-button')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), '墨阅专题');
      await tester.pumpAndSettle();
      expect(find.text('墨阅专题文章 0'), findsOneWidget);
      expect(find.text('墨阅专题文章 2'), findsOneWidget);
      expect(find.text('墨阅专题文章 3'), findsNothing);
      expect(find.text('查看全部 5 篇匹配文章'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('rss-view-more-search-results')));
      await tester.pumpAndSettle();
      // 全部更新页搜索框已带入初始关键词并展示全部 5 篇匹配文章
      expect(find.byKey(const ValueKey('expanded-search')), findsOneWidget);
      expect(find.text('墨阅专题文章 4'), findsOneWidget);

      // 4. 返回并从「查看更多更新」进入全部更新页，验证顶部自带搜索按钮
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rss-view-more-updates')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('rss-all-updates-search-toggle')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('rss-all-updates-search-toggle')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), '文章 4');
      await tester.pumpAndSettle();
      expect(find.text('墨阅专题文章 4'), findsOneWidget);
      expect(find.text('墨阅专题文章 0'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 5. 单源页点击「刷新此源」不显示顶部「正在更新」文字行，走 RefreshIndicator 并弹出完成提示
      await tester.tap(sourceRowFinder);
      await tester.pumpAndSettle();
      final firstArticleBeforeRefresh = tester
          .getTopLeft(find.text('墨阅专题文章 0'))
          .dy;
      await tester.tap(find.byKey(const ValueKey('rss-source-actions-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, '刷新此源'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('正在连接…'), findsNothing);
      expect(
        tester.getTopLeft(find.text('墨阅专题文章 0')).dy,
        closeTo(firstArticleBeforeRefresh, 0.5),
      );
      await tester.pumpAndSettle();
      expect(find.text('更新完成'), findsOneWidget);

      // 连续快速刷新多次触发同帧替换浮动提示，不会重复 remove OverlayEntry
      await tester.tap(find.byKey(const ValueKey('rss-source-actions-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, '刷新此源'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'custom RSS title persists across refreshes and reverts when cleared',
    (tester) async {
      final rss = _ImmediateRss(
        (_) async => result,
      );
      addTearDown(rss.dispose);
      final customSource = FeedSource(
        id: 'custom-1',
        title: '自定义周刊',
        url: Uri.parse('https://example.com/custom'),
        hasCustomTitle: true,
      );
      final store = _RecordingStorage([customSource]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RssPage(
              initialSources: [customSource],
              rssService: rss,
              storage: store,
              autoRefresh: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final state = tester.state<RssPageState>(find.byType(RssPage));
      await state.refreshSource(customSource);
      await tester.pumpAndSettle();

      // Custom name must NOT be overwritten by feed's <title> ('更新源').
      expect(find.text('自定义周刊'), findsWidgets);
      expect(find.text('更新源'), findsNothing);
      expect(store.savedSources.last.title, '自定义周刊');
      expect(store.savedSources.last.hasCustomTitle, isTrue);

      // Clear custom title in edit sheet -> reverts to following feed <title>.
      await tester.longPress(
        find.byKey(const ValueKey('rss-source-row-custom-1')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('rss-edit-selected-button')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '');
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await tester.pumpAndSettle();

      expect(find.text('更新源'), findsWidgets);
      expect(store.savedSources.last.hasCustomTitle, isFalse);
      expect(store.savedSources.last.title, '更新源');
    },
  );

  testWidgets(
    'smart auto-refresh obeys 5h freshness, 2.5h cooldown, 5h failure backoff, and stays silent',
    (tester) async {
      var now = DateTime(2026, 12, 9, 12, 0);
      final loadedIds = <String>[];
      var failTargetId = '';
      final rss = _ImmediateRss((feed) async {
        loadedIds.add(feed.id);
        if (feed.id == failTargetId) {
          throw StateError('network down');
        }
        return FeedLoadResult(
          title: '${feed.title}-新',
          rawBody: '<rss/>',
          articles: [
            FeedArticle(
              id: 'art-${feed.id}-${now.millisecondsSinceEpoch}',
              sourceId: feed.id,
              sourceTitle: feed.title,
              title: '最新文章 ${feed.id}',
              summary: '',
              link: null,
              publishedAt: now,
            ),
          ],
        );
      });
      addTearDown(rss.dispose);

      final freshSource = FeedSource(
        id: 'fresh',
        title: '新鲜源',
        url: Uri.parse('https://example.com/fresh'),
        lastRefreshedAt: now.subtract(const Duration(hours: 1)),
      );
      final staleSource = FeedSource(
        id: 'stale',
        title: '陈旧源',
        url: Uri.parse('https://example.com/stale'),
        lastRefreshedAt: now.subtract(const Duration(hours: 5, minutes: 1)),
      );
      final neverSource = FeedSource(
        id: 'never',
        title: '未刷源',
        url: Uri.parse('https://example.com/never'),
      );
      final store = _RecordingStorage([freshSource, staleSource, neverSource]);
      final activeTab = ValueNotifier<bool>(true);
      addTearDown(activeTab.dispose);
      final rssWidget = RssPage(
        rssService: rss,
        storage: store,
        autoRefresh: true,
        clock: () => now,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: activeTab,
              builder: (_, active, child) =>
                  TickerMode(enabled: active, child: child!),
              child: rssWidget,
            ),
          ),
        ),
      );

      Future<void> setTabActive(bool active) async {
        activeTab.value = active;
        await tester.pump();
      }

      // 1. Activate tab -> refreshes stale + never sources silently, skips fresh.
      await tester.pump(); // completes initial loadFeedSources
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(loadedIds, ['stale', 'never']);
      expect(find.text('更新完成'), findsNothing);

      // 2. Re-activate within 2.5h cooldown -> no refresh.
      loadedIds.clear();
      now = now.add(const Duration(hours: 1));
      await setTabActive(false);
      await setTabActive(true);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(loadedIds, isEmpty);

      // 3. Past 2.5h cooldown (3h since last) but sources are still < 5h fresh -> no refresh.
      now = now.add(const Duration(hours: 2));
      await setTabActive(false);
      await setTabActive(true);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      // freshSource was refreshed at T-1h, now T+3h -> 4h old (< 5h); stale/never at T -> 3h old (< 5h).
      expect(loadedIds, isEmpty);

      // 4. Advance +3h (now T+6h): all 3 sources >= 5h stale; simulate failure on 'fresh'.
      failTargetId = 'fresh';
      now = now.add(const Duration(hours: 3));
      await setTabActive(false);
      await setTabActive(true);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(loadedIds, ['fresh', 'stale', 'never']);
      // Silent failure: no error toast or failure badge shown.
      expect(find.textContaining('失败'), findsNothing);

      // 5. Advance +3h (past 2.5h global cooldown, within 5h failure backoff for 'fresh'):
      // 'fresh' must NOT retry yet.
      loadedIds.clear();
      failTargetId = '';
      now = now.add(const Duration(hours: 3));
      await setTabActive(false);
      await setTabActive(true);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(loadedIds, isEmpty);

      // 6. Advance +2h1m (5h1m since 'fresh' failed, 5h1m since 'stale'/'never' refreshed):
      // all 3 are eligible again and succeed!
      now = now.add(const Duration(hours: 2, minutes: 1));
      await setTabActive(false);
      await setTabActive(true);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(loadedIds, ['fresh', 'stale', 'never']);
    },
  );
}

class _ImmediateRss extends RssService {
  _ImmediateRss(this.handler);

  final Future<FeedLoadResult> Function(FeedSource source) handler;

  @override
  Future<FeedLoadResult> load(
    FeedSource source, {
    void Function(FeedRefreshProgress progress)? onProgress,
  }) {
    onProgress?.call(
      const FeedRefreshProgress(phase: FeedRefreshPhase.connecting),
    );
    return handler(source);
  }
}

class _RecordingStorage implements MoyueStorageService {
  _RecordingStorage(this.sources);

  final List<FeedSource> sources;
  final List<FeedSource> savedSources = [];

  @override
  Future<List<FeedSource>> loadFeedSources() async => List.of(sources);

  @override
  Future<String?> readFeedXml(FeedSource source) async => null;

  @override
  Future<FeedSource> saveFeedXml(FeedSource source, String xml) async {
    savedSources.add(source);
    return source;
  }

  @override
  Future<FeedSource> addFeed(FeedSource source) async {
    sources.add(source);
    return source;
  }

  @override
  Future<void> deleteFeed(FeedSource source) async {
    sources.removeWhere((item) => item.id == source.id);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
