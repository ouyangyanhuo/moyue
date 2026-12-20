import 'dart:ffi';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:ffi/ffi.dart';

import '../core/files/document_failure.dart';
import 'moyue_core.dart';
import 'src/core_ffi.dart';

final class _Digest extends Struct {
  @Uint64()
  external int size;
  @Uint32()
  external int crc32;
  @Array(32)
  external Array<Uint8> sha256;
}

final nativeArchiveAvailable =
    MoyueCore.isAvailable &&
    [
      'moyue_entry_open',
      'moyue_entry_write',
      'moyue_entry_close',
    ].every(coreLibrary!.providesSymbol);

final _open = coreLibrary!
    .lookupFunction<
      Pointer<Void> Function(Pointer<Void>, Uint32, Uint64),
      Pointer<Void> Function(Pointer<Void>, int, int)
    >('moyue_entry_open');
final _write = coreLibrary!
    .lookupFunction<
      Int32 Function(Pointer<Void>, Pointer<Uint8>, Uint32),
      int Function(Pointer<Void>, Pointer<Uint8>, int)
    >('moyue_entry_write');
final _close = coreLibrary!
    .lookupFunction<
      Int32 Function(Pointer<Void>, Pointer<_Digest>),
      int Function(Pointer<Void>, Pointer<_Digest>)
    >('moyue_entry_close');

typedef EntryDigest = ({int size, int crc, String hash});

/// Null means no native implementation. Errors after opening must propagate.
Future<EntryDigest?> extractNativeEntry(
  ZipFileHeader header,
  String path, {
  Future<void> Function()? onChunk,
}) async {
  if (!nativeArchiveAvailable) return null;
  final file = header.file!;
  final method = switch (file.compressionMethod) {
    CompressionType.none => 0,
    CompressionType.deflate => 8,
    _ => null,
  };
  if (method == null) return null;

  final input = file.getStream(decompress: false);
  return using((arena) async {
    final name = Platform.isWindows
        ? path.toNativeUtf16(allocator: arena).cast<Void>()
        : path.toNativeUtf8(allocator: arena).cast<Void>();
    final result = arena<_Digest>();
    final buffer = arena<Uint8>(64 * 1024);
    final bytes = buffer.asTypedList(64 * 1024);
    final entry = _open(name, method, header.uncompressedSize);
    if (entry == nullptr) throw const FileSystemException('无法创建解压文件');
    var complete = false;
    try {
      while (!input.isEOS) {
        final n = input.readInto(bytes, 0, bytes.length);
        if (n <= 0) throw const FormatException('压缩数据意外结束');
        _check(_write(entry, buffer, n));
        // 在两次 FFI 调用之间响应取消，沿用 finally 释放解压上下文。
        if (onChunk != null) await onChunk();
      }
      complete = true;
    } finally {
      final status = _close(entry, complete ? result : nullptr);
      if (complete) _check(status);
    }
    final digest = result.ref;
    return (
      size: digest.size,
      crc: digest.crc32,
      hash: [
        for (var i = 0; i < 32; i++)
          digest.sha256[i].toRadixString(16).padLeft(2, '0'),
      ].join(),
    );
  }, malloc);
}

void _check(int status) {
  if (status == 0) return;
  if (status == 2) {
    throw const DocumentFailure(
      DocumentFailureReason.packageTooLarge,
      '文档包超过安全大小限制',
    );
  }
  if (status == 3) throw const FileSystemException('写入解压文件失败');
  throw const FormatException('压缩包文件校验失败');
}
