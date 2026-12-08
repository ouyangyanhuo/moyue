import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:moyue_application/services/png_zlib_sink_stub.dart'
    if (dart.library.io) 'package:moyue_application/services/png_zlib_sink_io.dart';

/// 流式纵向 PNG 拼接器。
///
/// 逐片接收来自 `OffsetLayer.toImage` 的 RGBA 原始像素并直接送入流式 zlib 编码器，
/// 峰值内存仅占用单片画布与压缩后 PNG 字节，不会为整篇长文分配整张解码位图，
/// 从而突破 GPU 单纹理高度限制并在超长文档导出时保持高分辨率锐利文字。
class PngVerticalStitcher {
  PngVerticalStitcher({required this.width, int compressionLevel = 4})
    : assert(width > 0) {
    // PNG 8-byte signature
    _output.add(_pngSignature);
    // Placeholder IHDR chunk (height patched in finish() once all slices land).
    _ihdrChunkOffset = _output.length;
    _output.add(_buildIhdrChunk(width: width, height: 0));
    _zlibSink = createZlibChunkedSink(_writeIdatChunk, level: compressionLevel);
  }

  static const List<int> _pngSignature = <int>[
    137,
    80,
    78,
    71,
    13,
    10,
    26,
    10,
  ];
  static const List<int> _ihdrType = <int>[0x49, 0x48, 0x44, 0x52]; // IHDR
  static const List<int> _idatType = <int>[0x49, 0x44, 0x41, 0x54]; // IDAT
  static const List<int> _iendChunk = <int>[
    0x00,
    0x00,
    0x00,
    0x00,
    0x49,
    0x45,
    0x4E,
    0x44,
    0xAE,
    0x42,
    0x60,
    0x82,
  ];

  final int width;
  final BytesBuilder _output = BytesBuilder(copy: false);
  late final int _ihdrChunkOffset;
  late final Sink<List<int>> _zlibSink;

  int _totalHeight = 0;
  bool _finished = false;

  int get totalHeight => _totalHeight;

  /// 追加一片 RGBA 像素（行主序，每像素 4 字节 `[R, G, B, A]`）。
  ///
  /// 若 [maxRows] 非空，最多写入前 [maxRows] 行；若分片宽度与目标 [width]
  /// 因浮点取整有 1px 差异，会自动裁切或填充透明像素以保证步长严格对齐。
  void addRgbaSlice({
    required Uint8List rgbaBytes,
    required int sliceWidth,
    required int sliceHeight,
    int? maxRows,
  }) {
    if (_finished) {
      throw StateError('PngVerticalStitcher has already finished.');
    }
    if (sliceWidth <= 0 || sliceHeight <= 0) return;
    final rowsToWrite = maxRows == null
        ? sliceHeight
        : (maxRows < sliceHeight ? maxRows : sliceHeight);
    if (rowsToWrite <= 0) return;

    final srcStride = sliceWidth * 4;
    if (rgbaBytes.length < srcStride * rowsToWrite) {
      throw ArgumentError(
        'RGBA buffer too short: expected ${srcStride * rowsToWrite}, '
        'got ${rgbaBytes.length}.',
      );
    }

    final dstStride = width * 4;
    final copyBytes = srcStride < dstStride ? srcStride : dstStride;
    final scanlineLength = 1 + dstStride;
    final scanlines = Uint8List(rowsToWrite * scanlineLength);

    for (var row = 0; row < rowsToWrite; row++) {
      final dstOffset = row * scanlineLength;
      // Filter byte = 0 (None): fast memcpy per row and compresses cleanly
      // on solid paper backgrounds.
      scanlines[dstOffset] = 0;
      final srcOffset = row * srcStride;
      scanlines.setRange(
        dstOffset + 1,
        dstOffset + 1 + copyBytes,
        rgbaBytes,
        srcOffset,
      );
    }

    _zlibSink.add(scanlines);
    _totalHeight += rowsToWrite;
  }

  /// 结束压缩并回填精确总高度与 IHDR CRC，返回完整标准 PNG 字节。
  Uint8List finish() {
    if (_finished) {
      throw StateError('PngVerticalStitcher has already finished.');
    }
    _finished = true;
    _zlibSink.close();
    if (_totalHeight <= 0) {
      throw StateError('Cannot finalize a PNG with zero height.');
    }
    _output.add(_iendChunk);
    final png = _output.takeBytes();

    // Patch final height into IHDR chunk and refresh its CRC-32.
    final patchedIhdr = _buildIhdrChunk(width: width, height: _totalHeight);
    png.setRange(
      _ihdrChunkOffset,
      _ihdrChunkOffset + patchedIhdr.length,
      patchedIhdr,
    );
    return png;
  }

  void _writeIdatChunk(List<int> compressedChunk) {
    if (compressedChunk.isEmpty) return;
    _output.add(_buildChunk(_idatType, compressedChunk));
  }

  static Uint8List _buildIhdrChunk({required int width, required int height}) {
    final data = Uint8List(13);
    final view = ByteData.sublistView(data);
    view.setUint32(0, width, Endian.big);
    view.setUint32(4, height, Endian.big);
    data[8] = 8; // bit depth
    data[9] = 6; // color type: Truecolor with alpha (RGBA)
    data[10] = 0; // compression method: deflate
    data[11] = 0; // filter method: adaptive
    data[12] = 0; // interlace: none
    return _buildChunk(_ihdrType, data);
  }

  static Uint8List _buildChunk(List<int> type, List<int> data) {
    final length = data.length;
    final chunk = Uint8List(12 + length);
    final view = ByteData.sublistView(chunk);
    view.setUint32(0, length, Endian.big);
    chunk.setRange(4, 8, type);
    chunk.setRange(8, 8 + length, data);
    final crc = getCrc32(Uint8List.sublistView(chunk, 4, 8 + length));
    view.setUint32(8 + length, crc, Endian.big);
    return chunk;
  }
}
