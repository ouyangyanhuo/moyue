@TestOn('vm')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/native/hash.dart';
import 'package:moyue_application/services/package_payload.dart';
import 'package:moyue_application/services/package_stream_io.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('moyue-hash-');
  });
  tearDown(() => root.delete(recursive: true));

  test('指定测试库时必须实际使用原生 SHA-256', () {
    const library = String.fromEnvironment('MOYUE_CORE_TEST_LIBRARY');
    if (library.isNotEmpty) expect(MoyueHash.isNative, isTrue);
  });

  test('内存切片、中文路径文件与原有 SHA-256 一致', () async {
    final file = File('${root.path}/墨阅 文档.bin');
    final data = Uint8List.fromList(List.generate(262150, (i) => i % 251));
    // 覆盖空输入、SHA-256 填充边界、文件分块与后台调度边界。
    for (final length in [
      0,
      1,
      55,
      56,
      63,
      64,
      65,
      65535,
      65536,
      65537,
      262144,
    ]) {
      final view = Uint8List.sublistView(data, 3, 3 + length);
      final expected = sha256.convert(view).toString();
      await file.writeAsBytes(view);
      expect(await MoyueHash.bytes(view), expected, reason: '内存 $length');
      expect(await MoyueHash.file(file.path), expected, reason: '文件 $length');
    }
  });

  test('缺失文件报读盘错误，不返回空文件摘要', () async {
    await expectLater(
      MoyueHash.file('${root.path}/missing'),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('导出时复用已知摘要，缺失时按完整文件计算', () async {
    final file = File('${root.path}/图片.png');
    final data = Uint8List(4096)..last = 1;
    await file.writeAsBytes(data);
    final info = await inspectExport(file.path, '');
    expect(info.hash, sha256.convert(data).toString());
    expect(info.size, data.length);
    expect(info.prefix, data.sublist(0, 256));
    expect((await inspectExport(file.path, 'cached')).hash, 'cached');
  });

  test('内存包和暂存包只读取图片头时不改变完整文件', () async {
    final bytes = Uint8List(4096)..last = 1;
    final files = {
      'a.png': bytes,
      'doc.md': Uint8List.fromList([35, 32, 65]),
    };
    final archive = Archive();
    files.forEach(
      (name, data) => archive.addFile(ArchiveFile.bytes(name, data)),
    );
    final staged = await openPackageStream(
      Stream.value(ZipEncoder().encodeBytes(archive)),
    );
    addTearDown(staged.close);
    for (final payload in [PackagePayload.memory(files), staged]) {
      expect(await payload.read('a.png', limit: 256), bytes.sublist(0, 256));
      expect(await payload.read('doc.md', limit: 256), files['doc.md']);
      expect(await payload.read('a.png'), bytes);
    }
  });
}
