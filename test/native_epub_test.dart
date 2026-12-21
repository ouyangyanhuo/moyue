import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/native/epub.dart';
import 'package:moyue_application/services/book/book_reader_engine.dart';
import 'package:moyue_application/services/document_package_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/package_stores.dart';
import 'support/reader_samples.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late DiskPackageStore store;
  late DocumentPackageService service;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    root = await Directory.systemTemp.createTemp('moyue-epub-');
    store = DiskPackageStore(root);
    service = DocumentPackageService(store: store);
  });
  tearDown(() async {
    await service.close();
    await root.delete(recursive: true);
  });

  test('导入时保存偏移，本地直接读取 DEFLATE 和 STORE，缓存命中无需原书', () async {
    if (const String.fromEnvironment('MOYUE_CORE_TEST_LIBRARY').isNotEmpty) {
      expect(nativeEpubAvailable, isTrue);
    }
    final book = await service.importFile('测试.epub', sampleEpub());
    final index = (await service.loadBookIndex(book))!;
    expect(index.indexedEpub, isTrue);
    final path = (await service.localBookPath(book))!;
    BookReaderEngine open() =>
        BookReaderEngine.openLocalEpub(index, path, cache: service.readerCache);
    final db = await service.index;
    final entry = (await db.epubEntry(book.id, 'a.xhtml'))!;
    expect(entry.method, 8);
    if (nativeEpubAvailable) {
      // 移除测试副本的中央目录，证明读取正文和图片不会再遍历 ZIP。
      final file = await File(path).open(mode: FileMode.append);
      await file.truncate(await file.length() - 22);
      await file.close();
      expect(
        () => readNativeEpub(path, (
          offset: entry.offset,
          size: entry.size,
          method: 8,
          compressed: entry.compressed,
          crc: entry.crc ^ 1,
        )),
        throwsFormatException,
      );
    }
    final reader = open();
    final chapter = await reader.loadChapter(0);
    expect(chapter.html, contains('第 15 段'));
    expect(chapter.footnotes['fn1']!.text, '脚注内容');
    expect(chapter.epubAnchorSections['p23'], isNotNull);
    expect(await reader.loadResource('images/a.png'), [1, 2, 3, 4]);
    reader.dispose();
    await service.readerCache.flush();
    await File(path).delete();
    final recent = open();
    expect(await recent.loadChapter(0), same(chapter));
    recent.dispose();
    await service.close();
    final reopened = open();
    expect((await reopened.loadChapter(0)).toCache(), chapter.toCache());
    reopened.dispose();
  });

  test('v13 旧书首次阅读补齐文件定位，原书和书签保留', () async {
    final book = await service.importFile('旧书.epub', sampleEpub());
    final bookmark = await service.addBookBookmark(
      documentId: book.id,
      chapterIndex: 0,
      charOffset: 8,
      fraction: 0.1,
      chapterTitle: '标题',
      excerpt: '第 1 段',
    );
    await service.close();
    final db = await databaseFactoryFfi.openDatabase(
      await store.databasePath(),
    );
    await db.execute('DROP TABLE epub_entries');
    await db.execute('DROP TABLE reader_cache');
    await db.setVersion(13);
    await db.close();
    final index = (await service.loadBookIndex(book))!;
    expect(index.indexedEpub, isFalse);
    final reader = BookReaderEngine.openLocalEpub(
      index,
      (await service.localBookPath(book))!,
      cache: service.readerCache,
    );
    expect((await reader.loadChapter(0)).html, contains('第 2 段'));
    reader.dispose();
    if (nativeEpubAvailable) {
      expect((await service.loadBookIndex(book))!.indexedEpub, isTrue);
    }
    expect((await service.loadBookBookmarks(book.id)).single.id, bookmark.id);
  });
}
