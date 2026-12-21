import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../../services/database/index_models.dart';
import '../moyue_core.dart';
import 'core_ffi.dart';

final nativeEpubAvailable =
    MoyueCore.isAvailable && coreLibrary!.providesSymbol('moyue_epub_read');

final _read = coreLibrary!
    .lookupFunction<
      Int32 Function(
        Pointer<Void>,
        Uint32,
        Uint32,
        Uint32,
        Uint32,
        Uint32,
        Pointer<Uint8>,
      ),
      int Function(Pointer<Void>, int, int, int, int, int, Pointer<Uint8>)
    >('moyue_epub_read');

/// 在阅读 isolate 中按条目分配内存，不保留指向原生缓冲区的视图。
Uint8List readNativeEpub(String path, EpubEntry entry) {
  if (entry.size > 80 * 1024 * 1024 ||
      entry.size < 0 ||
      entry.offset < 0 ||
      entry.offset > 0x7fffffff ||
      entry.compressed < 0 ||
      entry.compressed > 0x7fffffff) {
    throw const FormatException('EPUB 条目超出读取范围');
  }
  return using((arena) {
    final name = Platform.isWindows
        ? path.toNativeUtf16(allocator: arena).cast<Void>()
        : path.toNativeUtf8(allocator: arena).cast<Void>();
    final output = arena<Uint8>(entry.size + 1);
    final status = _read(
      name,
      entry.offset,
      entry.method,
      entry.compressed,
      entry.size,
      entry.crc,
      output,
    );
    if (status != 0) throw FormatException('EPUB 条目读取失败 ($status)');
    return Uint8List.fromList(output.asTypedList(entry.size));
  });
}
