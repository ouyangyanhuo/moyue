import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/book/txt_reader_source.dart';
import 'package:moyue_application/services/database/moyue_index_database.dart';
import 'package:moyue_application/services/document_package_service.dart';
import 'package:moyue_application/services/package_import_task.dart';
import 'package:moyue_application/services/document_media.dart';
import 'package:moyue_application/services/rss_article_cache_service.dart';
import 'package:moyue_application/services/reader_cache_service.dart';
import 'package:moyue_application/services/storage/storage_backend.dart';
import 'package:moyue_application/services/storage/storage_backend_base.dart';

class PartialMoveFailure implements Exception {
  const PartialMoveFailure(this.completed, this.remaining, this.cause);
  final int completed;
  final int remaining;
  final Object cause;

  @override
  String toString() => 'PartialMoveFailure($completed completed): $cause';
}

class MoyueStorageService extends ChangeNotifier {
  MoyueStorageService._()
    : _backend = createStorageBackend(),
      _packages = DocumentPackageService();

  @visibleForTesting
  MoyueStorageService.forTesting({
    required MoyueStorageBackend backend,
    required DocumentPackageService packages,
  }) : // Keep the injected dependency names public for callers.
       // ignore: prefer_initializing_formals
       _backend = backend,
       // ignore: prefer_initializing_formals
       _packages = packages;

  static final instance = MoyueStorageService._();
  final MoyueStorageBackend _backend;
  final DocumentPackageService _packages;
  Future<List<ReadingDocument>>? _documentIndex;
  Future<List<LibraryFolder>>? _folderIndex;
  int _indexGeneration = 0;

  /// Non-null only during a synchronous save notification. Observers can patch
  /// the matching row without loading unrelated documents or their contents.
  ReadingDocument? get changedDocument => _changedDocument;
  ReadingDocument? _changedDocument;

  @override
  void notifyListeners() {
    _indexGeneration++;
    _documentIndex = null;
    _folderIndex = null;
    super.notifyListeners();
  }

  Future<ReadingDocument> readDocument(ReadingDocument document) =>
      document.folderId == null
      ? _backend.readDocument(document)
      : _packages.readDocument(document);

  Future<void> clearBookCaches() => _packages.clearBookCaches();
  ReaderCacheService get readerCache => _packages.readerCache;

  Future<String?> localBookPath(ReadingDocument document) =>
      _packages.localBookPath(document);

  Future<TxtReaderSource?> openTxtReader(ReadingDocument document) =>
      _packages.openTxtReader(document);

  Future<Uint8List> readDocumentBytes(ReadingDocument document) =>
      _packages.readDocumentBytes(document);

  Future<Uint8List?> readBookCover(String path) async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        final preview = await (await _packages.index).coverPreview(path);
        if (preview != null) return preview;
      } on Object {
        // Old books and cleared or unavailable caches use the original.
      }
    }
    return readBlobBytes(path);
  }

  Future<Uint8List?> readBlobBytes(String blobPath) =>
      _packages.readBlobBytes(blobPath);

  Future<BookIndexData?> loadBookIndex(ReadingDocument document) =>
      _packages.loadBookIndex(document);

  Future<ReadingDocument> updateTxtEncoding(
    ReadingDocument document,
    String encoding,
  ) async {
    final result = await _packages.updateTxtEncoding(document, encoding);
    _changedDocument = result;
    try {
      notifyListeners();
    } finally {
      _changedDocument = null;
    }
    return result;
  }

  Future<List<BookBookmark>> loadBookBookmarks(String documentId) =>
      _packages.loadBookBookmarks(documentId);

  Future<BookBookmark> addBookBookmark({
    required String documentId,
    required int chapterIndex,
    required int charOffset,
    required double fraction,
    required String chapterTitle,
    required String excerpt,
    BookContentPosition? contentPosition,
  }) => _packages.addBookBookmark(
    documentId: documentId,
    chapterIndex: chapterIndex,
    charOffset: charOffset,
    fraction: fraction,
    chapterTitle: chapterTitle,
    excerpt: excerpt,
    contentPosition: contentPosition,
  );

  Future<void> deleteBookBookmark(String bookmarkId) =>
      _packages.deleteBookBookmark(bookmarkId);

  Future<List<ReadingDocument>> loadDocuments() {
    final generation = _indexGeneration;
    return _documentIndex ??= _loadDocumentIndex().onError((error, stack) {
      if (generation == _indexGeneration) _documentIndex = null;
      Error.throwWithStackTrace(error!, stack);
    });
  }

  Future<List<ReadingDocument>> _loadDocumentIndex() async {
    final results = await Future.wait<List<ReadingDocument>>([
      _packages.loadDocuments(),
      _backend.loadDocuments(),
    ]);
    return [...results[0], ...results[1]]..sort((a, b) {
      final ao = a.sortOrder;
      final bo = b.sortOrder;
      if (ao == null && bo != null) return -1;
      if (ao != null && bo == null) return 1;
      if (ao != null && bo != null && ao != bo) return ao.compareTo(bo);
      return b.updatedAt.compareTo(a.updatedAt);
    });
  }

  Future<List<LibraryFolder>> loadFolders() {
    final generation = _indexGeneration;
    return _folderIndex ??= _packages
        .loadFolders()
        .onError((error, stack) {
          if (generation == _indexGeneration) _folderIndex = null;
          Error.throwWithStackTrace(error!, stack);
        });
  }

  Future<void> createFolder(String name) async {
    await _packages.createFolder(name);
    notifyListeners();
  }

  Future<void> createSubfolder({
    required LibraryFolder rootFolder,
    required String parentPath,
    required String name,
  }) async {
    await _packages.createSubfolder(
      rootFolder: rootFolder,
      parentPath: parentPath,
      name: name,
    );
    notifyListeners();
  }

  Future<void> deleteFolder(LibraryFolder folder) async {
    try {
      await _packages.deleteFolderById(folder.id);
      for (final doc in folder.documents) {
        unawaited(RssArticleCacheService.instance.unlinkByDocumentId(doc.id));
      }
    } finally {
      // An index entry may have been removed before file cleanup failed.
      notifyListeners();
    }
  }

  Future<void> deleteSubfolder({
    required LibraryFolder rootFolder,
    required String logicalPath,
  }) async {
    try {
      await _packages.deleteSubfolder(
        rootFolder: rootFolder,
        logicalPath: logicalPath,
      );
      final prefix = '$logicalPath/';
      for (final doc in rootFolder.documents) {
        final path = doc.logicalPath;
        if (path != null && (path == logicalPath || path.startsWith(prefix))) {
          unawaited(RssArticleCacheService.instance.unlinkByDocumentId(doc.id));
        }
      }
    } finally {
      notifyListeners();
    }
  }

  Future<void> renameFolder(LibraryFolder folder, String name) async {
    await _packages.renameFolder(folder.id, name);
    notifyListeners();
  }

  Future<ReadingDocument> renameDocument(
    ReadingDocument document,
    String newTitle,
  ) async {
    final renamed = await _packages.renameDocument(document, newTitle);
    notifyListeners();
    return renamed;
  }

  Future<String> renameSubfolder({
    required LibraryFolder rootFolder,
    required String logicalPath,
    required String newName,
  }) async {
    final nextPath = await _packages.renameSubfolder(
      rootFolder: rootFolder,
      logicalPath: logicalPath,
      newName: newName,
    );
    notifyListeners();
    return nextPath;
  }

  Future<ReadingDocument> importIntoFolder({
    required LibraryFolder folder,
    required String fileName,
    required Uint8List bytes,
    String logicalDirectory = '',
  }) async {
    final document = await _packages.importIntoFolder(
      folder: folder,
      fileName: fileName,
      bytes: bytes,
      logicalDirectory: logicalDirectory,
    );
    notifyListeners();
    return document;
  }

  Future<ReadingDocument> createMarkdownInFolder({
    required LibraryFolder folder,
    required String title,
    String content = '',
    String logicalDirectory = '',
  }) async {
    final trimmed = title.trim();
    final fileName = trimmed.toLowerCase().endsWith('.md')
        ? trimmed
        : '$trimmed.md';
    final document = await _packages.importIntoFolder(
      folder: folder,
      fileName: fileName,
      bytes: content.isEmpty
          ? Uint8List(0)
          : Uint8List.fromList(utf8.encode(content)),
      logicalDirectory: logicalDirectory,
      origin: DocumentOrigin.created,
    );
    notifyListeners();
    return document;
  }

  Future<ReadingDocument> saveDocument({
    required String title,
    required String content,
    required DocumentKind kind,
    ReadingDocument? existingDocument,
    String? encoding,
    Map<String, Uint8List> attachedImages = const {},
    bool cleanupUnusedImages = false,
    bool compressAttachedImages = true,
    Map<String, int?> attachedImageCompressionQualities = const {},
  }) async {
    final result = switch (kind) {
      DocumentKind.markdown => await _packages.saveMarkdown(
        title: title,
        content: content,
        existing: existingDocument,
        attachedImages: attachedImages,
        cleanupUnusedImages: cleanupUnusedImages,
        compressAttachedImages: compressAttachedImages,
        attachedImageCompressionQualities: attachedImageCompressionQualities,
      ),
      DocumentKind.txt => await _packages.saveTxt(
        title: title,
        content: content,
        existing: existingDocument,
        encoding: encoding,
      ),
      _ => await _packages.importFile(
        '$title.html',
        Uint8List.fromList(utf8.encode(content)),
      ),
    };
    if (existingDocument != null && existingDocument.folderId == null) {
      await _backend.deleteDocument(existingDocument);
    }
    if (existingDocument?.id == result.id) {
      _changedDocument = result;
      try {
        notifyListeners();
      } finally {
        _changedDocument = null;
      }
    } else {
      notifyListeners();
    }
    return result;
  }

  Future<ReadingDocument> importArchive({
    required String fileName,
    PackageImportTask? task,
    String? path,
    Stream<List<int>> input = const Stream.empty(),
    LibraryFolder? folder,
    String logicalDirectory = '',
  }) async {
    final primary = await _packages.importArchive(
      fileName,
      input,
      path: path,
      task: task,
    );
    final document = folder == null
        ? primary
        : (await _packages.moveImportedPackage(
            primary,
            folder,
            logicalDirectory,
            task: task,
          )).first;
    notifyListeners();
    return document;
  }

  Future<ReadingDocument> importDocumentPackage({
    required String fileName,
    PackageImportTask? task,
    required Uint8List bytes,
    LibraryFolder? folder,
    String logicalDirectory = '',
  }) async {
    final document = folder == null
        ? await _packages.importFile(fileName, bytes, task: task)
        : (await _packages.importPackageIntoFolder(
            folder: folder,
            task: task,
            fileName: fileName,
            bytes: bytes,
            logicalDirectory: logicalDirectory,
          )).first;
    notifyListeners();
    return document;
  }

  Future<MoyueExport> exportMoyue(ReadingDocument document) =>
      _packages.exportMoyue(document);

  Future<MoyueExport> exportFolder(LibraryFolder folder) =>
      _packages.exportMoyueFolder(folder.id);

  Future<MoyueExport> exportSubfolder(
    LibraryFolder rootFolder,
    String logicalPath,
  ) => _packages.exportMoyueSubfolder(rootFolder.id, logicalPath);

  Future<ReadingDocument> moveDocument({
    required ReadingDocument document,
    required LibraryFolder target,
  }) async {
    final moved = await _packages.moveDocument(
      document: document,
      target: target,
    );
    notifyListeners();
    return moved;
  }

  Future<void> reorderRootFolders(List<String> orderedFolderIds) async {
    if (orderedFolderIds.isEmpty) return;
    await _packages.reorderRootFolders(orderedFolderIds);
    notifyListeners();
  }

  Future<void> reorderDocuments(List<String> orderedDocumentIds) async {
    if (orderedDocumentIds.isEmpty) return;
    await _packages.reorderDocuments(orderedDocumentIds);
    notifyListeners();
  }

  Future<void> reorderSubfolders({
    required LibraryFolder rootFolder,
    required List<String> orderedSubfolderPaths,
  }) async {
    if (orderedSubfolderPaths.isEmpty) return;
    await _packages.reorderSubfolders(
      rootFolder: rootFolder,
      orderedSubfolderPaths: orderedSubfolderPaths,
    );
    notifyListeners();
  }

  /// 首页移动只在所有文档和根文件夹移动完成后刷新一次。
  Future<void> moveLibraryItems({
    required List<ReadingDocument> documents,
    required List<LibraryFolder> folders,
    required LibraryFolder target,
    String targetParentPath = '',
  }) async {
    await _moveBatch([
      for (final document in documents)
        if (document.folderId != target.id || targetParentPath.isNotEmpty)
          () => _moveInto(document, target, targetParentPath),
      for (final folder in folders)
        if (folder.id != target.id)
          () => _packages.moveRootFolder(
            sourceRoot: folder,
            targetRoot: target,
            targetParentPath: targetParentPath,
          ),
    ]);
  }

  Future<void> _moveInto(
    ReadingDocument document,
    LibraryFolder target,
    String parent,
  ) async {
    final path = document.logicalPath;
    final name = path == null || path.isEmpty
        ? '${document.title}.${document.kind.extension}'
        : path.split('/').last;
    await _packages.moveDocument(
      document: document,
      target: target,
      targetLogicalPath: parent.isEmpty ? name : '$parent/$name',
    );
  }

  Future<void> _moveBatch(List<Future<void> Function()> moves) async {
    if (moves.isEmpty) return;
    var completed = 0;
    try {
      for (final move in moves) {
        await move();
        completed++;
      }
    } catch (error) {
      if (completed == 0) rethrow;
      throw PartialMoveFailure(completed, moves.length - completed, error);
    } finally {
      // A move can commit before source cleanup fails. Reload even on error.
      notifyListeners();
    }
  }

  Future<String> moveSubfolder({
    required LibraryFolder sourceRoot,
    required String logicalPath,
    required LibraryFolder targetRoot,
    String targetParentPath = '',
  }) async {
    final movedPath = await _packages.moveSubfolder(
      sourceRoot: sourceRoot,
      logicalPath: logicalPath,
      targetRoot: targetRoot,
      targetParentPath: targetParentPath,
    );
    notifyListeners();
    return movedPath;
  }

  Future<LibraryFolder> moveSubfolderToLibrary({
    required LibraryFolder sourceRoot,
    required String logicalPath,
  }) async {
    final promoted = await _packages.moveSubfolderToLibrary(
      sourceRoot: sourceRoot,
      logicalPath: logicalPath,
    );
    notifyListeners();
    return promoted;
  }

  /// 文件夹页的一次移动手势只触发一次刷新，避免目录和文档分批移动时
  /// 页面监听器在中间态反复重建。
  Future<void> moveFolderItems({
    required LibraryFolder sourceRoot,
    required List<ReadingDocument> documents,
    required List<String> subfolderPaths,
    required LibraryFolder? targetRoot,
    String targetParentPath = '',
  }) async {
    final topLevelPaths = subfolderPaths
        .where((path) {
          return !subfolderPaths.any(
            (other) =>
                other != path && (path == other || path.startsWith('$other/')),
          );
        })
        .toList(growable: false);
    final movedDirectorySet = topLevelPaths.toSet();
    final standaloneDocuments = documents.where((document) {
      final logicalPath = document.logicalPath;
      if (logicalPath == null) return true;
      return !movedDirectorySet.any(
        (directory) => logicalPath.startsWith('$directory/'),
      );
    }).toList(growable: false);
    await _moveBatch([
      for (final path in topLevelPaths)
        if (targetRoot == null)
          () => _packages.moveSubfolderToLibrary(
            sourceRoot: sourceRoot,
            logicalPath: path,
          )
        else
          () => _packages.moveSubfolder(
            sourceRoot: sourceRoot,
            logicalPath: path,
            targetRoot: targetRoot,
            targetParentPath: targetParentPath,
          ),
      for (final document in standaloneDocuments)
        if (targetRoot == null)
          () => _packages.moveDocumentToLibrary(document)
        else
          () => _moveInto(document, targetRoot, targetParentPath),
    ]);
  }

  Future<Uint8List?> readLinkedResource(
    ReadingDocument document,
    String link,
  ) => _packages.readLinkedResource(document, link);

  Future<DocumentMediaSource?> linkedMedia(
    ReadingDocument document,
    String link,
  ) => _packages.linkedMedia(document, link);

  /// 把编辑器选中的图片写入文档目录的 images/ 子目录，
  /// 返回 Markdown 相对链接；文档不支持时返回 null。
  Future<String?> saveDocumentImage({
    required ReadingDocument document,
    required String fileName,
    required Uint8List bytes,
  }) {
    return _packages.saveImageResource(
      document: document,
      fileName: fileName,
      bytes: bytes,
    );
  }

  /// 清理文档 images/ 目录下未被同目录任何文档引用的图片。
  /// [pendingContent] 为编辑器未落盘的正文快照，参与引用判定。
  Future<int> cleanupUnreferencedImages(
    ReadingDocument document, {
    String? pendingContent,
  }) {
    return _packages.cleanupUnreferencedImages(
      document,
      pendingContent: pendingContent,
    );
  }

  /// 清理 `blobs/` 中不再被任何文档引用的孤儿图片文件。
  Future<int> sweepOrphanBlobs() => _packages.sweepOrphanBlobs();

  Future<void> deleteDocument(ReadingDocument document) async {
    try {
      await _deleteDocumentSilent(document);
    } finally {
      notifyListeners();
    }
  }

  Future<void> _deleteDocumentSilent(ReadingDocument document) async {
    if (document.folderId == null) {
      await _backend.deleteDocument(document);
    } else {
      await _packages.deleteDocument(document);
    }
    unawaited(
      RssArticleCacheService.instance.unlinkByDocumentId(document.id),
    );
  }

  Future<void> _deleteFolderSilent(LibraryFolder folder) async {
    await _packages.deleteFolderById(folder.id);
    for (final doc in folder.documents) {
      unawaited(RssArticleCacheService.instance.unlinkByDocumentId(doc.id));
    }
  }

  Future<void> _deleteSubfolderSilent({
    required LibraryFolder rootFolder,
    required String logicalPath,
  }) async {
    await _packages.deleteSubfolder(
      rootFolder: rootFolder,
      logicalPath: logicalPath,
    );
    final prefix = '$logicalPath/';
    for (final doc in rootFolder.documents) {
      final path = doc.logicalPath;
      if (path != null && (path == logicalPath || path.startsWith(prefix))) {
        unawaited(RssArticleCacheService.instance.unlinkByDocumentId(doc.id));
      }
    }
  }

  /// 首页批量删除只在所有文档和文件夹处理完毕后统一通知一次，避免逐条重绘闪烁。
  /// 返回删除失败的条目数量。
  Future<int> deleteLibraryItems({
    List<ReadingDocument> documents = const [],
    List<LibraryFolder> folders = const [],
  }) async {
    if (documents.isEmpty && folders.isEmpty) return 0;
    var failed = 0;
    try {
      for (final document in documents) {
        try {
          await _deleteDocumentSilent(document);
        } on Object {
          failed++;
        }
      }
      for (final folder in folders) {
        try {
          await _deleteFolderSilent(folder);
        } on Object {
          failed++;
        }
      }
    } finally {
      notifyListeners();
    }
    return failed;
  }

  /// 文件夹页批量删除子目录与文档，合并为单次通知刷新。返回删除失败的条目数量。
  Future<int> deleteFolderItems({
    required LibraryFolder rootFolder,
    List<ReadingDocument> documents = const [],
    List<String> directoryPaths = const [],
  }) async {
    if (documents.isEmpty && directoryPaths.isEmpty) return 0;
    var failed = 0;
    try {
      for (final document in documents) {
        try {
          await _deleteDocumentSilent(document);
        } on Object {
          failed++;
        }
      }
      for (final path in directoryPaths) {
        try {
          await _deleteSubfolderSilent(
            rootFolder: rootFolder,
            logicalPath: path,
          );
        } on Object {
          failed++;
        }
      }
    } finally {
      notifyListeners();
    }
    return failed;
  }

  Future<List<FeedSource>> loadFeedSources() => _packages.loadFeedSources();
  Future<Map<String, IndexedFeed>> indexedFeeds(List<FeedSource> sources) async =>
      (await _packages.index).indexedFeeds(sources);
  Future<void> indexFeed(FeedSource source, List<FeedArticle> articles) async =>
      (await _packages.index).indexFeed(source, articles);
  Future<String?> indexedBody(FeedArticle article) async =>
      (await _packages.index).indexedBody(article);
  Future<String?> readFeedXml(FeedSource source) => _packages.readFeed(source);

  Future<FeedSource> addFeed(FeedSource source) => _packages.saveFeed(source, '');

  Future<FeedSource> saveFeedXml(FeedSource source, String xml) async {
    return _packages.saveFeed(source, xml);
  }

  Future<Uint8List?> readFeedIcon(FeedSource source) =>
      _packages.readFeedIcon(source);

  Future<void> saveFeedIcon(FeedSource source, Uint8List bytes) =>
      _packages.saveFeedIcon(source, bytes);

  Future<void> deleteFeed(FeedSource source) => _packages.deleteFeed(source);
}
