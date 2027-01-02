import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/core/files/document_import_policy.dart';
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/native/hash.dart';
import 'package:moyue_application/services/book/epub_book_parser.dart';
import 'package:moyue_application/services/book/txt_book_parser.dart';
import 'package:moyue_application/services/database/index_models.dart';
import 'package:moyue_application/services/database/moyue_index_database.dart';
import 'package:moyue_application/services/image_compression_service.dart';
import 'package:moyue_application/services/package_archive_codec.dart';
import 'package:moyue_application/services/package_import_task.dart';
import 'package:moyue_application/services/package_payload.dart';
import 'package:moyue_application/services/package_stream.dart';
import 'package:moyue_application/services/rss_image_batch.dart';
import 'package:moyue_application/services/storage/cas_blob_store.dart';
import 'package:moyue_application/services/storage/package_file_store_base.dart';
import 'package:moyue_application/services/storage/package_path_utils.dart';
import 'package:moyue_application/services/text_decoder.dart';
import 'package:path/path.dart' as p;

/// Text the editor has already encoded and validated. External imports still
/// detect their own encoding and build a block index when available.
typedef SavedTxtMetadata = ({String encoding, int totalChars});

typedef _ImportEntry = ({
  String sourceId,
  String archivePath,
  String logicalPath,
  DateTime? createdAt,
  DateTime? editedAt,
  DocumentOrigin? origin,
  String? sourceUrl,
});

// 导入过程中共享同一批索引记录和待写入的图片路径。
typedef _ImportTarget = ({
  String id,
  String path,
  String directory,
  List<ReadingDocument> imported,
});

typedef _PreparedImport = ({
  _ImportTarget? target,
  String batchId,
  PackagePayload entries,
  String folderId,
  String folderPath,
  String category,
  DateTime now,
  String primaryPath,
  List<DocumentRecord> documents,
  List<BookRecord> books,
  Map<String, DocumentRecord> bySource,
  List<ResourceRecord> resources,
  Set<String> newlyWrittenBlobs,
});

class PackageImportService {
  PackageImportService(
    this._files,
    this._open,
    this._blobs,
    this._imageCompressor,
  );

  final PackageFileStore _files;
  final Future<MoyueIndexDatabase> Function() _open;
  final CasBlobStore _blobs;
  final ImageCompressionService _imageCompressor;

  Future<MoyueIndexDatabase> get index => _open();

  Future<({String title, BookRecord book})> _prepareBookRecord({
    PackageImportTask? task,
    SavedTxtMetadata? savedTxt,
    required String documentId,
    required DocumentKind kind,
    required String fallbackTitle,
    required Uint8List bytes,
    required Map<String, Uint8List> filesToWrite,
    required Set<String> pendingBlobWrites,
  }) async {
    if (kind == DocumentKind.epub) {
      final parsed = await parseEpubBookBytes(
        task: task,
        bytes: bytes,
        fallbackTitle: fallbackTitle,
      );
      String? coverBlobPath;
      Uint8List? coverPreview;
      if (parsed.coverBytes != null && parsed.coverBytes!.isNotEmpty) {
        try {
          final prepared = await _blobs.prepareImageBlob(
            fileName: 'cover.${parsed.coverExtension ?? 'jpg'}',
            bytes: parsed.coverBytes!,
            compress: true,
            pendingBlobWrites: pendingBlobWrites,
          );
          coverBlobPath = prepared.blobPath;
          coverPreview = await _imageCompressor.coverPreview(
            parsed.coverBytes!,
            parsed.coverExtension ?? 'jpg',
          );
          if (prepared.needsWrite) {
            filesToWrite[prepared.blobPath] = prepared.bytes;
          }
        } on Object {
          // Ignore malformed cover image bytes; book still imports cleanly.
        }
      }
      return (
        title: parsed.title,
        book: BookRecord(
          documentId: documentId,
          author: parsed.author,
          description: parsed.description,
          coverBlobPath: coverBlobPath,
          coverPreview: coverPreview,
          epubEntries: parsed.entries,
          encoding: null,
          chapterCount: parsed.spine.length,
          totalChars: parsed.totalChars,
          fileSizeBytes: bytes.length,
          tocJson: BookTocEntry.encodeList(parsed.toc),
          spineJson: BookSpineItem.encodeList(parsed.spine),
        ),
      );
    }

    final parsed = savedTxt != null
        ? (
            encoding: savedTxt.encoding,
            totalChars: savedTxt.totalChars,
            index: null,
          )
        : bytes.length < backgroundDocumentTextThreshold
        ? prepareTxtIndex(bytes)
        : await compute(prepareTxtIndex, bytes, debugLabel: 'Index TXT');
    return (
      title: fallbackTitle,
      book: BookRecord(
        documentId: documentId,
        author: null,
        description: null,
        coverBlobPath: null,
        encoding: parsed.encoding,
        chapterCount: 0,
        totalChars: parsed.totalChars,
        fileSizeBytes: bytes.length,
        tocJson: '[]',
        spineJson: '[]',
        txtIndex: parsed.index,
      ),
    );
  }

  Future<ReadingDocument> importIntoFolder({
    PackageImportTask? task,
    required LibraryFolder folder,
    required String fileName,
    required Uint8List bytes,
    String logicalDirectory = '',
    DocumentOrigin origin = DocumentOrigin.imported,
  }) async {
    if (!isSupportedDocument(fileName)) {
      throw const DocumentFailure(
        DocumentFailureReason.unsupportedType,
        '文件夹内仅支持导入 .md、.html、.htm、.epub 或 .txt 文件',
      );
    }
    final folderRow = await (await index).folder(folder.id);
    if (folderRow == null) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '文件夹不存在',
      );
    }
    final safeName = p.posix.basename(safeArchivePath(fileName));
    final existing = await (await index).packageDocuments(folder.id);
    final now = DateTime.now();
    final documentId = '${now.microsecondsSinceEpoch}-doc';
    final relativePath = p.posix.join(
      folderRow['relative_path']! as String,
      '.documents',
      documentId,
      safeName,
    );
    final normalizedDirectory = p.posix.normalize(logicalDirectory.trim());
    if (normalizedDirectory.startsWith('../') ||
        p.posix.isAbsolute(normalizedDirectory)) {
      throw const FormatException('目标文件夹路径不安全');
    }
    final logicalPath = normalizedDirectory == '.'
        ? safeName
        : p.posix.join(normalizedDirectory, safeName);
    final kind = documentKindFor(safeName);
    var title = p.posix.basenameWithoutExtension(safeName);
    final filesToWrite = <String, Uint8List>{relativePath: bytes};
    final newlyWrittenBlobs = <String>{};
    BookRecord? bookRecord;
    if (kind.isBook) {
      final prepared = await _prepareBookRecord(
        task: task,
        documentId: documentId,
        kind: kind,
        fallbackTitle: title,
        bytes: bytes,
        filesToWrite: filesToWrite,
        pendingBlobWrites: newlyWrittenBlobs,
      );
      title = prepared.title;
      bookRecord = prepared.book;
    }
    final record = DocumentRecord(
      id: documentId,
      folderId: folder.id,
      name: title,
      kind: kind.name,
      relativePath: relativePath,
      logicalPath: logicalPath,
      isPrimary: existing.isEmpty,
      contentHash: await MoyueHash.bytes(bytes),
      createdAt: now,
      updatedAt: now,
      origin: origin,
    );
    task?.progress(ImportStage.saving);
    await (await index).insertDocument(
      document: record,
      book: bookRecord,
      writeFile: () => _files.writeFiles(filesToWrite),
    );
    return ReadingDocument(
      id: record.id,
      title: record.name,
      content: kind.isBook ? '' : decodeImportedText(bytes),
      contentLoaded: !kind.isBook,
      kind: kind,
      updatedAt: now,
      createdAt: now,
      origin: origin,
      filePath: relativePath,
      folderId: folder.id,
      relativePath: relativePath,
      logicalPath: logicalPath,
      bookAuthor: bookRecord?.author,
      bookDescription: bookRecord?.description,
      bookCoverBlobPath: bookRecord?.coverBlobPath,
      bookChapterCount: bookRecord?.chapterCount,
      bookTotalChars: bookRecord?.totalChars,
      bookEncoding: bookRecord?.encoding,
      bookFileSizeBytes: bookRecord?.fileSizeBytes,
    );
  }

  Future<ReadingDocument> importFile(
    String fileName,
    Uint8List bytes, {
    PackageImportTask? task,
  }) => importFileInternal(fileName, bytes, task: task);

  Future<_ImportTarget> _target(LibraryFolder folder, String directory) async {
    final row = await (await index).folder(folder.id);
    if (row == null || row['parent_id'] != null) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '目标文件夹不存在',
      );
    }
    final logical = normalizeLogicalDirectory(directory);
    return (
      id: folder.id,
      path: row['relative_path']! as String,
      directory: logical.isEmpty ? '' : safeArchivePath(logical),
      imported: <ReadingDocument>[],
    );
  }

  Future<ReadingDocument> importArchive(
    String fileName,
    Stream<List<int>> input, {
    String? path,
    PackageImportTask? task,
    LibraryFolder? folder,
    String logicalDirectory = '',
  }) async => _importArchive(
    fileName,
    input,
    path: path,
    task: task,
    target: folder == null ? null : await _target(folder, logicalDirectory),
  );

  Future<ReadingDocument> _importArchive(
    String fileName,
    Stream<List<int>> input, {
    String? path,
    PackageImportTask? task,
    _ImportTarget? target,
  }) async {
    if (!DocumentImportPolicy.isPackageFileName(fileName)) {
      throw const DocumentFailure(
        DocumentFailureReason.unsupportedType,
        '仅支持 .zip、.moyue 文档包',
      );
    }
    final entries = await openPackageStream(
      input,
      task: task,
      path: path,
      isMoyue: fileExtension(fileName) == 'moyue',
    );
    try {
      return await _importPayload(fileName, entries, task, target);
    } finally {
      await entries.close();
    }
  }

  Future<ReadingDocument> importFileInternal(
    String fileName,
    Uint8List bytes, {
    PackageImportTask? task,
    String? contentHash,
    String? decodedContent,
    SavedTxtMetadata? savedTxt,
    DocumentOrigin? origin = DocumentOrigin.imported,
    DateTime? editedAt,
    Map<String, Uint8List> attachedImages = const {},
    RssImageBatch? stagedImages,
    bool compressImages = true,
    Map<String, int?> attachedImageCompressionQualities = const {},
  }) => _importFile(
    fileName,
    bytes,
    task: task,
    contentHash: contentHash,
    decodedContent: decodedContent,
    savedTxt: savedTxt,
    origin: origin,
    editedAt: editedAt,
    attachedImages: attachedImages,
    stagedImages: stagedImages,
    compressImages: compressImages,
    attachedImageCompressionQualities: attachedImageCompressionQualities,
  );

  Future<ReadingDocument> _importFile(
    String fileName,
    Uint8List bytes, {
    PackageImportTask? task,
    String? contentHash,
    _ImportTarget? target,
    String? decodedContent,
    SavedTxtMetadata? savedTxt,
    DocumentOrigin? origin = DocumentOrigin.imported,
    DateTime? editedAt,
    Map<String, Uint8List> attachedImages = const {},
    RssImageBatch? stagedImages,
    bool compressImages = true,
    Map<String, int?> attachedImageCompressionQualities = const {},
  }) async {
    final extension = fileExtension(fileName);
    if (isSupportedDocument(fileName)) {
      final path = safeArchivePath(fileName);
      final entries = <String, Uint8List>{path: bytes};
      for (final entry in attachedImages.entries) {
        final safePath = safeArchivePath(entry.key);
        if (safePath == path) continue;
        entries[safePath] = entry.value;
      }
      return _importEntries(
        sourceName: fileName,
        task: task,
        entries:
            stagedImages?.payload(
              primary: path,
              body: bytes,
              hash: contentHash,
            ) ??
            PackagePayload.memory(entries, {path: ?contentHash}),
        single: true,
        attachResourcesToPrimary:
            attachedImages.isNotEmpty || stagedImages != null,
        compressImages: compressImages,
        attachedImageCompressionQualities: attachedImageCompressionQualities,
        origin: origin,
        editedAt: editedAt,
        decodedPrimaryContent: decodedContent,
        savedTxt: savedTxt,
      );
    }
    if (extension != 'zip' && extension != 'moyue') {
      throw const DocumentFailure(
        DocumentFailureReason.unsupportedType,
        '仅支持 .zip、.moyue、.md、.html、.htm、.epub 或 .txt 文件',
      );
    }
    if (bytes.length >= 2 * 1024 * 1024 && _files is LocalPackageFileStore) {
      return _importArchive(
        fileName,
        Stream.value(bytes),
        task: task,
        target: target,
      );
    }
    final decoded = await PackageArchiveCodec.decode(
      bytes,
      task: task,
      isMoyue: extension == 'moyue',
    );
    return _importPayload(
      fileName,
      PackagePayload.memory(decoded.files, decoded.hashes),
      task,
      target,
    );
  }

  Future<ReadingDocument> _importPayload(
    String fileName,
    PackagePayload entries,
    PackageImportTask? task,
    _ImportTarget? target,
  ) async {
    task?.check();
    final extension = fileExtension(fileName);
    if (extension == 'moyue') {
      return _importMoyueV2(
        sourceName: fileName,
        task: task,
        entries: entries,
        target: target,
      );
    }
    return _importEntries(
      sourceName: fileName,
      entries: entries,
      task: task,
      target: target,
      single: false,
    );
  }

  /// 已有文件夹使用独立的物理批次目录，共用目标索引，保留包内相对引用。
  Future<List<ReadingDocument>> importPackageIntoFolder({
    required LibraryFolder folder,
    PackageImportTask? task,
    required String fileName,
    required Uint8List bytes,
    String logicalDirectory = '',
  }) async {
    if (isSupportedDocument(fileName)) {
      return [
        await importIntoFolder(
          task: task,
          folder: folder,
          fileName: fileName,
          bytes: bytes,
          logicalDirectory: logicalDirectory,
        ),
      ];
    }
    final target = await _target(folder, logicalDirectory);
    await _importFile(fileName, bytes, task: task, target: target);
    return target.imported;
  }

  Future<_PreparedImport> _prepareImport({
    required String sourceName,
    SavedTxtMetadata? savedTxt,
    required PackagePayload entries,
    PackageImportTask? task,
    required List<_ImportEntry> documentEntries,
    required _ImportEntry primaryEntry,
    required bool separateDirectories,
    required _ImportTarget? target,
  }) async {
    final now = DateTime.now();
    final batchId =
        '${now.microsecondsSinceEpoch}-${sha256.convert(bytesForPackageId(sourceName, entries)).toString().substring(0, 10)}';
    final kind = documentKindFor(primaryEntry.logicalPath);
    final category = documentCategoryFor(kind);
    final folderId = target?.id ?? batchId;
    final folderPath = target == null
        ? '$category/$batchId'
        : p.posix.join(target.path, '.imports', batchId);
    final newlyWrittenBlobs = <String>{};
    final documents = <DocumentRecord>[];
    final books = <BookRecord>[];
    final bySource = <String, DocumentRecord>{};
    for (final entry in documentEntries) {
      task?.progress(
        ImportStage.documents,
        documents.length + 1,
        documentEntries.length,
      );
      final documentId = '$batchId-doc-${documents.length + 1}';
      // In .moyue different documents may share a logical path.
      final relativePath = separateDirectories
          ? p.posix.join(
              folderPath,
              '.documents',
              documentId,
              p.posix.basename(entry.logicalPath),
            )
          : '$folderPath/${entry.logicalPath}';
      final entryKind = documentKindFor(entry.logicalPath);
      final bytes = entryKind.isBook
          ? await entries.read(entry.archivePath)
          : null;
      var entryName = p.posix.basenameWithoutExtension(entry.logicalPath);
      if (bytes != null) {
        task?.check();
        final prepared = await _prepareBookRecord(
          task: task,
          savedTxt: entry == primaryEntry ? savedTxt : null,
          documentId: documentId,
          kind: entryKind,
          fallbackTitle: entryName,
          bytes: bytes,
          filesToWrite: entries.files,
          pendingBlobWrites: newlyWrittenBlobs,
        );
        entryName = prepared.title;
        books.add(prepared.book);
      }
      final record = DocumentRecord(
        id: documentId,
        folderId: folderId,
        name: entryName,
        kind: entryKind.name,
        relativePath: relativePath,
        logicalPath: p.posix.join(target?.directory ?? '', entry.logicalPath),
        isPrimary: entry == primaryEntry,
        contentHash:
            entries.hashes[entry.archivePath] ??
            await MoyueHash.bytes(
              bytes ?? await entries.read(entry.archivePath),
            ),
        createdAt: entry.createdAt ?? now,
        updatedAt: now,
        origin: entry.origin,
        editedAt: entry.editedAt,
        sourceUrl: entry.sourceUrl,
      );
      documents.add(record);
      bySource[entry.sourceId] = record;
      entries.attach(entry.archivePath, relativePath);
      if (documents.length % 64 == 0) await Future<void>.delayed(Duration.zero);
    }
    return (
      entries: entries,
      target: target,
      batchId: batchId,
      folderId: folderId,
      folderPath: folderPath,
      category: category,
      now: now,
      primaryPath: primaryEntry.archivePath,
      documents: documents,
      books: books,
      bySource: bySource,
      resources: <ResourceRecord>[],
      newlyWrittenBlobs: newlyWrittenBlobs,
    );
  }

  void _addImportResource(
    _PreparedImport batch, {
    required String? documentId,
    required String logicalPath,
    required String archivePath,
    required String mimeType,
    required String hash,
    required ResolvedImageBlob? image,
  }) {
    final document = batch.bySource[documentId];
    final relativePath = document == null
        ? p.posix.join(batch.folderPath, logicalPath)
        : p.posix.normalize(
            p.posix.join(p.posix.dirname(document.relativePath), logicalPath),
          );
    batch.resources.add(
      ResourceRecord(
        id: '${batch.batchId}-res-${batch.resources.length + 1}',
        folderId: batch.folderId,
        documentId: document?.id,
        name: p.posix.basename(logicalPath),
        mimeType: mimeType,
        relativePath: relativePath,
        contentHash: hash,
        sizeBytes: image?.sizeBytes ?? batch.entries.sizes[archivePath]!,
        blobPath: image?.blobPath,
        compressionQuality: image?.compressionQuality,
      ),
    );
    if (image == null) batch.entries.attach(archivePath, relativePath);
  }

  Future<ReadingDocument> _commitImport(
    _PreparedImport batch, {
    PackageImportTask? task,
    required String folderName,
    required bool single,
    String marker = 'imported',
    List<String> declaredFolders = const [],
    String? decodedPrimaryContent,
  }) async {
    final folder = FolderRecord(
      id: batch.folderId,
      category: batch.category,
      name: folderName,
      single: single,
      marker: marker,
      relativePath: batch.target?.path ?? batch.folderPath,
      entryCount: batch.documents.length + batch.resources.length,
      createdAt: batch.now,
      updatedAt: batch.now,
    );
    final db = await index;
    final target = batch.target;
    final primary = batch.documents.firstWhere((item) => item.isPrimary);
    final kind = documentKindFor(primary.logicalPath);
    // 文件夹导入只保留索引。直接打开的正文若未转码，可复用入库哈希。
    final loaded = target == null && !kind.isBook;
    var content = '';
    String? fingerprint;
    if (loaded) {
      if (decodedPrimaryContent != null) {
        content = decodedPrimaryContent;
        fingerprint = primary.contentHash;
      } else {
        final bytes = await batch.entries.read(batch.primaryPath);
        final decoded = decodeImportedBody(bytes);
        content = decoded.content;
        if (identical(decoded.utf8Bytes, bytes)) {
          fingerprint = primary.contentHash;
        }
      }
    }
    task?.progress(ImportStage.saving);
    var writing = false;
    try {
      await db.insertPackage(
        folder: folder,
        append: target != null,
        nestedPaths: declaredFolders.map(
          (path) => p.posix.join(target?.directory ?? '', path),
        ),
        documents: batch.documents,
        resources: batch.resources,
        books: batch.books,
        writeFiles: () async {
          writing = true;
          await batch.entries.commit(_files);
        },
      );
    } catch (_) {
      if (writing) {
        // Never remove the destination folder or a blob used by another import.
        try {
          await _files.deleteFolder(batch.folderPath);
          await _blobs.releaseUnusedBlobs(db, batch.newlyWrittenBlobs);
        } on Object {
          // Unreferenced blobs can also be reclaimed by the storage audit.
        }
      }
      rethrow;
    }

    final books = {for (final book in batch.books) book.documentId: book};
    ReadingDocument result(DocumentRecord doc) {
      final book = books[doc.id];
      return ReadingDocument(
        id: doc.id,
        title: doc.name,
        content: content,
        contentLoaded: loaded,
        contentFingerprint: fingerprint,
        kind: DocumentKind.fromStorage(doc.kind),
        updatedAt: doc.updatedAt,
        createdAt: doc.createdAt,
        origin: doc.origin,
        editedAt: doc.editedAt,
        filePath: doc.relativePath,
        folderId: folder.id,
        relativePath: doc.relativePath,
        logicalPath: doc.logicalPath,
        bookAuthor: book?.author,
        bookDescription: book?.description,
        bookCoverBlobPath: book?.coverBlobPath,
        bookChapterCount: book?.chapterCount,
        bookTotalChars: book?.totalChars,
        bookEncoding: book?.encoding,
        bookFileSizeBytes: book?.fileSizeBytes,
      );
    }

    final first = result(primary);
    if (target != null) {
      target.imported.add(first);
      for (final doc in batch.documents) {
        if (doc.id != primary.id) target.imported.add(result(doc));
      }
    }
    return first;
  }

  /// 导入 `.moyue` 格式 v2 文档包（不再兼容 v1）。
  ///
  /// v2 包内采用与本地同构的 `blobs/<sha256>.<ext>` 去重池：
  /// - 若目标 blob 已存在于本机 CAS 池，直接零拷贝复用，跳过落盘与压缩；
  /// - 若标记 `optimized: true`（已由墨阅处理），跳过二次有损压缩；
  /// - 完整恢复显式嵌套/空子目录以及每篇文档的创建/编辑时间与来源。
  Future<ReadingDocument> _importMoyueV2({
    _ImportTarget? target,
    required String sourceName,
    PackageImportTask? task,
    required PackagePayload entries,
  }) async {
    final metaBytes = entries.containsKey('meta.json')
        ? await entries.read('meta.json')
        : null;
    if (metaBytes == null) {
      throw const DocumentFailure(
        DocumentFailureReason.invalidArchive,
        '.moyue 缺少 meta.json',
      );
    }
    final Map<String, Object?> meta;
    try {
      final decoded = jsonDecode(decodeImportedText(metaBytes));
      if (decoded is! Map<String, Object?>) {
        throw const FormatException('meta.json 根节点必须为对象');
      }
      meta = decoded;
    } on Object catch (error, stack) {
      Error.throwWithStackTrace(
        DocumentFailure(
          DocumentFailureReason.invalidArchive,
          'Invalid meta.json: $error',
        ),
        stack,
      );
    }
    if (meta['format'] != 'moyue') {
      throw const DocumentFailure(
        DocumentFailureReason.invalidArchive,
        'meta.json 的 format 必须为 moyue',
      );
    }
    if (meta['format_version'] != moyueFormatVersion) {
      throw const DocumentFailure(
        DocumentFailureReason.invalidArchive,
        '暂不支持此 .moyue 格式版本，请使用新版重新导出',
      );
    }

    final declaredDocuments = meta['documents'];
    if (declaredDocuments is! List || declaredDocuments.isEmpty) {
      throw const DocumentFailure(
        DocumentFailureReason.noDocuments,
        '没有找到 Markdown 或 HTML 文件',
      );
    }
    final documentEntries = <_ImportEntry>[];
    for (var i = 0; i < declaredDocuments.length; i++) {
      final value = declaredDocuments[i];
      if (value is! Map) {
        throw const DocumentFailure(
          DocumentFailureReason.invalidArchive,
          '文档元信息格式不正确',
        );
      }
      final rawArchive = value['archive_path'];
      final rawLogical = value['logical_path'];
      if (rawArchive is! String || rawLogical is! String) {
        throw const DocumentFailure(
          DocumentFailureReason.invalidArchive,
          '文档元信息缺少 archive_path 或 logical_path',
        );
      }
      final archivePath = safeArchivePath(rawArchive);
      final logicalPath = safeArchivePath(rawLogical);
      if (!isSupportedDocument(logicalPath) ||
          !entries.containsKey(archivePath)) {
        throw DocumentFailure(
          DocumentFailureReason.invalidArchive,
          '文档元信息指向了不存在的文件：$logicalPath',
        );
      }
      final createdMs = value['created_at'];
      final editedMs = value['edited_at'];
      final originName = value['origin'];
      documentEntries.add((
        sourceId: (value['id'] as String?) ?? 'd${i + 1}',
        archivePath: archivePath,
        logicalPath: logicalPath,
        createdAt: createdMs is int
            ? DateTime.fromMillisecondsSinceEpoch(createdMs)
            : null,
        editedAt: editedMs is int
            ? DateTime.fromMillisecondsSinceEpoch(editedMs)
            : null,
        origin: switch (originName) {
          'created' => DocumentOrigin.created,
          'imported' => DocumentOrigin.imported,
          _ => DocumentOrigin.imported,
        },
        sourceUrl: value['source_url'] as String?,
      ));
    }

    final declaredPrimaryId = meta['primary_document_id'] as String?;
    var primaryEntry = documentEntries.first;
    if (declaredPrimaryId != null && declaredPrimaryId.isNotEmpty) {
      final matches = documentEntries.where(
        (entry) => entry.sourceId == declaredPrimaryId,
      );
      if (matches.isEmpty) {
        throw const DocumentFailure(
          DocumentFailureReason.invalidArchive,
          'meta.json 指定的主文档不存在',
        );
      }
      primaryEntry = matches.first;
    }

    final declaredFolders = <String>[];
    final rawFolders = meta['folders'];
    if (rawFolders is List) {
      for (final item in rawFolders) {
        if (item is! String) {
          throw const DocumentFailure(
            DocumentFailureReason.invalidArchive,
            '目录元信息格式不正确',
          );
        }
        final trimmed = item.trim();
        if (trimmed.isEmpty) continue;
        declaredFolders.add(safeArchivePath(trimmed));
      }
    }

    final declaredBlobs =
        <
          String,
          ({
            String archivePath,
            String mimeType,
            bool optimized,
            int? compressionQuality,
          })
        >{};
    final rawBlobs = meta['blobs'];
    if (rawBlobs is Map) {
      for (final entry in rawBlobs.entries) {
        final hashKey = entry.key;
        final value = entry.value;
        if (hashKey is! String || value is! Map) {
          throw const DocumentFailure(
            DocumentFailureReason.invalidArchive,
            '资源池元信息格式不正确',
          );
        }
        final rawArchive = value['archive_path'];
        if (rawArchive is! String) {
          throw const DocumentFailure(
            DocumentFailureReason.invalidArchive,
            '资源池缺少 archive_path',
          );
        }
        // Validate archive_path even when the physical blob is missing.
        final archivePath = safeArchivePath(rawArchive);
        // 缺失的可选资源仍按原规则跳过，已存在的文件必须匹配清单。
        final actualHash = entries.hashes[archivePath];
        if (actualHash != null && actualHash != hashKey) {
          throw DocumentFailure(
            DocumentFailureReason.invalidArchive,
            '资源 SHA-256 与清单不一致：$archivePath',
          );
        }
        final rawQuality = value['compression_quality'];
        final optimized =
            value['optimized'] == true ||
            (rawQuality is int && rawQuality > 0);
        final compressionQuality = rawQuality is int && rawQuality > 0
            ? rawQuality
            : (optimized ? 75 : null);
        declaredBlobs[hashKey] = (
          archivePath: archivePath,
          mimeType:
              (value['mime_type'] as String?) ?? packageMimeType(archivePath),
          optimized: optimized,
          compressionQuality: compressionQuality,
        );
      }
    }

    final declaredResources = meta['resources'];
    final resourceEntries =
        <({String logicalPath, String? documentId, String blobHash})>[];
    if (declaredResources is List) {
      for (final value in declaredResources) {
        if (value is! Map) {
          throw const DocumentFailure(
            DocumentFailureReason.invalidArchive,
            '资源元信息格式不正确',
          );
        }
        final rawPath = value['path'];
        final blobHash = value['blob'];
        if (rawPath is! String || blobHash is! String || blobHash.isEmpty) {
          throw const DocumentFailure(
            DocumentFailureReason.invalidArchive,
            '资源元信息缺少 path 或 blob 引用',
          );
        }
        // Validate logical path even when the optional blob is missing.
        final logicalPath = safeArchivePath(rawPath);
        resourceEntries.add((
          logicalPath: logicalPath,
          documentId: value['document_id'] as String?,
          blobHash: blobHash,
        ));
      }
    }

    final displayName = (meta['display_name'] as String?)?.trim();
    final folderName = displayName == null || displayName.isEmpty
        ? p.posix.basenameWithoutExtension(sourceName)
        : displayName;
    final marker = (meta['marker'] as String?) ?? 'imported';
    final single =
        meta['single'] == true ||
        (marker != 'user-folder' &&
            documentEntries.length <= 2 &&
            declaredFolders.isEmpty);
    final batch = await _prepareImport(
      sourceName: sourceName,
      entries: entries,
      task: task,
      documentEntries: documentEntries,
      primaryEntry: primaryEntry,
      separateDirectories: true,
      target: target,
    );
    final newlyWrittenBlobs = batch.newlyWrittenBlobs;

    // 同一包内多个资源引用同一 blob 时，复用同一份解析/压缩结果，零重复计算。
    final resolvedBlobs = <String, ResolvedImageBlob>{};

    var resourceIndex = 0;
    for (final entry in resourceEntries) {
      task?.progress(
        ImportStage.resources,
        ++resourceIndex,
        resourceEntries.length,
      );
      final blobInfo = declaredBlobs[entry.blobHash];
      if (blobInfo == null) continue;
      if (!entries.containsKey(blobInfo.archivePath)) continue;

      final isImage =
          isPackageImageFileName(entry.logicalPath) ||
          isPackageImageFileName(blobInfo.archivePath) ||
          blobInfo.mimeType.startsWith('image/');

      ResolvedImageBlob? resolved;
      if (isImage) {
        resolved = resolvedBlobs[entry.blobHash];
        if (resolved == null) {
          final actualHash = entries.hashes[blobInfo.archivePath]!;
          // 已优化或本地已有的图片只需要文件头即可确定扩展名。
          final prefix = await entries.read(blobInfo.archivePath, limit: 256);
          final sniffedExt =
              ImageCompressionService.sniffImageExtension(prefix) ??
              p.posix
                  .extension(blobInfo.archivePath)
                  .toLowerCase()
                  .replaceFirst('.', '');
          final directBlobPath = blobPathFor(actualHash, sniffedExt);
          final alreadyInCas =
              newlyWrittenBlobs.contains(directBlobPath) ||
              await _files.exists(directBlobPath);
          if (alreadyInCas || blobInfo.optimized) {
            if (!alreadyInCas) {
              newlyWrittenBlobs.add(directBlobPath);
              entries.attach(blobInfo.archivePath, directBlobPath);
            }
            resolved = (
              blobPath: directBlobPath,
              hash: actualHash,
              mimeType: sniffedExt.isEmpty
                  ? blobInfo.mimeType
                  : packageMimeType('image.$sniffedExt'),
              sizeBytes: entries.sizes[blobInfo.archivePath]!,
              compressionQuality: blobInfo.compressionQuality,
            );
          } else {
            resolved = await _blobs.stageImage(
              entries: entries,
              task: task,
              archivePath: blobInfo.archivePath,
              logicalPath: entry.logicalPath,
              newlyWrittenBlobs: newlyWrittenBlobs,
            );
          }
          resolvedBlobs[entry.blobHash] = resolved;
        }
      }
      _addImportResource(
        batch,
        documentId: entry.documentId,
        logicalPath: entry.logicalPath,
        archivePath: blobInfo.archivePath,
        mimeType: resolved?.mimeType ?? blobInfo.mimeType,
        hash: resolved?.hash ?? entries.hashes[blobInfo.archivePath]!,
        image: resolved,
      );
      if (batch.resources.length % 64 == 0) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    return _commitImport(
      batch,
      task: task,
      folderName: folderName,
      single: single,
      marker: declaredFolders.isNotEmpty ? 'user-folder' : marker,
      declaredFolders: declaredFolders,
    );
  }

  /// 导入普通 `.zip` 或单文件（`.md` / `.html` / `.epub` / `.txt` / RSS 离线保存）。
  Future<ReadingDocument> _importEntries({
    _ImportTarget? target,
    required String sourceName,
    PackageImportTask? task,
    required PackagePayload entries,
    required bool single,
    bool attachResourcesToPrimary = false,
    bool compressImages = true,
    Map<String, int?> attachedImageCompressionQualities = const {},
    String? decodedPrimaryContent,
    SavedTxtMetadata? savedTxt,
    DocumentOrigin? origin = DocumentOrigin.imported,
    DateTime? editedAt,
  }) async {
    final paths = entries.keys.where(isSupportedDocument).toList()..sort();
    final documentEntries = <_ImportEntry>[
      for (var i = 0; i < paths.length; i++)
        (
          archivePath: paths[i],
          logicalPath: paths[i],
          sourceId: 'document-${i + 1}',
          createdAt: null,
          editedAt: editedAt,
          origin: origin,
          sourceUrl: null,
        ),
    ];
    if (documentEntries.isEmpty) {
      throw const DocumentFailure(
        DocumentFailureReason.noDocuments,
        '没有找到支持的文档或电子书文件',
      );
    }
    final primaryEntry = documentEntries.first;

    final batch = await _prepareImport(
      sourceName: sourceName,
      entries: entries,
      task: task,
      documentEntries: documentEntries,
      primaryEntry: primaryEntry,
      separateDirectories: false,
      savedTxt: savedTxt,
      target: target,
    );
    final newlyWrittenBlobs = batch.newlyWrittenBlobs;

    final documentArchivePaths = documentEntries
        .map((entry) => entry.archivePath)
        .toSet();
    final primarySourceId = attachResourcesToPrimary
        ? primaryEntry.sourceId
        : null;
    final resourceEntries =
        <({String archivePath, String logicalPath, String? documentId})>[
          for (final path in entries.keys)
            if (!documentArchivePaths.contains(path) && path != 'meta.json')
              (
                archivePath: path,
                logicalPath: path,
                documentId: primarySourceId,
              ),
        ];
    // 扩展名影响能否压缩。仅同批次、同内容且处理条件一致时复用。
    final resolvedImages = <(String?, String, String, int?), ResolvedImageBlob>{};
    var resourceIndex = 0;
    for (final entry in resourceEntries) {
      task?.progress(
        ImportStage.resources,
        ++resourceIndex,
        resourceEntries.length,
      );
      ResolvedImageBlob? prepared;
      if (isPackageImageFileName(entry.logicalPath)) {
        final hash = entries.hashes[entry.archivePath];
        final quality = attachedImageCompressionQualities[entry.logicalPath];
        final key = (
          hash,
          fileExtension(entry.logicalPath),
          _imageCompressor.preset.name,
          quality,
        );
        prepared = resolvedImages[key];
        if (prepared == null) {
          prepared = await _blobs.stageImage(
            entries: entries,
            task: task,
            archivePath: entry.archivePath,
            logicalPath: entry.logicalPath,
            newlyWrittenBlobs: newlyWrittenBlobs,
            compress: compressImages,
            precompressedQuality: quality,
          );
          if (hash != null) resolvedImages[key] = prepared;
        }
      }
      _addImportResource(
        batch,
        documentId: entry.documentId,
        logicalPath: entry.logicalPath,
        archivePath: entry.archivePath,
        mimeType: prepared?.mimeType ?? packageMimeType(entry.logicalPath),
        hash:
            prepared?.hash ??
            entries.hashes[entry.archivePath] ??
            await MoyueHash.bytes(await entries.read(entry.archivePath)),
        image: prepared,
      );
      if (batch.resources.length % 64 == 0) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    return _commitImport(
      batch,
      task: task,
      folderName: p.posix.basenameWithoutExtension(sourceName),
      single: single || documentEntries.length <= 2,
      decodedPrimaryContent: decodedPrimaryContent,
    );
  }
}
