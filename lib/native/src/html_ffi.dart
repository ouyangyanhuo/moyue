import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:html/dom.dart' as dom;

import '../moyue_core.dart';
import 'core_ffi.dart';

final nativeHtmlAvailable =
    MoyueCore.isAvailable &&
    coreLibrary!.providesSymbol('moyue_html_parse') &&
    coreLibrary!.providesSymbol('moyue_html_free');

final _parse = coreLibrary!
    .lookupFunction<
      Size Function(Pointer<Uint8>, Size, Pointer<Pointer<Uint8>>),
      int Function(Pointer<Uint8>, int, Pointer<Pointer<Uint8>>)
    >('moyue_html_parse');
final _free = coreLibrary!
    .lookupFunction<
      Void Function(Pointer<Uint8>),
      void Function(Pointer<Uint8>)
    >('moyue_html_free');

dom.Document parse(String html, Set<dom.Element>? blocks) => using((arena) {
  final bytes = utf8.encode(html);
  final input = arena<Uint8>(bytes.length + 1);
  input.asTypedList(bytes.length).setAll(0, bytes);
  final output = arena<Pointer<Uint8>>();
  final size = _parse(input, bytes.length, output);
  if (size == 0) throw const FormatException('HTML 解析失败');
  try {
    return _document(output.value.asTypedList(size), blocks);
  } finally {
    _free(output.value);
  }
});

/// 整份文档只跨一次 FFI 边界。节点按前序排列，斜杠回到父节点。
dom.Document _document(Uint8List bytes, Set<dom.Element>? blocks) {
  final data = ByteData.sublistView(bytes);
  var offset = 0;
  String field() {
    final length = data.getUint32(offset, Endian.host);
    offset += 4;
    final start = offset;
    offset += length;
    return utf8.decode(Uint8List.sublistView(bytes, start, offset));
  }

  final doc = dom.Document();
  dom.Node parent = doc;
  while (offset < bytes.length) {
    final kind = String.fromCharCode(bytes[offset++]);
    switch (kind) {
      case '/':
        parent = parent.parentNode!;
      case 'T':
        parent.append(dom.Text(field()));
      case 'C':
        parent.append(dom.Comment(field()));
      case 'D':
        parent.append(dom.DocumentType(field(), field(), field()));
      default:
        final tag = field();
        final element = switch (kind) {
          'S' => doc.createElementNS('http://www.w3.org/2000/svg', tag),
          'M' => doc.createElementNS('http://www.w3.org/1998/Math/MathML', tag),
          _ => dom.Element.tag(tag),
        };
        if (kind == 'B') blocks?.add(element);
        for (var name = field(); name.isNotEmpty; name = field()) {
          element.attributes[name] = field();
        }
        parent.append(element);
        parent = element;
    }
  }
  return doc;
}
