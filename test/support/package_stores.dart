import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:moyue_application/services/storage/package_file_store_base.dart';
import 'package:path/path.dart' as p;

class MemoryPackageStore implements PackageFileStore {
  MemoryPackageStore([Directory? root])
    : _databasePath = root == null ? ':memory:' : p.join(root.path, 'index.db');

  final String _databasePath;
  final files = <String, Uint8List>{};
  final reads = <String>[];

  @override
  Future<String> databasePath() async => _databasePath;

  @override
  Future<void> createFolder(String relativePath) async {
    files['$relativePath/'] = Uint8List(0);
  }

  @override
  Future<void> writeFiles(Map<String, Uint8List> newFiles) async {
    files.addAll(newFiles);
  }

  @override
  Future<Uint8List> readBytes(String relativePath) async {
    reads.add(relativePath);
    final bytes = files[relativePath];
    if (bytes == null) throw StateError('missing $relativePath');
    return bytes;
  }

  @override
  Future<String> readText(String relativePath) async =>
      utf8.decode(await readBytes(relativePath));

  @override
  Future<bool> exists(String relativePath) async =>
      files.containsKey(relativePath);

  @override
  Future<void> deleteFile(String relativePath) async {
    files.remove(relativePath);
  }

  @override
  Future<void> deleteFolder(String relativePath) async {
    final prefix = '$relativePath/';
    files.removeWhere(
      (key, _) => key == relativePath || key.startsWith(prefix),
    );
  }

  @override
  Future<List<String>> listFiles(String relativeDir) async {
    final prefix = relativeDir.endsWith('/') ? relativeDir : '$relativeDir/';
    return files.keys
        .where(
          (path) =>
              path.startsWith(prefix) &&
              !path.substring(prefix.length).contains('/'),
        )
        .where((path) => !path.endsWith('/'))
        .toList()
      ..sort();
  }
}

class DiskPackageStore extends MemoryPackageStore
    implements LocalPackageFileStore {
  DiskPackageStore(this.root) : super(root);

  final Directory root;

  @override
  Future<String> resolveLocalFile(String relativePath) async =>
      p.join(root.path, relativePath);

  @override
  Future<void> writeFiles(Map<String, Uint8List> newFiles) async {
    for (final entry in newFiles.entries) {
      final file = File(await resolveLocalFile(entry.key));
      await file.parent.create(recursive: true);
      await file.writeAsBytes(entry.value);
    }
  }

  @override
  Future<bool> exists(String relativePath) async =>
      File(await resolveLocalFile(relativePath)).exists();

  @override
  Future<Uint8List> readBytes(String relativePath) async {
    reads.add(relativePath);
    return File(await resolveLocalFile(relativePath)).readAsBytes();
  }
}
