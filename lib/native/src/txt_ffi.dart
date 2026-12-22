import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../../services/database/index_models.dart';
import '../moyue_core.dart';
import 'core_ffi.dart';

final nativeTxtAvailable =
    MoyueCore.isAvailable && coreLibrary!.providesSymbol('moyue_txt_index');

final _index = coreLibrary!
    .lookupFunction<
      Size Function(
        Pointer<Void>,
        Pointer<Uint8>,
        Size,
        Pointer<Uint32>,
        Pointer<Pointer<Uint8>>,
      ),
      int Function(
        Pointer<Void>,
        Pointer<Uint8>,
        int,
        Pointer<Uint32>,
        Pointer<Pointer<Uint8>>,
      )
    >('moyue_txt_index');

final _read = coreLibrary!
    .lookupFunction<
      Int32 Function(Pointer<Void>, Uint64, Size, Pointer<Uint8>),
      int Function(Pointer<Void>, int, int, Pointer<Uint8>)
    >('moyue_txt_read');

final _free = coreLibrary!
    .lookupFunction<
      Void Function(Pointer<Uint8>),
      void Function(Pointer<Uint8>)
    >('moyue_txt_free');

/// 导入时使用现有字节，旧书直接扫描本地文件。仅把索引复制回 Dart。
TxtBlockIndex indexNativeTxt({
  String? path,
  Uint8List? bytes,
  int encoding = 0,
}) {
  return using((arena) {
    final name = path == null ? nullptr : nativeFilePath(path, arena);
    final size = bytes?.length ?? 0;
    Pointer<Uint8> data = nullptr;
    if (size > 0) {
      data = arena<Uint8>(size);
      data.asTypedList(size).setAll(0, bytes!);
    }
    final codec = arena<Uint32>()..value = encoding;
    final output = arena<Pointer<Uint8>>();
    final count = _index(name, data, size, codec, output);
    if (count == 0) throw StateError('无法建立 TXT 索引');
    try {
      final view = output.value.asTypedList(count * TxtBlockIndex.stride);
      return TxtBlockIndex(codec.value, Uint8List.fromList(view));
    } finally {
      _free(output.value);
    }
  });
}

/// 将相邻块合并为一次文件读取。
Uint8List readNativeTxt(String path, int offset, int size) {
  if (size == 0) return Uint8List(0);
  return using((arena) {
    final output = arena<Uint8>(size);
    if (_read(nativeFilePath(path, arena), offset, size, output) != 0) {
      throw StateError('无法读取 TXT 正文');
    }
    return Uint8List.fromList(output.asTypedList(size));
  });
}
