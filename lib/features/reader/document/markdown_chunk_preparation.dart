import 'package:flutter/foundation.dart' show compute;
import 'package:moyue_application/features/reader/document/markdown_chunker.dart';

final _recent = <String, MarkdownChunkDocument>{};
final _pending = <String, Future<MarkdownChunkDocument>>{};
const _byteBudget = 4 * 1024 * 1024;
var _cachedBytes = 0;

/// Reuses completed and in-flight work for the same decoded document body.
Future<MarkdownChunkDocument> prepareMarkdownChunks(
  String fingerprint,
  String content,
) {
  final recent = _recent.remove(fingerprint);
  if (recent != null) {
    _recent[fingerprint] = recent;
    return Future.value(recent);
  }
  return _pending.putIfAbsent(fingerprint, () async {
    try {
      final result = await compute(
        splitMarkdownIntoChunks,
        content,
        debugLabel: 'Prepare Markdown chunks',
      );
      final size = result.cacheBytes;
      if (size <= _byteBudget) {
        while (_recent.length >= 4 || _cachedBytes + size > _byteBudget) {
          _cachedBytes -= _recent.remove(_recent.keys.first)!.cacheBytes;
        }
        _recent[fingerprint] = result;
        _cachedBytes += size;
      }
      return result;
    } finally {
      _pending.remove(fingerprint);
    }
  });
}
