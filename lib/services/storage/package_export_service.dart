import 'dart:convert';
import 'dart:typed_data';

import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/native/hash.dart';
import 'package:moyue_application/services/database/moyue_index_database.dart';
import 'package:moyue_application/services/image_compression_service.dart';
import 'package:moyue_application/services/package_archive_codec.dart';
import 'package:moyue_application/services/package_stream.dart';
import 'package:moyue_application/services/storage/cas_blob_store.dart';
import 'package:moyue_application/services/storage/package_file_store_base.dart';
import 'package:moyue_application/services/storage/package_path_utils.dart';
import 'package:moyue_application/services/text_decoder.dart';
import 'package:path/path.dart' as p;

class MoyueExport {
  const MoyueExport({required this.fileName, required Uint8List this.bytes})
    : path = null;
  const MoyueExport.file(this.fileName, String this.path) : bytes = null;

  final String fileName;
  final String? path;
  final Uint8List? bytes;
}

class PackageExportService {
  PackageExportService(this._files, this._open, this._blobs);

  final PackageFileStore _files;
  final Future<MoyueIndexDatabase> Function() _open;
  final CasBlobStore _blobs;

  Future<MoyueIndexDatabase> get index => _open();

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
    final normalized = safeArchivePath(logicalPath.trim());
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
                final path = logicalPathForRow(row, folderPath: base);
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
      final logicalPath = logicalPathForRow(row, folderPath: base);
      final exportedLogicalPath = logicalRoot.isEmpty
          ? logicalPath
          : p.posix.relative(logicalPath, from: logicalRoot);
      final kind = DocumentKind.fromStorage(row['kind']);
      final docExt =
          kind == DocumentKind.html && fileExtension(logicalPath) == 'htm'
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
          documentLinks[id] = localAssetReferences(
            decodeImportedText(bytes),
            kind,
          );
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
        final source =
            blobPath != null &&
                blobPath.isNotEmpty &&
                await local.exists(blobPath)
            ? blobPath
            : relative;
        path = await local.resolveLocalFile(source);
      }
      final info = path == null ? null : await inspectExport(path, hash);
      final bytes = info?.prefix ?? await loadBytes();
      final effectiveHash =
          info?.hash ?? (hash.isNotEmpty ? hash : await MoyueHash.bytes(bytes));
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
        'mime_type': sniffedExt != null
            ? packageMimeType('a.$sniffedExt')
            : mimeType,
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
        mimeType: (row['mime_type'] as String?) ?? packageMimeType(logicalPath),
        compressionQuality: row['compression_quality'] as int?,
        loadBytes: () => _blobs.readResourceRowBytes(row),
      );
      resourceMeta.add({
        'document_id': documentId == null
            ? null
            : exportDocIdByDbId[documentId],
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
                (indexedRow?['mime_type'] as String?) ?? packageMimeType(link),
            compressionQuality: indexedRow?['compression_quality'] as int?,
            loadBytes: () => indexedRow != null
                ? _blobs.readResourceRowBytes(indexedRow)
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
    final fileName =
        '${safePackageFileName(logicalRoot.isEmpty ? folder['name']! as String : p.posix.basename(logicalRoot))}.moyue';
    if (local != null) {
      return MoyueExport.file(
        fileName,
        await exportPackageFiles(diskFiles, archive, fileName),
      );
    }
    return MoyueExport(
      fileName: fileName,
      bytes: await PackageArchiveCodec.encode(archive),
    );
  }
}
