import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as parser;

import 'html_sections.dart';
import 'src/html_stub.dart' if (dart.library.ffi) 'src/html_ffi.dart' as native;

bool get nativeHtmlAvailable => native.nativeHtmlAvailable;

/// 保留 Dart DOM，CSS 级联、脚注和排版沿用阅读器原有规则。
dom.Document parseReaderHtml(String html, {Set<dom.Element>? blocks}) {
  if (!nativeHtmlAvailable) return parser.parse(html);
  return native.parse(html, blocks).document!;
}

/// 长文优先使用原生索引。复杂排版直接使用同一次解析返回的 DOM。
({dom.Document? document, HtmlSections? sections}) prepareReaderHtml(
  String html, {
  Set<dom.Element>? epubBlocks,
}) {
  if (!nativeHtmlAvailable) {
    return (document: parser.parse(html), sections: null);
  }
  return native.parse(html, epubBlocks, prepare: true);
}
