import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/app/moyue_app.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/features/reader/epub/epub_reader_page.dart';
import 'package:moyue_application/l10n/app_localizations.dart';
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:moyue_application/widgets/floating_page_shell.dart';
import 'package:moyue_application/widgets/image_lightbox.dart';
import 'package:moyue_application/widgets/moyue_alert_dialog.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'support/settings.dart';
import 'support/text_epub.dart';

final Uint8List _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
);

Widget _wrapWithDisplay(
  MoyueDisplayPreferences display,
  Widget home, {
  bool inkMode = false,
}) => DisplayPreferencesScope(
  controller: display,
  child: AnimatedBuilder(
    animation: display,
    builder: (context, _) => MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: buildMoyueTheme(
        inkMode: inkMode,
        brightness: Brightness.light,
        seedColor: Color(display.effectiveSeedArgb),
        fontFamily: display.effectiveAppFontFamily,
      ),
      home: home,
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('左手模式偏好默认关闭，切换后持久化并在重启时恢复', () async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final first = MoyueDisplayPreferences();
    addTearDown(first.dispose);
    var notifierCount = 0;
    first.leftHandedModeChanges.addListener(() => notifierCount++);

    expect(first.leftHandedMode, isFalse);
    first.setLeftHandedMode(true);
    expect(first.leftHandedMode, isTrue);
    expect(notifierCount, 1);
    await Future<void>.delayed(Duration.zero);

    final restored = MoyueDisplayPreferences();
    addTearDown(restored.dispose);
    await restored.load(includeSystemAppearance: false);
    expect(restored.leftHandedMode, isTrue);
  });

  testWidgets('设置页交互与语言分组提供左手模式开关与详情示意图', (tester) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final display = await pumpSettingsPage(tester);

    final titleFinder = find.text('左手模式');
    await scrollSettingsUntilVisible(tester, titleFinder);
    expect(titleFinder, findsOneWidget);
    expect(display.leftHandedMode, isFalse);

    // 点开详情弹层应展示迷你布局示意图
    await tester.tap(titleFinder);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('left-handed-layout-preview')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('左手模式-detail-switch-touch-area')),
    );
    await tester.pumpAndSettle();
    expect(display.leftHandedMode, isTrue);
  });

  testWidgets('FloatingPageShell 在左手模式下保留大标题左对齐秩序，搜索去重前缀，多选不撞标题', (
    tester,
  ) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    await tester.pumpWidget(
      _wrapWithDisplay(
        display,
        Scaffold(
          body: FloatingPageShell(
            searchHint: '搜索文档',
            onSearch: (_) {},
            child: const CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: FloatingPageTitle(title: '墨阅', subtitle: '3 篇文档'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final screenWidth = tester.getSize(find.byType(Scaffold)).width;
    expect(
      tester.getCenter(find.byKey(const ValueKey('round-search-button'))).dx,
      greaterThan(screenWidth / 2),
    );

    display.setLeftHandedMode(true);
    await tester.pumpAndSettle();

    final searchRect = tester.getRect(
      find.byKey(const ValueKey('round-search-button')),
    );
    final titleRect = tester.getRect(find.text('墨阅'));
    expect(searchRect.center.dx, lessThan(screenWidth / 2));
    // 标题保持左对齐并紧跟在搜索按钮右侧
    expect(titleRect.left, greaterThan(searchRect.right));
    expect(tester.widget<Text>(find.text('墨阅')).textAlign, isNull);

    // 展开搜索后关闭按钮留在左侧原位，且输入框内部不重复显示放大镜图标
    await tester.tap(find.byKey(const ValueKey('round-search-button')));
    await tester.pumpAndSettle();
    final closeCenter = tester.getCenter(find.byIcon(Icons.close_rounded));
    final searchBoxCenter = tester.getCenter(
      find.byKey(const ValueKey('expanded-search')),
    );
    expect(closeCenter.dx, lessThan(searchBoxCenter.dx));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('expanded-search')),
        matching: find.byIcon(Icons.search_rounded),
      ),
      findsNothing,
    );

    // 多选态（4 按钮）时标题自然落到按钮下方一行，避免碰撞
    await tester.pumpWidget(
      _wrapWithDisplay(
        display,
        Scaffold(
          body: FloatingPageShell(
            showSearch: false,
            trailingActionCount: 4,
            trailing: Row(
              key: const ValueKey('multi-select-actions'),
              mainAxisSize: MainAxisSize.min,
              children: List.generate(
                4,
                (i) => Padding(
                  padding: EdgeInsets.only(left: i == 0 ? 0 : 8),
                  child: MoyueGlassIconButton(
                    icon: const Icon(Icons.check_rounded),
                    semanticLabel: 'a$i',
                    size: 44,
                    onPressed: () {},
                  ),
                ),
              ),
            ),
            child: const CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: FloatingPageTitle(title: '已选 1 项'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final actionsRect = tester.getRect(
      find.byKey(const ValueKey('multi-select-actions')),
    );
    final selectTitleRect = tester.getRect(find.text('已选 1 项'));
    expect(selectTitleRect.top, greaterThanOrEqualTo(actionsRect.bottom));
  });

  testWidgets('二级页顶栏左手模式采用左上双键收拢：返回稳坐左上，操作紧随其右', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    await tester.pumpWidget(
      _wrapWithDisplay(
        display,
        Scaffold(
          body: Column(
            children: [
              FloatingDocumentHeader(
                title: '示例文档',
                onBack: () {},
                actionIcon: Icons.edit_outlined,
                actionLabel: '编辑',
                onAction: () {},
                actionKey: const ValueKey('header-edit-action'),
              ),
              FloatingDocumentHeader(
                title: '只读文档',
                onBack: () {},
              ),
              InkDocumentHeader(
                title: '墨模式标题',
                onBack: () {},
                trailing: IconButton(
                  key: const ValueKey('ink-header-edit-action'),
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () {},
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final screenWidth = tester.getSize(find.byType(Scaffold)).width;
    expect(
      tester.getCenter(find.byKey(const ValueKey('header-edit-action'))).dx,
      greaterThan(screenWidth / 2),
    );
    expect(
      tester
          .getCenter(find.byKey(const ValueKey('ink-header-edit-action')))
          .dx,
      greaterThan(screenWidth / 2),
    );

    display.setLeftHandedMode(true);
    await tester.pumpAndSettle();

    final backButtons = find.byIcon(Icons.chevron_left_rounded);
    // 所有返回按钮依然在左上角，操作按钮收拢至返回按钮右侧（均在左半屏）
    final firstBackX = tester.getCenter(backButtons.at(0)).dx;
    final editX = tester
        .getCenter(find.byKey(const ValueKey('header-edit-action')))
        .dx;
    expect(firstBackX, lessThan(editX));
    expect(editX, lessThan(screenWidth / 2));

    // 单按钮只读页返回按钮保持在左半屏
    expect(tester.getCenter(backButtons.at(1)).dx, lessThan(screenWidth / 2));

    // 墨模式顶栏同样是左上双键收拢
    final inkBackX = tester.getCenter(backButtons.at(2)).dx;
    final inkEditX = tester
        .getCenter(find.byKey(const ValueKey('ink-header-edit-action')))
        .dx;
    expect(inkBackX, lessThan(inkEditX));
    expect(inkEditX, lessThan(screenWidth / 2));
  });

  testWidgets('首页底部栏主操作按钮在玻璃态与墨模式下均随左手模式移至左侧', (tester) async {
    tester.view.physicalSize =
        const Size(412, 915) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.withData({'guide.home_seen': true});
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    await tester.pumpWidget(
      MoyueApp(
        display: display,
        initialLibrary: const MoyueLibrarySnapshot(),
      ),
    );
    await tester.pumpAndSettle();

    final screenWidth = tester.getSize(find.byType(MoyueApp)).width;
    final glassAddFinder = find.byIcon(Icons.add_rounded);
    expect(tester.getCenter(glassAddFinder).dx, greaterThan(screenWidth / 2));

    display.setLeftHandedMode(true);
    await tester.pumpAndSettle();
    expect(tester.getCenter(glassAddFinder).dx, lessThan(screenWidth / 2));

    await display.setMode(ReadingDisplayMode.ink);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ink-bottom-bar')), findsOneWidget);
    expect(tester.getCenter(glassAddFinder).dx, lessThan(screenWidth / 2));

    display.setLeftHandedMode(false);
    await tester.pumpAndSettle();
    expect(tester.getCenter(glassAddFinder).dx, greaterThan(screenWidth / 2));
  });

  testWidgets('书籍阅读页在左手模式下保持底栏自然顺序，并将左侧下一页热区放宽至 32%', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.withData({'guide.epub_seen': true});
    await EpubReaderPreferences.instance.update(const EpubReaderSettings());
    final display = MoyueDisplayPreferences()..setLeftHandedMode(true);
    addTearDown(display.dispose);

    final buf = StringBuffer('第一章 开始\n\n');
    for (var i = 0; i < 120; i++) {
      buf.writeln('这是用于测试左手模式点按翻页与工具栏自然顺序的正文段落第 $i 行内容。');
    }
    final doc = ReadingDocument(
      id: 'left-handed-epub-book',
      title: '左手测试书',
      content: '',
      kind: DocumentKind.epub,
      updatedAt: DateTime(2026),
    );

    await tester.pumpWidget(
      _wrapWithDisplay(
        display,
        EpubReaderPage(
          document: doc,
          initialBytes: textEpub([buf.toString()]),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 底部四个快捷按钮维持自然顺序：目录在左，更多收尾在右
    expect(
      tester.getCenter(find.byKey(const ValueKey('book-dock-toc'))).dx,
      lessThan(
        tester.getCenter(find.byKey(const ValueKey('book-dock-more'))).dx,
      ),
    );

    final pageIndicator = find.byKey(const ValueKey('book-page-indicator'));
    expect(tester.widget<Text>(pageIndicator).data!.startsWith('1 / '), isTrue);

    final viewportSize = tester.getSize(find.byType(EpubReaderPage));
    // 左手模式：左侧放宽到 32%，轻点 28% 处直接翻到下一页（不再误触发菜单）
    await tester.tapAt(
      Offset(viewportSize.width * 0.28, viewportSize.height * 0.5),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(pageIndicator).data!.startsWith('2 / '), isTrue);

    // 轻点右侧区域（>78%）返回上一页
    await tester.tapAt(
      Offset(viewportSize.width * 0.88, viewportSize.height * 0.5),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(pageIndicator).data!.startsWith('1 / '), isTrue);
  });

  testWidgets('图片灯箱关闭按钮在左手模式下移至左上角', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    await tester.pumpWidget(
      _wrapWithDisplay(display, ImageLightbox(bytes: _tinyPng)),
    );
    await tester.pumpAndSettle();

    final screenWidth = tester.getSize(find.byType(ImageLightbox)).width;
    expect(
      tester.getCenter(find.byIcon(Icons.close_rounded)).dx,
      greaterThan(screenWidth / 2),
    );

    display.setLeftHandedMode(true);
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(find.byIcon(Icons.close_rounded)).dx,
      lessThan(screenWidth / 2),
    );
  });

  testWidgets('常规弹窗底栏在左手模式下左对齐并保持「取消 → 确认」自然顺序', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    Widget buildDialog({bool singleAction = false}) => _wrapWithDisplay(
      display,
      Scaffold(
        body: Center(
          child: moyueAlertDialog(
            title: const Text('确认删除'),
            content: const Text('此操作无法撤销。'),
            actions: singleAction
                ? [
                    FilledButton(
                      onPressed: () {},
                      child: const Text('知道了'),
                    ),
                  ]
                : [
                    TextButton(
                      onPressed: () {},
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: () {},
                      child: const Text('确认'),
                    ),
                  ],
          ),
        ),
      ),
    );

    await tester.pumpWidget(buildDialog());
    await tester.pumpAndSettle();

    final dialogRect = tester.getRect(find.byType(AlertDialog));
    final rightCancelX = tester.getCenter(find.text('取消')).dx;
    final rightConfirmX = tester.getCenter(find.text('确认')).dx;
    expect(rightCancelX, lessThan(rightConfirmX));
    expect(rightConfirmX, greaterThan(dialogRect.center.dx));

    display.setLeftHandedMode(true);
    await tester.pumpAndSettle();

    final leftCancelX = tester.getCenter(find.text('取消')).dx;
    final leftConfirmX = tester.getCenter(find.text('确认')).dx;
    expect(leftCancelX, lessThan(leftConfirmX));
    expect(leftCancelX, lessThan(dialogRect.center.dx));
    expect(leftConfirmX, lessThan(rightConfirmX));

    // 单按钮弹窗同样靠左对齐
    await tester.pumpWidget(buildDialog(singleAction: true));
    await tester.pumpAndSettle();
    final singleDialogRect = tester.getRect(find.byType(AlertDialog));
    expect(
      tester.getCenter(find.text('知道了')).dx,
      lessThan(singleDialogRect.center.dx),
    );
  });
}
