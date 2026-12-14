import 'dart:async';
import 'dart:ui' show PointerDeviceKind;
import 'dart:ui' as ui show instantiateImageCodec;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/app/moyue_app.dart';
import 'package:moyue_application/features/reader/library_page.dart';
import 'package:moyue_application/features/reader/reader_detail_page.dart';
import 'package:moyue_application/features/reader/native_html_view.dart';
import 'package:moyue_application/features/reader/webview_html_view.dart';
import 'package:moyue_application/features/editor/editor_page.dart';
import 'package:moyue_application/features/rss/rss_page.dart';
import 'package:moyue_application/features/settings/settings_page.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_markdown_style.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/image_compression_service.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/services/system_share_service.dart';
import 'package:moyue_application/widgets/scrolling_title.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:share_plus/share_plus.dart'
    show ShareParams, ShareResult, ShareResultStatus;

void _mockLegacyKeyboard() {
  const channel = MethodChannel('com.moyue.application/system');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async => false);
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}

void main() {
  test('编辑器可恢复路由会保留文档逻辑路径', () {
    final document = ReadingDocument(
      id: 'nested-document',
      title: '章节',
      content: '# 章节',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
      folderId: 'folder',
      relativePath: 'markdown/folder/.documents/nested-document/章节.md',
      logicalPath: '第一卷/章节.md',
    );

    expect(markdownEditorArguments(document)?['logicalPath'], '第一卷/章节.md');
  });

  testWidgets('核心 Dock 仅包含阅读、订阅和设置，并展示空状态', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MoyueApp());
    await _pumpIo(tester);

    expect(find.text('Reading'), findsWidgets);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);

    final library = tester.widget<LibraryPage>(find.byType(LibraryPage));
    // 非首屏标签按需懒挂载，避免拖慢冷启动首帧。
    expect(find.byType(RssPage, skipOffstage: false), findsNothing);
    expect(find.byType(SettingsPage, skipOffstage: false), findsNothing);
    expect(
      TickerMode.valuesOf(tester.element(find.byType(LibraryPage))).enabled,
      isTrue,
    );

    await tester.tapAt(
      tester.getCenter(find.byIcon(Icons.rss_feed_outlined).last),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Subscriptions'), findsWidgets);
    expect(find.text('No subscriptions yet'), findsOneWidget);
    final rss = tester.widget<RssPage>(find.byType(RssPage));
    expect(
      TickerMode.valuesOf(tester.element(find.byType(RssPage))).enabled,
      isTrue,
    );
    expect(
      TickerMode.valuesOf(
        tester.element(find.byType(LibraryPage, skipOffstage: false)),
      ).enabled,
      isFalse,
    );

    await tester.tapAt(tester.getCenter(find.byIcon(Icons.tune_outlined).last));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Settings'), findsWidgets);
    final settings = tester.widget<SettingsPage>(find.byType(SettingsPage));
    expect(
      tester.widget<RssPage>(find.byType(RssPage, skipOffstage: false)),
      same(rss),
    );
    expect(
      TickerMode.valuesOf(
        tester.element(find.byType(RssPage, skipOffstage: false)),
      ).enabled,
      isFalse,
    );
    expect(
      tester.widget<LibraryPage>(find.byType(LibraryPage, skipOffstage: false)),
      same(library),
    );
    expect(settings, isNotNull);
    // 设置页「玻璃透度」收起为摘要入口（滑杆在弹层内），开关使用 GlassSwitch。
    expect(find.byType(GlassSlider), findsNothing);
    expect(find.byType(GlassSwitch), findsWidgets);
    expect(find.byType(Switch), findsNothing);

    expect(find.text('Glass translucency'), findsOneWidget);
    final dock = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    expect(dock.quality, GlassQuality.premium);
    expect(dock.platformViewBackdrop, isFalse);
    expect(dock.settings?.glassColor.a, 0);

    final glassTheme = tester.widget<GlassTheme>(find.byType(GlassTheme));
    expect(glassTheme.data.light.settings?.fresnelStrength, 0.12);
    expect(glassTheme.data.dark.settings?.fresnelStrength, 0.14);
    expect(glassTheme.data.light.settings?.ambientStrength, 0.10);
    expect(glassTheme.data.dark.settings?.ambientStrength, 0.10);
    expect(glassTheme.data.light.settings?.edgeAbsorption, 0.06);
    expect(glassTheme.data.dark.settings?.edgeAbsorption, 0.09);
    for (final button in tester.widgetList<MoyueGlassIconButton>(
      find.byType(MoyueGlassIconButton),
    )) {
      expect(button.settings?.shadowElevation, 0);
      expect(button.settings?.shadow, isNotEmpty);
      expect(button.settings?.shadow?.single.spreadRadius, -3);
      expect(button.settings?.edgeAbsorption, 0.06);
      expect(button.settings?.thickness, 20);
      expect(button.settings?.chromaticAberration, 0.025);
      expect(button.settings?.refractiveIndex, 1.32);
    }
    for (final button in tester.widgetList<GlassButton>(
      find.descendant(
        of: find.byType(MoyueGlassIconButton),
        matching: find.byType(GlassButton),
      ),
    )) {
      // 所有玻璃圆钮都必须保持 premium，并由 FloatingPageShell /
      // FloatingDocumentHeader 固定在滚动视口之外的浮层里，
      // 保证按压膨胀、触点内发光与位移弹性在全应用保持一致。
      expect(button.quality, GlassQuality.premium);
      expect(button.glowColor, isNot(Colors.transparent));
      expect(button.glowOpacity, greaterThan(0.5));
      expect(button.ambientBaseLight, greaterThan(0));
      expect(button.interactionScale, greaterThanOrEqualTo(1.1));
      expect(button.anchorStretch, isTrue);
      expect(button.stretch, 0.48);
      expect(button.settings?.shadow, isEmpty);
    }
  });

  testWidgets('首页滚动视口延伸到状态栏，初始标题仍避让系统图标', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 32);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);

    await tester.pumpWidget(const MoyueApp());
    await _pumpIo(tester);

    await tester.tapAt(tester.getCenter(find.byIcon(Icons.tune_outlined).last));
    await tester.pump(const Duration(milliseconds: 500));
    final scroll = find.byKey(const PageStorageKey('settings-scroll'));
    final title = find.descendant(of: scroll, matching: find.text('Settings'));
    expect(tester.getTopLeft(scroll).dy, 0);
    expect(tester.getTopLeft(title).dy, greaterThanOrEqualTo(32));

    await tester.drag(scroll, const Offset(0, -48));
    await tester.pump(const Duration(milliseconds: 700));
    expect(tester.getTopLeft(title).dy, lessThan(32));
  });

  testWidgets('首页 Dock 边缘渐变会随系统亮暗模式切换', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(MoyueApp(display: display));
    await _pumpIo(tester);

    LinearGradient gradient() =>
        (tester
                        .widget<DecoratedBox>(
                          find.byKey(const ValueKey('home-dock-edge-fade')),
                        )
                        .decoration
                    as BoxDecoration)
                .gradient!
            as LinearGradient;
    expect(
      ThemeData.estimateBrightnessForColor(gradient().colors.last),
      Brightness.dark,
    );

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    tester.platformDispatcher.onPlatformBrightnessChanged?.call();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(
      ThemeData.estimateBrightnessForColor(gradient().colors.last),
      Brightness.light,
    );
  });

  testWidgets('圆形搜索按钮可以展开并过滤文档', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: LibraryPage(documents: [], loading: false)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('还没有文档'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('搜索').first);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('expanded-search')), findsOneWidget);
    final searchField = tester.widget<GlassTextField>(
      find.descendant(
        of: find.byKey(const ValueKey('expanded-search')),
        matching: find.byType(GlassTextField),
      ),
    );
    expect(searchField.quality, GlassQuality.standard);
    expect(searchField.interactionBehavior, GlassInteractionBehavior.scaleOnly);
    expect(find.bySemanticsLabel('关闭搜索'), findsOneWidget);

    await tester.enterText(find.byType(EditableText).first, '不存在的文档');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('没有匹配的文档'), findsOneWidget);
  });

  testWidgets('设置页 Dock 的附加按钮会打开作者关于信息', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MoyueApp());
    await _pumpIo(tester);
    await tester.tapAt(tester.getCenter(find.byIcon(Icons.tune_outlined).last));
    await tester.pump(const Duration(milliseconds: 350));

    final about = find.bySemanticsLabel('About Moyue');
    expect(about, findsOneWidget);
    await tester.tap(about);
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Author'), findsOneWidget);
    expect(find.text('Magneto'), findsOneWidget);
    expect(find.text('Version'), findsOneWidget);
    expect(find.byType(BottomSheet), findsOneWidget);
  });

  testWidgets('Markdown 草稿可通过 RestorationManager 恢复', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(
          restorationScopeId: 'test_app',
          home: MarkdownEditorPage(),
        ),
      ),
    );
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '恢复测试');
    await tester.enterText(fields.at(1), '不会因系统回收而丢失的正文');
    await tester.pump();

    await tester.restartAndRestore();

    expect(find.text('恢复测试'), findsWidgets);
    expect(find.text('不会因系统回收而丢失的正文'), findsOneWidget);
  });

  testWidgets('无标题文档恢复后保留已保存的 ID、格式和原文光标', (tester) async {
    final store = _RecordingEditorStorage();
    await tester.pumpWidget(MaterialApp(
      restorationScopeId: 'restore_saved_draft',
      home: MarkdownEditorPage(storage: store),
    ));
    final body = find.byType(TextField).last;
    await tester.enterText(body, '**一个标题**');
    await tester.pump(const Duration(milliseconds: 950));
    expect(store.savedIds, hasLength(1));
    tester.widget<TextField>(body).controller!.selection =
        const TextSelection.collapsed(offset: 2);
    await tester.pump();
    await tester.restartAndRestore();
    final controller = tester.widget<TextField>(body).controller!;
    expect(controller.text, '一个标题');
    expect(controller.selection.extentOffset, 2);
    await tester.enterText(body, '继续写');
    await tester.pump(const Duration(milliseconds: 950));
    expect(store.savedIds, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('首页长按文档后直接显示分享与删除并隐藏搜索新增', (tester) async {
    final documents = [
      ReadingDocument(
        id: 'one',
        title: '第一篇',
        content: '# 第一篇',
        kind: DocumentKind.markdown,
        updatedAt: DateTime(2026),
      ),
      ReadingDocument(
        id: 'two',
        title: '第二篇',
        content: '# 第二篇',
        kind: DocumentKind.markdown,
        updatedAt: DateTime(2026),
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LibraryPage(documents: documents, loading: false)),
      ),
    );

    await tester.pumpAndSettle();
    final beforeY = tester.getTopLeft(find.text('第一篇')).dy;
    await tester.longPress(find.text('第一篇'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('已选择 1 项'), findsOneWidget);
    expect(find.text('轻点条目可继续选择或取消'), findsNothing);
    expect(tester.getTopLeft(find.text('第一篇')).dy, beforeY);
    expect(find.byKey(const ValueKey('round-search-button')), findsNothing);
    expect(find.bySemanticsLabel('新建或导入'), findsNothing);
    expect(find.bySemanticsLabel('分享所选项目'), findsOneWidget);
    expect(find.bySemanticsLabel('删除所选项目'), findsOneWidget);
    expect(find.byIcon(Icons.more_horiz_rounded), findsNothing);

    await tester.tap(find.text('第二篇'));
    await tester.pump();
    expect(find.text('已选择 2 项'), findsOneWidget);

    expect(find.bySemanticsLabel('分享所选项目'), findsOneWidget);
    expect(find.bySemanticsLabel('删除所选项目'), findsOneWidget);

    // 取消全部选中返回常态时，旧操作按钮组立即卸载再让新搜索按钮显影入场，
    // 任意一帧都不会出现新旧玻璃按钮同时挂载重叠。
    await tester.tap(find.text('第二篇'));
    await tester.pump();
    await tester.tap(find.text('第一篇'));
    await tester.pump();
    expect(find.bySemanticsLabel('分享所选项目'), findsNothing);
    expect(find.byKey(const ValueKey('round-search-button')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.bySemanticsLabel('分享所选项目'), findsNothing);
    expect(find.byKey(const ValueKey('round-search-button')), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('点击新增 RSS 可稳定打开订阅表单', (tester) async {
    final key = GlobalKey<RssPageState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: RssPage(key: key)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    unawaited(key.currentState!.showAddSource());
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('添加 RSS 订阅'), findsWidgets);
    expect(find.text('订阅地址'), findsOneWidget);
    expect(find.text('添加订阅'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('一级页面第一次返回会提示再次返回', (tester) async {
    await tester.pumpWidget(const MoyueApp());
    await _pumpIo(tester);

    await tester.binding.handlePopRoute();
    await tester.pump();

    expect(find.text('Press back again to exit'), findsOneWidget);
  });

  testWidgets('编辑工具栏随输入法贴在其上方，正文无底部裁剪遮罩且长文末尾可滚至工具栏上方', (tester) async {
    _mockLegacyKeyboard();
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);

    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: MarkdownEditorPage()),
      ),
    );
    await tester.pump();
    final canvasHeight = tester
        .getSize(find.byKey(const ValueKey('edit')))
        .height;
    final writingSurface = find.byKey(const ValueKey('editor-writing-surface'));
    final initialSurfaceBounds = tester.getRect(writingSurface);
    expect(initialSurfaceBounds.left, 0);
    expect(initialSurfaceBounds.right, 430);
    for (final field in tester.widgetList<TextField>(find.byType(TextField))) {
      final padding = field.decoration!.contentPadding! as EdgeInsets;
      expect(padding.left, 20);
      expect(padding.right, 20);
    }
    expect(
      tester.getCenter(find.bySemanticsLabel('返回')).dy,
      lessThanOrEqualTo(80),
    );
    expect(
      tester
          .getBottomLeft(find.byKey(const ValueKey('editor-writing-surface')))
          .dy,
      920,
    );
    expect(find.byIcon(Icons.format_bold_rounded), findsNothing);

    await tester.tap(find.byType(TextField).last);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();

    expect(find.byIcon(Icons.format_bold_rounded), findsOneWidget);
    expect(tester.getRect(writingSurface), initialSurfaceBounds);
    final formatBarFinder = find.byKey(const ValueKey('editor-glass-format-bar'));
    final formatBar = tester.widget<GlassContainer>(formatBarFinder);
    expect(formatBar.quality, GlassQuality.premium);
    expect(formatBar.useOwnLayer, isTrue);
    // 玻璃容器必须位于横向滚动视口外部，横向滑动图标时玻璃壳体保持固定不丢模糊。
    final formatScrollFinder = find.byKey(
      const ValueKey('editor-format-bar-scroll'),
    );
    expect(
      find.descendant(of: formatBarFinder, matching: formatScrollFinder),
      findsOneWidget,
    );
    final barRectBeforeDrag = tester.getRect(formatBarFinder);
    await tester.drag(formatScrollFinder, const Offset(-80, 0));
    await tester.pump();
    expect(tester.getRect(formatBarFinder), barRectBeforeDrag);

    // 格式工具只应操作正文，编辑标题时立即隐藏。
    await tester.tap(find.byType(TextField).first);
    await tester.pump();
    expect(find.byIcon(Icons.format_bold_rounded), findsNothing);
    await tester.tap(find.byType(TextField).last);
    await tester.pump();
    expect(find.byIcon(Icons.format_bold_rounded), findsOneWidget);

    // 正文 TextField 自身不再通过 contentPadding.bottom 裁剪视口（彻底消除空白遮罩层）。
    final bodyField = tester.widget<TextField>(find.byType(TextField).last);
    expect(
      (bodyField.decoration!.contentPadding! as EdgeInsets).bottom,
      24,
    );
    await tester.enterText(
      find.byType(TextField).last,
      List<String>.generate(60, (index) => '第 $index 行正文').join('\n'),
    );
    await tester.pump();
    final bodyScrollView = tester.widget<CustomScrollView>(
      find.byKey(const ValueKey('editor-body-scroll')),
    );
    final bodyScrollController = bodyScrollView.controller!;
    expect(bodyScrollController.position.maxScrollExtent, greaterThan(0));
    bodyScrollController.jumpTo(0);
    await tester.drag(
      find.byKey(const ValueKey('editor-body-scroll')),
      const Offset(0, -160),
    );
    await tester.pump();
    expect(bodyScrollController.offset, greaterThan(0));
    expect(
      tester
          .getBottomLeft(find.byKey(const ValueKey('keyboard-format-dock')))
          .dy,
      622,
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('edit'))).height,
      canvasHeight,
    );
  });

  testWidgets('编辑器顶部撤回重做分别作用于标题和正文', (tester) async {
    _mockLegacyKeyboard();
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: MarkdownEditorPage()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 550));

    expect(find.bySemanticsLabel('撤回'), findsOneWidget);
    expect(find.bySemanticsLabel('重做'), findsOneWidget);
    expect(find.bySemanticsLabel('保存'), findsOneWidget);
    final title = find.byType(TextField).first;
    final body = find.byType(TextField).last;
    await tester.tap(title);
    await tester.enterText(title, '标题');
    await tester.pump(const Duration(milliseconds: 550));
    expect(
      tester.widget<TextField>(title).undoController!.value.canUndo,
      isTrue,
    );
    await tester.tap(find.bySemanticsLabel('撤回'));
    await tester.pump();
    expect(tester.widget<TextField>(title).controller!.text, isEmpty);
    await tester.tap(find.bySemanticsLabel('重做'));
    await tester.pump();
    expect(tester.widget<TextField>(title).controller!.text, '标题');

    await tester.tap(body);
    await tester.enterText(body, '正文');
    await tester.pump(const Duration(milliseconds: 550));
    await tester.tap(find.bySemanticsLabel('撤回'));
    await tester.pump();
    expect(tester.widget<TextField>(body).controller!.text, isEmpty);
    expect(tester.widget<TextField>(title).controller!.text, '标题');
    await tester.tap(find.bySemanticsLabel('重做'));
    await tester.pump();
    expect(tester.widget<TextField>(body).controller!.text, '正文');
  });

  testWidgets('编辑工具栏格式按钮再次点击会撤销标记并保持焦点', (tester) async {
    _mockLegacyKeyboard();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    final display = MoyueDisplayPreferences()
      ..setMarkdownEditorMode(MarkdownEditorMode.source);
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: MarkdownEditorPage()),
      ),
    );
    await tester.pump();

    final bodyFinder = find.byType(TextField).last;
    await tester.tap(bodyFinder);
    await tester.enterText(bodyFinder, '正文');
    final body = tester.widget<TextField>(bodyFinder);
    body.controller!.selection = const TextSelection(
      baseOffset: 0,
      extentOffset: 2,
    );
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.format_bold_rounded));
    await tester.pump();
    expect(body.controller!.text, '**正文**');
    expect(
      body.controller!.selection,
      const TextSelection(baseOffset: 2, extentOffset: 4),
    );
    await tester.tap(find.byIcon(Icons.format_bold_rounded));
    await tester.pump();
    expect(body.controller!.text, '正文');
    expect(
      body.controller!.selection,
      const TextSelection(baseOffset: 0, extentOffset: 2),
    );

    await tester.tap(find.text('H'));
    await tester.pump();
    expect(body.controller!.text, '# 正文');
    await tester.tap(find.text('H1'));
    await tester.pump();
    expect(body.controller!.text, '## 正文');
    await tester.tap(find.text('H2'));
    await tester.pump();
    expect(body.controller!.text, '### 正文');
    await tester.tap(find.text('H3'));
    await tester.pump();
    expect(body.controller!.text, '正文');
    expect(body.focusNode!.hasFocus, isTrue);
  });

  testWidgets('编辑器图片导入失败使用小型通用提示且不泄露错误', (tester) async {
    _mockLegacyKeyboard();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    final originalPicker = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _ThrowingFilePicker();
    addTearDown(() => FilePickerPlatform.instance = originalPicker);
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final document = ReadingDocument(
      id: 'editor-image-failure',
      title: '插图测试.md',
      content: '正文',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
      folderId: 'folder',
      relativePath: 'markdown/folder/editor-image-failure.md',
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(home: MarkdownEditorPage(document: document)),
      ),
    );
    await tester.pump();

    await tester.tap(find.byType(TextField).last);
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.image_outlined));
    await tester.pumpAndSettle();

    expect(find.text('图片导入失败'), findsOneWidget);
    expect(find.textContaining('private/storage/path'), findsNothing);
    final messageRect = tester.getRect(
      find.byKey(const ValueKey('moyue-message-content')),
    );
    expect(messageRect.width, lessThanOrEqualTo(280));
    expect(messageRect.height, lessThan(48));
  });

  testWidgets('新建菜单提供指定选项及导入格式说明', (tester) async {
    final key = GlobalKey<LibraryPageState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryPage(key: key, documents: const [], loading: false),
        ),
      ),
    );
    key.currentState!.showAddMenu();
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('新建 Markdown'),
      ),
      findsOneWidget,
    );
    expect(find.text('新建文件夹'), findsOneWidget);
    expect(find.text('导入文件或文档包'), findsOneWidget);

    await tester.tap(find.byTooltip('支持的文件格式'));
    await tester.pumpAndSettle();
    expect(find.textContaining('md、html、htm、zip、moyue、epub 和 txt'), findsOneWidget);
    expect(find.textContaining('至少含 2 个文件（须含文档）'), findsOneWidget);
    expect(find.textContaining('超过 2 篇文档自动建文件夹'), findsOneWidget);
  });

  testWidgets('导入不支持的文件会明确提示', (tester) async {
    final originalPicker = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _SelectedFilePicker(
      _MemoryPlatformFile(name: '财务报表.pdf', bytes: Uint8List(3)),
    );
    addTearDown(() => FilePickerPlatform.instance = originalPicker);
    final key = GlobalKey<LibraryPageState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryPage(key: key, documents: const [], loading: false),
        ),
      ),
    );

    key.currentState!.showAddMenu();
    await tester.pumpAndSettle();
    await tester.tap(find.text('导入文件或文档包'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byKey(const ValueKey('moyue-floating-toast')), findsOneWidget);
    expect(find.text('不支持此文件'), findsOneWidget);
    expect(find.textContaining('财务报表.pdf'), findsOneWidget);
    expect(find.textContaining('.htm'), findsOneWidget);
  });

  for (final (ext, limit) in [('md', 8), ('epub', 80), ('txt', 40)]) {
    testWidgets('$ext 超限时读取正文前显示正确的大小限制', (tester) async {
      final original = FilePickerPlatform.instance;
      FilePickerPlatform.instance = _SelectedFilePicker(
        _DeferredPlatformFile(
          name: 'large.$ext',
          size: limit * 1024 * 1024 + 1,
          futureBytes: Completer<Uint8List>().future,
        ),
      );
      addTearDown(() => FilePickerPlatform.instance = original);
      final key = GlobalKey<LibraryPageState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LibraryPage(key: key, documents: const [], loading: false),
          ),
        ),
      );
      key.currentState!.showAddMenu();
      await tester.pumpAndSettle();
      await tester.tap(find.text('导入文件或文档包'));
      await tester.pumpAndSettle();
      expect(find.textContaining('不能超过 $limit MB'), findsOneWidget);
      expect(find.text('正在导入电子书…'), findsNothing);
    });
  }

  testWidgets('导入 .zip 或 .moyue 时展示统一浮动导入提示并在结束后关闭', (tester) async {
    final originalPicker = FilePickerPlatform.instance;
    final bytesGate = Completer<Uint8List>();
    FilePickerPlatform.instance = _SelectedFilePicker(
      _DeferredPlatformFile(name: '笔记集合.moyue', futureBytes: bytesGate.future),
    );
    addTearDown(() => FilePickerPlatform.instance = originalPicker);
    final key = GlobalKey<LibraryPageState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryPage(key: key, documents: const [], loading: false),
        ),
      ),
    );

    key.currentState!.showAddMenu();
    await tester.pumpAndSettle();
    await tester.tap(find.text('导入文件或文档包'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const ValueKey('moyue-floating-toast')), findsOneWidget);
    expect(find.text('正在导入文档包…'), findsOneWidget);

    bytesGate.completeError(StateError('cancelled'));
    await tester.pumpAndSettle();
    expect(find.text('正在导入文档包…'), findsNothing);
  });

  testWidgets('创建文件夹关闭对话框时不会提前释放输入状态', (tester) async {
    final key = GlobalKey<LibraryPageState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryPage(key: key, documents: const [], loading: false),
        ),
      ),
    );
    key.currentState!.showAddMenu();
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建文件夹'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '安全创建');
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('文件夹页支持递归子目录并按物理层级导航', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    ReadingDocument doc(String id, String title, String relativePath) =>
        ReadingDocument(
          id: id,
          title: title,
          content: '',
          kind: DocumentKind.markdown,
          updatedAt: DateTime(2026),
          folderId: 'folder-1',
          filePath: relativePath,
          relativePath: relativePath,
        );
    final folder = LibraryFolder(
      id: 'folder-1',
      name: '资料夹',
      updatedAt: DateTime(2026),
      documents: [
        doc('root-doc', '根文档', 'markdown/folder-1/root.md'),
        doc('deep-doc', '深层文档', 'markdown/folder-1/二级文件夹/deep.md'),
      ],
      subfolderPaths: const ['空目录'],
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: Scaffold(
            body: LibraryPage(
              documents: const [],
              folders: [folder],
              loading: false,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('资料夹'));
    await tester.pumpAndSettle();

    // 包根目录：直系文档可见，深层文档收在子目录内。
    expect(find.text('根文档'), findsOneWidget);
    expect(find.text('二级文件夹'), findsOneWidget);
    expect(find.text('空目录'), findsOneWidget);
    expect(find.text('深层文档'), findsNothing);

    await tester.tap(find.text('二级文件夹'));
    await tester.pumpAndSettle();

    // 进入子目录后标题为目录名，且能看到递归文档。
    expect(find.text('深层文档'), findsOneWidget);
    expect(find.text('二级文件夹'), findsOneWidget);
    expect(find.text('根文档'), findsNothing);
  });

  testWidgets('文件夹内文档支持长按多选，标题支持重命名入口', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final folder = LibraryFolder(
      id: 'folder-1',
      name: '资料夹',
      updatedAt: DateTime(2026),
      documents: [
        ReadingDocument(
          id: 'inside-1',
          title: '内部文档',
          content: '# 正文',
          kind: DocumentKind.markdown,
          updatedAt: DateTime(2026),
          folderId: 'folder-1',
          relativePath: 'markdown/folder-1/inside.md',
        ),
      ],
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: Scaffold(
            body: LibraryPage(
              documents: const [],
              folders: [folder],
              loading: false,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('资料夹'));
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('新建或导入文档'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('新建或导入文档'));
    await tester.pumpAndSettle();
    expect(find.text('新建 Markdown'), findsOneWidget);
    expect(find.text('新建文件夹'), findsOneWidget);
    expect(find.text('导入文件或文档包'), findsOneWidget);
    expect(find.byTooltip('支持的文件格式'), findsOneWidget);
    await tester.tap(find.text('新建 Markdown'));
    await tester.pumpAndSettle();
    // 文件夹内新建 Markdown 与首页统一：直接打开空白编辑器，不先弹文件名输入框
    expect(find.byType(MarkdownEditorPage), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('返回').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('资料夹'));
    await tester.pumpAndSettle();
    expect(find.text('修改文件夹名称'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('内部文档'));
    await tester.pump();
    expect(find.bySemanticsLabel('所选项目操作'), findsOneWidget);
  });

  testWidgets('文件夹内的子文件夹可长按选择并显示删除操作', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final folder = LibraryFolder(
      id: 'nested-delete-root',
      name: '书库',
      documents: const [],
      updatedAt: DateTime(2026),
      subfolderPaths: const ['待删除'],
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: LibraryPage(
            documents: const [],
            folders: [folder],
            loading: false,
          ),
        ),
      ),
    );
    await tester.tap(find.text('书库'));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('待删除'));
    await tester.pump();
    expect(find.text('已选择 1 项'), findsOneWidget);
    expect(find.bySemanticsLabel('所选项目操作'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('所选项目操作'));
    await tester.pumpAndSettle();
    expect(find.text('删除'), findsOneWidget);
    expect(find.text('移动到…'), findsOneWidget);
    expect(find.text('分享所选项目'), findsOneWidget);
  });

  testWidgets('子文件夹使用长按拖拽且载荷可同时保留文档与目录多选', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final document = ReadingDocument(
      id: 'mixed-drag-document',
      title: '一起移动的文档',
      content: '# 正文',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
      folderId: 'mixed-drag-root',
      relativePath:
          'markdown/mixed-drag-root/.documents/mixed-drag-document/文档.md',
      logicalPath: '文档.md',
    );
    final source = LibraryFolder(
      id: 'mixed-drag-root',
      name: '混合移动',
      documents: [document],
      updatedAt: DateTime(2026),
      subfolderPaths: const ['待移动目录'],
    );
    final target = LibraryFolder(
      id: 'mixed-drag-target',
      name: '移动目标',
      documents: const [],
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: LibraryPage(
            documents: const [],
            folders: [source, target],
            loading: false,
          ),
        ),
      ),
    );
    await tester.tap(find.text('混合移动'));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('一起移动的文档'));
    await tester.pump();
    await tester.tap(find.text('待移动目录'));
    await tester.pump();

    final draggableFinder = find.ancestor(
      of: find.text('待移动目录'),
      matching: find.byWidgetPredicate(
        (widget) => widget is LongPressDraggable,
      ),
    );
    expect(draggableFinder, findsOneWidget);
    final dynamic draggable = tester.widget(draggableFinder);
    final dynamic payload = draggable.data;
    expect((payload.documents as List).map((item) => item.id), [document.id]);
    expect(payload.directories, ['待移动目录']);
  });

  testWidgets('文件夹文档开始拖动时始终提供阅读首页目标', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final folder = LibraryFolder(
      id: 'drag-source',
      name: '拖动来源',
      updatedAt: DateTime(2026),
      documents: [
        ReadingDocument(
          id: 'drag-inside',
          title: '拖出文档',
          content: '# 正文',
          kind: DocumentKind.markdown,
          updatedAt: DateTime(2026),
          folderId: 'drag-source',
          relativePath: 'markdown/drag-source/inside.md',
        ),
      ],
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: Scaffold(
            body: LibraryPage(
              documents: const [],
              folders: [folder],
              loading: false,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('拖动来源'));
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('拖出文档')),
    );
    await tester.pump(const Duration(milliseconds: 650));
    await gesture.moveBy(const Offset(0, -24));
    await tester.pump();

    expect(find.text('阅读首页'), findsOneWidget);
    await gesture.up();
    await tester.pump();
  });

  testWidgets('文件夹拖到选择其他位置可打开可钻取层级选择器并支持长名称与子文件夹回首页', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    const longFolderName = '这是一个非常非常长且不应该被截断的跨年度研究资料归档文件夹';
    final source = LibraryFolder(
      id: 'overflow-source',
      name: '来源',
      updatedAt: DateTime(2026),
      subfolderPaths: const ['可回首页子目录'],
      documents: [
        ReadingDocument(
          id: 'overflow-doc',
          title: '待移动文档',
          content: '# 正文',
          kind: DocumentKind.markdown,
          updatedAt: DateTime(2026),
          folderId: 'overflow-source',
          relativePath: 'markdown/overflow-source/doc.md',
          logicalPath: 'doc.md',
        ),
      ],
    );
    final targetWithSub = LibraryFolder(
      id: 'destination-long',
      name: longFolderName,
      updatedAt: DateTime(2026),
      subfolderPaths: const ['一级子目录', '一级子目录/二级子目录'],
      documents: const [],
    );
    final folders = [source, targetWithSub];
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: LibraryPage(
            documents: const [],
            folders: folders,
            loading: false,
          ),
        ),
      ),
    );
    await tester.tap(find.text('来源'));
    await tester.pumpAndSettle();

    // 长按子文件夹并拖到「选择其他位置」松手，弹出可钻取层级选择器。
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('可回首页子目录')),
    );
    await tester.pump(const Duration(milliseconds: 650));
    await gesture.moveTo(
      tester.getCenter(find.byKey(const ValueKey('folder-drag-choose-other'))),
    );
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    final sheet = find.byKey(const ValueKey('move-destination-sheet'));
    expect(sheet, findsOneWidget);
    // 右上角具备「新建文件夹」图标按钮和轻量纯文字「移到此处」按钮（无底部实心按钮）。
    expect(
      find.byKey(const ValueKey('move-picker-new-folder')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.byType(FilledButton)),
      findsNothing,
    );
    // 默认停在「阅读首页」，且子文件夹也允许移回阅读首页。
    expect(
      find.descendant(of: sheet, matching: find.text('移到此处')),
      findsOneWidget,
    );
    final confirmButton = tester.widget<TextButton>(
      find.byKey(const ValueKey('move-picker-confirm')),
    );
    expect(confirmButton.onPressed, isNotNull);
    // 长文件夹名完整展示在单列列表中，且不使用两列 GridView。
    expect(find.text(longFolderName), findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.byType(GridView)),
      findsNothing,
    );

    // 点击进入长名称文件夹，展示其下一层「一级子目录」、全宽标题与返回按钮。
    await tester.tap(find.text(longFolderName));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('move-picker-back')), findsOneWidget);
    expect(find.text('一级子目录'), findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.text(longFolderName)),
      findsOneWidget,
    );

    // 继续钻入「一级子目录」，再返回到首页层级。
    await tester.tap(find.text('一级子目录'));
    await tester.pumpAndSettle();
    expect(find.text('二级子目录'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('move-picker-back')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('move-picker-back')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextButton>(find.byKey(const ValueKey('move-picker-confirm')))
          .onPressed,
      isNotNull,
    );

    // 钻入源文件夹「来源」时，正在移动的子文件夹本身不可再钻入，且「移到此处」禁用。
    await tester.tap(find.descendant(of: sheet, matching: find.text('来源')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: sheet, matching: find.text('可回首页子目录')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextButton>(find.byKey(const ValueKey('move-picker-confirm')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('阅读首页多选态提供移动按钮并打开层级选择器', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final doc = ReadingDocument(
      id: 'home-doc',
      title: '首页文档',
      content: '# 首页',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    final folder = LibraryFolder(
      id: 'home-folder',
      name: '读书笔记',
      updatedAt: DateTime(2026),
      subfolderPaths: const ['文学'],
      documents: const [],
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

    await tester.longPress(find.text('首页文档'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.bySemanticsLabel('移动所选项目'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('移动所选项目'));
    await tester.pumpAndSettle();

    final sheet = find.byKey(const ValueKey('move-destination-sheet'));
    expect(sheet, findsOneWidget);
    // 首页文档在阅读首页层级时「移到此处」禁用；进入文件夹后可用。
    expect(
      tester
          .widget<TextButton>(find.byKey(const ValueKey('move-picker-confirm')))
          .onPressed,
      isNull,
    );
    await tester.tap(find.descendant(of: sheet, matching: find.text('读书笔记')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextButton>(find.byKey(const ValueKey('move-picker-confirm')))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('阅读器正文延伸到浮动上下 Dock 后方并移除墨模式', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final document = ReadingDocument(
      id: 'reader',
      title: '阅读测试',
      content: '# 正文内容',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      MaterialApp(home: ReaderDetailPage(document: document)),
    );
    await tester.pump();

    expect(find.text('正文内容'), findsOneWidget);
    final markdown = tester.widget<Markdown>(find.byType(Markdown));
    expect(markdown.padding.bottom, lessThan(120));
    final initialBodyTop = tester.getTopLeft(find.text('正文内容')).dy;
    expect(initialBodyTop, greaterThanOrEqualTo(72));
    expect(find.bySemanticsLabel('返回'), findsOneWidget);
    expect(find.bySemanticsLabel('编辑 Markdown'), findsOneWidget);
    expect(
      tester.getCenter(find.bySemanticsLabel('返回')).dy,
      lessThanOrEqualTo(80),
    );
    // 浮动头部的按钮固定在滚动内容之上（不在视口内），保留 premium 渲染。
    final floatingQualities = tester
        .widgetList<GlassButton>(
          find.descendant(
            of: find.byType(FloatingDocumentHeader),
            matching: find.byType(GlassButton),
          ),
        )
        .map((button) => button.quality);
    expect(floatingQualities, everyElement(GlassQuality.premium));
    // 标题胶囊同样必须走 premium 折射管线，而不是 standard 高斯模糊。
    final pillQualities = tester
        .widgetList<GlassContainer>(
          find.descendant(
            of: find.byType(FloatingDocumentHeader),
            matching: find.byType(GlassContainer),
          ),
        )
        .map((container) => container.quality);
    expect(pillQualities, everyElement(GlassQuality.premium));
    expect(find.text('墨模式'), findsNothing);
    expect(find.byIcon(Icons.water_drop_outlined), findsNothing);
    expect(
      tester.getCenter(find.byIcon(Icons.format_list_bulleted_rounded)).dy,
      greaterThan(820),
    );
  });

  testWidgets('WebView 浮动标题栏可按页面背景切换前景色', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: FloatingDocumentHeader(
            title: '白色网页',
            onBack: () {},
            actionIcon: Icons.edit_outlined,
            actionLabel: '编辑',
            onAction: null,
            foregroundColor: Colors.black,
          ),
        ),
      ),
    );

    expect(
      tester.widget<ScrollingTitle>(find.byType(ScrollingTitle)).style?.color,
      Colors.black,
    );
    for (final button in tester.widgetList<MoyueGlassIconButton>(
      find.byType(MoyueGlassIconButton),
    )) {
      expect(button.foregroundColor, Colors.black);
    }
  });

  testWidgets('顶栏采用紧凑自适应居中胶囊，短标题同时居中于胶囊与屏幕，超长标题自动扩宽滚动，只读文档不显示禁用编辑按钮', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // 1. 状态 A 短标题：胶囊紧贴文字宽度，胶囊自身中心与文字中心均对齐屏幕 200dp
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: FloatingDocumentHeader(
              title: '网络协议',
              onBack: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(MoyueGlassIconButton), findsOneWidget);
    final shortPillRect = tester.getRect(find.byType(GlassContainer));
    expect(shortPillRect.width, lessThan(220));
    expect(shortPillRect.left, greaterThan(12 + 44 + 8));
    expect(shortPillRect.right, lessThan(400 - 12));
    expect(shortPillRect.center.dx, closeTo(200.0, 1.0));
    final textCenter = tester.getCenter(find.text('网络协议'));
    expect(textCenter.dx, closeTo(200.0, 1.0));
    expect(find.byKey(const ValueKey('scrolling-title-edge-fade')), findsNothing);

    // 2. 状态 A 超长标题：自动扩展到全部可用空间 [64, 388] 并启用边缘羽化滚动
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: FloatingDocumentHeader(
              title: '这是一个超级超级长的只读文档标题名称用来验证紧凑胶囊在超长时自动扩宽并开启滚动',
              onBack: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final longPillRect = tester.getRect(find.byType(GlassContainer));
    expect(longPillRect.left, closeTo(12 + 44 + 8, 0.5));
    expect(longPillRect.right, closeTo(400 - 12, 0.5));
    expect(
      find.byKey(const ValueKey('scrolling-title-edge-fade')),
      findsOneWidget,
    );

    // 3. 状态 B 短标题：同样保持紧凑居中胶囊，且与左右按钮留出安全间距
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: FloatingDocumentHeader(
              title: '阅读笔记',
              onBack: () {},
              actionIcon: Icons.edit_outlined,
              actionLabel: '编辑',
              onAction: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(MoyueGlassIconButton), findsNWidgets(2));
    final stateBPillRect = tester.getRect(find.byType(GlassContainer));
    expect(stateBPillRect.width, lessThan(220));
    expect(stateBPillRect.center.dx, closeTo(200.0, 1.0));
    expect(tester.getCenter(find.text('阅读笔记')).dx, closeTo(200.0, 1.0));

    // 4. 不可编辑的 HTML 文档自动使用状态 A（不渲染禁用编辑按钮）
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderDetailPage(
          document: ReadingDocument(
            id: 'readonly-html',
            title: '网页文档',
            content: '<h1>正文</h1>',
            kind: DocumentKind.html,
            updatedAt: DateTime(2026),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      find.descendant(
        of: find.byType(FloatingDocumentHeader),
        matching: find.byType(MoyueGlassIconButton),
      ),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    expect(tester.getCenter(find.text('网页文档')).dx, closeTo(200.0, 1.0));

    // 5. 只读 Markdown（readOnly: true）同样使用状态 A
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderDetailPage(
          readOnly: true,
          document: ReadingDocument(
            id: 'readonly-md',
            title: '许可正文',
            content: '# MIT License',
            kind: DocumentKind.markdown,
            updatedAt: DateTime(2026),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      find.descendant(
        of: find.byType(FloatingDocumentHeader),
        matching: find.byType(MoyueGlassIconButton),
      ),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    expect(tester.getCenter(find.text('许可正文')).dx, closeTo(200.0, 1.0));
  });

  testWidgets('HTML 阅读器会按设置切换到 WebView 路径', (tester) async {
    final display = MoyueDisplayPreferences()..setHtmlWebViewEnabled(true);
    addTearDown(display.dispose);
    final document = ReadingDocument(
      id: 'webview-html',
      title: '网页阅读',
      content: '<h1>网页正文</h1>',
      kind: DocumentKind.html,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(home: ReaderDetailPage(document: document)),
      ),
    );
    await tester.pump();

    expect(find.byType(WebViewHtmlView), findsOneWidget);
    expect(find.byType(NativeHtmlView), findsNothing);
    expect(find.byIcon(Icons.text_decrease_rounded), findsNothing);
    expect(find.byIcon(Icons.text_increase_rounded), findsNothing);
    final glassButtons = tester.widgetList<GlassButton>(
      find.byType(GlassButton),
    );
    expect(glassButtons, isNotEmpty);
    expect(
      glassButtons.map((button) => button.platformViewBackdrop),
      everyElement(isFalse),
    );
    expect(
      glassButtons.map((button) => button.quality),
      everyElement(GlassQuality.premium),
    );
    final titleGlass = tester.widgetList<GlassContainer>(
      find.descendant(
        of: find.byType(FloatingDocumentHeader),
        matching: find.byType(GlassContainer),
      ),
    );
    expect(titleGlass.map((glass) => glass.platformViewBackdrop), [isFalse]);
    expect(titleGlass.map((glass) => glass.quality), [GlassQuality.premium]);
  });

  testWidgets('首页长文件名保留鼠标悬停滚动', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 90,
              child: ScrollingTitle('这是一个明显超出容器边界的超长文件名称.md'),
            ),
          ),
        ),
      ),
    );
    final text = find.text('这是一个明显超出容器边界的超长文件名称.md');
    final before = tester.getTopLeft(text).dx;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(300, 300));
    await mouse.moveTo(const Offset(20, 10));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 300));
    final after = tester.getTopLeft(text).dx;
    await mouse.removePointer();

    expect(after, lessThan(before));
  });

  testWidgets('RSS 订阅源使用长按多选删除模式', (tester) async {
    final source = FeedSource(
      id: 'rss-select',
      title: '测试订阅源',
      url: Uri.parse('https://example.com/rss.xml'),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: RssPage(initialSources: [source])),
      ),
    );
    await tester.pump();
    await tester.longPress(find.text('测试订阅源'));
    await tester.pump();

    expect(find.text('已选择 1 项'), findsOneWidget);
    expect(find.bySemanticsLabel('编辑订阅源'), findsOneWidget);
    expect(find.bySemanticsLabel('删除所选订阅'), findsOneWidget);
    expect(find.bySemanticsLabel('添加订阅'), findsNothing);
  });

  testWidgets('文档显示修改时间并提供拖动到文件夹的交互', (tester) async {
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1, 12);
    final document = ReadingDocument(
      id: 'drag-doc',
      title: '可移动文档',
      content: '# 内容',
      kind: DocumentKind.markdown,
      updatedAt: now,
      editedAt: yesterday,
      folderId: 'source-folder',
      relativePath: 'markdown/source/note.md',
      logicalPath: 'note.md',
    );
    final target = LibraryFolder(
      id: 'target-folder',
      name: '目标文件夹',
      documents: const [],
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryPage(
            documents: [document],
            folders: [target],
            loading: false,
          ),
        ),
      ),
    );

    final title = find.text('可移动文档');
    final kind = find.text('MD');
    final edited = find.text('昨天修改');
    expect(find.textContaining('个文件夹 ·'), findsNothing);
    expect(find.byIcon(Icons.calendar_today_outlined), findsNothing);
    expect(find.textContaining('修改于'), findsNothing);
    expect(kind, findsOneWidget);
    expect(tester.getCenter(kind).dy, closeTo(tester.getCenter(title).dy, 1));
    expect(tester.getCenter(kind).dx, greaterThan(tester.getCenter(title).dx));
    expect(edited, findsOneWidget);
    expect(tester.getCenter(edited).dy, greaterThan(tester.getCenter(title).dy));
    expect(tester.getTopLeft(edited).dx, tester.getTopLeft(title).dx);
    expect(
      find.ancestor(
        of: title,
        matching: find.byWidgetPredicate(
          (widget) => widget is LongPressDraggable,
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: find.text('目标文件夹'),
        matching: find.byWidgetPredicate((widget) => widget is DragTarget),
      ),
      findsOneWidget,
    );
  });

  testWidgets('真实 Markdown 阅读页的无尺寸缺失图片显示占位', (tester) async {
    final document = ReadingDocument(
      id: 'missing-image-reader',
      title: '缺失资源',
      content:
          '正文\n\n![图片](missing.png)\n\n'
          '```text\nfirst\n```\n\n```text\nsecond\n```\n\n'
          '后续正文',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      MaterialApp(home: ReaderDetailPage(document: document)),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('引用的资源不存在'), findsOneWidget);
    await tester.drag(find.byType(Markdown), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('后续正文', findRichText: true), findsOneWidget);
  });

  testWidgets('阅读器目录使用与新增入口一致的 Material 底部弹层', (tester) async {
    final document = ReadingDocument(
      id: 'toc-doc',
      title: '目录测试',
      content: '# 第一章\n\n正文\n\n## 第二节',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      MaterialApp(home: ReaderDetailPage(document: document)),
    );
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('目录'));
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('第一章'), findsWidgets);
    expect(find.textContaining('第二节'), findsWidgets);
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(
      tester.widget<BottomSheet>(find.byType(BottomSheet)).enableDrag,
      isFalse,
    );
    expect(find.byType(ListTile), findsAtLeastNWidgets(2));
    for (final button in tester.widgetList<MoyueGlassIconButton>(
      find.byType(MoyueGlassIconButton),
    )) {
      expect(button.useOwnLayer, isTrue);
    }
  });

  testWidgets('阅读器无目录提示点击消息以外的区域关闭', (tester) async {
    final document = ReadingDocument(
      id: 'no-headings',
      title: '无目录测试',
      content: '只有正文，没有任何标题。',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      MaterialApp(home: ReaderDetailPage(document: document)),
    );
    await tester.pump();

    await tester.tap(find.bySemanticsLabel('目录'));
    await tester.pumpAndSettle();
    expect(find.text('当前文档没有标题目录'), findsOneWidget);
    final messageRect = tester.getRect(
      find.byKey(const ValueKey('moyue-message-content')),
    );
    expect(messageRect.width, lessThanOrEqualTo(280));
    expect(messageRect.height, lessThan(48));

    await tester.tap(find.byKey(const ValueKey('moyue-message-content')));
    await tester.pump();
    expect(find.text('当前文档没有标题目录'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('moyue-message-outside-area')));
    await tester.pumpAndSettle();
    expect(find.text('当前文档没有标题目录'), findsNothing);
  });

  testWidgets('Markdown 分享会先询问文件、文字或图片', (tester) async {
    final document = ReadingDocument(
      id: 'share-doc',
      title: '分享测试.md',
      content: '# 分享测试\n\n正文',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      MaterialApp(home: ReaderDetailPage(document: document)),
    );
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('分享文档'));
    await tester.pumpAndSettle();

    expect(find.text('分享 Markdown'), findsOneWidget);
    expect(find.text('分享 Markdown 文件'), findsOneWidget);
    expect(find.text('分享为纯文字'), findsOneWidget);
    expect(find.text('分享整篇排版图片'), findsOneWidget);
    expect(find.bySemanticsLabel('分享文档'), findsNothing);
  });

  testWidgets('Markdown 整页图片在完成绘制后再调用系统分享', (tester) async {
    ShareParams? sharedParams;
    final shared = Completer<void>();
    SystemShareService.debugShareOverride = (params) async {
      sharedParams = params;
      if (!shared.isCompleted) shared.complete();
      return const ShareResult('moyue-test-share', ShareResultStatus.success);
    };
    addTearDown(() => SystemShareService.debugShareOverride = null);
    final document = ReadingDocument(
      id: 'share-image-doc',
      title: '整页图片.md',
      content: '# 整页图片\n\n${List.filled(24, '这是用于验证长文档完整绘制的段落。').join('\n\n')}',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      MaterialApp(home: ReaderDetailPage(document: document)),
    );
    await tester.pump();

    await tester.tap(find.bySemanticsLabel('分享文档'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分享整篇排版图片'));
    await tester.pumpAndSettle();
    for (var attempt = 0; attempt < 30 && !shared.isCompleted; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
    }

    expect(find.textContaining('分享文档失败'), findsNothing);
    expect(sharedParams, isNotNull);
    expect(sharedParams?.fileNameOverrides, <String>['整页图片.png']);
    expect(sharedParams?.files?.single.mimeType, 'image/png');
    final imageBytes = await sharedParams!.files!.single.readAsBytes();
    expect(imageBytes.take(8), <int>[137, 80, 78, 71, 13, 10, 26, 10]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('超长 Markdown 导出图片走分片高清拼接并展示浮动导出提示', (tester) async {
    ShareParams? sharedParams;
    final shared = Completer<void>();
    SystemShareService.debugShareOverride = (params) async {
      sharedParams = params;
      if (!shared.isCompleted) shared.complete();
      return const ShareResult('moyue-long-share', ShareResultStatus.success);
    };
    addTearDown(() => SystemShareService.debugShareOverride = null);
    final longBody = List.generate(
      140,
      (i) =>
          '第 ${i + 1} 段：这是用于验证超长文档分片高清渲染并拼接为单张高清 PNG 长图的测试段落内容。',
    ).join('\n\n');
    final document = ReadingDocument(
      id: 'share-long-image-doc',
      title: '超长排版图片.md',
      content: '# 超长排版图片\n\n$longBody',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      MaterialApp(home: ReaderDetailPage(document: document)),
    );
    await tester.pump();

    await tester.tap(find.bySemanticsLabel('分享文档'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分享整篇排版图片'));
    await tester.pump();

    // 导出过程中使用与二次返回一致的 MoyueFloatingPill 显示正在导出提示
    var sawExportToast =
        find.byKey(const ValueKey('moyue-floating-toast')).evaluate().isNotEmpty;
    for (var attempt = 0; attempt < 80 && !shared.isCompleted; attempt++) {
      if (!sawExportToast &&
          find
              .byKey(const ValueKey('moyue-floating-toast'))
              .evaluate()
              .isNotEmpty) {
        sawExportToast = true;
      }
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
    }
    await tester.pumpAndSettle();

    expect(sawExportToast, isTrue);
    // 导出完成后提示自动关闭
    expect(find.byKey(const ValueKey('moyue-floating-toast')), findsNothing);
    expect(sharedParams, isNotNull);
    final imageBytes = await sharedParams!.files!.single.readAsBytes();
    expect(imageBytes.take(8), <int>[137, 80, 78, 71, 13, 10, 26, 10]);

    final decoded = await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(imageBytes);
      final frame = await codec.getNextFrame();
      final result = (width: frame.image.width, height: frame.image.height);
      frame.image.dispose();
      codec.dispose();
      return result;
    });
    expect(decoded, isNotNull);
    // 锁死至少 2.0x 高清宽度，且高度超过单片上限（2000px）说明确实经过分片拼接
    expect(decoded!.width, greaterThanOrEqualTo(640));
    expect(decoded.height, greaterThan(4000));
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置页墨模式开关可开启并弹出重启确认', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: Scaffold(body: SettingsPage())),
      ),
    );

    expect(
      find.descendant(
        of: find.byType(Card).first,
        matching: find.byType(Divider),
      ),
      findsNWidgets(4),
    );

    final inkSwitch = tester.widget<GlassSwitch>(
      find.byType(GlassSwitch).first,
    );
    expect(inkSwitch.value, isFalse);
    expect(inkSwitch.onChanged, isNotNull);
    expect(
      tester.getSize(find.byKey(const ValueKey('墨模式-switch-touch-area'))),
      const Size(56, 44),
    );
    expect(
      tester
          .getSize(find.byKey(const ValueKey('墨模式-switch-row-touch-area')))
          .height,
      greaterThanOrEqualTo(68),
    );
    final inkTitle = tester.widget<Text>(find.text('墨模式'));
    expect(find.text('黑白灰界面，点按翻页'), findsOneWidget);
    expect(
      inkTitle.style?.fontSize,
      lessThan(
        Theme.of(tester.element(find.text('墨模式')))
            .textTheme
            .titleMedium!
            .fontSize!,
      ),
    );
    await tester.tap(find.text('墨模式'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('墨模式-setting-detail')), findsOneWidget);
    expect(
      find.textContaining('轻点屏幕左侧或右侧即可翻页。\n\n开启或关闭墨模式都需要重启墨阅'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('墨模式-detail-switch-touch-area')),
      findsOneWidget,
    );
    Navigator.of(
      tester.element(find.byKey(const ValueKey('墨模式-setting-detail'))),
    ).pop();
    await tester.pumpAndSettle();

    expect(find.text('需要重启墨阅'), findsNothing);
    expect(display.isInkMode, isFalse);

    // 开关可开启：点按后先弹出重启确认，取消则保持纸张模式。
    await tester.tap(find.byKey(const ValueKey('墨模式-switch-touch-area')));
    await tester.pumpAndSettle();
    expect(find.text('需要重启墨阅'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(display.isInkMode, isFalse);

    // 确认后只落盘偏好并触发重启：运行时状态保持不变（需重启生效）。
    // Mock 系统通道让重启立即成功返回，避免 fake-async 下挂起。
    const systemChannel = MethodChannel('com.moyue.application/system');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(systemChannel, (call) async => true);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(systemChannel, null),
    );
    await tester.tap(find.byKey(const ValueKey('墨模式-switch-touch-area')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('应用并重启'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(display.isInkMode, isFalse);
    expect(find.byType(AlertDialog), findsNothing);

    await _scrollSettingsUntilVisible(tester, find.text('HTML 网页引擎'));
    expect(find.text('HTML 网页引擎'), findsOneWidget);
    expect(display.htmlWebViewEnabled, isFalse);

    // 开关保持主页直控，并且不会误开详情。
    await tester.tap(find.byKey(const ValueKey('HTML 网页引擎-switch-touch-area')));
    await tester.pump();
    expect(display.htmlWebViewEnabled, isTrue);
    expect(
      find.byKey(const ValueKey('HTML 网页引擎-setting-detail')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('HTML 网页引擎-switch-touch-area')));
    await tester.pump();
    expect(display.htmlWebViewEnabled, isFalse);

    // 文字区域负责打开长说明，不会同时切换开关。
    await tester.tap(find.text('HTML 网页引擎'));
    await tester.pumpAndSettle();
    expect(display.htmlWebViewEnabled, isFalse);
    expect(
      find.byKey(const ValueKey('HTML 网页引擎-setting-detail')),
      findsOneWidget,
    );
    expect(find.textContaining('复杂样式或脚本'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('HTML 网页引擎-detail-switch-touch-area')),
    );
    await tester.pump();
    expect(display.htmlWebViewEnabled, isTrue);
  });

  testWidgets('自定义应用颜色使用 HSV 调色轮而不是颜色代码输入', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final initial = display.customSeedArgb;
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: Scaffold(body: SettingsPage())),
      ),
    );

    await tester.tap(find.text('主题颜色'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('自定义颜色'));
    await tester.pumpAndSettle();

    final wheel = find.byKey(const ValueKey('custom-color-wheel'));
    expect(wheel, findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('custom-color-value-slider')),
      findsOneWidget,
    );
    final wheelRect = tester.getRect(wheel);
    await tester.tapAt(wheelRect.centerRight - const Offset(8, 0));
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('应用')),
    );
    await tester.pumpAndSettle();
    expect(display.customSeedArgb, isNot(initial));
    expect(display.useDynamicColor, isFalse);
  });

  testWidgets('Markdown 与代码主题使用 WheelView 并立即应用', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: Scaffold(body: SettingsPage())),
      ),
    );

    await _scrollSettingsUntilVisible(tester, find.text('正文配色'));
    await tester.tap(find.text('正文配色'));
    await tester.pumpAndSettle();
    var wheel = find.byKey(const ValueKey('markdown-theme-wheel'));
    expect(wheel, findsOneWidget);
    expect(
      find.descendant(of: wheel, matching: find.text('墨阅自适应')),
      findsOneWidget,
    );
    await tester.drag(wheel, const Offset(0, -56));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.widgetWithText(FilledButton, '应用'),
      ),
    );
    await tester.pumpAndSettle();
    expect(display.markdownThemeId, 'paper-warm');

    await _scrollSettingsUntilVisible(tester, find.text('代码配色'));
    await tester.tap(find.text('代码配色'));
    await tester.pumpAndSettle();
    wheel = find.byKey(const ValueKey('code-highlight-theme-wheel'));
    expect(wheel, findsOneWidget);
    expect(
      find.descendant(of: wheel, matching: find.text('VS Code 自动')),
      findsOneWidget,
    );
    await tester.drag(wheel, const Offset(0, -112));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.widgetWithText(FilledButton, '应用'),
      ),
    );
    await tester.pumpAndSettle();
    expect(display.codeThemeId, 'vscode-dark-plus');
  });

  testWidgets('设置页可选择即时编辑或源码编辑，独立于阅读器渲染策略', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: Scaffold(body: SettingsPage())),
      ),
    );
    await _scrollSettingsUntilVisible(tester, find.text('Markdown 编辑模式'));
    await tester.tap(find.text('Markdown 编辑模式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('源码模式'));
    await tester.pumpAndSettle();
    expect(display.markdownEditorMode, MarkdownEditorMode.source);
    expect(find.text('源码模式'), findsOneWidget);
  });

  testWidgets('Markdown 渲染模式可在性能优先与全文选择之间切换', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: Scaffold(body: SettingsPage())),
      ),
    );

    await _scrollSettingsUntilVisible(tester, find.text('长文加载与选择'));
    expect(find.text('分段渲染'), findsOneWidget);
    await tester.tap(find.text('长文加载与选择'));
    await tester.pumpAndSettle();

    expect(find.text('分段渲染'), findsWidgets);
    expect(find.text('整体渲染'), findsOneWidget);
    expect(find.textContaining('长文滚动更流畅'), findsOneWidget);
    expect(find.textContaining('支持跨越未显示段落'), findsOneWidget);
    await tester.tap(find.text('整体渲染'));
    await tester.pumpAndSettle();

    expect(display.markdownRenderingMode, MarkdownRenderingMode.wholeDocument);
    expect(find.text('整体渲染'), findsOneWidget);
  });

  testWidgets('Markdown 阅读器应用独立的正文配色和代码高亮主题', (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (_) async => null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final display = MoyueDisplayPreferences()
      ..setMarkdownThemeId('github-dark')
      ..setCodeThemeId('monokai');
    addTearDown(display.dispose);
    final document = ReadingDocument(
      id: 'styled-markdown',
      title: '排版测试.md',
      content:
          '# 标题\n\n正文\n\n```dart\nvoid main() {}\n```\n\n```\nplain code\n```',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(home: ReaderDetailPage(document: document)),
      ),
    );
    await tester.pump();

    final markdown = tester.widget<Markdown>(find.byType(Markdown));
    expect(markdown.styleSheet?.blockSpacing, 16);
    expect(markdown.styleSheet?.p?.color, const Color(0xFFE6EDF3));
    final codeDecoration =
        markdown.styleSheet?.codeblockDecoration as BoxDecoration;
    expect(codeDecoration.color, Colors.transparent);
    final codeBlock = tester.widget<MoyueCodeBlock>(
      find.byType(MoyueCodeBlock).first,
    );
    expect(
      ThemeData.estimateBrightnessForColor(codeBlock.palette.background),
      Brightness.dark,
    );
    expect(codeBlock.palette.background, isNot(const Color(0xFF0D1117)));
    expect(find.text('Dart'), findsOneWidget);
    expect(find.text('1 行'), findsNothing);
    expect(find.byTooltip('复制代码'), findsNWidgets(2));
    await tester.tap(find.byIcon(Icons.content_copy_rounded).first);
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(milliseconds: 180));
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    final codeCard = tester.widget<Container>(
      find.byKey(const ValueKey('moyue-code-block')).first,
    );
    final cardDecoration = codeCard.decoration as BoxDecoration;
    expect(cardDecoration.gradient, isNull);
    expect(cardDecoration.color, codeBlock.palette.background);
    expect(cardDecoration.borderRadius, BorderRadius.circular(8));
    expect(
      tester
          .widgetList<MoyueGlassIconButton>(find.byType(MoyueGlassIconButton))
          .map((button) => button.foregroundColor),
      everyElement(Colors.white),
    );
    expect(
      tester.widget<ScrollingTitle>(find.byType(ScrollingTitle)).style?.color,
      Colors.white,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is RichText &&
            widget.text.toPlainText().contains('void main() {}'),
      ),
      findsOneWidget,
    );
    await tester.drag(find.byType(Markdown), const Offset(0, -260));
    await tester.pump();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is RichText &&
            widget.text.toPlainText().contains('plain code'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('清空数据与缓存位于存储区且危险操作使用警告对话框', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: Scaffold(body: SettingsPage())),
      ),
    );

    await tester.scrollUntilVisible(
      find.text('清空全部数据'),
      280,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(find.text('清空缓存'), findsOneWidget);
    await tester.tap(find.text('清空全部数据'));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    expect(find.textContaining('不可撤销的危险操作'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('清空全部数据'),
      ),
      findsWidgets,
    );
  });

  testWidgets('清空缓存结果在没有 Material Scaffold 时仍可显示', (tester) async {
    const systemChannel = MethodChannel('com.moyue.application/system');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(systemChannel, (call) async {
      expect(call.method, 'clearCache');
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(systemChannel, null));
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: SettingsPage()),
      ),
    );

    await _scrollSettingsUntilVisible(tester, find.text('清空缓存'));
    await tester.tap(find.text('清空缓存'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, '清空缓存'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('缓存已清空'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_outline_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('字体大小使用 WheelView 并在应用前提示重启', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: Scaffold(body: SettingsPage())),
      ),
    );
    await _scrollSettingsUntilVisible(tester, find.text('字体大小'));
    await tester.tap(find.text('字体大小'));
    await tester.pumpAndSettle();

    final wheel = find.byKey(const ValueKey('app-font-size-wheel'));
    expect(wheel, findsOneWidget);
    await tester.drag(wheel, const Offset(0, -56));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.widgetWithText(FilledButton, '应用'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('需要重启墨阅'), findsOneWidget);
    expect(find.text('应用并重启'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });

  testWidgets('设置页点击玻璃透度打开带预览与预设的弹层并同步更新 Dock 和玻璃主题', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(MoyueApp(display: display));
    await _pumpIo(tester);
    await tester.tapAt(tester.getCenter(find.byIcon(Icons.tune_outlined).last));
    await tester.pump(const Duration(milliseconds: 500));

    // 主页显示固定简介、不展示变化数值，点击后在弹层内调节。
    expect(find.byKey(const ValueKey('glass-opacity-slider')), findsNothing);
    expect(find.text('Adjust bar and button translucency'), findsOneWidget);
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    final settingsScroll = find.descendant(
      of: find.byType(SettingsPage),
      matching: find.byType(CustomScrollView),
    );
    final settingsContent = tester.widget<CustomScrollView>(settingsScroll);
    await tester.tap(find.byIcon(Icons.opacity_rounded));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('glass-opacity-sheet')), findsOneWidget);
    final preview = tester.widget<ClipRSuperellipse>(
      find.byKey(const ValueKey('glass-opacity-preview')),
    );
    expect(preview.borderRadius, BorderRadius.circular(28));
    expect(
      find.byKey(const ValueKey('glass-opacity-preview-image')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('glass-opacity-preview-glass')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('glass-preset-clear')), findsOneWidget);
    expect(find.byKey(const ValueKey('glass-preset-soft')), findsOneWidget);
    expect(find.byKey(const ValueKey('glass-preset-frosted')), findsOneWidget);

    // 点按「雾面」预设（UI 100%）对应实际最大透度 65%（0.65）。
    await tester.tap(find.byKey(const ValueKey('glass-preset-frosted')));
    await tester.pumpAndSettle();
    expect(display.glassOpacity, closeTo(0.65, 0.001));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('glass-opacity-sheet')),
        matching: find.text('100%'),
      ),
      findsOneWidget,
    );

    // 点按「柔和」预设（UI 50%）对应实际 0.325。
    await tester.tap(find.byKey(const ValueKey('glass-preset-soft')));
    await tester.pumpAndSettle();
    expect(display.glassOpacity, closeTo(0.325, 0.001));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('glass-opacity-sheet')),
        matching: find.text('50%'),
      ),
      findsOneWidget,
    );

    // 临近区间高亮：拖动到约 80% 时仍在最大上限 0.65 以内且「雾面」被选中。
    final slider = find.byKey(const ValueKey('glass-opacity-slider'));
    expect(tester.widget(slider), isA<GlassSlider>());
    final rect = tester.getRect(slider);
    await tester.dragFrom(
      Offset(rect.left + rect.width * 0.5, rect.center.dy),
      Offset(rect.width * 0.32, 0),
    );
    await tester.pumpAndSettle();

    expect(display.glassOpacity, greaterThan(0.48));
    expect(display.glassOpacity, lessThanOrEqualTo(0.65));
    expect(
      tester.getSemantics(find.byKey(const ValueKey('glass-preset-frosted'))),
      matchesSemantics(
        isButton: true,
        hasTapAction: true,
        hasSelectedState: true,
        isSelected: true,
        label: 'Frosted',
      ),
    );
    final dock = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    final theme = tester.widget<GlassTheme>(find.byType(GlassTheme)).data;
    expect(dock.settings?.glassColor.a, display.glassOpacity);
    expect(theme.light.settings?.glassColor?.a, display.glassOpacity);
    expect(theme.dark.settings?.glassColor?.a, display.glassOpacity);
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)), same(app));
    expect(
      tester.widget<CustomScrollView>(settingsScroll),
      same(settingsContent),
    );

    Navigator.of(
      tester.element(find.byKey(const ValueKey('glass-opacity-sheet'))),
    ).pop();
    await tester.pumpAndSettle();

    await tester.tapAt(
      tester.getCenter(find.byIcon(Icons.menu_book_outlined).last),
    );
    await tester.pump(const Duration(milliseconds: 500));
    final buttons = tester.widgetList<MoyueGlassIconButton>(
      find.byType(MoyueGlassIconButton),
    );
    expect(buttons, isNotEmpty);
    expect(
      buttons.map((button) => button.settings?.glassColor.a),
      everyElement(display.glassOpacity),
    );
  });

  testWidgets('设置页点击纸纹外观打开含预览图、三种纸纹切换与强度滑块的弹层并实时同步背景', (
    tester,
  ) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    expect(display.paperStyle, MoyuePaperStyle.daolin);
    expect(display.paperTextureStrength, MoyuePaperAppearance.defaultStrength);

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: Scaffold(body: SettingsPage())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('纸纹外观'), findsOneWidget);
    expect(find.text('轻型书纸 60%'), findsOneWidget);

    await tester.tap(find.text('纸纹外观'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('paper-appearance-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('paper-appearance-preview')), findsOneWidget);
    final previewImage = tester.widget<Image>(
      find.byKey(const ValueKey('paper-appearance-preview-image')),
    );
    expect(
      (previewImage.image as AssetImage).assetName,
      'assets/textures/paper_preview_scene.webp',
    );
    expect(find.byKey(const ValueKey('paper-style-daolin')), findsOneWidget);
    expect(find.byKey(const ValueKey('paper-style-cotton')), findsOneWidget);
    expect(find.byKey(const ValueKey('paper-style-xuan')), findsOneWidget);
    expect(find.byKey(const ValueKey('paper-strength-slider')), findsOneWidget);

    // 切换棉浆纸与玉版素宣
    await tester.tap(find.byKey(const ValueKey('paper-style-cotton')));
    await tester.pumpAndSettle();
    expect(display.paperStyle, MoyuePaperStyle.cotton);

    await tester.tap(find.byKey(const ValueKey('paper-style-xuan')));
    await tester.pumpAndSettle();
    expect(display.paperStyle, MoyuePaperStyle.xuan);

    // 拖动纸纹强度滑块，实时更新强度值与百分比
    final slider = find.byKey(const ValueKey('paper-strength-slider'));
    expect(tester.widget(slider), isA<GlassSlider>());
    final rect = tester.getRect(slider);
    await tester.dragFrom(
      Offset(rect.left + rect.width * 0.6, rect.center.dy),
      Offset(rect.width * 0.3, 0),
    );
    await tester.pumpAndSettle();
    expect(display.paperTextureStrength, greaterThan(0.75));
    expect(display.paperTextureStrength, lessThanOrEqualTo(1.0));
  });

  testWidgets('设置页提供保存 RSS 图片到本地开关并可切换', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    expect(display.saveRssImagesLocally, isTrue);

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: Scaffold(body: SettingsPage())),
      ),
    );
    await tester.pumpAndSettle();

    await _scrollSettingsUntilVisible(tester, find.text('保存 RSS 图片到本地'));
    expect(find.text('保存 RSS 图片到本地'), findsOneWidget);
    final switchFinder = find.byKey(
      const ValueKey('保存 RSS 图片到本地-switch-touch-area'),
    );
    expect(switchFinder, findsOneWidget);

    await tester.tap(switchFinder);
    await tester.pumpAndSettle();
    expect(display.saveRssImagesLocally, isFalse);
  });

  testWidgets('设置页存储区提供图片压缩固定档位并默认均衡 75%', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(() {
      ImageCompressionService.instance.updatePreset(
        MoyueImageCompressionPreset.balanced,
      );
      display.dispose();
    });
    expect(display.imageCompressionPreset, MoyueImageCompressionPreset.balanced);

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: Scaffold(body: SettingsPage())),
      ),
    );
    await tester.pumpAndSettle();

    await _scrollSettingsUntilVisible(tester, find.text('图片压缩'));
    expect(find.text('图片压缩'), findsOneWidget);
    expect(find.text('均衡（75%）'), findsOneWidget);

    await tester.tap(find.text('图片压缩'));
    await tester.pumpAndSettle();

    expect(find.text('不压缩（原图）'), findsOneWidget);
    expect(find.text('高画质（90%）'), findsOneWidget);
    expect(find.text('省空间（60%）'), findsOneWidget);

    await tester.tap(find.text('省空间（60%）'));
    await tester.pumpAndSettle();
    expect(display.imageCompressionPreset, MoyueImageCompressionPreset.compact);
    expect(
      ImageCompressionService.instance.preset,
      MoyueImageCompressionPreset.compact,
    );
    expect(find.text('省空间（60%）'), findsOneWidget);

    await tester.tap(find.text('图片压缩'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('不压缩（原图）'));
    await tester.pumpAndSettle();
    expect(display.imageCompressionPreset, MoyueImageCompressionPreset.original);
    expect(
      ImageCompressionService.instance.preset,
      MoyueImageCompressionPreset.original,
    );
  });

  testWidgets('编辑器正文区最小高度覆盖剩余屏幕而非仅有一行', (tester) async {
    _mockLegacyKeyboard();
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: MarkdownEditorPage()),
      ),
    );
    await tester.pumpAndSettle();

    final bodyFieldFinder = find.byKey(const ValueKey('editor-body-min-height'));
    expect(bodyFieldFinder, findsOneWidget);
    final bodyField = tester.widget<TextField>(bodyFieldFinder);
    expect(bodyField.minLines, greaterThan(10));
    expect(bodyField.decoration?.filled, isFalse);

    final bodyEditable = find.descendant(
      of: bodyFieldFinder,
      matching: find.byType(EditableText),
    );
    expect(bodyEditable, findsOneWidget);
    expect(tester.getSize(bodyFieldFinder).height, greaterThanOrEqualTo(500));
    expect(tester.getSize(bodyEditable).height, greaterThanOrEqualTo(500));

    // 点击底部空白区域也能直接命中正文 EditableText 并获得焦点
    await tester.tapAt(const Offset(200, 720));
    await tester.pump();
    expect(tester.widget<EditableText>(bodyEditable).focusNode.hasFocus, isTrue);

    // 标题输入框同样不叠加全局表单灰底
    final allFields = tester.widgetList<TextField>(find.byType(TextField));
    for (final field in allFields) {
      expect(field.decoration?.filled, isFalse);
    }
  });

  testWidgets('新建空白文稿输入后删空或仅空白时可直接退出不保存，有正文无标题则自动命名', (
    tester,
  ) async {
    _mockLegacyKeyboard();
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    var poppedWith = const Object();

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    poppedWith =
                        await Navigator.of(context).push<ReadingDocument?>(
                          MaterialPageRoute(
                            builder: (_) => const MarkdownEditorPage(),
                          ),
                        ) ??
                        'discarded';
                  },
                  child: const Text('打开编辑器'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    // 1. 输入文字后删空（仅剩空白/换行）-> 点击返回直接退出不保存、不提示填标题
    await tester.tap(find.text('打开编辑器'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '临时输入');
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, '   \n  ');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('返回'));
    await tester.pumpAndSettle();
    expect(find.byType(MarkdownEditorPage), findsNothing);
    expect(find.text('请先填写文稿标题'), findsNothing);
    expect(poppedWith, 'discarded');

    // 2. 写了标题和正文并触发 900ms 自动保存后，再全部删空 -> 直接退出并删除自动保存的空草稿
    final draftStore = _RecordingEditorStorage();
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    poppedWith =
                        await Navigator.of(context).push<ReadingDocument?>(
                          MaterialPageRoute(
                            builder: (_) =>
                                MarkdownEditorPage(storage: draftStore),
                          ),
                        ) ??
                        'discarded';
                  },
                  child: const Text('打开自动保存编辑器'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开自动保存编辑器'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '临时标题');
    await tester.enterText(find.byType(TextField).last, '临时正文');
    await tester.pump(const Duration(milliseconds: 1000));
    expect(draftStore.savedIds, hasLength(1));

    // 全部删空后不再卡在「草稿已进入恢复队列」，可直接退出并清理临时文档
    await tester.enterText(find.byType(TextField).first, '');
    await tester.enterText(find.byType(TextField).last, '');
    await tester.pump();
    expect(find.text('草稿已进入恢复队列'), findsNothing);
    await tester.tap(find.bySemanticsLabel('返回'));
    await tester.pumpAndSettle();
    expect(find.byType(MarkdownEditorPage), findsNothing);
    expect(find.text('请先填写文稿标题'), findsNothing);
    expect(poppedWith, 'discarded');
    expect(draftStore.deletedIds, equals(draftStore.savedIds));

    // 3. 未写标题时由正文生成标题并保存
    await tester.tap(find.text('打开自动保存编辑器'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '真正写的正文内容');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('返回'));
    await tester.pumpAndSettle();
    expect(find.byType(MarkdownEditorPage), findsNothing);
    expect((poppedWith as ReadingDocument).title, '真正写的正文内容');
    expect((poppedWith as ReadingDocument).content, '真正写的正文内容');
  });

  testWidgets('二级子文件夹支持点击顶栏标题重命名，单选菜单也提供重命名入口', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final folder = LibraryFolder(
      id: 'nested-rename-root',
      name: '书库',
      documents: const [],
      updatedAt: DateTime(2026),
      subfolderPaths: const ['第一卷', '第一卷/草稿'],
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: Scaffold(
            body: LibraryPage(
              documents: const [],
              folders: [folder],
              loading: false,
            ),
          ),
        ),
      ),
    );

    // 进入一级文件夹 -> 单选子文件夹检查重命名入口
    await tester.tap(find.text('书库'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('第一卷'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('所选项目操作'));
    await tester.pumpAndSettle();
    expect(find.text('修改文件夹名称'), findsOneWidget);
    // 关闭菜单并退出多选
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第一卷'));
    await tester.pump();

    // 进入二级子文件夹 -> 点击顶栏标题即可弹出修改文件夹名称
    await tester.tap(find.text('第一卷'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('草稿'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('草稿'));
    await tester.pumpAndSettle();
    expect(find.text('修改文件夹名称'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    // 在二级子文件夹内点击新建 Markdown 同样直接打开编辑器
    await tester.tap(find.bySemanticsLabel('新建或导入文档'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建 Markdown'));
    await tester.pumpAndSettle();
    expect(find.byType(MarkdownEditorPage), findsOneWidget);
  });

  testWidgets('首页与文件夹页拖动文件或文件夹到删除区会弹出删除确认框', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final rootDoc = ReadingDocument(
      id: 'home-drag-del',
      title: '首页待删文档',
      content: '# 首页',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
      relativePath: 'markdown/home-drag-del/首页待删文档.md',
    );
    final folder = LibraryFolder(
      id: 'folder-drag-del',
      name: '待删目录',
      updatedAt: DateTime(2026),
      documents: [
        ReadingDocument(
          id: 'inside-drag-del',
          title: '目录待删文档',
          content: '# 目录',
          kind: DocumentKind.markdown,
          updatedAt: DateTime(2026),
          folderId: 'folder-drag-del',
          relativePath: 'markdown/folder-drag-del/inside.md',
        ),
      ],
    );

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: Scaffold(
            body: LibraryPage(
              documents: [rootDoc],
              folders: [folder],
              loading: false,
            ),
          ),
        ),
      ),
    );

    // 1. 首页拖动文档至底部删除目标
    final homeGesture = await tester.startGesture(
      tester.getCenter(find.text('首页待删文档')),
    );
    await tester.pump(const Duration(milliseconds: 650));
    await homeGesture.moveBy(const Offset(0, -20));
    await tester.pump();
    final homeDeleteTarget = find.byKey(const ValueKey('library-drag-delete'));
    expect(homeDeleteTarget, findsOneWidget);
    await homeGesture.moveTo(tester.getCenter(homeDeleteTarget));
    await tester.pump();
    await homeGesture.up();
    await tester.pumpAndSettle();
    expect(find.text('删除 1 个项目？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    // 取消删除后退出多选态，再进入文件夹页测试文件夹内拖动删除
    await tester.tap(find.text('首页待删文档'));
    await tester.pump();

    // 2. 文件夹内拖动文档至底部删除目标
    await tester.tap(find.text('待删目录'));
    await tester.pumpAndSettle();
    final folderGesture = await tester.startGesture(
      tester.getCenter(find.text('目录待删文档')),
    );
    await tester.pump(const Duration(milliseconds: 650));
    await folderGesture.moveBy(const Offset(0, -20));
    await tester.pump();
    final folderDeleteTarget = find.byKey(const ValueKey('folder-drag-delete'));
    expect(folderDeleteTarget, findsOneWidget);
    await folderGesture.moveTo(tester.getCenter(folderDeleteTarget));
    await tester.pump();
    await folderGesture.up();
    await tester.pumpAndSettle();
    expect(find.text('删除 1 个项目？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });

  test('reorderPartitionItems 支持单项与多选整组保持相对顺序重排并过滤无效落点', () {
    final items = ['A', 'B', 'C', 'D', 'E'];
    // 单项前移与后移
    expect(
      reorderPartitionItems<String, String>(
        current: items,
        movingKeys: const {'D'},
        keyOf: (s) => s,
        targetIndex: 1,
        insertAfter: false,
      ),
      ['A', 'D', 'B', 'C', 'E'],
    );
    // 多选整组 {A, D} 移到 B 后面，保持 A 在 D 前的相对顺序
    expect(
      reorderPartitionItems<String, String>(
        current: items,
        movingKeys: const {'A', 'D'},
        keyOf: (s) => s,
        targetIndex: 1,
        insertAfter: true,
      ),
      ['B', 'A', 'D', 'C', 'E'],
    );
    // 落点在自身选中项上或顺序无变化时返回 null
    expect(
      reorderPartitionItems<String, String>(
        current: items,
        movingKeys: const {'A', 'D'},
        keyOf: (s) => s,
        targetIndex: 3,
        insertAfter: false,
      ),
      isNull,
    );
    expect(
      reorderPartitionItems<String, String>(
        current: items,
        movingKeys: const {'A'},
        keyOf: (s) => s,
        targetIndex: 1,
        insertAfter: false,
      ),
      isNull,
    );
  });

  testWidgets('多选拖动展示堆叠数量角标并同步压暗所有选中项，支持整组同区排序且禁止跨区穿插', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    LibraryFolder makeFolder(String id, String name) => LibraryFolder(
      id: id,
      name: name,
      documents: const [],
      updatedAt: DateTime(2026),
    );
    ReadingDocument makeDoc(String id, String title) => ReadingDocument(
      id: id,
      title: title,
      content: '# $title',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
      relativePath: 'markdown/$id/$title.md',
    );

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: Scaffold(
            body: LibraryPage(
              folders: [
                makeFolder('f1', '夹1'),
                makeFolder('f2', '夹2'),
                makeFolder('f3', '夹3'),
              ],
              documents: [
                makeDoc('d1', '文1'),
                makeDoc('d2', '文2'),
                makeDoc('d3', '文3'),
              ],
              loading: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. 多选 文1 + 文3，然后拖动 文1
    await tester.longPress(find.text('文1'));
    await tester.pump();
    await tester.tap(find.text('文3'));
    await tester.pump();

    final gesture = await tester.startGesture(tester.getCenter(find.text('文1')));
    await tester.pump(const Duration(milliseconds: 650));
    await gesture.moveBy(const Offset(0, 12));
    await tester.pump();

    // 浮卡使用 RepaintBoundary 纹理缓存，并显示多选数量角标「2」
    expect(
      find.byKey(const ValueKey('drag-feedback-repaint-boundary')),
      findsOneWidget,
    );
    final badge = find.byKey(const ValueKey('drag-selection-count-badge'));
    expect(badge, findsOneWidget);
    expect(find.descendant(of: badge, matching: find.text('2')), findsOneWidget);

    // 记录拖拽开始后的页面滚动视口实例：悬停跨行扫描期间不应触发整页 setState 重建
    final shellBeforeSweep = tester.widget<CustomScrollView>(
      find.byKey(const PageStorageKey('library-scroll')),
    );

    // 另一项选中文档「文3」同步压暗到 0.35
    final doc3Opacity = tester.widget<Opacity>(
      find
          .ancestor(
            of: find.text('文3'),
            matching: find.byType(Opacity),
          )
          .first,
    );
    expect(doc3Opacity.opacity, closeTo(0.35, 0.01));

    // 拖到文件夹「夹2」上方：不允许文件排入文件夹区（不出现排序插入线）
    final folder2Rect = tester.getRect(find.byKey(const ValueKey('lib-folder-row-f2')));
    await gesture.moveTo(Offset(folder2Rect.center.dx, folder2Rect.top + 6));
    await tester.pump();
    expect(find.byKey(const ValueKey('reorder-insert-line-top')), findsNothing);
    expect(find.byKey(const ValueKey('reorder-insert-line-bottom')), findsNothing);

    // 拖到「文2」下半区：亮起下缘插入线，且全程未重建整页 CustomScrollView
    final doc2Rect = tester.getRect(find.byKey(const ValueKey('lib-doc-row-d2')));
    await gesture.moveTo(Offset(doc2Rect.center.dx, doc2Rect.bottom - 8));
    await tester.pump();
    expect(find.byKey(const ValueKey('reorder-insert-line-bottom')), findsOneWidget);
    expect(
      tester.widget<CustomScrollView>(
        find.byKey(const PageStorageKey('library-scroll')),
      ),
      same(shellBeforeSweep),
    );

    await gesture.up();
    await tester.pumpAndSettle();

    // 验证新顺序：文件夹仍在上方 [夹1, 夹2, 夹3]，文档整组重排为 [文2, 文1, 文3]
    final yF1 = tester.getTopLeft(find.byKey(const ValueKey('lib-folder-row-f1'))).dy;
    final yF3 = tester.getTopLeft(find.byKey(const ValueKey('lib-folder-row-f3'))).dy;
    final yD2 = tester.getTopLeft(find.byKey(const ValueKey('lib-doc-row-d2'))).dy;
    final yD1 = tester.getTopLeft(find.byKey(const ValueKey('lib-doc-row-d1'))).dy;
    final yD3 = tester.getTopLeft(find.byKey(const ValueKey('lib-doc-row-d3'))).dy;
    expect(yF1, lessThan(yF3));
    expect(yF3, lessThan(yD2));
    expect(yD2, lessThan(yD1));
    expect(yD1, lessThan(yD3));

    // 2. 拖动文件夹「夹3」到「夹1」上缘 20% 热区：亮起上缘插入线并排到最前
    final f3Gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('lib-folder-row-f3'))),
    );
    await tester.pump(const Duration(milliseconds: 650));
    final folder1Rect = tester.getRect(find.byKey(const ValueKey('lib-folder-row-f1')));
    await f3Gesture.moveTo(Offset(folder1Rect.center.dx, folder1Rect.top + 6));
    await tester.pump();
    expect(find.byKey(const ValueKey('reorder-insert-line-top')), findsOneWidget);

    // 拖到文件区「文2」上：文件夹不能穿插排入文件区
    final doc2Now = tester.getRect(find.byKey(const ValueKey('lib-doc-row-d2')));
    await f3Gesture.moveTo(Offset(doc2Now.center.dx, doc2Now.top + 6));
    await tester.pump();
    expect(find.byKey(const ValueKey('reorder-insert-line-top')), findsNothing);
    expect(find.byKey(const ValueKey('reorder-insert-line-bottom')), findsNothing);

    // 回到「夹1」上缘松手，完成文件夹排序
    await f3Gesture.moveTo(Offset(folder1Rect.center.dx, folder1Rect.top + 6));
    await tester.pump();
    await f3Gesture.up();
    await tester.pumpAndSettle();

    final yF3After = tester.getTopLeft(find.byKey(const ValueKey('lib-folder-row-f3'))).dy;
    final yF1After = tester.getTopLeft(find.byKey(const ValueKey('lib-folder-row-f1'))).dy;
    final yF2After = tester.getTopLeft(find.byKey(const ValueKey('lib-folder-row-f2'))).dy;
    expect(yF3After, lessThan(yF1After));
    expect(yF1After, lessThan(yF2After));
  });

  testWidgets('文件夹页支持子文件夹与文档各自独立拖动排序且不穿插', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    final folder = LibraryFolder(
      id: 'sort-folder',
      name: '排序书库',
      updatedAt: DateTime(2026),
      subfolderPaths: const ['子A', '子B', '子C'],
      documents: [
        ReadingDocument(
          id: 'fd1',
          title: '内文1',
          content: '# 1',
          kind: DocumentKind.markdown,
          updatedAt: DateTime(2026, 1, 2),
          folderId: 'sort-folder',
          relativePath: 'markdown/sort-folder/fd1.md',
          logicalPath: '内文1.md',
        ),
        ReadingDocument(
          id: 'fd2',
          title: '内文2',
          content: '# 2',
          kind: DocumentKind.markdown,
          updatedAt: DateTime(2026, 1, 1),
          folderId: 'sort-folder',
          relativePath: 'markdown/sort-folder/fd2.md',
          logicalPath: '内文2.md',
        ),
      ],
    );

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: Scaffold(
            body: LibraryPage(
              documents: const [],
              folders: [folder],
              loading: false,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('排序书库'));
    await tester.pumpAndSettle();

    // 1. 拖动子文件夹「子C」到「子A」上缘排序
    final dirGesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('sub-dir-row-子C'))),
    );
    await tester.pump(const Duration(milliseconds: 650));
    final dirARect = tester.getRect(find.byKey(const ValueKey('sub-dir-row-子A')));
    await dirGesture.moveTo(Offset(dirARect.center.dx, dirARect.top + 6));
    await tester.pump();
    expect(find.byKey(const ValueKey('reorder-insert-line-top')), findsOneWidget);
    await dirGesture.up();
    await tester.pumpAndSettle();

    final yC = tester.getTopLeft(find.byKey(const ValueKey('sub-dir-row-子C'))).dy;
    final yA = tester.getTopLeft(find.byKey(const ValueKey('sub-dir-row-子A'))).dy;
    final yB = tester.getTopLeft(find.byKey(const ValueKey('sub-dir-row-子B'))).dy;
    expect(yC, lessThan(yA));
    expect(yA, lessThan(yB));

    // 2. 拖动文档「内文2」到「内文1」上缘排序
    final docGesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('folder-doc-row-fd2'))),
    );
    await tester.pump(const Duration(milliseconds: 650));
    final doc1Rect = tester.getRect(find.byKey(const ValueKey('folder-doc-row-fd1')));
    await docGesture.moveTo(Offset(doc1Rect.center.dx, doc1Rect.top + 8));
    await tester.pump();
    expect(find.byKey(const ValueKey('reorder-insert-line-top')), findsOneWidget);
    await docGesture.up();
    await tester.pumpAndSettle();

    final yFd2 = tester.getTopLeft(find.byKey(const ValueKey('folder-doc-row-fd2'))).dy;
    final yFd1 = tester.getTopLeft(find.byKey(const ValueKey('folder-doc-row-fd1'))).dy;
    expect(yB, lessThan(yFd2));
    expect(yFd2, lessThan(yFd1));
  });

  testWidgets('拖动后未移动位置或源条目离屏卸载时，松手与取消选择能彻底清理灰态和底部拖动胶囊', (
    tester,
  ) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final docs = [
      for (var i = 1; i <= 24; i++)
        ReadingDocument(
          id: 'doc-$i',
          title: '文稿 $i',
          content: '# $i',
          kind: DocumentKind.markdown,
          updatedAt: DateTime(2026, 1, 25 - i),
          folderId: 'single-doc-$i',
          relativePath: 'markdown/single-doc-$i/doc-$i.md',
          sortOrder: i - 1,
        ),
    ];

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: Scaffold(body: LibraryPage(documents: docs, loading: false)),
        ),
      ),
    );
    // 刻意在入场动画尚未完成前就触发拖动，验证不会因树结构变化丢失 onDragEnd。
    await tester.pump(const Duration(milliseconds: 50));

    final doc1Finder = find.byKey(const ValueKey('lib-doc-row-doc-1'));
    final doc2Finder = find.byKey(const ValueKey('lib-doc-row-doc-2'));
    final doc1Center = tester.getCenter(doc1Finder);

    // 1. 拖起 doc-1 滑到 doc-2 上半（不改变排序），再拖回原地松手
    final gesture1 = await tester.startGesture(doc1Center);
    await tester.pump(const Duration(milliseconds: 650));
    expect(find.byKey(const ValueKey('library-drag-delete')), findsOneWidget);
    final doc2Rect = tester.getRect(doc2Finder);
    await gesture1.moveTo(Offset(doc2Rect.center.dx, doc2Rect.top + 8));
    await tester.pump(const Duration(milliseconds: 40));
    await gesture1.moveTo(doc1Center);
    await tester.pump(const Duration(milliseconds: 40));
    await gesture1.up();
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('library-drag-delete')), findsNothing);
    expect(
      find.byKey(const ValueKey('library-drag-choose-target')),
      findsNothing,
    );
    // 取消选择后，选中状态与压暗灰态全部清除
    await tester.tap(find.text('文稿 1'));
    await tester.pumpAndSettle();
    expect(find.text('已选择 1 项'), findsNothing);
    expect(find.byKey(const ValueKey('library-drag-delete')), findsNothing);
    final opacities = tester.widgetList<Opacity>(
      find.descendant(of: doc1Finder, matching: find.byType(Opacity)),
    );
    for (final widget in opacities) {
      expect(widget.opacity, 1.0);
    }

    // 2. 拖起 doc-1 并持续拉至底部边缘自动滚动，直到 doc-1 离屏卸载后再取消松手
    final gesture2 = await tester.startGesture(tester.getCenter(doc1Finder));
    await tester.pump(const Duration(milliseconds: 650));
    expect(find.byKey(const ValueKey('library-drag-delete')), findsOneWidget);
    await gesture2.moveTo(const Offset(400, 560));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    // 拖回到非落点空白处并松手（此时 doc-1 已被 SliverList 回收卸载）
    await gesture2.moveTo(const Offset(10, 10));
    await tester.pump();
    await gesture2.up();
    await tester.pumpAndSettle();

    // 即使源 Draggable 已卸载，onDraggableCanceled 仍必须关闭拖动胶囊与灰态
    expect(find.byKey(const ValueKey('library-drag-delete')), findsNothing);
    expect(
      find.byKey(const ValueKey('library-drag-choose-target')),
      findsNothing,
    );

    // 滚回顶部后，doc-1 不可滞留灰态，轻点可干净取消选择
    final scrollView = tester.widget<CustomScrollView>(
      find.byKey(const PageStorageKey('library-scroll')),
    );
    scrollView.controller!.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tap(find.text('文稿 1'));
    await tester.pumpAndSettle();
    expect(find.text('已选择 1 项'), findsNothing);
    final restoredOpacities = tester.widgetList<Opacity>(
      find.descendant(of: doc1Finder, matching: find.byType(Opacity)),
    );
    for (final widget in restoredOpacities) {
      expect(widget.opacity, 1.0);
    }
  });
}

Future<void> _pumpIo(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 120)),
  );
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _scrollSettingsUntilVisible(
  WidgetTester tester,
  Finder target,
) async {
  await tester.scrollUntilVisible(
    target,
    180,
    scrollable: find
        .descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
}

class _ThrowingFilePicker extends FilePickerPlatform {
  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) => throw StateError('private/storage/path/image.png');
}

class _SelectedFilePicker extends FilePickerPlatform {
  _SelectedFilePicker(this.file);

  final PlatformFile file;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => file;
}

base class _MemoryPlatformFile extends PlatformFile {
  _MemoryPlatformFile({required this.name, required this.bytes});

  @override
  final String name;
  final Uint8List bytes;

  @override
  Uri get uri => Uri.dataFromBytes(bytes);

  @override
  Never get xFile => throw UnsupportedError('Not needed by this test');

  @override
  Future<int?> length() async => bytes.length;

  @override
  int? lengthSync() => bytes.length;

  @override
  Future<Uint8List> readAsBytes() async => bytes;

  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(bytes);
}

base class _DeferredPlatformFile extends PlatformFile {
  _DeferredPlatformFile({
    required this.name,
    required this.futureBytes,
    this.size = 0,
  });

  final int size;

  @override
  final String name;
  final Future<Uint8List> futureBytes;

  @override
  Uri get uri => Uri.parse('file:///$name');

  @override
  Never get xFile => throw UnsupportedError('Not needed by this test');

  @override
  Future<int?> length() async => size;

  @override
  int? lengthSync() => size;

  @override
  Future<Uint8List> readAsBytes() => futureBytes;

  @override
  Stream<Uint8List> readAsByteStream() => Stream.fromFuture(futureBytes);
}

class _RecordingEditorStorage implements MoyueStorageService {
  final List<String> savedIds = [];
  final List<String> deletedIds = [];

  @override
  Future<ReadingDocument> saveDocument({
    required String title,
    required String content,
    required DocumentKind kind,
    String? encoding,
    ReadingDocument? existingDocument,
    Map<String, Uint8List> attachedImages = const {},
    Map<String, int?> attachedImageCompressionQualities = const {},
    bool compressAttachedImages = true,
    bool cleanupUnusedImages = false,
  }) async {
    final id = existingDocument?.id ?? 'auto-draft-${savedIds.length + 1}';
    if (!savedIds.contains(id)) savedIds.add(id);
    return ReadingDocument(
      id: id,
      title: title,
      content: content,
      kind: kind,
      updatedAt: DateTime(2026),
      folderId: 'single-$id',
      relativePath: 'markdown/single-$id/$title.md',
    );
  }

  @override
  Future<void> deleteDocument(ReadingDocument document) async {
    deletedIds.add(document.id);
  }

  @override
  Future<int> cleanupUnreferencedImages(
    ReadingDocument document, {
    String? pendingContent,
  }) async => 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
