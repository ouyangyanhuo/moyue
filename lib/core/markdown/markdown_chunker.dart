import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:moyue_application/native/markdown.dart';

const markdownChunkMinimumLength = 1800;

/// 当前可见块的轻量视图，未挂载的段落不创建正文副本。
class MarkdownChunk {
  MarkdownChunk(this._document, this.index);

  final MarkdownChunkDocument _document;
  final int index;
  int get startChar => _document._bounds[index * 4];
  int get endChar => _document._bounds[index * 4 + 1];
  int get firstHeadingIndex => _document._bounds[index * 4 + 2];
  int get charLength => math.max(1, endChar - startChar);
  String get text => _document.source.substring(startChar, endChar);

  String get renderText {
    final slice = text;
    if (_document._bounds[index * 4 + 3] == 0) return slice;
    final definitions = _document._definitions;
    if (definitions.isEmpty ||
        !slice.contains('[') ||
        slice.contains(definitions)) {
      return slice;
    }
    return '$slice\n\n$definitions';
  }

  /// 任务已按原文位置排序，二分查找当前块对应的区间。
  List<int>? get tasks {
    final positions = _document.nativeIndex?.tasks;
    if (positions == null) return null;
    int lowerBound(int offset) {
      var lo = 0;
      var hi = positions.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (positions[mid] < offset) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      return lo;
    }

    return Uint32List.sublistView(
      positions,
      lowerBound(startChar),
      lowerBound(endChar),
    );
  }
}

class _Chunks extends ListBase<MarkdownChunk> {
  _Chunks(this.document);
  final MarkdownChunkDocument document;

  @override
  int get length => document._bounds.length ~/ 4;
  @override
  MarkdownChunk operator [](int index) => MarkdownChunk(document, index);
  @override
  set length(int value) => throw UnsupportedError('Fixed index');
  @override
  void operator []=(int index, MarkdownChunk value) =>
      throw UnsupportedError('Fixed index');
}

class MarkdownChunkDocument {
  MarkdownChunkDocument._(
    this.source,
    this._bounds, {
    this.nativeIndex,
    String? definitions,
  }) : _fallbackDefinitions = definitions;

  final String source;
  final Uint32List _bounds;
  final NativeMarkdownIndex? nativeIndex;
  final String? _fallbackDefinitions;
  late final String _definitions =
      _fallbackDefinitions ?? nativeIndex?.definitions(source) ?? '';
  late final List<MarkdownChunk> chunks = _Chunks(this);
  int get totalChars => source.length;
  int get cacheBytes =>
      source.length * 2 +
      (nativeIndex?.sizeInBytes ?? _bounds.lengthInBytes) +
      (_fallbackDefinitions?.length ?? 0) * 2;
  bool get isMultiChunk => chunks.length > 1;

  /// Binary-searches the chunk containing [charOffset].
  int chunkIndexForCharOffset(int charOffset) {
    if (chunks.isEmpty) return 0;
    if (charOffset <= 0) return 0;
    if (charOffset >= totalChars) return chunks.length - 1;
    var low = 0;
    var high = chunks.length - 1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      final chunk = chunks[mid];
      if (charOffset < chunk.startChar) {
        high = mid - 1;
      } else if (charOffset >= chunk.endChar) {
        low = mid + 1;
      } else {
        return mid;
      }
    }
    return low.clamp(0, chunks.length - 1);
  }

  /// Maps a normalized document reading progress (`0.0..1.0`) to a chunk index.
  int chunkIndexForFraction(double fraction) {
    if (chunks.isEmpty) return 0;
    final clamped = fraction.clamp(0.0, 1.0);
    if (clamped <= 0) return 0;
    if (clamped >= 1) return chunks.length - 1;
    return chunkIndexForCharOffset((clamped * totalChars).round());
  }

  /// Computes a monotonic `0.0..1.0` reading progress from a chunk anchor and
  /// intra-chunk scroll fraction (`0.0..1.0`).
  double fractionForAnchor(int sectionIndex, double intraSectionFraction) {
    if (chunks.isEmpty || totalChars <= 0) return 0.0;
    final index = sectionIndex.clamp(0, chunks.length - 1);
    final chunk = chunks[index];
    final intra = intraSectionFraction.clamp(0.0, 1.0);
    final charPos = chunk.startChar + chunk.charLength * intra;
    return (charPos / totalChars).clamp(0.0, 1.0);
  }

  /// 勾选任务只改变一个等长字符，沿用块边界和索引，原缓存仍指向旧正文。
  MarkdownChunkDocument withTaskChange(String updated) {
    assert(updated.length == source.length);
    return MarkdownChunkDocument._(
      updated,
      _bounds,
      nativeIndex: nativeIndex,
      definitions: _fallbackDefinitions,
    );
  }
}

/// 编辑器只取分段起点，不建立目录、任务和资源表。
Iterable<int> markdownEditorStarts(String source) sync* {
  if (nativeMarkdownAvailable) {
    final bounds = NativeMarkdownIndex(
      source,
      target: 3200,
      chunksOnly: true,
    ).chunks;
    for (var i = 4; i < bounds.length; i += 4) {
      yield bounds[i];
    }
    return;
  }
  for (final chunk in splitMarkdownIntoChunks(
    source,
    targetChunkChars: 3200,
  ).chunks.skip(1)) {
    yield chunk.startChar;
  }
}

MarkdownChunkDocument splitMarkdownIntoChunks(
  String source, {
  int targetChunkChars = 480,
}) {
  if (nativeMarkdownAvailable) {
    final index = NativeMarkdownIndex(
      source,
      target: source.length < markdownChunkMinimumLength ? 0 : targetChunkChars,
    );
    return MarkdownChunkDocument._(source, index.chunks, nativeIndex: index);
  }
  return splitMarkdownInDart(source, targetChunkChars: targetChunkChars);
}

/// Web 和没有原生库的环境也只保留偏移与一份引用定义。
MarkdownChunkDocument splitMarkdownInDart(
  String source, {
  int targetChunkChars = 480,
}) {
  MarkdownChunkDocument single() => MarkdownChunkDocument._(
    source,
    Uint32List.fromList([0, source.length, 0, 0]),
  );
  if (source.length < markdownChunkMinimumLength) return single();

  final blocks = <_TopLevelBlock>[];
  final linkRefLines = <String>[];

  final length = source.length;
  var pos = 0;
  var blockStart = 0;
  var blockHasContent = false;
  var blockHeadings = 0;

  String? fenceChar;
  var fenceLength = 0;
  var inMathBlock = false;

  void flushBlock(int endOffset) {
    if (!blockHasContent) {
      blockStart = endOffset;
      return;
    }
    var trimmedStart = blockStart;
    var trimmedEnd = endOffset;
    while (trimmedStart < trimmedEnd &&
        (source.codeUnitAt(trimmedStart) == 0x0A ||
            source.codeUnitAt(trimmedStart) == 0x0D)) {
      trimmedStart++;
    }
    while (trimmedEnd > trimmedStart &&
        (source.codeUnitAt(trimmedEnd - 1) == 0x0A ||
            source.codeUnitAt(trimmedEnd - 1) == 0x0D)) {
      trimmedEnd--;
    }
    if (trimmedEnd > trimmedStart) {
      blocks.add(
        _TopLevelBlock(
          startChar: trimmedStart,
          endChar: trimmedEnd,
          headingCount: blockHeadings,
          startsWithHeading: _isAtxHeadingLine(
            _firstLineOf(source, trimmedStart, trimmedEnd),
          ),
        ),
      );
    }
    blockStart = endOffset;
    blockHasContent = false;
    blockHeadings = 0;
  }

  while (pos < length) {
    final lineStart = pos;
    var lineEnd = source.indexOf('\n', pos);
    if (lineEnd == -1) {
      lineEnd = length;
      pos = length;
    } else {
      pos = lineEnd + 1;
    }
    var contentEnd = lineEnd;
    if (contentEnd > lineStart && source.codeUnitAt(contentEnd - 1) == 0x0D) {
      contentEnd--;
    }
    final line = source.substring(lineStart, contentEnd);
    final trimmed = line.trim();

    if (fenceChar != null) {
      if (_isClosingFence(trimmed, fenceChar, fenceLength)) {
        fenceChar = null;
        fenceLength = 0;
      }
      blockHasContent = true;
      continue;
    }

    if (inMathBlock) {
      if (_isMathFenceLine(trimmed)) {
        inMathBlock = false;
      }
      blockHasContent = true;
      continue;
    }

    final openingFence = _matchOpeningFence(line);
    if (openingFence != null) {
      fenceChar = openingFence.$1;
      fenceLength = openingFence.$2;
      blockHasContent = true;
      continue;
    }

    if (_isOpeningMultilineMath(trimmed)) {
      inMathBlock = true;
      blockHasContent = true;
      continue;
    }

    if (trimmed.isEmpty) {
      flushBlock(pos);
      continue;
    }

    if (_isAtxHeadingLine(line)) {
      if (blockHasContent) {
        flushBlock(lineStart);
      }
      blockHasContent = true;
      blockHeadings++;
      continue;
    }

    if (_isLinkRefDefLine(line)) {
      linkRefLines.add(line);
    }

    if (blockHasContent && _isSetextUnderline(trimmed)) {
      blockHeadings++;
    }
    blockHasContent = true;
  }
  flushBlock(length);

  if (blocks.length <= 1) return single();

  final headingBreakThreshold = (targetChunkChars * 0.55).round();
  final bounds = <int>[];

  var groupStartIndex = 0;
  var groupStartChar = blocks.first.startChar;
  var groupEndChar = blocks.first.endChar;
  var groupHeadings = blocks.first.headingCount;
  var runningHeadings = 0;

  void emitGroup() {
    bounds.addAll([groupStartChar, groupEndChar, runningHeadings, 1]);
    runningHeadings += groupHeadings;
  }

  for (var i = 1; i < blocks.length; i++) {
    final next = blocks[i];
    final currentLen = groupEndChar - groupStartChar;
    final combinedLen = next.endChar - groupStartChar;
    final preferBreakAtHeading =
        next.startsWithHeading && currentLen >= headingBreakThreshold;
    final exceedsTarget =
        currentLen >= targetChunkChars ||
        (combinedLen > (targetChunkChars * 1.35).round() &&
            i > groupStartIndex);
    if (preferBreakAtHeading || exceedsTarget) {
      emitGroup();
      groupStartIndex = i;
      groupStartChar = next.startChar;
      groupEndChar = next.endChar;
      groupHeadings = next.headingCount;
    } else {
      groupEndChar = next.endChar;
      groupHeadings += next.headingCount;
    }
  }
  emitGroup();

  return MarkdownChunkDocument._(
    source,
    Uint32List.fromList(bounds),
    definitions: linkRefLines.join('\n'),
  );
}

class _TopLevelBlock {
  const _TopLevelBlock({
    required this.startChar,
    required this.endChar,
    required this.headingCount,
    required this.startsWithHeading,
  });

  final int startChar;
  final int endChar;
  final int headingCount;
  final bool startsWithHeading;
}

String _firstLineOf(String source, int start, int end) {
  final nl = source.indexOf('\n', start);
  if (nl == -1 || nl >= end) return source.substring(start, end);
  final cut = nl > start && source.codeUnitAt(nl - 1) == 0x0D ? nl - 1 : nl;
  return source.substring(start, cut);
}

final _openingFencePattern = RegExp(r'^[ ]{0,3}(`{3,}|~{3,})');
final _atxHeadingPattern = RegExp(r'^[ ]{0,3}#{1,6}(?:[ \t]|$)');
final _setextUnderlinePattern = RegExp(r'^(?:=+|-+)$');
final _linkRefDefPattern = RegExp(r'^[ ]{0,3}\[[^\]]+\]:[ \t]*\S+');

(String, int)? _matchOpeningFence(String line) {
  final match = _openingFencePattern.firstMatch(line);
  if (match == null) return null;
  final fence = match.group(1)!;
  final char = fence[0];
  // Backtick info strings cannot themselves contain backticks (CommonMark).
  if (char == '`' && line.substring(match.end).contains('`')) return null;
  return (char, fence.length);
}

bool _isClosingFence(String trimmed, String fenceChar, int minLength) {
  if (trimmed.length < minLength) return false;
  final code = fenceChar.codeUnitAt(0);
  for (var i = 0; i < trimmed.length; i++) {
    if (trimmed.codeUnitAt(i) != code) return false;
  }
  return true;
}

bool _isOpeningMultilineMath(String trimmed) {
  if (!trimmed.startsWith(r'$$')) return false;
  if (trimmed == r'$$') return true;
  // Single-line `$$x + y$$` closes immediately on the same line.
  return !trimmed.endsWith(r'$$') || trimmed.length <= 2;
}

bool _isMathFenceLine(String trimmed) => trimmed.endsWith(r'$$');

bool _isAtxHeadingLine(String line) => _atxHeadingPattern.hasMatch(line);

bool _isSetextUnderline(String trimmed) =>
    trimmed.length >= 2 && _setextUnderlinePattern.hasMatch(trimmed);

bool _isLinkRefDefLine(String line) => _linkRefDefPattern.hasMatch(line);
