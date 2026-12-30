import 'dart:async';
import 'dart:typed_data';

import 'package:moyue_application/core/moyue_error_log.dart';
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/book/epub_book_parser.dart';
import 'package:moyue_application/services/book/epub_reader_source.dart';
import 'package:moyue_application/services/reader_cache_service.dart';

/// EPUB 章节与资源读取，按需缓存相邻章节。
class EpubReaderEngine {
  EpubReaderEngine._(this.index, this._epub);

  static const _maxCachedChapters = 5;
  static const _maxCachedChapterBytes = 8 * 1024 * 1024;

  final BookIndexData index;
  final EpubReaderSource _epub;
  final _chapterCache = <int, BookChapterContent>{};
  final _inflight = <int, Future<BookChapterContent>>{};
  bool _disposed = false;
  int _cachedChapterBytes = 0;

  int get chapterCount => index.spine.length;

  static EpubReaderEngine openLocalEpub(
    BookIndexData index,
    String path, {
    ReaderCacheService? cache,
  }) => EpubReaderEngine._(
    index,
    EpubReaderSource.file(path, book: index, cache: cache),
  );

  static Future<EpubReaderEngine> open({
    required ReadingDocument document,
    required Uint8List rawBytes,
    BookIndexData? existingIndex,
  }) async {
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
    return EpubReaderEngine._(index, EpubReaderSource(rawBytes));
  }

  BookChapterContent? peekChapter(int chapterIndex) =>
      _chapterCache[chapterIndex];

  Future<BookChapterContent> loadChapter(int chapterIndex) async {
    if (_disposed) throw StateError('Book reader is closed');
    if (index.spine.isEmpty) {
      return const BookChapterContent(chapterIndex: 0, title: '', charCount: 0);
    }
    final clamped = chapterIndex.clamp(0, chapterCount - 1);
    final cached = _chapterCache.remove(clamped);
    if (cached != null) {
      _chapterCache[clamped] = cached;
      return cached;
    }
    final existing = _inflight[clamped];
    if (existing != null) return existing;

    late final Future<BookChapterContent> future;
    future = _epub
        .chapter(index.spine[clamped], clamped)
        .then((chapter) {
          if (!_disposed) _rememberChapter(clamped, chapter);
          return chapter;
        })
        .whenComplete(() {
          if (identical(_inflight[clamped], future)) _inflight.remove(clamped);
        });
    _inflight[clamped] = future;
    return future;
  }

  int _estimateChapterBytes(BookChapterContent chapter) =>
      2 * chapter.htmlLength;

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

  Future<Uint8List?> loadResource(String archivePath) =>
      _epub.resource(archivePath);

  Future<void> dispose() {
    _disposed = true;
    _chapterCache.clear();
    _inflight.clear();
    return _epub.close();
  }
}
