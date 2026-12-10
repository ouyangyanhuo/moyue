import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/book/epub_book_parser.dart';
import 'package:moyue_application/services/book/txt_book_parser.dart';

({String text, String encoding}) _decodeTxtInBackground(
  (Uint8List, String) args,
) {
  final (bytes, preferred) = args;
  final decoded = decodeTxtBytes(bytes, preferredEncoding: preferred);
  return (
    text: normalizeTxtNewlines(decoded.text),
    encoding: decoded.detectedEncoding,
  );
}

/// Format-agnostic runtime engine that serves lazy-loaded chapters, LRU cache,
/// neighbor prefetch, and on-demand EPUB resources for a single open book.
class BookReaderEngine {
  BookReaderEngine._(
    this.kind,
    this._index,
    this._rawBytes, [
    this._epubFiles,
    this._txtFullText,
  ]);

  static const int _maxCachedChapters = 5;

  final DocumentKind kind;
  BookIndexData _index;
  final Uint8List _rawBytes;
  final Map<String, ArchiveFile>? _epubFiles;
  String? _txtFullText;
  final LinkedHashMap<int, BookChapterContent> _chapterCache =
      LinkedHashMap<int, BookChapterContent>();
  final Map<int, Future<BookChapterContent>> _inflight = {};
  bool _disposed = false;

  BookIndexData get index => _index;
  int get chapterCount => _index.spine.length;

  static Future<BookReaderEngine> open({
    required ReadingDocument document,
    required Uint8List rawBytes,
    BookIndexData? existingIndex,
  }) async {
    if (document.kind == DocumentKind.epub) {
      // ZipDecoder.decodeBytes only parses the ZIP central directory lazily
      // (~1–3ms, zero entry decompression). Never send the resulting Archive
      // across Isolate boundaries (compute) because Dart deep-copies the
      // backing InputMemoryStream for every ArchiveFile handle.
      final archive = ZipDecoder().decodeBytes(rawBytes);
      final epubFiles = indexEpubArchiveFiles(archive);
      var index = existingIndex;
      if (index == null || index.spine.isEmpty) {
        final parsed = await parseEpubBookBytes(
          bytes: rawBytes,
          fallbackTitle: document.title,
        );
        index = BookIndexData(
          documentId: document.id,
          author: parsed.author,
          description: parsed.description,
          coverBlobPath: document.bookCoverBlobPath,
          chapterCount: parsed.spine.length,
          totalChars: parsed.totalChars,
          fileSizeBytes: rawBytes.length,
          toc: parsed.toc,
          spine: parsed.spine,
        );
      }
      return BookReaderEngine._(
        DocumentKind.epub,
        index,
        rawBytes,
        epubFiles,
      );
    }

    final preferredEncoding =
        existingIndex?.encoding ??
        document.bookEncoding ??
        TxtEncodingOption.auto;
    final decoded = rawBytes.length < 128 * 1024
        ? _decodeTxtInBackground((rawBytes, preferredEncoding))
        : await compute(
            _decodeTxtInBackground,
            (rawBytes, preferredEncoding),
            debugLabel: 'Decode TXT book',
          );
    var index = existingIndex;
    if (index == null || index.spine.isEmpty) {
      final split = splitTxtChapters(
        decoded.text,
        fallbackTitle: document.title,
      );
      final totalChars = split.spine.fold<int>(
        0,
        (sum, item) => sum + item.charCount,
      );
      index = BookIndexData(
        documentId: document.id,
        encoding: decoded.encoding,
        chapterCount: split.spine.length,
        totalChars: totalChars,
        fileSizeBytes: rawBytes.length,
        toc: split.toc,
        spine: split.spine,
      );
    }
    return BookReaderEngine._(
      DocumentKind.txt,
      index,
      rawBytes,
      null,
      decoded.text,
    );
  }

  BookChapterContent? peekChapter(int chapterIndex) =>
      _chapterCache[chapterIndex];

  Future<BookChapterContent> loadChapter(
    int chapterIndex, {
    bool prefetchNeighbors = true,
  }) async {
    if (_index.spine.isEmpty) {
      return BookChapterContent(
        chapterIndex: 0,
        title: '',
        charCount: 0,
        paragraphs: const [],
      );
    }
    final clamped = chapterIndex.clamp(0, _index.spine.length - 1);
    final cached = _chapterCache.remove(clamped);
    if (cached != null) {
      _chapterCache[clamped] = cached;
      if (prefetchNeighbors) _prefetchAround(clamped);
      return cached;
    }

    final existing = _inflight[clamped];
    if (existing != null) return existing;

    final future = _buildChapter(clamped).then((content) {
      _inflight.remove(clamped);
      if (!_disposed) {
        _rememberChapter(clamped, content);
        if (prefetchNeighbors) _prefetchAround(clamped);
      }
      return content;
    });
    _inflight[clamped] = future;
    return future;
  }

  Future<BookChapterContent> _buildChapter(int index) async {
    final item = _index.spine[index];
    if (kind == DocumentKind.epub) {
      final bytes = readEpubArchiveBytes(_epubFiles ?? const {}, item.href);
      final rawXhtml = bytes == null
          ? ''
          : utf8.decode(bytes, allowMalformed: true);
      return sanitizeEpubChapter(
        chapterIndex: index,
        title: item.title,
        rawXhtml: rawXhtml,
        chapterHref: item.href ?? '',
      );
    }
    final paragraphs = extractTxtChapterParagraphs(_txtFullText ?? '', item);
    return BookChapterContent(
      chapterIndex: index,
      title: item.title,
      charCount: item.charCount,
      paragraphs: paragraphs,
    );
  }

  void _rememberChapter(int index, BookChapterContent content) {
    _chapterCache.remove(index);
    _chapterCache[index] = content;
    while (_chapterCache.length > _maxCachedChapters) {
      _chapterCache.remove(_chapterCache.keys.first);
    }
  }

  void _prefetchAround(int index) {
    if (_disposed) return;
    for (final neighbor in [index + 1, index - 1]) {
      if (neighbor < 0 || neighbor >= _index.spine.length) continue;
      if (_chapterCache.containsKey(neighbor) ||
          _inflight.containsKey(neighbor)) {
        continue;
      }
      unawaited(loadChapter(neighbor, prefetchNeighbors: false));
    }
  }

  Future<Uint8List?> loadResource(String archivePath) async {
    if (kind != DocumentKind.epub || _epubFiles == null) return null;
    final norm = normalizeEpubPath(archivePath);
    return readEpubArchiveBytes(_epubFiles, norm);
  }

  /// Re-decodes a TXT book with [encoding] (`'auto'`, `'utf-8'`, `'gbk'`, ...)
  /// and re-splits chapters cleanly.
  Future<BookIndexData> reloadTxtWithEncoding({
    required String encoding,
    required String fallbackTitle,
  }) async {
    if (kind != DocumentKind.txt) return _index;
    final decoded = _rawBytes.length < 128 * 1024
        ? _decodeTxtInBackground((_rawBytes, encoding))
        : await compute(
            _decodeTxtInBackground,
            (_rawBytes, encoding),
            debugLabel: 'Reload TXT encoding',
          );
    final split = splitTxtChapters(decoded.text, fallbackTitle: fallbackTitle);
    final totalChars = split.spine.fold<int>(
      0,
      (sum, item) => sum + item.charCount,
    );
    _txtFullText = decoded.text;
    _chapterCache.clear();
    _inflight.clear();
    _index = BookIndexData(
      documentId: _index.documentId,
      author: _index.author,
      description: _index.description,
      coverBlobPath: _index.coverBlobPath,
      encoding: decoded.encoding,
      chapterCount: split.spine.length,
      totalChars: totalChars,
      fileSizeBytes: _rawBytes.length,
      toc: split.toc,
      spine: split.spine,
    );
    return _index;
  }

  void dispose() {
    _disposed = true;
    _chapterCache.clear();
    _inflight.clear();
  }
}
