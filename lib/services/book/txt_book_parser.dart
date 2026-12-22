import 'dart:convert';
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:moyue_application/models/book_models.dart';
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

class ParsedTxtBook {
  const ParsedTxtBook({
    required this.title,
    required this.encoding,
    required this.totalChars,
    required this.spine,
    required this.toc,
    required this.chapterTexts,
  });

  final String title;
  final String encoding;
  final int totalChars;
  final List<BookSpineItem> spine;
  final List<BookTocEntry> toc;
  final List<String> chapterTexts;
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

final RegExp _txtHeadingPattern = RegExp(
  r'^(?:'
  r'第\s*[零一二三四五六七八九十百千万两〇0-9]+\s*[章节回卷部篇集折幕讲](?:[\s：:、.\-—]|$)'
  r'|卷\s*[零一二三四五六七八九十百千万两〇0-9]+(?:[\s：:、.\-—]|$)'
  r'|(?:Chapter|CHAPTER|Part|PART|Book|BOOK|Section|SECTION)\s+[0-9IVXLCDM]+(?:[\s:.\-—]|$)'
  r'|(?:Prologue|PROLOGUE|Epilogue|EPILOGUE)(?:[\s:.\-—]|$)'
  r'|(?:序|序言|序章|楔子|引子|前言|后记|尾声|终章|番外|正文)(?:[\s：:0-9一二三四五六七八九十]|$)'
  r')',
);

final RegExp _sentenceEndingPattern = RegExp(r'[。！？!?;；]$');

const int _fallbackChunkChars = 9000;
const int _maxSingleChapterChars = 48000;

bool _looksLikeTxtChapterHeading(String trimmed) {
  if (trimmed.isEmpty || trimmed.length > 46) return false;
  if (!_txtHeadingPattern.hasMatch(trimmed)) return false;
  if (trimmed.length > 26 && _sentenceEndingPattern.hasMatch(trimmed)) {
    return false;
  }
  return true;
}

/// Normalizes CRLF/CR line breaks into LF so offsets stay consistent across
/// platforms and chapter slicing never splits a CRLF pair.
String normalizeTxtNewlines(String text) =>
    text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

/// Splits decoded TXT content into chapter spine items and flat TOC entries.
({List<BookSpineItem> spine, List<BookTocEntry> toc}) splitTxtChapters(
  String rawText, {
  String fallbackTitle = '正文',
}) {
  final text = normalizeTxtNewlines(rawText);
  if (text.trim().isEmpty) {
    final emptySpine = [
      BookSpineItem(
        index: 0,
        title: fallbackTitle,
        charCount: 0,
        startOffset: 0,
        endOffset: text.length,
      ),
    ];
    return (
      spine: emptySpine,
      toc: [BookTocEntry(title: fallbackTitle, chapterIndex: 0)],
    );
  }

  final rawMatches = <({int offset, String title})>[];
  var cursor = 0;
  final length = text.length;
  while (cursor < length) {
    var nextBreak = text.indexOf('\n', cursor);
    if (nextBreak < 0) nextBreak = length;
    final line = text.substring(cursor, nextBreak).trim();
    if (_looksLikeTxtChapterHeading(line)) {
      rawMatches.add((offset: cursor, title: line));
    }
    cursor = nextBreak + 1;
  }

  final segments = <({String title, int start, int end})>[];
  if (rawMatches.isNotEmpty) {
    final firstStart = rawMatches.first.offset;
    final hasSeparatePreface =
        firstStart > 0 && text.substring(0, firstStart).trim().length >= 30;
    if (hasSeparatePreface) {
      segments.add((title: '前言', start: 0, end: firstStart));
    }
    for (var i = 0; i < rawMatches.length; i++) {
      final start = i == 0 && !hasSeparatePreface ? 0 : rawMatches[i].offset;
      final end = i + 1 < rawMatches.length
          ? rawMatches[i + 1].offset
          : length;
      if (text.substring(start, end).trim().isEmpty) continue;
      segments.add((title: rawMatches[i].title, start: start, end: end));
    }
  }

  if (segments.isEmpty) {
    _appendParagraphChunks(
      text: text,
      start: 0,
      end: length,
      baseTitle: null,
      out: segments,
    );
  } else {
    // Subdivide extraordinarily long single chapters so paging & memory stay
    // crisp even for poorly formatted mega-files.
    final refined = <({String title, int start, int end})>[];
    for (final seg in segments) {
      if (seg.end - seg.start <= _maxSingleChapterChars) {
        refined.add(seg);
      } else {
        _appendParagraphChunks(
          text: text,
          start: seg.start,
          end: seg.end,
          baseTitle: seg.title,
          out: refined,
        );
      }
    }
    segments
      ..clear()
      ..addAll(refined);
  }

  final spine = <BookSpineItem>[];
  final toc = <BookTocEntry>[];
  for (var i = 0; i < segments.length; i++) {
    final seg = segments[i];
    final nonWsCount = _countVisibleChars(text, seg.start, seg.end);
    spine.add(
      BookSpineItem(
        index: i,
        title: seg.title,
        charCount: nonWsCount,
        startOffset: seg.start,
        endOffset: seg.end,
      ),
    );
    toc.add(BookTocEntry(title: seg.title, chapterIndex: i));
  }

  return (spine: spine, toc: toc);
}

void _appendParagraphChunks({
  required String text,
  required int start,
  required int end,
  required String? baseTitle,
  required List<({String title, int start, int end})> out,
}) {
  var cursor = start;
  var part = 1;
  while (cursor < end) {
    var cut = cursor + _fallbackChunkChars;
    if (cut >= end) {
      cut = end;
    } else {
      final searchEnd = (cut + 800).clamp(cut, end);
      for (var i = cut; i < searchEnd; i++) {
        if (text.codeUnitAt(i) == 0x0a) {
          cut = i + 1;
          break;
        }
      }
      // A hard chunk boundary can fall between the units of a surrogate pair.
      if (cut < end && (text.codeUnitAt(cut) & 0xfc00) == 0xdc00) {
        cut++;
      }
    }
    final title = baseTitle == null
        ? '第 $part 节'
        : part == 1
        ? baseTitle
        : '$baseTitle ($part)';
    if (text.substring(cursor, cut).trim().isNotEmpty) {
      out.add((title: title, start: cursor, end: cut));
      part++;
    }
    cursor = cut;
  }
}

int _countVisibleChars(String text, int start, int end) {
  var count = 0;
  for (var i = start; i < end; i++) {
    final unit = text.codeUnitAt(i);
    if (unit > 0x20 && unit != 0x3000) count++;
  }
  return count;
}

/// Extracts clean, trimmed paragraphs for a single TXT chapter.
List<String> extractTxtChapterParagraphs(
  String normalizedFullText,
  BookSpineItem item,
) {
  final safeStart = item.startOffset.clamp(0, normalizedFullText.length);
  final safeEnd = item.endOffset.clamp(safeStart, normalizedFullText.length);
  return extractTxtSliceParagraphs(
    normalizedFullText.substring(safeStart, safeEnd),
    item,
  );
}

List<String> extractTxtSliceParagraphs(String text, BookSpineItem item) {
  final lines = text.split('\n');
  final paragraphs = <String>[];
  var skippedHeading = false;
  for (final raw in lines) {
    final trimmed = raw.replaceAll('\u3000', ' ').trim();
    if (trimmed.isEmpty) continue;
    if (!skippedHeading &&
        (paragraphs.isEmpty || item.startOffset == 0) &&
        trimmed == item.title.trim() &&
        _looksLikeTxtChapterHeading(trimmed)) {
      skippedHeading = true;
      continue;
    }
    paragraphs.add(trimmed);
  }
  return paragraphs;
}

ParsedTxtBook _parseTxtSync((Uint8List, String, String) request) {
  final (bytes, fallbackTitle, preferredEncoding) = request;
  final decoded = decodeTxtBytes(bytes, preferredEncoding: preferredEncoding);
  final normalized = normalizeTxtNewlines(decoded.text);
  final split = splitTxtChapters(normalized, fallbackTitle: fallbackTitle);
  final totalChars = split.spine.fold<int>(0, (sum, item) => sum + item.charCount);
  return ParsedTxtBook(
    title: fallbackTitle,
    encoding: decoded.detectedEncoding,
    totalChars: totalChars,
    spine: split.spine,
    toc: split.toc,
    chapterTexts: [
      for (final chapter in split.spine)
        normalized.substring(chapter.startOffset, chapter.endOffset),
    ],
  );
}

Future<ParsedTxtBook> parseTxtBookBytes({
  required Uint8List bytes,
  required String fallbackTitle,
  String preferredEncoding = TxtEncodingOption.auto,
}) async {
  if (bytes.length < 128 * 1024) {
    return _parseTxtSync((bytes, fallbackTitle, preferredEncoding));
  }
  return compute(
    _parseTxtSync,
    (bytes, fallbackTitle, preferredEncoding),
    debugLabel: 'Parse TXT book',
  );
}
