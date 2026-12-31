import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

class RssSpool {
  bool get available => true;
  Future<Directory>? _root;
  final _files = <String, File>{};

  Future<void> write(String key, Uint8List bytes) async {
    final root = await (_root ??= Directory.systemTemp.createTemp(
      'moyue-rss-',
    ));
    final file = _files[key] = File(p.join(root.path, '${_files.length}'));
    await file.writeAsBytes(bytes);
  }

  Future<Uint8List> read(String key) => _files[key]!.readAsBytes();
  Future<void> copy(String key, String target) async {
    await File(target).parent.create(recursive: true);
    await _files[key]!.copy(target);
  }

  Future<void> close() async {
    final root = _root;
    _files.clear();
    _root = null;
    if (root == null) return;
    try {
      await (await root).delete(recursive: true);
    } on FileSystemException {
      // Best effort cleanup of temporary storage.
    }
  }
}
