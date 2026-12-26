import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/native/epub.dart';
import 'package:moyue_application/services/book/epub_book_parser.dart';
import 'package:moyue_application/services/book/epub_reader_engine.dart';
import 'package:moyue_application/services/package_import_task.dart';
import 'package:moyue_application/services/document_package_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/package_stores.dart';
import 'support/reader_samples.dart';
import 'support/text_epub.dart';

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
      expect(nativeEpubChapterAvailable, isTrue);
      expect(nativeEpubScanAvailable, isTrue);
    }
    final book = await service.importFile('测试.epub', sampleEpub());
    final index = (await service.loadBookIndex(book))!;
    expect(index.indexedEpub, isTrue);
    final path = (await service.localBookPath(book))!;
    EpubReaderEngine open() =>
        EpubReaderEngine.openLocalEpub(index, path, cache: service.readerCache);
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

  test('STORE 章节含 BOM 和嵌套标题，导入字数与本地正文保持一致', () async {
    const html =
        '\ufeff<html><head><style>p{}</style></head><BODY>'
        '<h2><b>第一</b> 章</h2><p>中　文 📖 &amp;</p>'
        '<SCRIPT>ignored</SCRIPT><style>ignored</style></BODY></html>';
    final bytes = sampleEpub(xhtml: html, storeChapter: true);
    final parsed = await parseEpubBookBytes(bytes: bytes, fallbackTitle: '书');
    final entry = parsed.entries['a.xhtml']!;
    expect(entry.method, 0);
    expect(parsed.spine.single.title, '第一 章');
    expect(parsed.totalChars, '第一章中文📖&amp;'.length);
    final file = await File('${root.path}/测试.epub').writeAsBytes(bytes);
    if (!nativeEpubChapterAvailable) return;
    final chapter = buildEpubChapter(
      readNativeEpubChapter(file.path, entry, 'Text'),
      chapterIndex: 0,
      title: '标题',
      baseDir: 'Text',
    );
    final expected = prepareEpubChapter(
      chapterIndex: 0,
      title: '标题',
      chapterHref: 'Text/a.xhtml',
      bytes: readNativeEpub(file.path, entry),
    );
    expect(chapter.toCache(), expected.toCache());
    expect(chapter.html, contains('📖'));
  });

  test('跨批次保留章节顺序，单线程与多线程结果相同', () async {
    final bytes = textEpub(List.generate(520, (i) => '章$i\n正文📖'));
    final book = await parseEpubBookBytes(bytes: bytes, fallbackTitle: '书');
    final batch = [
      for (var i = 0; i < 520; i++)
        (entry: book.entries['$i.xhtml']!, needTitle: i.isEven),
    ];
    var total = 0;
    for (var i = 0; i < batch.length; i++) {
      final expected = '章$i正文📖'.length;
      expect(book.spine[i].title, '章$i');
      expect(book.spine[i].charCount, expected);
      total += expected;
    }
    expect(book.totalChars, total);
    if (!nativeEpubScanAvailable) return;
    final serial = scanNativeEpub(bytes, batch, threads: 1);
    expect(scanNativeEpub(bytes, batch, threads: 4), serial);
    expect(serial.first.heading, '章0');
    expect(serial.last.heading, isNull);
  });

  test('正文忽略注释、属性内的大于号及脚本中的伪标签', () async {
    final bytes = sampleEpub(
      xhtml:
          '<body><!-- <h1>假</h1> -->'
          '<script>if (x < 2) "<h1>假</h1>"</script>'
          '<h1 data-x="a>b">真</h1><p>文</p></body>',
    );
    final parsed = await parseEpubBookBytes(bytes: bytes, fallbackTitle: '书');
    expect(parsed.spine.single.title, '真');
    expect(parsed.totalChars, 2);
  });

  test('损坏的章节不进入解析器或书库', () async {
    final bytes = sampleEpub(storeChapter: true);
    final parsed = await parseEpubBookBytes(bytes: bytes, fallbackTitle: '书');
    final entry = parsed.entries['a.xhtml']!;
    bytes[entry.offset + 30 + 'a.xhtml'.length + 1] ^= 1;
    final file = await File('${root.path}/bad.epub').writeAsBytes(bytes);
    expect(
      () => readNativeEpubChapter(file.path, entry, ''),
      throwsFormatException,
    );
    await expectLater(
      service.importFile('bad.epub', bytes),
      throwsFormatException,
    );
    expect(await service.loadDocuments(), isEmpty);
  }, skip: !nativeEpubScanAvailable);

  test('在章节进度更新时取消，未提交书籍，随后可重新导入', () async {
    final bytes = textEpub(List.generate(600, (i) => '章$i\n正文'));
    final task = PackageImportTask(isEpub: true);
    addTearDown(task.dispose);
    task.addListener(() {
      if (task.stage == ImportStage.extracting) task.cancel();
    });
    await expectLater(
      service.importFile('cancel.epub', bytes, task: task),
      throwsA(isA<ImportCancelled>()),
    );
    expect(task.total, 600);
    expect(await service.loadDocuments(), isEmpty);
    final book = await service.importFile('cancel.epub', bytes);
    expect(book.bookChapterCount, 600);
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
    final reader = EpubReaderEngine.openLocalEpub(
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
