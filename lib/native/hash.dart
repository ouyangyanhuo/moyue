import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;

import 'src/hash_stub.dart' if (dart.library.ffi) 'src/hash_ffi.dart' as native;

/// 文件内容统一使用小写十六进制 SHA-256，与既有 CAS 路径一致。
abstract final class MoyueHash {
  static bool get isNative => native.hashAvailable;

  /// 已处于后台 isolate 的解码、保存任务直接调用，避免再次调度。
  static String bytesSync(Uint8List data) {
    if (isNative) return native.hashBytes(data);
    return sha256.convert(data).toString();
  }

  /// 小文件就地计算，大文件沿用原有的后台计算阈值。
  static Future<String> bytes(Uint8List data) async {
    if (data.length < 256 * 1024) return bytesSync(data);
    return compute(bytesSync, data, debugLabel: 'moyue-file-hash');
  }

  /// 只传本地路径，文件内容不经过主 isolate。
  static Future<String> file(String path) =>
      compute(native.hashFile, path, debugLabel: 'moyue-disk-hash');
}
