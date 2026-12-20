// flutter test tool/ink_image_benchmark.dart -r expanded --dart-define=MOYUE_CORE_TEST_LIBRARY=<absolute path>
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/native/src/ink_image_ffi.dart';
import 'package:moyue_application/services/ink_image_processor.dart';

Uint8List _pixelsFor(int width, int height) {
  final data = Uint8List(width * height * 4);
  var state = 1357;
  for (var i = 0; i < data.length; i += 4) {
    state = (state * 1664525 + 1013904223) & 0xffffffff;
    data[i] = state >> 24;
    data[i + 1] = state >> 16;
    data[i + 2] = state >> 8;
    data[i + 3] = 255;
  }
  return data;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('墨模式处理耗时，单位 ms，每组预热一次后取中位值', () async {
    expect(inkImageAvailable, isTrue);
    for (final (w, rounds) in [
      (256, 7),
      (1024, 7),
      (1280, 7),
      (2048, 7),
      (1024, 20),
    ]) {
      final source = _pixelsFor(w, w);
      final kernel = <int>[];
      final transfer = <int>[];
      // 单独测量进出原生缓冲区的复制和 C++ 调用，不含 PNG 编解码。
      using((arena) {
        final ptr = arena<Uint8>(source.length);
        final bytes = ptr.asTypedList(source.length);
        final ramp = arena<Uint32>(16);
        for (var i = 0; i < 16; i++) {
          ramp[i] = moyueInkGrayRamp[i].toARGB32() & 0xffffff;
        }
        for (var i = -1; i < rounds; i++) {
          final copies = Stopwatch()..start();
          bytes.setAll(0, source);
          copies.stop();
          final timer = Stopwatch()..start();
          final status = nativeInkQuantize(ptr, w, w, ramp, i.isOdd ? 1 : 0);
          timer.stop();
          expect(status, 0);
          copies.start();
          final result = TransferableTypedData.fromList([bytes]);
          copies.stop();
          expect(result.materialize().lengthInBytes, source.length);
          if (i >= 0) {
            transfer.add(copies.elapsedMicroseconds);
            kernel.add(timer.elapsedMicroseconds);
          }
        }
      }, malloc);
      // 端到端走阅读器同一入口，包含解码、后台调度、FFI 和图片重建。
      final encoded = await _encodeRgba(source, width: w, height: w);
      final total = <int>[];
      final startRss = ProcessInfo.currentRss;
      var maxRss = startRss;
      for (var i = -1; i < rounds; i++) {
        final timer = Stopwatch()..start();
        final result = await InkImageProcessor.process(
          encoded,
          dark: i.isOdd,
          maximumDimension: w,
        );
        final elapsed = timer.elapsedMicroseconds;
        expect(result, isNotNull);
        maxRss = math.max(maxRss, ProcessInfo.currentRss);
        result!.dispose();
        if (i >= 0) total.add(elapsed);
      }
      stdout.writeln(
        'side=$w n=$rounds kernel=${ms(kernel)} copies=${ms(transfer)} total=${ms(total)} rssMiB=${startRss >> 20}/${maxRss >> 20}/${ProcessInfo.currentRss >> 20}',
      );
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}

String ms(List<int> times) {
  times.sort();
  return (times[times.length ~/ 2] / 1000).toStringAsFixed(2);
}

Future<Uint8List> _encodeRgba(
  Uint8List rgba, {
  required int width,
  required int height,
}) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
  try {
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: width,
      height: height,
      rowBytes: width * 4,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    try {
      final codec = await descriptor.instantiateCodec();
      try {
        final image = (await codec.getNextFrame()).image;
        try {
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          return png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
        } finally {
          image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}
