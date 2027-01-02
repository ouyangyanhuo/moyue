import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/features/reader/document/chunked_txt_view.dart';
import 'package:moyue_application/features/reader/document/document_reader_page.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/reading_progress_service.dart';
import 'package:moyue_application/native/txt.dart';
import 'package:moyue_application/services/book/txt_book_parser.dart';
import 'package:moyue_application/services/book/txt_reader_source.dart';
import 'package:moyue_application/services/document_package_service.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/package_stores.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('原生 TXT', () {
    late Directory root;
    setUp(() async {
      root = await Directory.systemTemp.createTemp('moyue_txt_');
    });
    tearDown(() => root.delete(recursive: true));

    test('内存和文件索引一致，跨缓冲区换行、多字节字符及超长行可无损拼回', () async {
      final text = '${'a' * 65535}\r\n${'字' * 4095}${'😀\r正文\n' * 12000}';
      final file = File('${root.path}/中文 空格.txt');
      for (final (input, codec) in <(List<int>, int)>[
        ([], 0),
        ([0xef, 0xbb, 0xbf], 0),
        (utf8.encode(text), 0),
        (utf8.encode('\ufeff${'a' * 2399}\r\n\ufeff正文'), 0),
        (utf8.encode('${'x' * 65535}😀'), 0),
        (const Utf16Encoder().encodeUtf16Le(text, true), 0),
        (utf16.encode(text), 0),
        (gbk.encode('中文\r\n' * 16000), 0),
        (shiftJis.encode('日本語\n' * 5000), 4),
        (latin1.encode('café\r\n' * 5000), 5),
      ]) {
        final bytes = Uint8List.fromList(input);
        await file.writeAsBytes(bytes);
        final index = indexNativeTxt(path: file.path, encoding: codec);
        final memory = indexNativeTxt(bytes: bytes, encoding: codec);
        expect(index.blocks, memory.blocks);
        expect(index.encoding, memory.encoding);
        final decoded = decodeTxtBytes(
          bytes,
          preferredEncoding: TxtEncodingOption.all[codec],
        );
        final expected = normalizeTxtNewlines(decoded.text);
        expect(index.totalChars, expected.length);
        final output = StringBuffer();
        for (var i = 0; i < index.count; i++) {
          final chunk = readNativeTxt(
            file.path,
            index.offset(i),
            index.length(i),
          );
          final body = decodeTxtBlock(chunk, index.encoding);
          expect(body.length, index.chars(i));
          expect(body.length, lessThanOrEqualTo(4096));
          output.write(body);
        }
        expect(
          output.toString() == expected,
          isTrue,
          reason: decoded.detectedEncoding,
        );
      }
    });

    test('持久索引不存正文，窗口读取、编辑与编码切换后能重建', () async {
      sqfliteFfiInit();
      sqflite.databaseFactory = databaseFactoryFfi;
      final store = DiskPackageStore(root);
      final service = DocumentPackageService(store: store);
      addTearDown(service.close);
      final text = '中文正文😀\r\n' * 30000;
      final book = await service.importFile('原文.txt', utf8.encode(text));
      expect((await service.loadBookIndex(book))!.spine, isEmpty);
      await service.close();
      final db = await service.index;
      expect((await db.txtIndex(book.id))!.index, isNotNull);
      final unchanged = await service.updateTxtEncoding(book, 'auto');
      expect(unchanged.updatedAt, book.updatedAt);
      expect((await db.txtIndex(book.id))!.index, isNotNull);
      // 模拟没有偏移表的 v14 旧书，首次打开从本地文件补建。
      await service.close();
      final old = await databaseFactoryFfi.openDatabase(
        await store.databasePath(),
      );
      await old.execute('DROP TABLE txt_indexes');
      await old.execute('UPDATE books SET encoding = NULL');
      await old.setVersion(14);
      await old.close();
      final upgraded = await service.index;
      expect((await upgraded.txtIndex(book.id))!.index, isNull);
      store.reads.clear();
      final source = (await service.openTxtReader(book))!;
      expect(
        (await upgraded.txtIndex(book.id))!.index!.blocks,
        source.index.blocks,
      );
      final mid = source.indexForFraction(0.5);
      expect(await source.load(mid), contains('正文'));
      expect(source.peek(0), isNull);
      expect(source.peek(mid - 2), isNotNull);
      expect(source.peek(mid + 4), isNotNull);
      await source.load(mid + 4);
      expect(source.peek(mid + 8), isNotNull);
      expect(source.peek(mid), isNull);
      await source.load(mid + 2);
      expect(source.peek(mid), isNotNull);
      expect(source.peek(mid + 8), isNull);
      await source.load(0);
      expect(source.peek(mid), isNull);
      expect(store.reads, isEmpty);

      final changed = await service.updateTxtEncoding(book, 'latin1');
      expect((await upgraded.txtIndex(book.id))!.index, isNull);
      final other = (await service.openTxtReader(changed))!;
      expect(other.index.encoding, 5);
      expect(other.fingerprint, isNot(source.fingerprint));
      final edited = await service.saveTxt(
        title: '原文',
        content: '更新正文',
        existing: changed,
        encoding: 'utf-8',
      );
      final reopened = (await service.openTxtReader(edited))!;
      expect(await reopened.load(0), '更新正文');
      expect((await upgraded.txtIndex(book.id))!.index, isNotNull);
    });

    testWidgets('直接从中间块恢复，反向滚动可取得上一块锚点', (tester) async {
      final source = await tester.runAsync(() async {
        final file = File('${root.path}/阅读.txt');
        await file.writeAsString('一二三四五六七八九十\n' * 10000);
        final reader = TxtReaderSource(
          file.path,
          indexNativeTxt(path: file.path),
          'sample',
        );
        await reader.load(20);
        return reader;
      });
      final progress = ReadingProgress(
        layout:
            '${source!.fingerprint}:txt:800.0:600.0:72.0:92.0:1.0:null:null:null:null',
        offset: 0,
        extent: 0,
        textScale: 1,
        sectionIndex: 20,
        sectionOffset: 150,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: DocumentReaderPage(
            initialTxtSource: Future.value(source),
            initialProgress: Future.value(progress),
            document: ReadingDocument(
              id: 'sample',
              folderId: 'folder',
              title: '阅读',
              updatedAt: DateTime.now(),
              kind: DocumentKind.txt,
              contentLoaded: false,
              content: '',
              bookFileSizeBytes: 310000,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final state = tester.state<ChunkedTxtViewState>(
        find.byType(ChunkedTxtView),
      );
      expect(state.captureAnchor()!.sectionIndex, 20);
      expect(state.captureAnchor()!.sectionOffset, closeTo(150, 1));
      state.widget.controller.jumpTo(-500);
      await tester.pumpAndSettle();
      expect(state.captureAnchor()!.sectionIndex, 19);
      expect(source.peek(0), isNull);
    });
  }, skip: !nativeTxtAvailable);
}
