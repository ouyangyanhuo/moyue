import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/app/moyue_app.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/features/editor/document_editor_page.dart';
import 'package:moyue_application/l10n/app_localizations.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/features/reader/document/document_reader_page.dart';
import 'package:moyue_application/features/reader/shared/reader_overlay_tone_sampler.dart';
import 'package:moyue_application/features/rss/rss_article_reader_page.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/widgets/expandable_glass_search.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:moyue_application/widgets/moyue_floating_glass_motion.dart';
import 'package:moyue_application/widgets/moyue_glass_slider.dart';
import 'package:moyue_application/widgets/moyue_glass_strip.dart';
import 'package:moyue_application/widgets/moyue_glass_action_group.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/widgets/scrolling_title.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  Future<MoyueDisplayPreferences> pumpGlass(
    WidgetTester tester,
    Widget child, {
    bool fusion = false,
  }) async {
    final display = MoyueDisplayPreferences()..setGlassFusion(fusion);
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (_, child) => MoyuePrismHost(inkMode: false, child: child!),
          home: Scaffold(body: Center(child: child)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final host = tester.element(find.byType(prism.LiquidGlassHost));
    expect(
      prism.LiquidGlassScope.qualityOf(host),
      prism.LiquidGlassQuality.ultra,
    );
    return display;
  }

  testWidgets('切换融合后多选按钮仍响应各自的点击', (tester) async {
    final taps = <int>[];
    final display = await pumpGlass(
      tester,
      MoyueGlassStrip(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 4; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              MoyueGlassIconButton(
                icon: const Icon(Icons.share),
                semanticLabel: 'item$i',
                onPressed: () => taps.add(i),
              ),
            ],
          ],
        ),
      ),
    );
    for (final fusion in [true, false]) {
      display.setGlassFusion(fusion);
      await tester.pumpAndSettle();
      for (var i = 0; i < 4; i++) {
        await tester.tap(find.byType(MoyueGlassIconButton).at(i));
        await tester.pumpAndSettle();
      }
    }
    expect(taps, [0, 1, 2, 3, 0, 1, 2, 3]);
  });

  testWidgets('搜索展开复用采样，融合开关不打断输入或左右布局', (tester) async {
    for (final left in [false, true]) {
      var query = '';
      final display = await pumpGlass(
        tester,
        ExpandableGlassSearch(
          expandRight: left,
          hintText: 'Search',
          onChanged: (text) => query = text,
        ),
        fusion: left,
      );
      await tester.tap(find.byKey(const ValueKey('round-search-button')));
      var shots = 0;
      for (var i = 0; i < 50; i++) {
        final before = prism.LiquidGlassDebug.captures;
        await tester.pump(const Duration(microseconds: 8333));
        if (prism.LiquidGlassDebug.captures != before) {
          shots += prism.LiquidGlassDebug.lastCapture!.snapshots;
        }
      }
      expect(shots, lessThanOrEqualTo(5));
      await tester.enterText(find.byType(TextField), 'reader');
      display.setGlassFusion(!left);
      await tester.pumpAndSettle();
      expect(find.text('reader'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
        isTrue,
      );
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(query, isEmpty);
      expect(find.byType(TextField), findsNothing);
    }
  });

  testWidgets('滑杆连续拖动更新数值，抬起后仅提交一次，不重拍轨道', (tester) async {
    var starts = 0;
    final changes = <double>[];
    final ends = <double>[];
    await pumpGlass(
      tester,
      SizedBox(
        width: 320,
        child: MoyueGlassSlider(
          value: 0.05,
          onChangeStart: (_) => starts++,
          onChanged: changes.add,
          onChangeEnd: ends.add,
        ),
      ),
    );
    final start = tester.getRect(find.byType(MoyueGlassSlider)).centerLeft;
    final drag = await tester.startGesture(start + const Offset(22, 0));
    await drag.moveBy(const Offset(30, 0));
    await tester.pumpAndSettle();
    final before = prism.LiquidGlassDebug.atlasRecorders;
    for (var i = 0; i < 48; i++) {
      await drag.moveTo(start + Offset(55 + i * 5, 0));
      await tester.pump(const Duration(microseconds: 8333));
    }
    expect(prism.LiquidGlassDebug.atlasRecorders, before);
    expect(changes.last, greaterThan(0.9));
    expect(starts, 1);
    expect(ends, isEmpty);
    await drag.up();
    await tester.pumpAndSettle();
    expect(ends, [changes.last]);

    // 播放器退出全屏时，滑杆可能在手指松开前卸载。
    final interrupted = await tester.startGesture(start + const Offset(22, 0));
    await interrupted.moveBy(const Offset(100, 0));
    await tester.pump();
    expect(starts, 2);
    await tester.pumpWidget(const SizedBox.shrink());
    await interrupted.up();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('阅读浮层回到原位后释放移动期间的额外采样高度', (tester) async {
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    await pumpGlass(
      tester,
      ValueListenableBuilder<bool>(
        valueListenable: visible,
        child: MoyueGlassIconButton(
          icon: const Icon(Icons.edit),
          semanticLabel: 'edit',
          onPressed: () {},
        ),
        builder: (_, show, child) => MoyueFloatingGlassMotion(
          visible: show,
          hiddenOffset: const Offset(0, -1.5),
          duration: const Duration(milliseconds: 300),
          child: child!,
        ),
      ),
    );
    final initial = prism.LiquidGlassDebug.lastCapture!.panes.single.slot;
    visible.value = false;
    await tester.pumpAndSettle();
    expect(prism.LiquidGlassDebug.lastCapture!.panes, isEmpty);
    visible.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    final moving = prism.LiquidGlassDebug.lastCapture!.panes.single.slot;
    expect(moving.height, greaterThan(initial.height));
    await tester.pumpAndSettle();
    expect(prism.LiquidGlassDebug.lastCapture!.panes.single.slot, initial);
  });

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
        child: MaterialApp(home: RssArticleReaderPage(article: article)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('RSS 懒加载验证段落 #0'), findsOneWidget);
    expect(find.textContaining('RSS 懒加载验证段落 #89'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final vertical in [false, true]) {
    testWidgets('${vertical ? "竖向" : "横向"} Dock 连续拖动不重拍，松手切页，取消保留当前页', (
      tester,
    ) async {
      tester.view.physicalSize = vertical
          ? const Size(1280, 800)
          : const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final display = MoyueDisplayPreferences()..setGlassFusion(!vertical);
      addTearDown(display.dispose);
      await tester.pumpWidget(
        MoyueApp(
          display: display,
          initialLibrary: const MoyueLibrarySnapshot(),
        ),
      );
      await tester.pumpAndSettle();

      final dock = find.byKey(
        ValueKey(
          vertical
              ? 'moyue-vertical-glass-tab-pill'
              : 'moyue-glass-bottom-dock',
        ),
      );
      Finder icon(IconData data) =>
          find.descendant(of: dock, matching: find.byIcon(data));
      final start = tester.getCenter(icon(Icons.menu_book_rounded));
      final middle = tester.getCenter(icon(Icons.rss_feed_outlined));
      final end = tester.getCenter(icon(Icons.tune_outlined));
      const frame = Duration(microseconds: 8333);
      final gesture = await tester.startGesture(start);
      await tester.pumpAndSettle();
      final captures = prism.LiquidGlassDebug.atlasRecorders;
      prism.LiquidGlassDebug.contrastBakes = 0;
      for (final (from, to) in [(start, end), (end, middle)]) {
        for (var i = 1; i <= 24; i++) {
          await gesture.moveTo(Offset.lerp(from, to, i / 24)!);
          await tester.pump(frame);
        }
      }
      expect(prism.LiquidGlassDebug.contrastBakes, 0);
      expect(prism.LiquidGlassDebug.atlasRecorders, captures);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(icon(Icons.rss_feed_rounded), findsOneWidget);

      final cancelled = await tester.startGesture(middle);
      await tester.pumpAndSettle();
      await cancelled.moveTo(end);
      await tester.pumpAndSettle();
      await cancelled.cancel();
      await tester.pumpAndSettle();
      expect(icon(Icons.rss_feed_rounded), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('工具栏连续拖动不重拍，拖出再返回只触发松手项', (tester) async {
    final triggered = <int>[];
    await pumpGlass(
      tester,
      SizedBox(
        width: 348,
        child: MoyueGlassActionGroup(
          expandSlots: true,
          horizontalPadding: 6,
          height: 54,
          itemWidth: 40,
          actions: [
            for (var i = 0; i < 4; i++)
              MoyueGlassGroupAction(
                key: ValueKey(i),
                icon: const Icon(Icons.book),
                semanticLabel: 'Action $i',
                label: '$i',
                onPressed: () => triggered.add(i),
              ),
          ],
        ),
      ),
    );
    Offset slot(int i) => tester.getCenter(find.byKey(ValueKey(i)));
    final start = slot(0);
    final end = slot(3);
    final gesture = await tester.startGesture(start);
    await tester.pumpAndSettle();
    const frame = Duration(microseconds: 8333);
    final captures = prism.LiquidGlassDebug.atlasRecorders;
    for (var i = 1; i <= 24; i++) {
      await gesture.moveTo(Offset.lerp(start, end, i / 24)!);
      await tester.pump(frame);
    }
    expect(prism.LiquidGlassDebug.atlasRecorders, captures);
    await gesture.moveTo(end + const Offset(0, 100));
    await tester.pump(frame);
    await tester.pump(const Duration(milliseconds: 48));
    await gesture.moveTo(start);
    await tester.pumpAndSettle();
    expect(triggered, isEmpty);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(triggered, [0]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('编辑器键盘开合期间不烘焙 contrast 或逐帧重拍图集', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);

    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    // 开启垂直走廊 hold 后，中间连续帧 0 次 contrast 烘焙且 0 次重拍图集。
    const systemChannel = MethodChannel('com.moyue.application/system');
    const eventsChannel = MethodChannel(
      'com.moyue.application/editor_keyboard',
    );
    const codec = StandardMethodCodec();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(systemChannel, (call) async {
      if (call.method == 'editorKeyboardEventsSupported') return true;
      return null;
    });
    messenger.setMockMethodCallHandler(eventsChannel, (_) async => null);
    addTearDown(() {
      messenger.setMockMethodCallHandler(systemChannel, null);
      messenger.setMockMethodCallHandler(eventsChannel, null);
    });

    Future<void> emitKeyboard(String phase, [double bottom = 0]) async {
      await messenger.handlePlatformMessage(
        eventsChannel.name,
        codec.encodeSuccessEnvelope({'phase': phase, 'bottom': bottom}),
        (_) {},
      );
    }

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              MoyuePrismHost(inkMode: false, child: child!),
          home: const DocumentEditorPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField).last);
    // 让 TextField 获焦波纹/光标初始动画稳定后再开始键盘弹起测量
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    // 键盘开始弹起首帧触发垂直走廊捕获
    await emitKeyboard('changing');
    await emitKeyboard('progress', 40);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));

    prism.LiquidGlassDebug.contrastBakes = 0;
    var keyboardSlideSnapshots = 0;
    for (final inset in const [80.0, 120.0, 160.0, 200.0, 240.0, 280.0]) {
      await emitKeyboard('progress', inset);
      await tester.pump(const Duration(milliseconds: 16));
      final cap = prism.LiquidGlassDebug.lastCapture;
      keyboardSlideSnapshots += cap?.snapshots ?? 0;
    }

    expect(prism.LiquidGlassDebug.contrastBakes, 0);
    expect(keyboardSlideSnapshots, 0);
    await emitKeyboard('settled', 280);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('融合时文件夹顶栏重命名、新增和返回各自响应', (tester) async {
    final taps = <String>[];
    await pumpGlass(
      tester,
      SizedBox(
        width: 310,
        child: FloatingDocumentHeader(
          title: 'A long folder title spanning the available space',
          onBack: () => taps.add('back'),
          onTitleTap: () => taps.add('rename'),
          actionIcon: Icons.add_rounded,
          actionLabel: 'add',
          onAction: () => taps.add('add'),
        ),
      ),
      fusion: true,
    );
    await tester.tap(find.byIcon(Icons.add_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MoyueGlassSlot).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.chevron_left_rounded));
    await tester.pumpAndSettle();
    expect(taps, ['add', 'rename', 'back']);
  });
}
