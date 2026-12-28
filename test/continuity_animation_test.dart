import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/app/moyue_app.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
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

  testWidgets('搜索展开可快速打断，ESC 关闭并清空查询', (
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

  testWidgets('书库插入文件夹后保留已有文档行', (tester) async {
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
        LibraryPage(documents: docs, folders: folders, loading: false),
      ),
    );

    await tester.pumpWidget(buildLibrary(const []));
    await tester.pumpAndSettle();

    final row = find.byKey(const ValueKey('lib-doc-row-doc-1'));
    final original = tester.element(row);
    await tester.pumpWidget(buildLibrary([newFolder]));
    await tester.pumpAndSettle();
    expect(find.text('新文件夹'), findsOneWidget);
    expect(tester.element(row), same(original));
  });

  testWidgets('全选删除后回到空书库', (tester) async {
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
    await tester.pumpAndSettle();
    expect(find.text('待删文档一'), findsNothing);
    expect(find.text('待删文档二'), findsNothing);
    expect(find.byKey(const ValueKey('open-sample-document-button')), findsOneWidget);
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
