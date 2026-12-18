@TestOn('vm')
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/native/archive_writer.dart';
import 'package:moyue_application/services/package_archive_codec.dart';
import 'package:moyue_application/services/package_stream_io.dart';

void main() {
  const native = String.fromEnvironment('MOYUE_CORE_TEST_LIBRARY') != '';
  late Directory dir;
  late File target;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('墨阅 ZIP-');
    target = File('${dir.path}/输出.moyue');
    if (native) expect(nativeWriterAvailable, isTrue);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('磁盘与内存混合导出保留顺序、中文路径、空文件和校验值', () async {
    final rng = Random(137);
    final bytes = Uint8List.fromList(
      List.generate(196609, (_) => rng.nextInt(256)),
    );
    final source = File('${dir.path}/磁盘 数据')..writeAsBytesSync(bytes);
    final paths = {
      for (var i = 0; i < 4; i++) '目录/章节 $i.md': source.path,
      '媒体/片段.mp4': source.path,
    };
    final memory = {
      '空白.md': Uint8List(0),
      '封面.webp': Uint8List(0),
      'meta.json': Uint8List.fromList([123, 125]),
    };
    final expected = {for (final key in paths.keys) key: bytes, ...memory};
    for (final threads in <int?>[null, 1, 2, 3, 4, 0]) {
      writePackageArchive(target.path, paths, memory, threads: threads);
      final zip = target.readAsBytesSync();
      final entries =
          (ZipDirectory()..read(InputMemoryStream(zip))).fileHeaders;
      expect(entries.map((e) => e.filename), orderedEquals(expected.keys));
      for (final e in entries) {
        expect(
          e.compressionMethod,
          e.filename.endsWith('.mp4') || e.filename.endsWith('.webp') ? 0 : 8,
        );
        expect(e.crc32, getCrc32(expected[e.filename]!));
      }
      final decoded = await PackageArchiveCodec.decode(zip);
      final payload = await openPackageStream(
        const Stream.empty(),
        path: target.path,
      );
      try {
        for (final key in expected.keys) {
          final hash = sha256.convert(expected[key]!).toString();
          expect(decoded.hashes[key], hash);
          expect(payload.hashes[key], hash);
          expect(sha256.convert(await payload.read(key)).toString(), hash);
        }
      } finally {
        await payload.close();
      }
      if (Platform.isLinux && native && threads == 4) {
        final check = await Process.run('unzip', ['-t', target.path]);
        expect(check.exitCode, 0, reason: check.stdout.toString());
      }
    }
  });

  test('路径、条目数量、原文与 ZIP 最终大小限制均生效', () {
    final data = Uint8List(32);
    final memory = {'a.md': data, 'b.md': data};
    for (final key in ['../a.md', './a.md']) {
      expect(
        () => writePackageArchive(target.path, {}, {...memory, key: data}),
        throwsFormatException,
      );
    }
    writePackageArchive(target.path, {}, memory);
    final length = target.lengthSync();
    for (final limits in [
      const PackageArchiveLimits(entries: 1),
      const PackageArchiveLimits(fileBytes: 31),
      const PackageArchiveLimits(totalBytes: 63),
      PackageArchiveLimits(compressedBytes: length - 1),
    ]) {
      expect(
        () => writePackageArchive(target.path, {}, memory, limits: limits),
        throwsA(
          isA<DocumentFailure>().having(
            (e) => e.reason,
            'reason',
            DocumentFailureReason.exportTooLarge,
          ),
        ),
      );
    }
  });

  if (!native) return;

  test('工作线程遇到缺失或长度已改变的输入时中止并释放文件', () {
    final source = File('${dir.path}/in')..writeAsBytesSync([1, 2, 3]);
    for (final size in [2, 4, 3]) {
      final entries = <ExportEntry>[
        for (int i = 0; i < 8; i++)
          (
            name: '$i.md',
            path: size == 3 && i == 2 ? '${dir.path}/missing' : source.path,
            bytes: null,
            size: i == 2 ? size : 3,
            store: false,
          ),
      ];
      expect(
        () => writeNativeArchive(target.path, entries, 1 << 20, 4),
        throwsA(isA<FileSystemException>()),
      );
      target.deleteSync();
    }
  });

  test('并行批次切换与超预算文件流式写入结果一致', () async {
    final source = File('${dir.path}/chapter')
      ..writeAsBytesSync(Uint8List(1 << 20));
    final large = File('${dir.path}/large')
      ..writeAsBytesSync(Uint8List(17 << 20));
    final paths = {
      for (int i = 0; i < 18; i++) '$i.md': source.path,
      'large.md': large.path,
    };
    final smallHash = (await sha256.bind(source.openRead()).single).toString();
    final largeHash = (await sha256.bind(large.openRead()).single).toString();
    for (final n in [1, 0, 4]) {
      writePackageArchive(target.path, paths, {}, threads: n);
      final payload = await openPackageStream(
        const Stream.empty(),
        path: target.path,
      );
      try {
        expect(payload.sizes['large.md'], 17 << 20);
        expect(payload.hashes, {
          for (int i = 0; i < 18; i++) '$i.md': smallHash,
          'large.md': largeHash,
        });
      } finally {
        await payload.close();
      }
    }
  });
}
