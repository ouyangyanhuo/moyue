import 'dart:convert';
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:moyue_application/native/txt.dart';
import 'package:moyue_application/services/database/index_models.dart';
import 'package:moyue_application/services/text_decoder.dart' show hasUtf8Bom;

/// Supported encoding identifiers for TXT books.
abstract final class TxtEncodingOption {
  static const auto = 'auto';
  static const utf8Name = 'utf-8';
  static const gbkName = 'gbk';
  static const utf16Name = 'utf-16';
  static const shiftJisName = 'shift_jis';
  static const latin1Name = 'latin1';

  static const all = <String>[
    auto,
    utf8Name,
    gbkName,
    utf16Name,
    shiftJisName,
    latin1Name,
  ];

  static String labelOf(String encoding, {required bool chinese}) =>
      switch (encoding.toLowerCase()) {
        auto => chinese ? '自动' : 'Auto',
        utf8Name => 'UTF-8',
        gbkName => 'GBK',
        utf16Name => 'UTF-16',
        shiftJisName => 'Shift-JIS',
        latin1Name => 'Latin-1',
        _ => encoding.toUpperCase(),
      };
}

/// 原生索引用独立编号保留 UTF-16 字节序，书籍设置仍只展示 UTF-16。
const _utf16BE = 6;

/// 新书只提取编码、字数和偏移表，不生成章节正文。
({String encoding, int totalChars, TxtBlockIndex? index}) prepareTxtIndex(
  Uint8List bytes,
) {
  if (!nativeTxtAvailable) {
    final decoded = decodeTxtBytes(bytes);
    return (
      encoding: decoded.detectedEncoding,
      totalChars: normalizeTxtNewlines(decoded.text).length,
      index: null,
    );
  }
  final index = indexNativeTxt(bytes: bytes);
  return (
    encoding: index.encoding == _utf16BE
        ? TxtEncodingOption.utf16Name
        : TxtEncodingOption.all[index.encoding],
    totalChars: index.totalChars,
    index: index,
  );
}

/// 文件头的 BOM 已由索引跳过，块首出现的 U+FEFF 属于正文。
String decodeTxtBlock(Uint8List bytes, int encoding) {
  const decoder = Utf16Decoder();
  final String text;
  if (encoding == _utf16BE) {
    text = decoder.decodeUtf16Be(bytes, 0, null, false);
  } else if (TxtEncodingOption.all[encoding] == TxtEncodingOption.utf16Name) {
    text = decoder.decodeUtf16Le(bytes, 0, null, false);
  } else if (TxtEncodingOption.all[encoding] == TxtEncodingOption.utf8Name) {
    text = utf8.decode(bytes, allowMalformed: true);
    if (hasUtf8Bom(bytes)) {
      return '\ufeff${normalizeTxtNewlines(text)}';
    }
  } else {
    text = _decodeWithExplicitEncoding(bytes, TxtEncodingOption.all[encoding]);
  }
  return normalizeTxtNewlines(text);
}

/// Decodes raw TXT bytes using [preferredEncoding] (`'auto'` detects BOM,
/// strict UTF-8, UTF-16, and GBK fallback).
({String text, String detectedEncoding}) decodeTxtBytes(
  Uint8List bytes, {
  String preferredEncoding = TxtEncodingOption.auto,
}) {
  final normalized = preferredEncoding.trim().toLowerCase();
  if (normalized != TxtEncodingOption.auto && normalized.isNotEmpty) {
    return (
      text: _decodeWithExplicitEncoding(bytes, normalized),
      detectedEncoding: normalized,
    );
  }
  if (hasUtf8Bom(bytes)) {
    return (
      text: utf8.decode(Uint8List.sublistView(bytes, 3), allowMalformed: true),
      detectedEncoding: TxtEncodingOption.utf8Name,
    );
  }
  if (bytes.length >= 2 &&
      ((bytes[0] == 0xff && bytes[1] == 0xfe) ||
          (bytes[0] == 0xfe && bytes[1] == 0xff))) {
    return (
      text: utf16.decode(bytes),
      detectedEncoding: TxtEncodingOption.utf16Name,
    );
  }
  try {
    return (
      text: utf8.decode(bytes),
      detectedEncoding: TxtEncodingOption.utf8Name,
    );
  } on FormatException {
    return (
      text: gbk.decode(bytes),
      detectedEncoding: TxtEncodingOption.gbkName,
    );
  }
}

String _decodeWithExplicitEncoding(Uint8List bytes, String encoding) {
  switch (encoding) {
    case TxtEncodingOption.utf8Name:
      final data = hasUtf8Bom(bytes) ? Uint8List.sublistView(bytes, 3) : bytes;
      return utf8.decode(data, allowMalformed: true);
    case TxtEncodingOption.gbkName:
      return gbk.decode(bytes, allowMalformed: true);
    case TxtEncodingOption.utf16Name:
      try {
        return utf16.decode(bytes);
      } on Object {
        return utf8.decode(bytes, allowMalformed: true);
      }
    case TxtEncodingOption.shiftJisName:
      try {
        return const ShiftJISCodec(allowMalformed: true).decode(bytes);
      } on Object {
        return utf8.decode(bytes, allowMalformed: true);
      }
    case TxtEncodingOption.latin1Name:
      return latin1.decode(bytes, allowInvalid: true);
    default:
      final codec = Charset.getByName(encoding);
      if (codec != null) {
        try {
          return codec.decode(bytes);
        } on Object {
          return utf8.decode(bytes, allowMalformed: true);
        }
      }
      return utf8.decode(bytes, allowMalformed: true);
  }
}

class TxtEncodingException extends FormatException {
  const TxtEncodingException()
    : super('TXT cannot round-trip in this encoding');
}

/// Never replace unsupported characters or silently write a different codec.
Uint8List encodeTxtBytes(
  String text, {
  String encoding = TxtEncodingOption.utf8Name,
}) {
  final normalized = encoding.trim().toLowerCase();
  if (normalized == TxtEncodingOption.utf8Name ||
      normalized == TxtEncodingOption.auto) {
    return utf8.encode(text);
  }
  try {
    // Resolve persisted aliases and code pages just like the explicit reader.
    final codec = Charset.getByName(normalized);
    if (codec == null) throw const TxtEncodingException();
    final Uint8List bytes;
    if (codec == utf16) {
      // charset 2.0.1 encodes each surrogate as U+FFFD. Keep the original
      // code units and use big-endian order unless explicitly asked for LE.
      final order = normalized.endsWith('le') ? Endian.little : Endian.big;
      final data = ByteData(2 + text.length * 2)..setUint16(0, 0xfeff, order);
      for (var i = 0; i < text.length; i++) {
        data.setUint16(2 + i * 2, text.codeUnitAt(i), order);
      }
      bytes = data.buffer.asUint8List();
    } else if (codec == utf32 && normalized.endsWith('le')) {
      bytes = Uint8List.fromList(
        const Utf32Encoder().encodeUtf32Le(text, true),
      );
    } else {
      bytes = Uint8List.fromList(codec.encode(text));
    }
    if (codec.decode(bytes) == text) return bytes;
  } on Exception {
    throw const TxtEncodingException();
  } on ArgumentError {
    throw const TxtEncodingException();
  }
  throw const TxtEncodingException();
}

/// 统一 Windows 和旧式 Mac 换行，保持分块与整篇解码结果一致。
String normalizeTxtNewlines(String text) =>
    text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
