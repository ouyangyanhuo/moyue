import 'package:flutter/painting.dart';
import 'package:moyue_application/models/book_models.dart';

class TxtPageSegment {
  const TxtPageSegment({
    required this.text,
    required this.indented,
    required this.isParagraphEnd,
  });

  final String text;
  final bool indented;
  final bool isParagraphEnd;
}

class TxtBookPage {
  const TxtBookPage({
    required this.pageIndex,
    required this.showChapterTitle,
    required this.segments,
    required this.startCharOffset,
    required this.endCharOffset,
  });

  final int pageIndex;
  final bool showChapterTitle;
  final List<TxtPageSegment> segments;
  final int startCharOffset;
  final int endCharOffset;

  String get excerpt {
    final buf = StringBuffer();
    for (final seg in segments) {
      final clean = seg.text.trim();
      if (clean.isEmpty) continue;
      if (buf.isNotEmpty) buf.write(' ');
      buf.write(clean);
      if (buf.length >= 64) break;
    }
    final out = buf.toString();
    return out.length <= 64 ? out : '${out.substring(0, 64)}…';
  }
}

/// Paginates a single TXT chapter into exact viewport-fitted [TxtBookPage]s
/// using [TextPainter] so lines never clip vertically and font/margin changes
/// keep the reader anchored to the same character offset.
List<TxtBookPage> paginateTxtChapter({
  required String chapterTitle,
  required List<String> paragraphs,
  required double maxWidth,
  required double maxHeight,
  required TextStyle bodyStyle,
  required TextStyle titleStyle,
  required bool firstLineIndent,
  required TextDirection textDirection,
  required TextScaler textScaler,
}) {
  if (maxWidth <= 24 || maxHeight <= 32) {
    return [
      TxtBookPage(
        pageIndex: 0,
        showChapterTitle: true,
        segments: [
          for (final p in paragraphs)
            TxtPageSegment(text: p, indented: firstLineIndent, isParagraphEnd: true),
        ],
        startCharOffset: 0,
        endCharOffset: paragraphs.fold<int>(0, (sum, p) => sum + p.length),
      ),
    ];
  }

  // Reserve a small vertical safety buffer so font-metric rounding, half-leading,
  // and justified glyph widths never trigger a bottom RenderFlex overflow.
  final usableHeight = maxHeight - 8.0;
  final paragraphSpacing = (bodyStyle.fontSize ?? 17.0) * 0.65;
  final titleBottomSpacing = (titleStyle.fontSize ?? 20.0) * 0.85;
  final indentPrefix = firstLineIndent ? '\u3000\u3000' : '';

  double measureTitleHeight() {
    if (chapterTitle.trim().isEmpty) return 0;
    final painter = TextPainter(
      text: TextSpan(text: chapterTitle, style: titleStyle),
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout(maxWidth: maxWidth);
    final h = painter.height + titleBottomSpacing;
    painter.dispose();
    return h;
  }

  final pages = <TxtBookPage>[];
  var currentSegments = <TxtPageSegment>[];
  var currentStartOffset = 0;
  var currentEndOffset = 0;
  var remainingHeight = usableHeight;
  var showTitleOnCurrent = chapterTitle.trim().isNotEmpty;
  if (showTitleOnCurrent) {
    remainingHeight -= measureTitleHeight();
    if (remainingHeight < 20) remainingHeight = 20;
  }

  void flushPage() {
    pages.add(
      TxtBookPage(
        pageIndex: pages.length,
        showChapterTitle: showTitleOnCurrent,
        segments: List<TxtPageSegment>.unmodifiable(currentSegments),
        startCharOffset: currentStartOffset,
        endCharOffset: currentEndOffset,
      ),
    );
    currentSegments = <TxtPageSegment>[];
    showTitleOnCurrent = false;
    remainingHeight = usableHeight;
    currentStartOffset = currentEndOffset;
  }

  var charCursor = 0;
  for (final rawParagraph in paragraphs) {
    final paragraph = rawParagraph.trim();
    if (paragraph.isEmpty) continue;
    var localStart = 0;
    var isFirstSlice = true;

    while (localStart < paragraph.length) {
      final sliceRaw = paragraph.substring(localStart);
      final displayText = isFirstSlice ? '$indentPrefix$sliceRaw' : sliceRaw;
      final painter = TextPainter(
        text: TextSpan(text: displayText, style: bodyStyle),
        textAlign: TextAlign.justify,
        textDirection: textDirection,
        textScaler: textScaler,
      )..layout(maxWidth: maxWidth);

      final lines = painter.computeLineMetrics();
      if (lines.isEmpty) {
        painter.dispose();
        break;
      }

      // Account for the paragraph gap preceding this paragraph when the page
      // already has a finished paragraph above it.
      final needsLeadingGap =
          currentSegments.isNotEmpty && currentSegments.last.isParagraphEnd;
      final leadingGap = needsLeadingGap ? paragraphSpacing : 0.0;

      final fullHeight = painter.height;
      if (leadingGap + fullHeight <= remainingHeight) {
        currentSegments.add(
          TxtPageSegment(
            text: sliceRaw,
            indented: isFirstSlice && firstLineIndent,
            isParagraphEnd: true,
          ),
        );
        currentEndOffset = charCursor + paragraph.length;
        remainingHeight -= leadingGap + fullHeight;
        painter.dispose();
        localStart = paragraph.length;
        break;
      }

      // Count how many full lines fit into remainingHeight after leadingGap.
      final availableForLines = remainingHeight - leadingGap;
      var usedHeight = 0.0;
      var fittingLines = 0;
      for (final line in lines) {
        if (usedHeight + line.height <= availableForLines) {
          usedHeight += line.height;
          fittingLines++;
        } else {
          break;
        }
      }

      if (fittingLines == 0) {
        painter.dispose();
        if (currentSegments.isNotEmpty || showTitleOnCurrent) {
          flushPage();
          continue;
        }
        // Single line taller than viewport: take at least one line to guarantee progress.
        fittingLines = 1;
      }

      final cutoffY = lines
          .take(fittingLines)
          .fold<double>(0.0, (sum, line) => sum + line.height);
      // Sample just inside the end of the last fitting line.
      final probeY = (cutoffY - (lines[fittingLines - 1].height * 0.45)).clamp(
        0.0,
        painter.height,
      );
      final pos = painter.getPositionForOffset(Offset(maxWidth, probeY));
      var splitInDisplay = pos.offset;
      if (isFirstSlice && firstLineIndent) {
        splitInDisplay = (splitInDisplay - indentPrefix.length).clamp(
          1,
          sliceRaw.length,
        );
      } else {
        splitInDisplay = splitInDisplay.clamp(1, sliceRaw.length);
      }

      // Avoid breaking inside an ASCII word when possible.
      if (splitInDisplay < sliceRaw.length && splitInDisplay > 1) {
        final ch = sliceRaw.codeUnitAt(splitInDisplay);
        final prev = sliceRaw.codeUnitAt(splitInDisplay - 1);
        final isAsciiWord =
            ((ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122)) &&
            ((prev >= 65 && prev <= 90) || (prev >= 97 && prev <= 122));
        if (isAsciiWord) {
          final lastSpace = sliceRaw.lastIndexOf(' ', splitInDisplay - 1);
          if (lastSpace > splitInDisplay - 24 && lastSpace > 0) {
            splitInDisplay = lastSpace + 1;
          }
        }
      }

      final part = sliceRaw.substring(0, splitInDisplay);
      currentSegments.add(
        TxtPageSegment(
          text: part,
          indented: isFirstSlice && firstLineIndent,
          isParagraphEnd: splitInDisplay >= sliceRaw.length,
        ),
      );
      localStart += splitInDisplay;
      currentEndOffset = charCursor + localStart;
      isFirstSlice = false;
      painter.dispose();

      if (localStart < paragraph.length) {
        flushPage();
      } else {
        remainingHeight -= leadingGap + usedHeight;
      }
    }

    charCursor += paragraph.length + 1;
  }

  if (currentSegments.isNotEmpty || pages.isEmpty) {
    flushPage();
  }

  return pages;
}

/// Finds the page index whose half-open character range
/// `[startCharOffset, endCharOffset)` contains [charOffset].
int findPageForCharOffset(List<TxtBookPage> pages, int charOffset) {
  if (pages.isEmpty) return 0;
  for (var i = 0; i < pages.length; i++) {
    if (charOffset < pages[i].endCharOffset || i == pages.length - 1) {
      return i;
    }
  }
  return 0;
}

/// Convenience helper for mapping [BookReaderSettings] to a clean body style.
TextStyle bookBodyTextStyle(TextStyle? base, BookReaderSettings settings, Color color) {
  return (base ?? const TextStyle()).copyWith(
    fontSize: settings.fontSize,
    height: settings.lineHeight,
    color: color,
    letterSpacing: 0.15,
  );
}
