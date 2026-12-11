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
    this.scrollable = false,
  });

  final int pageIndex;
  final bool showChapterTitle;
  final List<TxtPageSegment> segments;
  final int startCharOffset;
  final int endCharOffset;
  final bool scrollable;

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

/// Pages are measured on demand. A paragraph is shaped once even when it
/// crosses multiple pages, and the painter is disposed before yielding a page.
Iterable<TxtBookPage> layoutTxtChapterPages({
  required String chapterTitle,
  required List<String> paragraphs,
  required double maxWidth,
  required double maxHeight,
  required TextStyle bodyStyle,
  required TextStyle titleStyle,
  required bool firstLineIndent,
  required TextDirection textDirection,
  required TextScaler textScaler,
  Locale? locale,
}) sync* {
  final showTitle = chapterTitle.trim().isNotEmpty;
  if (maxWidth <= 24 || maxHeight <= 32) {
    yield TxtBookPage(
      pageIndex: 0,
      showChapterTitle: showTitle,
      segments: [
        for (final paragraph in paragraphs)
          TxtPageSegment(
            text: paragraph,
            indented: firstLineIndent,
            isParagraphEnd: true,
          ),
      ],
      startCharOffset: 0,
      endCharOffset: paragraphs.fold(
        0,
        (sum, paragraph) => sum + paragraph.length + 1,
      ),
      scrollable: true,
    );
    return;
  }

  final usableHeight = maxHeight - 8;
  final paragraphSpacing = (bodyStyle.fontSize ?? 17) * 0.65;
  final titleSpacing = (titleStyle.fontSize ?? 20) * 0.85;
  final indentPrefix = firstLineIndent ? '\u3000\u3000' : '';

  var pageIndex = 0;
  var segments = <TxtPageSegment>[];
  var titleOnPage = showTitle;
  var remaining = usableHeight;
  var pageStart = 0;
  var pageEnd = 0;

  TxtBookPage finishPage({bool scrollable = false}) {
    final page = TxtBookPage(
      pageIndex: pageIndex++,
      showChapterTitle: titleOnPage,
      segments: List.unmodifiable(segments),
      startCharOffset: pageStart,
      endCharOffset: pageEnd,
      scrollable: scrollable,
    );
    segments = [];
    titleOnPage = false;
    pageStart = pageEnd;
    remaining = usableHeight;
    return page;
  }

  if (showTitle) {
    final painter = TextPainter(
      text: TextSpan(text: chapterTitle, style: titleStyle),
      textDirection: textDirection,
      textScaler: textScaler,
      locale: locale,
    );
    try {
      painter.layout(maxWidth: maxWidth);
      remaining -= painter.height + titleSpacing;
    } finally {
      painter.dispose();
    }
    if (remaining <= 0) yield finishPage(scrollable: true);
  }

  var charCursor = 0;
  for (final paragraph in paragraphs) {
    if (paragraph.isEmpty) continue;
    final displayText = '$indentPrefix$paragraph';
    final lines = <({int end, double height})>[];
    final painter = TextPainter(
      text: TextSpan(text: displayText, style: bodyStyle),
      textAlign: TextAlign.justify,
      textDirection: textDirection,
      textScaler: textScaler,
      locale: locale,
    );
    try {
      painter.layout(maxWidth: maxWidth);
      final metrics = painter.computeLineMetrics();
      var previousEnd = 0;
      var accumulatedHeight = 0.0;
      for (var i = 0; i < metrics.length; i++) {
        final line = metrics[i];
        accumulatedHeight += line.height;
        final position = painter.getPositionForOffset(
          Offset(line.left + line.width / 2, line.baseline - line.ascent / 2),
        );
        final end = i == metrics.length - 1
            ? paragraph.length
            : (painter.getLineBoundary(position).end - indentPrefix.length)
                  .clamp(previousEnd, paragraph.length);
        if (end <= previousEnd) continue;
        lines.add((end: end, height: accumulatedHeight));
        previousEnd = end;
        accumulatedHeight = 0;
      }
      if (lines.isEmpty) {
        lines.add((end: paragraph.length, height: painter.height));
      }
    } finally {
      painter.dispose();
    }

    var start = 0;
    var end = 0;
    for (final line in lines) {
      var gap =
          end == start && segments.isNotEmpty && segments.last.isParagraphEnd
          ? paragraphSpacing
          : 0.0;
      if (line.height + gap > remaining &&
          (end > start || segments.isNotEmpty || titleOnPage)) {
        if (end > start) {
          segments.add(
            TxtPageSegment(
              text: paragraph.substring(start, end),
              indented: firstLineIndent && start == 0,
              isParagraphEnd: false,
            ),
          );
          pageEnd = charCursor + end;
          start = end;
        }
        yield finishPage();
        gap = 0;
      }
      remaining -= line.height + gap;
      end = line.end;
      // A single line can be taller than the viewport at large text scales.
      if (remaining < 0) {
        segments.add(
          TxtPageSegment(
            text: paragraph.substring(start, end),
            indented: firstLineIndent && start == 0,
            isParagraphEnd: end == paragraph.length,
          ),
        );
        pageEnd = charCursor + end;
        start = end;
        yield finishPage(scrollable: true);
      }
    }
    if (end > start) {
      segments.add(
        TxtPageSegment(
          text: paragraph.substring(start, end),
          indented: firstLineIndent && start == 0,
          isParagraphEnd: true,
        ),
      );
      pageEnd = charCursor + end;
    }
    charCursor += paragraph.length + 1;
  }

  if (segments.isNotEmpty || titleOnPage || pageIndex == 0) yield finishPage();
}

class TxtPagination {
  TxtPagination(Iterable<TxtBookPage> source) : _remaining = source.iterator;

  Iterator<TxtBookPage>? _remaining;
  final pages = <TxtBookPage>[];
  bool get isComplete => _remaining == null;

  bool addPage() {
    final next = _remaining;
    if (next == null) return false;
    if (!next.moveNext()) {
      _remaining = null;
      return false;
    }
    pages.add(next.current);
    return true;
  }
}

/// Finds the page index whose half-open character range
/// `[startCharOffset, endCharOffset)` contains [charOffset].
int findPageForCharOffset(List<TxtBookPage> pages, int charOffset) {
  if (pages.isEmpty) return 0;
  var low = 0;
  var high = pages.length - 1;
  while (low < high) {
    final middle = (low + high) >> 1;
    if (charOffset < pages[middle].endCharOffset) {
      high = middle;
    } else {
      low = middle + 1;
    }
  }
  return low;
}

/// Convenience helper for mapping [BookReaderSettings] to a clean body style.
TextStyle bookBodyTextStyle(
  TextStyle? base,
  BookReaderSettings settings,
  Color color,
) {
  return (base ?? const TextStyle()).copyWith(
    fontSize: settings.fontSize,
    height: settings.lineHeight,
    color: color,
    letterSpacing: 0.15,
  );
}
