import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/native/hash.dart';
import 'package:moyue_application/services/document_package_service.dart';
import 'package:moyue_application/services/image_compression_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../test/support/package_stores.dart';

const mib = 1 << 20;

double median(List<int> times) {
  times.sort();
  return times[times.length ~/ 2] / 1000;
}

// 合成 100 份资源。用固定压缩器隔离设备编解码差异，统计实际调用次数。
Future<void> benchmarkCas(int unique) async {
  final archive = Archive()..addFile(ArchiveFile.string('doc.md', '# bench'));
  for (var i = 0; i < 100; i++) {
    final image = Uint8List(120 * 1024)
      ..setAll(0, [137, 80, 78, 71, 13, 10, 26, 10, i % unique]);
    archive.addFile(ArchiveFile.noCompress('img/$i.png', image.length, image));
  }
  final zip = ZipEncoder().encodeBytes(archive);
  final times = <int>[];
  for (var round = 0; round < 3; round++) {
    final root = Directory.systemTemp.createTempSync('cas-bench-');
    var calls = 0;
    final service = DocumentPackageService(
      store: DiskPackageStore(root),
      imageCompressor: ImageCompressionService(
        compressor:
            ({
              required Uint8List bytes,
              required int quality,
              required int maxDimension,
            }) async {
              calls++;
              return Uint8List(4096)..setAll(0, [
                82,
                73,
                70,
                70,
                0,
                0,
                0,
                0,
                87,
                69,
                66,
                80,
                bytes[8],
              ]);
            },
      ),
    );
    try {
      final timer = Stopwatch()..start();
      await service.importArchive('bench.zip', Stream.value(zip));
      times.add(timer.elapsedMicroseconds);
      final blobs = Directory('${root.path}/blobs')
          .listSync()
          .whereType<File>();
      expect(blobs.length, unique);
      expect(calls, unique);
      if (round == 2) {
        stdout.writeln(
          'unique=$unique calls=$calls blobs=${blobs.length} ms=${median(times)} rssMiB=${ProcessInfo.currentRss >> 20}',
        );
      }
    } finally {
      await service.close();
      root.deleteSync(recursive: true);
    }
  }
}

// 重复小输入以摊薄计时误差。磁盘测试包含打开文件和后台调度时间。
Future<double> measure(
  Future<String> Function() hash,
  String expected, {
  int count = 1,
}) async {
  expect(await hash(), expected);
  final times = <int>[];
  for (var round = 0; round < 3; round++) {
    final timer = Stopwatch()..start();
    for (var i = 0; i < count; i++) {
      await hash();
    }
    times.add(timer.elapsedMicroseconds);
  }
  return median(times) / count;
}

void main() {
  test('约 2 MiB 阅读正文哈希，包含原生调用和字节复制', () async {
    final content = '中文A\n' * (mib ~/ 4);
    final bytes = utf8.encode(content);
    final expected = sha256.convert(bytes).toString();
    final dart = await measure(
      () async => sha256.convert(utf8.encode(content)).toString(),
      expected,
    );
    final encoded = await measure(
      () async => MoyueHash.bytesSync(utf8.encode(content)),
      expected,
    );
    final reused = await measure(
      () async => MoyueHash.bytesSync(bytes),
      expected,
    );
    stdout.writeln('reader (ms): Dart=$dart encoded=$encoded reused=$reused');
  });

  test('SHA-256 和批量 CAS 导入耗时', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final root = await Directory.systemTemp.createTemp('moyue-hash-bench-');
    addTearDown(() => root.delete(recursive: true));
    final file = File('${root.path}/哈希.bin');
    stdout.writeln('native=${MoyueHash.isNative} 单位 ms，每项取三轮中位数');
    for (final size in [1024, 65536, mib, 64 * mib]) {
      final data = Uint8List(size);
      final expected = sha256.convert(data).toString();
      await file.writeAsBytes(data);
      final count = size < mib ? 128 : 1;
      final dart = await measure(
        () async => sha256.convert(data).toString(),
        expected,
        count: count,
      );
      final memory = await measure(
        () => MoyueHash.bytes(data),
        expected,
        count: count,
      );
      final stream = await measure(
        () async => (await sha256.bind(file.openRead()).single).toString(),
        expected,
      );
      final disk = await measure(() => MoyueHash.file(file.path), expected);
      stdout.writeln(
        'size=$size Dart=$dart MoyueHash=$memory stream=$stream file=$disk',
      );
    }
    for (final count in [100, 20, 1]) {
      await benchmarkCas(count);
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
