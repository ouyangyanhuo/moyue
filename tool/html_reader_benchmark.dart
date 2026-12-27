// flutter test tool/html_reader_benchmark.dart，使用 MOYUE_CORE_TEST_LIBRARY 指定原生库。
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:moyue_application/features/reader/document/native_html_view.dart';
import 'package:moyue_application/native/html.dart';
import 'package:moyue_application/services/document_package_service.dart';
import 'package:moyue_application/services/native_html_preprocessor.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../test/support/package_stores.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('HTML 冷处理、内存命中与 SQLite 恢复', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final root = await Directory.systemTemp.createTemp('moyue-html-');
    addTearDown(() => root.delete(recursive: true));
    final service = DocumentPackageService(store: MemoryPackageStore(root));
    addTearDown(service.close);
    final cache = service.readerCache;
    final id = (await service.importFile(
      'sample.html',
      utf8.encode('<p>文档</p>'),
    )).id;
    final input = List.generate(
      1800,
      (i) => '<p id="p$i">第$i段，测试中文、图片地址与字符实体 &amp;。</p>',
    ).join();
    Future<PreparedNativeHtml> load(String fingerprint) =>
        NativeHtmlPreprocessor.prepareDocument(
          data: input,
          viewportWidth: 390,
          cache: cache,
          documentId: id,
          fingerprint: fingerprint,
        );
    final times = List.generate(3, (_) => <int>[]);
    for (var i = 0; i <= 5; i++) {
      final watch = Stopwatch()..start();
      final cold = await load('sample$i');
      final coldUs = watch.elapsedMicroseconds;
      await cache.flush();
      watch.reset();
      final memory = await load('sample$i');
      final memoryUs = watch.elapsedMicroseconds;
      expect(memory, same(cold));
      cache.clearMemory();
      watch.reset();
      final disk = await load('sample$i');
      final diskUs = watch.elapsedMicroseconds;
      expect(disk.sections.last.html, cold.sections.last.html);
      expect(disk.anchorSections['p1799'], disk.sections.length - 1);
      await cache.flush();
      if (i == 0) continue;
      times[0].add(coldUs);
      times[1].add(memoryUs);
      times[2].add(diskUs);
    }
    for (final list in times) {
      list.sort();
    }
    debugPrint(
      'native=$nativeHtmlAvailable, cold/memory/disk (us): ${times.map((list) => list[2]).join("/")}',
    );
  });

  testWidgets('HTML 连续跨块跳转时统计实际挂载量', (tester) async {
    final key = GlobalKey<NativeHtmlViewState>();
    final data = List.generate(
      200,
      (i) => '<section><h2>Section $i</h2><p>正文 $i</p></section>',
    ).join();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NativeHtmlView(key: key, data: data),
        ),
      ),
    );
    await tester.pumpAndSettle();
    int mountedBlocks() =>
        find.byType(HtmlWidget, skipOffstage: false).evaluate().length;
    final initial = mountedBlocks();
    var peak = initial;
    for (final target in [40, 80, 120, 160, 199, 0]) {
      final pending = key.currentState!.scrollToHeading(target);
      await tester.pumpAndSettle();
      expect(await pending, isTrue);
      if (mountedBlocks() > peak) peak = mountedBlocks();
    }
    debugPrint(
      'HTML mounted initial/peak/final: $initial/$peak/${mountedBlocks()}',
    );
  });
}
