import 'package:flutter/foundation.dart' show compute;
import 'package:moyue_application/features/reader/document/markdown_chunker.dart';

final _recent = <String, ({MarkdownChunkDocument document, int characters})>{};
final _pending = <String, Future<MarkdownChunkDocument>>{};
const _characterBudget = 2 * 1024 * 1024;
var _cachedCharacters = 0;

/// Reuses completed and in-flight work for the same decoded document body.
Future<MarkdownChunkDocument> prepareMarkdownChunks(
  String fingerprint,
  String content,
) {
  final recent = _recent.remove(fingerprint);
  if (recent != null) {
    _recent[fingerprint] = recent;
    return Future.value(recent.document);
  }
  return _pending.putIfAbsent(fingerprint, () async {
    try {
      final result = await compute(
        splitMarkdownIntoChunks,
        content,
        debugLabel: 'Prepare Markdown chunks',
      );
      final characters = result.chunks.fold(0, (total, chunk) {
        return total +
            chunk.text.length +
            (identical(chunk.text, chunk.renderText)
                ? 0
                : chunk.renderText.length);
      });
      if (characters <= _characterBudget) {
        while (_recent.length >= 4 ||
            _cachedCharacters + characters > _characterBudget) {
          _cachedCharacters -= _recent.remove(_recent.keys.first)!.characters;
        }
        _recent[fingerprint] = (document: result, characters: characters);
        _cachedCharacters += characters;
      }
      return result;
    } finally {
      _pending.remove(fingerprint);
    }
  });
}
