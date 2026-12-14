import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:charset/charset.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/features/book/book_cover_thumbnail.dart';
import 'package:moyue_application/features/book/book_reader_page.dart';
import 'package:moyue_application/features/book/book_scroll_anchors.dart';
import 'package:moyue_application/features/book/txt_paginator.dart';
import 'package:moyue_application/features/reader/library_page.dart';
import 'package:moyue_application/features/reader/reader_detail_page.dart';
import 'package:moyue_application/features/reader/reader_overlay_tone_sampler.dart';
import 'package:moyue_application/l10n/app_localizations.dart';
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/book/book_reader_engine.dart';
import 'package:moyue_application/services/book/epub_book_parser.dart';
import 'package:moyue_application/services/book/txt_book_parser.dart';
import 'package:moyue_application/services/database/moyue_index_database.dart';
import 'package:moyue_application/services/document_package_service.dart';
import 'package:moyue_application/services/storage/package_file_store_base.dart';
import 'package:moyue_application/services/reading_progress_service.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// 1x1 opaque PNG bytes
final Uint8List _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
);

class _MemoryBookStore implements PackageFileStore {
  _MemoryBookStore(this.root);

  final Directory root;
  final Map<String, Uint8List> files = {};
  final reads = <String>[];

  @override
  Future<String> databasePath() async => p.join(root.path, 'books_index.db');

  @override
  Future<void> createFolder(String relativePath) async {
    files['$relativePath/'] = Uint8List(0);
  }

  @override
  Future<void> writeFiles(Map<String, Uint8List> newFiles) async {
    files.addAll(newFiles);
  }

  @override
  Future<Uint8List> readBytes(String relativePath) async {
    reads.add(relativePath);
    final bytes = files[relativePath];
    if (bytes == null) throw StateError('missing $relativePath');
    return bytes;
  }

  @override
  Future<String> readText(String relativePath) async =>
      utf8.decode(await readBytes(relativePath));

  @override
  Future<bool> exists(String relativePath) async =>
      files.containsKey(relativePath);

  @override
  Future<void> deleteFile(String relativePath) async {
    files.remove(relativePath);
  }

  @override
  Future<void> deleteFolder(String relativePath) async {
    final prefix = '$relativePath/';
    files.removeWhere((key, _) => key == relativePath || key.startsWith(prefix));
  }

  @override
  Future<List<String>> listFiles(String relativeDir) async {
    final prefix = relativeDir.endsWith('/') ? relativeDir : '$relativeDir/';
    return [
      for (final key in files.keys)
        if (key.startsWith(prefix) && !key.endsWith('/')) key,
    ];
  }
}

class _LocalBookStore extends _MemoryBookStore implements LocalPackageFileStore {
  _LocalBookStore(super.root);

  @override
  Future<String> resolveLocalFile(String relativePath) async =>
      p.join(root.path, relativePath);

  @override
  Future<void> writeFiles(Map<String, Uint8List> newFiles) async {
    for (final entry in newFiles.entries) {
      final file = File(await resolveLocalFile(entry.key));
      await file.parent.create(recursive: true);
      await file.writeAsBytes(entry.value);
    }
  }

  @override
  Future<bool> exists(String relativePath) async =>
      File(await resolveLocalFile(relativePath)).exists();

  @override
  Future<Uint8List> readBytes(String relativePath) async {
    reads.add(relativePath);
    return File(await resolveLocalFile(relativePath)).readAsBytes();
  }
}

Uint8List _buildSampleEpubBytes({
  String chapterOneExtra = '',
  bool hasSection = false,
  Uint8List? cover,
  String caption = '',
  String? chapterOneBody,
  String chapterTwoExtra = '',
}) {
  final archive = Archive();
  void addText(String name, String content) {
    final data = utf8.encode(content);
    archive.addFile(ArchiveFile(name, data.length, data));
  }

  addText('mimetype', 'application/epub+zip');
  addText(
    'META-INF/container.xml',
    '''<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>''',
  );
  addText(
    'OEBPS/content.opf',
    '''<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>三体测试本</dc:title>
    <dc:creator>刘慈欣</dc:creator>
    <dc:description>一部关于宇宙与文明的科幻长篇。</dc:description>
    <meta name="cover" content="cover-img"/>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="cover-img" href="images/cover.png" media-type="image/png" properties="cover-image"/>
    <item id="ch1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="ch2" href="text/ch2.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine>
    <itemref idref="ch1"/>
    <itemref idref="ch2"/>
  </spine>
</package>''',
  );
  addText(
    'OEBPS/nav.xhtml',
    '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<body>
  <nav epub:type="toc">
    <ol>
      <li>
        <a href="text/ch1.xhtml">第一部 科学边界</a>
        <ol>
          <li><a href="text/ch1.xhtml">第一章 农场主假说</a></li>
          ${hasSection ? '<li><a href="text/ch1.xhtml#detail">目录小节入口</a></li>' : ''}
          <li><a href="text/ch2.xhtml">第二章 宇宙闪烁</a></li>
        </ol>
      </li>
    </ol>
  </nav>
</body>
</html>''',
  );
  chapterOneBody ??= '''
  <h1 style="text-align: center; color: #000000; background-color: #ffffff;">第一章 农场主假说</h1>
  <p style="color: red; font-size: 9px;">农场里有一群火鸡<a epub:type="noteref" href="#fn1">1</a>，每天上午十一点都会迎来食物。</p>
  <p>$caption<img src="../images/cover.png" alt="插图"/></p>
  <aside epub:type="footnote" id="fn1">这是关于物理规律普适性的著名思想实验。</aside>
  $chapterOneExtra''';
  addText(
    'OEBPS/text/ch1.xhtml',
    '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<body>
  $chapterOneBody
</body>
</html>''',
  );
  addText(
    'OEBPS/text/ch2.xhtml',
    '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml">
<body>
  <h1>第二章 宇宙闪烁</h1>
  <p>整个宇宙将为你闪烁，汪淼抬头望向北京静谧的夜空。</p>
  $chapterTwoExtra
</body>
</html>''',
  );
  cover ??= _tinyPng;
  archive.addFile(
    ArchiveFile('OEBPS/images/cover.png', cover.length, cover),
  );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

String _readingBlock(WidgetTester tester, String viewportKey) {
  final viewport = find.byKey(ValueKey(viewportKey));
  final bounds = tester.getRect(viewport);
  final readingLine = bounds.top + 6;
  BookScrollMarker? first;
  var firstTop = double.infinity;
  for (final marker in tester.widgetList<BookScrollMarker>(
    find.descendant(of: viewport, matching: find.byType(BookScrollMarker)),
  )) {
    final rect = tester.getRect(find.byWidget(marker));
    if (rect.bottom > readingLine && rect.top < bounds.bottom && rect.top < firstTop) {
      first = marker;
      firstTop = rect.top;
    }
  }
  expect(first, isNotNull);
  return first!.blockId;
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    sqflite.databaseFactory = databaseFactoryFfi;
  });

  group('TXT 解析、编码与智能分章', () {
    test('分页断点复用后内容、行首缩进和跨段分页与原排版一致', () {
      final paragraphs = ['前言。', '正文与表情🌻混合排版。' * 100, '后记。', '结束。' * 30];
      final chapter = BookChapterContent(
        chapterIndex: 1,
        title: '测试章节',
        charCount: 1200,
        paragraphs: paragraphs,
      );
      final pages = TxtPagination(
        layoutTxtChapterPages(
          chapterTitle: chapter.title,
          paragraphs: paragraphs,
          maxWidth: 235,
          maxHeight: 176,
          firstLineIndent: true,
          bodyStyle: const TextStyle(fontSize: 17, height: 1.7),
          titleStyle: const TextStyle(fontSize: 22),
          textDirection: TextDirection.ltr,
          textScaler: TextScaler.noScaling,
        ),
      );
      while (pages.addPage()) {}
      final restored = TxtPagination(const []);
      expect(restored.restoreBreaks('[1,1]', chapter, true), isFalse);
      expect(restored.restoreBreaks('invalid', chapter, true), isFalse);
      expect(
        restored.restoreBreaks(pages.encodeBreaks(), chapter, true),
        isTrue,
      );
      expect(restored.pages.length, greaterThan(3));
      expect(restored.pages.length, pages.pages.length);
      for (var i = restored.pages.length - 1; i >= 0; i--) {
        final expected = pages.pages[i];
        final actual = restored.pages[i];
        expect(
          findPageForCharOffset(restored.pages, expected.startCharOffset),
          i,
        );
        expect(actual.showChapterTitle, expected.showChapterTitle);
        expect(actual.scrollable, expected.scrollable);
        expect(
          actual.segments.map((e) => (e.text, e.indented, e.isParagraphEnd)),
          expected.segments.map((e) => (e.text, e.indented, e.isParagraphEnd)),
        );
      }
    });

    test('TXT 翻页后迟到的缓存不能让下一页重新显示上一页的内容', () {
      const chapter = BookChapterContent(
        chapterIndex: 0,
        title: '',
        charCount: 12,
        paragraphs: ['abcdefghijkl'],
      );
      final pagination = TxtPagination([
        for (var i = 0; i < 3; i++)
          TxtBookPage(
            pageIndex: i,
            showChapterTitle: false,
            segments: const [],
            startCharOffset: i * 4,
            endCharOffset: (i + 1) * 4,
          ),
      ]);
      expect(pagination.addPage(), isTrue);
      expect(pagination.addPage(), isTrue);
      // Encoded breaks 4, 6, 8, 12 would repeat 'gh' on page three.
      expect(pagination.restoreBreaks('[8,12,16,24]', chapter, false), isFalse);
      expect(pagination.addPage(), isTrue);
      expect(pagination.pages.last.startCharOffset, 8);
      expect(pagination.restoreBreaks('[8,16,24]', chapter, false), isTrue);
      expect(pagination.pages.last.segments.single.text, 'ijkl');
    });

    test('短题记保留在第一章，兼容已经跳过题记的旧索引', () async {
      const source = '献给读者\n第一章 黎明\n清晨到了。';
      final legacy = BookIndexData(
        documentId: 'txt-preface',
        encoding: 'utf-8',
        chapterCount: 1,
        totalChars: 12,
        fileSizeBytes: utf8.encode(source).length,
        toc: const [],
        spine: [
          BookSpineItem(
            index: 0,
            title: '第一章 黎明',
            charCount: 12,
            startOffset: source.indexOf('第一章'),
            endOffset: source.length,
          ),
        ],
      );
      final engine = await BookReaderEngine.open(
        document: ReadingDocument(
          id: 'txt-preface',
          title: '题记',
          content: '',
          kind: DocumentKind.txt,
          updatedAt: DateTime(2026),
        ),
        rawBytes: utf8.encode(source),
        existingIndex: legacy,
      );
      addTearDown(engine.dispose);
      expect(engine.index.spine.first.startOffset, 0);
      expect((await engine.loadChapter(0)).paragraphs, ['献给读者', '清晨到了。']);
    });

    test('TXT 分页按需生成，极矮视口保留内容和完整字符', () {
      final text = List.filled(36, '甲乙😀丙丁 。').join();
      final pagination = TxtPagination(
        layoutTxtChapterPages(
          chapterTitle: '首章',
          paragraphs: [text],
          maxWidth: 90,
          maxHeight: 34,
          bodyStyle: const TextStyle(fontSize: 40, height: 1.4),
          titleStyle: const TextStyle(fontSize: 45, height: 1.4),
          firstLineIndent: true,
          textDirection: TextDirection.ltr,
          textScaler: TextScaler.noScaling,
        ),
      );
      expect(pagination.addPage(), isTrue);
      expect(pagination.pages.single.scrollable, isTrue);
      expect(pagination.isComplete, isFalse);
      while (pagination.addPage()) {}
      final segments = pagination.pages.expand((page) => page.segments);
      expect(segments.map((segment) => segment.text).join(), text);
      expect(
        segments.every((segment) => !segment.text.runes.contains(0xfffd)),
        isTrue,
      );
    });
    test('自动识别 GBK 编码并准确切分中文前言与章节', () async {
      const sample = '''这是写在正文之前的一段较长楔子内容，用来介绍整个故事发生的背景与人物来历。

第一章 初入书海
清晨的阳光洒在书桌上，空气中带着淡淡的纸墨香气。
主角翻开了第一页。

第二章 风起云涌
夜幕降临，远处的山谷传来阵阵风声。''';
      final gbkBytes = Uint8List.fromList(gbk.encode(sample));
      final parsed = await parseTxtBookBytes(
        bytes: gbkBytes,
        fallbackTitle: '测试小说',
      );
      expect(parsed.encoding, TxtEncodingOption.gbkName);
      expect(parsed.spine.length, 3);
      expect(parsed.spine[0].title, '前言');
      expect(parsed.spine[1].title, '第一章 初入书海');
      expect(parsed.spine[2].title, '第二章 风起云涌');
      expect(parsed.totalChars, greaterThan(40));

      final engine = await BookReaderEngine.open(
        document: ReadingDocument(
          id: 'txt-1',
          title: '测试小说',
          content: '',
          kind: DocumentKind.txt,
          updatedAt: DateTime(2026),
        ),
        rawBytes: gbkBytes,
      );
      addTearDown(engine.dispose);

      final ch1 = await engine.loadChapter(1);
      expect(ch1.title, '第一章 初入书海');
      expect(ch1.paragraphs.length, 2);
      expect(ch1.paragraphs.first, contains('清晨的阳光'));
    });

    test('无章节标题的长文本按自然段自动切分章节', () {
      final buffer = StringBuffer();
      for (var i = 0; i < 600; i++) {
        buffer.writeln('这是一段没有明显章节标题的散文随笔内容，用来验证自动按自然段切分章节的能力，编号为 $i。');
      }
      final split = splitTxtChapters(buffer.toString(), fallbackTitle: '散文集');
      expect(split.spine.length, greaterThanOrEqualTo(2));
      expect(split.spine.first.title, '第 1 节');
      expect(split.spine[1].title, '第 2 节');
    });
  });

  group('EPUB 3 解析与样式清洗', () {
    test('本地 EPUB 文件流按章读取并复用归档，支持重复读取资源', () async {
      final root = await Directory.systemTemp.createTemp('moyue_epub_stream_');
      addTearDown(() => root.delete(recursive: true));
      final file = File(p.join(root.path, '按需读取.epub'));
      final bytes = _buildSampleEpubBytes();
      await file.writeAsBytes(bytes);
      final parsed = await parseEpubBookBytes(
        bytes: bytes,
        fallbackTitle: '测试',
      );
      final engine = BookReaderEngine.openLocalEpub(
        BookIndexData(
          documentId: 'local',
          chapterCount: parsed.spine.length,
          totalChars: parsed.totalChars,
          fileSizeBytes: bytes.length,
          spine: parsed.spine,
          toc: parsed.toc,
        ),
        file.path,
      );
      addTearDown(engine.dispose);
      expect((await engine.loadChapter(1)).html, contains('整个宇宙'));
      expect(engine.peekChapter(0), isNull);
      expect(await engine.loadResource('OEBPS/images/cover.png'), _tinyPng);
      expect((await engine.loadChapter(0)).footnotes, contains('fn1'));
      expect(await engine.loadResource('OEBPS/images/cover.png'), _tinyPng);
      expect(await engine.loadResource('../../outside'), isNull);
    });

    test('长章按完整块建索引，保留图文段、表格与内部锚点', () {
      final chapter = sanitizeEpubChapter(
        chapterIndex: 0,
        title: '正文',
        chapterHref: 'text/chapter.xhtml',
        rawXhtml:
            '<body>${'<p>测试内容</p>' * 50}'
            '<p id="mixed">图前<img src="foo.png" width="40" height="80">图后</p>'
            '<table><tr><td id="cell">表格</td></tr></table></body>',
      );
      expect(chapter.epubSections.length, greaterThan(2));
      expect(chapter.epubPositionIds, contains('mixed'));
      final target = chapter.epubAnchorSections['cell']!;
      expect(target, greaterThan(0));
      expect(chapter.epubSections[target], contains('<table>'));
      expect(chapter.epubSections[target], contains('</table>'));
      expect(chapter.epubSections.first, isNot(contains('图前')));
      expect(
        chapter.epubSections[chapter.epubAnchorSections['mixed']!],
        contains('text/foo.png'),
      );
    });

    test('长 EPUB 章节后台解包后仍可按需读取同书图片', () async {
      final bytes = _buildSampleEpubBytes(
        chapterOneExtra: '<p>${'持续阅读正文。' * 7000}</p>',
      );
      final engine = await BookReaderEngine.open(
        document: ReadingDocument(
          id: 'epub-background',
          title: '长章',
          content: '',
          kind: DocumentKind.epub,
          updatedAt: DateTime(2026),
        ),
        rawBytes: bytes,
      );
      addTearDown(engine.dispose);
      expect((await engine.loadChapter(0)).html, contains('持续阅读正文。'));
      expect(await engine.loadResource('OEBPS/images/cover.png'), _tinyPng);
      expect(await engine.loadResource('OEBPS/images/missing.png'), isNull);
    });
    test('提取元数据、封面、多级目录、脚注并清洗冲突样式与相对图片路径', () async {
      final epubBytes = _buildSampleEpubBytes();
      final parsed = await parseEpubBookBytes(
        bytes: epubBytes,
        fallbackTitle: '默认书名',
      );

      expect(parsed.title, '三体测试本');
      expect(parsed.author, '刘慈欣');
      expect(parsed.description, contains('科幻长篇'));
      expect(parsed.coverBytes, isNotNull);
      expect(parsed.spine.length, 2);
      expect(parsed.toc.length, 1);
      expect(parsed.toc.first.children.length, 2);

      final engine = await BookReaderEngine.open(
        document: ReadingDocument(
          id: 'epub-1',
          title: parsed.title,
          content: '',
          kind: DocumentKind.epub,
          updatedAt: DateTime(2026),
        ),
        rawBytes: epubBytes,
      );
      addTearDown(engine.dispose);

      final ch1 = await engine.loadChapter(0);
      expect(ch1.html, isNotNull);
      // 冲突颜色与字号被剥离，合理居中保留
      expect(ch1.html, isNot(contains('background-color')));
      expect(ch1.html, isNot(contains('font-size')));
      expect(ch1.html, contains('text-align: center'));
      // 相对图片路径归一化为归档根路径
      expect(ch1.html, contains('OEBPS/images/cover.png'));
      // 脚注被抽取并改写为 moyue-footnote:// 协议
      expect(ch1.html, contains('moyue-footnote://fn1'));
      expect(ch1.footnotes['fn1']?.text, contains('思想实验'));

      final coverResource = await engine.loadResource('OEBPS/images/cover.png');
      expect(coverResource, equals(_tinyPng));
    });
  });

  group('SQLite 电子书存储、迁移与书签持久化', () {
    test('v11 升级保留正文，分页断点按排版分别保存并可清理', () async {
      final root = await Directory.systemTemp.createTemp('moyue_book_v11_');
      addTearDown(() => root.delete(recursive: true));
      final store = _MemoryBookStore(root);
      final service = DocumentPackageService(store: store);
      addTearDown(service.close);
      final book = await service.importFile(
        '缓存.txt',
        utf8.encode('第一章 开篇\n正文。'),
      );
      await service.close();
      final legacy = await databaseFactoryFfi.openDatabase(
        await store.databasePath(),
      );
      try {
        await legacy.execute('DROP TABLE txt_page_cache');
        await legacy.execute('DROP TABLE book_cover_cache');
        await legacy.setVersion(11);
      } finally {
        await legacy.close();
      }
      final db = await service.index;
      await db.writePageCache(book.id, 0, 'one', '[12,24,36]');
      await service.close();
      final reopened = await service.index;
      expect(await reopened.readPageCache(book.id, 0, 'one'), '[12,24,36]');
      expect(await reopened.readPageCache(book.id, 0, 'other'), isNull);
      await reopened.clearPageCache();
      expect(await reopened.readPageCache(book.id, 0, 'one'), isNull);
      final index = await service.loadTxtReaderIndex(book);
      expect(
        await service.readTxtChapter(book.id, 0, index.encoding!),
        contains('正文。'),
      );
    });

    test('v10 旧书签继续可读，TXT 在首次打开后补齐章节表', () async {
      final root = await Directory.systemTemp.createTemp('moyue_book_v10_');
      addTearDown(() => root.delete(recursive: true));
      final store = _MemoryBookStore(root);
      final service = DocumentPackageService(store: store);
      addTearDown(service.close);
      final book = await service.importFile(
        '旧书.txt',
        utf8.encode('第一章 开篇\n正文。'),
      );
      final bookmark = await service.addBookBookmark(
        documentId: book.id,
        chapterIndex: 0,
        charOffset: 2,
        fraction: 0.25,
        chapterTitle: '第一章 开篇',
        excerpt: '正文。',
      );
      await service.close();
      final legacy = await databaseFactoryFfi.openDatabase(await store.databasePath());
      try {
        await legacy.execute('DROP TABLE txt_chapters');
        await legacy.execute('ALTER TABLE book_bookmarks DROP COLUMN position_json');
        await legacy.setVersion(10);
      } finally {
        await legacy.close();
      }
      final reopened = (await service.loadBookBookmarks(book.id)).single;
      expect(reopened.id, bookmark.id);
      expect(reopened.charOffset, 2);
      expect(reopened.contentPosition, isNull);
      expect((await service.loadBookIndex(book))?.hasTxtChapters, isFalse);
      final index = await service.loadTxtReaderIndex(book);
      expect(index.hasTxtChapters, isTrue);
      expect(await service.readTxtChapter(book.id, 0, index.encoding!), contains('正文。'));
    });

    test('TXT 索引只加载选定章节，旧记录最多读一次原文补索引', () async {
      final root = await Directory.systemTemp.createTemp('moyue_txt_index_');
      addTearDown(() => root.delete(recursive: true));
      final store = _MemoryBookStore(root);
      final service = DocumentPackageService(store: store);
      addTearDown(service.close);
      final document = await service.importFile(
        '分章.txt',
        utf8.encode('第一章 前篇\n第一章独立正文。\n\n第二章 后篇\n第二章独立正文。'),
      );
      store.reads.clear();
      final indexed = await service.loadTxtReaderIndex(document);
      final engine = BookReaderEngine.openIndexedTxt(
        index: indexed,
        readChapter: (index, chapter) =>
            service.readTxtChapter(index.documentId, chapter, index.encoding!),
        changeEncoding: (encoding) =>
            service.loadTxtReaderIndex(document, encoding: encoding),
      );
      addTearDown(engine.dispose);
      expect(engine.peekChapter(0), isNull);
      expect((await engine.loadChapter(1)).paragraphs, ['第二章独立正文。']);
      expect(engine.peekChapter(0), isNull);
      expect(store.reads, isEmpty);

      // A metadata-only book record is equivalent to a v10 TXT index.
      await service.saveBookIndex(indexed);
      expect((await service.loadBookIndex(document))?.hasTxtChapters, isFalse);
      await service.loadTxtReaderIndex(document);
      await service.loadTxtReaderIndex(document);
      expect(store.reads, [document.relativePath]);
    });

    for (final local in [true, false]) {
      test('分享含 EPUB 的文件夹与子文件夹可重新导入 local=$local', () async {
        final root = await Directory.systemTemp.createTemp('moyue_share_book_');
        addTearDown(() => root.delete(recursive: true));
        final store = local ? _LocalBookStore(root) : _MemoryBookStore(root);
        final service = DocumentPackageService(store: store);
        addTearDown(service.close);
        await service.createFolder('藏书');
        final folder = (await service.loadFolders()).single;
        await service.createSubfolder(
          rootFolder: folder,
          parentPath: '',
          name: '科幻',
        );
        final bytes = _buildSampleEpubBytes();
        final book = await service.importIntoFolder(
          folder: folder,
          logicalDirectory: '科幻',
          fileName: '原书.epub',
          bytes: bytes,
        );
        final text = Uint8List.fromList(gbk.encode('第一章\n正文'));
        await service.importIntoFolder(
          folder: folder,
          fileName: '笔记.txt',
          bytes: text,
        );
        await service.importIntoFolder(
          folder: folder,
          fileName: '目录.md',
          bytes: utf8.encode('# 目录'),
        );
        for (final nested in [false, true]) {
          store.reads.clear();
          final exported = nested
              ? await service.exportMoyueSubfolder(folder.id, '科幻')
              : await service.exportMoyueFolder(folder.id);
          if (local) {
            final file = File(exported.path!);
            addTearDown(() => file.parent.delete(recursive: true));
            expect(store.reads, isNot(contains(book.relativePath)));
          }
          final archive = ZipDecoder().decodeBytes(exported.bytes);
          final files = archive.files.map((f) => f.name).toList();
          expect(files.where((p) => p.endsWith('.epub')), hasLength(1));
          if (!nested) expect(files.where((p) => p.endsWith('.txt')), hasLength(1));
          final copy = local
              ? await service.importArchive(
                  exported.fileName, const Stream.empty(), path: exported.path,
                )
              : await service.importFile(exported.fileName, exported.bytes);
          final docs = await (await service.index).packageDocuments(copy.folderId!);
          expect(docs, hasLength(nested ? 1 : 3));
          final saved = docs.singleWhere((row) => row['kind'] == 'epub');
          expect(saved['logical_path'], nested ? '原书.epub' : '科幻/原书.epub');
          expect(await store.readBytes(saved['relative_path'] as String), bytes);
          if (nested) {
            expect(copy.kind, DocumentKind.epub);
            expect(copy.bookChapterCount, 2);
            expect(copy.bookAuthor, '刘慈欣');
            expect(copy.bookCoverBlobPath, isNotNull);
          } else {
            final txt = docs.singleWhere((row) => row['kind'] == 'txt');
            expect(await store.readBytes(txt['relative_path'] as String), text);
          }
        }
      });
    }

    test('导入 EPUB 提取封面至 CAS 池，移动保留书籍索引与书签，删除回收孤儿封面', () async {
      final tempDir = await Directory.systemTemp.createTemp('moyue_book_test_');
      addTearDown(() => tempDir.delete(recursive: true));
      final store = _MemoryBookStore(tempDir);
      final service = DocumentPackageService(store: store);
      addTearDown(service.close);

      final imported = await service.importFile(
        'three_body.epub',
        _buildSampleEpubBytes(),
      );
      expect(imported.kind, DocumentKind.epub);
      expect(imported.title, '三体测试本');
      expect(imported.bookAuthor, '刘慈欣');
      expect(imported.bookChapterCount, 2);
      expect(imported.bookCoverBlobPath, isNotNull);
      expect(await store.exists(imported.bookCoverBlobPath!), isTrue);

      // 首页索引查询直接携带书籍元数据
      final docs = await service.loadDocuments(includeContent: false);
      expect(docs.length, 1);
      expect(docs.first.kind, DocumentKind.epub);
      expect(docs.first.bookAuthor, '刘慈欣');
      expect(docs.first.bookCoverBlobPath, imported.bookCoverBlobPath);

      // 添加书签
      final bookmark = await service.addBookBookmark(
        documentId: imported.id,
        chapterIndex: 0,
        charOffset: 120,
        fraction: 0.34,
        chapterTitle: '第一章 农场主假说',
        excerpt: '农场里有一群火鸡',
        contentPosition: const BookContentPosition('moyue-reading-block-2', 9),
      );
      final saved = (await service.loadBookBookmarks(imported.id)).single;
      expect(saved.contentPosition?.blockId, 'moyue-reading-block-2');
      expect(saved.contentPosition?.textOffset, 9);

      // 移入新建文件夹后，书籍索引与书签完整保留
      await service.createFolder('科幻书架');
      final folders = await service.loadFolders(includeContent: false);
      await service.moveDocument(document: imported, target: folders.first);
      final afterMoveIndex = await service.loadBookIndex(imported);
      expect(afterMoveIndex, isNotNull);
      expect(afterMoveIndex!.author, '刘慈欣');
      expect((await service.loadBookBookmarks(imported.id)).length, 1);

      // 删除书签
      await service.deleteBookBookmark(bookmark.id);
      expect(await service.loadBookBookmarks(imported.id), isEmpty);

      // 重命名电子书并验证原顺序、书籍元数据保留
      final movedFolders = await service.loadFolders(includeContent: false);
      final movedBook = movedFolders.first.documents.single;
      final renamed = await service.renameDocument(movedBook, '三体典藏版');
      expect(renamed.title, '三体典藏版');
      expect((await service.loadBookIndex(renamed))?.author, '刘慈欣');

      // 删除书籍后，孤儿封面 blob 也被自动回收
      final updatedFolders = await service.loadFolders(includeContent: false);
      final latestBook = updatedFolders.first.documents.single;
      expect(latestBook.title, '三体典藏版');
      final coverPath = latestBook.bookCoverBlobPath!;
      await service.deleteDocument(latestBook);
      expect(await store.exists(coverPath), isFalse);
    });

    test('EPUB、TXT、Markdown 与 HTML 属于同一文件分区，可跨格式混排且重载保留顺序', () async {
      final tempDir = await Directory.systemTemp.createTemp('moyue_mix_sort_');
      addTearDown(() => tempDir.delete(recursive: true));
      final store = _MemoryBookStore(tempDir);
      final service = DocumentPackageService(store: store);
      addTearDown(service.close);

      final md = await service.importFile(
        'note.md',
        Uint8List.fromList(utf8.encode('# 笔记')),
      );
      final html = await service.importFile(
        'page.html',
        Uint8List.fromList(utf8.encode('<p>网页</p>')),
      );
      final txt = await service.importFile(
        'novel.txt',
        Uint8List.fromList(utf8.encode('第一章 启程\n正文内容')),
      );
      final epub = await service.importFile(
        'book.epub',
        _buildSampleEpubBytes(),
      );

      // 把 EPUB 排到第一位，再依次排 TXT、MD、HTML
      await service.reorderDocuments([epub.id, txt.id, md.id, html.id]);
      final loaded = await service.loadDocuments(includeContent: false);
      expect(
        loaded.map((d) => d.id).toList(),
        [epub.id, txt.id, md.id, html.id],
      );
    });

    test('v9 数据库升级时保留旧书库并支持写入 EPUB 与 TXT', () async {
      final tempDir = await Directory.systemTemp.createTemp('moyue_v9_mig_');
      addTearDown(() => tempDir.delete(recursive: true));
      final dbPath = p.join(tempDir.path, 'legacy_v9.db');

      // 先手动构造一个真实的 v9 数据库并写入旧记录
      final legacy = await sqflite.openDatabase(
        dbPath,
        version: 9,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE folders (
              id TEXT PRIMARY KEY,
              category TEXT NOT NULL CHECK(category IN ('markdown','html','rss')),
              name TEXT NOT NULL,
              single INTEGER NOT NULL CHECK(single IN (0,1)),
              marker TEXT NOT NULL,
              relative_path TEXT NOT NULL UNIQUE,
              entry_count INTEGER NOT NULL DEFAULT 0,
              created_at INTEGER NOT NULL,
              updated_at INTEGER NOT NULL,
              parent_id TEXT REFERENCES folders(id) ON DELETE CASCADE,
              logical_path TEXT NOT NULL DEFAULT '',
              sort_order INTEGER
            )
          ''');
          await db.execute('''
            CREATE TABLE documents (
              id TEXT PRIMARY KEY,
              folder_id TEXT NOT NULL REFERENCES folders(id) ON DELETE CASCADE,
              name TEXT NOT NULL,
              kind TEXT NOT NULL CHECK(kind IN ('markdown','html','rss')),
              relative_path TEXT NOT NULL UNIQUE,
              logical_path TEXT NOT NULL,
              is_primary INTEGER NOT NULL DEFAULT 0 CHECK(is_primary IN (0,1)),
              content_hash TEXT NOT NULL,
              created_at INTEGER NOT NULL,
              updated_at INTEGER NOT NULL,
              source_url TEXT,
              origin TEXT,
              edited_at INTEGER,
              sort_order INTEGER
            )
          ''');
          await db.execute('''
            CREATE TABLE resources (
              id TEXT PRIMARY KEY,
              folder_id TEXT NOT NULL REFERENCES folders(id) ON DELETE CASCADE,
              document_id TEXT REFERENCES documents(id) ON DELETE SET NULL,
              name TEXT NOT NULL,
              mime_type TEXT NOT NULL,
              relative_path TEXT NOT NULL UNIQUE,
              content_hash TEXT NOT NULL,
              size_bytes INTEGER NOT NULL,
              blob_path TEXT,
              compression_quality INTEGER
            )
          ''');
          await db.insert('folders', {
            'id': 'f-old',
            'category': 'markdown',
            'name': '旧笔记',
            'single': 1,
            'marker': 'imported',
            'relative_path': 'markdown/f-old',
            'entry_count': 1,
            'created_at': 1000,
            'updated_at': 1000,
            'logical_path': '',
          });
          await db.insert('documents', {
            'id': 'd-old',
            'folder_id': 'f-old',
            'name': '历史文档',
            'kind': 'markdown',
            'relative_path': 'markdown/f-old/历史文档.md',
            'logical_path': '历史文档.md',
            'is_primary': 1,
            'content_hash': 'abc',
            'created_at': 1000,
            'updated_at': 1000,
          });
        },
      );
      await legacy.close();

      // 用新版 MoyueIndexDatabase 打开触发 v9 -> v10 升级
      final migrated = MoyueIndexDatabase(dbPath);
      addTearDown(migrated.close);
      final existingDocs = await migrated.primaryDocuments();
      expect(existingDocs.length, 1);
      expect(existingDocs.first['name'], '历史文档');
      expect(await migrated.bookmarksForDocument('d-old'), isEmpty);
    });
  });

  group('电子书 UI 融合与沉浸阅读交互', () {
    testWidgets('段前图片占位扩高后，正文字符锚点仍对齐同一阅读行', (tester) async {
      final height = ValueNotifier<double>(80);
      final scroll = ScrollController();
      final anchors = BookScrollAnchors(() {});
      addTearDown(height.dispose);
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              controller: scroll,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ValueListenableBuilder<double>(
                    valueListenable: height,
                    builder: (_, value, _) => SizedBox(height: value, width: 1),
                  ),
                  SizedBox(
                    width: 200,
                    child: BookScrollMarker(
                      anchors: anchors,
                      blockId: 'paragraph',
                      child: Text(List.filled(10, 'the same reading paragraph ').join()),
                    ),
                  ),
                  const SizedBox(height: 800),
                ],
              ),
            ),
          ),
        ),
      );
      scroll.jumpTo(140);
      await tester.pump();
      final saved = anchors.capture()!;
      expect(saved.textOffset, greaterThan(0));
      final before = anchors.pixelsFor(saved, scroll.position)!;
      height.value = 280;
      await tester.pump();
      final after = anchors.pixelsFor(saved, scroll.position)!;
      expect(after - before, closeTo(200, 0.1));
      scroll.jumpTo(after);
      await tester.pump();
      final restored = anchors.capture()!;
      expect(restored.blockId, saved.blockId);
      expect(restored.textOffset, saved.textOffset);
    });

    testWidgets('书库列表自然融合文件夹、EPUB 封面行、清爽 TXT 行与 Markdown 文稿', (
      tester,
    ) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      final folders = [
        LibraryFolder(
          id: 'f1',
          name: '科幻与文学',
          updatedAt: DateTime(2026),
          documents: const [],
        ),
      ];
      final docs = [
        ReadingDocument(
          id: 'book-epub',
          title: '设计中的设计',
          content: '',
          contentLoaded: false,
          kind: DocumentKind.epub,
          updatedAt: DateTime(2026),
          bookAuthor: '原研哉',
          bookChapterCount: 12,
          bookTotalChars: 85000,
        ),
        ReadingDocument(
          id: 'book-txt',
          title: '诡秘之主',
          content: '',
          contentLoaded: false,
          kind: DocumentKind.txt,
          updatedAt: DateTime(2026),
          bookChapterCount: 1432,
          bookTotalChars: 4460000,
        ),
        ReadingDocument(
          id: 'doc-md',
          title: '读书随笔',
          content: '# 随笔',
          kind: DocumentKind.markdown,
          updatedAt: DateTime(2026),
        ),
      ];

      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: LibraryPage(
                documents: docs,
                folders: folders,
                loading: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 仅 EPUB 渲染封面缩略图，TXT 保持纯文字列表行
      expect(find.byType(BookCoverThumbnail), findsOneWidget);
      expect(find.text('EPUB'), findsOneWidget);
      expect(find.text('TXT'), findsOneWidget);
      expect(find.text('MD'), findsOneWidget);
      expect(find.text('原研哉'), findsOneWidget);
      expect(find.textContaining('446 万字'), findsOneWidget);
    });

    testWidgets('TXT 阅读页支持呼出只读顶栏、添加书签、目录正倒序跳转与返回原处以及实时排版面板', (
      tester,
    ) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await BookReaderPreferences.instance.update(const BookReaderSettings());

      final txtBytes = Uint8List.fromList(
        utf8.encode(
          '第一章 黎明前夕\n'
          '清晨的微光透进窗棂，桌面上的纸页泛着温润的质感。\n\n'
          '第二章 远方来信\n'
          '信封上没有落款，只有一行工整的钢笔字迹。\n',
        ),
      );
      final doc = ReadingDocument(
        id: 'widget-txt-1',
        title: '长夜来信',
        content: '',
        contentLoaded: false,
        kind: DocumentKind.txt,
        updatedAt: DateTime(2026),
      );

      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: BookReaderPage(document: doc, initialBytes: txtBytes),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 打开默认即显示工具栏（无需再轻点中央），且顶栏为只读居中胶囊
      expect(find.byKey(const ValueKey('book-running-header')), findsOneWidget);
      expect(find.text('第一章 黎明前夕'), findsWidgets);
      expect(find.byKey(const ValueKey('book-page-indicator')), findsOneWidget);
      expect(find.byKey(const ValueKey('book-chrome-backdrop-group')), findsOneWidget);
      expect(find.byKey(const ValueKey('book-chrome-header')), findsOneWidget);
      expect(find.byKey(const ValueKey('book-chrome-toolbar')), findsOneWidget);
      expect(find.text('长夜来信'), findsOneWidget);
      expect(find.byKey(const ValueKey('book-dock-toc')), findsOneWidget);
      expect(find.byKey(const ValueKey('book-dock-typography')), findsOneWidget);
      expect(find.byKey(const ValueKey('book-dock-bookmark')), findsOneWidget);
      expect(find.byKey(const ValueKey('book-dock-more')), findsOneWidget);

      // 添加书签
      await tester.tap(find.byKey(const ValueKey('book-dock-bookmark')));
      await tester.pumpAndSettle();

      // 打开目录与书签弹层，验证书签 Tab 与目录跳转
      await tester.tap(find.byKey(const ValueKey('book-dock-toc')));
      await tester.pumpAndSettle();
      final switcherFinder = find.byKey(
        const ValueKey('book-toc-tab-switcher'),
      );
      final switcherRect = tester.getRect(switcherFinder);
      final locateRect = tester.getRect(
        find.byKey(const ValueKey('book-toc-locate-current')),
      );
      expect(switcherRect.height, locateRect.height);
      expect(
        find.descendant(
          of: switcherFinder,
          matching: find.byType(GlassSegmentedControl),
        ),
        findsOneWidget,
      );
      expect(find.text('书签 1'), findsOneWidget);
      await tester.tap(find.text('书签 1'));
      await tester.pumpAndSettle();
      expect(find.textContaining('清晨的微光'), findsWidgets);

      // 切回目录，测试倒序与跳转到第二章
      await tester.tap(find.text('目录').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('book-toc-reverse-order')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('第二章 远方来信').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('信封上没有落款'), findsOneWidget);

      // 此时工具栏仍保持可见且出现「返回原处」撤销按钮，点击回到第一章
      expect(find.byKey(const ValueKey('book-undo-jump-button')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('book-undo-jump-button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('清晨的微光'), findsOneWidget);

      // 打开排版面板，调大字号并切换上下滚动模式
      await tester.tap(find.byKey(const ValueKey('book-dock-typography')));
      await tester.pumpAndSettle();
      expect(find.text('TXT 编码'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('book-font-increase')));
      await tester.pumpAndSettle();
      expect(BookReaderPreferences.instance.current.fontSize, 18.0);
      await tester.tap(find.text('上下滚动'));
      await tester.pumpAndSettle();
      expect(
        BookReaderPreferences.instance.current.readingMode,
        BookReadingMode.scroll,
      );
    });

    testWidgets('单章多页 TXT 无溢出，工具栏弹出时支持翻页，书签与进度条可同章精确定位', (
      tester,
    ) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await BookReaderPreferences.instance.update(const BookReaderSettings());

      final buf = StringBuffer('第一章 超长单章\n');
      for (var i = 1; i <= 45; i++) {
        buf.writeln(
          '第 $i 段正文内容：这是一段用于测试单章节多页排版、工具栏弹出态翻页、进度条同章拖动与书签精准跳转的示例文字，确保底部绝不发生像素溢出。',
        );
      }
      final doc = ReadingDocument(
        id: 'single-chapter-txt',
        title: '单章测试',
        content: '',
        contentLoaded: false,
        kind: DocumentKind.txt,
        updatedAt: DateTime(2026),
      );

      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: BookReaderPage(
              document: doc,
              initialBytes: Uint8List.fromList(utf8.encode(buf.toString())),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 确认没有布局溢出异常且被拆分为多页
      expect(tester.takeException(), isNull);
      final initialIndicator =
          tester.widget<Text>(find.byKey(const ValueKey('book-page-indicator'))).data!;
      expect(initialIndicator.startsWith('1 / '), isTrue);
      final totalPages = int.parse(initialIndicator.split('/').last.trim());
      expect(totalPages, greaterThan(2));

      // 工具栏默认弹出状态下，轻点右侧即可翻至第 2 页
      await tester.tapAt(const Offset(720, 300));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('book-page-indicator'))).data,
        '2 / $totalPages',
      );

      // 在第 2 页添加书签
      await tester.tap(find.byKey(const ValueKey('book-dock-bookmark')));
      await tester.pumpAndSettle();

      // 拖动进度条到末尾附近 -> 应真正翻到后面的页码而非留在第 1 页
      final slider = find.byKey(const ValueKey('book-progress-slider'));
      final sliderRect = tester.getRect(slider);
      await tester.tapAt(
        Offset(sliderRect.left + sliderRect.width * 0.85, sliderRect.center.dy),
      );
      await tester.pumpAndSettle();
      final afterSliderIndicator =
          tester.widget<Text>(find.byKey(const ValueKey('book-page-indicator'))).data!;
      final pageAfterSlider = int.parse(afterSliderIndicator.split('/').first.trim());
      expect(pageAfterSlider, greaterThan(2));

      // 打开目录 -> 书签 -> 点击刚才第 2 页的书签 -> 精准跳回第 2 页
      await tester.tap(find.byKey(const ValueKey('book-dock-toc')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('书签 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('第一章 超长单章').last);
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('book-page-indicator'))).data,
        '2 / $totalPages',
      );
    });

    testWidgets('TXT 在同一章切换编码后直接更新画面', (tester) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await BookReaderPreferences.instance.update(const BookReaderSettings());
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            home: BookReaderPage(
              document: ReadingDocument(
                id: 'widget-txt-change-encoding',
                title: '测试编码',
                content: '',
                kind: DocumentKind.txt,
                updatedAt: DateTime(2026),
                bookEncoding: TxtEncodingOption.latin1Name,
              ),
              initialBytes: utf8.encode('Chapter 1\n被正确解码的正文。'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('被正确解码的正文'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('book-dock-typography')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('UTF-8'));
      await tester.tap(find.text('UTF-8'));
      await tester.pumpAndSettle();
      expect(find.textContaining('被正确解码的正文'), findsOneWidget);
    });

    final shortPng = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAACAAAAGQCAAAAADqrD3pAAAAJElEQVR4nO3BgQAAA'
      'ADDoPlTX+EAVQEAAAAAAAAAAAAAAACvATOQAAGFhY0jAAAAAElFTkSuQmCC',
    );
    final tallPng = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAACAAAAlgCAAAAADM0WqXAAAAY0lEQVR4nO3BAQEAAACC'
      'IP+vbkhAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
      'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMCvATVvAAEnja1AAAAAAElFTkSu'
      'QmCC',
    );

    for (final drag in [false, true]) {
      testWidgets('EPUB 快速连翻跨章后继续前进并可原路返回 drag=$drag', (tester) async {
        final display = MoyueDisplayPreferences();
        addTearDown(display.dispose);
        await BookReaderPreferences.instance.update(const BookReaderSettings());
        await tester.pumpWidget(
          DisplayPreferencesScope(
            controller: display,
            child: MaterialApp(
              home: BookReaderPage(
                document: ReadingDocument(
                  id: 'epub-fast-$drag',
                  title: '快速翻页',
                  content: '',
                  kind: DocumentKind.epub,
                  updatedAt: DateTime(2026),
                ),
                initialBytes: _buildSampleEpubBytes(
                  cover: shortPng,
                  chapterOneBody: '<p>章末</p><img src="../images/cover.png"/>',
                  chapterTwoExtra: List.generate(60, (i) => '<p>第 $i 段文字</p>').join(),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final first = find.byKey(const ValueKey('epub-scroll-view-0'));
        final second = find.byKey(const ValueKey('epub-scroll-view-1'));
        double offset() => tester.state<ScrollableState>(
          find.descendant(of: second, matching: find.byType(Scrollable)).first,
        ).position.pixels;
        Future<void> turn(bool forward) async {
          final start = Offset(forward ? 720 : 70, 300);
          if (drag) {
            await tester.dragFrom(start, Offset(forward ? -440 : 440, 0));
          } else {
            await tester.tapAt(start);
          }
        }

        // Send both gestures before the new chapter has had a layout frame.
        await turn(true);
        await turn(true);
        await tester.pumpAndSettle();
        expect(second, findsOneWidget);
        expect(offset(), greaterThan(100));
        final pageTwo = offset();
        await turn(true);
        await tester.pump(const Duration(milliseconds: 16));
        await turn(false);
        await tester.pumpAndSettle();
        expect(offset(), closeTo(pageTwo, 1));

        // A page shown only as a drag preview must never become the origin
        // of the tap arriving while that preview is rolling back.
        final gesture = await tester.startGesture(const Offset(500, 300));
        await gesture.moveBy(const Offset(-30, 0));
        await tester.pump();
        await gesture.moveBy(const Offset(-45, 0));
        await tester.pump();
        final preview = offset();
        expect(preview, greaterThan(pageTwo + 100));
        await gesture.up();
        await tester.pump(const Duration(milliseconds: 16));
        await tester.tapAt(const Offset(720, 300));
        await tester.pumpAndSettle();
        expect(offset(), closeTo(preview, 1));
        await turn(false);
        await tester.pumpAndSettle();
        expect(offset(), closeTo(pageTwo, 1));
        await turn(false);
        await turn(false);
        await tester.pumpAndSettle();
        expect(first, findsOneWidget);
      });
    }

    // Verify clean line/image page breaks across varying chapter lengths and
    // illustrations: non-fitting images move cleanly to the next page, pages
    // advance through the end of the chapter into chapter 2, and back-turning
    // lands cleanly on chapter 1's last page.
    for (final (count, png, drag) in [
      (11, shortPng, false),
      (18, shortPng, true),
      (23, shortPng, false),
      (2, tallPng, true),
    ]) {
      testWidgets('EPUB 章末插图按完整行/图边界分页，可翻到底、进入下一章并返回（$count 段）', (tester) async {
        final display = MoyueDisplayPreferences();
        addTearDown(display.dispose);
        await BookReaderPreferences.instance.update(const BookReaderSettings());
        final bytes = _buildSampleEpubBytes(
          cover: png,
          chapterOneBody: '<p>开始</p>${'<p>一行正文</p>' * count}'
              '<p>图注<img src="../images/cover.png"/></p>',
        );
        await tester.pumpWidget(
          DisplayPreferencesScope(
            controller: display,
            child: MaterialApp(
              home: BookReaderPage(
                document: ReadingDocument(
                  id: 'epub-tail-$count',
                  title: '章末插图',
                  content: '',
                  kind: DocumentKind.epub,
                  updatedAt: DateTime(2026),
                ),
                initialBytes: bytes,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final viewport = find.byKey(const ValueKey('epub-scroll-view-0'));
        ScrollPosition position() => tester.state<ScrollableState>(
          find.descendant(of: viewport, matching: find.byType(Scrollable)).first,
        ).position;
        Future<void> turn() async {
          if (drag) {
            await tester.dragFrom(const Offset(650, 300), const Offset(-450, 0));
          } else {
            await tester.tapAt(const Offset(720, 300));
          }
          await tester.pumpAndSettle();
        }

        expect(position().extentBefore, closeTo(0, 0.1));
        var turns = 0;
        while (find.byKey(const ValueKey('epub-scroll-view-0')).evaluate().isNotEmpty &&
            turns < 12) {
          final before = position().pixels;
          await turn();
          if (find.byKey(const ValueKey('epub-scroll-view-1')).evaluate().isNotEmpty) {
            break;
          }
          expect(position().pixels, greaterThan(before + 40));
          turns++;
        }
        expect(find.byKey(const ValueKey('epub-scroll-view-1')), findsOneWidget);
        expect(turns, greaterThanOrEqualTo(1));

        // Return from chapter 2 to chapter 1's last page: image bottom is
        // completely inside the viewport and turning forward re-enters ch 2.
        await tester.tapAt(const Offset(70, 300));
        await tester.pumpAndSettle();
        expect(viewport, findsOneWidget);
        final image = find.byWidgetPredicate(
          (w) => w is BookScrollMarker && w.isImage,
        );
        expect(
          tester.getBottomLeft(image).dy,
          lessThanOrEqualTo(tester.getBottomLeft(viewport).dy + 1.0),
        );
        final anchors = tester.widget<BookScrollMarker>(image).anchors;
        final saved = BookContentPosition.decode(anchors.capture()!.encode())!;
        expect(anchors.pixelsFor(saved, position()), closeTo(position().pixels, 1.0));
        await turn();
        expect(find.byKey(const ValueKey('epub-scroll-view-1')), findsOneWidget);
      });
    }

    testWidgets('EPUB 跨页长图先完整移至新页起排，重排与书签仍精确定位并更新页码', (tester) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await BookReaderPreferences.instance.update(const BookReaderSettings());
      final bytes = _buildSampleEpubBytes(
        caption: '图注',
        cover: tallPng,
        chapterOneExtra: '<p>文末的正文。</p>' * 50,
      );
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: BookReaderPage(
              document: ReadingDocument(
                id: 'widget-epub-tall-image',
                title: '跨页长图',
                content: '',
                kind: DocumentKind.epub,
                updatedAt: DateTime(2026),
              ),
              initialBytes: bytes,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final viewport = find.byKey(const ValueKey('epub-scroll-view-0'));
      final image = find.descendant(
        of: viewport,
        matching: find.byWidgetPredicate((w) => w is BookScrollMarker && w.isImage),
      );
      double imageY() => tester.getTopLeft(image).dy;
      int page() {
        final label = tester.widget<Text>(
          find.byKey(const ValueKey('book-page-indicator')),
        );
        return int.parse(label.data!.split('/').first.trim());
      }

      // Page 1 breaks right above the non-fitting image so Page 2 starts cleanly
      // at the image's top edge instead of slicing it across Page 1's bottom.
      final viewportTop = tester.getTopLeft(viewport).dy;
      final pageHeight = tester.getSize(viewport).height;
      await tester.tapAt(const Offset(720, 300));
      await tester.pumpAndSettle();
      expect(imageY(), closeTo(viewportTop, 1.5));
      expect(page(), 2);

      // Continuing to turn through the tall strip advances cleanly by viewport height.
      for (var i = 2; i <= 4; i++) {
        await tester.tapAt(const Offset(720, 300));
        await tester.pumpAndSettle();
        expect(imageY(), closeTo(viewportTop - pageHeight * (i - 1), 2.0));
        expect(page(), i + 1);
      }
      // Turning backward via page history lands cleanly back on page 4.
      await tester.dragFrom(const Offset(200, 300), const Offset(450, 0));
      await tester.pumpAndSettle();
      expect(imageY(), closeTo(viewportTop - pageHeight * 2, 2.0));
      expect(page(), 4);

      final before = imageY();
      await BookReaderPreferences.instance.update(
        const BookReaderSettings(fontSize: 20),
      );
      await tester.pumpAndSettle();
      expect(imageY(), closeTo(before, 1.5));

      final chapterTitle = tester.widget<Text>(
        find.byKey(const ValueKey('book-running-header')),
      ).data!;
      await tester.tap(find.byKey(const ValueKey('book-dock-bookmark')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('book-next-chapter-button')));
      await tester.pumpAndSettle();
      expect(viewport, findsNothing);
      await tester.tap(find.byKey(const ValueKey('book-dock-toc')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('书签 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(chapterTitle).last);
      await tester.pumpAndSettle();
      expect(imageY(), closeTo(before, 1.5));
      await BookReaderPreferences.instance.update(const BookReaderSettings());
    });

    testWidgets('EPUB 图内书签在图片尺寸改变后按比例恢复，并兼容旧书签', (tester) async {
      final scroll = ScrollController();
      final anchors = BookScrollAnchors(() {});
      addTearDown(scroll.dispose);
      Widget chapter(double height) => MaterialApp(
        home: SingleChildScrollView(
          controller: scroll,
          child: Column(
            children: [
              BookScrollMarker(
                anchors: anchors,
                blockId: 'image',
                isImage: true,
                child: SizedBox(height: height, width: 200),
              ),
              const SizedBox(height: 800),
            ],
          ),
        ),
      );
      await tester.pumpWidget(chapter(1200));
      scroll.jumpTo(594);
      await tester.pump();
      final saved = BookContentPosition.decode(anchors.capture()!.encode())!;
      expect(saved.imageFraction, closeTo(0.5, 0.001));
      expect(anchors.pixelsFor(saved, scroll.position), closeTo(594, 0.1));
      await tester.pumpWidget(chapter(2400));
      expect(anchors.pixelsFor(saved, scroll.position), closeTo(1194, 0.1));
      final old = BookContentPosition.decode('{"block":"image","offset":0}')!;
      expect(anchors.pixelsFor(old, scroll.position), 0);
    });

    testWidgets('EPUB 目录能定位章内小节，正文中可以渲染内嵌图片', (tester) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await BookReaderPreferences.instance.update(const BookReaderSettings());
      final bytes = _buildSampleEpubBytes(
        hasSection: true,
        chapterOneExtra: '<img src="data:image/png;base64,${base64Encode(_tinyPng)}">'
            '${'<p>用于验证小节跳转的正文段落。</p>' * 40}'
            '<h2 id="detail">目标小节</h2><p>小节正文。</p>',
      );
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            home: BookReaderPage(
              document: ReadingDocument(
                id: 'widget-epub-toc-anchor',
                title: '目录小节测试',
                content: '',
                kind: DocumentKind.epub,
                updatedAt: DateTime(2026),
              ),
              initialBytes: bytes,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate((widget) => widget is Image && widget.image is MemoryImage),
        findsWidgets,
      );
      await tester.tap(find.byKey(const ValueKey('book-dock-toc')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('目录小节入口'));
      await tester.tap(find.text('目录小节入口'));
      await tester.pumpAndSettle();
      final heading = find.text('目标小节', findRichText: true);
      expect(heading, findsOneWidget);
      final viewport = tester.getRect(find.byKey(const ValueKey('epub-scroll-view-0')));
      expect(viewport.overlaps(tester.getRect(heading)), isTrue);
    });

    testWidgets('EPUB 阅读页默认显示工具栏、支持翻页提示线并在更多菜单中展示书籍详情卡', (
      tester,
    ) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await BookReaderPreferences.instance.update(const BookReaderSettings());

      final epubBytes = _buildSampleEpubBytes();
      final doc = ReadingDocument(
        id: 'widget-epub-1',
        title: '三体测试本',
        content: '',
        contentLoaded: false,
        kind: DocumentKind.epub,
        updatedAt: DateTime(2026),
        bookAuthor: '刘慈欣',
      );

      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: BookReaderPage(document: doc, initialBytes: epubBytes),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('农场里有一群火鸡', findRichText: true),
        findsOneWidget,
      );

      // 默认已显示工具栏，直接点击更多打开书籍详情卡
      await tester.tap(find.byKey(const ValueKey('book-dock-more')));
      await tester.pumpAndSettle();

      expect(find.text('刘慈欣'), findsOneWidget);
      expect(find.text('导出原文件'), findsOneWidget);
      expect(find.text('继续阅读'), findsOneWidget);
    });

    testWidgets('书籍详情卡重命名弹窗关闭与保存不会触发 TextEditingController 提前释放或 _dependents 断言', (
      tester,
    ) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await BookReaderPreferences.instance.update(const BookReaderSettings());

      final epubBytes = _buildSampleEpubBytes();
      final doc = ReadingDocument(
        id: 'widget-epub-rename-1',
        title: '三体测试本',
        content: '',
        contentLoaded: false,
        kind: DocumentKind.epub,
        folderId: 'root-folder',
        updatedAt: DateTime(2026),
        bookAuthor: '刘慈欣',
      );

      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: BookReaderPage(
              document: doc,
              initialBytes: epubBytes,
              onRenameDocument: (target, newTitle) async =>
                  target.copyWith(title: newTitle),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 打开详情卡 -> 点击重命名 -> 取消关闭
      await tester.tap(find.byKey(const ValueKey('book-dock-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('book-detail-rename-button')));
      await tester.pumpAndSettle();
      expect(find.text('重命名文件'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('重命名文件'), findsNothing);

      // 2. 再次打开详情卡 -> 点击重命名 -> 输入新名称并保存
      await tester.tap(find.byKey(const ValueKey('book-dock-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('book-detail-rename-button')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '三体修订版');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('重命名文件'), findsNothing);
      expect(find.text('三体修订版'), findsOneWidget);
    });

    testWidgets('首页长按选中单文件触发重命名弹窗关闭无框架断言异常', (tester) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);

      final docs = [
        ReadingDocument(
          id: 'doc-rename-lib',
          title: '原文件名',
          content: '# 标题',
          kind: DocumentKind.markdown,
          folderId: 'root-folder',
          updatedAt: DateTime(2026),
        ),
      ];

      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: LibraryPage(
                documents: docs,
                folders: const [],
                loading: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.longPress(find.text('原文件名'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('library-rename-selected')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('library-rename-selected')));
      await tester.pumpAndSettle();
      expect(find.text('重命名文件'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '新文件名');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('重命名文件'), findsNothing);
    });

    testWidgets('点击阅读页顶部标题直接弹出重命名框（覆盖电子书与 Markdown，只读文稿不弹出）', (
      tester,
    ) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await BookReaderPreferences.instance.update(const BookReaderSettings());

      // 1. 电子书阅读页点击顶部标题重命名
      final epubBytes = _buildSampleEpubBytes();
      final bookDoc = ReadingDocument(
        id: 'widget-epub-title-tap',
        title: '三体原题',
        content: '',
        contentLoaded: false,
        kind: DocumentKind.epub,
        folderId: 'root-folder',
        updatedAt: DateTime(2026),
      );
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: BookReaderPage(
              document: bookDoc,
              initialBytes: epubBytes,
              onRenameDocument: (target, newTitle) async =>
                  target.copyWith(title: newTitle),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('三体原题'));
      await tester.pumpAndSettle();
      expect(find.text('重命名文件'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '三体典藏版');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('三体典藏版'), findsOneWidget);

      // 2. Markdown 阅读页点击顶部标题重命名
      final mdDoc = ReadingDocument(
        id: 'widget-md-title-tap',
        title: '旧笔记标题',
        content: '# 正文内容\n\n一段用于验证点击标题重命名的测试文字。',
        kind: DocumentKind.markdown,
        folderId: 'root-folder',
        updatedAt: DateTime(2026),
      );
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ReaderDetailPage(
              document: mdDoc,
              initialProgress: Future.value(null),
              onRenameDocument: (target, newTitle) async =>
                  target.copyWith(title: newTitle),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('旧笔记标题'));
      await tester.pumpAndSettle();
      expect(find.text('重命名文件'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '新笔记标题');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('新笔记标题'), findsOneWidget);

      // 3. 只读文稿点击顶部标题不会弹出重命名框
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ReaderDetailPage(
              key: const ValueKey('readonly-md-reader'),
              document: mdDoc.copyWith(title: '只读预览标题'),
              initialProgress: Future.value(null),
              readOnly: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('只读预览标题'));
      await tester.pumpAndSettle();
      expect(find.text('重命名文件'), findsNothing);
    });

    testWidgets('进度条拖动过程中无需松手即可实时跟手预览页面与切换章节，且返回原处回到拖动前位置', (
      tester,
    ) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await BookReaderPreferences.instance.update(const BookReaderSettings());

      // 1. TXT 同章多页实时跟手拖动
      final buf = StringBuffer('第一章 长卷\n');
      for (var i = 1; i <= 45; i++) {
        buf.writeln('第 $i 段正文内容：用于验证拖动进度条过程中未松手时页面内容与页码指示实时跟手更新。');
      }
      final txtDoc = ReadingDocument(
        id: 'widget-txt-live-scrub',
        title: '长卷测试',
        content: '',
        contentLoaded: false,
        kind: DocumentKind.txt,
        updatedAt: DateTime(2026),
      );
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: BookReaderPage(
              document: txtDoc,
              initialBytes: Uint8List.fromList(utf8.encode(buf.toString())),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      int currentPage() {
        final raw = tester
            .widget<Text>(find.byKey(const ValueKey('book-page-indicator')))
            .data!;
        return int.parse(raw.split('/').first.trim());
      }

      expect(currentPage(), 1);
      final sliderFinder = find.byKey(const ValueKey('book-progress-slider'));
      final sliderRect = tester.getRect(sliderFinder);

      // 按住进度条向右拖动但暂不松手
      final gesture = await tester.startGesture(
        Offset(sliderRect.left + 8, sliderRect.center.dy),
      );
      await tester.pump();
      await gesture.moveTo(
        Offset(sliderRect.left + sliderRect.width * 0.85, sliderRect.center.dy),
      );
      await tester.pump(const Duration(milliseconds: 16));

      // 未松手时页面已经实时更新到后方页码
      final midDragHighPage = currentPage();
      expect(midDragHighPage, greaterThan(2));

      // 继续按住向左拖回，未松手时页面立刻跟手回退
      await gesture.moveTo(
        Offset(sliderRect.left + sliderRect.width * 0.35, sliderRect.center.dy),
      );
      await tester.pump(const Duration(milliseconds: 16));
      final midDragMidPage = currentPage();
      expect(midDragMidPage, lessThan(midDragHighPage));
      expect(midDragMidPage, greaterThan(1));

      // 松手定格，再点击「返回原处」应直接回到拖动前的第 1 页
      await gesture.up();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('book-undo-jump-button')));
      await tester.pumpAndSettle();
      expect(currentPage(), 1);

      // 2. EPUB 跨章拖动未松手即实时切换章节正文
      final epubBytes = _buildSampleEpubBytes();
      final epubDoc = ReadingDocument(
        id: 'widget-epub-live-scrub',
        title: '三体跟手测试',
        content: '',
        contentLoaded: false,
        kind: DocumentKind.epub,
        updatedAt: DateTime(2026),
      );
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: BookReaderPage(
              key: const ValueKey('epub-live-scrub-reader'),
              document: epubDoc,
              initialBytes: epubBytes,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('农场里有一群火鸡', findRichText: true),
        findsOneWidget,
      );
      final epubSliderRect = tester.getRect(sliderFinder);
      final epubGesture = await tester.startGesture(
        Offset(epubSliderRect.left + 8, epubSliderRect.center.dy),
      );
      await tester.pump();
      await epubGesture.moveTo(
        Offset(epubSliderRect.right - 8, epubSliderRect.center.dy),
      );
      await tester.pump(const Duration(milliseconds: 60));

      // 未松手时已经加载并渲染第二章正文
      expect(
        find.textContaining('整个宇宙将为你闪烁', findRichText: true),
        findsOneWidget,
      );

      await epubGesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('阅读器弹出重命名键盘时直接覆盖下层内容，不挤压页面与工具栏', (tester) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await BookReaderPreferences.instance.update(const BookReaderSettings());
      final viewInsets = ValueNotifier<EdgeInsets>(EdgeInsets.zero);
      addTearDown(viewInsets.dispose);

      Widget wrapWithKeyboard(Widget home) => ValueListenableBuilder<EdgeInsets>(
        valueListenable: viewInsets,
        builder: (context, insets, child) => MediaQuery(
          data: MediaQueryData(
            size: const Size(400, 800),
            viewInsets: insets,
          ),
          child: child!,
        ),
        child: DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: home,
          ),
        ),
      );

      // 1. BookReaderPage (TXT/EPUB)
      final txtDoc = ReadingDocument(
        id: 'widget-book-keyboard-overlay',
        title: '测试书籍',
        content: '',
        contentLoaded: false,
        kind: DocumentKind.txt,
        folderId: 'root-folder',
        updatedAt: DateTime(2026),
      );
      await tester.pumpWidget(
        wrapWithKeyboard(
          BookReaderPage(
            key: const ValueKey('book-keyboard-overlay'),
            document: txtDoc,
            initialBytes: Uint8List.fromList(utf8.encode('第一章 序幕\n正文内容。')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final bookScaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(bookScaffold.resizeToAvoidBottomInset, isFalse);
      final bookToolbarBefore = tester.getRect(
        find.byKey(const ValueKey('book-chrome-toolbar')),
      );

      await tester.tap(find.text('测试书籍'));
      await tester.pumpAndSettle();
      viewInsets.value = const EdgeInsets.only(bottom: 300);
      await tester.pumpAndSettle();

      expect(find.text('重命名文件'), findsOneWidget);
      final bookToolbarAfter = tester.getRect(
        find.byKey(const ValueKey('book-chrome-toolbar')),
      );
      expect(bookToolbarAfter, bookToolbarBefore);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      viewInsets.value = EdgeInsets.zero;
      await tester.pumpAndSettle();

      // 2. ReaderDetailPage (Markdown)
      final mdDoc = ReadingDocument(
        id: 'widget-md-keyboard-overlay',
        title: '测试文稿',
        content: '# 标题\n\n一段用于验证键盘直接覆盖下层而不挤压的正文。',
        kind: DocumentKind.markdown,
        folderId: 'root-folder',
        updatedAt: DateTime(2026),
      );
      await tester.pumpWidget(
        wrapWithKeyboard(
          ReaderDetailPage(
            key: const ValueKey('md-keyboard-overlay'),
            document: mdDoc,
            initialProgress: Future.value(null),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final mdScaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(mdScaffold.resizeToAvoidBottomInset, isFalse);
      final mdContentBefore = tester.getRect(
        find.byKey(ValueKey('reader-content-${mdDoc.id}')),
      );

      await tester.tap(find.text('测试文稿'));
      await tester.pumpAndSettle();
      viewInsets.value = const EdgeInsets.only(bottom: 300);
      await tester.pumpAndSettle();

      expect(find.text('重命名文件'), findsOneWidget);
      final mdContentAfter = tester.getRect(
        find.byKey(ValueKey('reader-content-${mdDoc.id}')),
      );
      expect(mdContentAfter, mdContentBefore);
    });

    testWidgets('EPUB 跨章书签与 TXT 滚动模式书签均可精准跳回加入书签的那一页而非章节开头', (
      tester,
    ) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await BookReaderPreferences.instance.update(const BookReaderSettings());

      // 1. 构造第一章多页的 EPUB，翻至第 3 页加书签 -> 切去第二章 -> 点书签精准回第 3 页
      final archive = Archive();
      void addText(String name, String content) {
        final data = utf8.encode(content);
        archive.addFile(ArchiveFile(name, data.length, data));
      }

      addText('mimetype', 'application/epub+zip');
      addText(
        'META-INF/container.xml',
        '''<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>''',
      );
      addText(
        'OEBPS/content.opf',
        '''<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>跨章书签测试</dc:title>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="ch1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="ch2" href="text/ch2.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine>
    <itemref idref="ch1"/>
    <itemref idref="ch2"/>
  </spine>
</package>''',
      );
      addText(
        'OEBPS/nav.xhtml',
        '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<body><nav epub:type="toc"><ol>
  <li><a href="text/ch1.xhtml">第一章 漫长序章</a></li>
  <li><a href="text/ch2.xhtml">第二章 新的起点</a></li>
</ol></nav></body></html>''',
      );
      final ch1Paragraphs = List.generate(
        42,
        (i) =>
            '<p>第一章第 ${i + 1} 段：这是一段用于验证 EPUB 多页章节书签在跨章返回后仍能精准落回书签页而非跳回章节开头的测试正文。</p>',
      ).join('\n');
      addText(
        'OEBPS/text/ch1.xhtml',
        '<?xml version="1.0" encoding="UTF-8"?>'
            '<html xmlns="http://www.w3.org/1999/xhtml"><body>'
            '<h1>第一章 漫长序章</h1>$ch1Paragraphs</body></html>',
      );
      addText(
        'OEBPS/text/ch2.xhtml',
        '<?xml version="1.0" encoding="UTF-8"?>'
            '<html xmlns="http://www.w3.org/1999/xhtml"><body>'
            '<h1>第二章 新的起点</h1><p>这里是第二章正文。</p></body></html>',
      );
      final epubBytes = Uint8List.fromList(ZipEncoder().encode(archive));
      final epubDoc = ReadingDocument(
        id: 'widget-epub-cross-bookmark',
        title: '跨章书签测试',
        content: '',
        contentLoaded: false,
        kind: DocumentKind.epub,
        updatedAt: DateTime(2026),
      );

      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: BookReaderPage(
              key: const ValueKey('epub-cross-bookmark-reader'),
              document: epubDoc,
              initialBytes: epubBytes,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      int epubPage() {
        final raw = tester
            .widget<Text>(find.byKey(const ValueKey('book-page-indicator')))
            .data!;
        return int.parse(raw.split('/').first.trim());
      }

      // 在第一章连续向后翻 2 页 -> 第 3 页，加入书签
      await tester.tapAt(const Offset(720, 300));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(720, 300));
      await tester.pumpAndSettle();
      final bookmarkedPage = epubPage();
      expect(bookmarkedPage, greaterThanOrEqualTo(3));
      final epubBlock = _readingBlock(tester, 'epub-scroll-view-0');

      await tester.tap(find.byKey(const ValueKey('book-dock-bookmark')));
      await tester.pumpAndSettle();
      await BookReaderPreferences.instance.update(
        const BookReaderSettings(fontSize: 24),
      );
      await tester.pumpAndSettle();
      expect(_readingBlock(tester, 'epub-scroll-view-0'), epubBlock);

      // 跳到第二章
      await tester.tap(find.byKey(const ValueKey('book-next-chapter-button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('这里是第二章正文', findRichText: true), findsOneWidget);

      // 打开目录与书签弹层 -> 切书签 -> 点击第一章书签 -> 应精准回到 bookmarkedPage 而非第 1 页
      await tester.tap(find.byKey(const ValueKey('book-dock-toc')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('书签 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('第一章 漫长序章').last);
      await tester.pumpAndSettle();
      expect(_readingBlock(tester, 'epub-scroll-view-0'), epubBlock);

      // 2. TXT 滚动模式下滚到中段加书签 -> 切到第二章 -> 点击书签精准回到中段而非 0%
      await BookReaderPreferences.instance.update(
        const BookReaderSettings(readingMode: BookReadingMode.scroll),
      );
      final txtBuf = StringBuffer('第一章 长卷滚动\n');
      for (var i = 1; i <= 40; i++) {
        txtBuf.writeln('第 $i 段滚动正文：确保 TXT 滚动模式下添加书签会准确记录当前偏移，跳转时不会落回章节开头。');
      }
      txtBuf.writeln('\n第二章 结尾章节\n这里是第二章结尾正文。');
      final txtDoc = ReadingDocument(
        id: 'widget-txt-scroll-bookmark',
        title: '滚动书签测试',
        content: '',
        contentLoaded: false,
        kind: DocumentKind.txt,
        updatedAt: DateTime(2026),
      );
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: BookReaderPage(
              key: const ValueKey('txt-scroll-bookmark-reader'),
              document: txtDoc,
              initialBytes: Uint8List.fromList(utf8.encode(txtBuf.toString())),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.drag(
        find.byKey(const ValueKey('txt-scroll-view-0')),
        const Offset(0, -600),
      );
      await tester.pumpAndSettle();
      final scrollableBefore = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byKey(const ValueKey('txt-scroll-view-0')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final savedPixels = scrollableBefore.position.pixels;
      expect(savedPixels, greaterThan(200));
      final txtBlock = _readingBlock(tester, 'txt-scroll-view-0');

      await tester.tap(find.byKey(const ValueKey('book-dock-bookmark')));
      await tester.pumpAndSettle();
      await BookReaderPreferences.instance.update(
        const BookReaderSettings(readingMode: BookReadingMode.scroll, fontSize: 24),
      );
      await tester.pumpAndSettle();
      expect(_readingBlock(tester, 'txt-scroll-view-0'), txtBlock);

      await tester.tap(find.byKey(const ValueKey('book-next-chapter-button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('这里是第二章结尾正文'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('book-dock-toc')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('书签 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('第一章 长卷滚动').last);
      await tester.pumpAndSettle();

      expect(_readingBlock(tester, 'txt-scroll-view-0'), txtBlock);
    });

    testWidgets('TXT 首屏快速翻页时按需补页，正常退出保存，恢复中退出不覆盖进度', (tester) async {
      final previous = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await BookReaderPreferences.instance.update(const BookReaderSettings());
      const id = 'quick-next-and-close';
      final body = '这是正文段落，用以检查快速阅读与关闭。\n' * 500;
      final bytes = utf8.encode('第一章 开篇\n$body');
      Widget reader() => DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: BookReaderPage(
            document: ReadingDocument(
              id: id,
              title: '快速翻页',
              content: '',
              kind: DocumentKind.txt,
              updatedAt: DateTime(2026),
            ),
            initialBytes: bytes,
          ),
        ),
      );
      final indicator = find.byKey(const ValueKey('book-page-indicator'));
      await tester.pumpWidget(reader());
      await tester.pump();
      expect(tester.widget<Text>(indicator).data, '1 / …');
      await tester.tapAt(const Offset(720, 300));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(indicator).data, startsWith('2 /'));
      await tester.pumpWidget(const SizedBox.shrink());
      final progress = ReadingProgressService.instance;
      expect((await progress.read(id))!.sectionOffset, greaterThan(0));
      const deep = ReadingProgress(
        offset: 900,
        extent: 1000,
        layout: 'book:paged',
        textScale: 1,
        sectionIndex: 0,
        sectionOffset: 8500,
      );
      await progress.save(id, deep);
      await tester.pumpWidget(reader());
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      expect((await progress.read(id))!.sectionOffset, deep.sectionOffset);
    });

    testWidgets('跨章拖动被系统取消，即使超过距离阈值也保留原章', (tester) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await BookReaderPreferences.instance.update(const BookReaderSettings());
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            home: BookReaderPage(
              document: ReadingDocument(
                id: 'cancel-chapter-drag',
                title: '测试',
                content: '',
                kind: DocumentKind.txt,
                updatedAt: DateTime(2026),
              ),
              initialBytes: utf8.encode('第一章 春\n春天来了。\n第二章 夏\n夏天来了。'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('春天来了'), findsOneWidget);
      final gesture = await tester.startGesture(const Offset(640, 300));
      await gesture.moveBy(const Offset(-30, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(-300, 0));
      await tester.pump();
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(find.textContaining('春天来了'), findsOneWidget);
      expect(find.textContaining('夏天来了'), findsNothing);
    });

    testWidgets('翻页模式支持覆盖翻页动画以及跟手左右滑页（达阈值翻页、未达阈值回弹取消）', (tester) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await BookReaderPreferences.instance.update(const BookReaderSettings());

      final buf = StringBuffer('第一章 覆盖翻页\n');
      for (var i = 1; i <= 35; i++) {
        buf.writeln('第 $i 段测试内容：验证点按覆盖翻页动画以及手指拖动实时跟手覆盖翻页与半途取消回弹。');
      }
      final doc = ReadingDocument(
        id: 'widget-cover-turn-txt',
        title: '覆盖翻页测试',
        content: '',
        contentLoaded: false,
        kind: DocumentKind.txt,
        updatedAt: DateTime(2026),
      );

      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: BookReaderPage(
              key: const ValueKey('cover-turn-txt-reader'),
              document: doc,
              initialBytes: Uint8List.fromList(utf8.encode(buf.toString())),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      int pageNum() {
        final raw = tester
            .widget<Text>(find.byKey(const ValueKey('book-page-indicator')))
            .data!;
        return int.parse(raw.split('/').first.trim());
      }

      expect(pageNum(), 1);

      // 1. 点击右侧翻到第 2 页，验证覆盖快照层在中段平滑向左滑出并在结束后自动释放
      await tester.tapAt(const Offset(720, 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(pageNum(), 2);
      if (find.byKey(const ValueKey('book-cover-snapshot-transform')).evaluate().isNotEmpty) {
        final tx = tester.widget<Transform>(
          find.byKey(const ValueKey('book-cover-snapshot-transform')),
        );
        expect(tx.transform.getTranslation().x, lessThan(0));
      }
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('book-cover-turn-snapshot')), findsNothing);

      // 2. 向左轻滑未达阈值（仅 60px < 22%）松手 -> 应回弹并留在第 2 页
      final cancelGesture = await tester.startGesture(const Offset(500, 300));
      await tester.pump();
      await cancelGesture.moveBy(const Offset(-25, 0));
      await tester.pump();
      await cancelGesture.moveBy(const Offset(-35, 0));
      await tester.pump();
      await cancelGesture.up();
      await tester.pumpAndSettle();
      expect(pageNum(), 2);

      // 3. 向左拖动超过阈值（320px > 22%）松手 -> 翻到第 3 页
      final commitGesture = await tester.startGesture(const Offset(600, 300));
      await tester.pump();
      await commitGesture.moveBy(const Offset(-30, 0));
      await tester.pump();
      await commitGesture.moveBy(const Offset(-140, 0));
      await tester.pump();
      await commitGesture.moveBy(const Offset(-150, 0));
      await tester.pump();
      await commitGesture.up();
      await tester.pumpAndSettle();
      expect(pageNum(), 3);

      // 4. 向右拖动超过阈值（320px）松手 -> 翻回第 2 页
      final backGesture = await tester.startGesture(const Offset(200, 300));
      await tester.pump();
      await backGesture.moveBy(const Offset(30, 0));
      await tester.pump();
      await backGesture.moveBy(const Offset(140, 0));
      await tester.pump();
      await backGesture.moveBy(const Offset(150, 0));
      await tester.pump();
      await backGesture.up();
      await tester.pumpAndSettle();
      expect(pageNum(), 2);

      // 5. 墨模式下同样保留覆盖翻页动画与跟手滑动翻页
      final inkDisplay = MoyueDisplayPreferences();
      await inkDisplay.setMode(ReadingDisplayMode.ink);
      addTearDown(inkDisplay.dispose);
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: inkDisplay,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: BookReaderPage(
              key: const ValueKey('cover-turn-ink-reader'),
              document: doc.copyWith(id: 'widget-cover-turn-ink'),
              initialBytes: Uint8List.fromList(utf8.encode(buf.toString())),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(pageNum(), 1);

      await tester.tapAt(const Offset(720, 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(pageNum(), 2);
      if (find
          .byKey(const ValueKey('book-cover-snapshot-transform'))
          .evaluate()
          .isNotEmpty) {
        final tx = tester.widget<Transform>(
          find.byKey(const ValueKey('book-cover-snapshot-transform')),
        );
        expect(tx.transform.getTranslation().x, lessThan(0));
      }
      await tester.pumpAndSettle();

      final inkDrag = await tester.startGesture(const Offset(600, 300));
      await tester.pump();
      await inkDrag.moveBy(const Offset(-30, 0));
      await tester.pump();
      await inkDrag.moveBy(const Offset(-160, 0));
      await tester.pump();
      await inkDrag.moveBy(const Offset(-160, 0));
      await tester.pump();
      await inkDrag.up();
      await tester.pumpAndSettle();
      expect(pageNum(), 3);
    });

    testWidgets('重命名使用方案 B 全宽贴键盘底卡且支持清空，电子书工具栏文字随背景明暗自适应变色', (
      tester,
    ) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await BookReaderPreferences.instance.update(const BookReaderSettings());

      final doc = ReadingDocument(
        id: 'widget-rename-sheet-and-tone',
        title: '测试书名很长很长用来验证全宽底部输入卡',
        content: '',
        contentLoaded: false,
        kind: DocumentKind.txt,
        folderId: 'root-folder',
        updatedAt: DateTime(2026),
      );
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            theme: buildMoyueTheme(
              brightness: Brightness.light,
              seedColor: const Color(0xFFC3C6B8),
              fontFamily: MoyueFontFamily.system,
              inkMode: false,
            ),
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: BookReaderPage(
              key: const ValueKey('rename-sheet-tone-reader'),
              document: doc,
              initialBytes: Uint8List.fromList(utf8.encode('第一章 序言\n正文段落。')),
              onRenameDocument: (target, newTitle) async =>
                  target.copyWith(title: newTitle),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 验证工具栏自适应采样器已接入，并按采样明暗切换工具栏文字颜色
      final samplerFinder = find.byKey(
        const ValueKey('book-overlay-tone-sampler'),
      );
      expect(samplerFinder, findsOneWidget);
      final sampler = tester.widget<ReaderOverlayToneSampler>(samplerFinder);

      sampler.onChanged(
        const ReaderOverlayTone(
          top: Brightness.dark,
          bottom: Brightness.dark,
          secondaryBottom: Brightness.dark,
          bottomSlots: [
            Brightness.dark,
            Brightness.dark,
            Brightness.dark,
            Brightness.dark,
          ],
        ),
      );
      await tester.pump();
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('book-toolbar-chapter-title')),
            )
            .style
            ?.color,
        Colors.white,
      );
      expect(
        tester
            .widget<Text>(
              find.descendant(
                of: find.byKey(const ValueKey('book-dock-toc')),
                matching: find.text('目录'),
              ),
            )
            .style
            ?.color,
        Colors.white,
      );
      expect(
        tester
            .widget<GlassSlider>(
              find.descendant(
                of: find.byKey(const ValueKey('book-progress-slider')),
                matching: find.byType(GlassSlider),
              ),
            )
            .activeColor,
        Colors.white,
      );

      sampler.onChanged(
        const ReaderOverlayTone(
          top: Brightness.light,
          bottom: Brightness.light,
          secondaryBottom: Brightness.light,
          bottomSlots: [
            Brightness.light,
            Brightness.light,
            Brightness.light,
            Brightness.light,
          ],
        ),
      );
      await tester.pump();
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('book-toolbar-chapter-title')),
            )
            .style
            ?.color,
        Colors.black,
      );

      // 2. 点击顶部标题弹出方案 B 全宽底部输入卡，支持清空并保存
      await tester.tap(find.text('测试书名很长很长用来验证全宽底部输入卡'));
      await tester.pumpAndSettle();
      final sheetRect = tester.getRect(
        find.byKey(const ValueKey('moyue-rename-input-sheet')),
      );
      final screenRect = tester.getRect(find.byType(Scaffold));
      expect(
        sheetRect.width,
        closeTo(screenRect.width.clamp(0.0, 640.0), 1.0),
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.byKey(const ValueKey('moyue-rename-sheet-handle')),
        findsOneWidget,
      );
      final inputBoxRect = tester.getRect(
        find.byKey(const ValueKey('moyue-rename-input-box')),
      );
      expect(inputBoxRect.height, 48.0);
      expect(tester.widget<TextField>(find.byType(TextField)).maxLines, 1);
      final decorator = tester.widget<InputDecorator>(
        find.descendant(
          of: find.byKey(const ValueKey('moyue-rename-input-box')),
          matching: find.byType(InputDecorator),
        ),
      );
      final resolvedDecoration = decorator.decoration.applyDefaults(
        Theme.of(
          tester.element(find.byType(InputDecorator)),
        ).inputDecorationTheme,
      );
      expect(resolvedDecoration.border, InputBorder.none);
      expect(resolvedDecoration.enabledBorder, InputBorder.none);
      expect(resolvedDecoration.focusedBorder, InputBorder.none);
      expect(resolvedDecoration.filled, isFalse);

      await tester.tap(find.byKey(const ValueKey('moyue-rename-clear-button')));
      await tester.pump();
      await tester.enterText(find.byType(TextField), '全宽重命名新书名');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('全宽重命名新书名'), findsOneWidget);
    });

    testWidgets('普通模式使用 Liquid Glass 进度条，墨水模式保持简洁原生滑块', (tester) async {
      final bytes = Uint8List.fromList(
        utf8.encode(
          '第一章 测试\n${List.filled(60, '这是一段用于测试液态玻璃进度条渲染的文本。').join('\n')}',
        ),
      );
      final doc = ReadingDocument(
        id: 'txt-glass-slider',
        title: '进度条测试',
        content: '',
        kind: DocumentKind.txt,
        updatedAt: DateTime(2026),
      );
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);

      Widget buildApp({bool inkMode = false}) => DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildMoyueTheme(
            brightness: Brightness.light,
            inkMode: inkMode,
            seedColor: MoyuePalette.moss,
            fontFamily: MoyueFontFamily.system,
          ),
          home: BookReaderPage(document: doc, initialBytes: bytes),
        ),
      );

      // 普通模式：工具栏进度条使用与设置页玻璃透度同款配置的 GlassSlider
      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();
      final glassSliderFinder = find.descendant(
        of: find.byKey(const ValueKey('book-progress-slider')),
        matching: find.byType(GlassSlider),
      );
      expect(glassSliderFinder, findsOneWidget);
      final glassSlider = tester.widget<GlassSlider>(glassSliderFinder);
      expect(glassSlider.trackHeight, 6);
      expect(glassSlider.thumbRadius, 14);
      expect(glassSlider.useOwnLayer, isTrue);
      expect(glassSlider.settings, isNotNull);
      expect(glassSlider.quality, isNull);
      // GlassSlider 不能位于 GlassContainer 子树内部，否则会被 avoidsRefraction 降级失去高光反射
      expect(
        find.ancestor(
          of: glassSliderFinder,
          matching: find.byType(GlassContainer),
        ),
        findsNothing,
      );
      final inheritedGlass = tester
          .element(glassSliderFinder)
          .dependOnInheritedWidgetOfExactType<InheritedLiquidGlass>();
      expect(inheritedGlass?.avoidsRefraction ?? false, isFalse);

      // 墨水模式：工具栏进度条回退为平面 Material Slider，不渲染 GlassSlider
      display.setMode(ReadingDisplayMode.ink);
      await tester.pumpWidget(buildApp(inkMode: true));
      await tester.pumpAndSettle();
      expect(find.byType(GlassSlider), findsNothing);
      expect(
        find.byKey(const ValueKey('book-progress-slider')),
        findsOneWidget,
      );
      expect(find.byType(Slider), findsOneWidget);
    });

    testWidgets('进度条拖动触发分页方向微滑与书页轻退聚焦、滚动阻尼追随，墨水模式保持零动画', (tester) async {
      await BookReaderPreferences.instance.update(
        const BookReaderSettings(readingMode: BookReadingMode.paged),
      );
      final bytes = Uint8List.fromList(
        utf8.encode(
          '第一章 动画测试\n${List.filled(90, '这是一段用于测试拖动进度条方向微滑与滚动阻尼追随的长段落文字内容。').join('\n')}',
        ),
      );
      final doc = ReadingDocument(
        id: 'txt-scrub-animation-test',
        title: '拖动动效测试',
        content: '',
        kind: DocumentKind.txt,
        updatedAt: DateTime(2026),
      );
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);

      Widget buildApp({bool inkMode = false}) => DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildMoyueTheme(
            brightness: Brightness.light,
            inkMode: inkMode,
            seedColor: MoyuePalette.moss,
            fontFamily: MoyueFontFamily.system,
          ),
          home: BookReaderPage(document: doc, initialBytes: bytes),
        ),
      );

      // 1. 分页模式：向右拖动跨页时，book-scrub-motion-layer 触发轻退缩放与正向微滑
      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();

      final sliderFinder = find.byKey(const ValueKey('book-progress-slider'));
      final sliderRect = tester.getRect(sliderFinder);
      final motionLayer = find.byKey(const ValueKey('book-scrub-motion-layer'));

      final drag = await tester.startGesture(
        Offset(sliderRect.left + 16, sliderRect.center.dy),
      );
      await tester.pump();
      await drag.moveTo(
        Offset(sliderRect.left + sliderRect.width * 0.8, sliderRect.center.dy),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));

      final midTransform = tester.widget<Transform>(
        find
            .descendant(of: motionLayer, matching: find.byType(Transform))
            .first,
      );
      // 轻退缩放 < 1.0 且正向翻页从右侧微滑进入（tx > 0）
      expect(midTransform.transform.storage[0], lessThan(1.0));
      expect(midTransform.transform.storage[12], greaterThan(0.0));

      await drag.up();
      await tester.pumpAndSettle();
      // 松手后动画收敛回单位矩阵，不残留位移或缩放
      final settledTransform = tester.widget<Transform>(
        find
            .descendant(of: motionLayer, matching: find.byType(Transform))
            .first,
      );
      expect(settledTransform.transform, Matrix4.identity());

      // 2. 滚动模式：拖动进度条时正文按帧阻尼追随并收敛到位
      await BookReaderPreferences.instance.update(
        const BookReaderSettings(readingMode: BookReadingMode.scroll),
      );
      await tester.pumpAndSettle();
      final scrollableFinder = find
          .descendant(of: motionLayer, matching: find.byType(Scrollable))
          .first;
      final scrollPosition = tester
          .state<ScrollableState>(scrollableFinder)
          .position;
      // 先回到开头，再向右拖动进度条验证逐帧阻尼追随
      await tester.tapAt(Offset(sliderRect.left + 14, sliderRect.center.dy));
      await tester.pumpAndSettle();
      final startPixels = scrollPosition.pixels;

      final scrollDrag = await tester.startGesture(
        Offset(sliderRect.left + 16, sliderRect.center.dy),
      );
      await tester.pump();
      await scrollDrag.moveTo(
        Offset(sliderRect.left + sliderRect.width * 0.75, sliderRect.center.dy),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 24));
      final earlyOffset = scrollPosition.pixels;
      expect(earlyOffset, greaterThan(startPixels));
      await scrollDrag.up();
      await tester.pumpAndSettle();
      expect(scrollPosition.pixels, greaterThan(earlyOffset));

      // 3. 墨水模式：拖动期间不产生缩放或透明微滑层
      await BookReaderPreferences.instance.update(
        const BookReaderSettings(readingMode: BookReadingMode.paged),
      );
      display.setMode(ReadingDisplayMode.ink);
      await tester.pumpWidget(buildApp(inkMode: true));
      await tester.pumpAndSettle();
      final inkSliderRect = tester.getRect(sliderFinder);
      final inkDrag = await tester.startGesture(
        Offset(inkSliderRect.left + 16, inkSliderRect.center.dy),
      );
      await tester.pump();
      await inkDrag.moveTo(
        Offset(
          inkSliderRect.left + inkSliderRect.width * 0.8,
          inkSliderRect.center.dy,
        ),
      );
      await tester.pump(const Duration(milliseconds: 40));
      final inkTransform = tester.widget<Transform>(
        find
            .descendant(of: motionLayer, matching: find.byType(Transform))
            .first,
      );
      expect(inkTransform.transform, Matrix4.identity());
      final inkOpacity = tester.widget<Opacity>(
        find.descendant(of: motionLayer, matching: find.byType(Opacity)).first,
      );
      expect(inkOpacity.opacity, 1.0);
      await inkDrag.up();
      await tester.pumpAndSettle();
    });
  });
}
