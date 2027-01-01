import 'dart:convert';
import 'dart:typed_data';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as parser;

import 'html_sections.dart';
import 'src/html_stub.dart' if (dart.library.ffi) 'src/html_ffi.dart' as native;

bool get nativeHtmlAvailable => native.nativeHtmlAvailable;

/// 仅传回内嵌样式、链接和去重后的行内样式。旧版原生库沿用 DOM 处理。
List<String>? readerHtmlStyles(String html) {
  if (!native.nativeStylesAvailable) return null;
  return native.styleSources(utf8.encode(html));
}

/// 目录和复杂 CSS 级联需要完整 DOM。
dom.Document parseReaderHtml(String html) {
  if (!nativeHtmlAvailable) return parser.parse(html);
  return native.parse(utf8.encode(html)).document!;
}

/// 长文优先使用原生索引。复杂排版直接使用同一次解析返回的 DOM。
({dom.Document? document, HtmlSections? sections}) prepareReaderHtml(
  String html, {
  Uint8List? rules,
}) {
  if (!nativeHtmlAvailable) {
    return (document: parser.parse(html), sections: null);
  }
  return native.parse(utf8.encode(html), prepare: true, rules: rules);
}

/// 直接传递解压后的 XHTML，原生端同时处理分块与整章排版。
({dom.Document? document, HtmlSections? sections}) prepareEpubHtml(
  Uint8List bytes,
  String baseDir,
) {
  if (!nativeHtmlAvailable) {
    return (
      document: parser.parse(utf8.decode(bytes, allowMalformed: true)),
      sections: null,
    );
  }
  // 与 utf8.decode 一致，跳过文件开头的 UTF-8 BOM，不复制正文。
  if (bytes.length >= 3 &&
      bytes[0] == 0xef &&
      bytes[1] == 0xbb &&
      bytes[2] == 0xbf) {
    bytes = Uint8List.sublistView(bytes, 3);
  }
  return native.parse(bytes, baseDir: baseDir);
}
