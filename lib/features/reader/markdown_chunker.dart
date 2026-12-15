import 'dart:math' as math;

const markdownChunkMinimumLength = 1800;

/// A top-level semantic slice of a Markdown document that can be parsed and
/// rendered independently on demand.
class MarkdownChunk {
  const MarkdownChunk({
    required this.index,
    required this.text,
    required this.renderText,
    required this.startChar,
    required this.endChar,
    required this.firstHeadingIndex,
  });

  final int index;

  /// Original slice text without appended link reference definitions.
  final String text;

  /// Text passed to `MarkdownBody`, including any referenced document-level
  /// link definitions when needed.
  final String renderText;

  /// Inclusive start character offset in the full Markdown source.
  final int startChar;

  /// Exclusive end character offset in the full Markdown source.
  final int endChar;

  /// Zero-based index of the first heading inside this chunk across the full
  /// document, so TOC heading keys align even when middle chunks mount first.
  final int firstHeadingIndex;

  int get charLength => math.max(1, endChar - startChar);
}

/// Pre-sliced Markdown document produced by a single O(N) scan (no full AST).
class MarkdownChunkDocument {
  const MarkdownChunkDocument({
    required this.chunks,
    required this.totalChars,
  });

  final List<MarkdownChunk> chunks;
  final int totalChars;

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

  /// Returns a new [MarkdownChunkDocument] with a single character at
  /// [charOffset] replaced in-place (preserving chunk bounds & scroll anchor).
  MarkdownChunkDocument replaceCharInChunk(int charOffset, String replacement) {
    assert(replacement.length == 1);
    if (chunks.isEmpty || charOffset < 0 || charOffset >= totalChars) {
      return this;
    }
    final idx = chunkIndexForCharOffset(charOffset);
    final chunk = chunks[idx];
    final local = charOffset - chunk.startChar;
    if (local < 0 || local >= chunk.text.length) return this;
    final nextChunks = List<MarkdownChunk>.of(chunks);
    nextChunks[idx] = MarkdownChunk(
      index: chunk.index,
      text: chunk.text.replaceRange(local, local + 1, replacement),
      renderText: chunk.renderText.replaceRange(local, local + 1, replacement),
      startChar: chunk.startChar,
      endChar: chunk.endChar,
      firstHeadingIndex: chunk.firstHeadingIndex,
    );
    return MarkdownChunkDocument(chunks: nextChunks, totalChars: totalChars);
  }
}

/// Splits [source] into lazily-renderable top-level Markdown chunks in O(N)
/// without running a full Markdown AST parse.
///
/// - Short documents (`< minSplitChars`) stay a single chunk.
/// - Fenced code blocks (` ``` ` / `~~~`), display math blocks (`$$`), lists,
///   blockquotes, and contiguous tables are never split mid-block.
/// - Document-level reference link definitions (`[id]: url`) are preserved and
///   attached to chunks that contain reference-style link syntax (`[`).
MarkdownChunkDocument splitMarkdownIntoChunks(
  String source, {
  int targetChunkChars = 480,
  int minSplitChars = markdownChunkMinimumLength,
}) {
  if (source.isEmpty || source.length < minSplitChars) {
    return MarkdownChunkDocument(
      chunks: [
        MarkdownChunk(
          index: 0,
          text: source,
          renderText: source,
          startChar: 0,
          endChar: source.length,
          firstHeadingIndex: 0,
        ),
      ],
      totalChars: source.length,
    );
  }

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

  if (blocks.length <= 1) {
    return MarkdownChunkDocument(
      chunks: [
        MarkdownChunk(
          index: 0,
          text: source,
          renderText: source,
          startChar: 0,
          endChar: source.length,
          firstHeadingIndex: 0,
        ),
      ],
      totalChars: source.length,
    );
  }

  final linkRefBlock = linkRefLines.isEmpty ? null : linkRefLines.join('\n');
  final headingBreakThreshold = (targetChunkChars * 0.55).round();
  final chunks = <MarkdownChunk>[];

  var groupStartIndex = 0;
  var groupStartChar = blocks.first.startChar;
  var groupEndChar = blocks.first.endChar;
  var groupHeadings = blocks.first.headingCount;
  var runningHeadings = 0;

  void emitGroup() {
    final text = source.substring(groupStartChar, groupEndChar);
    final needsLinkRefs =
        linkRefBlock != null &&
        text.contains('[') &&
        !text.contains(linkRefBlock);
    final renderText = needsLinkRefs ? '$text\n\n$linkRefBlock' : text;
    chunks.add(
      MarkdownChunk(
        index: chunks.length,
        text: text,
        renderText: renderText,
        startChar: groupStartChar,
        endChar: groupEndChar,
        firstHeadingIndex: runningHeadings,
      ),
    );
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

  return MarkdownChunkDocument(chunks: chunks, totalChars: source.length);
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
