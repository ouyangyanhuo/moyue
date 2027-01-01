import 'dart:convert';
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/text_decoder.dart';

void main() {
  test('阅读指纹只包含正文，兼容 UTF-8、BOM、UTF-16 与字节视图', () async {
    final row = ReadingDocument(
      id: 'test',
      title: '测试',
      content: '',
      kind: DocumentKind.html,
      updatedAt: DateTime(2026),
      contentLoaded: false,
    );
    final bytes = utf8.encode('中A');
    final bom = [0xef, 0xbb, 0xbf];
    for (final data in [
      bytes,
      Uint8List.fromList([...bom, ...bytes]),
      Uint8List.fromList([...bom, ...bom, ...bytes]),
      Uint8List.fromList([0xff, 0xfe, 0x2d, 0x4e, 65, 0]),
      Uint8List.fromList([0xfe, 0xff, 0x4e, 0x2d, 0, 65]),
      Uint8List.sublistView(Uint8List.fromList([0, ...bytes, 0]), 1, 5),
    ]) {
      final result = await decodeReadingDocument(row, data);
      expect(result.content, '中A');
      expect(result.contentFingerprint, sha256.convert(bytes).toString());
    }
  });

  test('后台解码大文档时沿用解码后 UTF-8 正文的阅读位置指纹', () async {
    final content = '# 中文标题\n${'旧文档内容\n' * 9000}';
    final row = ReadingDocument(
      id: 'legacy',
      title: '中文标题',
      content: '',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
      contentLoaded: false,
    );
    final bytes = Uint8List.fromList(gbk.encode(content));
    expect(bytes.length, greaterThan(backgroundDocumentTextThreshold));
    final loaded = await decodeReadingDocument(row, bytes);
    expect(loaded.content, content);
    expect(loaded.contentLoaded, isTrue);
    expect(
      loaded.contentFingerprint,
      sha256.convert(utf8.encode(content)).toString(),
    );
    expect(
      loaded.copyWith(title: '改名').contentFingerprint,
      loaded.contentFingerprint,
    );
    expect(loaded.copyWith(content: '新正文').contentFingerprint, isNull);
    expect(loaded.metadata.contentFingerprint, isNull);
  });

  test('导入文本可识别 UTF-8 BOM', () {
    final bytes = Uint8List.fromList([
      0xef,
      0xbb,
      0xbf,
      ...utf8.encode('# 中文标题'),
    ]);
    expect(decodeImportedText(bytes), '# 中文标题');
  });

  test('导入文本在 UTF-8 无效时回退到 GBK', () {
    final bytes = Uint8List.fromList(gbk.encode('# 中文标题\n正文内容'));
    expect(decodeImportedText(bytes), '# 中文标题\n正文内容');
  });

  test('旧式 ZIP 的 GBK 中文文件名可以恢复', () {
    final encodedName = gbk.encode('中文文档.md');
    final archiveName = String.fromCharCodes(encodedName);
    expect(decodeArchiveFileName(archiveName), '中文文档.md');
  });
}
