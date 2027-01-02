import 'dart:io';

import 'package:flutter/services.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/storage/storage_backend_base.dart';
import 'package:moyue_application/services/text_decoder.dart';

MoyueStorageBackend createStorageBackend() => _IoStorageBackend();

class _IoStorageBackend implements MoyueStorageBackend {
  static const _channel = MethodChannel('com.moyue.application/storage');
  Future<Directory>? _rootFuture;

  Future<Directory> _root() => _rootFuture ??= _resolveRoot();

  Future<Directory> _resolveRoot() async {
    String root;
    if (Platform.isAndroid) {
      try {
        root =
            await _channel.invokeMethod<String>('externalFilesDir') ??
            Directory.systemTemp.path;
      } on MissingPluginException {
        root =
            '${Directory.systemTemp.path}${Platform.pathSeparator}moyue_test_data';
      }
    } else if (Platform.isIOS) {
      root =
          await _channel.invokeMethod<String>('libraryDirectory') ??
          (throw StateError('iOS library directory unavailable'));
    } else if (Platform.isWindows) {
      root =
          '${Platform.environment['APPDATA'] ?? Directory.current.path}'
          '${Platform.pathSeparator}Moyue';
    } else {
      root =
          '${Platform.environment['HOME'] ?? Directory.current.path}'
          '${Platform.pathSeparator}.moyue';
    }
    final directory = Directory(root);
    await directory.create(recursive: true);
    return directory;
  }

  Future<List<ReadingDocument>> _loadCategoryDocuments(
    Directory root,
    DocumentKind kind,
  ) async {
    final name = kind == DocumentKind.markdown ? 'markdown' : 'html';
    final directory = Directory('${root.path}${Platform.pathSeparator}$name');
    if (!await directory.exists()) return const [];
    final result = <ReadingDocument>[];
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final extension = entity.path.split('.').last.toLowerCase();
      final allowed = kind == DocumentKind.markdown
          ? extension == 'md' || extension == 'markdown'
          : extension == 'html' || extension == 'htm';
      if (!allowed) continue;
      final stat = await entity.stat();
      final title = entity.uri.pathSegments.last.replaceFirst(
        RegExp(r'\.[^.]+$'),
        '',
      );
      result.add(
        ReadingDocument(
          id: entity.path,
          title: Uri.decodeComponent(title),
          content: '',
          contentLoaded: false,
          kind: kind,
          updatedAt: stat.modified,
          filePath: entity.path,
        ),
      );
    }
    return result;
  }

  @override
  Future<List<ReadingDocument>> loadDocuments() async {
    final root = await _root();
    final results = await Future.wait<List<ReadingDocument>>([
      _loadCategoryDocuments(root, DocumentKind.markdown),
      _loadCategoryDocuments(root, DocumentKind.html),
    ]);
    return [...results[0], ...results[1]]
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  @override
  Future<ReadingDocument> readDocument(ReadingDocument document) async {
    if (document.contentLoaded) return document;
    final path = document.filePath;
    if (path == null) throw StateError('文档路径不存在');
    return decodeReadingDocument(document, await File(path).readAsBytes());
  }

  @override
  Future<void> deleteDocument(ReadingDocument document) async {
    final path = document.filePath;
    if (path == null) return;
    final file = File(path);
    if (await file.exists()) await file.delete();
  }
}
