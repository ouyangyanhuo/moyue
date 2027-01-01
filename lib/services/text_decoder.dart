import 'dart:convert';
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/native/hash.dart';

const backgroundDocumentTextThreshold = 64 * 1024;

String readingContentFingerprint(String content) =>
    MoyueHash.bytesSync(utf8.encode(content));

/// 仅在没有现成的指纹时补算，例如由编辑器直接构造的预览。
String documentFingerprint(ReadingDocument document) =>
    document.contentFingerprint ?? readingContentFingerprint(document.content);

({String content, String fingerprint}) _decodeReadingText(Uint8List bytes) {
  final decoded = decodeImportedBody(bytes);
  final data = decoded.utf8Bytes ?? utf8.encode(decoded.content);
  return (content: decoded.content, fingerprint: MoyueHash.bytesSync(data));
}

Future<ReadingDocument> decodeReadingDocument(
  ReadingDocument indexEntry,
  Uint8List bytes,
) async {
  final result = bytes.length < backgroundDocumentTextThreshold
      ? _decodeReadingText(bytes)
      : await compute(
          _decodeReadingText,
          bytes,
          debugLabel: 'Read document text',
        );
  return indexEntry.copyWith(
    content: result.content,
    contentFingerprint: result.fingerprint,
  );
}

String decodeImportedText(Uint8List bytes) => decodeImportedBody(bytes).content;

/// 解码和指纹共用同一份字节。非 UTF-8 文本仍以解码后的正文为准。
({String content, Uint8List? utf8Bytes}) decodeImportedBody(Uint8List bytes) {
  if (hasUtf8Bom(bytes)) {
    final data = Uint8List.sublistView(bytes, 3);
    // utf8.decode 会再跳过一个前导 BOM，与原来解码行为保持一致。
    final body = hasUtf8Bom(data) ? Uint8List.sublistView(data, 3) : data;
    return (content: utf8.decode(data), utf8Bytes: body);
  }
  if (bytes.length >= 2 &&
      ((bytes[0] == 0xff && bytes[1] == 0xfe) ||
          (bytes[0] == 0xfe && bytes[1] == 0xff))) {
    return (content: utf16.decode(bytes), utf8Bytes: null);
  }
  try {
    return (content: utf8.decode(bytes), utf8Bytes: bytes);
  } on FormatException {
    return (content: gbk.decode(bytes), utf8Bytes: null);
  }
}

bool hasUtf8Bom(Uint8List bytes) =>
    bytes.length >= 3 &&
    bytes[0] == 0xef &&
    bytes[1] == 0xbb &&
    bytes[2] == 0xbf;

String decodeArchiveFileName(String value) {
  final units = value.codeUnits;
  if (!units.any((unit) => unit > 0x7f) || units.any((unit) => unit > 0xff)) {
    return value;
  }
  try {
    return gbk.decode(units);
  } on Object {
    return value;
  }
}
