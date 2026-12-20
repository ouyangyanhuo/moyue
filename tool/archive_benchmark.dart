// flutter test tool/archive_benchmark.dart --dart-define=MOYUE_CORE_TEST_LIBRARY=<absolute path>
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/native/archive.dart';
import 'package:moyue_application/services/package_archive_codec.dart';
import 'package:moyue_application/services/package_stream_io.dart';

const mib = 1024 * 1024;

// 仅用于对比旧版回读成本。
Future<EntryDigest> _baseline(ZipFileHeader header, String path) async {
  final file = FileHandle(path, mode: FileAccess.write);
  final out = OutputFileStream.withFileHandle(file, bufferSize: 65536);
  try {
    PackageArchiveCodec.extract(header, out);
  } finally {
    out.closeSync();
  }
  var crc = 0;
  final hash = await sha256
      .bind(
        File(path).openRead().map((chunk) {
          crc = getCrc32(chunk, crc);
          return chunk;
        }),
      )
      .single;
  return (size: out.length, crc: crc, hash: hash.toString());
}

Future<List<EntryDigest>> _run(String mode, String root) async {
  final input = InputFileStream('$root/data.zip');
  final results = <EntryDigest>[];
  try {
    for (final (_, header) in PackageArchiveCodec.inspect(
      input,
      const PackageArchiveLimits(),
    )) {
      final path = '$root/entry-${results.length}';
      final result = switch (mode) {
        'C' => (await extractNativeEntry(header, path))!,
        'B' => extractDartEntry(header, path),
        _ => await _baseline(header, path),
      };
      if (result.crc != header.crc32 ||
          result.size != header.uncompressedSize) {
        throw StateError('Incorrect output in $mode');
      }
      results.add(result);
    }
    return results;
  } finally {
    input.closeSync();
  }
}

void _fixture(String root, int text, int media, int count) {
  final archive = Archive();
  final block = Uint8List.fromList(List.generate(65536, (i) => 32 + i % 90));
  Uint8List data(int mb) {
    final bytes = Uint8List(mb * mib);
    for (int i = 0; i < bytes.length; i += block.length) {
      bytes.setRange(i, i + block.length, block);
    }
    return bytes;
  }

  if (text > 0) archive.addFile(ArchiveFile.bytes('body.md', data(text)));
  if (media > 0) {
    archive.addFile(
      ArchiveFile.noCompress('img.jpg', media * mib, data(media)),
    );
  }
  for (var i = 0; i < count; i++) {
    archive.addFile(ArchiveFile.bytes('$i.md', Uint8List(128)));
  }
  final output = OutputFileStream('$root/data.zip');
  try {
    ZipEncoder().encodeStream(archive, output);
  } finally {
    output.closeSync();
  }
}

void main() {
  test('compare staged archive extraction', () async {
    expect(nativeArchiveAvailable, isTrue);
    for (final (label, text, media, count) in [
      ('1MiB', 1, 0, 1),
      ('32MiB-DEFLATE', 32, 0, 1),
      ('64MiB-STORE', 0, 64, 1),
      ('128MiB-mixed', 64, 64, 0),
      ('4096-files', 0, 0, 4096),
    ]) {
      final temp = Directory.systemTemp.createTempSync('archive-bench-');
      try {
        _fixture(temp.path, text, media, count);
        List<EntryDigest>? reference;
        final times = {for (final mode in 'ABC'.split('')) mode: <int>[]};
        for (final order in ['ABC', 'BCA', 'CAB']) {
          for (final mode in order.split('')) {
            final timer = Stopwatch()..start();
            final results = await _run(mode, temp.path);
            times[mode]!.add(timer.elapsedMilliseconds);
            reference ??= results;
            expect(results, reference);
          }
        }
        for (final t in times.values) {
          t.sort();
        }
        stdout.writeln(
          '$label ms A/B/C ${times.values.map((t) => t[1]).join('/')}',
        );
      } finally {
        temp.deleteSync(recursive: true);
      }
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
