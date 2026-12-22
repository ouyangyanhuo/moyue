import 'package:flutter/foundation.dart';
import 'package:moyue_application/native/txt.dart';
import 'package:moyue_application/services/database/index_models.dart';

import 'txt_book_parser.dart';

/// 只把当前窗口的字节边界传给后台，避免每次复制全书索引。
List<String> _readWindow((String, int, List<int>) request) {
  final (path, encoding, offsets) = request;
  final start = offsets.first;
  final bytes = readNativeTxt(path, start, offsets.last - start);
  return [
    for (var i = 1; i < offsets.length; i++)
      decodeTxtBlock(
        Uint8List.sublistView(
          bytes,
          offsets[i - 1] - start,
          offsets[i] - start,
        ),
        encoding,
      ),
  ];
}

class TxtReaderSource {
  TxtReaderSource(this.path, this.index, String hash)
    : fingerprint = 'txt-v1-$hash-${index.encoding}';

  final String path;
  final TxtBlockIndex index;
  final String fingerprint;
  final _cache = <int, String>{};
  Future<void>? _pending;

  int get count => index.count;
  int get _fileSize => index.offset(count - 1) + index.length(count - 1);

  String? peek(int i) => _cache[i];

  /// 相邻控件共用一次读取，窗口保留前两块、当前块和后四块。
  Future<String> load(int i) async {
    // 已显示缓存边缘的文字时，趁用户还在阅读这一块，提前补齐相邻块。
    final atEdge =
        (i > 0 && !_cache.containsKey(i - 1)) ||
        (i + 1 < count && !_cache.containsKey(i + 1));
    if (atEdge && _pending == null && _cache.containsKey(i)) {
      await _refresh(i);
    }
    while (!_cache.containsKey(i)) {
      await (_pending ?? _refresh(i));
    }
    return _cache[i]!;
  }

  Future<void> _refresh(int i) =>
      _pending = _loadWindow(i).whenComplete(() => _pending = null);

  Future<void> _loadWindow(int i) async {
    final first = (i - 2).clamp(0, count - 1);
    final end = (i + 5).clamp(0, count);
    // 顺序滚动时两个窗口有交集，只读取从一端新进入的连续范围。
    var from = first;
    var until = end;
    while (from < until && _cache.containsKey(from)) {
      from++;
    }
    while (until > from && _cache.containsKey(until - 1)) {
      until--;
    }
    final offsets = [
      for (var j = from; j < until; j++) index.offset(j),
      index.offset(until - 1) + index.length(until - 1),
    ];
    final texts = await compute(_readWindow, (
      path,
      index.encoding,
      offsets,
    ), debugLabel: 'Read TXT blocks');
    _cache.removeWhere((j, _) => j < first || j >= end);
    for (var j = from; j < until; j++) {
      _cache[j] = texts[j - from];
    }
  }

  double fraction(int i, double within) {
    if (_fileSize == 0) return 0;
    return (index.offset(i) + index.length(i) * within) / _fileSize;
  }

  /// 旧版只有百分比，二分查找对应的字节区间。
  int indexForFraction(double fraction) {
    final target = fraction * _fileSize;
    var low = 0;
    var high = count;
    while (high - low > 1) {
      final mid = (low + high) ~/ 2;
      if (index.offset(mid) <= target) {
        low = mid;
      } else {
        high = mid;
      }
    }
    return low;
  }
}
