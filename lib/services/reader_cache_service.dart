import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:moyue_application/core/moyue_error_log.dart';
import 'package:moyue_application/services/database/moyue_index_database.dart';
import 'package:moyue_application/services/database/index_models.dart';

/// 一个书库共享一份最近阅读缓存。内存按文本长度估算，不保存图片与控件。
class ReaderCacheService {
  ReaderCacheService(
    this._index, {
    this.memoryLimit = 16 * 1024 * 1024,
    this.diskLimit = 128 * 1024 * 1024,
  });

  final Future<MoyueIndexDatabase> Function() _index;
  final int memoryLimit, diskLimit;

  Future<EpubEntry?> epubEntry(String id, String path) async =>
      (await _index()).epubEntry(id, path);

  Future<void> saveEpubEntries(
    String id,
    Map<String, EpubEntry> entries,
  ) async => (await _index()).saveEpubEntries(id, entries);
  final _recent = <(String, String), (Object, int)>{};
  int _used = 0;
  int _generation = 0;
  Future<void> _writes = Future.value();

  Future<void> flush() => _writes;

  void clearMemory() {
    _generation++;
    _recent.clear();
    _used = 0;
  }

  void _remember((String, String) key, Object value, int bytes) {
    // 空文档和没有外部样式的链接表也占用键与对象空间。
    bytes += 128;
    if (bytes > memoryLimit) return;
    _used -= _recent.remove(key)?.$2 ?? 0;
    while (_used + bytes > memoryLimit) {
      _used -= _recent.remove(_recent.keys.first)!.$2;
    }
    _recent[key] = (value, bytes);
    _used += bytes;
  }

  Future<T> load<T extends Object>({
    required String id,
    required String signature,
    required Future<T> Function() prepare,
    required T Function(Map<String, dynamic>) decode,
    required Map<String, Object?> Function(T) encode,
    required int Function(T) characters,
  }) async {
    final key = (id, signature);
    final hit = _recent.remove(key);
    if (hit != null) {
      _recent[key] = hit;
      return hit.$1 as T;
    }
    final generation = _generation;
    try {
      final json = await (await _index()).readReaderCache(id, signature);
      if (json != null) {
        // 小记录直接解码，避免一次 isolate 启动比解析整章还久。
        final data = json.length < 256 * 1024
            ? _parse(json)
            : await compute(_parse, json);
        final value = decode(data);
        if (generation == _generation) {
          _remember(key, value, json.length * 2);
          // 更新淘汰顺序会触发 SQLite 写盘，不让正文等待写事务。
          _writes = _writes.then((_) => _save(key, null, generation));
        }
        return value;
      }
    } on Object catch (error, stack) {
      logMoyueFailure('Read reader cache', error, stack);
    }
    final value = await prepare();
    // 先把正文交给阅读器。原书和进度不依赖缓存写入成功。
    if (generation == _generation) {
      final size = characters(value);
      _remember(key, value, size * 2);
      if (size <= 512 * 1024) {
        _writes = _writes.then(
          (_) => _save(key, () => encode(value), generation),
        );
      }
    }
    return value;
  }

  static Map<String, dynamic> _parse(String json) => jsonDecode(json);

  Future<void> _save(
    (String, String) key,
    Map<String, Object?> Function()? encode,
    int generation,
  ) async {
    try {
      if (generation != _generation) return;
      final db = await _index();
      if (encode == null) {
        await db.touchReaderCache(key.$1, key.$2);
        return;
      }
      final json = await compute(_serialize, encode());
      if (generation != _generation) return;
      // 给 Android SQLite 的单行读取留出空间。
      if (json.length > 512 * 1024) return;
      await db.writeReaderCache(key.$1, key.$2, json, diskLimit);
    } on Object catch (error, stack) {
      logMoyueFailure('Write reader cache', error, stack);
    }
  }

  static String _serialize(Map<String, Object?> data) => jsonEncode(data);
}
