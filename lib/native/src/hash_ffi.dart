import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';

import '../moyue_core.dart';
import 'core_ffi.dart';

final hashAvailable =
    MoyueCore.isAvailable &&
    coreLibrary!.providesSymbol('moyue_sha256_bytes') &&
    coreLibrary!.providesSymbol('moyue_sha256_file');

final _bytes = coreLibrary!
    .lookupFunction<
      Void Function(Pointer<Uint8>, Size, Pointer<Uint8>),
      void Function(Pointer<Uint8>, int, Pointer<Uint8>)
    >('moyue_sha256_bytes');

final _file = coreLibrary!
    .lookupFunction<
      Int32 Function(Pointer<Void>, Pointer<Uint8>),
      int Function(Pointer<Void>, Pointer<Uint8>)
    >('moyue_sha256_file');

/// 仅复制当前字节视图，避免把切片前后的数据算入摘要。
String hashBytes(Uint8List data) => using((arena) {
  final input = arena<Uint8>(data.isEmpty ? 1 : data.length);
  input.asTypedList(data.length).setAll(0, data);
  final digest = arena<Uint8>(32);
  _bytes(input, data.length, digest);
  return Digest(digest.asTypedList(32)).toString();
}, malloc);

/// 未接入核心库的平台保留流式读取。原生读盘失败直接上报。
Future<String> hashFile(String path) async {
  if (!hashAvailable) {
    return (await sha256.bind(File(path).openRead()).single).toString();
  }
  return using((arena) {
    final name = Platform.isWindows
        ? path.toNativeUtf16(allocator: arena).cast<Void>()
        : path.toNativeUtf8(allocator: arena).cast<Void>();
    final digest = arena<Uint8>(32);
    if (_file(name, digest) != 0) {
      throw FileSystemException('读取文件计算 SHA-256 失败', path);
    }
    return Digest(digest.asTypedList(32)).toString();
  }, malloc);
}
