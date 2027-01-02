import 'dart:async';
import 'dart:ui' show PointerDeviceKind;
import 'dart:ui' as ui show instantiateImageCodec;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/l10n/app_localizations.dart';
import 'package:moyue_application/services/book/txt_book_parser.dart';
import 'package:moyue_application/services/rss_image_batch.dart';
import 'package:moyue_application/app/moyue_app.dart';
import 'package:moyue_application/widgets/moyue_glass_strip.dart';
import 'package:moyue_application/features/library/library_page.dart';
import 'package:moyue_application/features/reader/document/document_reader_page.dart';
import 'package:moyue_application/features/editor/document_editor_page.dart';
import 'package:moyue_application/features/rss/rss_page.dart';
import 'package:moyue_application/features/settings/settings_page.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/image_compression_service.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/services/system_share_service.dart';
import 'package:moyue_application/widgets/scrolling_title.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:share_plus/share_plus.dart'
    show ShareParams, ShareResult, ShareResultStatus;

import 'support/settings.dart';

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

  testWidgets('Dock 按需创建页面，切换后保留状态并暂停隐藏页', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MoyueApp());
    await _pumpIo(tester);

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
    expect(find.byType(SettingsPage), findsOneWidget);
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
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('expanded-search')),
        matching: find.byType(MoyueGlassSlot),
      ),
      findsNWidgets(2),
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('expanded-search')),
        matching: find.byType(TextField),
      ),
      findsOneWidget,
    );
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
          home: DocumentEditorPage(),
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

  testWidgets('TXT 切换编码期间的输入保留，自动保存等待重读完成', (tester) async {
    final store = _RecordingEditorStorage();
    final doc = ReadingDocument(
      id: 'txt',
      title: 'a',
      content: 'abc',
      kind: DocumentKind.txt,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: DocumentEditorPage(document: doc, storage: store),
      ),
    );
    await tester.tap(find.byIcon(Icons.abc_rounded));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Latin-1'));
    await tester.tap(find.text('Latin-1'));
    // The save spinner runs while the controlled reload is pending.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(store.reloadRequested, isTrue);
    final body = find.byType(TextField).last;
    await tester.enterText(body, 'abc中文');
    await tester.pump(const Duration(seconds: 1));
    expect(store.savedIds, isEmpty);
    final newVersion = doc.updatedAt.add(const Duration(milliseconds: 1));
    store.reload.complete(
      doc.copyWith(
        content: 'abc',
        bookEncoding: 'latin1',
        updatedAt: newVersion,
      ),
    );
    await tester.pump();
    expect(tester.widget<TextField>(body).controller!.text, 'abc中文');
    expect(store.lastContent, 'abc中文');
    expect(store.encodings, ['latin1']);
    expect(store.lastExisting?.bookEncoding, 'latin1');
    expect(store.lastExisting?.updatedAt, newVersion);
    // The selection was honored. Latin-1 cannot store Chinese, so preserve
    // the draft and let the user explicitly retry as UTF-8.
    expect(store.savedIds, isEmpty);
    await tester.pumpAndSettle();
    expect(find.text('当前编码无法保存这些字符，请改用 UTF-8。'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('moyue-message-outside-area')));
    await tester.pumpAndSettle();
    expect(find.text('编码不兼容'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.abc_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('UTF-8'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(store.encodings, ['latin1', 'utf-8']);
    expect(find.text('编码不兼容'), findsNothing);
    expect(store.savedIds, ['txt']);
    expect(store.lastContent, 'abc中文');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('TXT 自动保存中选择编码会在写入后转码，不按新编码重读', (tester) async {
    final gate = Completer<void>();
    final store = _RecordingEditorStorage()..saveGate = gate;
    await tester.pumpWidget(
      MaterialApp(
        home: DocumentEditorPage(
          document: ReadingDocument(
            id: 'txt',
            title: 'a',
            content: 'a',
            kind: DocumentKind.txt,
            updatedAt: DateTime(2026),
            bookEncoding: 'utf-8',
          ),
          storage: store,
        ),
      ),
    );
    final body = find.byType(TextField).last;
    await tester.enterText(body, 'café');
    await tester.pump(const Duration(seconds: 1));
    expect(store.encodings, ['utf-8']);
    await tester.tap(find.byIcon(Icons.abc_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.ensureVisible(find.text('Latin-1'));
    await tester.tap(find.text('Latin-1'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    gate.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(store.reloadRequested, isFalse);
    expect(store.encodings, ['utf-8', 'latin1']);
    expect(store.lastContent, 'café');
    expect(tester.widget<TextField>(body).controller!.text, 'café');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('退出保存发生冲突时，等遮挡页面关闭后只弹一次并保留输入', (tester) async {
    final gate = Completer<void>();
    final store = _RecordingEditorStorage()
      ..conflict = true
      ..saveGate = gate;
    await tester.pumpWidget(
      MaterialApp(
        home: const Scaffold(body: Text('library')),
        initialRoute: '/editor',
        routes: {
          '/editor': (_) => DocumentEditorPage(
            document: ReadingDocument(
              id: 'doc',
              title: 'a',
              content: 'original',
              kind: DocumentKind.markdown,
              updatedAt: DateTime(2026),
            ),
            storage: store,
          ),
        },
      ),
    );
    final body = find.byType(TextField).last;
    await tester.enterText(body, 'draft');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.check_rounded).last);
    await tester.pump();
    expect(store.lastContent, 'draft');
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      navigator.push<void>(
        MaterialPageRoute(builder: (_) => const Scaffold(body: Text('cover'))),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    gate.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('cover'), findsOneWidget);
    expect(find.text('放弃本次修改'), findsNothing);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.text('放弃本次修改'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.text('放弃本次修改'), findsNothing);
    expect(tester.widget<TextField>(body).controller!.text, 'draft');
    expect(find.text('保存冲突'), findsOneWidget);
    // The covered exit must also release its latch for the next attempt.
    await tester.tap(find.byIcon(Icons.check_rounded).last);
    await tester.pumpAndSettle();
    expect(find.text('放弃本次修改'), findsOneWidget);
    await tester.tap(find.text('放弃本次修改'));
    await tester.pumpAndSettle();
    expect(find.text('library'), findsOneWidget);
    expect(store.savedIds, isEmpty);
    expect(store.deletedIds, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  for (final width in [390.0, 1100.0]) {
    testWidgets('过期快照退出前保留编辑内容并提示冲突 $width', (tester) async {
      tester.view.physicalSize = Size(width, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = _RecordingEditorStorage()..conflict = true;
      final locale = Locale(width < 500 ? 'en' : 'zh');
      final labels = lookupAppLocalizations(locale);
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DocumentEditorPage(
            document: ReadingDocument(
              id: 'doc',
              title: 'a',
              content: 'original',
              kind: DocumentKind.markdown,
              updatedAt: DateTime(2026),
            ),
            storage: store,
          ),
        ),
      );
      final body = find.byType(TextField).last;
      await tester.enterText(body, 'draft');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.check_rounded).last);
      await tester.pumpAndSettle();
      expect(find.text(labels.editorConflict), findsOneWidget);
      await tester.tap(find.text(labels.continueEditing));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(body).controller!.text, 'draft');
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('无标题文档恢复后保留已保存的 ID、格式和原文光标', (tester) async {
    final store = _RecordingEditorStorage();
    await tester.pumpWidget(MaterialApp(
      restorationScopeId: 'restore_saved_draft',
      home: DocumentEditorPage(storage: store),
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

  testWidgets('键盘弹出时工具栏跟随焦点，长文仍可滚动', (tester) async {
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
        child: const MaterialApp(home: DocumentEditorPage()),
      ),
    );
    await tester.pump();
    expect(find.byIcon(Icons.format_bold_rounded), findsNothing);

    await tester.tap(find.byType(TextField).last);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();

    expect(find.byIcon(Icons.format_bold_rounded), findsOneWidget);
    await tester.tap(find.byType(TextField).first);
    await tester.pump();
    expect(find.byIcon(Icons.format_bold_rounded), findsNothing);
    await tester.tap(find.byType(TextField).last);
    await tester.pump();
    expect(find.byIcon(Icons.format_bold_rounded), findsOneWidget);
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
    final dock = tester.getRect(
      find.byKey(const ValueKey('keyboard-format-dock')),
    );
    expect(dock.bottom, lessThanOrEqualTo(932 - 300));
  });

  testWidgets('编辑器顶部撤回重做分别作用于标题和正文', (tester) async {
    _mockLegacyKeyboard();
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: DocumentEditorPage()),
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
        child: const MaterialApp(home: DocumentEditorPage()),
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
        child: MaterialApp(home: DocumentEditorPage(document: document)),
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

  Future<void> startImport(WidgetTester tester, List<PlatformFile> files) async {
    final original = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _SelectedFilePicker(files);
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
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('不支持的文件显示导入失败且不读取内容', (tester) async {
    final file = _ImportFile('财务报表.pdf');
    await startImport(tester, [file]);
    await tester.pumpAndSettle();
    expect(file.reads, 0);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byKey(const ValueKey('moyue-floating-toast')), findsOneWidget);
    expect(find.text('导入失败'), findsOneWidget);
  });

  for (final (ext, limit) in [('md', 8), ('epub', 80), ('txt', 40)]) {
    testWidgets('$ext 超限时拒绝导入且不读取正文', (tester) async {
      final file = _ImportFile('large.$ext', size: limit * 1024 * 1024 + 1);
      await startImport(tester, [file]);
      await tester.pumpAndSettle();
      expect(file.reads, 0);
      expect(find.text('导入失败'), findsOneWidget);
      expect(find.text('正在导入电子书…'), findsNothing);
    });
  }

  testWidgets('导入文档包时显示进度，读取失败后关闭', (tester) async {
    final file = _ImportFile('笔记集合.moyue');
    await startImport(tester, [file]);
    expect(find.text('正在读取文档包…'), findsOneWidget);
    file.bytes.completeError(StateError('cancelled'));
    await tester.pumpAndSettle();
    expect(find.text('正在读取文档包…'), findsNothing);
    expect(find.text('导入失败'), findsOneWidget);
  });

  testWidgets('取消正在读取的文档包会停止批次，迟到的读取结果不会触发导入', (tester) async {
    final file = _ImportFile('同名.moyue');
    final next = _ImportFile('下一篇.md');
    await startImport(tester, [file, next]);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('正在读取文档包…'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('已取消导入'), findsOneWidget);
    expect(next.reads, 0);
    file.bytes.complete(Uint8List(0));
    await tester.pump();
    expect(find.text('导入失败'), findsNothing);
    expect(next.reads, 0);
  });

  testWidgets('导入长时间未收到数据时显示提醒并自动取消', (tester) async {
    final file = _ImportFile('等待.zip');
    await startImport(tester, [file]);
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('导入耗时较长，请耐心等待'), findsOneWidget);
    await tester.pump(const Duration(seconds: 20));
    expect(find.text('导入可能已停止响应'), findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.text('导入超时，已取消'), findsOneWidget);
    expect(find.text('正在读取文档包…'), findsNothing);
    file.bytes.complete(Uint8List(0));
  });

  testWidgets('批量导入跳过不支持的文件，读取失败后继续下一项', (tester) async {
    final pdf = _ImportFile('跳过.pdf');
    final first = _ImportFile('第一篇.md');
    final second = _ImportFile('第二篇.txt');
    await startImport(tester, [pdf, first, second]);
    expect(pdf.reads, 0);
    expect(find.text('正在导入 (2/3)…'), findsOneWidget);
    first.bytes.completeError(StateError('unreadable'));
    await tester.pumpAndSettle();
    expect(find.text('正在导入 (3/3)…'), findsOneWidget);
    second.bytes.completeError(StateError('unreadable'));
    await tester.pumpAndSettle();
    expect(find.text('导入失败'), findsOneWidget);
    expect(find.textContaining('正在导入'), findsNothing);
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
    expect(find.byType(DocumentEditorPage), findsOneWidget);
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
    await tester.pumpAndSettle();
    expect(find.text('已选择 1 项'), findsOneWidget);
    expect(find.byKey(const ValueKey('folder-selection-bottom-bar')), findsOneWidget);
    expect(find.bySemanticsLabel('所选项目操作'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('所选项目操作'));
    await tester.pumpAndSettle();
    expect(find.text('删除'), findsAtLeastNWidgets(1));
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

  testWidgets('仅可编辑的 Markdown 显示编辑入口', (tester) async {
    for (final (kind, readOnly) in [
      (DocumentKind.markdown, false),
      (DocumentKind.markdown, true),
      (DocumentKind.html, false),
    ]) {
      final document = ReadingDocument(
        id: '$kind-$readOnly',
        title: '阅读测试',
        content: '正文内容',
        kind: kind,
        updatedAt: DateTime(2026),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: DocumentReaderPage(
            key: ValueKey(document.id),
            document: document,
            readOnly: readOnly,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('返回'), findsOneWidget);
      final editable = kind == DocumentKind.markdown && !readOnly;
      expect(
        find.bySemanticsLabel('编辑 Markdown'),
        editable ? findsOneWidget : findsNothing,
      );
    }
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
      MaterialApp(home: DocumentReaderPage(document: document)),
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
      MaterialApp(home: DocumentReaderPage(document: document)),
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
      MaterialApp(home: DocumentReaderPage(document: document)),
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
      MaterialApp(home: DocumentReaderPage(document: document)),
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
      MaterialApp(home: DocumentReaderPage(document: document)),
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
      MaterialApp(home: DocumentReaderPage(document: document)),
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
    final display = await pumpSettingsPage(tester);

    expect(display.isInkMode, isFalse);
    await tester.tap(find.text('墨模式'));
    await tester.pumpAndSettle();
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

    await scrollSettingsUntilVisible(tester, find.text('HTML 网页引擎'));
    expect(find.text('HTML 网页引擎'), findsOneWidget);
    expect(display.htmlWebViewEnabled, isFalse);

    // 开关保持主页直控，并且不会误开详情。
    await tester.tap(find.byKey(const ValueKey('HTML 网页引擎-switch-touch-area')));
    await tester.pump();
    expect(display.htmlWebViewEnabled, isTrue);
    await tester.tap(find.byKey(const ValueKey('HTML 网页引擎-switch-touch-area')));
    await tester.pump();
    expect(display.htmlWebViewEnabled, isFalse);

    // 文字区域负责打开长说明，不会同时切换开关。
    await tester.tap(find.text('HTML 网页引擎'));
    await tester.pumpAndSettle();
    expect(display.htmlWebViewEnabled, isFalse);
    await tester.tap(
      find.byKey(const ValueKey('HTML 网页引擎-detail-switch-touch-area')),
    );
    await tester.pump();
    expect(display.htmlWebViewEnabled, isTrue);
  });

  testWidgets('应用自定义颜色会关闭动态配色', (tester) async {
    final display = await pumpSettingsPage(tester);
    final initial = display.customSeedArgb;

    await tester.tap(find.text('主题颜色'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('自定义颜色'));
    await tester.pumpAndSettle();

    final wheel = find.byKey(const ValueKey('custom-color-wheel'));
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
    final display = await pumpSettingsPage(tester);

    await scrollSettingsUntilVisible(tester, find.text('正文配色'));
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

    await scrollSettingsUntilVisible(tester, find.text('代码配色'));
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
    final display = await pumpSettingsPage(tester);
    await scrollSettingsUntilVisible(tester, find.text('Markdown 编辑模式'));
    await tester.tap(find.text('Markdown 编辑模式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('源码模式'));
    await tester.pumpAndSettle();
    expect(display.markdownEditorMode, MarkdownEditorMode.source);
    expect(find.text('源码模式'), findsOneWidget);
  });

  testWidgets('Markdown 显示代码语言并复制完整代码', (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? copied;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = call.arguments['text'] as String;
      }
      return null;
    });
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
        child: MaterialApp(home: DocumentReaderPage(document: document)),
      ),
    );
    await tester.pump();

    expect(find.text('Dart'), findsOneWidget);
    expect(find.byTooltip('复制代码'), findsNWidgets(2));
    await tester.tap(find.byIcon(Icons.content_copy_rounded).first);
    await tester.pumpAndSettle();
    expect(copied?.trim(), 'void main() {}');
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('清空数据与缓存位于存储区且危险操作使用警告对话框', (tester) async {
    await pumpSettingsPage(tester);
    await scrollSettingsUntilVisible(tester, find.text('清空全部数据'));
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

    await scrollSettingsUntilVisible(tester, find.text('清空缓存'));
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

  testWidgets('玻璃预设和滑块更新透明度，不重建应用和设置列表', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(MoyueApp(display: display));
    await _pumpIo(tester);
    await tester.tapAt(tester.getCenter(find.byIcon(Icons.tune_outlined).last));
    await tester.pump(const Duration(milliseconds: 500));
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    final settingsScroll = find.descendant(
      of: find.byType(SettingsPage),
      matching: find.byType(CustomScrollView),
    );
    final settingsContent = tester.widget<CustomScrollView>(settingsScroll);
    await tester.tap(find.byIcon(Icons.opacity_rounded));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('glass-preset-frosted')));
    await tester.pumpAndSettle();
    expect(display.glassOpacity, closeTo(0.65, 0.001));
    await tester.tap(find.byKey(const ValueKey('glass-preset-soft')));
    await tester.pumpAndSettle();
    expect(display.glassOpacity, closeTo(0.325, 0.001));
    final slider = find.byKey(const ValueKey('glass-opacity-slider'));
    final rect = tester.getRect(slider);
    await tester.dragFrom(
      Offset(rect.left + rect.width * 0.5, rect.center.dy),
      Offset(rect.width * 0.32, 0),
    );
    await tester.pumpAndSettle();

    expect(display.glassOpacity, greaterThan(0.48));
    expect(display.glassOpacity, lessThanOrEqualTo(0.65));
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)), same(app));
    expect(
      tester.widget<CustomScrollView>(settingsScroll),
      same(settingsContent),
    );

    Navigator.of(
      tester.element(find.byKey(const ValueKey('liquid-glass-sheet'))),
    ).pop();
    await tester.pumpAndSettle();
  });

  testWidgets('设置页可以切换纸纹并调节强度', (tester) async {
    final display = await pumpSettingsPage(tester);
    expect(display.paperStyle, MoyuePaperStyle.daolin);
    expect(display.paperTextureStrength, MoyuePaperAppearance.defaultStrength);

    await tester.tap(find.text('纸纹外观'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('paper-style-cotton')));
    await tester.pumpAndSettle();
    expect(display.paperStyle, MoyuePaperStyle.cotton);

    await tester.tap(find.byKey(const ValueKey('paper-style-xuan')));
    await tester.pumpAndSettle();
    expect(display.paperStyle, MoyuePaperStyle.xuan);

    // 拖动纸纹强度滑块，实时更新强度值与百分比
    final slider = find.byKey(const ValueKey('paper-strength-slider'));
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
    final display = await pumpSettingsPage(tester);
    expect(display.saveRssImagesLocally, isTrue);

    await scrollSettingsUntilVisible(tester, find.text('保存 RSS 图片到本地'));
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
    final display = await pumpSettingsPage(tester);
    addTearDown(() => ImageCompressionService.instance.updatePreset(
      MoyueImageCompressionPreset.balanced,
    ));
    expect(display.imageCompressionPreset, MoyueImageCompressionPreset.balanced);

    await scrollSettingsUntilVisible(tester, find.text('图片压缩'));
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
        child: const MaterialApp(home: DocumentEditorPage()),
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
                            builder: (_) => const DocumentEditorPage(),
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
    expect(find.byType(DocumentEditorPage), findsNothing);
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
                                DocumentEditorPage(storage: draftStore),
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
    expect(find.byType(DocumentEditorPage), findsNothing);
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
    expect(find.byType(DocumentEditorPage), findsNothing);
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
    expect(find.byType(DocumentEditorPage), findsOneWidget);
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
    // 单项拖动取消后不残留多选态，直接可点开文件夹测试文件夹内拖动删除
    expect(find.text('已选择 1 项'), findsNothing);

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

  testWidgets('多选拖离删除区后保留选择，整组排序不跨分区', (tester) async {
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

    final row = find.byKey(const ValueKey('lib-doc-row-d1'));
    final batchPress = await tester.startGesture(tester.getCenter(row));
    await tester.pump(const Duration(milliseconds: 650));
    final deleteZone = find.byKey(const ValueKey('library-drag-delete'));
    expect(deleteZone, findsOneWidget);
    await batchPress.moveTo(tester.getCenter(deleteZone));
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('松手删除 2 项'), findsOneWidget);

    // 移离删除舱到空白处松手取消，保留多选态且清理拖动浮层
    await batchPress.moveTo(const Offset(20, 20));
    await tester.pump();
    await batchPress.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('library-drag-delete')), findsNothing);
    expect(find.text('已选择 2 项'), findsOneWidget);
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('文1')),
    );
    await tester.pump(const Duration(milliseconds: 650));
    await gesture.moveBy(const Offset(0, 12));
    await tester.pump();
    final shellBeforeSweep = tester.widget<CustomScrollView>(
      find.byKey(const PageStorageKey('library-scroll')),
    );
    final folder2Rect = tester.getRect(
      find.byKey(const ValueKey('lib-folder-row-f2')),
    );
    await gesture.moveTo(Offset(folder2Rect.center.dx, folder2Rect.top + 6));
    await tester.pump();
    expect(find.byKey(const ValueKey('reorder-insert-line-top')), findsNothing);
    expect(
      find.byKey(const ValueKey('reorder-insert-line-bottom')),
      findsNothing,
    );

    // 拖到「文2」下半区：亮起下缘插入线，且全程未重建整页 CustomScrollView
    final doc2Rect = tester.getRect(
      find.byKey(const ValueKey('lib-doc-row-d2')),
    );
    await gesture.moveTo(Offset(doc2Rect.center.dx, doc2Rect.bottom - 8));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('reorder-insert-line-bottom')),
      findsOneWidget,
    );
    expect(
      tester.widget<CustomScrollView>(
        find.byKey(const PageStorageKey('library-scroll')),
      ),
      same(shellBeforeSweep),
    );

    await gesture.up();
    await tester.pumpAndSettle();

    double top(String id) =>
        tester.getTopLeft(find.byKey(ValueKey('lib-$id'))).dy;
    expect(top('folder-row-f3'), lessThan(top('doc-row-d2')));
    expect(top('doc-row-d2'), lessThan(top('doc-row-d1')));
    expect(top('doc-row-d1'), lessThan(top('doc-row-d3')));

    // 2. 拖动文件夹「夹3」到「夹1」上缘 20% 热区：亮起上缘插入线并排到最前
    final f3Gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('lib-folder-row-f3'))),
    );
    await tester.pump(const Duration(milliseconds: 650));
    final folder1Rect = tester.getRect(
      find.byKey(const ValueKey('lib-folder-row-f1')),
    );
    await f3Gesture.moveTo(Offset(folder1Rect.center.dx, folder1Rect.top + 6));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('reorder-insert-line-top')),
      findsOneWidget,
    );

    // 拖到文件区「文2」上：文件夹不能穿插排入文件区
    final doc2Now = tester.getRect(
      find.byKey(const ValueKey('lib-doc-row-d2')),
    );
    await f3Gesture.moveTo(Offset(doc2Now.center.dx, doc2Now.top + 6));
    await tester.pump();
    expect(find.byKey(const ValueKey('reorder-insert-line-top')), findsNothing);
    expect(
      find.byKey(const ValueKey('reorder-insert-line-bottom')),
      findsNothing,
    );

    // 回到「夹1」上缘松手，完成文件夹排序
    await f3Gesture.moveTo(Offset(folder1Rect.center.dx, folder1Rect.top + 6));
    await tester.pump();
    await f3Gesture.up();
    await tester.pumpAndSettle();

    expect(top('folder-row-f3'), lessThan(top('folder-row-f1')));
    expect(top('folder-row-f1'), lessThan(top('folder-row-f2')));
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

    Future<void> moveBefore(String source, String target) async {
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(ValueKey(source))),
      );
      await tester.pump(const Duration(milliseconds: 650));
      final rect = tester.getRect(find.byKey(ValueKey(target)));
      await gesture.moveTo(Offset(rect.center.dx, rect.top + 8));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    await moveBefore('sub-dir-row-子C', 'sub-dir-row-子A');
    await moveBefore('folder-doc-row-fd2', 'folder-doc-row-fd1');
    double top(String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dy;
    expect(top('sub-dir-row-子C'), lessThan(top('sub-dir-row-子A')));
    expect(top('sub-dir-row-子A'), lessThan(top('sub-dir-row-子B')));
    expect(top('sub-dir-row-子B'), lessThan(top('folder-doc-row-fd2')));
    expect(top('folder-doc-row-fd2'), lessThan(top('folder-doc-row-fd1')));
  });

  testWidgets('拖回原位或源条目离屏后取消，清除选择和拖动操作栏', (tester) async {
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

    void expectDragCleared() {
      expect(find.byKey(const ValueKey('library-drag-delete')), findsNothing);
      expect(
        find.byKey(const ValueKey('library-drag-choose-target')),
        findsNothing,
      );
      expect(find.text('已选择 1 项'), findsNothing);
    }

    expectDragCleared();

    // 2. 拖起 doc-1 并持续拉至底部边缘自动滚动区（投递舱上方），直到 doc-1 离屏卸载后再取消松手
    final gesture2 = await tester.startGesture(tester.getCenter(doc1Finder));
    await tester.pump(const Duration(milliseconds: 650));
    expect(find.byKey(const ValueKey('library-drag-delete')), findsOneWidget);
    await gesture2.moveTo(const Offset(400, 464));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    // 拖回到非落点空白处并松手（此时 doc-1 已被 SliverList 回收卸载）
    await gesture2.moveTo(const Offset(10, 10));
    await tester.pump();
    await gesture2.up();
    await tester.pumpAndSettle();

    // 源条目卸载后取消拖动，仍应关闭操作栏
    expectDragCleared();
    // 滚回顶部后仍可重新选择 doc-1
    final scrollView = tester.widget<CustomScrollView>(
      find.byKey(const PageStorageKey('library-scroll')),
    );
    scrollView.controller!.jumpTo(0);
    await tester.pumpAndSettle();
    expectDragCleared();
    await tester.longPress(doc1Finder);
    await tester.pumpAndSettle();
    expect(find.text('已选择 1 项'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('library-cancel-selection')));
    await tester.pumpAndSettle();
    expectDragCleared();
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
  _SelectedFilePicker(this.files);

  final List<PlatformFile> files;

  @override
  Future<List<PlatformFile>> pickFiles({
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
  }) async => files;
}

base class _ImportFile extends PlatformFile {
  _ImportFile(this.name, {this.size = 0});

  @override
  final String name;
  final int size;
  final bytes = Completer<Uint8List>();
  int reads = 0;

  @override
  Uri get uri => Uri.parse('file:///$name');

  @override
  Never get xFile => throw UnsupportedError('Not needed by this test');

  @override
  Future<int?> length() async => size;

  @override
  int? lengthSync() => size;

  @override
  Future<Uint8List> readAsBytes() {
    reads++;
    return bytes.future;
  }

  @override
  Stream<Uint8List> readAsByteStream() => Stream.fromFuture(readAsBytes());
}

class _RecordingEditorStorage implements MoyueStorageService {
  final reload = Completer<ReadingDocument>();
  Completer<void>? saveGate;
  final encodings = <String?>[];
  ReadingDocument? lastExisting;
  bool reloadRequested = false;
  bool conflict = false;
  String? lastContent;

  @override
  Future<ReadingDocument> updateTxtEncoding(
    ReadingDocument document,
    String encoding,
  ) {
    reloadRequested = true;
    return reload.future;
  }

  final List<String> savedIds = [];
  final List<String> deletedIds = [];

  @override
  Future<ReadingDocument> saveDocument({
    required String title,
    required String content,
    required DocumentKind kind,
    String? encoding,
    ReadingDocument? existingDocument,
    bool backgroundMarkdownSave = false,
    Map<String, Uint8List> attachedImages = const {},
    RssImageBatch? stagedImages,
    Map<String, int?> attachedImageCompressionQualities = const {},
    bool compressAttachedImages = true,
    bool cleanupUnusedImages = false,
  }) async {
    lastContent = content;
    lastExisting = existingDocument;
    encodings.add(encoding);
    if (saveGate != null) await saveGate!.future;
    if (conflict) throw const DocumentSaveConflict();
    if (encoding != null) encodeTxtBytes(content, encoding: encoding);
    final id = existingDocument?.id ?? 'auto-draft-${savedIds.length + 1}';
    if (!savedIds.contains(id)) savedIds.add(id);
    return ReadingDocument(
      id: id,
      title: title,
      content: content,
      kind: kind,
      bookEncoding: encoding,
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
