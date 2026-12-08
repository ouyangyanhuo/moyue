import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/services/png_vertical_stitcher.dart';

Uint8List _solidRgba(int width, int height, int r, int g, int b, int a) {
  final bytes = Uint8List(width * height * 4);
  for (var i = 0; i < bytes.length; i += 4) {
    bytes[i] = r;
    bytes[i + 1] = g;
    bytes[i + 2] = b;
    bytes[i + 3] = a;
  }
  return bytes;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('流式纵向拼接多个 RGBA 分片并生成标准可解码 PNG，边界像素严格无错位', () async {
    const width = 16;
    final stitcher = PngVerticalStitcher(width: width);
    stitcher.addRgbaSlice(
      rgbaBytes: _solidRgba(width, 10, 220, 40, 30, 255),
      sliceWidth: width,
      sliceHeight: 10,
    );
    stitcher.addRgbaSlice(
      rgbaBytes: _solidRgba(width, 12, 30, 190, 60, 255),
      sliceWidth: width,
      sliceHeight: 12,
    );
    // 验证 maxRows 精确裁切最后一片
    stitcher.addRgbaSlice(
      rgbaBytes: _solidRgba(width, 8, 40, 80, 230, 255),
      sliceWidth: width,
      sliceHeight: 8,
      maxRows: 6,
    );

    final png = stitcher.finish();
    expect(png.take(8), <int>[137, 80, 78, 71, 13, 10, 26, 10]);

    final codec = await ui.instantiateImageCodec(png);
    final frame = await codec.getNextFrame();
    final image = frame.image;
    addTearDown(() {
      image.dispose();
      codec.dispose();
    });

    expect(image.width, width);
    expect(image.height, 28);

    final decoded = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    expect(decoded, isNotNull);
    final pixels = decoded!.buffer.asUint8List();

    List<int> pixelAt(int x, int y) {
      final offset = (y * width + x) * 4;
      return pixels.sublist(offset, offset + 4);
    }

    // 第一片（0..9）红、第二片（10..21）绿、第三片（22..27）蓝，边界行逐像素精确
    expect(pixelAt(0, 0), [220, 40, 30, 255]);
    expect(pixelAt(15, 9), [220, 40, 30, 255]);
    expect(pixelAt(0, 10), [30, 190, 60, 255]);
    expect(pixelAt(15, 21), [30, 190, 60, 255]);
    expect(pixelAt(0, 22), [40, 80, 230, 255]);
    expect(pixelAt(15, 27), [40, 80, 230, 255]);
  });
}
