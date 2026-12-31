import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import '../../models/reading_document.dart';
import '../database/moyue_index_database.dart';
import '../document_media.dart';
import '../image_download.dart';
import 'package_file_store_base.dart';

class LinkedResourceLoader {
  LinkedResourceLoader(this._files, this._open, this._client);
  final PackageFileStore _files;
  final Future<MoyueIndexDatabase> Function() _open;
  final http.Client? Function() _client;
  http.Client? _owned;
  static const _maxRemoteResourceBytes = 20 * 1024 * 1024;
  Future<MoyueIndexDatabase> get index => _open();

  void close() {
    _owned?.close();
    _owned = null;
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

  Future<Uint8List?> _readRemoteResource(Uri uri) async =>
      (await downloadImage(
        _client() ?? (_owned ??= http.Client()),
        uri.toString(),
        article: null,
        timeout: const Duration(seconds: 12),
        maxBytes: _maxRemoteResourceBytes,
      ))?.bytes;
}
