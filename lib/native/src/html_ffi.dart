import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:html/dom.dart' as dom;

import '../html_sections.dart';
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
final _canPrepare = coreLibrary!.providesSymbol('moyue_html_prepare');
final _prepare = coreLibrary!
    .lookupFunction<
      Size Function(Pointer<Uint8>, Size, Uint8, Pointer<Pointer<Uint8>>),
      int Function(Pointer<Uint8>, int, int, Pointer<Pointer<Uint8>>)
    >('moyue_html_prepare');
final nativeStylesAvailable =
    nativeHtmlAvailable &&
    coreLibrary!.providesSymbol('moyue_html_styles') &&
    coreLibrary!.providesSymbol('moyue_html_prepare_styled');
final _styles = coreLibrary!
    .lookupFunction<
      Size Function(Pointer<Uint8>, Size, Pointer<Pointer<Uint8>>),
      int Function(Pointer<Uint8>, int, Pointer<Pointer<Uint8>>)
    >('moyue_html_styles');
final _prepareStyled = coreLibrary!
    .lookupFunction<
      Size Function(
        Pointer<Uint8>,
        Size,
        Pointer<Uint8>,
        Size,
        Pointer<Pointer<Uint8>>,
      ),
      int Function(
        Pointer<Uint8>,
        int,
        Pointer<Uint8>,
        int,
        Pointer<Pointer<Uint8>>,
      )
    >('moyue_html_prepare_styled');
final _canPrepareEpub = coreLibrary!.providesSymbol('moyue_epub_prepare');
final _prepareEpub = coreLibrary!
    .lookupFunction<
      Size Function(
        Pointer<Uint8>,
        Size,
        Pointer<Utf8>,
        Pointer<Pointer<Uint8>>,
      ),
      int Function(Pointer<Uint8>, int, Pointer<Utf8>, Pointer<Pointer<Uint8>>)
    >('moyue_epub_prepare');
final freeHtml = coreLibrary!
    .lookupFunction<
      Void Function(Pointer<Uint8>),
      void Function(Pointer<Uint8>)
    >('moyue_html_free');

/// 每个字段首字母表示来源，正文内容不经过这里。
List<String> styleSources(Uint8List bytes) => using((arena) {
  final input = arena<Uint8>(bytes.length + 1);
  input.asTypedList(bytes.length).setAll(0, bytes);
  final output = arena<Pointer<Uint8>>();
  final size = _styles(input, bytes.length, output);
  if (size == 0) return const <String>[];
  try {
    return utf8.decode(output.value.asTypedList(size - 1)).split('\x00');
  } finally {
    freeHtml(output.value);
  }
});

({dom.Document? document, HtmlSections? sections}) parse(
  Uint8List bytes, {
  bool prepare = false,
  Uint8List? rules,
  String? baseDir,
}) => using((arena) {
  final input = arena<Uint8>(bytes.length + 1);
  input.asTypedList(bytes.length).setAll(0, bytes);
  final output = arena<Pointer<Uint8>>();
  final int size;
  if (baseDir != null && _canPrepareEpub) {
    final directory = baseDir.toNativeUtf8(allocator: arena);
    size = _prepareEpub(input, bytes.length, directory, output);
  } else if (rules != null && nativeStylesAvailable) {
    final css = arena<Uint8>(rules.length + 1);
    css.asTypedList(rules.length).setAll(0, rules);
    size = _prepareStyled(input, bytes.length, css, rules.length, output);
  } else if (prepare && _canPrepare) {
    size = _prepare(input, bytes.length, 0, output);
  } else {
    size = _parse(input, bytes.length, output);
  }
  return takeHtmlResult(output.value, size);
});

/// 两种输入共用同一种章节结果，解码后释放原生缓冲区。
({dom.Document? document, HtmlSections? sections}) takeHtmlResult(
  Pointer<Uint8> output,
  int size,
) {
  if (size == 0) throw const FormatException('HTML 解析失败');
  try {
    final result = output.asTypedList(size);
    // 只复制一次连续数据，释放原生内存后仍可按下标读取。
    if (result.first == 'R'.codeUnitAt(0) ||
        result.first == 'H'.codeUnitAt(0) ||
        result.first == 'P'.codeUnitAt(0)) {
      return (
        document: null,
        sections: HtmlSections(Uint8List.fromList(result)),
      );
    }
    return (document: _document(result), sections: null);
  } finally {
    freeHtml(output);
  }
}

/// 整份文档只跨一次 FFI 边界。节点按前序排列，斜杠回到父节点。
dom.Document _document(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  var offset = 0;
  String field() {
    final length = data.getUint32(offset, Endian.host);
    offset += 4;
    final start = offset;
    offset += length;
    return utf8.decode(
      Uint8List.sublistView(bytes, start, offset),
      allowMalformed: true,
    );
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
        for (var name = field(); name.isNotEmpty; name = field()) {
          element.attributes[name] = field();
        }
        parent.append(element);
        parent = element;
    }
  }
  return doc;
}
