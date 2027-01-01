import 'dart:typed_data';

import 'package:html/dom.dart' as dom;

import '../html_sections.dart';

const nativeHtmlAvailable = false;
const nativeStylesAvailable = false;

List<String> styleSources(Uint8List bytes) =>
    throw UnsupportedError('HTML FFI');

({dom.Document? document, HtmlSections? sections}) parse(
  Uint8List bytes, {
  bool prepare = false,
  Uint8List? rules,
  String? baseDir,
}) => throw UnsupportedError('HTML FFI');
