import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/native/hash.dart';
import 'package:moyue_application/services/book/book_store.dart';
import 'package:moyue_application/services/book/txt_book_parser.dart';
import 'package:moyue_application/services/database/index_models.dart';
import 'package:moyue_application/services/database/moyue_index_database.dart';
import 'package:moyue_application/services/package_payload.dart';
import 'package:moyue_application/services/rss_image_batch.dart';
import 'package:moyue_application/services/storage/cas_blob_store.dart';
import 'package:moyue_application/services/storage/document_save_stub.dart'
    if (dart.library.io) 'package:moyue_application/services/storage/document_save_io.dart';
import 'package:moyue_application/services/storage/package_file_store_base.dart';
import 'package:moyue_application/services/storage/package_import_service.dart';
import 'package:moyue_application/services/storage/package_path_utils.dart';
import 'package:moyue_application/services/text_decoder.dart';
import 'package:path/path.dart' as p;

/// 同一份 UTF-8 字节同时用于写入、CAS 和阅读进度。
({Uint8List bytes, String hash}) _prepareMarkdownSave(String content) {
  final bytes = utf8.encode(content);
  return (bytes: bytes, hash: MoyueHash.bytesSync(bytes));
}

({String content, String fingerprint, String encoding}) _decodeTxtPayload(
  (Uint8List, String) request,
) {
  final (bytes, preferred) = request;
  final decoded = decodeTxtBytes(bytes, preferredEncoding: preferred);
  final text = normalizeTxtNewlines(decoded.text);
  // TXT 可容错解码，替换字符或规范化换行都可能改变正文的 UTF-8 字节。
  final utf8Text = decoded.detectedEncoding == TxtEncodingOption.utf8Name;
  final data = utf8Text && hasUtf8Bom(bytes)
      ? Uint8List.sublistView(bytes, 3)
      : bytes;
  final reuse =
      utf8Text &&
      !hasUtf8Bom(data) &&
      text == decoded.text &&
      !text.contains('\uFFFD');
  return (
    content: text,
    fingerprint: reuse
        ? MoyueHash.bytesSync(data)
        : readingContentFingerprint(text),
    encoding: decoded.detectedEncoding,
  );
}

({Uint8List bytes, String hash, String fingerprint}) _encodeTxtPayload(
  (String, String) request,
) {
  final (content, encoding) = request;
  final bytes = encodeTxtBytes(content, encoding: encoding);
  final hash = MoyueHash.bytesSync(bytes);
  // 阅读指纹按 UTF-8 计算，其他编码的磁盘字节与阅读文本不同。
  return (
    bytes: bytes,
    hash: hash,
    fingerprint: encoding == TxtEncodingOption.utf8Name
        ? hash
        : readingContentFingerprint(content),
  );
}

// updated_at is carried through routes and restoration, even for unloaded
// documents. Advance it on every save, including writes in the same millisecond.
DateTime _nextSaveTime(ReadingDocument existing, [Map<String, Object?>? row]) {
  final version = existing.updatedAt.millisecondsSinceEpoch;
  if (row != null && row['updated_at'] != version) {
    throw const DocumentSaveConflict();
  }
  final now = DateTime.now().millisecondsSinceEpoch;
  return DateTime.fromMillisecondsSinceEpoch(now > version ? now : version + 1);
}

class DocumentContentStore {
  DocumentContentStore(
    this._files,
    this._open,
    this._blobs,
    this._books,
    this._importer,
  );

  final PackageFileStore _files;
  final Future<MoyueIndexDatabase> Function() _open;
  final CasBlobStore _blobs;
  final BookStore _books;
  final PackageImportService _importer;

  Future<MoyueIndexDatabase> get index => _open();

  Future<ReadingDocument> readDocument(ReadingDocument document) async {
    if (document.kind == DocumentKind.epub) return document;
    if (document.contentLoaded) return document;
    final path = document.relativePath;
    if (path == null) throw StateError('文档路径不存在');
    final bytes = await _files.readBytes(path);
    if (document.kind == DocumentKind.txt) {
      return _decodeTxtReadingDocument(document, bytes);
    }
    return decodeReadingDocument(document, bytes);
  }

  Future<ReadingDocument> _decodeTxtReadingDocument(
    ReadingDocument document,
    Uint8List bytes, {
    String? preferredEncoding,
  }) async {
    final preferred =
        preferredEncoding ??
        document.bookEncoding ??
        (await _books.loadBookIndex(document))?.encoding ??
        TxtEncodingOption.auto;
    final request = (bytes, preferred);
    final decoded = bytes.length < backgroundDocumentTextThreshold
        ? _decodeTxtPayload(request)
        : await compute(
            _decodeTxtPayload,
            request,
            debugLabel: 'Read TXT text',
          );
    return document.copyWith(
      content: decoded.content,
      contentFingerprint: decoded.fingerprint,
      bookEncoding: decoded.encoding,
      bookTotalChars: decoded.content.length,
      bookFileSizeBytes: bytes.length,
    );
  }

  Future<ReadingDocument> updateTxtEncoding(
    ReadingDocument document,
    String encoding,
  ) async {
    final path = document.relativePath;
    if (path == null) throw StateError('文档路径不存在');
    final bytes = await _files.readBytes(path);
    final decoded = await _decodeTxtReadingDocument(
      document,
      bytes,
      preferredEncoding: encoding,
    );
    final persistedEncoding = encoding == TxtEncodingOption.auto
        ? (decoded.bookEncoding ?? TxtEncodingOption.utf8Name)
        : encoding.trim().toLowerCase();
    final existingBook = await _books.loadBookIndex(document);
    final db = await index;
    final expected = document.updatedAt.millisecondsSinceEpoch;
    // 只有重读结果未变时才复用现有分块索引。仍需拒绝过期的编辑器快照。
    if (existingBook != null &&
        existingBook.encoding == persistedEncoding &&
        existingBook.totalChars == decoded.content.length &&
        existingBook.fileSizeBytes == bytes.length) {
      await db.checkDocumentVersion(document.id, expected);
      return decoded.copyWith(bookEncoding: persistedEncoding);
    }
    final updatedAt = _nextSaveTime(document);
    await db.upsertBook(
      BookRecord(
        documentId: document.id,
        author: existingBook?.author,
        description: existingBook?.description,
        coverBlobPath: existingBook?.coverBlobPath,
        encoding: persistedEncoding,
        chapterCount: 0,
        totalChars: decoded.content.length,
        fileSizeBytes: bytes.length,
        tocJson: '[]',
        spineJson: '[]',
      ),
      documentVersion: (
        expected: expected,
        next: updatedAt.millisecondsSinceEpoch,
      ),
    );
    return decoded.copyWith(
      bookEncoding: persistedEncoding,
      updatedAt: updatedAt,
    );
  }

  Future<List<ReadingDocument>> loadDocuments() async =>
      _indexedDocuments(await (await index).primaryDocuments());

  List<ReadingDocument> _indexedDocuments(
    List<Map<String, Object?>> rows, {
    String? folderPath,
  }) {
    final documents = <ReadingDocument>[];
    for (final row in rows) {
      final relativePath = row['relative_path']! as String;
      try {
        documents.add(
          ReadingDocument(
            id: row['id']! as String,
            title: row['name']! as String,
            content: '',
            contentLoaded: false,
            createdAt: row.documentDate('created_at'),
            editedAt: row.documentDate('edited_at'),
            origin: row.documentOrigin,
            kind: DocumentKind.fromStorage(row['kind']),
            updatedAt: DateTime.fromMillisecondsSinceEpoch(
              row['updated_at']! as int,
            ),
            filePath: relativePath,
            folderId: row['folder_id']! as String,
            relativePath: relativePath,
            logicalPath: logicalPathForRow(
              row,
              folderPath: folderPath ?? row['folder_path']! as String,
            ),
            sortOrder: row['sort_order'] as int?,
            bookAuthor: row['book_author'] as String?,
            bookDescription: row['book_description'] as String?,
            bookCoverBlobPath: row['book_cover_blob_path'] as String?,
            bookChapterCount: (row['book_chapter_count'] as num?)?.toInt(),
            bookTotalChars: (row['book_total_chars'] as num?)?.toInt(),
            bookEncoding: row['book_encoding'] as String?,
            bookFileSizeBytes: (row['book_file_size_bytes'] as num?)?.toInt(),
          ),
        );
      } on Object {
        // 单条索引损坏时，仍显示书库内的其他文档。
      }
    }
    return documents;
  }

  Future<List<LibraryFolder>> loadFolders() async {
    final indexRows = await (await index).libraryFolderIndex();
    final documentsByFolder = <String, List<Map<String, Object?>>>{};
    for (final row in indexRows.documents) {
      (documentsByFolder[row['folder_id']! as String] ??= []).add(row);
    }
    final pathsByFolder = <String, List<String>>{};
    final subfolderSortOrdersByFolder = <String, Map<String, int>>{};
    for (final row in indexRows.descendants) {
      final rootId = row['root_id']! as String;
      final path = row['logical_path']! as String;
      (pathsByFolder[rootId] ??= []).add(path);
      final sortOrder = row['sort_order'] as int?;
      if (sortOrder != null) {
        (subfolderSortOrdersByFolder[rootId] ??= {})[path] = sortOrder;
      }
    }
    final folders = <LibraryFolder>[];
    for (final folderRow in indexRows.folders) {
      final folderId = folderRow['id']! as String;
      final documents = _indexedDocuments(
        documentsByFolder[folderId] ?? const [],
        folderPath: folderRow['relative_path']! as String,
      );
      folders.add(
        LibraryFolder(
          id: folderId,
          name: folderRow['name']! as String,
          documents: documents,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            folderRow['updated_at']! as int,
          ),
          subfolderPaths: (pathsByFolder[folderId] ?? const <String>[]).toList(
            growable: false,
          ),
          sortOrder: folderRow['sort_order'] as int?,
          subfolderSortOrders: Map.unmodifiable(
            subfolderSortOrdersByFolder[folderId] ?? const <String, int>{},
          ),
        ),
      );
    }
    return folders;
  }

  Future<ReadingDocument> saveMarkdown({
    required String title,
    required String content,
    ReadingDocument? existing,
    bool background = false,
    Map<String, Uint8List> attachedImages = const {},
    RssImageBatch? stagedImages,
    bool cleanupUnusedImages = false,
    bool compressAttachedImages = true,
    Map<String, int?> attachedImageCompressionQualities = const {},
  }) async {
    if (stagedImages != null &&
        (attachedImages.isNotEmpty || compressAttachedImages)) {
      throw ArgumentError(
        'Staged RSS images must be precompressed and exclusive',
      );
    }
    final folderId = existing?.folderId;
    final relativePath = existing?.relativePath;
    // 阅读器勾选任务时，编码与哈希一并移至后台。
    final payload =
        !background && content.length < backgroundDocumentTextThreshold
        ? _prepareMarkdownSave(content)
        : await compute(
            _prepareMarkdownSave,
            content,
            debugLabel: 'Markdown save',
          );
    if (existing == null || folderId == null || relativePath == null) {
      return _importer.importFileInternal(
        '$title.md',
        payload.bytes,
        contentHash: payload.hash,
        // 含 BOM 的文件沿用导入解码，普通 Markdown 直接复用编辑器正文。
        decodedContent: hasUtf8Bom(payload.bytes) ? null : content,
        attachedImages: attachedImages,
        stagedImages: stagedImages,
        compressImages: compressAttachedImages,
        attachedImageCompressionQualities: attachedImageCompressionQualities,
        origin: existing == null ? DocumentOrigin.created : existing.origin,
        editedAt:
            existing != null &&
                existing.contentLoaded &&
                existing.content != content
            ? DateTime.now()
            : existing?.editedAt,
      );
    }
    final db = await index;
    final currentRow = await db.packageDocument(folderId, existing.id);
    if (currentRow == null) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '源文档索引不存在',
      );
    }
    final now = _nextSaveTime(existing, currentRow);
    final sameDecodedText =
        existing.contentLoaded && existing.content == content;
    final bodyEdited =
        currentRow['content_hash'] != payload.hash && !sameDecodedText;
    final editedAt = bodyEdited ? now : currentRow.documentDate('edited_at');
    final createdAt = currentRow.documentDate('created_at')!;
    final updated = DocumentRecord(
      id: existing.id,
      folderId: folderId,
      name: title,
      kind: 'markdown',
      relativePath: relativePath,
      logicalPath: renamedLogicalPath(existing, title, 'md'),
      isPrimary: currentRow['is_primary'] == 1,
      contentHash: payload.hash,
      createdAt: createdAt,
      updatedAt: now,
      editedAt: editedAt,
      origin: currentRow.documentOrigin,
      sourceUrl: currentRow['source_url'] as String?,
    );
    final documentDir = p.posix.dirname(relativePath);
    final filesToWrite = <String, Uint8List>{
      updated.relativePath: payload.bytes,
    };
    final resourceRecords = <ResourceRecord>[];
    final pendingBlobs = <String>{};
    for (final entry in attachedImages.entries) {
      final safeRel = safeArchivePath(entry.key);
      final resourcePath = p.posix.normalize(
        p.posix.join(documentDir, safeRel),
      );
      if (isPackageImageFileName(safeRel)) {
        final prepared = await _blobs.prepareImageBlob(
          fileName: safeRel,
          bytes: entry.value,
          compress: compressAttachedImages,
          precompressedQuality: attachedImageCompressionQualities[safeRel],
          pendingBlobWrites: pendingBlobs,
        );
        if (prepared.needsWrite) {
          filesToWrite[prepared.blobPath] = prepared.bytes;
        }
        resourceRecords.add(
          ResourceRecord(
            id: '$folderId-res-${sha256.convert(utf8.encode(resourcePath)).toString().substring(0, 16)}',
            folderId: folderId,
            documentId: existing.id,
            name: p.posix.basename(resourcePath),
            mimeType: prepared.mimeType,
            relativePath: resourcePath,
            contentHash: prepared.hash,
            sizeBytes: prepared.bytes.length,
            blobPath: prepared.blobPath,
            compressionQuality: prepared.compressionQuality,
          ),
        );
      } else {
        filesToWrite[resourcePath] = entry.value;
        resourceRecords.add(
          ResourceRecord(
            id: '$folderId-res-${sha256.convert(utf8.encode(resourcePath)).toString().substring(0, 16)}',
            folderId: folderId,
            documentId: existing.id,
            name: p.posix.basename(resourcePath),
            mimeType: packageMimeType(resourcePath),
            relativePath: resourcePath,
            contentHash: await MoyueHash.bytes(entry.value),
            sizeBytes: entry.value.length,
          ),
        );
      }
    }
    final staged = stagedImages?.payload();
    if (staged != null) {
      for (final path in staged.keys) {
        final image = await _blobs.stageImage(
          entries: staged,
          archivePath: path,
          logicalPath: path,
          newlyWrittenBlobs: pendingBlobs,
          compress: false,
          precompressedQuality: attachedImageCompressionQualities[path],
        );
        final resourcePath = p.posix.join(documentDir, safeArchivePath(path));
        resourceRecords.add(
          ResourceRecord(
            id: '$folderId-res-${sha256.convert(utf8.encode(resourcePath)).toString().substring(0, 16)}',
            folderId: folderId,
            documentId: existing.id,
            name: p.posix.basename(resourcePath),
            mimeType: image.mimeType,
            relativePath: resourcePath,
            contentHash: image.hash,
            sizeBytes: image.sizeBytes,
            blobPath: image.blobPath,
            compressionQuality: image.compressionQuality,
          ),
        );
      }
    }
    final replacedBlobs = <String>[];
    try {
      await _saveExisting(
        db,
        updated,
        currentRow['content_hash']! as String,
        existing.updatedAt.millisecondsSinceEpoch,
        filesToWrite,
        resources: resourceRecords,
        replacedBlobs: replacedBlobs,
        staged: staged,
      );
    } catch (_) {
      await _blobs.releaseUnusedBlobs(db, pendingBlobs);
      rethrow;
    }
    if (replacedBlobs.isNotEmpty) {
      await _blobs.releaseUnusedBlobs(db, replacedBlobs);
    }
    final saved = existing.copyWith(
      title: title,
      content: content,
      contentFingerprint: payload.hash,
      updatedAt: now,
      createdAt: createdAt,
      editedAt: editedAt,
      origin: updated.origin,
      logicalPath: updated.logicalPath,
    );
    if (cleanupUnusedImages) {
      try {
        await _blobs.cleanupUnreferencedImages(saved, pendingContent: content);
      } on Object {
        // 清理失败不影响已保存的新内容。
      }
    }
    return saved;
  }

  Future<void> _saveExisting(
    MoyueIndexDatabase db,
    DocumentRecord document,
    String oldHash,
    int expectedUpdatedAt,
    Map<String, Uint8List> files, {
    BookRecord? book,
    PackagePayload? staged,
    List<ResourceRecord> resources = const [],
    List<String>? replacedBlobs,
  }) async {
    Future<void> commit(Future<void> Function() write) => db.updateDocument(
      document,
      expectedHash: oldHash,
      expectedUpdatedAt: expectedUpdatedAt,
      book: book,
      resources: resources,
      replacedBlobs: replacedBlobs,
      writeFile: write,
    );

    final store = _files;
    if (store is! LocalPackageFileStore) {
      return commit(() async {
        await staged?.commit(store);
        await store.writeFiles(files);
      });
    }
    final body = files.remove(document.relativePath)!;
    await saveLocalDocument(store, document, body, (publish) {
      return commit(() async {
        await staged?.commit(store);
        if (files.isNotEmpty) await store.writeFiles(files);
        await publish(oldHash);
      });
    });
  }

  Future<ReadingDocument> saveTxt({
    required String title,
    required String content,
    ReadingDocument? existing,
    String? encoding,
  }) async {
    final normalizedContent = normalizeTxtNewlines(content);
    final requested = encoding?.trim().toLowerCase();
    final existingEnc = existing?.bookEncoding?.trim().toLowerCase();
    final saveEncoding =
        (requested != null &&
            requested.isNotEmpty &&
            requested != TxtEncodingOption.auto)
        ? requested
        : (existingEnc != null &&
              existingEnc.isNotEmpty &&
              existingEnc != TxtEncodingOption.auto)
        ? existingEnc
        : TxtEncodingOption.utf8Name;
    final request = (normalizedContent, saveEncoding);
    final payload = normalizedContent.length < backgroundDocumentTextThreshold
        ? _encodeTxtPayload(request)
        : await compute(_encodeTxtPayload, request, debugLabel: 'TXT save');

    final folderId = existing?.folderId;
    final relativePath = existing?.relativePath;
    if (existing == null || folderId == null || relativePath == null) {
      final imported = await _importer.importFileInternal(
        '$title.txt',
        payload.bytes,
        contentHash: payload.hash,
        savedTxt: (
          encoding: saveEncoding,
          totalChars: normalizedContent.length,
        ),
        origin: existing == null ? DocumentOrigin.created : existing.origin,
      );
      return imported.copyWith(
        content: normalizedContent,
        contentFingerprint: payload.fingerprint,
      );
    }

    final db = await index;
    final currentRow = await db.packageDocument(folderId, existing.id);
    if (currentRow == null) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '源文档索引不存在',
      );
    }
    final now = _nextSaveTime(existing, currentRow);
    final sameDecodedText =
        existing.contentLoaded && existing.content == normalizedContent;
    final bodyEdited =
        currentRow['content_hash'] != payload.hash && !sameDecodedText;
    final editedAt = bodyEdited ? now : currentRow.documentDate('edited_at');
    final createdAt = currentRow.documentDate('created_at')!;
    final updated = DocumentRecord(
      id: existing.id,
      folderId: folderId,
      name: title,
      kind: 'txt',
      relativePath: relativePath,
      logicalPath: renamedLogicalPath(existing, title, 'txt'),
      isPrimary: currentRow['is_primary'] == 1,
      contentHash: payload.hash,
      createdAt: createdAt,
      updatedAt: now,
      editedAt: editedAt,
      origin: currentRow.documentOrigin,
      sourceUrl: currentRow['source_url'] as String?,
    );
    final existingBook = await _books.loadBookIndex(existing);
    await _saveExisting(
      db,
      updated,
      currentRow['content_hash']! as String,
      existing.updatedAt.millisecondsSinceEpoch,
      {updated.relativePath: payload.bytes},
      book: BookRecord(
        documentId: existing.id,
        author: existingBook?.author,
        description: existingBook?.description,
        coverBlobPath: existingBook?.coverBlobPath,
        encoding: saveEncoding,
        chapterCount: 0,
        totalChars: normalizedContent.length,
        fileSizeBytes: payload.bytes.length,
        tocJson: '[]',
        spineJson: '[]',
      ),
    );
    return existing.copyWith(
      title: title,
      content: normalizedContent,
      contentFingerprint: payload.fingerprint,
      updatedAt: now,
      createdAt: createdAt,
      editedAt: editedAt,
      origin: updated.origin,
      logicalPath: updated.logicalPath,
      bookEncoding: saveEncoding,
      bookTotalChars: normalizedContent.length,
      bookFileSizeBytes: payload.bytes.length,
    );
  }
}
