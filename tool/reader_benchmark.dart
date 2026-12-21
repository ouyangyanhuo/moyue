// flutter test tool/reader_benchmark.dart -r expanded --dart-define=MOYUE_CORE_TEST_LIBRARY=<动态库绝对路径>
// 不传动态库参数即可对照 Dart 路径。测量数据准备阶段，不包含 Flutter 排版和绘制。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/native/epub.dart';
import 'package:moyue_application/native/html.dart';
import 'package:moyue_application/services/book/book_reader_engine.dart';
import 'package:moyue_application/services/book/epub_book_parser.dart';
import 'package:moyue_application/services/document_package_service.dart';
import 'package:moyue_application/services/native_html_preprocessor.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../test/support/package_stores.dart';
import '../test/support/reader_samples.dart';

Future<void> measure(
  String name,
  Future<void> Function() run, {
  Future<void> Function()? before,
}) async {
  final samples = <int>[];
  for (var i = 0; i < 8; i++) {
    await before?.call();
    final watch = Stopwatch()..start();
    await run();
    if (i > 0) samples.add(watch.elapsedMicroseconds);
  }
  samples.sort();
  // ignore: avoid_print
  print('$name median=${(samples[3] / 1000).toStringAsFixed(2)} ms');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('阅读数据准备耗时，预热一次，取七次中位数', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final root = await Directory.systemTemp.createTemp('moyue-reader-bench-');
    addTearDown(() => root.delete(recursive: true));
    final store = DocumentPackageService(store: DiskPackageStore(root));
    addTearDown(store.close);
    final epub = sampleEpub(paragraphs: 500, images: 2000);
    final book = await store.importFile('sample.epub', epub);
    final path = (await store.localBookPath(book))!;
    final html = sampleHtml(500);
    final longHtml = '<h1>长文</h1>${'<p>长文中文 &amp; 📖 <b>段落</b></p>' * 5000}';
    await measure('HTML 5000 paragraphs + first section', () async {
      final prepared = await NativeHtmlPreprocessor.prepareDocument(
        data: longHtml,
        viewportWidth: 400,
      );
      expect(prepared.sections.first.html, contains('长文'));
    });
    await measure('XHTML 5000 paragraphs + last section', () async {
      final chapter = sanitizeEpubChapter(
        chapterIndex: 0,
        title: '长文',
        chapterHref: 'a.xhtml',
        rawXhtml: longHtml,
      );
      expect(chapter.epubSections.last, contains('段落'));
    });
    final cache = store.readerCache;
    // ignore: avoid_print
    print('native EPUB=$nativeEpubAvailable HTML=$nativeHtmlAvailable');
    Future<void> openBook() async {
      final index = (await store.loadBookIndex(book))!;
      final engine = BookReaderEngine.openLocalEpub(index, path, cache: cache);
      final chapter = await engine.loadChapter(0);
      engine.dispose();
      expect(chapter.epubSections, isNotEmpty);
    }

    Future<void> clear() async {
      await cache.flush();
      await store.clearBookCaches();
    }

    Future<void> disk() async {
      await cache.flush();
      cache.clearMemory();
    }

    await measure('EPUB uncached', openBook, before: clear);
    await measure('EPUB disk', openBook, before: disk);
    await measure('EPUB memory', openBook);
    await measure('HTML parse', () async {
      expect(parseReaderHtml(html).body, isNotNull);
    });
    Future<void> prepareHtml() async {
      final result = await NativeHtmlPreprocessor.prepareDocument(
        data: html,
        viewportWidth: 400,
        fingerprint: 'benchmark',
        cache: cache,
        documentId: book.id,
      );
      expect(result.sections.length, greaterThan(1));
    }

    await measure('HTML uncached', prepareHtml, before: clear);
    await measure('HTML disk', prepareHtml, before: disk);
    await measure('HTML memory', prepareHtml);
  });
}
