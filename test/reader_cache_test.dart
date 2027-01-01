import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/native/html.dart';
import 'package:moyue_application/native/html_sections.dart';
import 'package:moyue_application/services/book/epub_reader_engine.dart';
import 'package:moyue_application/services/document_package_service.dart';
import 'package:moyue_application/services/native_html_preprocessor.dart';
import 'package:moyue_application/services/reader_cache_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/package_stores.dart';
import 'support/reader_samples.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DocumentPackageService service;
  late Directory root;
  late String id;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    root = await Directory.systemTemp.createTemp('moyue-reader-cache-');
    addTearDown(() => root.delete(recursive: true));
    service = DocumentPackageService(store: MemoryPackageStore(root));
    addTearDown(service.close);
    id = (await service.importFile('doc.html', utf8.encode('<p>文档</p>'))).id;
  });

  test('缓存覆盖和删除精确记账，超限后分批淘汰，保留最近访问项', () async {
    final db = await service.index;
    for (var i = 0; i < 260; i++) {
      await db.writeReaderCache(id, '$i', 'a', 300);
    }
    await db.touchReaderCaches([(id, '0')]);
    await db.writeReaderCache(id, '259', '汉字', 100);
    expect(await db.readReaderCache(id, '1'), isNull);
    expect(await db.readReaderCache(id, '0'), 'a');
    expect(await db.readReaderCache(id, '259'), '汉字');
    final raw = await databaseFactoryFfi.openDatabase(db.databasePath);
    Future<int> usage() async => (await raw.rawQuery('SELECT total FROM reader_cache_usage')).single['total'] as int;
    expect(await usage(), 85);
    await service.deleteDocument((await service.loadDocuments()).single);
    expect(await usage(), 0);
  });

  test('冷启动尚未打开书库时清缓存不会保留上一会话内容', () async {
    await (await service.index).writeReaderCache(id, 'cold', 'old', 100);
    await service.close();
    await service.clearBookCaches();
    expect(await (await service.index).readReaderCache(id, 'cold'), isNull);
  });

  test('两级缓存遵守容量限制，清缓存后重新生成，损坏的记录不影响原文', () async {
    final cache = ReaderCacheService(
      () => service.index,
      memoryLimit: 260,
      diskLimit: 18,
    );
    var calls = 0;
    Future<String> get(String key) => cache.load<String>(
      id: id,
      signature: key,
      prepare: () async {
        calls++;
        return key;
      },
      encode: (s) => {'v': s},
      decode: (data) => data['v'],
      characters: (s) => s.length,
    );
    await get('A');
    await get('B');
    await cache.flush();
    await get('A');
    expect(calls, 2);
    cache.clearMemory();
    await get('A');
    await get('C');
    await cache.flush();
    final db = await service.index;
    expect(await db.readReaderCache(id, 'B'), isNull);
    expect(await db.readReaderCache(id, 'A'), isNotNull);
    await db.writeReaderCache(id, 'D', '{', 100);
    expect(await get('D'), 'D');
    await cache.flush();
    await service.clearBookCaches();
    expect(await db.readReaderCache(id, 'D'), isNull);
  });

  test('EPUB 清空内存后从磁盘恢复分块、脚注和书签，无需重新打开文件', () async {
    final bytes = sampleEpub(paragraphs: 80);
    final document = await service.importFile('test.epub', bytes);
    final book = (await service.loadBookIndex(document))!;
    final file = await File('${root.path}/test.epub').writeAsBytes(bytes);
    final cache = service.readerCache;

    Future<BookChapterContent> read() async {
      final engine = EpubReaderEngine.openLocalEpub(
        book,
        file.path,
        cache: cache,
      );
      try {
        return await engine.loadChapter(0);
      } finally {
        engine.dispose();
      }
    }

    final original = await read();
    await cache.flush();
    cache.clearMemory();
    await file.delete();
    final restored = await read();
    if (nativeHtmlAvailable) {
      final sections = restored.epubSections as HtmlSections;
      expect(sections.bytes, (original.epubSections as HtmlSections).bytes);
    }
    expect(restored.epubSections.last, original.epubSections.last);
    expect(restored.epubAnchorSections, original.epubAnchorSections);
    expect(restored.epubPositionIds, original.epubPositionIds);
    expect(restored.footnotes['fn1']!.text, '脚注内容');
    expect(restored.charCount, original.charCount);
    expect(restored.title, original.title);
  });

  test('长文的分块和锚点可以从磁盘恢复', () async {
    Future<PreparedNativeHtml> load(String body) =>
        NativeHtmlPreprocessor.prepareDocument(
          data: body,
          viewportWidth: 360,
          documentId: id,
          fingerprint: 'long',
          cache: service.readerCache,
        );
    final first = await load(
      '<article><h1>第一章</h1>${'<p>段落</p>' * 90}<p id="tail">末尾</p></article>',
    );
    expect(first.bytes.first, (nativeHtmlAvailable ? 'R' : 'H').codeUnitAt(0));
    await service.readerCache.flush();
    service.readerCache.clearMemory();
    const key =
        'html:4:long:360.0:'
        '$defaultReportPeriod:$defaultReportWeights:$defaultReportAuthor:';
    final db = await service.index;
    final payload = await db.readReaderCache(id, key);
    expect(payload, isA<Uint8List>());
    expect(payload, first.bytes);
    final restored = await load('');
    expect(restored.sections.last.html, first.sections.last.html);
    expect(restored.sections.last.html, contains('</article>'));
    expect(restored.anchorSections['tail'], restored.sections.length - 1);
    expect(restored.bytes, first.bytes);

    // 损坏记录应按原文重新生成，不把残缺数据交给渲染器。
    await service.readerCache.flush();
    service.readerCache.clearMemory();
    await db.writeReaderCache(id, key, Uint8List.fromList([0x52, 1]), 1024);
    final rebuilt = await load('<p>重新生成</p>');
    expect(rebuilt.sections.single.html, contains('重新生成'));
  });

  test('HTML 的 512 KiB 单条缓存上限按字节计算', () async {
    final cache = service.readerCache;
    Future<Uint8List> load(int size) => cache.load<Uint8List>(
      id: id,
      signature: 'size-$size',
      prepare: () async => Uint8List(size),
      encode: (bytes) => bytes,
      byteLength: (bytes) => bytes.length,
      decodeBytes: (bytes) => bytes,
    );
    const limit = 512 * 1024;
    await load(limit);
    final over = await load(limit + 1);
    expect(await load(limit + 1), same(over));
    await cache.flush();
    final db = await service.index;
    expect(await db.readReaderCache(id, 'size-$limit'), isA<Uint8List>());
    expect(await db.readReaderCache(id, 'size-${limit + 1}'), isNull);
  });

  test('HTML 重新打开时复用分块，样式、宽度和正文变化均使旧结果失效', () async {
    var color = 'red';
    Future<PreparedNativeHtml> load({
      double width = 360,
      String title = '正文',
    }) => NativeHtmlPreprocessor.prepareDocument(
      data:
          '<LINK rel="stylesheet" href="style.css"><h1>$title</h1><p>二</p><p id="last">三</p>',
      viewportWidth: width,
      documentId: id,
      fingerprint: title,
      cache: service.readerCache,
      resourceLoader: (_) async => utf8.encode('h1{color:$color}'),
    );
    final first = await load();
    expect(await load(), same(first));
    await service.readerCache.flush();
    service.readerCache.clearMemory();
    final disk = await load();
    expect(disk.bytes, first.bytes);
    expect(disk.bytes.first, 'H'.codeUnitAt(0));
    expect(disk.anchorSections, first.anchorSections);
    expect(disk.anchorSections['moyue-heading-0'], 0);
    expect(disk.sections.length, 3);
    color = 'blue';
    final updated = await load();
    expect(updated.sections.first.html, contains('color:blue'));
    expect(await load(width: 500), isNot(same(updated)));
    expect((await load(title: '新正文')).sections.first.html, contains('新正文'));
    await service.clearBookCaches();
    expect(await load(), isNot(same(updated)));
  });
}
