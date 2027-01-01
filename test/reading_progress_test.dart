import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/features/reader/document/chunked_markdown_view.dart';
import 'package:moyue_application/features/reader/document/markdown_chunk_preparation.dart';
import 'package:moyue_application/core/markdown/markdown_chunker.dart';
import 'package:moyue_application/features/reader/document/document_reader_page.dart';
import 'package:moyue_application/features/reader/document/native_html_view.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/reading_progress_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

final class _CountingPreferences extends InMemorySharedPreferencesAsync {
  _CountingPreferences() : super.empty();

  final requests = <Set<String>?>[];

  @override
  Future<Map<String, Object>> getPreferences(
    GetPreferencesParameters parameters,
    SharedPreferencesOptions options,
  ) {
    requests.add(parameters.filter.allowList);
    return super.getPreferences(parameters, options);
  }
}

void main() {
  test('连续勾选跳过中间版本，最后一次失败时保留上次保存结果和指纹', () async {
    final original = ReadingDocument(
      id: 'tasks', title: '任务', content: '   ', contentFingerprint: 'initial',
      kind: DocumentKind.markdown, updatedAt: DateTime(2026),
    );
    final edits = MarkdownTaskEdits(original)..content = 'x  ';
    final writes = <String>[];
    final first = Completer<ReadingDocument>();
    final saving = edits.save((existing, text) async {
      writes.add(text);
      if (writes.length == 1) return first.future;
      expect(existing.contentFingerprint, 'first');
      throw StateError('写入失败');
    });
    edits.content = 'xx ';
    edits.content = 'xxx';
    first.complete(original.copyWith(content: 'x  ', contentFingerprint: 'first'));
    await expectLater(saving, throwsStateError);
    expect(writes, ['x  ', 'xxx']);
    expect(edits.saved.content, 'x  ');
    expect(edits.saved.contentFingerprint, 'first');
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  const progress = ReadingProgress(
    offset: 650,
    extent: 1000,
    layout: 'old',
    textScale: 1.2,
  );

  test('长 Markdown 后台分段保留标题定位并复用同一份结果', () async {
    final text = List.generate(
      600,
      (index) => '# Section $index\n\n${'Paragraph for reading. ' * 6}',
    ).join('\n\n');
    final expected = splitMarkdownIntoChunks(text);
    final pending = prepareMarkdownChunks('worker-test', text);
    expect(prepareMarkdownChunks('worker-test', text), same(pending));
    final prepared = await pending;
    final headingOffset = text.indexOf('# Section 420');
    expect(prepared.isMultiChunk, isTrue);
    expect(
      prepared.chunkIndexForCharOffset(headingOffset),
      expected.chunkIndexForCharOffset(headingOffset),
    );
    expect(await prepareMarkdownChunks('worker-test', text), same(prepared));
  });

  test('书库进度合并为一次读取并忽略损坏与缺少的记录', () async {
    final platform = _CountingPreferences();
    SharedPreferencesAsyncPlatform.instance = platform;
    final service = ReadingProgressService();
    final preferences = SharedPreferencesAsync();
    await preferences.setInt(ReadingProgressService.keyFor('invalid'), 12);
    await service.save('a/同名', progress);
    await service.save('other', progress);
    final result = await service.readMany([
      'a/同名',
      'a/同名',
      'missing',
      'invalid',
    ]);
    expect(result.keys, ['a/同名']);
    expect(result.values.single.offset, progress.offset);
    expect(platform.requests, [
      {'a/同名', 'missing', 'invalid'}.map(ReadingProgressService.keyFor).toSet(),
    ]);
  });

  test('阅读进度按 ID 隔离且可从新的服务实例读回', () async {
    final store = ReadingProgressService();
    final first = store.save('a/同名', progress);
    final second = store.save(
      'b/同名',
      const ReadingProgress(
        offset: 10,
        extent: 1000,
        layout: 'old',
        textScale: 1,
      ),
    );
    await Future.wait([first, second]);
    final restored = await ReadingProgressService().read('a/同名');
    expect(restored?.offset, 650);
    expect(restored?.textScale, 1.2);
    expect((await store.read('b/同名'))?.offset, 10);
    expect(await store.read('new'), isNull);
    expect(ReadingProgress.decode('{broken'), isNull);
    expect(
      ReadingProgress.decode(
        '{"version":1,"layout":"a","offset":-1,"extent":20,"textScale":1}',
      ),
      isNull,
    );
  });

  test('相同排版使用像素位置，排版改变按比例恢复且不越界', () {
    expect(progress.target(2000, 'old'), 650);
    expect(progress.target(2000, 'new'), 1300);
    expect(progress.target(100, 'old'), 100);
    expect(progress.target(0, 'new'), 0);
  });

  testWidgets('有阅读记录时正文第一次绘制就在目标位置', (tester) async {
    final pending = Completer<ReadingProgress?>();
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final doc = ReadingDocument(
      id: 'first-visible-restoration',
      title: '恢复阅读',
      content: List.generate(100, (i) => '第 $i 段正文').join('\n\n'),
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: DocumentReaderPage(
            document: doc,
            initialProgress: pending.future,
          ),
        ),
      ),
    );
    expect(find.byType(Markdown), findsNothing);
    pending.complete(
      const ReadingProgress(
        offset: 600,
        extent: 1000,
        layout: 'previous layout',
        textScale: 1.2,
      ),
    );
    await tester.pump();
    expect(find.byType(Markdown), findsOneWidget);
    final position = _position(tester);
    final first = position.pixels;
    // ListView estimates unbuilt child extents on frame 1, so allow a small
    // tolerance while still verifying the first paint lands near 60%.
    expect(first, closeTo(position.maxScrollExtent * 0.6, 60));
    await tester.pump(const Duration(seconds: 2));
    expect(position.pixels, first);
  });

  testWidgets('持续滚动合并写入且退出立即提交最后位置', (tester) async {
    final service = ReadingProgressService();
    final session = ReadingProgressSession('throttle', service);
    for (var i = 0; i < 20; i++) {
      session.record(
        ReadingProgress(
          offset: i.toDouble(),
          extent: 100,
          layout: 'a',
          textScale: 1,
        ),
      );
    }
    expect(await service.read('throttle'), isNull);
    await tester.pump(const Duration(milliseconds: 850));
    expect((await service.read('throttle'))?.offset, 19);
    session.record(progress);
    session.dispose();
    expect((await service.read('throttle'))?.offset, 650);
  });

  testWidgets('Markdown 退出重开恢复并允许用户继续向上阅读', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final doc = ReadingDocument(
      id: 'restore-segmented',
        title: '相同名称.md',
        content: List.generate(
          160,
          (i) => '第 $i 段，这是用于阅读位置恢复的正文。',
        ).join('\n\n'),
        kind: DocumentKind.markdown,
        updatedAt: DateTime(2026),
      );
      Widget app(ReadingDocument document) => DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(home: DocumentReaderPage(document: document)),
      );
      await tester.pumpWidget(app(doc));
      await tester.pumpAndSettle();
      await tester.drag(_verticalScroll(), const Offset(0, -1100));
      await tester.pumpAndSettle();
      final before = _position(tester).pixels;
      expect(before, greaterThan(900));
      final chunkedBefore = find.byType(ChunkedMarkdownView).evaluate().isNotEmpty
          ? tester
                .state<ChunkedMarkdownViewState>(
                  find.byType(ChunkedMarkdownView),
                )
                .captureAnchor()
          : null;
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      final savedBefore = await ReadingProgressService.instance.read(doc.id);
      if (chunkedBefore != null) {
        expect(savedBefore?.sectionIndex, chunkedBefore.sectionIndex);
        expect(
          savedBefore?.sectionOffset,
          closeTo(chunkedBefore.sectionOffset, 2),
        );
      } else {
        expect(savedBefore?.offset, closeTo(before, 1));
      }

      // Rename/move preserve the stable identity, and consequently its history.
      await tester.pumpWidget(
        app(doc.copyWith(title: '已重命名.md', folderId: 'moved')),
      );
      await tester.pumpAndSettle();
      if (chunkedBefore != null) {
        final restoredAnchor = tester
            .state<ChunkedMarkdownViewState>(find.byType(ChunkedMarkdownView))
            .captureAnchor()!;
        expect(restoredAnchor.sectionIndex, chunkedBefore.sectionIndex);
        expect(
          restoredAnchor.sectionOffset,
          closeTo(chunkedBefore.sectionOffset, 4),
        );
      } else {
        expect(_position(tester).pixels, closeTo(before, 2));
      }
      final beforeUpPixels = _position(tester).pixels;
      await tester.drag(_verticalScroll(), const Offset(0, 350));
      await tester.pumpAndSettle();
      final after = _position(tester).pixels;
      expect(after, lessThan(beforeUpPixels));
      final chunkedAfter = find.byType(ChunkedMarkdownView).evaluate().isNotEmpty
          ? tester
                .state<ChunkedMarkdownViewState>(
                  find.byType(ChunkedMarkdownView),
                )
                .captureAnchor()
          : null;
      await tester.pump(const Duration(milliseconds: 1600));
      expect(_position(tester).pixels, closeTo(after, 1));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      final savedAfter = await ReadingProgressService.instance.read(doc.id);
      if (chunkedAfter != null) {
        expect(savedAfter?.sectionIndex, chunkedAfter.sectionIndex);
        expect(
          savedAfter?.sectionOffset,
          closeTo(chunkedAfter.sectionOffset, 2),
        );
      } else {
        expect(savedAfter?.offset, closeTo(after, 1));
      }
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox());
      await ReadingProgressService.instance.read(doc.id);
    });

  testWidgets('原生 HTML 重开恢复；打开其他同名文档仍从顶部开始', (tester) async {
    final doc = ReadingDocument(
      id: 'html-progress',
      title: '相同名称',
      content: List.generate(100, (i) => '<p>HTML 第 $i 段正文。</p>').join(),
      kind: DocumentKind.html,
      updatedAt: DateTime(2026),
    );
    Future<void> open(ReadingDocument document) async {
      await tester.pumpWidget(
        MaterialApp(home: DocumentReaderPage(document: document)),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pumpAndSettle();
    }

    await open(doc);
    await tester.drag(_verticalScroll(), const Offset(0, -800));
    await tester.pumpAndSettle();
    // 双向列表以恢复块为原点，直接检查屏幕上同一段文字的位置。
    final paragraph = find.textContaining('HTML 第 21 段', findRichText: true);
    final before = tester.getTopLeft(paragraph).dy;
    expect(before, inInclusiveRange(0, 600));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await open(doc);
    expect(tester.getTopLeft(paragraph).dy, closeTo(before, 2));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await open(doc.copyWith(id: 'another-html'));
    expect(_position(tester).pixels, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('损坏的阅读记录不影响打开文档', (tester) async {
    await SharedPreferencesAsync().setString(
      ReadingProgressService.keyFor('broken'),
      '{bad',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: DocumentReaderPage(
          document: ReadingDocument(
            id: 'broken',
            title: '坏记录',
            content: '正文',
            kind: DocumentKind.markdown,
            updatedAt: DateTime(2026),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_position(tester).pixels, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('通过 documentReaderRoute 打开未加载正文的文档，滚动退出后再打开能恢复原位置', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final tempDir = Directory.systemTemp.createTempSync('moyue_progress_');
    addTearDown(() => tempDir.deleteSync(recursive: true));
    final file = File('${tempDir.path}${Platform.pathSeparator}long.md');
    final body = List.generate(
      70,
      (i) => '## 第 ${i + 1} 节\n\n这是用于测试通过真实路由打开并恢复阅读位置的正文内容，包含多段文字以便产生足够长的滚动行程。',
    ).join('\n\n');
    file.writeAsStringSync(body);
    final unloadedDoc = ReadingDocument(
      id: 'route-unloaded-doc',
      title: '真实路由恢复测试',
      content: '',
      contentLoaded: false,
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
      filePath: file.path,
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
                    unloadedDoc,
                    titleHeroTag: 'hero-route-unloaded',
                  ),
                ),
                child: const Text('打开文档'),
              ),
            ),
          ),
        ),
      ),
    );

    // First open, scroll down deeply, then pop back.
    await tester.tap(find.text('打开文档'));
    await tester.pump();
    for (var i = 0; i < 10 && find.byType(ChunkedMarkdownView).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 80));
    }
    await tester.pumpAndSettle();
    expect(find.byType(ChunkedMarkdownView), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      await tester.drag(_verticalScroll(), const Offset(0, -600));
      await tester.pumpAndSettle();
    }
    final savedAnchor = tester
        .state<ChunkedMarkdownViewState>(find.byType(ChunkedMarkdownView))
        .captureAnchor()!;
    expect(savedAnchor.fraction, greaterThan(0.2));

    navKey.currentState!.pop();
    await tester.pumpAndSettle();
    final stored = await ReadingProgressService.instance.read(unloadedDoc.id);
    expect(stored?.sectionIndex, savedAnchor.sectionIndex);
    expect(stored?.sectionOffset, closeTo(savedAnchor.sectionOffset, 2));

    // Reopen the same unloaded document via documentReaderRoute.
    await tester.tap(find.text('打开文档'));
    await tester.pump();
    for (var i = 0; i < 10 && find.byType(ChunkedMarkdownView).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 80));
    }
    await tester.pumpAndSettle();
    final restoredAnchor = tester
        .state<ChunkedMarkdownViewState>(find.byType(ChunkedMarkdownView))
        .captureAnchor()!;
    expect(restoredAnchor.sectionIndex, savedAnchor.sectionIndex);
    expect(restoredAnchor.sectionOffset, closeTo(savedAnchor.sectionOffset, 4));
  });

  testWidgets('带源 Hero 且使用返回按钮、HTML、滚轮滚动退出后重开均恢复阅读位置', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final tempDir = Directory.systemTemp.createTempSync('moyue_hero_prog_');
    addTearDown(() => tempDir.deleteSync(recursive: true));

    // 1. Short/medium Markdown (< 4096 chars) with real source MoyueTitleHero
    final mdFile = File('${tempDir.path}${Platform.pathSeparator}med.md');
    final mdBody = List.generate(
      40,
      (i) => '## 章节 ${i + 1}\n\n这是中等长度正文段落，用来测试带源 Hero 和返回按钮退出后的恢复。',
    ).join('\n\n');
    expect(mdBody.length, lessThan(4096));
    mdFile.writeAsStringSync(mdBody);
    final mdDoc = ReadingDocument(
      id: 'hero-med-md',
      title: '带 Hero 恢复测试',
      content: '',
      contentLoaded: false,
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
      filePath: mdFile.path,
    );

    // 2. HTML document via documentReaderRoute
    final htmlFile = File('${tempDir.path}${Platform.pathSeparator}doc.html');
    htmlFile.writeAsStringSync(
      List.generate(80, (i) => '<p>HTML 第 $i 段正文内容用于恢复位置测试。</p>').join(),
    );
    final htmlDoc = ReadingDocument(
      id: 'hero-html-doc',
      title: 'HTML 路由恢复测试',
      content: '',
      contentLoaded: false,
      kind: DocumentKind.html,
      updatedAt: DateTime(2026),
      filePath: htmlFile.path,
    );

    final navKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          navigatorKey: navKey,
          home: Builder(
            builder: (context) => Scaffold(
              body: Column(
                children: [
                  TextButton(
                    onPressed: () => navKey.currentState!.push(
                      documentReaderRoute(
                        context,
                        mdDoc,
                        titleHeroTag: 'hero-tag-med-md',
                      ),
                    ),
                    child: const MoyueTitleHero(
                      tag: 'hero-tag-med-md',
                      title: '带 Hero 恢复测试',
                      style: TextStyle(fontSize: 16),
                      child: Text('带 Hero 恢复测试'),
                    ),
                  ),
                  TextButton(
                    onPressed: () => navKey.currentState!.push(
                      documentReaderRoute(
                        context,
                        htmlDoc,
                        titleHeroTag: 'hero-tag-html',
                      ),
                    ),
                    child: const Text('打开 HTML'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    Future<void> waitUntilScrollable() async {
      final verticalScrolls = find.descendant(
        of: find.byType(DocumentReaderPage),
        matching: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      );
      for (var i = 0; i < 15; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 80));
        if (verticalScrolls.evaluate().isNotEmpty &&
            _position(tester).maxScrollExtent > 0) {
          break;
        }
      }
      await tester.pumpAndSettle();
    }

    // Test 1: Medium MD with real source Hero + mouse wheel scroll + back button
    await tester.tap(find.text('带 Hero 恢复测试'));
    await tester.pump();
    await waitUntilScrollable();

    final center = tester.getCenter(_verticalScroll());
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(center));
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, 180)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    final wheelPixels = _position(tester).pixels;
    expect(wheelPixels, greaterThan(500), reason: 'center=$center');
    final wheelAnchor = find.byType(ChunkedMarkdownView).evaluate().isNotEmpty
        ? tester
              .state<ChunkedMarkdownViewState>(find.byType(ChunkedMarkdownView))
              .captureAnchor()
        : null;

    // Tap body to reveal collapsed chrome, then exit via back button (_leaveReader).
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.chevron_left_rounded));
    await tester.pumpAndSettle();

    // Reopen MD
    await tester.tap(find.text('带 Hero 恢复测试'));
    await tester.pump();
    await waitUntilScrollable();
    if (wheelAnchor != null) {
      final restoredWheel = tester
          .state<ChunkedMarkdownViewState>(find.byType(ChunkedMarkdownView))
          .captureAnchor()!;
      expect(restoredWheel.sectionIndex, wheelAnchor.sectionIndex);
      expect(restoredWheel.sectionOffset, closeTo(wheelAnchor.sectionOffset, 4));
    } else {
      expect(
        _position(tester).pixels,
        closeTo(wheelPixels, 4),
        reason: 'MD mouse-wheel reopen should restore',
      );
    }

    // Exit MD
    await tester.tap(find.byIcon(Icons.chevron_left_rounded));
    await tester.pumpAndSettle();

    // Test 2: HTML document via documentReaderRoute
    await tester.tap(find.text('打开 HTML'));
    await tester.pump();
    await waitUntilScrollable();
    await tester.drag(_verticalScroll(), const Offset(0, -900));
    await tester.pumpAndSettle();
    final htmlAnchor = tester
        .state<NativeHtmlViewState>(find.byType(NativeHtmlView))
        .captureAnchor()!;
    expect(htmlAnchor.sectionIndex, greaterThan(0));

    await tester.tapAt(center);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.chevron_left_rounded));
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开 HTML'));
    await tester.pump();
    await waitUntilScrollable();
    final restoredHtml = tester
        .state<NativeHtmlViewState>(find.byType(NativeHtmlView))
        .captureAnchor()!;
    expect(restoredHtml.sectionIndex, htmlAnchor.sectionIndex);
    expect(restoredHtml.sectionOffset, closeTo(htmlAnchor.sectionOffset, 4));
  });

  testWidgets('超长含代码块 Markdown 深度滚动后退出再打开不会回到顶部', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final tempDir = Directory.systemTemp.createTempSync('moyue_very_long_');
    addTearDown(() => tempDir.deleteSync(recursive: true));
    final file = File('${tempDir.path}${Platform.pathSeparator}huge.md');
    final body = List.generate(
      180,
      (i) => i % 6 == 0
          ? '## 第 ${i + 1} 章\n\n```dart\nvoid fn$i() {\n  final list = [1, 2, 3, 4, 5];\n  print(list.join(","));\n}\n```'
          : '第 ${i + 1} 段正文内容：${'深度滚动与代码块懒加载恢复测试段落。' * 3}',
    ).join('\n\n');
    file.writeAsStringSync(body);
    final doc = ReadingDocument(
      id: 'very-long-code-doc',
      title: '超长含代码块长文',
      content: '',
      contentLoaded: false,
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
      filePath: file.path,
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
                    doc,
                    titleHeroTag: 'hero-very-long',
                  ),
                ),
                child: const Text('打开超长文'),
              ),
            ),
          ),
        ),
      ),
    );

    Future<void> waitReady() async {
      for (var i = 0; i < 20 && find.byType(ChunkedMarkdownView).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 80));
      }
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('打开超长文'));
    await tester.pump();
    await waitReady();
    for (var i = 0; i < 12; i++) {
      await tester.drag(_verticalScroll(), const Offset(0, -600));
      await tester.pumpAndSettle();
    }
    final deepAnchor = tester
        .state<ChunkedMarkdownViewState>(find.byType(ChunkedMarkdownView))
        .captureAnchor()!;
    expect(deepAnchor.sectionIndex, greaterThan(1));
    expect(deepAnchor.fraction, greaterThan(0.3));

    navKey.currentState!.pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开超长文'));
    await tester.pump();
    await waitReady();
    final restoredState = tester.state<ChunkedMarkdownViewState>(
      find.byType(ChunkedMarkdownView),
    );
    expect(restoredState.anchorIndex, deepAnchor.sectionIndex);
    final restoredAnchor = restoredState.captureAnchor()!;
    expect(restoredAnchor.sectionIndex, deepAnchor.sectionIndex);
    expect(restoredAnchor.sectionOffset, closeTo(deepAnchor.sectionOffset, 4));
    // Reopening at a deep anchor must still allow scrolling smoothly upward.
    await tester.drag(_verticalScroll(), const Offset(0, 600));
    await tester.pumpAndSettle();
    final upwardAnchor = restoredState.captureAnchor()!;
    expect(upwardAnchor.fraction, lessThan(restoredAnchor.fraction));
  });

  testWidgets('目录按位置跳到未挂载的第二个同名 Markdown 标题', (tester) async {
    final document = ReadingDocument(
      id: 'repeated-heading',
      title: '重复标题定位',
      content: '# 同名\n\n${'📝 段落内容。\n\n' * 900}## **同名**\n\n末段已显示',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      MaterialApp(home: DocumentReaderPage(document: document)),
    );
    await tester.pumpAndSettle();
    final last = find.textContaining('末段已显示', findRichText: true);
    expect(last, findsNothing);
    await tester.tap(find.bySemanticsLabel('目录'));
    await tester.pumpAndSettle();
    final headings = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.text('同名'),
    );
    expect(headings, findsNWidgets(2));
    await tester.tap(headings.last);
    await tester.pumpAndSettle();
    expect(last, findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  test('splitMarkdownIntoChunks 保护围栏代码块、公式块并保留引用式链接定义', () {
    final source = [
      for (var i = 0; i < 18; i++)
        '## 第 ${i + 1} 节\n\n请参考 [文档链接][ref1]，${'测试段落文本内容。' * 12}',
      '```dart\n\nvoid keepTogether() {\n\n  print("not split");\n}\n```',
      '\$\$\n\n\\sum_{i=1}^n x_i\n\n\$\$',
      for (var i = 0; i < 10; i++) '后续段落 $i：${'更多 Markdown 正文。' * 10}',
      '[ref1]: https://example.com/docs',
    ].join('\n\n');

    final chunkDoc = splitMarkdownIntoChunks(source);
    expect(chunkDoc.isMultiChunk, isTrue);
    expect(chunkDoc.chunks.length, greaterThan(3));
    // Code block and math block must stay intact inside a single chunk.
    expect(
      chunkDoc.chunks.where((c) => c.text.contains('void keepTogether')).length,
      1,
    );
    final codeChunk = chunkDoc.chunks.firstWhere(
      (c) => c.text.contains('void keepTogether'),
    );
    expect(codeChunk.text, contains('print("not split")'));
    final mathChunk = chunkDoc.chunks.firstWhere(
      (c) => c.text.contains(r'\sum_{i=1}^n x_i'),
    );
    expect(mathChunk.text.trim(), contains(r'$$'));
    // First chunk referencing [ref1] receives the reference definition.
    expect(
      chunkDoc.chunks.first.renderText,
      contains('[ref1]: https://example.com/docs'),
    );
    // Heading indices increase monotonically across chunks.
    expect(chunkDoc.chunks.first.firstHeadingIndex, 0);
    expect(chunkDoc.chunks.last.firstHeadingIndex, greaterThan(0));
  });
}

Finder _verticalScroll() => find
    .descendant(
      of: find.byType(DocumentReaderPage),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    )
    .first;

ScrollPosition _position(WidgetTester tester) =>
    tester.state<ScrollableState>(_verticalScroll()).position;
