@TestOn('vm')
library;

import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/native/src/ink_image_ffi.dart';

void main() {
  if (!inkImageAvailable) {
    test('指定测试库时必须导出墨模式接口', () {
      expect(const String.fromEnvironment('MOYUE_CORE_TEST_LIBRARY'), isEmpty);
    });
    return;
  }

  // 迁移前用固定输入记录的 Dart 输出。每个十六进制字符是一个像素的色阶。
  const samples = [
    (1, 1, false, '4'),
    (1, 1, true, 'b'),
    (1, 33, false, '42e57cb39391b7a6a6367ce93a3879bdd'),
    (1, 33, true, 'bd1a834c6c6e485959c98316c5c786422'),
    (33, 1, false, '42e57cb39391b7a6a6367ce93a3879bdd'),
    (33, 1, true, 'bd1a834c6c6e485959c98316c5c786422'),
    (
      7,
      11,
      false,
      '42e57cb39291b7a6a6377ce93a3779bdd54bec37a8a44971b8c8b752c7cb86ac998533c68c186',
    ),
    (
      7,
      11,
      true,
      'bd1a834c6d6e485959c88316c5c886422ab413c8575bb68e473748ad38347953667acc3973e79',
    ),
  ];
  for (final (w, h, dark, levels) in samples) {
    test('原生量化逐像素匹配 $w × $h，dark=$dark', () {
      final input = _sample(w * h);
      final result = quantizeInkPixels(
        input,
        w,
        h,
        dark,
      ).materialize().asUint8List();
      final expected = Uint8List.fromList(input);
      for (var i = 0; i < levels.length; i++) {
        final level = int.parse(levels[i], radix: 16);
        final rgb = moyueInkGrayRamp[level].toARGB32();
        expected[i * 4] = rgb >> 16;
        expected[i * 4 + 1] = rgb >> 8;
        expected[i * 4 + 2] = rgb;
      }
      expect(result, orderedEquals(expected));
    });
  }

  test('透明像素保留原 Alpha，颜色由传入的色表决定', () {
    using((arena) {
      final p = arena<Uint8>(8);
      final bytes = p.asTypedList(8)
        ..setAll(0, [0, 0, 0, 0, 255, 255, 255, 123]);
      final ramp = arena<Uint32>(16);
      ramp[0] = 0x123456;
      ramp[15] = 0xabcdef;
      expect(nativeInkQuantize(p, 2, 1, ramp, 0), 0);
      expect(
        bytes,
        orderedEquals([0x12, 0x34, 0x56, 0, 0xab, 0xcd, 0xef, 123]),
      );
      expect(nativeInkQuantize(p, 0, 1, ramp, 0), isNonZero);
    });
  });

  test('尺寸与 RGBA 长度不一致时拒绝调用', () {
    expect(
      () => quantizeInkPixels(Uint8List(7), 2, 1, false),
      throwsArgumentError,
    );
  });
}

Uint8List _sample(int count) {
  final data = Uint8List(count * 4);
  var state = 1357;
  for (var i = 0; i < data.length; i += 4) {
    state = (state * 1664525 + 1013904223) & 0xffffffff;
    data[i] = state >> 24;
    data[i + 1] = state >> 16;
    data[i + 2] = state >> 8;
    data[i + 3] = state;
  }
  return data;
}
