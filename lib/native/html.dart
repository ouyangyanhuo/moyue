import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as parser;

import 'src/html_stub.dart' if (dart.library.ffi) 'src/html_ffi.dart' as native;

bool get nativeHtmlAvailable => native.nativeHtmlAvailable;

/// 保留 Dart DOM，CSS 级联、脚注和排版沿用阅读器原有规则。
dom.Document parseReaderHtml(String html, {Set<dom.Element>? blocks}) {
  if (!nativeHtmlAvailable) return parser.parse(html);
  return native.parse(html, blocks);
}
