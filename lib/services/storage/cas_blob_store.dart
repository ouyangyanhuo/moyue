import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/native/hash.dart';
import 'package:moyue_application/services/database/index_models.dart';
import 'package:moyue_application/services/database/moyue_index_database.dart';
import 'package:moyue_application/services/image_compression_service.dart';
import 'package:moyue_application/services/package_import_task.dart';
import 'package:moyue_application/services/package_payload.dart';
import 'package:moyue_application/services/storage/package_file_store_base.dart';
import 'package:moyue_application/services/storage/package_path_utils.dart';
import 'package:moyue_application/services/text_decoder.dart';
import 'package:path/path.dart' as p;

typedef PreparedImageBlob = ({
  Uint8List bytes,
  String extension,
  String mimeType,
  String hash,
  String blobPath,
  bool needsWrite,
  int? compressionQuality,
});

/// 批次缓存只保留最终文件的元信息，避免持有整包图片。
typedef ResolvedImageBlob = ({
  String blobPath,
  String hash,
  String mimeType,
  int sizeBytes,
  int? compressionQuality,
});

class CasBlobStore {
  CasBlobStore(
    this._files,
    this._open,
    this._imageCompressor, {
    this.documentsLoader,
  });

  final PackageFileStore _files;
  final Future<MoyueIndexDatabase> Function() _open;
  final ImageCompressionService _imageCompressor;
  final Future<List<ReadingDocument>> Function()? documentsLoader;

  Future<MoyueIndexDatabase> get index => _open();

  Future<PreparedImageBlob> prepareImageBlob({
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
            compressionQuality: precompressedQuality,
          );
    // 原图沿用解包时的摘要，重新编码后按最终字节计算 CAS 地址。
    final hash = sourceHash != null && identical(result.bytes, bytes)
        ? sourceHash
        : await MoyueHash.bytes(result.bytes);
    final blobExtension =
        ImageCompressionService.sniffImageExtension(result.bytes) ??
        result.extension;
    final blobPath = blobPathFor(hash, blobExtension);
    final alreadyQueued = pendingBlobWrites?.contains(blobPath) ?? false;
    final needsWrite = !alreadyQueued && !(await _files.exists(blobPath));
    if (needsWrite) {
      pendingBlobWrites?.add(blobPath);
    }
    return (
      bytes: result.bytes,
      extension: result.extension,
      mimeType: packageMimeType('image.$blobExtension'),
      hash: hash,
      blobPath: blobPath,
      needsWrite: needsWrite,
      compressionQuality: result.compressionQuality,
    );
  }

  /// 暂存首次出现的图片。原图直接引用解包文件，只有重新编码才写新文件。
  Future<ResolvedImageBlob> stageImage({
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
    final image = await prepareImageBlob(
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

  Future<void> releaseUnusedBlobs(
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

  Future<Uint8List> readResourceRowBytes(Map<String, Object?> row) async {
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
    final stored = await _files.listFiles(packageBlobDirName);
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
    if (!packageImageExtensions.contains(extension)) return null;
    final prepared = await prepareImageBlob(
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
    final resourcePath = p.posix.join(documentDir, packageImageDirName, name);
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
        await releaseUnusedBlobs(db, [replacedBlob]);
      }
    } on Object {
      // 索引暂不可用时平滑回退到文档旁 images/ 目录，确保编辑器图片不丢失。
      await _files.writeFiles({resourcePath: prepared.bytes});
    }
    return '$packageImageDirName/$name';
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
    final imagesDir = p.posix.join(documentDir, packageImageDirName);

    final referenced = <String>{};
    if (pendingContent != null) {
      referenced.addAll(
        extractPackageImageReferences(pendingContent, kind: document.kind),
      );
    }
    final siblings =
        await (documentsLoader?.call() ??
            _loadImageCleanupSiblings(folderId, documentDir));
    for (final sibling in siblings) {
      final siblingPath = sibling.relativePath;
      if (siblingPath == null) continue;
      if (p.posix.dirname(siblingPath) != documentDir) continue;
      referenced.addAll(
        extractPackageImageReferences(sibling.content, kind: sibling.kind),
      );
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
      if (!isPackageImageFileName(path)) continue;
      final link = '$packageImageDirName/${p.posix.basename(path)}';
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
          if (!isPackageImageFileName(relativePath)) continue;
          final link = '$packageImageDirName/${p.posix.basename(relativePath)}';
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
          await releaseUnusedBlobs(db, candidateBlobs);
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
}
