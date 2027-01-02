import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/book/book_store.dart';
import 'package:moyue_application/services/book/txt_reader_source.dart';
import 'package:moyue_application/services/database/moyue_index_database.dart';
import 'package:moyue_application/services/document_media.dart';
import 'package:moyue_application/services/image_compression_service.dart';
import 'package:moyue_application/services/package_import_task.dart';
import 'package:moyue_application/services/package_payload.dart';
import 'package:moyue_application/services/reader_cache_service.dart';
import 'package:moyue_application/services/rss_image_batch.dart';
import 'package:moyue_application/services/storage/cas_blob_store.dart';
import 'package:moyue_application/services/storage/document_content_store.dart';
import 'package:moyue_application/services/storage/document_save_stub.dart'
    if (dart.library.io) 'package:moyue_application/services/storage/document_save_io.dart';
import 'package:moyue_application/services/storage/feed_store.dart';
import 'package:moyue_application/services/storage/library_tree_store.dart';
import 'package:moyue_application/services/storage/linked_resource_loader.dart';
import 'package:moyue_application/services/storage/package_export_service.dart';
import 'package:moyue_application/services/storage/package_file_store.dart';
import 'package:moyue_application/services/storage/package_file_store_base.dart';
import 'package:moyue_application/services/storage/package_import_service.dart';
import 'package:moyue_application/services/storage/package_path_utils.dart'
    as package_paths;

export 'package:moyue_application/services/storage/package_export_service.dart'
    show MoyueExport;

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

  final PackageFileStore _files;
  final Future<List<ReadingDocument>> Function()? _documentsLoader;
  final http.Client? _httpClient;
  final ImageCompressionService _imageCompressor;
  MoyueIndexDatabase? _index;
  late final readerCache = ReaderCacheService(() => index);

  /// 编辑器插入图片允许的扩展名。
  static const Set<String> imageExtensions =
      package_paths.packageImageExtensions;

  /// 编辑器插入图片统一存放的子目录（相对文档所在目录）。
  static const String imageDirName = package_paths.packageImageDirName;

  /// 全局内容寻址（CAS）图片共享池根目录。
  static const String blobDirName = package_paths.packageBlobDirName;

  /// 当前唯一支持的 `.moyue` 文档包格式主版本号。
  static const int moyueFormatVersion = package_paths.moyueFormatVersion;

  Future<MoyueIndexDatabase>? _opening;

  Future<MoyueIndexDatabase> get index => _opening ??= _openIndex();

  Future<MoyueIndexDatabase> _openIndex() async {
    try {
      final db = _index ??= MoyueIndexDatabase(await _files.databasePath());
      final store = _files;
      if (store is LocalPackageFileStore) await recoverDocumentSaves(store, db);
      return db;
    } catch (_) {
      _opening = null;
      rethrow;
    }
  }

  Future<void> close() async {
    await readerCache.flush();
    readerCache.clearMemory();
    await _index?.close();
    _opening = null;
    _index = null;
    _resources.close();
  }

  late final _blobs = CasBlobStore(
    _files,
    () => index,
    _imageCompressor,
    documentsLoader: _documentsLoader,
  );
  late final _books = BookStore(_files, () => index);
  late final _importer = PackageImportService(
    _files,
    () => index,
    _blobs,
    _imageCompressor,
  );
  late final _content = DocumentContentStore(
    _files,
    () => index,
    _blobs,
    _books,
    _importer,
  );
  late final _tree = LibraryTreeStore(_files, () => index, _blobs, _content);
  late final _exporter = PackageExportService(_files, () => index, _blobs);
  late final _resources = LinkedResourceLoader(
    _files,
    () => index,
    () => debugRemoteClientOverride ?? _httpClient,
  );
  late final _feeds = FeedStore(_files, () => index);

  /// 扫描 `blobs/` 共享池，删除不再被任何文档资源引用的孤儿文件。
  Future<int> sweepOrphanBlobs() => _blobs.sweepOrphanBlobs();

  /// 把编辑器选中的图片经压缩与全局内容哈希去重后存入 CAS 池，
  /// 返回可直接用于 Markdown 的相对链接（如 `images/xxx.webp`）。
  Future<String?> saveImageResource({
    required ReadingDocument document,
    required String fileName,
    required Uint8List bytes,
  }) => _blobs.saveImageResource(
    document: document,
    fileName: fileName,
    bytes: bytes,
  );

  /// 清理文档所在目录 images/ 下未被引用的图片（同时覆盖传统目录文件与 CAS 索引资源）。
  Future<int> cleanupUnreferencedImages(
    ReadingDocument document, {
    String? pendingContent,
  }) => _blobs.cleanupUnreferencedImages(
    document,
    pendingContent: pendingContent,
  );

  /// 从 Markdown / HTML 文本中提取本地图片引用，
  /// 归一化为相对文档目录的链接（忽略网络与 data: URI）。
  @visibleForTesting
  static Set<String> extractImageReferences(
    String content, {
    DocumentKind kind = DocumentKind.markdown,
    bool includeAttachments = false,
  }) => package_paths.extractPackageImageReferences(
    content,
    kind: kind,
    includeAttachments: includeAttachments,
  );

  Future<ReadingDocument> readDocument(ReadingDocument document) =>
      _content.readDocument(document);

  Future<ReadingDocument> updateTxtEncoding(
    ReadingDocument document,
    String encoding,
  ) => _content.updateTxtEncoding(document, encoding);

  // Opening the library initializes the index. Cache maintenance should not
  // create a new library/database when storage is unavailable.
  Future<void> clearBookCaches() async {
    readerCache.clearMemory();
    await readerCache.flush();
    if (!await hasLibraryDatabase(_files)) return;
    await (await index).clearBookCaches();
  }

  Future<String?> localBookPath(ReadingDocument document) =>
      _books.localBookPath(document);
  Future<TxtReaderSource?> openTxtReader(ReadingDocument document) =>
      _books.openTxtReader(document);
  Future<Uint8List> readDocumentBytes(ReadingDocument document) =>
      _books.readDocumentBytes(document);
  Future<Uint8List?> readBlobBytes(String blobPath) =>
      _books.readBlobBytes(blobPath);
  Future<BookIndexData?> loadBookIndex(ReadingDocument document) =>
      _books.loadBookIndex(document);
  Future<List<BookBookmark>> loadBookBookmarks(String documentId) =>
      _books.loadBookBookmarks(documentId);
  Future<BookBookmark> addBookBookmark({
    required String documentId,
    required int chapterIndex,
    required int charOffset,
    required double fraction,
    required String chapterTitle,
    required String excerpt,
    BookContentPosition? contentPosition,
  }) => _books.addBookBookmark(
    documentId: documentId,
    chapterIndex: chapterIndex,
    charOffset: charOffset,
    fraction: fraction,
    chapterTitle: chapterTitle,
    excerpt: excerpt,
    contentPosition: contentPosition,
  );
  Future<void> deleteBookBookmark(String bookmarkId) =>
      _books.deleteBookBookmark(bookmarkId);

  Future<List<ReadingDocument>> loadDocuments() => _content.loadDocuments();

  Future<List<LibraryFolder>> loadFolders() => _content.loadFolders();

  Future<void> reorderRootFolders(List<String> orderedFolderIds) =>
      _tree.reorderRootFolders(orderedFolderIds);

  Future<void> reorderDocuments(List<String> orderedDocumentIds) =>
      _tree.reorderDocuments(orderedDocumentIds);

  Future<void> reorderSubfolders({
    required LibraryFolder rootFolder,
    required List<String> orderedSubfolderPaths,
  }) => _tree.reorderSubfolders(
    rootFolder: rootFolder,
    orderedSubfolderPaths: orderedSubfolderPaths,
  );

  Future<void> createFolder(String name) => _tree.createFolder(name);

  Future<String> createSubfolder({
    required LibraryFolder rootFolder,
    required String parentPath,
    required String name,
  }) => _tree.createSubfolder(
    rootFolder: rootFolder,
    parentPath: parentPath,
    name: name,
  );

  Future<ReadingDocument> importIntoFolder({
    PackageImportTask? task,
    required LibraryFolder folder,
    required String fileName,
    required Uint8List bytes,
    String logicalDirectory = '',
    DocumentOrigin origin = DocumentOrigin.imported,
  }) => _importer.importIntoFolder(
    task: task,
    folder: folder,
    fileName: fileName,
    bytes: bytes,
    logicalDirectory: logicalDirectory,
    origin: origin,
  );

  Future<ReadingDocument> importFile(
    String fileName,
    Uint8List bytes, {
    PackageImportTask? task,
  }) => _importer.importFile(fileName, bytes, task: task);

  Future<ReadingDocument> importArchive(
    String fileName,
    Stream<List<int>> input, {
    String? path,
    PackageImportTask? task,
    LibraryFolder? folder,
    String logicalDirectory = '',
  }) => _importer.importArchive(
    fileName,
    input,
    path: path,
    task: task,
    folder: folder,
    logicalDirectory: logicalDirectory,
  );

  Future<List<ReadingDocument>> importPackageIntoFolder({
    required LibraryFolder folder,
    PackageImportTask? task,
    required String fileName,
    required Uint8List bytes,
    String logicalDirectory = '',
  }) => _importer.importPackageIntoFolder(
    folder: folder,
    task: task,
    fileName: fileName,
    bytes: bytes,
    logicalDirectory: logicalDirectory,
  );

  Future<List<ReadingDocument>> moveImportedPackage(
    ReadingDocument importedPrimary,
    LibraryFolder folder,
    String logicalDirectory, {
    PackageImportTask? task,
  }) => _tree.moveImportedPackage(
    importedPrimary,
    folder,
    logicalDirectory,
    task: task,
  );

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
  }) => _content.saveMarkdown(
    title: title,
    content: content,
    existing: existing,
    background: background,
    attachedImages: attachedImages,
    stagedImages: stagedImages,
    cleanupUnusedImages: cleanupUnusedImages,
    compressAttachedImages: compressAttachedImages,
    attachedImageCompressionQualities: attachedImageCompressionQualities,
  );

  Future<ReadingDocument> saveTxt({
    required String title,
    required String content,
    ReadingDocument? existing,
    String? encoding,
  }) => _content.saveTxt(
    title: title,
    content: content,
    existing: existing,
    encoding: encoding,
  );

  Future<ReadingDocument> moveDocument({
    required ReadingDocument document,
    required LibraryFolder target,
    String? targetLogicalPath,
    bool preserveSourceFolder = false,
  }) => _tree.moveDocument(
    document: document,
    target: target,
    targetLogicalPath: targetLogicalPath,
    preserveSourceFolder: preserveSourceFolder,
  );

  Future<ReadingDocument> moveDocumentToLibrary(ReadingDocument document) =>
      _tree.moveDocumentToLibrary(document);

  Future<String> moveSubfolder({
    required LibraryFolder sourceRoot,
    required String logicalPath,
    required LibraryFolder targetRoot,
    String targetParentPath = '',
  }) => _tree.moveSubfolder(
    sourceRoot: sourceRoot,
    logicalPath: logicalPath,
    targetRoot: targetRoot,
    targetParentPath: targetParentPath,
  );

  Future<LibraryFolder> moveSubfolderToLibrary({
    required LibraryFolder sourceRoot,
    required String logicalPath,
  }) => _tree.moveSubfolderToLibrary(
    sourceRoot: sourceRoot,
    logicalPath: logicalPath,
  );

  Future<String> moveRootFolder({
    required LibraryFolder sourceRoot,
    required LibraryFolder targetRoot,
    String targetParentPath = '',
  }) => _tree.moveRootFolder(
    sourceRoot: sourceRoot,
    targetRoot: targetRoot,
    targetParentPath: targetParentPath,
  );

  Future<void> deleteDocument(ReadingDocument document) =>
      _tree.deleteDocument(document);

  Future<void> renameFolder(String folderId, String name) =>
      _tree.renameFolder(folderId, name);

  Future<ReadingDocument> renameDocument(
    ReadingDocument document,
    String newTitle,
  ) => _tree.renameDocument(document, newTitle);

  Future<String> renameSubfolder({
    required LibraryFolder rootFolder,
    required String logicalPath,
    required String newName,
  }) => _tree.renameSubfolder(
    rootFolder: rootFolder,
    logicalPath: logicalPath,
    newName: newName,
  );

  Future<void> deleteFolderById(String folderId) =>
      _tree.deleteFolderById(folderId);

  Future<void> deleteSubfolder({
    required LibraryFolder rootFolder,
    required String logicalPath,
  }) => _tree.deleteSubfolder(
    rootFolder: rootFolder,
    logicalPath: logicalPath,
  );

  Future<MoyueExport> exportMoyue(ReadingDocument document) =>
      _exporter.exportMoyue(document);

  Future<MoyueExport> exportMoyueFolder(String folderId) =>
      _exporter.exportMoyueFolder(folderId);

  Future<MoyueExport> exportMoyueSubfolder(
    String folderId,
    String logicalPath,
  ) => _exporter.exportMoyueSubfolder(folderId, logicalPath);

  Future<Uint8List?> readLinkedResource(ReadingDocument document, String link) =>
      _resources.readLinkedResource(document, link);

  Future<DocumentMediaSource?> linkedMedia(
    ReadingDocument document,
    String link,
  ) => _resources.linkedMedia(document, link);

  Future<List<FeedSource>> loadFeedSources() => _feeds.loadFeedSources();
  Future<FeedSource> saveFeed(FeedSource source, String xml) =>
      _feeds.saveFeed(source, xml);
  Future<String?> readFeed(FeedSource source) => _feeds.readFeed(source);
  Future<Uint8List?> readFeedIcon(FeedSource source) =>
      _feeds.readFeedIcon(source);
  Future<void> saveFeedIcon(FeedSource source, Uint8List bytes) =>
      _feeds.saveFeedIcon(source, bytes);
  Future<void> deleteFeed(FeedSource source) => _feeds.deleteFeed(source);

  List<int> bytesForId(String sourceName, PackagePayload entries) =>
      package_paths.bytesForPackageId(sourceName, entries);
}
