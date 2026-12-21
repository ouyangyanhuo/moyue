import 'package:html/dom.dart' as dom;

import '../html_sections.dart';

const nativeHtmlAvailable = false;
({dom.Document? document, HtmlSections? sections}) parse(
  String html,
  Set<dom.Element>? blocks, {
  bool prepare = false,
}) => throw UnsupportedError('HTML FFI');
