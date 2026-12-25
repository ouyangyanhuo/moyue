import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../moyue_core.dart';
import 'core_ffi.dart';

final nativeRssAvailable =
    MoyueCore.isAvailable &&
    coreLibrary!.providesSymbol('moyue_rss_extract') &&
    coreLibrary!.providesSymbol('moyue_html_free');

final _extract = coreLibrary!
    .lookupFunction<
      Size Function(Pointer<Uint8>, Size, Uint8, Pointer<Pointer<Uint8>>),
      int Function(Pointer<Uint8>, int, int, Pointer<Pointer<Uint8>>)
    >('moyue_rss_extract');
final _free = coreLibrary!
    .lookupFunction<
      Void Function(Pointer<Uint8>),
      void Function(Pointer<Uint8>)
    >('moyue_html_free');

/// 只复制选中的正文块，原始 DOM 在原生调用结束前已释放。
Uint8List extractRss(String html, bool fragment) => using((arena) {
  final bytes = utf8.encode(html);
  final input = arena<Uint8>(bytes.length + 1);
  input.asTypedList(bytes.length).setAll(0, bytes);
  final output = arena<Pointer<Uint8>>();
  final size = _extract(input, bytes.length, fragment ? 1 : 0, output);
  if (size == 0) throw const FormatException('RSS 正文解析失败');
  try {
    return Uint8List.fromList(output.value.asTypedList(size));
  } finally {
    _free(output.value);
  }
});
