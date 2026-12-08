import 'dart:typed_data';

import 'package:archive/archive.dart' as archive;

/// Web fallback chunked sink buffering raw scanlines and compressing on close.
Sink<List<int>> createZlibChunkedSink(
  void Function(List<int> chunk) onData, {
  int level = 4,
}) => _BufferedArchiveZlibSink(onData, level: level);

class _BufferedArchiveZlibSink implements Sink<List<int>> {
  _BufferedArchiveZlibSink(this._onData, {required this.level});

  final void Function(List<int> chunk) _onData;
  final int level;
  final BytesBuilder _buffer = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    if (data.isNotEmpty) _buffer.add(data);
  }

  @override
  void close() {
    final encoded = archive.ZLibEncoder().encodeBytes(
      _buffer.takeBytes(),
      level: level,
    );
    if (encoded.isNotEmpty) _onData(encoded);
  }
}
