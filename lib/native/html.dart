import 'dart:convert';
import 'dart:typed_data';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as parser;

import 'html_sections.dart';
import 'src/html_stub.dart' if (dart.library.ffi) 'src/html_ffi.dart' as native;

bool get nativeHtmlAvailable => native.nativeHtmlAvailable;

/// 保留 Dart DOM，CSS 级联、脚注和排版沿用阅读器原有规则。
dom.Document parseReaderHtml(String html, {Set<dom.Element>? blocks}) {
  if (!nativeHtmlAvailable) return parser.parse(html);
  return native.parse(utf8.encode(html), blocks).document!;
}

/// 长文优先使用原生索引。复杂排版直接使用同一次解析返回的 DOM。
({dom.Document? document, HtmlSections? sections}) prepareReaderHtml(
  String html, {
  Set<dom.Element>? epubBlocks,
}) {
  if (!nativeHtmlAvailable) {
    return (document: parser.parse(html), sections: null);
  }
  return native.parse(utf8.encode(html), epubBlocks, prepare: true);
}

/// 直接传递解压后的 XHTML。复杂布局复用本次解析产生的节点流。
({dom.Document? document, HtmlSections? sections}) prepareEpubHtml(
  Uint8List bytes,
  String baseDir,
  Set<dom.Element>? blocks,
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
  return native.parse(bytes, blocks, baseDir: baseDir);
}
