import 'dart:typed_data';

import 'package:html/dom.dart' as dom;

import '../html_sections.dart';

const nativeHtmlAvailable = false;
({dom.Document? document, HtmlSections? sections}) parse(
  Uint8List bytes,
  Set<dom.Element>? blocks, {
  bool prepare = false,
  String? baseDir,
}) => throw UnsupportedError('HTML FFI');
