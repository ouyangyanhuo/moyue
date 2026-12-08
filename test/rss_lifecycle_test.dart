import 'dart:async';

import 'package:flutter/material.dart';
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

Widget page(FakeRss rss, FakeStorage store) => MaterialApp(
  home: Scaffold(
    body: RssPage(initialSources: [source], rssService: rss, storage: store),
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
    final rssPage = RssPage(rssService: rss, storage: store);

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
    await tester.tap(find.text('更新源'));
    await tester.pumpAndSettle();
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
    // Navigate back to directory -> updated host is displayed.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('new.example.com'), findsOneWidget);
  });
}
