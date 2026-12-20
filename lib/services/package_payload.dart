import 'dart:typed_data';

import 'storage/package_file_store_base.dart';

/// The database transaction sees the same logical paths for an in-memory
/// import and a disk-staged one. No staging path enters a database record.
class PackagePayload {
  PackagePayload.memory(
    Map<String, Uint8List> contents, [
    this.hashes = const {},
  ]) : sizes = contents.map((k, v) => MapEntry(k, v.length)),
       _contents = contents;

  PackagePayload.staged(
    this.sizes,
    this.hashes,
    this._read,
    this._write,
    this._commit,
    this._close,
  ) : _contents = const {};

  final Map<String, int> sizes;
  final Map<String, String> hashes;
  final Map<String, Uint8List> _contents;
  Future<Uint8List> Function(String, int?)? _read;
  Future<void> Function(String, Uint8List)? _write;
  Future<void> Function(PackageFileStore, Map<String, String>)? _commit;
  Future<void> Function()? _close;
  final _copies = <String, String>{};
  final files = <String, Uint8List>{};

  Iterable<String> get keys => sizes.keys;
  bool containsKey(String path) => sizes.containsKey(path);
  /// 识别图片类型时只读取文件头，内存包直接返回视图。
  Future<Uint8List> read(String path, {int? limit}) async {
    final data = _contents[path];
    if (data == null) return _read!(path, limit);
    if (limit == null || data.length <= limit) return data;
    return Uint8List.sublistView(data, 0, limit);
  }

  void attach(String source, String destination) {
    if (_commit == null) {
      files[destination] = _contents[source]!;
    } else {
      _copies[destination] = source;
    }
  }

  Future<void> addImage(String path, Uint8List data) async {
    if (_write == null) {
      files[path] = data;
    } else {
      await _write!(path, data);
    }
  }

  Future<void> commit(PackageFileStore store) async {
    if (files.isNotEmpty) await store.writeFiles(files);
    await _commit?.call(store, _copies);
  }

  Future<void> close() async => _close?.call();
}
