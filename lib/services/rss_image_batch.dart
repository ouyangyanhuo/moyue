import 'dart:typed_data';

import 'package_payload.dart';
import 'storage/package_file_store_base.dart';
import 'storage/rss_spool_stub.dart'
    if (dart.library.io) 'storage/rss_spool_io.dart';

/// Keep tiny articles in memory. Spill the rest before reserving another
/// download slot. Paths in Markdown never point at these temporary files.
class RssImageBatch {
  final _memory = <String, Uint8List>{};
  final _spool = RssSpool();
  final _sizes = <String, int>{};
  int _held = 0;
  bool get spilled => _sizes.length > _memory.length;
  Map<String, Uint8List> get inlineImages => spilled ? const {} : _memory;

  Future<void> add(String path, Uint8List bytes) async {
    if (!RegExp(r'^images/rss_[a-f0-9]+\.[a-z0-9]+$').hasMatch(path) ||
        _sizes.containsKey(path)) {
      throw const FormatException('Invalid RSS attachment');
    }
    _sizes[path] = bytes.length;
    if (!_spool.available || _held + bytes.length <= 1024 * 1024) {
      _held += bytes.length;
      _memory[path] = bytes;
    } else {
      await _spool.write(path, bytes);
    }
  }

  PackagePayload payload({String? primary, Uint8List? body, String? hash}) {
    Future<Uint8List> read(String key, int? limit) async {
      if (key == primary) return body!;
      return _memory[key] ?? await _spool.read(key);
    }

    return PackagePayload.staged(
      {if (primary != null) primary: body!.length, ..._sizes},
      {if (primary != null && hash != null) primary: hash},
      read,
      (_, _) => throw StateError('RSS images are already compressed'),
      (store, copies) async {
        for (final entry in copies.entries) {
          final key = entry.value;
          if (store is LocalPackageFileStore &&
              key != primary &&
              !_memory.containsKey(key)) {
            await _spool.copy(key, await store.resolveLocalFile(entry.key));
          } else {
            await store.writeFiles({entry.key: await read(key, null)});
          }
        }
      },
      close,
    );
  }

  Future<void> close() async {
    _memory.clear();
    _sizes.clear();
    await _spool.close();
  }
}
