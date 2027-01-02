import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/native/hash.dart';
import 'package:moyue_application/services/database/index_models.dart';
import 'package:moyue_application/services/database/moyue_index_database.dart';
import 'package:moyue_application/services/package_import_task.dart';
import 'package:moyue_application/services/package_stream.dart';
import 'package:moyue_application/services/storage/cas_blob_store.dart';
import 'package:moyue_application/services/storage/document_content_store.dart';
import 'package:moyue_application/services/storage/package_file_store_base.dart';
import 'package:moyue_application/services/storage/package_path_utils.dart';
import 'package:moyue_application/services/text_decoder.dart';
import 'package:path/path.dart' as p;

class LibraryTreeStore {
  LibraryTreeStore(this._files, this._open, this._blobs, this._content);

  final PackageFileStore _files;
  final Future<MoyueIndexDatabase> Function() _open;
  final CasBlobStore _blobs;
  final DocumentContentStore _content;

  Future<MoyueIndexDatabase> get index => _open();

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
          filePath: relativePath,
          folderId: sourceFolderId,
          relativePath: relativePath,
          logicalPath: logicalPathForRow(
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

  Future<void> _moveFolderDocument(
    Map<String, Object?> row, {
    required String sourceFolderId,
    required String logicalPath,
    required LibraryFolder target,
    required String targetLogicalPath,
  }) async {
    final relativePath = row['relative_path']! as String;
    final kind = DocumentKind.fromStorage(row['kind']);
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
        filePath: relativePath,
        folderId: sourceFolderId,
        relativePath: relativePath,
        logicalPath: logicalPath,
      ),
      target: target,
      targetLogicalPath: targetLogicalPath,
      preserveSourceFolder: true,
    );
  }

  Future<void> _moveFolderResource(
    MoyueIndexDatabase db,
    Map<String, Object?> row, {
    required String sourceFolderId,
    required String targetFolderId,
    required String targetPath,
    required Uint8List? bytes,
  }) async {
    await db.moveResource(
      resource: ResourceRecord(
        id: row['id']! as String,
        folderId: targetFolderId,
        documentId: null,
        name: row['name']! as String,
        mimeType: row['mime_type']! as String,
        relativePath: targetPath,
        contentHash: row['content_hash']! as String,
        sizeBytes: row['size_bytes']! as int,
        blobPath: row['blob_path'] as String?,
        compressionQuality: row['compression_quality'] as int?,
      ),
      sourceFolderId: sourceFolderId,
      writeFile: () async {
        if (bytes != null) await _files.writeFiles({targetPath: bytes});
      },
    );
    // CAS 资源只移动索引，普通文件在提交后才清理旧副本。
    if (bytes == null) return;
    try {
      await _files.deleteFile(row['relative_path']! as String);
    } on Object {
      // 新资源与索引已提交，旧副本由后续存储审计回收。
    }
  }

  /// 把单个文档移动到另一个用户文件夹。目标中的同名文档不会被覆盖，
  /// 因为实际文件始终存放在 `.documents/<document-id>/` 下。
  Future<ReadingDocument> moveDocument({
    required ReadingDocument document,
    required LibraryFolder target,
    String? targetLogicalPath,
    bool preserveSourceFolder = false,
  }) async {
    document = await _content.readDocument(document);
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
    final requestedLogicalPath = safeArchivePath(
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
      final previousLogicalPath = logicalPathForRow(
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
      final isBlob = blobPath != null && blobPath.isNotEmpty;
      if (isBlob) {
        if (!await _files.exists(blobPath)) continue;
      } else {
        try {
          if (!await stageAttachment(sourceResource, targetResource)) continue;
        } on Object {
          // 缺失的资源保持为正文中的断裂链接，不阻断文档本身移动。
          continue;
        }
      }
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
          blobPath: isBlob ? blobPath : null,
          compressionQuality: isBlob
              ? row['compression_quality'] as int?
              : null,
        ),
      );
    }
    for (final link
        in document.kind.isBook
            ? const <String>{}
            : localAssetReferences(document.content, document.kind)) {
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
      final isBlob = sourceBlobPath != null && sourceBlobPath.isNotEmpty;
      if (isBlob && !await _files.exists(sourceBlobPath)) continue;
      final blobRow = isBlob ? sourceRow : null;
      final String hash;
      final int length;
      try {
        if (sourceRow != null) {
          if (!isBlob &&
              !await stageAttachment(sourceResource, targetResource)) {
            continue;
          }
          hash = sourceRow['content_hash']! as String;
          length = sourceRow['size_bytes']! as int;
        } else {
          final bytes = await _files.readBytes(sourceResource);
          targetFiles[targetResource] = bytes;
          hash = await MoyueHash.bytes(bytes);
          length = bytes.length;
        }
      } on Object {
        // 断裂的相对链接保留在正文中，不阻止用户移动文档。
        continue;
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
          mimeType:
              (blobRow?['mime_type'] as String?) ??
              packageMimeType(targetResource),
          relativePath: targetResource,
          contentHash: hash,
          sizeBytes: length,
          blobPath: isBlob ? sourceBlobPath : null,
          compressionQuality: blobRow?['compression_quality'] as int?,
        ),
      );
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
        await _blobs.releaseUnusedBlobs(db, sourceBlobs);
      } else if (isPrivateDocumentPath(sourcePath, document.id)) {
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
    final category = documentCategoryFor(document.kind);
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
    final sourcePath = safeArchivePath(logicalPath.trim());
    final targetParent = normalizeLogicalDirectory(targetParentPath);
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
    final sourceDirectories = logicalDirectories(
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
    final targetDirectories = logicalDirectories(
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
        if (!sameRoot || !pathContains(sourcePath, path)) path.toLowerCase(),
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
          final path = logicalPathForRow(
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
        if (!pathContains(sourcePath, logicalResourcePath)) continue;
        final movedLogicalPath = replacePathPrefix(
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
      final oldLogicalPath = logicalPathForRow(
        row,
        folderPath: sourceRootRow['relative_path']! as String,
      );
      await _moveFolderDocument(
        row,
        sourceFolderId: sourceRoot.id,
        logicalPath: oldLogicalPath,
        target: targetRoot,
        targetLogicalPath: replacePathPrefix(
          oldLogicalPath,
          sourcePath,
          movedPath,
        ),
      );
    }

    for (final resource in detachedResources) {
      await _moveFolderResource(
        db,
        resource.row,
        sourceFolderId: sourceRoot.id,
        targetFolderId: targetRoot.id,
        targetPath: resource.targetPath,
        bytes: resource.bytes,
      );
    }

    final explicitDescendants = sourceNestedRows
        .where((row) => pathContains(sourcePath, row['logical_path']! as String))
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
      final newLogicalPath = replacePathPrefix(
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
    final sourcePath = safeArchivePath(logicalPath.trim());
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
    final sourceDirectories = logicalDirectories(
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
          final path = logicalPathForRow(row, folderPath: sourceBase);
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
      if (!pathContains(sourcePath, logicalResourcePath)) continue;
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
        final oldLogicalPath = logicalPathForRow(row, folderPath: sourceBase);
        final newLogicalPath = p.posix.relative(
          oldLogicalPath,
          from: sourcePath,
        );
        await _moveFolderDocument(
          row,
          sourceFolderId: sourceRoot.id,
          logicalPath: oldLogicalPath,
          target: newRootFolder,
          targetLogicalPath: newLogicalPath,
        );
        migratedAny = true;
      }

      for (final resource in detachedResources) {
        await _moveFolderResource(
          db,
          resource.row,
          sourceFolderId: sourceRoot.id,
          targetFolderId: newFolderId,
          targetPath: resource.targetPath,
          bytes: resource.bytes,
        );
        migratedAny = true;
      }

      final explicitDescendants = sourceNestedRows
          .where(
            (row) => pathContains(sourcePath, row['logical_path']! as String),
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
    final targetParent = normalizeLogicalDirectory(targetParentPath);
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
    final targetDirectories = logicalDirectories(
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
    final sourceDirectories = logicalDirectories(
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
      final logicalPath = logicalPathForRow(row, folderPath: sourceBase);
      final visibleName = p.posix.basename(logicalPath);
      await _moveFolderDocument(
        row,
        sourceFolderId: sourceRoot.id,
        logicalPath: logicalPath,
        target: targetRoot,
        targetLogicalPath: p.posix.join(movedPath, visibleName),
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
      await _moveFolderResource(
        db,
        row,
        sourceFolderId: sourceRoot.id,
        targetFolderId: targetRoot.id,
        targetPath: targetPath,
        bytes: bytes,
      );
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
      await _blobs.releaseUnusedBlobs(db, candidateBlobs);
      return;
    }
    final candidateBlobs = await db.resourceBlobPathsForDocument(document.id);
    await db.deleteDocument(document.id, folderId);
    if (document.relativePath case final path?) {
      if (isPrivateDocumentPath(path, document.id)) {
        await _files.deleteFolder(p.posix.dirname(path));
      } else {
        await _files.deleteFile(path);
      }
    }
    await _blobs.releaseUnusedBlobs(db, candidateBlobs);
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
    final logicalPath = renamedLogicalPath(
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
    final oldPath = safeArchivePath(logicalPath.trim());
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
    final existingDirs = logicalDirectories(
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
    await _blobs.releaseUnusedBlobs(db, candidateBlobs);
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
    final normalized = safeArchivePath(logicalPath.trim());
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
          final path = logicalPathForRow(row, folderPath: rootPath);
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
          logicalPath: logicalPathForRow(row, folderPath: rootPath),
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
      if (!pathContains(normalized, logicalResourcePath)) continue;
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
      await _blobs.releaseUnusedBlobs(db, detachedBlobs);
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

  Future<String> _ensureNestedFolderPath({
    required MoyueIndexDatabase db,
    required Map<String, Object?> rootRow,
    required String logicalPath,
  }) async {
    if (logicalPath.isEmpty) return rootRow['id']! as String;
    var parentId = rootRow['id']! as String;
    var accumulatedPath = '';
    for (final segment in logicalPath.split('/').where((part) => part.isNotEmpty)) {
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
}
