@TestOn('vm')
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/native/archive.dart';
import 'package:moyue_application/native/moyue_core.dart';
import 'package:moyue_application/native/src/core_ffi.dart';
import 'package:moyue_application/services/package_stream_io.dart';

void main() {
  test('missing native library permits Dart fallback', () {
    expect(probeLibrary('moyue_core_missing_for_test.invalid'), isNull);
    expect(
      MoyueCore.isAvailable,
      MoyueCore.abiVersion == MoyueCore.supportedAbi,
    );
  });

  const path = String.fromEnvironment('MOYUE_CORE_TEST_LIBRARY');
  if (path.isNotEmpty) {
    test('compiled C++ library exposes the supported ABI', () {
      expect(probeLibrary(path), MoyueCore.supportedAbi);
      expect(nativeArchiveAvailable, isTrue);
    });

    test('native output, CRC and SHA match across chunk boundaries', () {
      final dir = Directory.systemTemp.createTempSync('墨阅-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final target = File('${dir.path}/校验.tmp');
      final random = Random(45);
      for (final n in [0, 1, 65535, 65536, 65537, 3 * 65536]) {
        final bytes = Uint8List.fromList(
          List.generate(n, (_) => random.nextInt(256)),
        );
        for (final method in [CompressionType.none, CompressionType.deflate]) {
          final header = _header(bytes, method);
          expect(header.file!.compressionMethod, method);
          final result = extractNativeEntry(header, target.path)!;
          expect(result.size, n);
          expect(result.crc, getCrc32(bytes));
          expect(result.hash, sha256.convert(bytes).toString());
          expect(target.readAsBytesSync(), bytes);
        }
      }
    });

    test(
      'invalid size, truncated data and write failures do not fall back',
      () {
        final dir = Directory.systemTemp.createTempSync('moyue-invalid-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final target = File('${dir.path}/out');
        final bytes = Uint8List(200000);
        final header = _header(bytes, CompressionType.deflate)
          ..uncompressedSize = 10;
        expect(
          () => extractNativeEntry(header, target.path),
          throwsA(
            isA<DocumentFailure>().having(
              (e) => e.reason,
              'reason',
              DocumentFailureReason.packageTooLarge,
            ),
          ),
        );
        expect(target.lengthSync(), lessThanOrEqualTo(10));
        final bad = _header(bytes, CompressionType.deflate);
        final raw = bad.file!.getStream(decompress: false);
        raw.setPosition(raw.length - 1);
        expect(
          () => extractNativeEntry(bad, target.path),
          throwsFormatException,
        );
        expect(
          () => extractNativeEntry(
            _header(bytes, CompressionType.none),
            dir.path,
          ),
          throwsA(isA<FileSystemException>()),
        );
      },
    );
  }

  test('Dart 回退在写入超过声明大小前拒绝条目', () {
    final dir = Directory.systemTemp.createTempSync('moyue-limit-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final target = File('${dir.path}/out');
    for (final method in [
      CompressionType.none,
      CompressionType.deflate,
      CompressionType.bzip2,
    ]) {
      final header = _header(Uint8List(131072), method)..uncompressedSize = 10;
      header.file!.uncompressedSize = 10;
      expect(
        () => extractDartEntry(header, target.path),
        throwsA(
          isA<DocumentFailure>().having(
            (e) => e.reason,
            'reason',
            DocumentFailureReason.packageTooLarge,
          ),
        ),
      );
      expect(target.lengthSync(), lessThanOrEqualTo(10));
    }
  });

  test(
    'mixed ZIP stages STORE, DEFLATE and BZIP2 with identical hashes',
    () async {
      final archive = Archive();
      final data = Uint8List(200000)..fillRange(0, 200000, 65);
      for (final method in [
        CompressionType.none,
        CompressionType.deflate,
        CompressionType.bzip2,
      ]) {
        archive.addFile(
          ArchiveFile.bytes('${method.name}.md', data)..compression = method,
        );
      }
      final payload = await openPackageStream(
        Stream.value(ZipEncoder().encode(archive)),
      );
      addTearDown(payload.close);
      expect(payload.sizes.length, 3);
      for (final key in payload.keys) {
        expect(await payload.read(key), data);
        expect(payload.hashes[key], sha256.convert(data).toString());
      }
    },
  );
}

ZipFileHeader _header(Uint8List data, CompressionType method) {
  final archive = Archive()
    ..addFile(ArchiveFile.bytes('file.md', data)..compression = method);
  final zip = ZipEncoder().encode(archive);
  return (ZipDirectory()..read(InputMemoryStream(zip))).fileHeaders.single;
}
