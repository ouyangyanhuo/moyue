import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:moyue_application/core/moyue_error_log.dart';
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/book/epub_book_parser.dart';
import 'package:moyue_application/services/book/epub_reader_source.dart';
import 'package:moyue_application/services/book/txt_book_parser.dart';
import 'package:moyue_application/services/reader_cache_service.dart';

typedef _TxtChapters = ({List<BookSpineItem> spine, List<BookTocEntry> toc});
typedef _PreparedTxt = ({String text, String encoding, _TxtChapters? chapters});

_PreparedTxt _prepareTxt((Uint8List, String, String, int?) request) {
  final (bytes, encoding, title, storedStart) = request;
  final decoded = decodeTxtBytes(bytes, preferredEncoding: encoding);
  final text = normalizeTxtNewlines(decoded.text);
  // Older indexes can start after a short, nonempty preface.
  final needsIndex =
      storedStart == null ||
      (storedStart > 0 &&
          text
              .substring(0, storedStart.clamp(0, text.length))
              .trim()
              .isNotEmpty);
  return (
    text: text,
    encoding: decoded.detectedEncoding,
    chapters: needsIndex ? splitTxtChapters(text, fallbackTitle: title) : null,
  );
}

Future<_PreparedTxt> _prepareTxtAsync(
  Uint8List bytes,
  String encoding,
  String title, {
  int? storedStart,
}) async {
  final request = (bytes, encoding, title, storedStart);
  return bytes.length < 128 * 1024
      ? _prepareTxt(request)
      : compute(_prepareTxt, request, debugLabel: 'Prepare TXT book');
}

/// Services the current book's chapters and EPUB resources.
class BookReaderEngine {
  BookReaderEngine._(
    this.kind,
    this._index, {
    this._txtBytes,
    this._txtFullText,
    this._epub,
    this._readTxtSlice,
    this._reindexTxt,
  });

  static const _maxCachedChapters = 5;
  static const _maxCachedChapterBytes = 8 * 1024 * 1024;

  final DocumentKind kind;
  BookIndexData _index;
  Uint8List? _txtBytes;
  final EpubReaderSource? _epub;
  final Future<String> Function(BookIndexData, int)? _readTxtSlice;
  final Future<BookIndexData> Function(String)? _reindexTxt;
  String? _txtFullText;
  final _chapterCache = <int, BookChapterContent>{};
  final _inflight = <int, Future<BookChapterContent>>{};
  bool _disposed = false;
  int _revision = 0;
  int _cachedChapterBytes = 0;

  BookIndexData get index => _index;
  int get chapterCount => _index.spine.length;

  static BookReaderEngine openLocalEpub(
    BookIndexData index,
    String path, {
    ReaderCacheService? cache,
  }) => BookReaderEngine._(
    DocumentKind.epub,
    index,
    epub: EpubReaderSource.file(path, book: index, cache: cache),
  );

  static BookReaderEngine openIndexedTxt({
    required BookIndexData index,
    required Future<String> Function(BookIndexData, int) readChapter,
    required Future<BookIndexData> Function(String) changeEncoding,
  }) => BookReaderEngine._(
    DocumentKind.txt,
    index,
    readTxtSlice: readChapter,
    reindexTxt: changeEncoding,
  );

  static Future<BookReaderEngine> open({
    required ReadingDocument document,
    required Uint8List rawBytes,
    BookIndexData? existingIndex,
  }) async {
    if (document.kind == DocumentKind.epub) {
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
        epub: EpubReaderSource(rawBytes),
      );
    }

    final decoded = await _prepareTxtAsync(
      rawBytes,
      existingIndex?.encoding ??
          document.bookEncoding ??
          TxtEncodingOption.auto,
      document.title,
      storedStart: existingIndex?.spine.firstOrNull?.startOffset,
    );
    final chapters = decoded.chapters;
    final index = chapters == null
        ? existingIndex!
        : _txtIndex(document.id, rawBytes.length, decoded.encoding, chapters);
    return BookReaderEngine._(
      DocumentKind.txt,
      index,
      txtBytes: rawBytes,
      txtFullText: decoded.text,
    );
  }

  static BookIndexData _txtIndex(
    String id,
    int size,
    String encoding,
    _TxtChapters chapters,
  ) => BookIndexData(
    documentId: id,
    encoding: encoding,
    chapterCount: chapters.spine.length,
    totalChars: chapters.spine.fold(0, (sum, item) => sum + item.charCount),
    fileSizeBytes: size,
    toc: chapters.toc,
    spine: chapters.spine,
  );

  BookChapterContent? peekChapter(int chapterIndex) =>
      _chapterCache[chapterIndex];

  Future<BookChapterContent> loadChapter(int chapterIndex) async {
    if (_disposed) throw StateError('Book reader is closed');
    if (_index.spine.isEmpty) {
      return const BookChapterContent(
        chapterIndex: 0,
        title: '',
        charCount: 0,
        paragraphs: [],
      );
    }
    final clamped = chapterIndex.clamp(0, _index.spine.length - 1);
    final cached = _chapterCache.remove(clamped);
    if (cached != null) {
      _chapterCache[clamped] = cached;
      return cached;
    }
    final existing = _inflight[clamped];
    if (existing != null) return existing;

    final revision = _revision;
    late final Future<BookChapterContent> future;
    future = _buildChapter(clamped)
        .then((chapter) {
          if (!_disposed && revision == _revision) {
            _rememberChapter(clamped, chapter);
          }
          return chapter;
        })
        .whenComplete(() {
          if (identical(_inflight[clamped], future)) _inflight.remove(clamped);
        });
    _inflight[clamped] = future;
    return future;
  }

  Future<BookChapterContent> _buildChapter(int index) async {
    final item = _index.spine[index];
    final epub = _epub;
    if (epub != null) return epub.chapter(item, index);
    final readSlice = _readTxtSlice;
    final paragraphs = readSlice == null
        ? extractTxtChapterParagraphs(_txtFullText ?? '', item)
        : extractTxtSliceParagraphs(await readSlice(_index, index), item);
    return BookChapterContent(
      chapterIndex: index,
      title: item.title,
      charCount: item.charCount,
      paragraphs: paragraphs,
    );
  }

  int _estimateChapterBytes(BookChapterContent chapter) =>
      2 *
      (chapter.htmlLength +
          chapter.paragraphs.fold<int>(0, (sum, text) => sum + text.length));

  void _rememberChapter(int index, BookChapterContent chapter) {
    final bytes = _estimateChapterBytes(chapter);
    if (bytes > _maxCachedChapterBytes) return;
    _chapterCache[index] = chapter;
    _cachedChapterBytes += bytes;
    while (_chapterCache.length > _maxCachedChapters ||
        _cachedChapterBytes > _maxCachedChapterBytes) {
      final evicted = _chapterCache.remove(_chapterCache.keys.first)!;
      _cachedChapterBytes -= _estimateChapterBytes(evicted);
    }
  }

  /// Called after the visible chapter has had time to paint.
  void prefetchAdjacent(int index) {
    if (_disposed || _inflight.isNotEmpty) return;
    for (final neighbor in [index + 1, index - 1]) {
      if (neighbor < 0 ||
          neighbor >= chapterCount ||
          _chapterCache.containsKey(neighbor)) {
        continue;
      }
      unawaited(
        loadChapter(neighbor).then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) =>
              logMoyueFailure('Prefetch book chapter', error, stack),
        ),
      );
      return;
    }
  }

  Future<Uint8List?> loadResource(String archivePath) async =>
      _epub?.resource(archivePath);

  Future<BookIndexData> reloadTxtWithEncoding({
    required String encoding,
    required String fallbackTitle,
  }) async {
    final reindex = _reindexTxt;
    if (reindex != null) {
      final index = await reindex(encoding);
      if (_disposed) return _index;
      _replaceTxtIndex(index);
      return index;
    }
    final bytes = _txtBytes;
    if (bytes == null) return _index;
    final decoded = await _prepareTxtAsync(bytes, encoding, fallbackTitle);
    if (_disposed) return _index;
    _txtFullText = decoded.text;
    final index = _txtIndex(
      _index.documentId,
      bytes.length,
      decoded.encoding,
      decoded.chapters!,
    );
    _replaceTxtIndex(index);
    return index;
  }

  void _replaceTxtIndex(BookIndexData index) {
    _index = index;
    _revision++;
    _chapterCache.clear();
    _cachedChapterBytes = 0;
    _inflight.clear();
  }

  void dispose() {
    _disposed = true;
    _epub?.close();
    _txtFullText = null;
    _txtBytes = null;
    _chapterCache.clear();
    _inflight.clear();
  }
}
