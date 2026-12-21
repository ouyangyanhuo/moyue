import 'dart:convert';
import 'dart:typed_data';

import 'package:moyue_application/services/package_import_task.dart';
import 'package:moyue_application/services/package_archive_codec.dart';
import 'package:moyue_application/services/package_payload.dart';
import 'package:moyue_application/services/package_stream.dart';
import 'package:moyue_application/services/document_media.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute, visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/core/files/document_import_policy.dart';
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/native/hash.dart';
import 'package:moyue_application/services/book/epub_book_parser.dart';
import 'package:moyue_application/services/book/txt_book_parser.dart';
import 'package:moyue_application/services/reader_cache_service.dart';
import 'package:moyue_application/services/database/index_models.dart';
import 'package:moyue_application/services/database/moyue_index_database.dart';
import 'package:moyue_application/services/image_compression_service.dart';
import 'package:moyue_application/services/storage/package_file_store.dart';
import 'package:moyue_application/services/storage/package_file_store_base.dart';
import 'package:moyue_application/services/text_decoder.dart';
import 'package:path/path.dart' as p;

typedef _MarkdownSavePayload = ({
  Uint8List bytes,
  String hash,
  String? importedContent,
});

_MarkdownSavePayload _prepareMarkdownSave((String, bool) request) {
  final (content, isNewDocument) = request;
  final bytes = utf8.encode(content);
  return (
    bytes: bytes,
    hash: MoyueHash.bytesSync(bytes),
    importedContent: isNewDocument ? decodeImportedText(bytes) : null,
  );
}

typedef _ImportEntry = ({
  String sourceId,
  String archivePath,
  String logicalPath,
  DateTime? createdAt,
  DateTime? editedAt,
  DocumentOrigin? origin,
  String? sourceUrl,
});

/// 批次缓存只保留最终文件的元信息，避免持有整包图片。
typedef _ResolvedImage = ({
  String blobPath,
  String hash,
  String mimeType,
  int sizeBytes,
  int? compressionQuality,
});

class MoyueExport {
  const MoyueExport({required String fileName, required Uint8List bytes})
      : this._(fileName, bytes, null);
  const MoyueExport._(this.fileName, this._bytes, this.path);
  const MoyueExport.file(this.fileName, String filePath)
      : path = filePath, _bytes = null;

  final String fileName;
  final String? path;
  final Uint8List? _bytes;
  // Compatibility for callers that explicitly request a byte buffer.
  Uint8List get bytes => _bytes ?? readExport(path!);
}

({String content, String fingerprint, String encoding}) _decodeTxtPayload(
  (Uint8List, String) request,
) {
  final (bytes, preferred) = request;
  final decoded = decodeTxtBytes(bytes, preferredEncoding: preferred);
  final text = normalizeTxtNewlines(decoded.text);
  return (
    content: text,
    fingerprint: readingContentFingerprint(text),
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
    fingerprint: encoding.trim().toLowerCase() == TxtEncodingOption.utf8Name
        ? hash
        : readingContentFingerprint(content),
  );
}

class DocumentPackageService {
  /// [store] 与 [documentsLoader] 供测试注入内存实现，
  /// 生产环境保持默认的平台存储与索引查询。
  DocumentPackageService({
    PackageFileStore? store,
    Future<List<ReadingDocument>> Function()? documentsLoader,
    http.Client? httpClient,
    ImageCompressionService? imageCompressor,
  }) : _files = store ?? createPackageFileStore(),
       // ignore: prefer_initializing_formals
       _documentsLoader = documentsLoader,
       // ignore: prefer_initializing_formals
       _httpClient = httpClient,
       _imageCompressor = imageCompressor ?? ImageCompressionService.instance;

  /// Optional test hook for intercepting remote `http://` / `https://`
  /// Markdown image fetches in widget tests without real network I/O.
  @visibleForTesting
  static http.Client? debugRemoteClientOverride;

  static const int _maxRemoteResourceBytes = 20 * 1024 * 1024;

  final PackageFileStore _files;
  final Future<List<ReadingDocument>> Function()? _documentsLoader;
  final http.Client? _httpClient;
  final ImageCompressionService _imageCompressor;
  http.Client? _ownedHttpClient;
  MoyueIndexDatabase? _index;
  late final readerCache = ReaderCacheService(() => index);
  final _txtIndexRepairs = <String, Future<BookIndexData>>{};

  /// 编辑器插入图片允许的扩展名。
  static const Set<String> imageExtensions = {
    'png',
    'jpg',
    'jpeg',
    'gif',
    'webp',
    'bmp',
    'avif',
    'heic',
    'heif',
  };

  /// 编辑器插入图片统一存放的子目录（相对文档所在目录）。
  static const String imageDirName = 'images';

  /// 全局内容寻址（CAS）图片共享池根目录。
  static const String blobDirName = 'blobs';

  /// 当前唯一支持的 `.moyue` 文档包格式主版本号。
  static const int moyueFormatVersion = 2;

  Future<MoyueIndexDatabase> get index async =>
      _index ??= MoyueIndexDatabase(await _files.databasePath());

  Future<void> close() async {
    await readerCache.flush();
    readerCache.clearMemory();
    await _index?.close();
    _index = null;
    _ownedHttpClient?.close();
    _ownedHttpClient = null;
  }

  static bool _isImageFileName(String path) {
    final ext = p.posix.extension(path).toLowerCase().replaceFirst('.', '');
    return imageExtensions.contains(ext);
  }

  static String _blobPathFor(String sha256Hex, String extension) {
    final ext = extension.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    return ext.isEmpty
        ? '$blobDirName/$sha256Hex'
        : '$blobDirName/$sha256Hex.$ext';
  }

  Future<
    ({
      Uint8List bytes,
      String extension,
      String mimeType,
      String hash,
      String blobPath,
      bool needsWrite,
      bool compressed,
      int? compressionQuality,
    })
  >
  _prepareImageBlob({
    required String fileName,
    required Uint8List bytes,
    String? sourceHash,
    bool compress = true,
    int? precompressedQuality,
    Set<String>? pendingBlobWrites,
  }) async {
    final originalExt = fileName.contains('.')
        ? fileName.split('.').last.toLowerCase()
        : 'png';
    final result = compress
        ? await _imageCompressor.compress(bytes: bytes, extension: originalExt)
        : CompressedImageResult(
            bytes: bytes,
            extension: originalExt,
            compressed: precompressedQuality != null,
            compressionQuality: precompressedQuality,
          );
    // 原图沿用解包时的摘要，重新编码后按最终字节计算 CAS 地址。
    final hash = sourceHash != null && identical(result.bytes, bytes)
        ? sourceHash
        : await MoyueHash.bytes(result.bytes);
    final blobExtension =
        ImageCompressionService.sniffImageExtension(result.bytes) ??
        result.extension;
    final blobPath = _blobPathFor(hash, blobExtension);
    final alreadyQueued = pendingBlobWrites?.contains(blobPath) ?? false;
    final needsWrite = !alreadyQueued && !(await _files.exists(blobPath));
    if (needsWrite) {
      pendingBlobWrites?.add(blobPath);
    }
    return (
      bytes: result.bytes,
      extension: result.extension,
      mimeType: _mimeType('image.$blobExtension'),
      hash: hash,
      blobPath: blobPath,
      needsWrite: needsWrite,
      compressed: result.compressed,
      compressionQuality: result.compressionQuality,
    );
  }

  /// 暂存首次出现的图片。原图直接引用解包文件，只有重新编码才写新文件。
  Future<_ResolvedImage> _stageImage({
    required PackagePayload entries,
    PackageImportTask? task,
    required String archivePath,
    required String logicalPath,
    required Set<String> newlyWrittenBlobs,
    bool compress = true,
    int? precompressedQuality,
  }) async {
    final bytes = await entries.read(archivePath);
    task?.check();
    final image = await _prepareImageBlob(
      fileName: logicalPath,
      bytes: bytes,
      sourceHash: entries.hashes[archivePath],
      compress: compress,
      precompressedQuality: precompressedQuality,
      pendingBlobWrites: newlyWrittenBlobs,
    );
    task?.check();
    if (image.needsWrite) {
      if (identical(image.bytes, bytes)) {
        entries.attach(archivePath, image.blobPath);
      } else {
        await entries.addImage(image.blobPath, image.bytes);
      }
    }
    return (
      blobPath: image.blobPath,
      hash: image.hash,
      mimeType: image.mimeType,
      sizeBytes: image.bytes.length,
      compressionQuality: image.compressionQuality,
    );
  }

  Future<void> _releaseUnusedBlobs(
    MoyueIndexDatabase db,
    Iterable<String> candidateBlobPaths,
  ) async {
    for (final blobPath in candidateBlobPaths.toSet()) {
      if (blobPath.isEmpty) continue;
      try {
        if (!await db.isBlobReferenced(blobPath)) {
          await _files.deleteFile(blobPath);
        }
      } on Object {
        // 孤儿 blob 清理失败不阻断主操作，可由后续 sweepOrphanBlobs 兜底回收。
      }
    }
  }

  Future<Uint8List> _readResourceRowBytes(Map<String, Object?> row) async {
    final blobPath = row['blob_path'] as String?;
    if (blobPath != null && blobPath.isNotEmpty) {
      try {
        return await _files.readBytes(blobPath);
      } on Object {
        // 兼容异常场景下回退按逻辑路径读取。
      }
    }
    return _files.readBytes(row['relative_path']! as String);
  }

  /// 扫描 `blobs/` 共享池，删除不再被任何文档资源引用的孤儿文件。
  Future<int> sweepOrphanBlobs() async {
    final stored = await _files.listFiles(blobDirName);
    if (stored.isEmpty) return 0;
    final db = await index;
    final referenced = await db.referencedBlobPaths();
    var removed = 0;
    for (final path in stored) {
      if (referenced.contains(path)) continue;
      try {
        await _files.deleteFile(path);
        removed++;
      } on Object {
        // 单个文件删除失败不中断其余清理。
      }
    }
    return removed;
  }

  /// 把编辑器选中的图片经压缩与全局内容哈希去重后存入 CAS 池，
  /// 返回可直接用于 Markdown 的相对链接（如 `images/xxx.webp`）。
  /// 文档缺少目录信息（folderId / relativePath）时返回 null。
  Future<String?> saveImageResource({
    required ReadingDocument document,
    required String fileName,
    required Uint8List bytes,
  }) async {
    final documentPath = document.relativePath;
    final folderId = document.folderId;
    if (documentPath == null || folderId == null) return null;
    final extension = fileName.contains('.')
        ? fileName.split('.').last.toLowerCase()
        : 'png';
    if (!imageExtensions.contains(extension)) return null;
    final prepared = await _prepareImageBlob(
      fileName: fileName,
      bytes: bytes,
    );
    final baseName = fileName
        .split('.')
        .first
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final finalExtension = prepared.extension;
    final name = baseName.isEmpty
        ? 'img_$stamp.$finalExtension'
        : 'img_${stamp}_$baseName.$finalExtension';
    final documentDir = p.posix.dirname(documentPath);
    final resourcePath = p.posix.join(documentDir, imageDirName, name);
    try {
      final db = await index;
      if (prepared.needsWrite) {
        await _files.writeFiles({prepared.blobPath: prepared.bytes});
      }
      final replacedBlob = await db.upsertResource(
        ResourceRecord(
          id: '$folderId-res-${sha256.convert(utf8.encode(resourcePath)).toString().substring(0, 16)}',
          folderId: folderId,
          documentId: document.id,
          name: name,
          mimeType: prepared.mimeType,
          relativePath: resourcePath,
          contentHash: prepared.hash,
          sizeBytes: prepared.bytes.length,
          blobPath: prepared.blobPath,
          compressionQuality: prepared.compressionQuality,
        ),
      );
      if (replacedBlob != null) {
        await _releaseUnusedBlobs(db, [replacedBlob]);
      }
    } on Object {
      // 索引暂不可用时平滑回退到文档旁 images/ 目录，确保编辑器图片不丢失。
      await _files.writeFiles({resourcePath: prepared.bytes});
    }
    return '$imageDirName/$name';
  }

  /// 清理文档所在目录 images/ 下未被引用的图片（同时覆盖传统目录文件与 CAS 索引资源）。
  ///
  /// 「被引用」以同一目录内所有文档（Markdown/HTML）的图片链接为准，
  /// 避免误删同文件夹其他文档正在使用的资源。[pendingContent] 是编辑器
  /// 中尚未落盘的正文快照：退出编辑器时若未保存，磁盘正文还不含新插入
  /// 的链接，必须把它并入引用判定，否则刚插入的图片会被误删。
  /// 返回删除的资源数。
  Future<int> cleanupUnreferencedImages(
    ReadingDocument document, {
    String? pendingContent,
  }) async {
    final documentPath = document.relativePath;
    final folderId = document.folderId;
    if (documentPath == null || folderId == null) return 0;
    final documentDir = p.posix.dirname(documentPath);
    final imagesDir = p.posix.join(documentDir, imageDirName);

    final referenced = <String>{};
    if (pendingContent != null) {
      referenced.addAll(extractImageReferences(pendingContent));
    }
    final siblings =
        await (_documentsLoader?.call() ??
            _loadImageCleanupSiblings(folderId, documentDir));
    for (final sibling in siblings) {
      final siblingPath = sibling.relativePath;
      if (siblingPath == null) continue;
      if (p.posix.dirname(siblingPath) != documentDir) continue;
      referenced.addAll(extractImageReferences(sibling.content));
    }

    final deletedLogicalPaths = <String>{};
    final candidateBlobs = <String>[];
    MoyueIndexDatabase? db;
    try {
      db = await index;
    } on Object {
      db = null;
    }

    final stored = await _files.listFiles(imagesDir);
    for (final path in stored) {
      if (!_isImageFileName(path)) continue;
      final link = '$imageDirName/${p.posix.basename(path)}';
      if (referenced.contains(link)) continue;
      await _files.deleteFile(path);
      deletedLogicalPaths.add(path);
      if (db != null) {
        try {
          final removedBlob = await db.deleteResourceByRelativePath(path);
          if (removedBlob != null) candidateBlobs.add(removedBlob);
        } on Object {
          db = null;
        }
      }
    }

    if (db != null) {
      try {
        final indexedRows = await db.packageResources(folderId);
        for (final row in indexedRows) {
          final relativePath = row['relative_path']! as String;
          if (p.posix.dirname(relativePath) != imagesDir) continue;
          if (!_isImageFileName(relativePath)) continue;
          final link = '$imageDirName/${p.posix.basename(relativePath)}';
          if (referenced.contains(link)) continue;
          final removedBlob = await db.deleteResourceByRelativePath(
            relativePath,
          );
          if (removedBlob != null) candidateBlobs.add(removedBlob);
          if (deletedLogicalPaths.add(relativePath)) {
            try {
              await _files.deleteFile(relativePath);
            } on Object {
              // CAS 资源在 imagesDir 下无物理副本，忽略即可。
            }
          }
        }
        if (candidateBlobs.isNotEmpty) {
          await _releaseUnusedBlobs(db, candidateBlobs);
        }
      } on Object {
        // 测试环境或索引暂不可用时，已完成目录内物理文件的清理。
      }
    }
    return deletedLogicalPaths.length;
  }

  Future<List<ReadingDocument>> _loadImageCleanupSiblings(
    String folderId,
    String documentDir,
  ) async {
    final rows = await (await index).packageDocuments(folderId);
    final siblings = <ReadingDocument>[];
    for (final row in rows) {
      final path = row['relative_path']! as String;
      if (p.posix.dirname(path) != documentDir) continue;
      final kind = DocumentKind.fromStorage(row['kind']);
      if (kind.isBook) continue;
      // If a sibling cannot be read, abort cleanup instead of risking its images.
      siblings.add(
        ReadingDocument(
          id: row['id']! as String,
          title: row['name']! as String,
          content: decodeImportedText(await _files.readBytes(path)),
          kind: kind,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            row['updated_at']! as int,
          ),
          relativePath: path,
        ),
      );
    }
    return siblings;
  }

  /// 从 Markdown / HTML 文本中提取本地图片引用，
  /// 归一化为相对文档目录的链接（忽略网络与 data: URI）。
  @visibleForTesting
  static Set<String> extractImageReferences(String content) {
    final references = <String>{};
    void addMatch(String raw) {
      var link = raw.trim();
      if (link.isEmpty || link.contains('://')) return;
      final uri = Uri.tryParse(link);
      if (uri == null || uri.hasScheme) return;
      link = uri.path;
      if (link.startsWith('./')) link = link.substring(2);
      if (link.isEmpty || link.startsWith('/')) return;
      try {
        references.add(Uri.decodeComponent(link));
      } on FormatException {
        // Ignore malformed optional links during cleanup and export.
      }
    }

    final markdown = RegExp(r'!\[[^\]]*\]\(\s*<?([^)<>\s]+)>?\s*');
    for (final match in markdown.allMatches(content)) {
      addMatch(match.group(1)!);
    }
    final html = RegExp(
      r"""<img[^>]+src\s*=\s*["']([^"']+)["']""",
      caseSensitive: false,
    );
    for (final match in html.allMatches(content)) {
      addMatch(match.group(1)!);
    }
    final posters = RegExp(
      r'''<video\b[^>]*?\sposter\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s>]+))''',
      caseSensitive: false,
    );
    for (final match in posters.allMatches(content)) {
      addMatch(match[1] ?? match[2] ?? match[3]!);
    }
    return references;
  }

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
        (await loadBookIndex(document))?.encoding ??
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
    final existingBook = await loadBookIndex(document);
    await (await index).upsertBook(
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
    );
    return decoded.copyWith(bookEncoding: persistedEncoding);
  }

  // Opening the library initializes the index. Cache maintenance should not
  // create a new library/database when storage is unavailable.
  Future<void> clearBookCaches() async {
    readerCache.clearMemory();
    await _index?.clearPageCache();
  }

  Future<String?> localBookPath(ReadingDocument document) async {
    final store = _files;
    final path = document.relativePath;
    if (store is! LocalPackageFileStore || path == null) return null;
    return store.resolveLocalFile(path);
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
      hasTxtChapters: row['has_txt_chapters'] == 1,
      contentHash: row['content_hash'] as String?,
      indexedEpub: row['indexed_epub'] == 1,
    );
  }

  Future<BookIndexData> loadTxtReaderIndex(
    ReadingDocument document, {
    String? encoding,
  }) async {
    final existing = await loadBookIndex(document);
    if (encoding != null) return _indexTxt(document, existing, encoding);
    if (existing?.hasTxtChapters == true && existing!.spine.isNotEmpty) {
      return existing;
    }
    return _txtIndexRepairs.putIfAbsent(document.id, () async {
      try {
        return await _indexTxt(
          document,
          existing,
          existing?.encoding ?? document.bookEncoding ?? TxtEncodingOption.auto,
        );
      } finally {
        _txtIndexRepairs.remove(document.id);
      }
    });
  }

  Future<BookIndexData> _indexTxt(
    ReadingDocument document,
    BookIndexData? existing,
    String encoding,
  ) async {
    final original = await readDocumentBytes(document);
    final parsed = await parseTxtBookBytes(
      bytes: original,
      fallbackTitle: document.title,
      preferredEncoding: encoding,
    );
    final prepared = BookIndexData(
      documentId: document.id,
      author: existing?.author,
      description: existing?.description,
      coverBlobPath: existing?.coverBlobPath,
      encoding: parsed.encoding,
      chapterCount: parsed.spine.length,
      totalChars: parsed.totalChars,
      fileSizeBytes: original.length,
      toc: parsed.toc,
      spine: parsed.spine,
      hasTxtChapters: true,
    );
    await saveBookIndex(prepared, txtChapters: parsed.chapterTexts);
    return prepared;
  }

  Future<String> readTxtChapter(
    String documentId,
    int chapterIndex,
    String encoding,
  ) async {
    final content = await (await index).readTxtChapter(
      documentId,
      chapterIndex,
      encoding,
    );
    if (content == null) throw StateError('TXT chapter index is unavailable');
    return content;
  }

  Future<void> saveBookIndex(
    BookIndexData data, {
    List<String> txtChapters = const [],
  }) async {
    await (await index).upsertBook(
      BookRecord(
        documentId: data.documentId,
        author: data.author,
        description: data.description,
        coverBlobPath: data.coverBlobPath,
        encoding: data.encoding,
        chapterCount: data.chapterCount,
        totalChars: data.totalChars,
        fileSizeBytes: data.fileSizeBytes,
        tocJson: BookTocEntry.encodeList(data.toc),
        spineJson: BookSpineItem.encodeList(data.spine),
        txtChapters: txtChapters,
      ),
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

  Future<({String title, BookRecord book})> _prepareBookRecord({
    required String documentId,
    required DocumentKind kind,
    required String fallbackTitle,
    required Uint8List bytes,
    required Map<String, Uint8List> filesToWrite,
    required Set<String> pendingBlobWrites,
  }) async {
    if (kind == DocumentKind.epub) {
      final parsed = await parseEpubBookBytes(
        bytes: bytes,
        fallbackTitle: fallbackTitle,
      );
      String? coverBlobPath;
      Uint8List? coverPreview;
      if (parsed.coverBytes != null && parsed.coverBytes!.isNotEmpty) {
        try {
          final prepared = await _prepareImageBlob(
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

    final parsed = await parseTxtBookBytes(
      bytes: bytes,
      fallbackTitle: fallbackTitle,
    );
    return (
      title: parsed.title,
      book: BookRecord(
        documentId: documentId,
        author: null,
        description: null,
        coverBlobPath: null,
        encoding: parsed.encoding,
        chapterCount: parsed.spine.length,
        totalChars: parsed.totalChars,
        fileSizeBytes: bytes.length,
        tocJson: BookTocEntry.encodeList(parsed.toc),
        spineJson: BookSpineItem.encodeList(parsed.spine),
        txtChapters: parsed.chapterTexts,
      ),
    );
  }

  Future<List<ReadingDocument>> loadDocuments({
    bool includeContent = true,
  }) async => _loadIndexedDocuments(
    await (await index).primaryDocuments(),
    includeContent: includeContent,
  );

  Future<List<ReadingDocument>> _loadIndexedDocuments(
    List<Map<String, Object?>> rows, {
    required bool includeContent,
    Map<String, Object?>? folder,
  }) async {
    final documents = <ReadingDocument>[];
    for (final row in rows) {
      final relativePath = row['relative_path']! as String;
      final kind = DocumentKind.fromStorage(row['kind']);
      final loadContent = includeContent && !kind.isBook;
      try {
        documents.add(
          ReadingDocument(
            id: row['id']! as String,
            title: row['name']! as String,
            content: loadContent
                ? decodeImportedText(await _files.readBytes(relativePath))
                : '',
            contentLoaded: loadContent,
            createdAt: row.documentDate('created_at'),
            editedAt: row.documentDate('edited_at'),
            origin: row.documentOrigin,
            kind: kind,
            updatedAt: DateTime.fromMillisecondsSinceEpoch(
              row['updated_at']! as int,
            ),
            sourceLabel: folder != null
                ? '文件夹'
                : row['single'] == 1 ? '本地文件' : '文档包',
            filePath: relativePath,
            folderId: row['folder_id']! as String,
            relativePath: relativePath,
            logicalPath: _logicalPath(
              row,
              folderPath: folder == null
                  ? row['folder_path']! as String
                  : folder['relative_path']! as String,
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
        // A missing file is isolated to its package and must not crash startup.
      }
    }
    return documents;
  }

  Future<List<LibraryFolder>> loadFolders({bool includeContent = true}) async {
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
      final documents = await _loadIndexedDocuments(
        documentsByFolder[folderId] ?? const [],
        includeContent: includeContent,
        folder: folderRow,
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

  Future<void> reorderRootFolders(List<String> orderedFolderIds) async {
    await (await index).updateRootFolderSortOrder(orderedFolderIds);
  }

  Future<void> reorderDocuments(List<String> orderedDocumentIds) async {
    await (await index).updateDocumentSortOrder(orderedDocumentIds);
  }

  Future<void> reorderSubfolders({
    required LibraryFolder rootFolder,
    required List<String> orderedSubfolderPaths,
  }) async {
    await (await index).updateSubfolderSortOrder(
      rootId: rootFolder.id,
      orderedSubfolderPaths: orderedSubfolderPaths,
      updatedAt: DateTime.now(),
    );
  }

  Future<void> createFolder(String name) async {
    final now = DateTime.now();
    final id = '${now.microsecondsSinceEpoch}-folder';
    final relativePath = 'markdown/$id';
    await (await index).insertPackage(
      folder: FolderRecord(
        id: id,
        category: 'markdown',
        name: name,
        single: false,
        marker: 'user-folder',
        relativePath: relativePath,
        entryCount: 0,
        createdAt: now,
        updatedAt: now,
      ),
      documents: const [],
      resources: const [],
      writeFiles: () => _files.createFolder(relativePath),
    );
  }

  /// 在一个首页根文件夹内创建可独立存在的空子目录。
  Future<String> createSubfolder({
    required LibraryFolder rootFolder,
    required String parentPath,
    required String name,
  }) async {
    final safeName = name.trim();
    if (safeName.isEmpty || safeName == '.' || safeName == '..') {
      throw const FormatException('文件夹名称不能为空');
    }
    if (safeName.contains('/') || safeName.contains('\\')) {
      throw const FormatException('文件夹名称不能包含路径分隔符');
    }
    final db = await index;
    final rootRow = await db.folder(rootFolder.id);
    if (rootRow == null || rootRow['parent_id'] != null) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '根文件夹不存在',
      );
    }
    final normalizedParent = p.posix.normalize(parentPath.trim());
    final parentLogicalPath = normalizedParent == '.' ? '' : normalizedParent;
    if (parentLogicalPath.startsWith('../') ||
        p.posix.isAbsolute(parentLogicalPath)) {
      throw const FormatException('父文件夹路径不安全');
    }
    final parentId = await _ensureNestedFolderPath(
      db: db,
      rootRow: rootRow,
      logicalPath: parentLogicalPath,
    );
    if (await db.siblingFolderExists(parentId, safeName)) {
      throw const DocumentFailure(
        DocumentFailureReason.duplicateFolder,
        '同一目录下已存在同名文件夹',
      );
    }

    final now = DateTime.now();
    final id = '${now.microsecondsSinceEpoch}-subfolder';
    final logicalPath = parentLogicalPath.isEmpty
        ? safeName
        : p.posix.join(parentLogicalPath, safeName);
    final impliedByDocument = rootFolder.documents.any((document) {
      final path = document.logicalPath;
      return path != null && p.posix.isWithin(logicalPath, path);
    });
    if (impliedByDocument) {
      throw const DocumentFailure(
        DocumentFailureReason.duplicateFolder,
        '同一目录下已存在同名文件夹',
      );
    }
    final relativePath = p.posix.join(
      rootRow['relative_path']! as String,
      '.folders',
      id,
    );
    await db.insertPackage(
      folder: FolderRecord(
        id: id,
        category: rootRow['category']! as String,
        name: safeName,
        single: false,
        marker: 'nested-folder',
        relativePath: relativePath,
        entryCount: 0,
        createdAt: now,
        updatedAt: now,
        parentId: parentId,
        logicalPath: logicalPath,
      ),
      documents: const [],
      resources: const [],
      writeFiles: () => _files.createFolder(relativePath),
    );
    return logicalPath;
  }

  Future<ReadingDocument> importIntoFolder({
    required LibraryFolder folder,
    required String fileName,
    required Uint8List bytes,
    String logicalDirectory = '',
    DocumentOrigin origin = DocumentOrigin.imported,
  }) async {
    if (!_isDocument(fileName)) {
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
    final safeName = p.posix.basename(_safeArchivePath(fileName));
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
    final kind = _kindFor(safeName);
    var title = p.posix.basenameWithoutExtension(safeName);
    final filesToWrite = <String, Uint8List>{relativePath: bytes};
    final newlyWrittenBlobs = <String>{};
    BookRecord? bookRecord;
    if (kind.isBook) {
      final prepared = await _prepareBookRecord(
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
      sourceLabel: '文件夹',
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
  }) => _importFile(fileName, bytes, task: task);

  Future<ReadingDocument> importArchive(
    String fileName,
    Stream<List<int>> input, {
    String? path,
    PackageImportTask? task,
  }) async {
    if (!DocumentImportPolicy.isPackageFileName(fileName)) {
      throw const DocumentFailure(
        DocumentFailureReason.unsupportedType, '仅支持 .zip、.moyue 文档包',
      );
    }
    final entries = await openPackageStream(
      input,
      task: task,
      path: path,
      isMoyue: _extension(fileName) == 'moyue',
    );
    try {
      return await _importPayload(fileName, entries, task);
    } finally {
      await entries.close();
    }
  }

  Future<ReadingDocument> _importFile(
    String fileName,
    Uint8List bytes, {
    PackageImportTask? task,
    String? contentHash,
    String? decodedContent,
    DocumentOrigin? origin = DocumentOrigin.imported,
    DateTime? editedAt,
    Map<String, Uint8List> attachedImages = const {},
    bool compressImages = true,
    Map<String, int?> attachedImageCompressionQualities = const {},
  }) async {
    final extension = _extension(fileName);
    if (_isDocument(fileName)) {
      final path = _safeArchivePath(fileName);
      final entries = <String, Uint8List>{path: bytes};
      for (final entry in attachedImages.entries) {
        final safePath = _safeArchivePath(entry.key);
        if (safePath == path) continue;
        entries[safePath] = entry.value;
      }
      return _importEntries(
        sourceName: fileName,
        entries: PackagePayload.memory(entries),
        single: true,
        attachResourcesToPrimary: attachedImages.isNotEmpty,
        compressImages: compressImages,
        attachedImageCompressionQualities: attachedImageCompressionQualities,
        origin: origin,
        editedAt: editedAt,
        contentHashes: contentHash == null ? const {} : {path: contentHash},
        decodedPrimaryContent: decodedContent,
      );
    }
    if (extension != 'zip' && extension != 'moyue') {
      throw const DocumentFailure(
        DocumentFailureReason.unsupportedType,
        '仅支持 .zip、.moyue、.md、.html、.htm、.epub 或 .txt 文件',
      );
    }
    if (bytes.length >= 2 * 1024 * 1024 && _files is LocalPackageFileStore) {
      return importArchive(fileName, Stream.value(bytes), task: task);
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
    );
  }

  Future<ReadingDocument> _importPayload(
    String fileName,
    PackagePayload entries,
    PackageImportTask? task,
  ) async {
    task?.check();
    final extension = _extension(fileName);
    if (extension == 'moyue') {
      return _importMoyueV2(
        sourceName: fileName,
        task: task,
        entries: entries,
        contentHashes: entries.hashes,
      );
    }
    return _importEntries(
      sourceName: fileName,
      entries: entries,
      task: task,
      contentHashes: entries.hashes,
      single: false,
    );
  }

  /// 将单文件或文档包导入已有文件夹。文档包先按常规导入规则完成校验与
  /// 索引，再把其中的每份文档移动进目标文件夹，从而复用同一套资源搬运
  /// 与事务逻辑，并保留压缩包内的相对目录结构。
  Future<List<ReadingDocument>> importPackageIntoFolder({
    required LibraryFolder folder,
    PackageImportTask? task,
    required String fileName,
    required Uint8List bytes,
    String logicalDirectory = '',
  }) async {
    if (_isDocument(fileName)) {
      return [
        await importIntoFolder(
          folder: folder,
          fileName: fileName,
          bytes: bytes,
          logicalDirectory: logicalDirectory,
        ),
      ];
    }
    final primary = await importFile(fileName, bytes, task: task);
    return moveImportedPackage(primary, folder, logicalDirectory, task: task);
  }

  Future<List<ReadingDocument>> moveImportedPackage(
    ReadingDocument importedPrimary,
    LibraryFolder folder,
    String logicalDirectory, {
    PackageImportTask? task,
  }) async {
    task?.progress(ImportStage.moving);
    final sourceFolderId = importedPrimary.folderId;
    if (sourceFolderId == null) {
      throw StateError('文档包已导入，但无法读取它的文件夹索引');
    }
    final db = await index;
    final sourceFolderRow = await db.folder(sourceFolderId);
    if (sourceFolderRow == null) {
      throw StateError('文档包已导入，但无法读取它的文件夹索引');
    }
    final sourceDocuments = <ReadingDocument>[];
    for (final row in await db.packageDocuments(sourceFolderId)) {
      final relativePath = row['relative_path']! as String;
      final kind = DocumentKind.fromStorage(row['kind']);
      sourceDocuments.add(
        ReadingDocument(
          id: row['id']! as String,
          title: row['name']! as String,
          content: kind.isBook
              ? ''
              : decodeImportedText(await _files.readBytes(relativePath)),
          contentLoaded: !kind.isBook,
          kind: kind,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            row['updated_at']! as int,
          ),
          sourceLabel: '文档包',
          filePath: relativePath,
          folderId: sourceFolderId,
          relativePath: relativePath,
          logicalPath: _logicalPath(
            row,
            folderPath: sourceFolderRow['relative_path']! as String,
          ),
        ),
      );
    }
    final normalizedDirectory = p.posix.normalize(logicalDirectory.trim());
    if (normalizedDirectory.startsWith('../') ||
        p.posix.isAbsolute(normalizedDirectory)) {
      throw const FormatException('目标文件夹路径不安全');
    }
    final moved = <ReadingDocument>[];
    for (final document in sourceDocuments) {
      task?.progress(
        ImportStage.moving,
        moved.length + 1,
        sourceDocuments.length,
      );
      final sourceLogicalPath =
          document.logicalPath ??
          '${document.title}.${document.kind.extension}';
      final targetLogicalPath = normalizedDirectory == '.'
          ? sourceLogicalPath
          : p.posix.join(normalizedDirectory, sourceLogicalPath);
      moved.add(
        await moveDocument(
          document: document,
          target: folder,
          targetLogicalPath: targetLogicalPath,
        ),
      );
    }
    return moved;
  }

  Future<
    ({
      List<DocumentRecord> documents,
      List<BookRecord> books,
      Map<String, DocumentRecord> bySource,
    })
  > _prepareDocuments({
    required PackagePayload entries,
    PackageImportTask? task,
    required List<_ImportEntry> documentEntries,
    required _ImportEntry primaryEntry,
    required String folderId,
    required String folderPath,
    required DateTime now,
    required Map<String, String> contentHashes,
    required Set<String> newlyWrittenBlobs,
    required bool separateDirectories,
  }) async {
    final documents = <DocumentRecord>[];
    final books = <BookRecord>[];
    final bySource = <String, DocumentRecord>{};
    for (final entry in documentEntries) {
      task?.progress(
        ImportStage.documents,
        documents.length + 1,
        documentEntries.length,
      );
      final documentId = '$folderId-doc-${documents.length + 1}';
      // In .moyue different documents may share a logical path.
      final relativePath = separateDirectories
          ? p.posix.join(
              folderPath,
              '.documents',
              documentId,
              p.posix.basename(entry.logicalPath),
            )
          : '$folderPath/${entry.logicalPath}';
      final entryKind = _kindFor(entry.logicalPath);
      final bytes = entryKind.isBook
          ? await entries.read(entry.archivePath)
          : null;
      var entryName = p.posix.basenameWithoutExtension(entry.logicalPath);
      if (bytes != null) {
        task?.check();
        final prepared = await _prepareBookRecord(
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
        logicalPath: entry.logicalPath,
        isPrimary: entry == primaryEntry,
        contentHash:
            contentHashes[entry.archivePath] ??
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
    return (documents: documents, books: books, bySource: bySource);
  }

  Future<ReadingDocument> _commitImport({
    required FolderRecord folder,
    PackageImportTask? task,
    required PackagePayload entries,
    required List<DocumentRecord> documents,
    required List<ResourceRecord> resources,
    required List<BookRecord> books,
    required Set<String> newlyWrittenBlobs,
    required String primaryPath,
    required String sourceLabel,
    List<String> declaredFolders = const [],
    String? decodedPrimaryContent,
  }) async {
    final db = await index;
    // 从这里起由数据库事务完成写入或回滚，不再接受取消。
    task?.progress(ImportStage.saving);
    await db.insertPackage(
      folder: folder,
      documents: documents,
      resources: resources,
      books: books,
      writeFiles: () async {
        try {
          await entries.commit(_files);
        } on Object {
          await _files.deleteFolder(folder.relativePath);
          for (final blobPath in newlyWrittenBlobs) {
            try {
              await _files.deleteFile(blobPath);
            } on Object {
              // 忽略单个回滚清理失败。
            }
          }
          rethrow;
        }
      },
    );

    if (declaredFolders.isNotEmpty) {
      final rootRow = await db.folder(folder.id);
      if (rootRow != null) {
        for (final subPath in declaredFolders) {
          await _ensureNestedFolderPath(
            db: db,
            rootRow: rootRow,
            logicalPath: subPath,
          );
        }
      }
    }

    final primary = documents.firstWhere((item) => item.isPrimary);
    final primaryBook = books
        .where((book) => book.documentId == primary.id)
        .firstOrNull;
    final kind = _kindFor(primary.logicalPath);
    return ReadingDocument(
      id: primary.id,
      title: primary.name,
      content: kind.isBook
          ? ''
          : (decodedPrimaryContent ??
                decodeImportedText(await entries.read(primaryPath))),
      contentLoaded: !kind.isBook,
      kind: kind,
      updatedAt: primary.updatedAt,
      createdAt: primary.createdAt,
      origin: primary.origin,
      editedAt: primary.editedAt,
      sourceLabel: sourceLabel,
      filePath: primary.relativePath,
      folderId: folder.id,
      relativePath: primary.relativePath,
      logicalPath: primary.logicalPath,
      bookAuthor: primaryBook?.author,
      bookDescription: primaryBook?.description,
      bookCoverBlobPath: primaryBook?.coverBlobPath,
      bookChapterCount: primaryBook?.chapterCount,
      bookTotalChars: primaryBook?.totalChars,
      bookEncoding: primaryBook?.encoding,
      bookFileSizeBytes: primaryBook?.fileSizeBytes,
    );
  }

  /// 导入 `.moyue` 格式 v2 文档包（不再兼容 v1）。
  ///
  /// v2 包内采用与本地同构的 `blobs/<sha256>.<ext>` 去重池：
  /// - 若目标 blob 已存在于本机 CAS 池，直接零拷贝复用，跳过落盘与压缩；
  /// - 若标记 `optimized: true`（已由墨阅处理），跳过二次有损压缩；
  /// - 完整恢复显式嵌套/空子目录以及每篇文档的创建/编辑时间与来源。
  Future<ReadingDocument> _importMoyueV2({
    required String sourceName,
    PackageImportTask? task,
    required PackagePayload entries,
    required Map<String, String> contentHashes,
  }) async {
    final metaBytes = entries.containsKey('meta.json') ? await entries.read('meta.json') : null;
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
      final archivePath = _safeArchivePath(rawArchive);
      final logicalPath = _safeArchivePath(rawLogical);
      if (!_isDocument(logicalPath) || !entries.containsKey(archivePath)) {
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
        declaredFolders.add(_safeArchivePath(trimmed));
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
        final archivePath = _safeArchivePath(rawArchive);
        // 缺失的可选资源仍按原规则跳过，已存在的文件必须匹配清单。
        final actualHash = contentHashes[archivePath];
        if (actualHash != null && actualHash != hashKey) {
          throw DocumentFailure(
            DocumentFailureReason.invalidArchive,
            '资源 SHA-256 与清单不一致：$archivePath',
          );
        }
        final rawQuality = value['compression_quality'];
        final optimized = value['optimized'] == true ||
            (rawQuality is int && rawQuality > 0);
        final compressionQuality = rawQuality is int && rawQuality > 0
            ? rawQuality
            : (optimized ? 75 : null);
        declaredBlobs[hashKey] = (
          archivePath: archivePath,
          mimeType: (value['mime_type'] as String?) ?? _mimeType(archivePath),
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
        final logicalPath = _safeArchivePath(rawPath);
        resourceEntries.add((
          logicalPath: logicalPath,
          documentId: value['document_id'] as String?,
          blobHash: blobHash,
        ));
      }
    }

    final now = DateTime.now();
    final folderId =
        '${now.microsecondsSinceEpoch}-${sha256.convert(bytesForId(sourceName, entries)).toString().substring(0, 10)}';
    final kind = _kindFor(primaryEntry.logicalPath);
    final category = _categoryFor(kind);
    final folderPath = '$category/$folderId';
    final displayName = (meta['display_name'] as String?)?.trim();
    final folderName = displayName == null || displayName.isEmpty
        ? p.posix.basenameWithoutExtension(sourceName)
        : displayName;
    final marker = (meta['marker'] as String?) ?? 'imported';
    final singleFlag = meta['single'] == true;

    final resources = <ResourceRecord>[];
    final newlyWrittenBlobs = <String>{};
    final (:documents, :books, :bySource) = await _prepareDocuments(
      entries: entries,
      task: task,
      documentEntries: documentEntries,
      primaryEntry: primaryEntry,
      folderId: folderId,
      folderPath: folderPath,
      now: now,
      contentHashes: contentHashes,
      newlyWrittenBlobs: newlyWrittenBlobs,
      separateDirectories: true,
    );

    // 同一包内多个资源引用同一 blob 时，复用同一份解析/压缩结果，零重复计算。
    final resolvedBlobs = <String, _ResolvedImage>{};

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

      final attachedDocument = entry.documentId == null
          ? null
          : bySource[entry.documentId];
      final relativePath = attachedDocument == null
          ? p.posix.join(folderPath, entry.logicalPath)
          : p.posix.normalize(
              p.posix.join(
                p.posix.dirname(attachedDocument.relativePath),
                entry.logicalPath,
              ),
            );
      final isImage =
          _isImageFileName(entry.logicalPath) ||
          _isImageFileName(blobInfo.archivePath) ||
          blobInfo.mimeType.startsWith('image/');

      if (isImage) {
        var resolved = resolvedBlobs[entry.blobHash];
        if (resolved == null) {
          final actualHash = contentHashes[blobInfo.archivePath]!;
          // 已优化或本地已有的图片只需要文件头即可确定扩展名。
          final prefix = await entries.read(blobInfo.archivePath, limit: 256);
          final sniffedExt =
              ImageCompressionService.sniffImageExtension(prefix) ??
              p.posix
                  .extension(blobInfo.archivePath)
                  .toLowerCase()
                  .replaceFirst('.', '');
          final directBlobPath = _blobPathFor(actualHash, sniffedExt);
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
                  : _mimeType('image.$sniffedExt'),
              sizeBytes: entries.sizes[blobInfo.archivePath]!,
              compressionQuality: blobInfo.compressionQuality,
            );
          } else {
            resolved = await _stageImage(
              entries: entries,
              task: task,
              archivePath: blobInfo.archivePath,
              logicalPath: entry.logicalPath,
              newlyWrittenBlobs: newlyWrittenBlobs,
            );
          }
          resolvedBlobs[entry.blobHash] = resolved;
        }
        resources.add(
          ResourceRecord(
            id: '$folderId-res-${resources.length + 1}',
            folderId: folderId,
            documentId: attachedDocument?.id,
            name: p.posix.basename(entry.logicalPath),
            mimeType: resolved.mimeType,
            relativePath: relativePath,
            contentHash: resolved.hash,
            sizeBytes: resolved.sizeBytes,
            blobPath: resolved.blobPath,
            compressionQuality: resolved.compressionQuality,
          ),
        );
      } else {
        resources.add(
          ResourceRecord(
            id: '$folderId-res-${resources.length + 1}',
            folderId: folderId,
            documentId: attachedDocument?.id,
            name: p.posix.basename(entry.logicalPath),
            mimeType: blobInfo.mimeType,
            relativePath: relativePath,
            contentHash: contentHashes[blobInfo.archivePath]!,
            sizeBytes: entries.sizes[blobInfo.archivePath]!,
          ),
        );
        entries.attach(blobInfo.archivePath, relativePath);
      }
      if (resources.length % 64 == 0) await Future<void>.delayed(Duration.zero);
    }

    final folder = FolderRecord(
      id: folderId,
      category: category,
      name: folderName,
      single: singleFlag || (marker != 'user-folder' && documentEntries.length <= 2 && declaredFolders.isEmpty),
      marker: declaredFolders.isNotEmpty ? 'user-folder' : marker,
      relativePath: folderPath,
      entryCount: documents.length + resources.length,
      createdAt: now,
      updatedAt: now,
    );
    return _commitImport(
      folder: folder,
      task: task,
      entries: entries,
      documents: documents,
      resources: resources,
      books: books,
      newlyWrittenBlobs: newlyWrittenBlobs,
      primaryPath: primaryEntry.archivePath,
      sourceLabel: folder.single ? '文档包' : '文件夹',
      declaredFolders: declaredFolders,
    );
  }

  /// 导入普通 `.zip` 或单文件（`.md` / `.html` / `.epub` / `.txt` / RSS 离线保存）。
  Future<ReadingDocument> _importEntries({
    required String sourceName,
    PackageImportTask? task,
    required PackagePayload entries,
    required bool single,
    bool attachResourcesToPrimary = false,
    bool compressImages = true,
    Map<String, int?> attachedImageCompressionQualities = const {},
    Map<String, String> contentHashes = const {},
    String? decodedPrimaryContent,
    DocumentOrigin? origin = DocumentOrigin.imported,
    DateTime? editedAt,
  }) async {
    final paths = entries.keys.where(_isDocument).toList()..sort();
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

    final now = DateTime.now();
    final folderId =
        '${now.microsecondsSinceEpoch}-${sha256.convert(bytesForId(sourceName, entries)).toString().substring(0, 10)}';
    final kind = _kindFor(primaryEntry.logicalPath);
    final category = _categoryFor(kind);
    final folderPath = '$category/$folderId';
    final folderName = p.posix.basenameWithoutExtension(sourceName);
    final resources = <ResourceRecord>[];
    final newlyWrittenBlobs = <String>{};
    final (:documents, :books, :bySource) = await _prepareDocuments(
      entries: entries,
      task: task,
      documentEntries: documentEntries,
      primaryEntry: primaryEntry,
      folderId: folderId,
      folderPath: folderPath,
      now: now,
      contentHashes: contentHashes,
      newlyWrittenBlobs: newlyWrittenBlobs,
      separateDirectories: false,
    );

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
    final resolvedImages = <(String?, String, String, int?), _ResolvedImage>{};
    var resourceIndex = 0;
    for (final entry in resourceEntries) {
      task?.progress(
        ImportStage.resources,
        ++resourceIndex,
        resourceEntries.length,
      );
      final attachedDocument = entry.documentId == null
          ? null
          : bySource[entry.documentId];
      final relativePath = attachedDocument == null
          ? p.posix.join(folderPath, entry.logicalPath)
          : p.posix.normalize(
              p.posix.join(
                p.posix.dirname(attachedDocument.relativePath),
                entry.logicalPath,
              ),
            );
      if (_isImageFileName(entry.logicalPath)) {
        final hash = entries.hashes[entry.archivePath];
        final quality = attachedImageCompressionQualities[entry.logicalPath];
        final key = (
          hash,
          _extension(entry.logicalPath),
          _imageCompressor.preset.name,
          quality,
        );
        var prepared = resolvedImages[key];
        if (prepared == null) {
          prepared = await _stageImage(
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
        resources.add(
          ResourceRecord(
            id: '$folderId-res-${resources.length + 1}',
            folderId: folderId,
            documentId: attachedDocument?.id,
            name: p.posix.basename(entry.logicalPath),
            mimeType: prepared.mimeType,
            relativePath: relativePath,
            contentHash: prepared.hash,
            sizeBytes: prepared.sizeBytes,
            blobPath: prepared.blobPath,
            compressionQuality: prepared.compressionQuality,
          ),
        );
      } else {
        resources.add(
          ResourceRecord(
            id: '$folderId-res-${resources.length + 1}',
            folderId: folderId,
            documentId: attachedDocument?.id,
            name: p.posix.basename(entry.logicalPath),
            mimeType: _mimeType(entry.logicalPath),
            relativePath: relativePath,
            contentHash:
                contentHashes[entry.archivePath] ??
                await MoyueHash.bytes(await entries.read(entry.archivePath)),
            sizeBytes: entries.sizes[entry.archivePath]!,
          ),
        );
        entries.attach(entry.archivePath, relativePath);
      }
      if (resources.length % 64 == 0) await Future<void>.delayed(Duration.zero);
    }

    final folder = FolderRecord(
      id: folderId,
      category: category,
      name: folderName,
      single: single || documentEntries.length <= 2,
      marker: 'imported',
      relativePath: folderPath,
      entryCount: documents.length + resources.length,
      createdAt: now,
      updatedAt: now,
    );
    return _commitImport(
      folder: folder,
      task: task,
      entries: entries,
      documents: documents,
      resources: resources,
      books: books,
      newlyWrittenBlobs: newlyWrittenBlobs,
      primaryPath: primaryEntry.archivePath,
      sourceLabel: single ? '本地文件' : '文档包',
      decodedPrimaryContent: decodedPrimaryContent,
    );
  }

  Future<ReadingDocument> saveMarkdown({
    required String title,
    required String content,
    ReadingDocument? existing,
    Map<String, Uint8List> attachedImages = const {},
    bool cleanupUnusedImages = false,
    bool compressAttachedImages = true,
    Map<String, int?> attachedImageCompressionQualities = const {},
  }) async {
    final folderId = existing?.folderId;
    final relativePath = existing?.relativePath;
    final isNewDocument =
        existing == null || folderId == null || relativePath == null;
    final request = (content, isNewDocument);
    // Keep isolate startup out of small saves and large text work off the UI.
    final payload = content.length < backgroundDocumentTextThreshold
        ? _prepareMarkdownSave(request)
        : await compute(
            _prepareMarkdownSave,
            request,
            debugLabel: 'Markdown save',
          );
    if (existing == null || folderId == null || relativePath == null) {
      final imported = await _importFile(
        '$title.md',
        payload.bytes,
        contentHash: payload.hash,
        decodedContent: payload.importedContent,
        attachedImages: attachedImages,
        compressImages: compressAttachedImages,
        attachedImageCompressionQualities: attachedImageCompressionQualities,
        origin: existing == null ? DocumentOrigin.created : existing.origin,
        editedAt: existing != null &&
                existing.contentLoaded &&
                existing.content != content
            ? DateTime.now()
            : existing?.editedAt,
      );
      return imported.copyWith(
        contentFingerprint: imported.content == content ? payload.hash : null,
      );
    }
    final now = DateTime.now();
    final db = await index;
    final currentRow = await db.packageDocument(folderId, existing.id);
    if (currentRow == null) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '源文档索引不存在',
      );
    }
    final sameDecodedText =
        existing.contentLoaded &&
        existing.updatedAt.millisecondsSinceEpoch == currentRow['updated_at'] &&
        existing.content == content;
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
      logicalPath: _renamedLogicalPath(existing, title, 'md'),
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
      final safeRel = _safeArchivePath(entry.key);
      final resourcePath = p.posix.normalize(
        p.posix.join(documentDir, safeRel),
      );
      if (_isImageFileName(safeRel)) {
        final prepared = await _prepareImageBlob(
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
            mimeType: _mimeType(resourcePath),
            relativePath: resourcePath,
            contentHash: await MoyueHash.bytes(entry.value),
            sizeBytes: entry.value.length,
          ),
        );
      }
    }
    await db.updateDocument(
      updated,
      writeFile: () => _files.writeFiles(filesToWrite),
    );
    final replacedBlobs = <String>[];
    for (final resource in resourceRecords) {
      try {
        final replaced = await db.upsertResource(resource);
        if (replaced != null) replacedBlobs.add(replaced);
      } on Object {
        // 资源索引异常不阻断正文和已落盘图片。
      }
    }
    if (replacedBlobs.isNotEmpty) {
      await _releaseUnusedBlobs(db, replacedBlobs);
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
        await cleanupUnreferencedImages(saved, pendingContent: content);
      } on Object {
        // 清理失败不影响已保存的新内容。
      }
    }
    return saved;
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
      final imported = await _importFile(
        '$title.txt',
        payload.bytes,
        contentHash: payload.hash,
        origin: existing == null ? DocumentOrigin.created : existing.origin,
      );
      await (await index).upsertBook(
        BookRecord(
          documentId: imported.id,
          encoding: saveEncoding,
          chapterCount: 0,
          totalChars: normalizedContent.length,
          fileSizeBytes: payload.bytes.length,
          tocJson: '[]',
          spineJson: '[]',
        ),
      );
      return imported.copyWith(
        content: normalizedContent,
        contentFingerprint: payload.fingerprint,
        bookEncoding: saveEncoding,
        bookTotalChars: normalizedContent.length,
        bookFileSizeBytes: payload.bytes.length,
      );
    }

    final now = DateTime.now();
    final db = await index;
    final currentRow = await db.packageDocument(folderId, existing.id);
    if (currentRow == null) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '源文档索引不存在',
      );
    }
    final sameDecodedText =
        existing.contentLoaded &&
        existing.updatedAt.millisecondsSinceEpoch == currentRow['updated_at'] &&
        existing.content == normalizedContent;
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
      logicalPath: _renamedLogicalPath(existing, title, 'txt'),
      isPrimary: currentRow['is_primary'] == 1,
      contentHash: payload.hash,
      createdAt: createdAt,
      updatedAt: now,
      editedAt: editedAt,
      origin: currentRow.documentOrigin,
      sourceUrl: currentRow['source_url'] as String?,
    );
    await db.updateDocument(
      updated,
      writeFile: () => _files.writeFiles({updated.relativePath: payload.bytes}),
    );
    final existingBook = await loadBookIndex(existing);
    await db.upsertBook(
      BookRecord(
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

  /// 把单个文档移动到另一个用户文件夹。目标中的同名文档不会被覆盖，
  /// 因为实际文件始终存放在 `.documents/<document-id>/` 下。
  Future<ReadingDocument> moveDocument({
    required ReadingDocument document,
    required LibraryFolder target,
    String? targetLogicalPath,
    bool preserveSourceFolder = false,
  }) async {
    document = await readDocument(document);
    final sourceFolderId = document.folderId;
    final sourcePath = document.relativePath;
    if (sourceFolderId == null || sourcePath == null) {
      throw StateError('未索引的旧文档不能直接移动');
    }
    final db = await index;
    final sourceFolder = await db.folder(sourceFolderId);
    final targetFolder = await db.folder(target.id);
    if (sourceFolder == null || targetFolder == null) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '源文件夹或目标文件夹不存在',
      );
    }

    final now = DateTime.now();
    final extension = document.kind.extension;
    final requestedLogicalPath = _safeArchivePath(
      targetLogicalPath ??
          document.logicalPath ??
          '${document.title}.$extension',
    );
    final sourceRows = await db.packageDocuments(sourceFolderId);
    final currentRows = sourceRows.where((row) => row['id'] == document.id);
    if (currentRows.isEmpty) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '源文档索引不存在',
      );
    }
    final currentRow = currentRows.first;
    if (sourceFolderId == target.id) {
      final previousLogicalPath = _logicalPath(
        currentRow,
        folderPath: sourceFolder['relative_path']! as String,
      );
      if (previousLogicalPath == requestedLogicalPath) return document;
      final record = DocumentRecord(
        id: document.id,
        folderId: sourceFolderId,
        name: document.title,
        kind: document.kind.name,
        relativePath: sourcePath,
        logicalPath: requestedLogicalPath,
        isPrimary: currentRow['is_primary'] == 1,
        contentHash: currentRow['content_hash']! as String,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          currentRow['created_at']! as int,
        ),
        updatedAt: now,
        sourceUrl: currentRow['source_url'] as String?,
        origin: currentRow.documentOrigin,
        editedAt: currentRow.documentDate('edited_at'),
      );
      await db.updateDocument(record);
      return document.copyWith(
        logicalPath: requestedLogicalPath,
        updatedAt: now,
        createdAt: record.createdAt,
        origin: record.origin,
        editedAt: record.editedAt,
      );
    }
    final visibleName = p.posix.basename(requestedLogicalPath);
    final targetPath = p.posix.join(
      targetFolder['relative_path']! as String,
      '.documents',
      document.id,
      visibleName,
    );
    final targetFiles = <String, Uint8List>{
      targetPath: await _files.readBytes(sourcePath),
    };
    // Archive imports into an existing folder take this move path. Defer
    // indexed attachments to the same transaction as the document itself.
    final copies = <String, String>{};
    final store = _files;
    Future<bool> stageAttachment(String source, String target) async {
      if (store is LocalPackageFileStore) {
        if (!await store.exists(source)) return false;
        copies[await store.resolveLocalFile(target)] =
            await store.resolveLocalFile(source);
      } else {
        targetFiles[target] = await store.readBytes(source);
      }
      return true;
    }

    final resources = <ResourceRecord>[];
    final handledTargetResources = <String>{};
    final indexedResources = await db.packageResources(sourceFolderId);
    final indexedByRelativePath = <String, Map<String, Object?>>{
      for (final row in indexedResources) row['relative_path']! as String: row,
    };
    for (final row in indexedResources.where(
      (row) => row['document_id'] == document.id,
    )) {
      final sourceResource = row['relative_path']! as String;
      final blobPath = row['blob_path'] as String?;
      final relativeLink = p.posix.relative(
        sourceResource,
        from: p.posix.dirname(sourcePath),
      );
      final targetResource = p.posix.normalize(
        p.posix.join(p.posix.dirname(targetPath), relativeLink),
      );
      final targetBase = targetFolder['relative_path']! as String;
      if (targetResource != targetBase &&
          !p.posix.isWithin(targetBase, targetResource)) {
        continue;
      }
      if (blobPath != null && blobPath.isNotEmpty) {
        if (!await _files.exists(blobPath)) continue;
        handledTargetResources.add(targetResource);
        resources.add(
          ResourceRecord(
            id: row['id']! as String,
            folderId: target.id,
            documentId: document.id,
            name: row['name']! as String,
            mimeType: row['mime_type']! as String,
            relativePath: targetResource,
            contentHash: row['content_hash']! as String,
            sizeBytes: row['size_bytes']! as int,
            blobPath: blobPath,
            compressionQuality: row['compression_quality'] as int?,
          ),
        );
        continue;
      }
      try {
        if (!await stageAttachment(sourceResource, targetResource)) continue;
        handledTargetResources.add(targetResource);
        resources.add(
          ResourceRecord(
            id: row['id']! as String,
            folderId: target.id,
            documentId: document.id,
            name: row['name']! as String,
            mimeType: row['mime_type']! as String,
            relativePath: targetResource,
            contentHash: row['content_hash']! as String,
            sizeBytes: row['size_bytes']! as int,
          ),
        );
      } on Object {
        // 缺失的资源保持为正文中的断裂链接，不阻断文档本身移动。
      }
    }
    for (final link in document.kind.isBook
        ? const <String>{}
        : _localAssetReferences(document.content)) {
      final sourceResource = p.posix.normalize(
        p.posix.join(p.posix.dirname(sourcePath), link),
      );
      final sourceBase = sourceFolder['relative_path']! as String;
      if (sourceResource != sourceBase &&
          !p.posix.isWithin(sourceBase, sourceResource)) {
        continue;
      }
      final targetResource = p.posix.normalize(
        p.posix.join(p.posix.dirname(targetPath), link),
      );
      final targetBase = targetFolder['relative_path']! as String;
      if (targetResource != targetBase &&
          !p.posix.isWithin(targetBase, targetResource)) {
        continue;
      }
      if (handledTargetResources.contains(targetResource) ||
          targetFiles.containsKey(targetResource)) {
        continue;
      }
      final sourceRow = indexedByRelativePath[sourceResource];
      final sourceBlobPath = sourceRow?['blob_path'] as String?;
      if (sourceBlobPath != null && sourceBlobPath.isNotEmpty) {
        if (!await _files.exists(sourceBlobPath)) continue;
        handledTargetResources.add(targetResource);
        final resourceKey = sha256
            .convert(utf8.encode(targetResource))
            .toString()
            .substring(0, 12);
        resources.add(
          ResourceRecord(
            id: '${document.id}-res-$resourceKey',
            folderId: target.id,
            documentId: document.id,
            name: p.posix.basename(targetResource),
            mimeType:
                (sourceRow?['mime_type'] as String?) ??
                _mimeType(targetResource),
            relativePath: targetResource,
            contentHash: sourceRow!['content_hash']! as String,
            sizeBytes: sourceRow['size_bytes']! as int,
            blobPath: sourceBlobPath,
            compressionQuality: sourceRow['compression_quality'] as int?,
          ),
        );
        continue;
      }
      try {
        final String hash;
        final int length;
        if (sourceRow != null) {
          if (!await stageAttachment(sourceResource, targetResource)) continue;
          hash = sourceRow['content_hash']! as String;
          length = sourceRow['size_bytes']! as int;
        } else {
          final bytes = await _files.readBytes(sourceResource);
          targetFiles[targetResource] = bytes;
          hash = await MoyueHash.bytes(bytes);
          length = bytes.length;
        }
        handledTargetResources.add(targetResource);
        final resourceKey = sha256
            .convert(utf8.encode(targetResource))
            .toString()
            .substring(0, 12);
        resources.add(
          ResourceRecord(
            id: '${document.id}-res-$resourceKey',
            folderId: target.id,
            documentId: document.id,
            name: p.posix.basename(targetResource),
            mimeType: _mimeType(targetResource),
            relativePath: targetResource,
            contentHash: hash,
            sizeBytes: length,
          ),
        );
      } on Object {
        // 断裂的相对链接保留在正文中，不阻止用户移动文档。
      }
    }
    final targetDocuments = await db.packageDocuments(target.id);
    final record = DocumentRecord(
      id: document.id,
      folderId: target.id,
      name: document.title,
      kind: document.kind.name,
      relativePath: targetPath,
      logicalPath: requestedLogicalPath,
      isPrimary: targetDocuments.isEmpty,
      contentHash: await MoyueHash.bytes(targetFiles[targetPath]!),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        currentRow['created_at']! as int,
      ),
      updatedAt: now,
      sourceUrl: currentRow['source_url'] as String?,
      origin: currentRow.documentOrigin,
      editedAt: currentRow.documentDate('edited_at'),
    );
    await db.moveDocument(
      document: record,
      sourceFolderId: sourceFolderId,
      resources: resources,
      writeFiles: () async {
        await store.writeFiles(targetFiles);
        for (final entry in copies.entries) {
          await copyPackageFile(entry.value, entry.key);
        }
      },
    );

    try {
      final sourceDocuments = await db.packageDocuments(sourceFolderId);
      if (!preserveSourceFolder &&
          sourceDocuments.isEmpty &&
          sourceFolder['marker'] != 'user-folder') {
        final sourceBlobs = await db.resourceBlobPathsForFolder(sourceFolderId);
        await db.deleteFolder(sourceFolderId);
        await _files.deleteFolder(sourceFolder['relative_path']! as String);
        await _releaseUnusedBlobs(db, sourceBlobs);
      } else if (_isPrivateDocumentPath(sourcePath, document.id)) {
        await _files.deleteFolder(p.posix.dirname(sourcePath));
      } else {
        await _files.deleteFile(sourcePath);
      }
    } on Object {
      // 目标文件及索引已经提交成功。源端清理失败只会留下可在后续审计中
      // 回收的孤儿文件，不能把一次成功移动报告成失败并让 UI 重试。
    }
    return document.copyWith(
      folderId: target.id,
      relativePath: targetPath,
      filePath: targetPath,
      logicalPath: requestedLogicalPath,
      sourceLabel: '文件夹',
      updatedAt: now,
      createdAt: record.createdAt,
      origin: record.origin,
      editedAt: record.editedAt,
    );
  }

  /// 将文件夹文档拆分为首页上的独立单文件记录。
  Future<ReadingDocument> moveDocumentToLibrary(
    ReadingDocument document,
  ) async {
    if (document.folderId == null || document.relativePath == null) {
      throw StateError('未索引的旧文档不能从文件夹移出');
    }
    final now = DateTime.now();
    final category = _categoryFor(document.kind);
    final digest = sha256
        .convert(utf8.encode('${document.id}-${now.microsecondsSinceEpoch}'))
        .toString()
        .substring(0, 10);
    final folderId = '${now.microsecondsSinceEpoch}-$digest';
    final relativePath = '$category/$folderId';
    final db = await index;
    await db.insertPackage(
      folder: FolderRecord(
        id: folderId,
        category: category,
        name: document.title,
        single: true,
        marker: 'detached',
        relativePath: relativePath,
        entryCount: 0,
        createdAt: now,
        updatedAt: now,
      ),
      documents: const [],
      resources: const [],
      writeFiles: () => _files.createFolder(relativePath),
    );
    try {
      final visibleName =
          document.logicalPath == null || document.logicalPath!.isEmpty
          ? '${document.title}.${document.kind.extension}'
          : p.posix.basename(document.logicalPath!);
      return await moveDocument(
        document: document,
        target: LibraryFolder(
          id: folderId,
          name: document.title,
          documents: const [],
          updatedAt: now,
        ),
        targetLogicalPath: visibleName,
      );
    } on Object {
      await db.deleteFolder(folderId);
      await _files.deleteFolder(relativePath);
      rethrow;
    }
  }

  /// 把一个逻辑子目录（包含全部后代文档、资源和显式空目录）移动到另一个
  /// 根文件夹的指定目录。目标目录重名时采用“名称 (2)”形式保留两者，
  /// 同一根文件夹内禁止移入自身或后代。
  Future<String> moveSubfolder({
    required LibraryFolder sourceRoot,
    required String logicalPath,
    required LibraryFolder targetRoot,
    String targetParentPath = '',
  }) async {
    final sourcePath = _safeArchivePath(logicalPath.trim());
    final targetParent = _normalizeLogicalDirectory(targetParentPath);
    final db = await index;
    final sourceRootRow = await db.folder(sourceRoot.id);
    final targetRootRow = await db.folder(targetRoot.id);
    if (sourceRootRow == null || sourceRootRow['parent_id'] != null) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '源根文件夹不存在',
      );
    }
    if (targetRootRow == null || targetRootRow['parent_id'] != null) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '目标根文件夹不存在',
      );
    }

    final sameRoot = sourceRoot.id == targetRoot.id;
    if (sameRoot &&
        (targetParent == sourcePath ||
            p.posix.isWithin(sourcePath, targetParent))) {
      throw const DocumentFailure(
        DocumentFailureReason.invalidMove,
        '不能把文件夹移入自身或其子文件夹',
      );
    }
    final previousParent = p.posix.dirname(sourcePath) == '.'
        ? ''
        : p.posix.dirname(sourcePath);
    if (sameRoot && previousParent == targetParent) return sourcePath;

    final sourceDocumentRows = await db.packageDocuments(sourceRoot.id);
    final sourceNestedRows = await db.nestedFolders(sourceRoot.id);
    final sourceDirectories = _logicalDirectories(
      documentRows: sourceDocumentRows,
      nestedRows: sourceNestedRows,
      rootPath: sourceRootRow['relative_path']! as String,
    );
    if (!sourceDirectories.contains(sourcePath)) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '要移动的文件夹不存在',
      );
    }

    final targetDocumentRows = sameRoot
        ? sourceDocumentRows
        : await db.packageDocuments(targetRoot.id);
    final targetNestedRows = sameRoot
        ? sourceNestedRows
        : await db.nestedFolders(targetRoot.id);
    final targetDirectories = _logicalDirectories(
      documentRows: targetDocumentRows,
      nestedRows: targetNestedRows,
      rootPath: targetRootRow['relative_path']! as String,
    );
    if (targetParent.isNotEmpty && !targetDirectories.contains(targetParent)) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '目标子文件夹不存在',
      );
    }

    final occupied = <String>{
      for (final path in targetDirectories)
        if (!sameRoot || !_pathContains(sourcePath, path)) path.toLowerCase(),
    };
    final sourceName = p.posix.basename(sourcePath);
    var movedName = sourceName;
    var movedPath = targetParent.isEmpty
        ? movedName
        : p.posix.join(targetParent, movedName);
    for (var suffix = 2; occupied.contains(movedPath.toLowerCase()); suffix++) {
      movedName = '$sourceName ($suffix)';
      movedPath = targetParent.isEmpty
          ? movedName
          : p.posix.join(targetParent, movedName);
    }

    final targetParentId = await _ensureNestedFolderPath(
      db: db,
      rootRow: targetRootRow,
      logicalPath: targetParent,
    );
    final descendantRows = sourceDocumentRows
        .where((row) {
          final path = _logicalPath(
            row,
            folderPath: sourceRootRow['relative_path']! as String,
          );
          return p.posix.isWithin(sourcePath, path);
        })
        .toList(growable: false);

    final detachedResources =
        <({Map<String, Object?> row, String targetPath, Uint8List? bytes})>[];
    if (!sameRoot) {
      final sourceBase = sourceRootRow['relative_path']! as String;
      final targetBase = targetRootRow['relative_path']! as String;
      for (final row in await db.packageResources(sourceRoot.id)) {
        if (row['document_id'] != null) continue;
        final relativePath = row['relative_path']! as String;
        final logicalResourcePath = p.posix.relative(
          relativePath,
          from: sourceBase,
        );
        if (!_pathContains(sourcePath, logicalResourcePath)) continue;
        final movedLogicalPath = _replacePathPrefix(
          logicalResourcePath,
          sourcePath,
          movedPath,
        );
        final blobPath = row['blob_path'] as String?;
        detachedResources.add((
          row: row,
          targetPath: p.posix.join(targetBase, movedLogicalPath),
          bytes: blobPath != null && blobPath.isNotEmpty
              ? null
              : await _files.readBytes(relativePath),
        ));
      }
    }

    for (final row in descendantRows) {
      final relativePath = row['relative_path']! as String;
      final kind = DocumentKind.fromStorage(row['kind']);
      final oldLogicalPath = _logicalPath(
        row,
        folderPath: sourceRootRow['relative_path']! as String,
      );
      await moveDocument(
        document: ReadingDocument(
          id: row['id']! as String,
          title: row['name']! as String,
          content: kind.isBook
              ? ''
              : decodeImportedText(await _files.readBytes(relativePath)),
          contentLoaded: !kind.isBook,
          kind: kind,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            row['updated_at']! as int,
          ),
          sourceLabel: '文件夹',
          filePath: relativePath,
          folderId: sourceRoot.id,
          relativePath: relativePath,
          logicalPath: oldLogicalPath,
        ),
        target: targetRoot,
        targetLogicalPath: _replacePathPrefix(
          oldLogicalPath,
          sourcePath,
          movedPath,
        ),
        preserveSourceFolder: true,
      );
    }

    for (final resource in detachedResources) {
      final row = resource.row;
      final oldPath = row['relative_path']! as String;
      final blobPath = row['blob_path'] as String?;
      await db.moveResource(
        resource: ResourceRecord(
          id: row['id']! as String,
          folderId: targetRoot.id,
          documentId: null,
          name: row['name']! as String,
          mimeType: row['mime_type']! as String,
          relativePath: resource.targetPath,
          contentHash: row['content_hash']! as String,
          sizeBytes: row['size_bytes']! as int,
          blobPath: blobPath,
          compressionQuality: row['compression_quality'] as int?,
        ),
        sourceFolderId: sourceRoot.id,
        writeFile: () async {
          if (resource.bytes case final bytes?) {
            await _files.writeFiles({resource.targetPath: bytes});
          }
        },
      );
      if (blobPath == null || blobPath.isEmpty) {
        try {
          await _files.deleteFile(oldPath);
        } on Object {
          // 新资源与索引已经提交；旧资源由后续存储审计回收。
        }
      }
    }

    final explicitDescendants = sourceNestedRows
        .where(
          (row) => _pathContains(sourcePath, row['logical_path']! as String),
        )
        .toList(growable: false);
    final explicitTopRows = explicitDescendants.where(
      (row) => row['logical_path'] == sourcePath,
    );
    final now = DateTime.now();
    final folderRecords = <FolderRecord>[];
    if (explicitTopRows.isEmpty) {
      final id =
          '${now.microsecondsSinceEpoch}-${sha256.convert(utf8.encode('$sourcePath->$movedPath')).toString().substring(0, 8)}-subfolder';
      folderRecords.add(
        FolderRecord(
          id: id,
          category: targetRootRow['category']! as String,
          name: movedName,
          single: false,
          marker: 'nested-folder',
          relativePath: p.posix.join(
            targetRootRow['relative_path']! as String,
            '.folders',
            id,
          ),
          entryCount: 0,
          createdAt: now,
          updatedAt: now,
          parentId: targetParentId,
          logicalPath: movedPath,
        ),
      );
    }
    for (final row in explicitDescendants) {
      final oldLogicalPath = row['logical_path']! as String;
      final newLogicalPath = _replacePathPrefix(
        oldLogicalPath,
        sourcePath,
        movedPath,
      );
      final id = row['id']! as String;
      folderRecords.add(
        FolderRecord(
          id: id,
          category: targetRootRow['category']! as String,
          name: p.posix.basename(newLogicalPath),
          single: false,
          marker: row['marker']! as String,
          relativePath: sameRoot
              ? row['relative_path']! as String
              : p.posix.join(
                  targetRootRow['relative_path']! as String,
                  '.folders',
                  id,
                ),
          entryCount: row['entry_count']! as int,
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            row['created_at']! as int,
          ),
          updatedAt: now,
          parentId: oldLogicalPath == sourcePath
              ? targetParentId
              : row['parent_id'] as String?,
          logicalPath: newLogicalPath,
        ),
      );
    }
    folderRecords.sort(
      (a, b) => a.logicalPath
          .split('/')
          .length
          .compareTo(b.logicalPath.split('/').length),
    );
    await db.upsertNestedFolders(
      folders: folderRecords,
      writeFolders: () async {
        for (final folder in folderRecords) {
          await _files.createFolder(folder.relativePath);
        }
      },
    );

    if (!sameRoot) {
      for (final row in explicitDescendants) {
        try {
          await _files.deleteFolder(row['relative_path']! as String);
        } on Object {
          // 新占位目录已落盘，旧空目录可由后续审计回收。
        }
      }
      final remainingDocuments = await db.packageDocuments(sourceRoot.id);
      final remainingDirectories = await db.nestedFolders(sourceRoot.id);
      if (remainingDocuments.isEmpty &&
          remainingDirectories.isEmpty &&
          sourceRootRow['marker'] != 'user-folder') {
        await db.deleteFolder(sourceRoot.id);
        await _files.deleteFolder(sourceRootRow['relative_path']! as String);
      }
    }
    return movedPath;
  }

  /// 将文件夹内的逻辑子目录提升为阅读首页上的独立根文件夹。
  /// 后代文档、关联资源、游离资源和显式空子目录都会保留原有层级一并迁移。
  Future<LibraryFolder> moveSubfolderToLibrary({
    required LibraryFolder sourceRoot,
    required String logicalPath,
  }) async {
    final sourcePath = _safeArchivePath(logicalPath.trim());
    final db = await index;
    final sourceRootRow = await db.folder(sourceRoot.id);
    if (sourceRootRow == null || sourceRootRow['parent_id'] != null) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '源根文件夹不存在',
      );
    }

    final sourceBase = sourceRootRow['relative_path']! as String;
    final sourceDocumentRows = await db.packageDocuments(sourceRoot.id);
    final sourceNestedRows = await db.nestedFolders(sourceRoot.id);
    final sourceDirectories = _logicalDirectories(
      documentRows: sourceDocumentRows,
      nestedRows: sourceNestedRows,
      rootPath: sourceBase,
    );
    if (!sourceDirectories.contains(sourcePath)) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '要移动的文件夹不存在',
      );
    }

    final existingRootIndex = await db.libraryFolderIndex();
    final occupiedRootNames = {
      for (final row in existingRootIndex.folders)
        (row['name']! as String).trim().toLowerCase(),
    };
    final baseName = p.posix.basename(sourcePath);
    var folderName = baseName;
    for (
      var suffix = 2;
      occupiedRootNames.contains(folderName.toLowerCase());
      suffix++
    ) {
      folderName = '$baseName ($suffix)';
    }

    final now = DateTime.now();
    final category = sourceRootRow['category']! as String;
    final digest = sha256
        .convert(
          utf8.encode(
            '${sourceRoot.id}:$sourcePath:${now.microsecondsSinceEpoch}',
          ),
        )
        .toString()
        .substring(0, 10);
    final newFolderId = '${now.microsecondsSinceEpoch}-$digest-folder';
    final newRootPath = '$category/$newFolderId';

    final descendantRows = sourceDocumentRows
        .where((row) {
          final path = _logicalPath(row, folderPath: sourceBase);
          return p.posix.isWithin(sourcePath, path);
        })
        .toList(growable: false);

    final detachedResources =
        <({Map<String, Object?> row, String targetPath, Uint8List? bytes})>[];
    for (final row in await db.packageResources(sourceRoot.id)) {
      if (row['document_id'] != null) continue;
      final relativePath = row['relative_path']! as String;
      final logicalResourcePath = p.posix.relative(
        relativePath,
        from: sourceBase,
      );
      if (!_pathContains(sourcePath, logicalResourcePath)) continue;
      final relativeInSubfolder = p.posix.relative(
        logicalResourcePath,
        from: sourcePath,
      );
      final blobPath = row['blob_path'] as String?;
      detachedResources.add((
        row: row,
        targetPath: p.posix.join(newRootPath, relativeInSubfolder),
        bytes: blobPath != null && blobPath.isNotEmpty
            ? null
            : await _files.readBytes(relativePath),
      ));
    }

    await db.insertPackage(
      folder: FolderRecord(
        id: newFolderId,
        category: category,
        name: folderName,
        single: false,
        marker: 'user-folder',
        relativePath: newRootPath,
        entryCount: 0,
        createdAt: now,
        updatedAt: now,
      ),
      documents: const [],
      resources: const [],
      writeFiles: () => _files.createFolder(newRootPath),
    );

    final newRootFolder = LibraryFolder(
      id: newFolderId,
      name: folderName,
      documents: const [],
      updatedAt: now,
    );

    var migratedAny = false;
    try {
      for (final row in descendantRows) {
        final relativePath = row['relative_path']! as String;
        final kind = DocumentKind.fromStorage(row['kind']);
        final oldLogicalPath = _logicalPath(row, folderPath: sourceBase);
        final newLogicalPath = p.posix.relative(
          oldLogicalPath,
          from: sourcePath,
        );
        await moveDocument(
          document: ReadingDocument(
            id: row['id']! as String,
            title: row['name']! as String,
            content: kind.isBook
                ? ''
                : decodeImportedText(await _files.readBytes(relativePath)),
            contentLoaded: !kind.isBook,
            kind: kind,
            updatedAt: DateTime.fromMillisecondsSinceEpoch(
              row['updated_at']! as int,
            ),
            sourceLabel: '文件夹',
            filePath: relativePath,
            folderId: sourceRoot.id,
            relativePath: relativePath,
            logicalPath: oldLogicalPath,
          ),
          target: newRootFolder,
          targetLogicalPath: newLogicalPath,
          preserveSourceFolder: true,
        );
        migratedAny = true;
      }

      for (final resource in detachedResources) {
        final row = resource.row;
        final oldPath = row['relative_path']! as String;
        final blobPath = row['blob_path'] as String?;
        await db.moveResource(
          resource: ResourceRecord(
            id: row['id']! as String,
            folderId: newFolderId,
            documentId: null,
            name: row['name']! as String,
            mimeType: row['mime_type']! as String,
            relativePath: resource.targetPath,
            contentHash: row['content_hash']! as String,
            sizeBytes: row['size_bytes']! as int,
            blobPath: blobPath,
            compressionQuality: row['compression_quality'] as int?,
          ),
          sourceFolderId: sourceRoot.id,
          writeFile: () async {
            if (resource.bytes case final bytes?) {
              await _files.writeFiles({resource.targetPath: bytes});
            }
          },
        );
        migratedAny = true;
        if (blobPath == null || blobPath.isEmpty) {
          try {
            await _files.deleteFile(oldPath);
          } on Object {
            // 新资源与索引已提交；旧副本可由后续存储审计回收。
          }
        }
      }

      final explicitDescendants = sourceNestedRows
          .where(
            (row) => _pathContains(sourcePath, row['logical_path']! as String),
          )
          .toList(growable: false);
      final explicitTopRows = explicitDescendants
          .where((row) => row['logical_path'] == sourcePath)
          .toList(growable: false);
      final explicitChildRows = explicitDescendants
          .where(
            (row) => p.posix.isWithin(
              sourcePath,
              row['logical_path']! as String,
            ),
          )
          .toList(growable: false);

      if (explicitChildRows.isNotEmpty) {
        final idByNewPath = <String, String>{
          for (final row in explicitChildRows)
            p.posix.relative(row['logical_path']! as String, from: sourcePath):
                row['id']! as String,
        };
        final childRecords = <FolderRecord>[];
        for (final row in explicitChildRows) {
          final oldLogicalPath = row['logical_path']! as String;
          final newLogicalPath = p.posix.relative(
            oldLogicalPath,
            from: sourcePath,
          );
          final parentRel = p.posix.dirname(newLogicalPath);
          final newParentId = parentRel == '.'
              ? newFolderId
              : (idByNewPath[parentRel] ?? newFolderId);
          final id = row['id']! as String;
          childRecords.add(
            FolderRecord(
              id: id,
              category: category,
              name: p.posix.basename(newLogicalPath),
              single: false,
              marker: row['marker']! as String,
              relativePath: p.posix.join(newRootPath, '.folders', id),
              entryCount: row['entry_count']! as int,
              createdAt: DateTime.fromMillisecondsSinceEpoch(
                row['created_at']! as int,
              ),
              updatedAt: now,
              parentId: newParentId,
              logicalPath: newLogicalPath,
            ),
          );
        }
        childRecords.sort(
          (a, b) => a.logicalPath
              .split('/')
              .length
              .compareTo(b.logicalPath.split('/').length),
        );
        // 先将所有子目录重挂到新根文件夹，避免删除原顶层目录行时被
        // ON DELETE CASCADE 级联删掉。
        await db.upsertNestedFolders(
          folders: childRecords,
          writeFolders: () async {
            for (final folder in childRecords) {
              await _files.createFolder(folder.relativePath);
            }
          },
        );
        migratedAny = true;
      }

      for (final row in explicitTopRows) {
        await db.deleteFolder(row['id']! as String);
      }
      for (final row in explicitDescendants) {
        try {
          await _files.deleteFolder(row['relative_path']! as String);
        } on Object {
          // 新目录已落盘，旧空目录可由后续存储审计回收。
        }
      }

      final remainingDocuments = await db.packageDocuments(sourceRoot.id);
      final remainingDirectories = await db.nestedFolders(sourceRoot.id);
      if (remainingDocuments.isEmpty &&
          remainingDirectories.isEmpty &&
          sourceRootRow['marker'] != 'user-folder') {
        await db.deleteFolder(sourceRoot.id);
        await _files.deleteFolder(sourceBase);
      }
    } on Object {
      if (!migratedAny) {
        await db.deleteFolder(newFolderId);
        await _files.deleteFolder(newRootPath);
      }
      rethrow;
    }

    return newRootFolder;
  }

  /// 把首页上的根文件夹整体收进另一个根文件夹的指定目录，目标中会创建一个同名
  /// 逻辑子目录。文档、关联资源、游离资源和显式空目录都会一起移动。
  Future<String> moveRootFolder({
    required LibraryFolder sourceRoot,
    required LibraryFolder targetRoot,
    String targetParentPath = '',
  }) async {
    if (sourceRoot.id == targetRoot.id) {
      throw const DocumentFailure(
        DocumentFailureReason.invalidMove,
        '不能把文件夹移入自身',
      );
    }
    final targetParent = _normalizeLogicalDirectory(targetParentPath);
    final db = await index;
    final sourceRow = await db.folder(sourceRoot.id);
    final targetRow = await db.folder(targetRoot.id);
    if (sourceRow == null || sourceRow['parent_id'] != null) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '源根文件夹不存在',
      );
    }
    if (targetRow == null || targetRow['parent_id'] != null) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '目标根文件夹不存在',
      );
    }

    final targetDocumentRows = await db.packageDocuments(targetRoot.id);
    final targetNestedRows = await db.nestedFolders(targetRoot.id);
    final targetDirectories = _logicalDirectories(
      documentRows: targetDocumentRows,
      nestedRows: targetNestedRows,
      rootPath: targetRow['relative_path']! as String,
    );
    if (targetParent.isNotEmpty && !targetDirectories.contains(targetParent)) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '目标子文件夹不存在',
      );
    }
    final occupied = targetDirectories
        .map((path) => path.toLowerCase())
        .toSet();
    final rawName = sourceRoot.name.trim().isEmpty
        ? 'Folder'
        : sourceRoot.name.trim();
    final baseName = p.posix.basename(rawName.replaceAll('\\', '/'));
    var movedPath = targetParent.isEmpty
        ? baseName
        : p.posix.join(targetParent, baseName);
    for (var suffix = 2; occupied.contains(movedPath.toLowerCase()); suffix++) {
      final suffixed = '$baseName ($suffix)';
      movedPath = targetParent.isEmpty
          ? suffixed
          : p.posix.join(targetParent, suffixed);
    }
    await _ensureNestedFolderPath(
      db: db,
      rootRow: targetRow,
      logicalPath: movedPath,
    );

    final sourceDocumentRows = await db.packageDocuments(sourceRoot.id);
    final sourceNestedRows = await db.nestedFolders(sourceRoot.id);
    final sourceDirectories = _logicalDirectories(
      documentRows: sourceDocumentRows,
      nestedRows: sourceNestedRows,
      rootPath: sourceRow['relative_path']! as String,
    );
    final topLevelDirectories =
        sourceDirectories
            .where((path) => p.posix.dirname(path) == '.')
            .toList(growable: false)
          ..sort();
    for (final logicalPath in topLevelDirectories) {
      await moveSubfolder(
        sourceRoot: sourceRoot,
        logicalPath: logicalPath,
        targetRoot: targetRoot,
        targetParentPath: movedPath,
      );
    }

    final sourceBase = sourceRow['relative_path']! as String;
    for (final row in await db.packageDocuments(sourceRoot.id)) {
      final relativePath = row['relative_path']! as String;
      final kind = DocumentKind.fromStorage(row['kind']);
      final logicalPath = _logicalPath(row, folderPath: sourceBase);
      final visibleName = p.posix.basename(logicalPath);
      await moveDocument(
        document: ReadingDocument(
          id: row['id']! as String,
          title: row['name']! as String,
          content: kind.isBook
              ? ''
              : decodeImportedText(await _files.readBytes(relativePath)),
          contentLoaded: !kind.isBook,
          kind: kind,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            row['updated_at']! as int,
          ),
          sourceLabel: '文件夹',
          filePath: relativePath,
          folderId: sourceRoot.id,
          relativePath: relativePath,
          logicalPath: logicalPath,
        ),
        target: targetRoot,
        targetLogicalPath: p.posix.join(movedPath, visibleName),
        preserveSourceFolder: true,
      );
    }

    final targetBase = targetRow['relative_path']! as String;
    for (final row in await db.packageResources(sourceRoot.id)) {
      final oldPath = row['relative_path']! as String;
      final blobPath = row['blob_path'] as String?;
      final logicalPath = p.posix.relative(oldPath, from: sourceBase);
      final targetPath = p.posix.join(targetBase, movedPath, logicalPath);
      final isCas = blobPath != null && blobPath.isNotEmpty;
      final bytes = isCas ? null : await _files.readBytes(oldPath);
      await db.moveResource(
        resource: ResourceRecord(
          id: row['id']! as String,
          folderId: targetRoot.id,
          documentId: null,
          name: row['name']! as String,
          mimeType: row['mime_type']! as String,
          relativePath: targetPath,
          contentHash: row['content_hash']! as String,
          sizeBytes: row['size_bytes']! as int,
          blobPath: blobPath,
          compressionQuality: row['compression_quality'] as int?,
        ),
        sourceFolderId: sourceRoot.id,
        writeFile: () async {
          if (bytes != null) {
            await _files.writeFiles({targetPath: bytes});
          }
        },
      );
      if (!isCas) {
        try {
          await _files.deleteFile(oldPath);
        } on Object {
          // 新文件与索引已提交，旧副本可由后续存储审计清理。
        }
      }
    }

    await db.deleteFolder(sourceRoot.id);
    await _files.deleteFolder(sourceBase);
    return movedPath;
  }

  Future<void> deleteDocument(ReadingDocument document) async {
    final folderId = document.folderId;
    if (folderId == null) return;
    final db = await index;
    final folder = await db.folder(folderId);
    if (folder == null) return;
    final documents = await db.packageDocuments(folderId);
    if (documents.length <= 1 && folder['marker'] != 'user-folder') {
      final candidateBlobs = await db.resourceBlobPathsForFolder(folderId);
      await db.deleteFolder(folderId);
      await _files.deleteFolder(folder['relative_path']! as String);
      await _releaseUnusedBlobs(db, candidateBlobs);
      return;
    }
    final candidateBlobs = await db.resourceBlobPathsForDocument(document.id);
    await db.deleteDocument(document.id, folderId);
    if (document.relativePath case final path?) {
      if (_isPrivateDocumentPath(path, document.id)) {
        await _files.deleteFolder(p.posix.dirname(path));
      } else {
        await _files.deleteFile(path);
      }
    }
    await _releaseUnusedBlobs(db, candidateBlobs);
  }

  Future<void> renameFolder(String folderId, String name) =>
      index.then((db) => db.renameFolder(folderId, name));

  /// 重命名任意文件（Markdown / HTML / EPUB / TXT），保留原文件 ID、
  /// 物理路径、书籍索引、书签、阅读进度与当前排序位置。
  Future<ReadingDocument> renameDocument(
    ReadingDocument document,
    String newTitle,
  ) async {
    final trimmed = newTitle.trim();
    if (trimmed.isEmpty || trimmed == '.' || trimmed == '..') {
      throw const FormatException('文件名称不能为空');
    }
    if (trimmed.contains('/') || trimmed.contains('\\')) {
      throw const FormatException('文件名称不能包含路径分隔符');
    }
    if (trimmed == document.title) return document;
    final folderId = document.folderId;
    if (folderId == null) {
      throw StateError('未索引的文档无法直接重命名');
    }
    final db = await index;
    final row = await db.packageDocument(folderId, document.id);
    if (row == null) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '要重命名的文件不存在',
      );
    }
    final now = DateTime.now();
    final logicalPath = _renamedLogicalPath(
      document,
      trimmed,
      document.kind.extension,
    );
    final record = DocumentRecord(
      id: document.id,
      folderId: folderId,
      name: trimmed,
      kind: document.kind.name,
      relativePath: row['relative_path']! as String,
      logicalPath: logicalPath,
      isPrimary: row['is_primary'] == 1,
      contentHash: row['content_hash']! as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at']! as int),
      updatedAt: now,
      sourceUrl: row['source_url'] as String?,
      origin: row.documentOrigin,
      editedAt: row.documentDate('edited_at'),
      sortOrder: row['sort_order'] as int?,
    );
    await db.updateDocument(record);
    return document.copyWith(
      title: trimmed,
      logicalPath: logicalPath,
      updatedAt: now,
    );
  }

  /// 重命名根文件夹内指定嵌套逻辑子目录（同时更新其全部后代文档与子目录路径）。
  Future<String> renameSubfolder({
    required LibraryFolder rootFolder,
    required String logicalPath,
    required String newName,
  }) async {
    final oldPath = _safeArchivePath(logicalPath.trim());
    if (oldPath == '.') {
      throw const FormatException('不能通过子文件夹操作重命名根文件夹');
    }
    final safeName = newName.trim();
    if (safeName.isEmpty || safeName == '.' || safeName == '..') {
      throw const FormatException('文件夹名称不能为空');
    }
    if (safeName.contains('/') || safeName.contains('\\')) {
      throw const FormatException('文件夹名称不能包含路径分隔符');
    }
    final parentDir = p.posix.dirname(oldPath);
    final newLogicalPath = parentDir == '.'
        ? safeName
        : '$parentDir/$safeName';
    if (newLogicalPath == oldPath) return oldPath;

    final db = await index;
    final rootRow = await db.folder(rootFolder.id);
    if (rootRow == null || rootRow['parent_id'] != null) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '根文件夹不存在',
      );
    }
    final rootPath = rootRow['relative_path']! as String;
    final documentRows = await db.packageDocuments(rootFolder.id);
    final nestedRows = await db.nestedFolders(rootFolder.id);
    final existingDirs = _logicalDirectories(
      documentRows: documentRows,
      nestedRows: nestedRows,
      rootPath: rootPath,
    );
    if (!existingDirs.contains(oldPath)) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '要重命名的子文件夹不存在',
      );
    }
    final lowerTarget = newLogicalPath.toLowerCase();
    final lowerOld = oldPath.toLowerCase();
    final conflict = existingDirs.any(
      (dir) => dir.toLowerCase() == lowerTarget && dir.toLowerCase() != lowerOld,
    );
    if (conflict) {
      throw const DocumentFailure(
        DocumentFailureReason.duplicateFolder,
        '目标位置已存在同名文件夹',
      );
    }

    await db.renameSubfolderPaths(
      rootId: rootFolder.id,
      oldLogicalPath: oldPath,
      newLogicalPath: newLogicalPath,
      newName: safeName,
      updatedAt: DateTime.now(),
    );
    return newLogicalPath;
  }

  Future<void> deleteFolderById(String folderId) async {
    final db = await index;
    final folder = await db.folder(folderId);
    if (folder == null) return;
    final candidateBlobs = await db.resourceBlobPathsForFolder(folderId);
    await db.deleteFolder(folderId);
    await _files.deleteFolder(folder['relative_path']! as String);
    await _releaseUnusedBlobs(db, candidateBlobs);
  }

  /// 删除根文件夹内指定逻辑子目录，以及该目录下的全部文档和显式子目录。
  ///
  /// 文档的物理文件可能位于 `.documents/<id>/`，不能按逻辑目录直接删盘；
  /// 因此先根据 `documents.logical_path` 找出后代并走标准文档删除流程，再
  /// 清理 folders 表中的显式目录记录及其独立物理占位目录。
  Future<void> deleteSubfolder({
    required LibraryFolder rootFolder,
    required String logicalPath,
  }) async {
    final normalized = _safeArchivePath(logicalPath.trim());
    if (normalized == '.') {
      throw const FormatException('不能通过子文件夹操作删除根文件夹');
    }
    final db = await index;
    final rootRow = await db.folder(rootFolder.id);
    if (rootRow == null) return;
    final rootPath = rootRow['relative_path']! as String;
    final rows = await db.packageDocuments(rootFolder.id);
    final descendants = rows
        .where((row) {
          final path = _logicalPath(row, folderPath: rootPath);
          return p.posix.isWithin(normalized, path);
        })
        .toList(growable: false);
    for (final row in descendants) {
      final relativePath = row['relative_path']! as String;
      await deleteDocument(
        ReadingDocument(
          id: row['id']! as String,
          title: row['name']! as String,
          content: '',
          kind: DocumentKind.fromStorage(row['kind']),
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            row['updated_at']! as int,
          ),
          filePath: relativePath,
          folderId: rootFolder.id,
          relativePath: relativePath,
          logicalPath: _logicalPath(row, folderPath: rootPath),
        ),
      );
    }

    // 最后一个文档可能已经让非用户文档包整体被回收。
    if (await db.folder(rootFolder.id) == null) return;
    final detachedBlobs = <String>[];
    for (final row in await db.packageResources(rootFolder.id)) {
      if (row['document_id'] != null) continue;
      final relativePath = row['relative_path']! as String;
      final logicalResourcePath = p.posix.relative(
        relativePath,
        from: rootPath,
      );
      if (!_pathContains(normalized, logicalResourcePath)) continue;
      final removedBlob = await db.deleteResourceByRelativePath(relativePath);
      if (removedBlob != null) {
        detachedBlobs.add(removedBlob);
      } else {
        try {
          await _files.deleteFile(relativePath);
        } on Object {
          // 忽略缺失的旧副本。
        }
      }
    }
    if (detachedBlobs.isNotEmpty) {
      await _releaseUnusedBlobs(db, detachedBlobs);
    }
    final nestedRows = await db.nestedFolders(rootFolder.id);
    final nestedDescendants = nestedRows
        .where((row) {
          final path = row['logical_path']! as String;
          return path == normalized || p.posix.isWithin(normalized, path);
        })
        .toList(growable: false);
    final targetRows = nestedDescendants.where(
      (row) => row['logical_path'] == normalized,
    );
    if (targetRows.isNotEmpty) {
      // 外键级联删除所有显式后代；物理占位目录互不嵌套，需要逐个清理。
      await db.deleteFolder(targetRows.first['id']! as String);
    }
    for (final row in nestedDescendants) {
      await _files.deleteFolder(row['relative_path']! as String);
    }
  }

  Future<MoyueExport> exportMoyue(ReadingDocument document) async {
    final folderId = document.folderId;
    if (folderId == null) throw StateError('文档尚未进入文档包索引');
    return exportMoyueFolder(folderId);
  }

  Future<MoyueExport> exportMoyueFolder(String folderId) async {
    return _exportMoyueFolder(folderId);
  }

  Future<MoyueExport> exportMoyueSubfolder(
    String folderId,
    String logicalPath,
  ) async {
    final normalized = _safeArchivePath(logicalPath.trim());
    if (normalized == '.') throw const FormatException('子文件夹路径不能为空');
    return _exportMoyueFolder(folderId, logicalRoot: normalized);
  }

  Future<MoyueExport> _exportMoyueFolder(
    String folderId, {
    String logicalRoot = '',
  }) async {
    final db = await index;
    final folder = await db.folder(folderId);
    if (folder == null) {
      throw const DocumentFailure(
        DocumentFailureReason.destinationMissing,
        '找不到文档包',
      );
    }
    final base = folder['relative_path']! as String;
    final allDocs = await db.packageDocuments(folderId);
    final docs = logicalRoot.isEmpty
        ? allDocs
        : allDocs
              .where((row) {
                final path = _logicalPath(row, folderPath: base);
                return p.posix.isWithin(logicalRoot, path);
              })
              .toList(growable: false);
    if (docs.isEmpty) {
      throw const DocumentFailure(
        DocumentFailureReason.emptyExport,
        '空文件夹无法导出',
      );
    }
    final documentIds = {for (final row in docs) row['id']! as String};
    final allResources = await db.packageResources(folderId);
    final resources = logicalRoot.isEmpty
        ? allResources
        : allResources
              .where((row) {
                final documentId = row['document_id'] as String?;
                if (documentId != null) return documentIds.contains(documentId);
                final path = p.posix.relative(
                  row['relative_path']! as String,
                  from: base,
                );
                return path == logicalRoot ||
                    p.posix.isWithin(logicalRoot, path);
              })
              .toList(growable: false);
    final archive = <String, Uint8List>{};
    const exportLimits = PackageArchiveLimits();
    var exportBytes = 0;
    void addExportFile(String path, Uint8List bytes) {
      final nextSize =
          exportBytes - (archive[path]?.length ?? 0) + bytes.length;
      if (bytes.length > exportLimits.fileBytes ||
          nextSize > exportLimits.totalBytes ||
          (!archive.containsKey(path) &&
              archive.length >= exportLimits.entries)) {
        throw const DocumentFailure(
          DocumentFailureReason.exportTooLarge,
          '文档包超过安全大小限制，请分批分享',
        );
      }
      archive[path] = bytes;
      exportBytes = nextSize;
    }

    final documentLinks = <String, Set<String>>{};
    final diskFiles = <String, String>{};
    final store = _files;
    final local = store is LocalPackageFileStore ? store : null;
    final documentMeta = <Map<String, Object?>>[];
    final blobsMeta = <String, Map<String, Object?>>{};
    final resourceMeta = <Map<String, Object?>>[];
    final docsById = {for (final row in docs) row['id']! as String: row};
    final exportDocIdByDbId = <String, String>{};

    for (var i = 0; i < docs.length; i++) {
      final row = docs[i];
      final id = row['id']! as String;
      final exportId = 'd${i + 1}';
      exportDocIdByDbId[id] = exportId;
      final logicalPath = _logicalPath(row, folderPath: base);
      final exportedLogicalPath = logicalRoot.isEmpty
          ? logicalPath
          : p.posix.relative(logicalPath, from: logicalRoot);
      final kind = DocumentKind.fromStorage(row['kind']);
      final docExt = kind == DocumentKind.html && _extension(logicalPath) == 'htm'
          ? 'htm'
          : kind.extension;
      final archivePath = 'docs/$exportId.$docExt';
      final relativePath = row['relative_path']! as String;
      if (local != null) {
        diskFiles[archivePath] = await local.resolveLocalFile(relativePath);
      }
      // EPUB contains its own assets. Stream books unchanged, including TXT
      // with a non-UTF-8 encoding. Only Markdown/HTML need link discovery.
      if (local == null || !kind.isBook) {
        final bytes = await _files.readBytes(relativePath);
        if (local == null) addExportFile(archivePath, bytes);
        if (!kind.isBook) {
          documentLinks[id] = _localAssetReferences(decodeImportedText(bytes));
        }
      }
      documentMeta.add({
        'id': exportId,
        'archive_path': archivePath,
        'logical_path': exportedLogicalPath,
        'kind': row['kind'],
        'sha256': row['content_hash'],
        'created_at': row['created_at'],
        if (row['edited_at'] != null) 'edited_at': row['edited_at'],
        if (row['origin'] != null) 'origin': row['origin'],
        if (row['source_url'] != null) 'source_url': row['source_url'],
      });
    }

    Future<String> stageBlob({
      required String hash,
      required String relative,
      required String? blobPath,
      required String fallbackName,
      required String mimeType,
      required int? compressionQuality,
      required Future<Uint8List> Function() loadBytes,
    }) async {
      if (blobsMeta.containsKey(hash)) return hash;
      String? path;
      if (local != null) {
        final source = blobPath != null && blobPath.isNotEmpty && await local.exists(blobPath)
            ? blobPath : relative;
        path = await local.resolveLocalFile(source);
      }
      final info = path == null ? null : await inspectExport(path, hash);
      final bytes = info?.prefix ?? await loadBytes();
      final effectiveHash = info?.hash ?? (hash.isNotEmpty
          ? hash
          : await MoyueHash.bytes(bytes));
      if (blobsMeta.containsKey(effectiveHash)) return effectiveHash;
      final sniffedExt = ImageCompressionService.sniffImageExtension(bytes);
      final nameExt = p.posix
          .extension(fallbackName)
          .toLowerCase()
          .replaceFirst('.', '');
      final ext = (sniffedExt != null && sniffedExt.isNotEmpty)
          ? sniffedExt
          : (nameExt.isNotEmpty ? nameExt : 'bin');
      final archivePath = 'blobs/$effectiveHash.$ext';
      if (path == null) {
        addExportFile(archivePath, bytes);
      } else {
        diskFiles[archivePath] = path;
      }
      blobsMeta[effectiveHash] = {
        'archive_path': archivePath,
        'mime_type': sniffedExt != null ? _mimeType('a.$sniffedExt') : mimeType,
        'size': info?.size ?? bytes.length,
        'optimized': compressionQuality != null,
        'compression_quality': ?compressionQuality,
      };
      return effectiveHash;
    }

    final attachedPairs = <String>{};
    for (final row in resources) {
      final documentId = row['document_id'] as String?;
      final relative = row['relative_path']! as String;
      final attachedDocument = documentId == null ? null : docsById[documentId];
      String logicalPath;
      if (attachedDocument != null) {
        logicalPath = p.posix.relative(
          relative,
          from: p.posix.dirname(attachedDocument['relative_path']! as String),
        );
        attachedPairs.add('$documentId|$relative');
      } else {
        logicalPath = p.posix.relative(relative, from: base);
        if (logicalRoot.isNotEmpty) {
          logicalPath = p.posix.relative(logicalPath, from: logicalRoot);
        }
      }
      final blobHash = await stageBlob(
        relative: relative,
        blobPath: row['blob_path'] as String?,
        hash: (row['content_hash'] as String?) ?? '',
        fallbackName: logicalPath,
        mimeType: (row['mime_type'] as String?) ?? _mimeType(logicalPath),
        compressionQuality: row['compression_quality'] as int?,
        loadBytes: () => _readResourceRowBytes(row),
      );
      resourceMeta.add({
        'document_id': documentId == null ? null : exportDocIdByDbId[documentId],
        'path': logicalPath,
        'blob': blobHash,
      });
    }

    // 把普通 .zip 导入后尚未绑定到具体 document_id 的相对资源（或旧磁盘文件）
    // 也关联到对应导出文档，复用同一份 blobsMeta，不增加任何重复字节。
    final resourcesByRelativePath = <String, Map<String, Object?>>{
      for (final row in allResources) row['relative_path']! as String: row,
    };
    for (final document in docs) {
      final documentId = document['id']! as String;
      final exportDocId = exportDocIdByDbId[documentId]!;
      final documentPath = document['relative_path']! as String;
      for (final link in documentLinks[documentId] ?? const <String>{}) {
        final relative = p.posix.normalize(
          p.posix.join(p.posix.dirname(documentPath), link),
        );
        if (relative != base && !p.posix.isWithin(base, relative)) continue;
        if (!attachedPairs.add('$documentId|$relative')) continue;
        final indexedRow = resourcesByRelativePath[relative];
        String blobHash;
        try {
          blobHash = await stageBlob(
            relative: relative,
            blobPath: indexedRow?['blob_path'] as String?,
            hash: (indexedRow?['content_hash'] as String?) ?? '',
            fallbackName: link,
            mimeType:
                (indexedRow?['mime_type'] as String?) ?? _mimeType(link),
            compressionQuality: indexedRow?['compression_quality'] as int?,
            loadBytes: () => indexedRow != null
                ? _readResourceRowBytes(indexedRow)
                : _files.readBytes(relative),
          );
        } on Object {
          // 断裂链接保持在正文中，不阻止其余内容导出。
          continue;
        }
        resourceMeta.add({
          'document_id': exportDocId,
          'path': link,
          'blob': blobHash,
        });
      }
    }

    final nestedRows = await db.nestedFolders(folderId);
    final exportedFolders = <String>{};
    for (final row in nestedRows) {
      final rawLogical = (row['logical_path'] as String? ?? '').trim();
      if (rawLogical.isEmpty) continue;
      if (logicalRoot.isEmpty) {
        exportedFolders.add(rawLogical);
      } else if (p.posix.isWithin(logicalRoot, rawLogical)) {
        exportedFolders.add(p.posix.relative(rawLogical, from: logicalRoot));
      }
    }
    final sortedFolders = exportedFolders.toList()..sort();

    final primaryRows = docs.where((row) => row['is_primary'] == 1);
    final primary = primaryRows.isEmpty ? docs.first : primaryRows.first;
    final primaryExportId = exportDocIdByDbId[primary['id']! as String]!;
    final meta = {
      'format': 'moyue',
      'format_version': moyueFormatVersion,
      'display_name': logicalRoot.isEmpty
          ? folder['name']
          : p.posix.basename(logicalRoot),
      'marker': logicalRoot.isEmpty ? folder['marker'] : 'shared-subfolder',
      'single': logicalRoot.isEmpty && folder['single'] == 1,
      'primary_document_id': primaryExportId,
      'folders': sortedFolders,
      'documents': documentMeta,
      'blobs': blobsMeta,
      'resources': resourceMeta,
    };
    addExportFile(
      'meta.json',
      Uint8List.fromList(
        utf8.encode(const JsonEncoder.withIndent('  ').convert(meta)),
      ),
    );
    final fileName = '${_safeFileName(logicalRoot.isEmpty ? folder['name']! as String : p.posix.basename(logicalRoot))}.moyue';
    if (local != null) {
      return MoyueExport.file(
        fileName, await exportPackageFiles(diskFiles, archive, fileName),
      );
    }
    return MoyueExport(
      fileName: fileName,
      bytes: await PackageArchiveCodec.encode(archive),
    );
  }

  Future<Uint8List?> readLinkedResource(
    ReadingDocument document,
    String link,
  ) async {
    try {
      return await _readLinkedResource(document, link);
    } on Object {
      // Missing files, malformed URLs and unavailable indexes are optional
      // resource failures, not document failures.
      return null;
    }
  }

  Future<Uint8List?> _readLinkedResource(
    ReadingDocument document,
    String link,
  ) async {
    final trimmed = link.trim();
    if (trimmed.isEmpty) return null;
    final normalized = trimmed.startsWith('//') ? 'https:$trimmed' : trimmed;
    final uri = Uri.tryParse(normalized);
    if (uri == null) return null;
    if (uri.scheme == 'http' || uri.scheme == 'https') {
      return _readRemoteResource(uri);
    }
    if (uri.scheme == 'data') {
      final bytes = uri.data?.contentAsBytes();
      if (bytes == null ||
          bytes.isEmpty ||
          bytes.length > _maxRemoteResourceBytes) {
        return null;
      }
      return Uint8List.fromList(bytes);
    }
    final paths = await _linkedPaths(document, uri);
    if (paths == null) return null;
    for (final path in paths) {
      try {
        return await _files.readBytes(path);
      } on Object {
        // A missing CAS blob can still have a loose file at its logical path.
      }
    }
    return null;
  }

  Future<DocumentMediaSource?> linkedMedia(
    ReadingDocument document,
    String link,
  ) async {
    try {
      final uri = Uri.tryParse(link.trim());
      if (uri == null || DocumentMediaKind.fromUri(uri) == null) return null;
      final paths = await _linkedPaths(document, uri);
      if (paths == null) return null;
      final store = _files;
      for (final path in paths) {
        if (!await store.exists(path)) continue;
        if (store is LocalPackageFileStore) {
          return DocumentMediaSource.file(await store.resolveLocalFile(path));
        }
        return DocumentMediaSource.memory(await store.readBytes(path));
      }
    } on Object {
      // Unavailable attachments must not interrupt the document.
    }
    return null;
  }

  Future<List<String>?> _linkedPaths(ReadingDocument document, Uri uri) async {
    if (uri.hasScheme || uri.hasAuthority || uri.path.isEmpty) return null;
    final documentPath = document.relativePath;
    final folderId = document.folderId;
    if (documentPath == null || folderId == null) return null;
    var relative = Uri.decodeComponent(uri.path);
    if (relative.startsWith('/') ||
        relative.contains('\\') ||
        relative.contains('\x00') ||
        relative.contains(':')) {
      return null;
    }
    if (relative.startsWith('./')) relative = relative.substring(2);
    final folder = await (await index).folder(folderId);
    if (folder == null) return null;
    final folderPath = folder['relative_path']! as String;
    final resolved = p.posix.normalize(
      p.posix.join(p.posix.dirname(documentPath), relative),
    );
    if (resolved != folderPath && !p.posix.isWithin(folderPath, resolved)) {
      return null;
    }
    try {
      final resourceRow = await (await index).resourceByRelativePath(resolved);
      final blobPath = resourceRow?['blob_path'] as String?;
      if (blobPath != null && blobPath.isNotEmpty) {
        return [blobPath, resolved];
      }
    } on Object {
      // 索引不可用或 CAS 缺失时回退按逻辑路径直接读盘。
    }
    return [resolved];
  }

  Future<Uint8List?> _readRemoteResource(Uri uri) async {
    final client =
        debugRemoteClientOverride ??
        _httpClient ??
        (_ownedHttpClient ??= http.Client());
    try {
      final response = await client
          .get(
            uri,
            headers: {
              'user-agent':
                  'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36',
              if (uri.hasAuthority) 'referer': '${uri.origin}/',
              'accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
            },
          )
          .timeout(const Duration(seconds: 12));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }
      final bytes = response.bodyBytes;
      if (bytes.isEmpty || bytes.length > _maxRemoteResourceBytes) return null;
      return bytes;
    } on Object {
      return null;
    }
  }

  static const String _rssDefaultMarker = 'rss-feed';
  static const String _rssCustomTitleMarker = 'rss-feed:custom-title';
  static final String _emptyContentHash = sha256.convert(const []).toString();

  Future<List<FeedSource>> loadFeedSources() async {
    final rows = await (await index).rssDocuments();
    return rows
        .map((row) {
          final marker = row['marker'] as String?;
          final contentHash = row['content_hash'] as String?;
          final updatedAtMs = row['updated_at'] as int?;
          final hasCachedXml =
              contentHash != null && contentHash != _emptyContentHash;
          return FeedSource(
            id: row['folder_id']! as String,
            title: row['name']! as String,
            url: Uri.parse(row['source_url']! as String),
            rawFilePath: row['relative_path']! as String,
            hasCustomTitle: marker == _rssCustomTitleMarker,
            indexHash: hasCachedXml ? contentHash : null,
            lastRefreshedAt: hasCachedXml && updatedAtMs != null
                ? DateTime.fromMillisecondsSinceEpoch(updatedAtMs)
                : null,
          );
        })
        .toList(growable: false);
  }

  Future<FeedSource> saveFeed(FeedSource source, String xml) async {
    final now = DateTime.now();
    final folderId = source.id;
    final folderPath = 'rss/$folderId';
    final relativePath = '$folderPath/feed.xml';
    final data = Uint8List.fromList(utf8.encode(xml));
    final folder = FolderRecord(
      id: folderId,
      category: 'rss',
      name: source.title,
      single: true,
      marker: source.hasCustomTitle ? _rssCustomTitleMarker : _rssDefaultMarker,
      relativePath: folderPath,
      entryCount: 1,
      createdAt: now,
      updatedAt: now,
    );
    final document = DocumentRecord(
      id: '$folderId-feed',
      folderId: folderId,
      name: source.title,
      kind: 'rss',
      relativePath: relativePath,
      logicalPath: 'feed.xml',
      isPrimary: true,
      contentHash: await MoyueHash.bytes(data),
      createdAt: now,
      updatedAt: now,
      sourceUrl: source.url.toString(),
    );
    await (await index).upsertRss(
      folder: folder,
      document: document,
      writeFile: () => _files.writeFiles({relativePath: data}),
    );
    return source.copyWith(
      rawFilePath: relativePath,
      indexHash: document.contentHash,
      lastRefreshedAt: xml.isEmpty ? null : now,
      clearLastRefreshedAt: xml.isEmpty,
    );
  }

  Future<String?> readFeed(FeedSource source) async {
    final path = source.rawFilePath;
    if (path == null) return null;
    try {
      return await _files.readText(path);
    } on Object {
      return null;
    }
  }

  Future<Uint8List?> readFeedIcon(FeedSource source) async {
    try {
      final bytes = await _files.readBytes('rss/${source.id}/icon.bin');
      return bytes.isEmpty ? null : bytes;
    } on Object {
      return null;
    }
  }

  Future<void> saveFeedIcon(FeedSource source, Uint8List bytes) async {
    if (bytes.isEmpty) return;
    await _files.writeFiles({'rss/${source.id}/icon.bin': bytes});
  }

  Future<void> deleteFeed(FeedSource source) async {
    final folder = await (await index).folder(source.id);
    if (folder == null) return;
    await _files.deleteFolder(folder['relative_path']! as String);
    await (await index).deleteFolder(source.id);
  }

  Future<String> _ensureNestedFolderPath({
    required MoyueIndexDatabase db,
    required Map<String, Object?> rootRow,
    required String logicalPath,
  }) async {
    if (logicalPath.isEmpty) return rootRow['id']! as String;
    var parentId = rootRow['id']! as String;
    var accumulatedPath = '';
    for (final segment
        in logicalPath.split('/').where((part) => part.isNotEmpty)) {
      accumulatedPath = accumulatedPath.isEmpty
          ? segment
          : p.posix.join(accumulatedPath, segment);
      final existing = await db.nestedFolder(
        rootRow['id']! as String,
        accumulatedPath,
      );
      if (existing != null) {
        parentId = existing['id']! as String;
        continue;
      }
      // ZIP/.moyue 导入形成的目录可能只存在于 documents.logical_path。
      // 在目录成为移动目标时补出显式 folders 行，空目录语义才能持久化。
      final materializedAt = DateTime.now();
      final materializedId =
          '${materializedAt.microsecondsSinceEpoch}-${sha256.convert(utf8.encode(accumulatedPath)).toString().substring(0, 8)}-subfolder';
      final materializedRelativePath = p.posix.join(
        rootRow['relative_path']! as String,
        '.folders',
        materializedId,
      );
      await db.insertPackage(
        folder: FolderRecord(
          id: materializedId,
          category: rootRow['category']! as String,
          name: segment,
          single: false,
          marker: 'nested-folder',
          relativePath: materializedRelativePath,
          entryCount: 0,
          createdAt: materializedAt,
          updatedAt: materializedAt,
          parentId: parentId,
          logicalPath: accumulatedPath,
        ),
        documents: const [],
        resources: const [],
        writeFiles: () => _files.createFolder(materializedRelativePath),
      );
      parentId = materializedId;
    }
    return parentId;
  }

  String _normalizeLogicalDirectory(String value) {
    final normalized = p.posix.normalize(value.trim().replaceAll('\\', '/'));
    if (normalized == '.') return '';
    if (normalized.startsWith('../') || p.posix.isAbsolute(normalized)) {
      throw const FormatException('目标文件夹路径不安全');
    }
    return normalized;
  }

  bool _pathContains(String parent, String candidate) =>
      candidate == parent || p.posix.isWithin(parent, candidate);

  String _replacePathPrefix(
    String path,
    String previousPrefix,
    String nextPrefix,
  ) {
    if (path == previousPrefix) return nextPrefix;
    final suffix = p.posix.relative(path, from: previousPrefix);
    return p.posix.join(nextPrefix, suffix);
  }

  Set<String> _logicalDirectories({
    required List<Map<String, Object?>> documentRows,
    required List<Map<String, Object?>> nestedRows,
    required String rootPath,
  }) {
    final directories = <String>{};
    void addWithParents(String value) {
      var current = value;
      while (current.isNotEmpty && current != '.') {
        directories.add(current);
        final parent = p.posix.dirname(current);
        current = parent == '.' ? '' : parent;
      }
    }

    for (final row in nestedRows) {
      addWithParents(row['logical_path']! as String);
    }
    for (final row in documentRows) {
      addWithParents(p.posix.dirname(_logicalPath(row, folderPath: rootPath)));
    }
    return directories;
  }

  List<int> bytesForId(
    String sourceName,
    PackagePayload entries,
  ) => utf8.encode(
    '$sourceName:${entries.keys.join('|')}:${entries.sizes.values.fold<int>(0, (sum, value) => sum + value)}',
  );

  String _safeArchivePath(String value) {
    return PackageArchiveCodec.safePath(value);
  }

  String _extension(String value) =>
      p.extension(value).replaceFirst('.', '').toLowerCase();
  bool _isDocument(String value) {
    final ext = _extension(value);
    return DocumentImportPolicy.textExtensions.contains(ext) ||
        DocumentImportPolicy.bookExtensions.contains(ext);
  }

  DocumentKind _kindFor(String value) => switch (_extension(value)) {
    'html' || 'htm' => DocumentKind.html,
    'epub' => DocumentKind.epub,
    'txt' => DocumentKind.txt,
    _ => DocumentKind.markdown,
  };

  String _categoryFor(DocumentKind kind) => switch (kind) {
    DocumentKind.html => 'html',
    DocumentKind.epub || DocumentKind.txt => 'book',
    DocumentKind.markdown => 'markdown',
  };

  String _safeFileName(String value) =>
      value.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

  String _logicalPath(Map<String, Object?> row, {required String folderPath}) {
    final stored = row['logical_path'] as String?;
    if (stored != null && stored.trim().isNotEmpty) return stored;
    return p.posix.relative(row['relative_path']! as String, from: folderPath);
  }

  String _renamedLogicalPath(
    ReadingDocument document,
    String title,
    String extension,
  ) {
    final previous = document.logicalPath;
    final parent = previous == null ? '.' : p.posix.dirname(previous);
    final fileName = '${_safeFileName(title)}.$extension';
    return parent == '.' ? fileName : p.posix.join(parent, fileName);
  }

  Set<String> _localAssetReferences(String content) {
    final links = extractImageReferences(content);
    void addLocal(String raw, {bool mediaOnly = false}) {
      final uri = Uri.tryParse(raw);
      if (uri == null ||
          uri.hasScheme ||
          uri.hasAuthority ||
          raw.startsWith('/')) {
        return;
      }
      if (mediaOnly && DocumentMediaKind.fromUri(uri) == null) return;
      try {
        final path = Uri.decodeComponent(uri.path)
            .replaceFirst(RegExp(r'^\./'), '');
        if (path.isNotEmpty &&
            !path.startsWith('/') &&
            !path.contains('\\') &&
            !path.contains(':')) {
          links.add(path);
        }
      } on FormatException {
        // Ignore a malformed optional attachment.
      }
    }

    final mediaLink = RegExp(r'\[[^\]]*\]\(\s*(?:<([^>]+)>|([^\s)]+))');
    for (final match in mediaLink.allMatches(content)) {
      addLocal(match.group(1) ?? match.group(2)!, mediaOnly: true);
    }
    final htmlAsset = RegExp(
      r'''<(link|script|video|audio|source|a)\b[^>]*>''',
      caseSensitive: false,
    );
    final attribute = RegExp(
      r'''\s(?:href|src)\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s>]+))''',
      caseSensitive: false,
    );
    for (final match in htmlAsset.allMatches(content)) {
      for (final attr in attribute.allMatches(match[0]!)) {
        addLocal(
          attr.group(1) ?? attr.group(2) ?? attr.group(3)!,
          mediaOnly: match[1]!.toLowerCase() == 'a',
        );
      }
    }
    final cssAsset = RegExp(
      r'''url\(\s*(["']?)([^"')]+)\1\s*\)''',
      caseSensitive: false,
    );
    for (final match in cssAsset.allMatches(content)) {
      final raw = match.group(2)!.trim();
      final uri = Uri.tryParse(raw);
      if (uri == null || uri.hasScheme || raw.startsWith('/')) continue;
      links.add(raw.startsWith('./') ? raw.substring(2) : uri.path);
    }
    return links;
  }

  bool _isPrivateDocumentPath(String path, String documentId) =>
      path.contains('/.documents/$documentId/');

  String _mimeType(String path) {
    return switch (_extension(path)) {
      'png' => 'image/png',
      'jpg' || 'jpeg' => 'image/jpeg',
      'gif' => 'image/gif',
      'webp' => 'image/webp',
      'svg' => 'image/svg+xml',
      'avif' => 'image/avif',
      'bmp' => 'image/bmp',
      'ico' => 'image/x-icon',
      'css' => 'text/css',
      'js' => 'text/javascript',
      _ => documentMediaTypes[_extension(path)] ?? 'application/octet-stream',
    };
  }
}
