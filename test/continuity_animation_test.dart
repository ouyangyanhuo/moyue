import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/app/moyue_app.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/features/editor/document_editor_page.dart';
import 'package:moyue_application/features/library/library_page.dart';
import 'package:moyue_application/l10n/app_localizations.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/widgets/floating_page_shell.dart';
import 'package:moyue_application/widgets/image_lightbox.dart';
import 'package:moyue_application/widgets/moyue_action_menu.dart';
import 'package:moyue_application/widgets/moyue_animated_list_item.dart';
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
      _wrapApp(const DocumentEditorPage(), display: display),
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

  testWidgets('首页已有文件时插入文件夹：旧文件保留状态先平滑下移让位，文件夹错峰后从右侧滑入', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    final docs = [
      ReadingDocument(
        id: 'doc-1',
        title: '文件一',
        content: '',
        kind: DocumentKind.markdown,
        updatedAt: DateTime(2026, 1, 2),
      ),
      ReadingDocument(
        id: 'doc-2',
        title: '文件二',
        content: '',
        kind: DocumentKind.markdown,
        updatedAt: DateTime(2026, 1, 1),
      ),
    ];
    final newFolder = LibraryFolder(
      id: 'folder-1',
      name: '新文件夹',
      updatedAt: DateTime(2026, 1, 3),
      documents: const [],
    );

    Widget buildLibrary(List<LibraryFolder> folders) => DisplayPreferencesScope(
      controller: display,
      child: _wrapApp(
        LibraryPage(
          documents: docs,
          folders: folders,
          loading: false,
        ),
      ),
    );

    await tester.pumpWidget(buildLibrary(const []));
    await tester.pumpAndSettle();

    // 插入文件夹到 index 0：原 index 0/1 的文件顺延至 index 1/2，不应被拆树重建。
    await tester.pumpWidget(buildLibrary([newFolder]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));

    final doc1Row = find.byKey(const ValueKey('lib-doc-row-doc-1'));
    // Phase 1：首条旧文件平滑从上方原位向下滑落（dy < 0）。
    expect(
      MoyueAnimatedListItem.debugCurrentOffsetOf(tester.element(doc1Row)).dy,
      lessThan(-1.0),
    );

    // Phase 1 期间（40ms < 90ms 让位延迟）：新文件夹等待空位拉开，保持透明。
    final folderRow = find.byKey(const ValueKey('lib-folder-row-folder-1'));
    final folderOpacityEarly = tester
        .widget<FadeTransition>(
          find.descendant(
            of: folderRow,
            matching: find.byKey(const ValueKey('library-entrance-opacity')),
          ),
        )
        .opacity
        .value;
    expect(folderOpacityEarly, 0.0);

    // Phase 2（160ms）：新文件夹从右侧水平滑入（dx > 0）且逐渐显影。
    await tester.pump(const Duration(milliseconds: 120));
    final folderOffsetMid = MoyueAnimatedListItem.debugCurrentOffsetOf(
      tester.element(folderRow),
    );
    final folderOpacityMid = tester
        .widget<FadeTransition>(
          find.descendant(
            of: folderRow,
            matching: find.byKey(const ValueKey('library-entrance-opacity')),
          ),
        )
        .opacity
        .value;
    expect(folderOffsetMid.dx, greaterThan(0.5));
    expect(folderOpacityMid, allOf(greaterThan(0.0), lessThan(1.0)));

    await tester.pumpAndSettle();
    expect(
      MoyueAnimatedListItem.debugCurrentOffsetOf(tester.element(folderRow)).dx,
      0.0,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('MoyueAnimatedListItem 支持二维网格水平让位与空列表首次导入入场', (
    tester,
  ) async {
    final tracker = MoyueListReorderTracker();
    final items = ValueNotifier<List<String>>([]);
    addTearDown(items.dispose);

    await tester.pumpWidget(
      _wrapApp(
        SizedBox(
          width: 600,
          height: 400,
          child: ValueListenableBuilder<List<String>>(
            valueListenable: items,
            builder: (context, list, _) {
              tracker.syncOrder(list);
              return GridView.builder(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisExtent: 80,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 10,
                ),
                itemCount: list.length,
                itemBuilder: (context, index) => MoyueAnimatedListItem(
                  key: ValueKey('grid-${list[index]}'),
                  itemId: list[index],
                  tracker: tracker,
                  opacityKey: ValueKey('op-${list[index]}'),
                  child: Text('G ${list[index]}'),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. 空列表首次导入：无需让位延迟，立即从侧边入场。
    items.value = ['a', 'b'];
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final firstOpacity = tester
        .widget<FadeTransition>(find.byKey(const ValueKey('op-a')))
        .opacity
        .value;
    expect(firstOpacity, allOf(greaterThan(0.0), lessThan(1.0)));
    await tester.pumpAndSettle();

    // 2. 在队首插入新卡片：同排原首项 'a' 沿 X 轴从左向右平滑让位（dx < 0）。
    items.value = ['new', 'a', 'b'];
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    final aRow = find.byKey(const ValueKey('grid-a'));
    expect(
      MoyueAnimatedListItem.debugCurrentOffsetOf(tester.element(aRow)).dx,
      lessThan(-1.0),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('MoyueAnimatedListItem 退场动画支持轻缩侧拂微级联并在结束后保持隐藏不回闪', (
    tester,
  ) async {
    final tracker = MoyueListReorderTracker();
    final exiting = ValueNotifier<bool>(false);
    addTearDown(exiting.dispose);

    await tester.pumpWidget(
      _wrapApp(
        ValueListenableBuilder<bool>(
          valueListenable: exiting,
          builder: (context, isExiting, _) {
            tracker.syncOrder(const ['a', 'b']);
            return ListView(
              children: [
                MoyueAnimatedListItem(
                  key: const ValueKey('exit-a'),
                  itemId: 'a',
                  tracker: tracker,
                  opacityKey: const ValueKey('exit-op-a'),
                  exiting: isExiting,
                  exitRank: 0,
                  child: const SizedBox(height: 56, child: Text('Item A')),
                ),
                MoyueAnimatedListItem(
                  key: const ValueKey('exit-b'),
                  itemId: 'b',
                  tracker: tracker,
                  opacityKey: const ValueKey('exit-op-b'),
                  exiting: isExiting,
                  exitRank: 2,
                  child: const SizedBox(height: 56, child: Text('Item B')),
                ),
              ],
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 触发退场：首项先开始向左轻拂淡出，次项错峰跟进。
    exiting.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final opA = tester
        .widget<FadeTransition>(find.byKey(const ValueKey('exit-op-a')))
        .opacity
        .value;
    final opB = tester
        .widget<FadeTransition>(find.byKey(const ValueKey('exit-op-b')))
        .opacity
        .value;
    expect(opA, lessThan(opB));
    expect(
      MoyueAnimatedListItem.debugCurrentOffsetOf(
        tester.element(find.byKey(const ValueKey('exit-a'))),
      ).dx,
      lessThan(-1.0),
    );

    // 退场结束后保持 opacity == 0，不闪回可见态。
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FadeTransition>(find.byKey(const ValueKey('exit-op-a')))
          .opacity
          .value,
      0.0,
    );
    expect(
      tester
          .widget<FadeTransition>(find.byKey(const ValueKey('exit-op-b')))
          .opacity
          .value,
      0.0,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('首页全选删除先播轻缩侧拂退场再柔和淡入空状态，墨模式瞬时无动画', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    final docs = [
      ReadingDocument(
        id: 'del-all-1',
        title: '待删文档一',
        content: '',
        kind: DocumentKind.markdown,
        updatedAt: DateTime(2026, 2, 2),
      ),
      ReadingDocument(
        id: 'del-all-2',
        title: '待删文档二',
        content: '',
        kind: DocumentKind.markdown,
        updatedAt: DateTime(2026, 2, 1),
      ),
    ];

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: _wrapApp(
          LibraryPage(documents: docs, loading: false),
          display: display,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 长按首项进入多选，再点第二项实现全选。
    await tester.longPress(find.text('待删文档一'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('待删文档二'));
    await tester.pumpAndSettle();

    // 点击顶部删除按钮并确认删除。
    await tester.tap(find.byIcon(Icons.delete_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));

    // Phase 1：退场进行中，被删文档仍在播淡出轻拂，空态尚未硬切出现。
    expect(find.byKey(const ValueKey('library-empty-opacity')), findsNothing);
    final row1 = find.byKey(const ValueKey('lib-doc-row-del-all-1'));
    final exitingOpacity = tester
        .widget<FadeTransition>(
          find.descendant(
            of: row1,
            matching: find.byKey(const ValueKey('library-entrance-opacity')),
          ),
        )
        .opacity
        .value;
    expect(exitingOpacity, lessThan(1.0));

    // 等待退场完成进入 Phase 2：空态柔和淡入（不是 1.0 硬闪）。
    await tester.pump(const Duration(milliseconds: 140));
    expect(find.byKey(const ValueKey('library-empty-opacity')), findsOneWidget);
    final emptyEarlyOpacity = tester
        .widget<Opacity>(find.byKey(const ValueKey('library-empty-opacity')))
        .opacity;
    expect(emptyEarlyOpacity, lessThan(1.0));

    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Opacity>(find.byKey(const ValueKey('library-empty-opacity')))
          .opacity,
      1.0,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'MoyueAnimatedListItem 在入场、FLIP 让位与退场全过程中零逐帧重建子树并准确广播 animating 门控',
    (tester) async {
      final tracker = MoyueListReorderTracker();
      addTearDown(tracker.dispose);
      final buildCounts = <String, int>{};

      Widget buildList({
        required List<String> items,
        required MoyueListChangeKind kind,
        Set<String> exitingIds = const <String>{},
      }) {
        tracker.syncOrder(items, kind: kind);
        final indexByKey = <Key, int>{
          for (var i = 0; i < items.length; i++) ValueKey(items[i]): i,
        };
        return _wrapApp(
          Scaffold(
            body: CustomScrollView(
              slivers: [
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final id = items[index];
                      return MoyueAnimatedListItem(
                        key: ValueKey(id),
                        itemId: id,
                        tracker: tracker,
                        exiting: exitingIds.contains(id),
                        opacityKey: ValueKey('perf-opacity-$id'),
                        child: Builder(
                          builder: (_) {
                            buildCounts[id] = (buildCounts[id] ?? 0) + 1;
                            return SizedBox(
                              height: 64,
                              child: Center(child: Text(id)),
                            );
                          },
                        ),
                      );
                    },
                    childCount: items.length,
                    findChildIndexCallback: (key) => indexByKey[key],
                  ),
                ),
              ],
            ),
          ),
        );
      }

      // 1) 冷启动错峰入场：多帧推进期间 child 仅初次构建 1 次，animating 先 true 后 false。
      await tester.pumpWidget(
        buildList(items: const ['a', 'b'], kind: MoyueListChangeKind.initial),
      );
      expect(tracker.animating.value, isTrue);
      expect(buildCounts['a'], 1);
      expect(buildCounts['b'], 1);

      for (var step = 0; step < 5; step++) {
        await tester.pump(const Duration(milliseconds: 45));
      }
      expect(buildCounts['a'], 1);
      expect(buildCounts['b'], 1);
      await tester.pumpAndSettle();
      expect(tracker.animating.value, isFalse);
      expect(buildCounts['a'], 1);
      expect(buildCounts['b'], 1);

      // 2) 头部插入触发旧项下移让位 + 新项侧滑：除本次列表数据更新重建外零逐帧重建。
      await tester.pumpWidget(
        buildList(
          items: const ['x', 'a', 'b'],
          kind: MoyueListChangeKind.mutation,
        ),
      );
      expect(tracker.animating.value, isTrue);
      final afterInsertA = buildCounts['a']!;
      final afterInsertX = buildCounts['x']!;
      for (var step = 0; step < 6; step++) {
        await tester.pump(const Duration(milliseconds: 45));
      }
      expect(buildCounts['a'], afterInsertA);
      expect(buildCounts['x'], afterInsertX);
      await tester.pumpAndSettle();
      expect(tracker.animating.value, isFalse);
      expect(buildCounts['a'], afterInsertA);
      expect(buildCounts['x'], afterInsertX);

      // 3) 退场轻缩侧拂：同样零逐帧重建子树并在完成后自动复位 animating。
      await tester.pumpWidget(
        buildList(
          items: const ['x', 'a', 'b'],
          kind: MoyueListChangeKind.mutation,
          exitingIds: const {'x'},
        ),
      );
      expect(tracker.animating.value, isTrue);
      final afterExitMarkX = buildCounts['x']!;
      await tester.pump(const Duration(milliseconds: 80));
      final exitOpacity = tester
          .widget<FadeTransition>(find.byKey(const ValueKey('perf-opacity-x')))
          .opacity
          .value;
      expect(exitOpacity, lessThan(1.0));
      expect(buildCounts['x'], afterExitMarkX);
      await tester.pumpAndSettle();
      expect(tracker.animating.value, isFalse);
      expect(buildCounts['x'], afterExitMarkX);
    },
  );
}
