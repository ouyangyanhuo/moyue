import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;

import '../../models/book_models.dart';
import '../../models/reading_document.dart';
import '../../native/txt.dart';
import '../database/index_models.dart';
import '../database/moyue_index_database.dart';
import '../storage/package_file_store_base.dart';
import 'txt_book_parser.dart';
import 'txt_reader_source.dart';

class BookStore {
  BookStore(this._files, this._open);
  final PackageFileStore _files;
  final Future<MoyueIndexDatabase> Function() _open;
  Future<MoyueIndexDatabase> get index => _open();

  Future<String?> localBookPath(ReadingDocument document) async {
    final store = _files;
    final path = document.relativePath;
    if (store is! LocalPackageFileStore || path == null) return null;
    return store.resolveLocalFile(path);
  }

  /// 有本地路径时按范围读取，旧书首次打开才补建偏移表。
  Future<TxtReaderSource?> openTxtReader(ReadingDocument document) async {
    if (!nativeTxtAvailable || document.kind != DocumentKind.txt) return null;
    final path = await localBookPath(document);
    if (path == null) return null;
    final db = await index;
    final cached = await db.txtIndex(document.id);
    if (cached == null) return null;
    var blocks = cached.index;
    if (blocks == null) {
      final codec = TxtEncodingOption.all.indexOf(cached.encoding);
      if (codec < 0) return null;
      blocks = await compute<String, TxtBlockIndex>(
        (String file) => indexNativeTxt(path: file, encoding: codec),
        path,
        debugLabel: 'Index TXT file',
      );
      await db.saveTxtIndex(document.id, cached.hash, cached.encoding, blocks);
    }
    return TxtReaderSource(path, blocks, cached.hash);
  }

  Future<Uint8List> readDocumentBytes(ReadingDocument document) async {
    final path = document.relativePath;
    if (path == null) throw StateError('文档路径不存在');
    return _files.readBytes(path);
  }

  Future<Uint8List?> readBlobBytes(String blobPath) async {
    if (blobPath.isEmpty) return null;
    try {
      if (!await _files.exists(blobPath)) return null;
      return await _files.readBytes(blobPath);
    } on Object {
      return null;
    }
  }

  Future<BookIndexData?> loadBookIndex(ReadingDocument document) async {
    final row = await (await index).bookByDocumentId(document.id);
    if (row == null) return null;
    return BookIndexData(
      documentId: row['document_id']! as String,
      author: row['author'] as String?,
      description: row['description'] as String?,
      coverBlobPath: row['cover_blob_path'] as String?,
      encoding: row['encoding'] as String?,
      chapterCount: (row['chapter_count'] as num?)?.toInt() ?? 0,
      totalChars: (row['total_chars'] as num?)?.toInt() ?? 0,
      fileSizeBytes: (row['file_size_bytes'] as num?)?.toInt() ?? 0,
      toc: BookTocEntry.decodeList(row['toc_json'] as String?),
      spine: BookSpineItem.decodeList(row['spine_json'] as String?),
      contentHash: row['content_hash'] as String?,
      indexedEpub: row['indexed_epub'] == 1,
    );
  }

  Future<List<BookBookmark>> loadBookBookmarks(String documentId) async {
    final rows = await (await index).bookmarksForDocument(documentId);
    return [
      for (final row in rows)
        BookBookmark(
          id: row['id']! as String,
          documentId: row['document_id']! as String,
          chapterIndex: (row['chapter_index'] as num).toInt(),
          charOffset: (row['char_offset'] as num).toInt(),
          fraction: (row['fraction'] as num).toDouble(),
          chapterTitle: (row['chapter_title'] as String?) ?? '',
          excerpt: (row['excerpt'] as String?) ?? '',
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            row['created_at']! as int,
          ),
          contentPosition: BookContentPosition.decode(
            row['position_json'] as String?,
          ),
        ),
    ];
  }

  Future<BookBookmark> addBookBookmark({
    required String documentId,
    required int chapterIndex,
    required int charOffset,
    required double fraction,
    required String chapterTitle,
    required String excerpt,
    BookContentPosition? contentPosition,
  }) async {
    final now = DateTime.now();
    final id = '${now.microsecondsSinceEpoch}-$chapterIndex-$charOffset';
    final record = BookBookmarkRecord(
      id: id,
      documentId: documentId,
      chapterIndex: chapterIndex,
      charOffset: charOffset,
      fraction: fraction.clamp(0.0, 1.0),
      chapterTitle: chapterTitle,
      excerpt: excerpt,
      createdAt: now,
      positionJson: contentPosition?.encode(),
    );
    await (await index).insertBookmark(record);
    return BookBookmark(
      id: id,
      documentId: documentId,
      chapterIndex: chapterIndex,
      charOffset: charOffset,
      fraction: record.fraction,
      chapterTitle: chapterTitle,
      excerpt: excerpt,
      createdAt: now,
      contentPosition: contentPosition,
    );
  }

  Future<void> deleteBookBookmark(String bookmarkId) async {
    await (await index).deleteBookmark(bookmarkId);
  }
}
