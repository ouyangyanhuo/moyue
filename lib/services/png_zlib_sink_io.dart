import 'dart:io';

/// Creates a chunked native C zlib compression sink feeding [output].
Sink<List<int>> createZlibChunkedSink(
  void Function(List<int> chunk) onData, {
  int level = 4,
}) {
  final receiver = _CallbackByteSink(onData);
  return ZLibEncoder(level: level).startChunkedConversion(receiver);
}

class _CallbackByteSink implements Sink<List<int>> {
  _CallbackByteSink(this._onData);

  final void Function(List<int> chunk) _onData;

  @override
  void add(List<int> data) {
    if (data.isNotEmpty) _onData(data);
  }

  @override
  void close() {}
}
