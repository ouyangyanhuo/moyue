import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:moyue_application/core/moyue_error_log.dart';
import 'package:moyue_application/services/database/index_models.dart';
import 'package:moyue_application/services/database/moyue_index_database.dart';
import 'package:moyue_application/services/storage/package_file_store_base.dart';
import 'package:path/path.dart' as p;

Future<Directory> _root(LocalPackageFileStore store) async =>
    Directory(await store.resolveLocalFile('.moyue-saves'));

/// The journal lives on the same volume as the document. Only a path read
/// back from SQLite is ever used as a recovery destination.
Future<void> recoverDocumentSaves(
  LocalPackageFileStore store,
  MoyueIndexDatabase db,
) async {
  final root = await _root(store);
  if (!await root.exists()) return;
  await for (final dir in root.list(followLinks: false)) {
    if (dir is! Directory || !p.basename(dir.path).startsWith('save-')) {
      continue;
    }
    final marker = File(p.join(dir.path, 'pending'));
    final backup = File(p.join(dir.path, 'old'));
    if (await marker.exists() && await backup.exists()) {
      final data = jsonDecode(await marker.readAsString()) as Map;
      final row = await db.packageDocument(data['folder'], data['id']);
      if (row != null &&
          row['relative_path'] == data['path'] &&
          row['content_hash'] == data['oldHash'] &&
          row['content_hash'] != data['newHash']) {
        final path = await store.resolveLocalFile(
          row['relative_path']! as String,
        );
        await backup.rename(path);
      }
    }
    await _cleanup(dir);
  }
}

Future<void> _cleanup(Directory dir) async {
  try {
    await dir.delete(recursive: true);
  } on FileSystemException catch (error, stack) {
    logMoyueFailure('Clean document save journal', error, stack);
  }
}

Future<void> saveLocalDocument(
  LocalPackageFileStore store,
  DocumentRecord document,
  Uint8List bytes,
  Future<void> Function(Future<void> Function(String oldHash) publish) commit,
) async {
  final root = await _root(store);
  await root.create(recursive: true);
  final dir = await root.createTemp('save-');
  final target = File(await store.resolveLocalFile(document.relativePath));
  final staged = File(p.join(dir.path, 'new'));
  final backup = File(p.join(dir.path, 'old'));
  var published = false;
  var keepJournal = false;
  try {
    await staged.writeAsBytes(bytes, flush: true);
    await commit((oldHash) async {
      await target.parent.create(recursive: true);
      if (await target.exists()) {
        await target.copy(backup.path);
        final marker = File(p.join(dir.path, 'writing'));
        await marker.writeAsString(
          jsonEncode({
            'folder': document.folderId,
            'id': document.id,
            'path': document.relativePath,
            'oldHash': oldHash,
            'newHash': document.contentHash,
          }),
          flush: true,
        );
        await marker.rename(p.join(dir.path, 'pending'));
      }
      await staged.rename(target.path);
      published = true;
    });
  } catch (_) {
    if (published && await backup.exists()) {
      keepJournal = true;
      await backup.rename(target.path);
      keepJournal = false;
    }
    rethrow;
  } finally {
    if (!keepJournal) await _cleanup(dir);
  }
}
