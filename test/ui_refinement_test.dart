import 'package:material_ui/material_ui.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_markdown_style.dart';
import 'package:moyue_application/core/files/sample_document.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/features/editor/document_editor_page.dart';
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
import 'package:moyue_application/widgets/moyue_alert_dialog.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/widgets/moyue_glass_title_pill.dart';
import 'package:moyue_application/widgets/paper_list_selection.dart';
import 'package:moyue_application/widgets/reader_top_edge_scrim.dart';
import 'package:moyue_application/widgets/scrolling_title.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('短提示弹窗整体上移并水平居中，手机两侧留 18，宽屏限制行宽', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final (width, brightness, ink) in [
      (375.0, Brightness.light, false),
      (390.0, Brightness.dark, false),
      (320.0, Brightness.light, true),
      (1024.0, Brightness.light, false),
    ]) {
      final height = width == 320 ? 480.0 : 800.0;
      tester.view.physicalSize = Size(width, height);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildMoyueTheme(
            inkMode: ink,
            brightness: brightness,
            seedColor: MoyuePalette.moss,
            fontFamily: MoyueFontFamily.system,
          ),
          home: moyueAlertDialog(
            title: const Text('提示'),
            content: const Text('确认删除？'),
            actions: [
              TextButton(onPressed: () {}, child: const Text('取消')),
              FilledButton(onPressed: () {}, child: const Text('删除')),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final card = find.byWidgetPredicate(
        (w) => w is Material && w.type == MaterialType.card,
      );
      final bounds = tester.getRect(card);
      expect(bounds.center.dx, width / 2);
      final lift = height / 2 - bounds.center.dy;
      expect(lift, closeTo((height - 48 - bounds.height) * 0.06, 0.01));
      expect(bounds.top, greaterThanOrEqualTo(24));
      if (width < 420) {
        expect(bounds.left, 18);
      } else {
        expect(bounds.width, lessThanOrEqualTo(560));
      }
      final button = tester.getRect(find.byType(FilledButton));
      expect(button.right, bounds.right - 20);
      final title = tester.getRect(find.text('提示'));
      final body = tester.getRect(find.text('确认删除？'));
      expect(title.top - bounds.top, 24);
      expect(title.left - bounds.left, 20);
      expect(body.top - title.bottom, 10);
      expect(body.left - bounds.left, 20);
      expect(bounds.right - body.right, 20);
      expect(button.top - body.bottom, 32);
      expect(bounds.bottom - button.bottom, 12);
    }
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

  testWidgets('空书库提供一键打开示例文档入口，并去掉旧版标语副标题', (tester) async {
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
    expect(find.text('打开示例文档'), findsOneWidget);
    expect(find.text('本地文档，安静阅读'), findsNothing);
    expect(MoyueSampleDocument.titleFor(const Locale('zh')), '欢迎使用墨阅');
    expect(MoyueSampleDocument.contentFor(const Locale('zh')), contains('```dart'));
    expect(MoyueSampleDocument.contentFor(const Locale('en')), contains('Welcome to Moyue'));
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

  testWidgets('多选文档使用独立浅纸面卡片样式，无边缘提示线且相邻选中项之间有明显间隔', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final docs = [
      ReadingDocument(
        id: 'sel-1',
        title: '第一篇',
        content: '# A',
        kind: DocumentKind.markdown,
        updatedAt: DateTime(2026),
      ),
      ReadingDocument(
        id: 'sel-2',
        title: '第二篇',
        content: '# B',
        kind: DocumentKind.markdown,
        updatedAt: DateTime(2026),
      ),
    ];
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: Colors.red),
          ),
          home: Scaffold(
            body: LibraryPage(documents: docs, folders: const [], loading: false),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PaperSelectionMark), findsNothing);

    await tester.longPress(find.text('第一篇'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第二篇'));
    await tester.pumpAndSettle();

    expect(find.byType(PaperSelectionMark), findsNWidgets(2));
    final firstMaterialFinder = find
        .descendant(
          of: find.byType(PaperSelectableRow).at(0),
          matching: find.byType(Material),
        )
        .first;
    final secondMaterialFinder = find
        .descendant(
          of: find.byType(PaperSelectableRow).at(1),
          matching: find.byType(Material),
        )
        .first;
    final selectedRowMaterial = tester.widget<Material>(firstMaterialFinder);
    final scheme = Theme.of(tester.element(find.text('第一篇'))).colorScheme;
    expect(selectedRowMaterial.color, isNot(scheme.primaryContainer));
    expect(selectedRowMaterial.color, scheme.surfaceContainerLowest);

    final firstRect = tester.getRect(firstMaterialFinder);
    final secondRect = tester.getRect(secondMaterialFinder);
    expect(secondRect.top - firstRect.bottom, greaterThanOrEqualTo(6));
  });

  testWidgets('Markdown 引用块在普通模式与墨模式下均无左侧粗竖线', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    BoxDecoration? paperDecoration;
    BoxDecoration? inkDecoration;

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              paperDecoration =
                  buildMoyueMarkdownStyleSheet(context).blockquoteDecoration
                      as BoxDecoration?;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(paperDecoration, isNotNull);
    final paperBorder = paperDecoration!.border! as Border;
    expect(paperBorder.left, paperBorder.right);
    expect(paperBorder.left, paperBorder.top);
    expect(paperBorder.left.width, lessThanOrEqualTo(1.0));

    await display.setMode(ReadingDisplayMode.ink);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          theme: buildMoyueTheme(
            inkMode: true,
            brightness: Brightness.light,
            seedColor: MoyuePalette.moss,
            fontFamily: MoyueFontFamily.ink,
          ),
          home: Builder(
            builder: (context) {
              inkDecoration =
                  buildMoyueMarkdownStyleSheet(context).blockquoteDecoration
                      as BoxDecoration?;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(inkDecoration, isNotNull);
    final inkBorder = inkDecoration!.border! as Border;
    expect(inkBorder.left, BorderSide.none);
    expect(inkBorder.right, BorderSide.none);
    expect(inkBorder.top.width, greaterThan(0));
    expect(inkBorder.bottom.width, greaterThan(0));
  });

  testWidgets('阅读器顶部标题栏与底部工具栏各按钮按各自背景明暗独立渲染前景色', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final document = ReadingDocument(
      id: 'tone-doc',
      title: '独立按钮配色测试',
      content: '# 标题\n\n正文内容。',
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

    final sampler = tester.widget<ReaderOverlayToneSampler>(
      find.byType(ReaderOverlayToneSampler),
    );
    sampler.onChanged(
      const ReaderOverlayTone(
        top: Brightness.light,
        bottom: Brightness.light,
        topLeading: Brightness.dark,
        topTitle: Brightness.light,
        topAction: Brightness.dark,
        bottomSlots: [
          Brightness.dark,
          Brightness.light,
          Brightness.dark,
          Brightness.light,
        ],
      ),
    );
    await tester.pump();

    final header = tester.widget<FloatingDocumentHeader>(
      find.byType(FloatingDocumentHeader),
    );
    expect(header.leadingForegroundColor, Colors.white);
    expect(header.titleForegroundColor, Colors.black);
    expect(header.actionForegroundColor, Colors.white);

    final headerButtons = tester
        .widgetList<MoyueGlassIconButton>(
          find.descendant(
            of: find.byType(FloatingDocumentHeader),
            matching: find.byType(MoyueGlassIconButton),
          ),
        )
        .toList();
    expect(headerButtons[0].foregroundColor, Colors.white);
    expect(headerButtons[1].foregroundColor, Colors.white);
    final titlePill = tester.widget<MoyueGlassTitlePill>(
      find.descendant(
        of: find.byType(FloatingDocumentHeader),
        matching: find.byType(MoyueGlassTitlePill),
      ),
    );
    expect(titlePill.foregroundColor, Colors.black);

    final toolbarGroup = tester.widget<MoyueGlassActionGroup>(
      find.descendant(
        of: find.byKey(const ValueKey('reader-chrome-toolbar')),
        matching: find.byType(MoyueGlassActionGroup),
      ),
    );
    expect(toolbarGroup.actions, hasLength(4));
    expect(toolbarGroup.actions[0].foregroundColor, Colors.white);
    expect(toolbarGroup.actions[1].foregroundColor, Colors.black);
    expect(toolbarGroup.actions[2].foregroundColor, Colors.white);
    expect(toolbarGroup.actions[3].foregroundColor, Colors.black);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('reader-chrome-toolbar')),
        matching: find.byType(prism.LiquidGlass),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('reader-chrome-toolbar')),
        matching: find.byType(prism.ElasticPress),
      ),
      findsOneWidget,
    );
  });

  testWidgets('阅读首页文件夹行与文档行高度完全一致', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final folder = LibraryFolder(
      id: 'folder-1',
      name: '技术笔记',
      updatedAt: DateTime(2026, 12, 1, 10, 0),
      documents: [
        ReadingDocument(
          id: 'in-folder-1',
          title: '内部文档',
          content: '# 内部',
          kind: DocumentKind.markdown,
          updatedAt: DateTime(2026, 12, 1, 10, 0),
          folderId: 'folder-1',
        ),
      ],
    );
    final doc = ReadingDocument(
      id: 'root-doc-1',
      title: '欢迎使用墨阅',
      content: '# 欢迎',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026, 12, 1, 12, 0),
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: Scaffold(
            body: LibraryPage(
              documents: [doc],
              folders: [folder],
              loading: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final rows = find.byType(PaperSelectableRow);
    expect(rows, findsNWidgets(2));
    final folderSize = tester.getSize(rows.at(0));
    final docSize = tester.getSize(rows.at(1));
    expect(folderSize.height, closeTo(docSize.height, 0.5));
    // Only folder has folder icon; file keeps original MD badge without left icon.
    expect(
      find.descendant(of: rows.at(0), matching: find.byIcon(Icons.folder_outlined)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: rows.at(1), matching: find.byIcon(Icons.folder_outlined)),
      findsNothing,
    );
    expect(find.descendant(of: rows.at(1), matching: find.text('MD')), findsOneWidget);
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

  testWidgets('超长标题启用动态边缘羽化遮罩且短标题不加遮罩', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SizedBox(
                width: 120,
                child: ScrollingTitle('这是一个明显超过顶部玻璃胶囊宽度的超长文章标题名称', autoScroll: true),
              ),
              SizedBox(
                width: 240,
                child: ScrollingTitle('短标题', autoScroll: true),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('scrolling-title-edge-fade')), findsOneWidget);
    // Ghost copy uses CustomPaint so find.text only matches once.
    expect(find.text('这是一个明显超过顶部玻璃胶囊宽度的超长文章标题名称'), findsOneWidget);
    expect(find.text('短标题'), findsOneWidget);
  });

  testWidgets('轻微下滑不误收顶栏，下滑超过阈值才隐藏；顶部渐变遮罩在沉浸态常驻且墨模式不渲染', (tester) async {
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

    expect(find.byType(ReaderTopEdgeScrim), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-top-edge-scrim')), findsOneWidget);

    final docScrollable = find.byKey(
      const ValueKey('reader-immersive-tap-area'),
    );
    // Small 48px nudge must NOT collapse the header/toolbar.
    await tester.drag(docScrollable, const Offset(0, -48));
    await tester.pumpAndSettle();
    expect(_chromeSlide(tester, 'reader-chrome-header'), Offset.zero);
    expect(_chromeSlide(tester, 'reader-chrome-toolbar'), Offset.zero);

    // Deliberate downward drag (> 108px) collapses chrome while keeping scrim.
    await tester.drag(docScrollable, const Offset(0, -240));
    await tester.pumpAndSettle();
    expect(_chromeSlide(tester, 'reader-chrome-header').dy, lessThan(0));
    expect(find.byType(ReaderTopEdgeScrim), findsOneWidget);

    // Ink Mode disables the translucent top scrim.
    await display.setMode(ReadingDisplayMode.ink);
    await tester.pumpAndSettle();
    expect(find.byType(ReaderTopEdgeScrim), findsNothing);
  });

  test('ReaderTopEdgeScrim 在浅色与深色模式下都与页面底色形成可见渐变过渡', () {
    const lightSurface = Color(0xFFECEEE7);
    const darkSurface = Color(0xFF171A18);

    final lightScrim = ReaderTopEdgeScrim.resolveScrimColor(lightSurface);
    final darkScrim = ReaderTopEdgeScrim.resolveScrimColor(darkSurface);

    expect(lightScrim, isNot(equals(lightSurface)));
    expect(lightScrim.computeLuminance(), greaterThan(lightSurface.computeLuminance()));

    expect(darkScrim, isNot(equals(darkSurface)));
    expect(darkScrim.computeLuminance(), lessThan(darkSurface.computeLuminance()));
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

  testWidgets('Markdown/HTML 阅读器左下角工具与 Markdown 编辑器右上角工具各自合并为单个玻璃胶囊', (
    tester,
  ) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    // 1. HTML 阅读器左下角工具合并为单个 MoyueGlassActionGroup 胶囊
    final htmlDoc = ReadingDocument(
      id: 'html-grouped-toolbar',
      title: '网页文稿',
      content: '<h1>标题</h1><p>正文</p>',
      kind: DocumentKind.html,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DocumentReaderPage(
            document: htmlDoc,
            initialProgress: Future.value(null),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final readerPillFinder = find.byKey(const ValueKey('reader-toolbar-pill'));
    expect(readerPillFinder, findsOneWidget);
    expect(
      find.descendant(
        of: readerPillFinder,
        matching: find.byType(prism.LiquidGlass),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: readerPillFinder,
        matching: find.byType(prism.ElasticPress),
      ),
      findsOneWidget,
    );
    expect(
      tester.widget<MoyueGlassActionGroup>(readerPillFinder).actions,
      hasLength(4),
    );

    // 2. Markdown 编辑器右上角工具合并为单个 MoyueGlassActionGroup 胶囊（与左侧返回键同高 44px）
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DocumentEditorPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final editorPillFinder = find.byKey(
      const ValueKey('editor-top-actions-pill'),
    );
    expect(editorPillFinder, findsOneWidget);
    expect(
      find.descendant(
        of: editorPillFinder,
        matching: find.byType(prism.LiquidGlass),
      ),
      findsOneWidget,
    );
    final editorGroup = tester.widget<MoyueGlassActionGroup>(editorPillFinder);
    expect(editorGroup.actions, hasLength(5));
    expect(tester.getRect(editorPillFinder).height, 44.0);
    // 顶部只剩左侧返回键为独立圆形玻璃按钮
    expect(find.byType(MoyueGlassIconButton), findsOneWidget);
  });

  testWidgets('液态玻璃胶囊支持触点发光、滑动切键与拖出取消，墨水模式保持静止克制', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final triggered = <String>[];

    Widget buildHarness({required bool inkMode}) {
      return DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          theme: buildMoyueTheme(
            brightness: Brightness.light,
            inkMode: inkMode,
            seedColor: MoyuePalette.moss,
            fontFamily: MoyueFontFamily.system,
          ),
          home: Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  MoyueGlassActionGroup(
                    key: const ValueKey('liquid-test-pill'),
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
      );
    }

    await tester.pumpWidget(buildHarness(inkMode: false));
    await tester.pumpAndSettle();

    final elastic = tester.widget<prism.ElasticPress>(
      find.descendant(
        of: find.byKey(const ValueKey('liquid-test-pill')),
        matching: find.byType(prism.ElasticPress),
      ),
    );
    expect(elastic.enabled, isTrue);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('liquid-test-pill')),
        matching: find.byType(prism.LiquidGlass),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('tappable-title-pill')),
        matching: find.byType(prism.LiquidGlass),
      ),
      findsOneWidget,
    );

    // 1. 直接点击槽位 A
    await tester.tap(find.byKey(const ValueKey('slot-a')));
    await tester.pumpAndSettle();
    expect(triggered, ['A']);

    // 2. 按住槽位 A 滑过禁用槽位 B 到槽位 C 松手，应触发 C 且不重复触发 A
    final slotACenter = tester.getCenter(find.byKey(const ValueKey('slot-a')));
    final slotCCenter = tester.getCenter(find.byKey(const ValueKey('slot-c')));
    final gesture = await tester.startGesture(slotACenter);
    await tester.pump(const Duration(milliseconds: 60));
    await gesture.moveTo(slotCCenter);
    await tester.pump(const Duration(milliseconds: 80));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(triggered, ['A', 'C']);

    // 3. 拖出胶囊垂直容差范围松手，取消触发
    final cancelGesture = await tester.startGesture(slotACenter);
    await tester.pump(const Duration(milliseconds: 50));
    await cancelGesture.moveTo(slotACenter + const Offset(0, 120));
    await tester.pump(const Duration(milliseconds: 50));
    await cancelGesture.up();
    await tester.pumpAndSettle();
    expect(triggered, ['A', 'C']);

    // 4. 点击可交互标题胶囊
    await tester.tap(find.byKey(const ValueKey('tappable-title-pill')));
    await tester.pumpAndSettle();
    expect(triggered, ['A', 'C', 'TITLE']);

    // 5. 墨水模式下不使用 prism.LiquidGlass / prism.ElasticPress
    await tester.pumpWidget(buildHarness(inkMode: true));
    await tester.pumpAndSettle();
    expect(find.byType(prism.LiquidGlass), findsNothing);
    expect(find.byType(prism.ElasticPress), findsNothing);
  });

  testWidgets(
    'Markdown 编辑器列表缩进浮窗使用液态玻璃，链接/表格/代码块/数学公式通过常驻栏弹出 Action Sheet',
    (tester) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);

      Widget buildEditor({bool inkMode = false}) => DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildMoyueTheme(
            brightness: Brightness.light,
            inkMode: inkMode,
            seedColor: MoyuePalette.moss,
            fontFamily: MoyueFontFamily.system,
          ),
          home: DocumentEditorPage(
            key: ValueKey('editor-toolbar-test-$inkMode'),
          ),
        ),
      );

      await tester.pumpWidget(buildEditor());
      await tester.pumpAndSettle();

      final bodyField = find.byKey(const ValueKey('editor-body-min-height'));
      await tester.tap(bodyField);
      await tester.pumpAndSettle();

      // 1. 输入 / 不再弹出斜杠菜单，列表缩进浮窗在非列表行保持隐藏
      await tester.enterText(bodyField, '/');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('editor-glass-list-indent-pill')),
        findsNothing,
      );

      // 2. 光标进入列表后，在常驻工具栏上方弹出独立 Liquid Glass 列表缩进胶囊
      await tester.enterText(bodyField, '- 列表项');
      await tester.pumpAndSettle();
      final glassIndentFinder = find.byKey(
        const ValueKey('editor-glass-list-indent-pill'),
      );
      expect(glassIndentFinder, findsOneWidget);
      expect(
        find.descendant(
          of: glassIndentFinder,
          matching: find.byType(prism.LiquidGlass),
        ),
        findsOneWidget,
      );

      // 3. 从常驻工具栏点击「代码块 / 表格 / 数学公式 / 链接」，均弹出 Action Sheet
      await tester.enterText(bodyField, '');
      await tester.pumpAndSettle();
      Future<void> expectActionSheetForToolbarIcon(IconData icon) async {
        final target = find.byIcon(icon);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        final sheet = find.byKey(const ValueKey('editor-fields-action-sheet'));
        expect(sheet, findsOneWidget);
        expect(
          find.byKey(const ValueKey('editor-fields-sheet-handle')),
          findsOneWidget,
        );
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
      expect(
        tester.widget<TextField>(bodyField).controller!.text,
        contains('墨阅'),
      );

      // 4. 墨水模式下列表缩进浮窗回退为平面边框条，不使用 GlassContainer
      display.setMode(ReadingDisplayMode.ink);
      await tester.pumpWidget(buildEditor(inkMode: true));
      await tester.pump(const Duration(milliseconds: 320));
      await tester.tap(bodyField);
      await tester.pump();
      await tester.enterText(bodyField, '- 墨水列表');
      await tester.pump();
      expect(
        find.byKey(const ValueKey('ink-editor-list-indent-pill')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('editor-glass-list-indent-pill')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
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
