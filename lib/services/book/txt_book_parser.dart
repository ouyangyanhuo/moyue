import 'dart:convert';
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:moyue_application/native/txt.dart';
import 'package:moyue_application/services/database/index_models.dart';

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
    if (bytes.length >= 3 &&
        bytes[0] == 0xef &&
        bytes[1] == 0xbb &&
        bytes[2] == 0xbf) {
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
  if (bytes.length >= 3 &&
      bytes[0] == 0xef &&
      bytes[1] == 0xbb &&
      bytes[2] == 0xbf) {
    return (
      text: utf8.decode(bytes.sublist(3), allowMalformed: true),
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
      final data =
          bytes.length >= 3 &&
              bytes[0] == 0xef &&
              bytes[1] == 0xbb &&
              bytes[2] == 0xbf
          ? bytes.sublist(3)
          : bytes;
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

/// Encodes plain text into bytes using the specified [encoding].
Uint8List encodeTxtBytes(
  String text, {
  String encoding = TxtEncodingOption.utf8Name,
}) {
  final normalized = encoding.trim().toLowerCase();
  switch (normalized) {
    case TxtEncodingOption.gbkName:
      try {
        return Uint8List.fromList(gbk.encode(text));
      } on Object {
        return Uint8List.fromList(utf8.encode(text));
      }
    case TxtEncodingOption.utf16Name:
      return Uint8List.fromList(utf16.encode(text));
    case TxtEncodingOption.shiftJisName:
      try {
        final raw = shiftJis.encode(text);
        final out = Uint8List(raw.length);
        for (var i = 0; i < raw.length; i++) {
          final v = raw[i];
          out[i] = (v >= 0 && v <= 0xff) ? v : 0x3f;
        }
        return out;
      } on Object {
        return Uint8List.fromList(utf8.encode(text));
      }
    case TxtEncodingOption.latin1Name:
      final out = Uint8List(text.length);
      for (var i = 0; i < text.length; i++) {
        final unit = text.codeUnitAt(i);
        out[i] = unit <= 0xff ? unit : 0x3f;
      }
      return out;
    case TxtEncodingOption.utf8Name:
    case TxtEncodingOption.auto:
    default:
      return Uint8List.fromList(utf8.encode(text));
  }
}

/// 统一 Windows 和旧式 Mac 换行，保持分块与整篇解码结果一致。
String normalizeTxtNewlines(String text) =>
    text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
