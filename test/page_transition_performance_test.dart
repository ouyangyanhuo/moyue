import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/features/reader/document/document_reader_page.dart';
import 'package:moyue_application/features/reader/shared/reader_overlay_tone_sampler.dart';
import 'package:moyue_application/features/rss/rss_article_reader_page.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:moyue_application/widgets/floating_page_shell.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/widgets/scrolling_title.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets('背景取色仅更新浮动控件，不重建 Markdown 正文', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DocumentReaderPage(
          document: ReadingDocument(
            id: 'tone-rebuild-regression',
            title: 'Document',
            content: '# Heading\n\nText with **formatting**.',
            kind: DocumentKind.markdown,
            updatedAt: DateTime(2026),
          ),
        ),
      ),
    );
    await tester.pump();
    final markdown = tester.widget<Markdown>(find.byType(Markdown));
    final sampler = tester.widget<ReaderOverlayToneSampler>(
      find.byType(ReaderOverlayToneSampler),
    );
    for (final brightness in [Brightness.dark, Brightness.light]) {
      sampler.onChanged(ReaderOverlayTone(top: brightness, bottom: brightness));
      await tester.pump();
      expect(tester.widget<Markdown>(find.byType(Markdown)), same(markdown));
      expect(
        tester
            .widget<FloatingDocumentHeader>(find.byType(FloatingDocumentHeader))
            .foregroundColor,
        brightness == Brightness.dark ? Colors.white : Colors.black,
      );
    }
    sampler.onChanged(
      const ReaderOverlayTone(
        top: Brightness.light,
        bottom: Brightness.light,
        topLeading: Brightness.dark,
      ),
    );
    await tester.pump();
    final header = tester.widget<FloatingDocumentHeader>(
      find.byType(FloatingDocumentHeader),
    );
    expect(header.leadingForegroundColor, Colors.white);
    expect(header.titleForegroundColor, Colors.black);
    expect(tester.widget<Markdown>(find.byType(Markdown)), same(markdown));
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄带取色仍区分顶部和底部各控件背后的明暗', (tester) async {
    ReaderOverlayTone? tone;
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderOverlayToneSampler(
          backgroundColor: Colors.white,
          topSampleY: 40,
          bottomSampleY: 550,
          bottomSlotXRatios: const [0.1, 0.4],
          onChanged: (value) => tone = value,
          child: const Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                width: 140,
                height: 90,
                child: ColoredBox(color: Colors.black),
              ),
              Positioned(
                left: 260,
                bottom: 0,
                width: 120,
                height: 100,
                child: ColoredBox(color: Colors.black),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    for (var attempt = 0; attempt < 10 && tone == null; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(tone?.topLeading, Brightness.dark);
    expect(tone?.topTitle, Brightness.light);
    expect(tone?.topAction, Brightness.light);
    expect(tone?.bottomSlots, [Brightness.light, Brightness.dark]);
  });

  testWidgets('隐藏页面停止滚动标题的 ticker 和等待计时，恢复后继续', (tester) async {
    Widget app(bool enabled) => MaterialApp(
      home: Scaffold(
        body: TickerMode(
          enabled: enabled,
          child: const SizedBox(
            width: 100,
            child: ScrollingTitle(
              'A very long document name that needs to scroll across the page',
              autoScroll: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(app(true));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump(const Duration(milliseconds: 200));
    final controller = tester
        .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
        .controller!;
    expect(controller.offset, greaterThan(0));
    await tester.pumpWidget(app(false));
    final stopped = controller.offset;
    await tester.pump(const Duration(seconds: 2));
    expect(controller.offset, stopped);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pumpWidget(app(true));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump(const Duration(milliseconds: 200));
    expect(controller.offset, greaterThan(stopped));
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('路由动画复用页面子树并保留实时渲染配置', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: const Scaffold(body: Text('Home')),
      ),
    );
    var builds = 0;
    final route = MoyueMaterialPageRoute<void>(
      reduceMotion: false,
      inkMode: false,
      allowSnapshotting: false,
      builder: (_) {
        builds++;
        return const Scaffold(body: Text('Reader'));
      },
    );
    navigator.currentState!.push(route);
    await tester.pump();
    final firstBuilds = builds;
    for (var frame = 0; frame < 20; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(builds, firstBuilds);
    expect(route.allowSnapshotting, isFalse);
    expect(
      find.ancestor(
        of: find.text('Reader'),
        matching: find.byType(RepaintBoundary),
      ),
      findsWidgets,
    );
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('列表态 ScrollingTitle 走零 ShaderMask 快路径，仅在交互时进入跑马灯', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 90,
              child: ScrollingTitle('这是一个明显超出容器宽度的超长文档标题名称.md'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(ShaderMask), findsNothing);
    expect(find.byType(SingleChildScrollView), findsNothing);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(300, 300));
    await mouse.moveTo(const Offset(20, 10));
    await tester.pump();

    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(find.byKey(const ValueKey('scrolling-title-edge-fade')), findsOneWidget);

    await mouse.moveTo(const Offset(300, 300));
    await tester.pump();
    await mouse.removePointer();

    expect(find.byType(ShaderMask), findsNothing);
    expect(find.byType(SingleChildScrollView), findsNothing);
  });

  testWidgets('高不透明度玻璃模式下 ReaderOverlayToneSampler 自动跳过 GPU 回读', (
    tester,
  ) async {
    final display = MoyueDisplayPreferences()..setGlassOpacity(0.75);
    addTearDown(display.dispose);
    var calls = 0;

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: ReaderOverlayToneSampler(
            backgroundColor: Colors.white,
            topSampleY: 40,
            bottomSampleY: 550,
            onChanged: (_) => calls++,
            child: const ColoredBox(color: Colors.black),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();

    expect(calls, 0);
  });

  testWidgets('FloatingPageShell 顶栏按钮使用 prism.LiquidGlass 且不被 Opacity 截断', (
    tester,
  ) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: FloatingPageShell(
            searchHint: '搜索',
            onSearch: (_) {},
            trailing: MoyueGlassIconButton(
              icon: const Icon(Icons.delete_rounded),
              onPressed: () {},
              semanticLabel: '删除',
            ),
            child: const CustomScrollView(
              slivers: [
                SliverToBoxAdapter(child: SizedBox(height: 1200)),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final shell = find.byType(FloatingPageShell);
    final buttons = find.descendant(
      of: shell,
      matching: find.byType(MoyueGlassIconButton),
    );
    expect(buttons, findsNWidgets(2));
    expect(
      find.descendant(of: shell, matching: find.byType(prism.LiquidGlass)),
      findsNWidgets(2),
    );
    // Ensure no raw Opacity sits between the shell and the glass buttons.
    expect(
      find.descendant(of: shell, matching: find.byType(Opacity)),
      findsNothing,
    );
  });

  testWidgets('长 RSS 文章按视口懒加载，首帧不提前构建末尾段落', (tester) async {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final longHtml = List.generate(
      90,
      (i) => '<p>RSS 懒加载验证段落 #$i：这里有足够长的正文内容以便撑开多屏滚动高度，检验虚拟化是否生效。</p>',
    ).join('\n');
    final article = FeedArticle(
      id: 'rss-lazy-article',
      sourceId: 'src-1',
      sourceTitle: '测试源',
      title: '超长 RSS 懒加载文章',
      summary: '文章摘要',
      contentHtml: longHtml,
      link: null,
      publishedAt: DateTime(2026),
    );

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: RssArticleReaderPage(article: article),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('RSS 懒加载验证段落 #0'), findsOneWidget);
    expect(find.textContaining('RSS 懒加载验证段落 #89'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
