import 'dart:async';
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

  final _touches = <(String, String)>{};
  Timer? _timer;

  Future<void> flush() {
    _queueTouches();
    return _writes;
  }

  void _queueTouches() {
    _timer?.cancel();
    _timer = null;
    if (_touches.isEmpty) return;
    final pending = _touches.toList(growable: false);
    _touches.clear();
    final generation = _generation;
    _writes = _writes.then((_) async {
      try {
        final db = await _index();
        if (generation == _generation) await db.touchReaderCaches(pending);
      } on Object catch (error, stack) {
        logMoyueFailure('Touch reader cache', error, stack);
      }
    });
  }

  void clearMemory() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    _touches.clear();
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
    T Function(Map<String, dynamic>)? decode,
    required Object Function(T) encode,
    T Function(Uint8List)? decodeBytes,
    int Function(T)? characters,
    int Function(T)? byteLength,
  }) async {
    // 原生分块按缓冲区实际字节数计费，字符串沿用 UTF-16 估算。
    final sizeOf = byteLength ?? characters!;
    final unitBytes = byteLength == null ? 2 : 1;
    final key = (id, signature);
    final hit = _recent.remove(key);
    if (hit != null) {
      _recent[key] = hit;
      return hit.$1 as T;
    }
    final generation = _generation;
    try {
      final payload = await (await _index()).readReaderCache(id, signature);
      if (payload != null) {
        final T value;
        if (payload is Uint8List) {
          // 原生章节只恢复索引，正文由阅读器按需解码。
          value = decodeBytes!(payload);
        } else {
          final json = payload as String;
          final data = json.length < 256 * 1024
              ? _parse(json)
              : await compute(_parse, json);
          value = decode!(data);
        }
        if (generation == _generation) {
          _remember(key, value, sizeOf(value) * unitBytes);
          // 更新淘汰顺序会触发 SQLite 写盘，不让正文等待写事务。
          _touches
            ..remove(key)
            ..add(key);
          _timer ??= Timer(const Duration(milliseconds: 500), _queueTouches);
        }
        return value;
      }
    } on Object catch (error, stack) {
      logMoyueFailure('Read reader cache', error, stack);
    }
    final value = await prepare();
    // 先把正文交给阅读器。原书和进度不依赖缓存写入成功。
    if (generation == _generation) {
      final size = sizeOf(value);
      _remember(key, value, size * unitBytes);
      // BLOB 按字节限制，JSON 仍按字符预筛，写入前再检查序列化长度。
      if (size <= 512 * 1024) {
        _queueTouches();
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
    Object Function() encode,
    int generation,
  ) async {
    try {
      if (generation != _generation) return;
      final db = await _index();
      final data = encode();
      // 原生字节已是可持久化的完整记录，沿用原有的单行大小限制。
      final Object payload;
      final int size;
      if (data is Uint8List) {
        payload = data;
        size = data.length;
      } else {
        final json = await compute(_serialize, data);
        payload = json;
        size = json.length;
      }
      if (generation != _generation || size > 512 * 1024) return;
      await db.writeReaderCache(key.$1, key.$2, payload, diskLimit);
    } on Object catch (error, stack) {
      logMoyueFailure('Write reader cache', error, stack);
    }
  }

  static String _serialize(Object data) => jsonEncode(data);
}
