import 'dart:typed_data';

class RssSpool {
  bool get available => false;
  Future<void> write(String key, Uint8List bytes) =>
      throw UnsupportedError('No filesystem');
  Future<Uint8List> read(String key) => throw UnsupportedError('No filesystem');
  Future<void> copy(String key, String target) =>
      throw UnsupportedError('No filesystem');
  Future<void> close() async {}
}
