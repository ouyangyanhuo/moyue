import 'dart:typed_data';

import 'package:html/dom.dart' as dom;

import '../../services/database/index_models.dart';
import '../html_sections.dart';

const nativeEpubAvailable = false;
Uint8List readNativeEpub(String path, EpubEntry entry) =>
    throw UnsupportedError('EPUB FFI');

const nativeEpubChapterAvailable = false;
({dom.Document? document, HtmlSections? sections}) readNativeEpubChapter(
  String path,
  EpubEntry entry,
  String baseDir,
) => throw UnsupportedError('EPUB FFI');

const nativeEpubScanAvailable = false;
List<({int chars, String? heading})> scanNativeEpub(
  Uint8List bytes,
  List<({EpubEntry entry, bool needTitle})> batch, {
  int threads = 0,
}) => throw UnsupportedError('EPUB FFI');
