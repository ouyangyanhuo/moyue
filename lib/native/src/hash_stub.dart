import 'dart:typed_data';

const hashAvailable = false;

String hashBytes(Uint8List data) => throw UnsupportedError('当前平台不支持 FFI');

Future<String> hashFile(String path) => throw UnsupportedError('当前平台没有本地文件路径');
