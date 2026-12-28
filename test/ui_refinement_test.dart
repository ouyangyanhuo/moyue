import 'package:material_ui/material_ui.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/features/editor/document_editor_page.dart';
import 'package:moyue_application/features/editor/live_markdown.dart';
import 'package:moyue_application/features/reader/document/chunked_markdown_view.dart';
import 'package:moyue_application/features/library/library_page.dart';
import 'package:moyue_application/features/reader/document/document_reader_page.dart';
import 'package:moyue_application/features/reader/shared/reader_overlay_tone_sampler.dart';
import 'package:moyue_application/features/rss/rss_article_reader_page.dart';
import 'package:moyue_application/l10n/app_localizations.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/reading_progress_service.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:moyue_application/widgets/moyue_glass_action_group.dart';
import 'package:moyue_application/widgets/moyue_glass_title_pill.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('嵌套目录里创建和导入时间独立显示，按文档 ID 更新进度', (tester) async {
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1, 12);
    final created = ReadingDocument(
      id: 'nested-reading-created', title: '同名', content: '',
      kind: DocumentKind.markdown, updatedAt: now, createdAt: yesterday,
      origin: DocumentOrigin.created, logicalPath: '子文件夹/同名.md',
    );
    final imported = ReadingDocument(
      id: 'nested-reading-imported', title: '同名', content: '',
      kind: DocumentKind.markdown, updatedAt: now, createdAt: yesterday,
      origin: DocumentOrigin.imported, logicalPath: '子文件夹/同名.md',
    );
    final progress = ReadingProgressService.instance;
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await progress.save(created.id, const ReadingProgress(offset: 36, extent: 100, layout: '', textScale: 1));
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: LibraryPage(
              documents: const [],
              loading: false,
              folders: [
                LibraryFolder(
                  id: 'activity-folder',
                  name: '书库文件夹',
                  documents: [created, imported],
                  updatedAt: now,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('书库文件夹'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('子文件夹'));
    await tester.pumpAndSettle();

    Finder row(String id) => find.byKey(ValueKey('folder-doc-row-$id'));
    expect(find.descendant(of: row(created.id), matching: find.text('昨天创建')), findsOneWidget);
    expect(find.descendant(of: row(imported.id), matching: find.text('昨天导入')), findsOneWidget);
    expect(find.descendant(of: row(created.id), matching: find.text('阅读 36%')), findsOneWidget);
    expect(find.descendant(of: row(imported.id), matching: find.text('阅读 36%')), findsNothing);

    await progress.save(imported.id, const ReadingProgress(offset: 72, extent: 100, layout: '', textScale: 1));
    await tester.pump();
    expect(find.descendant(of: row(imported.id), matching: find.text('阅读 72%')), findsOneWidget);
    expect(find.descendant(of: row(created.id), matching: find.text('阅读 36%')), findsOneWidget);
  });

  testWidgets('空书库提供示例文档入口', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: LibraryPage(documents: [], folders: [], loading: false),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('open-sample-document-button')),
      findsOneWidget,
    );
  });

  testWidgets('阅读页轻点正文可切换沉浸态显隐顶部与底部工具栏', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final document = ReadingDocument(
      id: 'immersive-doc',
      title: '沉浸阅读测试',
      content: '# 标题\n\n第一段测试正文。\n\n第二段测试正文。',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(home: DocumentReaderPage(document: document)),
      ),
    );
    await tester.pumpAndSettle();

    Offset header() => _chromeSlide(tester, 'reader-chrome-header');
    Offset toolbar() => _chromeSlide(tester, 'reader-chrome-toolbar');

    expect(header(), Offset.zero);
    expect(toolbar(), Offset.zero);

    await tester.tapAt(const Offset(200, 320));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    for (final (key, hiddenY) in [
      ('reader-chrome-header', -1.2),
      ('reader-chrome-toolbar', 1.35),
    ]) {
      final chrome = find.byKey(ValueKey(key));
      expect(
        find.descendant(of: chrome, matching: find.byType(FadeTransition)),
        findsNothing,
      );
      final glassFade = tester.widget<prism.LiquidGlassFade>(
        find
            .descendant(
              of: chrome,
              matching: find.byType(prism.LiquidGlassFade),
            )
            .first,
      );
      final progress = glassFade.opacity.value;
      expect(progress, allOf(greaterThan(0.3), lessThan(0.95)));
      final curvedProgress = Curves.easeInOutCubic.transform(progress);
      expect(
        _chromeSlide(tester, key).dy,
        closeTo(hiddenY * (1 - curvedProgress), 0.001),
      );
      expect(
        find.byKey(const ValueKey('reader-chrome-backdrop-group')),
        findsOneWidget,
      );
    }
    await tester.pumpAndSettle();

    expect(header().dy, lessThan(0));
    expect(toolbar().dy, greaterThan(0));

    await tester.tapAt(const Offset(200, 320));
    await tester.pumpAndSettle();

    expect(header(), Offset.zero);
    expect(toolbar(), Offset.zero);
  });

  testWidgets('HTML 阅读页轻点正文空白处可反复关闭并重新唤出顶部与底部工具栏', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final document = ReadingDocument(
      id: 'immersive-html-doc',
      title: 'HTML 沉浸阅读测试',
      content: '<html><body><h1>标题</h1><p>第一段测试正文。</p><p>第二段测试正文。</p></body></html>',
      kind: DocumentKind.html,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(home: DocumentReaderPage(document: document)),
      ),
    );
    await tester.pumpAndSettle();

    Offset header() => _chromeSlide(tester, 'reader-chrome-header');
    Offset toolbar() => _chromeSlide(tester, 'reader-chrome-toolbar');

    expect(header(), Offset.zero);
    expect(toolbar(), Offset.zero);

    // 第一次点击隐藏顶栏与底栏。
    await tester.tapAt(const Offset(200, 320));
    await tester.pumpAndSettle();
    expect(header().dy, lessThan(0));
    expect(toolbar().dy, greaterThan(0));

    // 第二次点击（此前因空选区被误判为有选区而被永久拦截）必须能重新唤出。
    await tester.tapAt(const Offset(200, 320));
    await tester.pumpAndSettle();
    expect(header(), Offset.zero);
    expect(toolbar(), Offset.zero);

    // 第三次点击仍可再次隐藏。
    await tester.tapAt(const Offset(200, 320));
    await tester.pumpAndSettle();
    expect(header().dy, lessThan(0));
    expect(toolbar().dy, greaterThan(0));
  });

  testWidgets('文档阅读器与 RSS 阅读器滚动时自动隐藏顶栏/工具栏，滚回顶部自动恢复（2A）', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final longMarkdown = List.generate(
      40,
      (i) => '第 ${i + 1} 段：这是一段用于测试阅读器滚动自动隐藏顶栏与底栏的长正文内容。',
    ).join('\n\n');
    final document = ReadingDocument(
      id: 'scroll-hide-doc',
      title: '滚动隐藏测试',
      content: longMarkdown,
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(home: DocumentReaderPage(document: document)),
      ),
    );
    await tester.pumpAndSettle();

    Offset docHeader() => _chromeSlide(tester, 'reader-chrome-header');
    Offset docToolbar() => _chromeSlide(tester, 'reader-chrome-toolbar');
    expect(docHeader(), Offset.zero);
    expect(docToolbar(), Offset.zero);

    // Scroll down -> auto hides header and toolbar.
    final docScrollable = find.byKey(
      const ValueKey('reader-immersive-tap-area'),
    );
    await tester.drag(docScrollable, const Offset(0, -320));
    await tester.pumpAndSettle();
    expect(docHeader().dy, lessThan(0));
    expect(docToolbar().dy, greaterThan(0));

    // Small upward scroll mid-article -> stays hidden (2A behavior).
    await tester.drag(docScrollable, const Offset(0, 60));
    await tester.pumpAndSettle();
    expect(docHeader().dy, lessThan(0));

    // Scroll back to very top -> restores header and toolbar.
    await tester.drag(docScrollable, const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(docHeader(), Offset.zero);
    expect(docToolbar(), Offset.zero);

    // Verify RSS built-in reader behaves identically.
    final longHtml = List.generate(
      30,
      (i) => '<p>RSS 第 ${i + 1} 段：用于验证内置 RSS 阅读器滚动自动隐藏顶部标题栏的长正文内容。</p>',
    ).join();
    final rssArticle = FeedArticle(
      id: 'rss-scroll-hide-1',
      sourceId: 's1',
      sourceTitle: '测试订阅',
      title: 'RSS 滚动隐藏测试',
      summary: '摘要',
      contentHtml: longHtml,
      link: Uri.parse('https://example.com/scroll-hide'),
      publishedAt: DateTime(2026, 12, 1),
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(home: RssArticleReaderPage(article: rssArticle)),
      ),
    );
    await tester.pumpAndSettle();

    Offset rssHeader() => _chromeSlide(tester, 'rss-reader-chrome-header');
    expect(rssHeader(), Offset.zero);

    await tester.drag(
      find.byType(CustomScrollView).first,
      const Offset(0, -320),
    );
    await tester.pumpAndSettle();
    expect(rssHeader().dy, lessThan(0));

    await tester.drag(
      find.byType(CustomScrollView).first,
      const Offset(0, 500),
    );
    await tester.pumpAndSettle();
    expect(rssHeader(), Offset.zero);
  });

  testWidgets('阅读器轻微滑动不隐藏工具栏，明显滚动时隐藏', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final longMarkdown = List.generate(
      40,
      (i) => '第 ${i + 1} 段：验证阅读器顶部柔和渐变遮罩与 108dp 下滑收起行程的正文内容。',
    ).join('\n\n');
    final document = ReadingDocument(
      id: 'scrim-threshold-doc',
      title: '渐变与行程测试',
      content: longMarkdown,
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(home: DocumentReaderPage(document: document)),
      ),
    );
    await tester.pumpAndSettle();

    final docScrollable = find.byKey(
      const ValueKey('reader-immersive-tap-area'),
    );
    // Small 48px nudge must NOT collapse the header/toolbar.
    await tester.drag(docScrollable, const Offset(0, -48));
    await tester.pumpAndSettle();
    expect(_chromeSlide(tester, 'reader-chrome-header'), Offset.zero);
    expect(_chromeSlide(tester, 'reader-chrome-toolbar'), Offset.zero);

    await tester.drag(docScrollable, const Offset(0, -240));
    await tester.pumpAndSettle();
    expect(_chromeSlide(tester, 'reader-chrome-header').dy, lessThan(0));
  });

  testWidgets('长文章路由转场中即可见首屏内容且仅懒解析视口分块，不阻塞标题 Hero 动画', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final hugeContent = List.generate(
      120,
      (i) => '## 第 ${i + 1} 节\n\n${'长文章测试正文内容。' * 12}',
    ).join('\n\n');
    expect(hugeContent.length, greaterThan(8192));
    final document = ReadingDocument(
      id: 'hero-long-doc',
      title: '超长文章 Hero 流畅测试',
      content: hugeContent,
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );

    final navKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          navigatorKey: navKey,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => navKey.currentState!.push(
                  documentReaderRoute(
                    context,
                    document,
                    titleHeroTag: 'hero-long-doc-tag',
                  ),
                ),
                child: const Text('打开长文'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开长文'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    // Mid-flight: both destination header AND first-screen chunk are already
    // visible (no 520ms blank screen), while far-below chunks stay unparsed.
    expect(find.byType(FloatingDocumentHeader), findsOneWidget);
    expect(find.byType(ChunkedMarkdownView), findsOneWidget);
    final chunked = tester.widget<ChunkedMarkdownView>(
      find.byType(ChunkedMarkdownView),
    );
    expect(chunked.chunkDocument.chunks.length, greaterThan(6));
    final mountedChunkBodies = find.byType(MarkdownBody).evaluate().length;
    expect(mountedChunkBodies, greaterThan(0));
    expect(mountedChunkBodies, lessThan(chunked.chunkDocument.chunks.length));
    expect(find.text('第 1 节'), findsOneWidget);
    expect(find.text('第 120 节'), findsNothing);

    await tester.pumpAndSettle();
    expect(find.byType(ChunkedMarkdownView), findsOneWidget);
  });

  testWidgets('带有已读位置的文章在路由转场中即通过双向锚点直达已读分块，不排版已读位置之前的内容', (
    tester,
  ) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final content = List.generate(
      100,
      (i) => '## 第 ${i + 1} 节\n\n这是带有已读位置的测试段落内容，用于验证双向锚点直达已读位置而不阻塞标题飞行。',
    ).join('\n\n');
    final document = ReadingDocument(
      id: 'hero-resumed-doc',
      title: '续读文章 Hero 流畅测试',
      content: content,
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await ReadingProgressService.instance.save(
      document.id,
      const ReadingProgress(
        offset: 1200,
        extent: 2000,
        layout: 'previous-layout',
        textScale: 1.0,
        savedFraction: 0.65,
      ),
    );

    final navKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          navigatorKey: navKey,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => navKey.currentState!.push(
                  documentReaderRoute(
                    context,
                    document,
                    titleHeroTag: 'hero-resumed-doc-tag',
                  ),
                ),
                child: const Text('打开续读文章'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开续读文章'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    // Mid-flight: article is ALREADY visible at the restored middle chunk,
    // while chunk 0 (top of the article) was never parsed or laid out!
    expect(find.byType(FloatingDocumentHeader), findsOneWidget);
    expect(find.byType(ChunkedMarkdownView), findsOneWidget);
    final state = tester.state<ChunkedMarkdownViewState>(
      find.byType(ChunkedMarkdownView),
    );
    expect(state.anchorIndex, greaterThan(0));
    expect(find.text('第 1 节'), findsNothing);

    await tester.pumpAndSettle();
    final anchor = state.captureAnchor();
    expect(anchor, isNotNull);
    expect(anchor!.sectionIndex, equals(state.anchorIndex));
    expect(anchor.fraction, greaterThan(0.45));
  });

  testWidgets('ReaderOverlayToneSampler 在浮层隐藏时停止采样，重新显示后再恢复', (tester) async {
    final visible = ValueNotifier<bool>(false);
    addTearDown(visible.dispose);
    var callbacks = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderOverlayToneSampler(
          backgroundColor: Colors.white,
          enabledListenable: visible,
          topSampleY: 40,
          bottomSampleY: 550,
          onChanged: (_) => callbacks++,
          child: const ColoredBox(color: Colors.black),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
    expect(callbacks, 0);

    visible.value = true;
    await tester.pump(const Duration(milliseconds: 120));
    for (var attempt = 0; attempt < 10 && callbacks == 0; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump();
    }
    expect(callbacks, greaterThan(0));
  });

  testWidgets('操作组响应点按和滑动选项，拖出取消', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final triggered = <String>[];

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  MoyueGlassActionGroup(
                    actions: [
                      MoyueGlassGroupAction(
                        key: const ValueKey('slot-a'),
                        icon: const Icon(Icons.looks_one_rounded),
                        semanticLabel: 'A',
                        onPressed: () => triggered.add('A'),
                      ),
                      MoyueGlassGroupAction(
                        key: const ValueKey('slot-b'),
                        icon: const Icon(Icons.looks_two_rounded),
                        semanticLabel: 'B',
                        onPressed: null,
                      ),
                      MoyueGlassGroupAction(
                        key: const ValueKey('slot-c'),
                        icon: const Icon(Icons.looks_3_rounded),
                        semanticLabel: 'C',
                        onPressed: () => triggered.add('C'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  MoyueGlassTitlePill(
                    key: const ValueKey('tappable-title-pill'),
                    title: '可点击标题',
                    onTap: () => triggered.add('TITLE'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('slot-a')));
    await tester.pumpAndSettle();
    expect(triggered, ['A']);

    // 按住槽位 A 滑过禁用槽位 B 到槽位 C 松手，应触发 C 且不重复触发 A
    final slotACenter = tester.getCenter(find.byKey(const ValueKey('slot-a')));
    final slotCCenter = tester.getCenter(find.byKey(const ValueKey('slot-c')));
    final gesture = await tester.startGesture(slotACenter);
    await tester.pump(const Duration(milliseconds: 60));
    await gesture.moveTo(slotCCenter);
    await tester.pump(const Duration(milliseconds: 80));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(triggered, ['A', 'C']);

    // 拖出胶囊垂直容差范围松手，取消触发
    final cancelGesture = await tester.startGesture(slotACenter);
    await tester.pump(const Duration(milliseconds: 50));
    await cancelGesture.moveTo(slotACenter + const Offset(0, 120));
    await tester.pump(const Duration(milliseconds: 50));
    await cancelGesture.up();
    await tester.pumpAndSettle();
    expect(triggered, ['A', 'C']);

    // 点击可交互标题胶囊
    await tester.tap(find.byKey(const ValueKey('tappable-title-pill')));
    await tester.pumpAndSettle();
    expect(triggered, ['A', 'C', 'TITLE']);
  });

  testWidgets('编辑工具栏支持取消插入表格、代码和公式，并可保存链接', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: DocumentEditorPage()),
      ),
    );
    await tester.pumpAndSettle();

    final bodyField = find.byKey(const ValueKey('editor-body-min-height'));
    await tester.tap(bodyField);
    await tester.pumpAndSettle();

    Future<void> expectActionSheetForToolbarIcon(IconData icon) async {
      final target = find.byIcon(icon);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
      final sheet = find.byKey(const ValueKey('editor-fields-action-sheet'));
      expect(sheet, findsOneWidget);
      await tester.tap(find.descendant(of: sheet, matching: find.text('取消')));
      await tester.pumpAndSettle();
    }

    await expectActionSheetForToolbarIcon(Icons.data_object);
    await expectActionSheetForToolbarIcon(Icons.table_chart_outlined);
    await expectActionSheetForToolbarIcon(Icons.functions);

    // 验证「链接」通过 Action Sheet 写入正文
    final linkIcon = find.byIcon(Icons.link_rounded);
    await tester.ensureVisible(linkIcon);
    await tester.pumpAndSettle();
    await tester.tap(linkIcon);
    await tester.pumpAndSettle();
    final linkSheet = find.byKey(const ValueKey('editor-fields-action-sheet'));
    final linkFields = find.descendant(
      of: linkSheet,
      matching: find.byType(TextField),
    );
    expect(linkFields, findsNWidgets(2));
    await tester.enterText(linkFields.first, '墨阅');
    await tester.enterText(linkFields.last, 'https://moyue.app');
    await tester.tap(find.descendant(of: linkSheet, matching: find.text('保存')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    final editor =
        tester.widget<TextField>(bodyField).controller!
            as LiveMarkdownController;
    expect(editor.source.text, contains('[墨阅](https://moyue.app)'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}

Offset _chromeSlide(WidgetTester tester, String key) => tester
    .widget<SlideTransition>(
      find
          .descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(SlideTransition),
          )
          .first,
    )
    .position
    .value;
