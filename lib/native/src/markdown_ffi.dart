import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../moyue_core.dart';
import 'core_ffi.dart';

final nativeMarkdownAvailable =
    MoyueCore.isAvailable &&
    coreLibrary!.providesSymbol('moyue_markdown_index');

final _scan = coreLibrary!
    .lookupFunction<
      Size Function(
        Pointer<Utf16>,
        Uint32,
        Uint32,
        Int32,
        Pointer<Pointer<Uint32>>,
      ),
      int Function(Pointer<Utf16>, int, int, int, Pointer<Pointer<Uint32>>)
    >('moyue_markdown_index');
final _free = coreLibrary!
    .lookupFunction<
      Void Function(Pointer<Uint32>),
      void Function(Pointer<Uint32>)
    >('moyue_markdown_free');

/// 原文只传一次，索引复制到 Dart 后即可释放两个原生缓冲区。
Uint32List scanMarkdown(String source, int target, bool chunksOnly) {
  return using((arena) {
    final text = source.toNativeUtf16(allocator: arena);
    final output = arena<Pointer<Uint32>>();
    final size = _scan(text, source.length, target, chunksOnly ? 1 : 0, output);
    try {
      return Uint32List.fromList(output.value.asTypedList(size));
    } finally {
      _free(output.value);
    }
  });
}
