// flutter test tool/archive_export_benchmark.dart --dart-define=MOYUE_CORE_TEST_LIBRARY=<absolute path>
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/native/archive_writer.dart';
import 'package:moyue_application/services/package_archive_codec.dart';
import 'package:moyue_application/services/package_stream_io.dart';

const mib = 1 << 20;
const cases = [
  ('1MiB', 1, mib, 0),
  ('32MiB', 1, 32 * mib, 0),
  ('32x1MiB', 32, mib, 0),
  ('128x512KiB', 128, mib ~/ 2, 0),
  ('STORE', 0, 0, 64 * mib),
  ('mixed', 64, mib, 64 * mib),
  ('tiny', 4095, 128, 0),
  ('random', 16, mib, 0),
];

Map<String, String> fixture(Directory dir, (String, int, int, int) scenario) {
  final (label, count, size, media) = scenario;
  final paths = <String, String>{};
  final rng = Random(187);
  final block = Uint8List(65536);
  void add(String name, int length, bool entropy) {
    final f = File('${dir.path}/$name');
    final out = f.openSync(mode: FileMode.write);
    try {
      for (int i = 0; i < min(length, block.length); i++) {
        block[i] = entropy
            ? rng.nextInt(256)
            : i % 128 < 48
            ? 32 + rng.nextInt(90)
            : 97 + i % 17;
      }
      for (int off = 0; off < length; off += block.length) {
        block[0] = rng.nextInt(256);
        out.writeFromSync(block, 0, min(block.length, length - off));
      }
    } finally {
      out.closeSync();
    }
    paths[name] = f.path;
  }

  for (int n = 0; n < count; n++) {
    add('chapter$n.md', size, label == 'random');
  }
  if (media > 0) add('video.mp4', media, true);
  return paths;
}

// 计时结束后用 Dart 独立读回每个条目。只统计能还原全部原文的导出。
void verify(File zip, Map<String, String> paths, Map<String, Uint8List> meta) {
  final input = InputFileStream(zip.path);
  try {
    final entries = PackageArchiveCodec.inspect(
      input,
      const PackageArchiveLimits(),
    );
    expect(
      entries.map((e) => e.$1),
      orderedEquals([...paths.keys, ...meta.keys]),
    );
    for (final (name, header) in entries) {
      final output = OutputMemoryStream();
      PackageArchiveCodec.extract(header, output);
      final data = output.getBytes();
      final source = meta[name] ?? File(paths[name]!).readAsBytesSync();
      expect(getCrc32(data), header.crc32, reason: name);
      expect(listEquals(data, source), isTrue, reason: name);
    }
  } finally {
    input.closeSync();
  }
}

void main() {
  test('ZIP writer throughput, Dart / 1 / 2 / 3 / 4 / auto', () {
    expect(nativeWriterAvailable, isTrue);
    const modes = <int?>[null, 1, 2, 3, 4, 0];
    for (final scenario in cases) {
      final dir = Directory.systemTemp.createTempSync('zip-writer-');
      try {
        final paths = fixture(dir, scenario);
        final meta = {
          'meta.json': Uint8List.fromList([123, 125]),
        };
        final zip = File('${dir.path}/out.zip');
        final times = {for (final n in modes) n: <int>[]};
        final sizes = <int?, int>{};
        for (int round = 0; round < 3; round++) {
          for (int i = 0; i < modes.length; i++) {
            final n = modes[(i + 2 * round) % modes.length];
            final timer = Stopwatch()..start();
            writePackageArchive(zip.path, paths, meta, threads: n);
            times[n]!.add(timer.elapsedMicroseconds);
            sizes[n] = zip.lengthSync();
            verify(zip, paths, meta);
            zip.deleteSync();
          }
        }
        for (final t in times.values) {
          t.sort();
        }
        final ms = times.values
            .map((t) => (t[1] / 1000).toStringAsFixed(1))
            .join('/');
        stdout.writeln(
          '${scenario.$1} ms $ms bytes ${modes.map((n) => sizes[n]).join('/')}',
        );
      } finally {
        dir.deleteSync(recursive: true);
      }
    }
  }, timeout: const Timeout(Duration(minutes: 12)));
}
