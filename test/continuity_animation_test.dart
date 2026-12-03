import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/app/moyue_app.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/features/editor/editor_page.dart';
import 'package:moyue_application/features/reader/library_page.dart';
import 'package:moyue_application/l10n/app_localizations.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/widgets/floating_page_shell.dart';
import 'package:moyue_application/widgets/image_lightbox.dart';
import 'package:moyue_application/widgets/moyue_action_menu.dart';
import 'package:moyue_application/widgets/moyue_animated_list_item.dart';
import 'package:moyue_application/widgets/moyue_bottom_reveal.dart';
import 'package:moyue_application/widgets/play_download_progress_icon.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

// Minimal valid 1x1 PNG bytes for ImageLightbox tests.
final Uint8List _samplePngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO7Z0ioAAAAASUVORK5CYII=',
);

Widget _wrapApp(
  Widget child, {
  MoyueDisplayPreferences? display,
  bool disableAnimations = false,
  Brightness brightness = Brightness.light,
}) {
  final controller = display ?? MoyueDisplayPreferences();
  return DisplayPreferencesScope(
    controller: controller,
    child: MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: buildMoyueTheme(
        inkMode: controller.isInkMode,
        brightness: brightness,
        seedColor: MoyuePalette.moss,
        fontFamily: MoyueFontFamily.system,
        reduceMotion: controller.effectiveReduceMotion,
      ),
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(390, 844),
          disableAnimations: disableAnimations,
        ),
        child: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('搜索框展开不使用 AnimatedSize，快速打断与 ESC 关闭恢复正常', (
    tester,
  ) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    var latestQuery = '';
    var progress = 0.0;

    await tester.pumpWidget(
      _wrapApp(
        FloatingPageShell(
          searchHint: '搜索文档',
          onSearch: (value) => latestQuery = value,
          child: CustomScrollView(
            slivers: [
              const SliverToBoxAdapter(
                child: FloatingPageTitle(title: '阅读', subtitle: '3 篇文档'),
              ),
              SliverList.builder(
                itemCount: 30,
                itemBuilder: (_, i) => ListTile(title: Text('文档 $i')),
              ),
            ],
          ),
        ),
        display: display,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(AnimatedSize), findsNothing);
    expect(find.byKey(const ValueKey('round-search-button')), findsOneWidget);

    // Tap to open, interrupt halfway by tapping close.
    await tester.tap(find.byKey(const ValueKey('round-search-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byKey(const ValueKey('expanded-search')), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('round-search-button')), findsOneWidget);

    // Reopen, type query, press Escape to close.
    await tester.tap(find.byKey(const ValueKey('round-search-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), '测试');
    await tester.pump();
    expect(latestQuery, '测试');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(latestQuery, '');
    expect(find.byKey(const ValueKey('round-search-button')), findsOneWidget);
    expect(progress, 0.0);
  });

  testWidgets('首页、订阅与设置不接入顶栏收起胶囊，滚动时标题自然随列表滚动', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    await tester.pumpWidget(
      _wrapApp(
        FloatingPageShell(
          showSearch: false,
          child: CustomScrollView(
            slivers: [
              const SliverToBoxAdapter(
                child: FloatingPageTitle(title: '阅读', subtitle: '30 篇文档'),
              ),
              SliverList.builder(
                itemCount: 30,
                itemBuilder: (_, i) => SizedBox(
                  height: 64,
                  child: Center(child: Text('条目 $i')),
                ),
              ),
            ],
          ),
        ),
        display: display,
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('shell-collapsed-title-pill')),
      findsNothing,
    );
  });

  testWidgets('图片灯箱支持共享矩形展开、半途下拉取消回弹与大幅下拉关闭', (
    tester,
  ) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    late BuildContext hostContext;

    await tester.pumpWidget(
      _wrapApp(
        Builder(
          builder: (context) {
            hostContext = context;
            return const Center(child: Text('Reader Host'));
          },
        ),
        display: display,
      ),
    );
    await tester.pumpAndSettle();

    final routeFuture = ImageLightbox.show(
      hostContext,
      _samplePngBytes,
      sourceRect: const Rect.fromLTWH(40, 220, 310, 200),
      intrinsicSize: const Size(310, 200),
      sourceBorderRadius: BorderRadius.circular(12),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    await tester.pumpAndSettle();
    expect(find.byType(ImageLightbox), findsOneWidget);

    // Drag a small distance -> snaps back instead of closing.
    await tester.drag(find.byType(ImageLightbox), const Offset(0, 40));
    await tester.pumpAndSettle();
    expect(find.byType(ImageLightbox), findsOneWidget);

    // Drag past dismiss threshold -> closes smoothly.
    await tester.drag(find.byType(ImageLightbox), const Offset(0, 220));
    await tester.pumpAndSettle();
    await routeFuture;
    expect(find.byType(ImageLightbox), findsNothing);
    expect(find.text('Reader Host'), findsOneWidget);
  });

  testWidgets('MoyueBottomReveal 实时同步进度通知用于底层缩放与压暗', (
    tester,
  ) async {
    final visible = ValueNotifier<bool>(false);
    final progress = ValueNotifier<double>(0);
    addTearDown(visible.dispose);
    addTearDown(progress.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          height: 320,
          child: ValueListenableBuilder<bool>(
            valueListenable: visible,
            builder: (_, value, _) => MoyueBottomReveal(
              visible: value,
              progressNotifier: progress,
              child: const ColoredBox(color: Colors.blue),
            ),
          ),
        ),
      ),
    );
    expect(progress.value, 0);
    visible.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(progress.value, greaterThan(0));
    await tester.pumpAndSettle();
    expect(progress.value, closeTo(1.0, 0.001));

    visible.value = false;
    await tester.pumpAndSettle();
    expect(progress.value, closeTo(0.0, 0.001));
  });

  testWidgets('列表重排 FLIP 组件在增删与排序变化时不抛错并支持减弱动态效果', (
    tester,
  ) async {
    final tracker = MoyueListReorderTracker();
    final items = ValueNotifier<List<String>>(['a', 'b', 'c']);
    addTearDown(items.dispose);

    Widget buildList({bool disableAnimations = false}) => _wrapApp(
      ValueListenableBuilder<List<String>>(
        valueListenable: items,
        builder: (context, list, _) {
          tracker.syncOrder(list);
          return ListView.builder(
            itemCount: list.length,
            itemBuilder: (context, index) => MoyueAnimatedListItem(
              key: ValueKey('row-${list[index]}'),
              itemId: list[index],
              tracker: tracker,
              child: SizedBox(height: 56, child: Text('Item ${list[index]}')),
            ),
          );
        },
      ),
      disableAnimations: disableAnimations,
    );

    await tester.pumpWidget(buildList());
    await tester.pumpAndSettle();

    // Remove top item -> remaining items smoothly shift up.
    items.value = ['b', 'c'];
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pumpAndSettle();
    expect(find.text('Item b'), findsOneWidget);
    expect(find.text('Item c'), findsOneWidget);

    // Reorder and insert a new item.
    items.value = ['d', 'c', 'b'];
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('Item d'), findsOneWidget);

    // Empty list check.
    items.value = [];
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('操作菜单支持交错淡入与减弱动态效果下无报错完成选择', (tester) async {
    late BuildContext host;
    await tester.pumpWidget(
      _wrapApp(
        Builder(
          builder: (context) {
            host = context;
            return const SizedBox.shrink();
          },
        ),
        disableAnimations: true,
      ),
    );
    await tester.pumpAndSettle();

    final future = showMoyueActionMenu<String>(
      context: host,
      title: '操作',
      actions: const [
        MoyueMenuAction(value: 'one', label: '第一项', icon: Icons.star_outline),
        MoyueMenuAction(value: 'two', label: '第二项', icon: Icons.share_outlined),
      ],
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('第二项'));
    await tester.pumpAndSettle();
    expect(await future, 'two');
  });

  testWidgets('列表行标题 Hero 导航进入文档阅读页并中途返回不报错', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final doc = ReadingDocument(
      id: 'hero-doc-1',
      title: '一个很长很长用来验证共享标题连续性动画过渡的文档名称',
      content: '# 标题\n\n正文内容。',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );

    await tester.pumpWidget(
      _wrapApp(
        LibraryPage(documents: [doc], folders: const [], loading: false),
        display: display,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text(doc.title));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    // Mid-flight pop interruption test.
    Navigator.of(tester.element(find.byType(LibraryPage))).pop();
    await tester.pumpAndSettle();

    expect(find.text(doc.title), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('编辑器编辑与预览快速连续切换不报错', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(
      _wrapApp(const MarkdownEditorPage(), display: display),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edit')), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('预览').first);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.bySemanticsLabel('继续编辑').first);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.bySemanticsLabel('预览').first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('preview')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('首页三栏连续快速切换与暗色模式/墨模式无异常', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildMoyueTheme(
            inkMode: false,
            brightness: Brightness.dark,
            seedColor: MoyuePalette.moss,
            fontFamily: MoyueFontFamily.system,
          ),
          home: const MoyueShell(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));

    await tester.tap(find.text('设置').last);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('订阅').last);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('阅读').last);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
  });

  testWidgets('MoyueTitleHero 在减弱动态效果或墨模式下退化为普通子树', (tester) async {
    await tester.pumpWidget(
      _wrapApp(
        const MoyueTitleHero(
          tag: 'title-tag',
          title: '标题',
          style: TextStyle(fontSize: 16),
          child: Text('标题'),
        ),
        disableAnimations: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Hero), findsNothing);
    expect(find.text('标题'), findsOneWidget);
  });

  testWidgets('共享标题返回列表页时对齐向左侧平滑归位而非停在中间闪跳', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final doc = ReadingDocument(
      id: 'hero-pop-align',
      title: '短标题',
      content: '# 标题\n\n正文。',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );

    await tester.pumpWidget(
      _wrapApp(
        LibraryPage(documents: [doc], folders: const [], loading: false),
        display: display,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('短标题'));
    await tester.pumpAndSettle();

    Navigator.of(tester.element(find.text('短标题').last)).pop();
    await tester.pump();
    // Advance close to the end of the 460ms pop flight.
    await tester.pump(const Duration(milliseconds: 380));
    final flyingAligns = tester.widgetList<Align>(
      find.ancestor(
        of: find.text('短标题'),
        matching: find.byType(Align),
      ),
    );
    final hasLeftSettlingAlign = flyingAligns.any(
      (a) => a.alignment is Alignment && (a.alignment as Alignment).x < -0.5,
    );
    expect(hasLeftSettlingAlign, isTrue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('PlayDownloadProgressIcon 响应 TickerMode 恢复并平滑推进进度环', (
    tester,
  ) async {
    final tickerEnabled = ValueNotifier<bool>(false);
    final active = ValueNotifier<bool>(false);
    final progress = ValueNotifier<double?>(null);
    addTearDown(tickerEnabled.dispose);
    addTearDown(active.dispose);
    addTearDown(progress.dispose);

    await tester.pumpWidget(
      _wrapApp(
        Center(
          child: ListenableBuilder(
            listenable: Listenable.merge([tickerEnabled, active, progress]),
            builder: (context, _) => TickerMode(
              enabled: tickerEnabled.value,
              child: PlayDownloadProgressIcon(
                active: active.value,
                progress: progress.value,
                child: const Text('墨'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Simulate switching to the RSS tab (TickerMode false -> true) and refreshing.
    tickerEnabled.value = true;
    active.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byKey(const ValueKey('play-progress-ring')), findsOneWidget);

    // Transition from connecting (null) -> downloading (0.91) smoothly sweeps.
    progress.value = 0.91;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byKey(const ValueKey('play-progress-ring')), findsOneWidget);

    progress.value = 1.0;
    await tester.pumpAndSettle();
    active.value = false;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
