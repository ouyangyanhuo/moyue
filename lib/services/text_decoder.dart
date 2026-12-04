import 'dart:convert';
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:moyue_application/models/reading_document.dart';

const backgroundDocumentTextThreshold = 64 * 1024;

String readingContentFingerprint(String content) =>
    sha256.convert(utf8.encode(content)).toString();

({String content, String fingerprint}) _decodeReadingText(Uint8List bytes) {
  final content = decodeImportedText(bytes);
  return (content: content, fingerprint: readingContentFingerprint(content));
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

String decodeImportedText(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xef &&
      bytes[1] == 0xbb &&
      bytes[2] == 0xbf) {
    return utf8.decode(bytes.sublist(3));
  }
  if (bytes.length >= 2 &&
      ((bytes[0] == 0xff && bytes[1] == 0xfe) ||
          (bytes[0] == 0xfe && bytes[1] == 0xff))) {
    return utf16.decode(bytes);
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return gbk.decode(bytes);
  }
}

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
