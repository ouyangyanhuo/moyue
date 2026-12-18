import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../core/files/document_failure.dart';
import 'moyue_core.dart';
import 'src/core_ffi.dart';

final nativeWriterAvailable =
    MoyueCore.isAvailable &&
    const [
      'open',
      'add_file',
      'add_bytes',
      'run',
      'close',
    ].every((name) => coreLibrary!.providesSymbol('moyue_writer_$name'));

typedef _Ptr = Pointer<Void>;
typedef _Add = Int32 Function(_Ptr, Pointer<Utf8>, _Ptr, Uint32, Uint32);
typedef _AddDart = int Function(_Ptr, Pointer<Utf8>, _Ptr, int, int);
final _open = coreLibrary!
    .lookupFunction<_Ptr Function(_Ptr, Uint32), _Ptr Function(_Ptr, int)>(
      'moyue_writer_open',
    );
final _addFile = coreLibrary!.lookupFunction<_Add, _AddDart>(
  'moyue_writer_add_file',
);
final _addBytes = coreLibrary!.lookupFunction<_Add, _AddDart>(
  'moyue_writer_add_bytes',
);
final _run = coreLibrary!
    .lookupFunction<Int32 Function(_Ptr, Uint32), int Function(_Ptr, int)>(
      'moyue_writer_run',
    );
final _close = coreLibrary!
    .lookupFunction<Void Function(_Ptr), void Function(_Ptr)>(
      'moyue_writer_close',
    );

typedef ExportEntry = ({
  String name,
  String? path,
  Uint8List? bytes,
  int size,
  bool store,
});

void writeNativeArchive(
  String target,
  Iterable<ExportEntry> entries,
  int limit,
  int threads,
) {
  using((arena) {
    _Ptr pathOf(String path) => Platform.isWindows
        ? path.toNativeUtf16(allocator: arena).cast<Void>()
        : path.toNativeUtf8(allocator: arena).cast<Void>();

    final writer = _open(pathOf(target), limit);
    if (writer == nullptr) throw const FileSystemException('无法创建 ZIP 写入器');
    // C++ 借用路径和数据指针，所有工作线程退出后再统一释放。
    try {
      for (final entry in entries) {
        final name = entry.name.toNativeUtf8(allocator: arena);
        final method = entry.store ? 0 : 8;
        if (entry.path != null) {
          _check(
            _addFile(writer, name, pathOf(entry.path!), entry.size, method),
          );
        } else {
          final bytes = entry.bytes!;
          final data = arena<Uint8>(bytes.isEmpty ? 1 : bytes.length);
          data.asTypedList(bytes.length).setAll(0, bytes);
          _check(_addBytes(writer, name, data.cast(), bytes.length, method));
        }
      }
      _check(_run(writer, threads));
    } finally {
      _close(writer);
    }
  }, malloc);
}

void _check(int status) {
  if (status == 0) return;
  if (status == 2) {
    throw const DocumentFailure(
      DocumentFailureReason.exportTooLarge,
      '文档包超过安全大小限制',
    );
  }
  if (status == 3) throw const FileSystemException('读写 ZIP 文件失败');
  throw const FormatException('ZIP 条目压缩或校验失败');
}
