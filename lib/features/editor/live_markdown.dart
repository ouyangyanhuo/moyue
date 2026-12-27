import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../reader/document/markdown_chunker.dart';
import 'editor_intelligence.dart';

enum MdStyle {
  heading,
  bold,
  italic,
  strike,
  quote,
  list,
  ordered,
  task,
  link,
  code,
  image,
  math,
  fence,
  table,
  rule,
  indent,
  outdent,
}

class MdRun {
  const MdRun(
    this.start,
    this.end,
    this.text, {
    this.kind,
    this.trimLeft = 0,
    this.trimRight = 0,
    this.level = 0,
    this.marks = const {},
  });
  final int start, end, trimLeft, trimRight, level;
  final String text;
  final MdStyle? kind;
  final Set<MdStyle> marks;
  bool get atom => text == '\uFFFC' && kind != null;
  int get innerStart => start + trimLeft;
  int get innerEnd => end - trimRight;
  bool has(MdStyle style) => kind == style || marks.contains(style);
  MdRun shift(int n) => MdRun(
    start + n,
    end + n,
    text,
    kind: kind,
    trimLeft: trimLeft,
    trimRight: trimRight,
    level: level,
    marks: marks,
  );
}

final _token = RegExp(
  r'\\[^\s]|!?\[[^\]\n]*\]\((?:[^()\n]|\([^()\n]*\))+\)|`[^`\n]+`|\*\*[^*\n]+\*\*|__[^_\n]+__|~~[^~\n]+~~|(?<!\*)\*[^*\n]+\*(?!\*)|(?<![\w_])_[^_\n]+_(?!\w)|\$\$[^$\n]+\$\$|\$[^$\n]+\$',
);
final _tableBorder = RegExp(r'^\s*\|?\s*:?-{3,}:?\s*\|[\s:|\-]*$');

/// Cache local offsets only. Editing a line above a block cannot invalidate
/// offsets inside an otherwise unchanged paragraph.
class ParagraphCache {
  final _lines = <String, List<MdRun>>{};
  int parsed = 0;
  List<MdRun> line(String text) {
    final old = _lines[text];
    if (old != null) return old;
    parsed++;
    if (_lines.length >= 512) _lines.remove(_lines.keys.first);
    final runs = <MdRun>[];
    int pos = 0, level = 0;
    final marks = <MdStyle>{};
    final m = linePrefix.firstMatch(text);
    if (m != null) {
      final prefix = m[0]!;
      final marker = prefix.trimLeft();
      final indent = prefix.substring(0, prefix.length - marker.length);
      if (marker.startsWith('#')) {
        level = marker.trim().length;
        marks.add(MdStyle.heading);
        runs.add(
          MdRun(
            0,
            m.end,
            text.length == m.end ? '\u200B' : '',
            kind: MdStyle.heading,
            trimLeft: m.end,
          ),
        );
      } else if (marker.startsWith('>')) {
        marks.add(MdStyle.quote);
        runs.add(MdRun(0, m.end, '$indent┃ ', kind: MdStyle.quote));
      } else if (marker.contains('[')) {
        runs.add(MdRun(0, m.end, '\uFFFC', kind: MdStyle.task));
      } else {
        final ordered = RegExp(r'^\d').hasMatch(marker);
        runs.add(
          MdRun(
            0,
            m.end,
            ordered ? prefix : '$indent• ',
            kind: ordered ? MdStyle.ordered : MdStyle.list,
          ),
        );
      }
      pos = m.end;
    }
    void plain(int end) {
      if (end > pos) {
        runs.add(
          MdRun(pos, end, text.substring(pos, end), level: level, marks: marks),
        );
      }
      pos = end;
    }

    for (final match in _token.allMatches(text, pos)) {
      final s = match[0]!;
      if (s.startsWith('\\')) continue;
      plain(match.start);
      final kind = s.startsWith('![')
          ? MdStyle.image
          : s.startsWith('[')
          ? MdStyle.link
          : s.startsWith('`')
          ? MdStyle.code
          : s.startsWith(r'$')
          ? MdStyle.math
          : s.startsWith('~~')
          ? MdStyle.strike
          : s.startsWith('**') || s.startsWith('__')
          ? MdStyle.bold
          : MdStyle.italic;
      if (kind == MdStyle.image || kind == MdStyle.math) {
        runs.add(MdRun(pos, match.end, '\uFFFC', kind: kind));
      } else {
        int left = kind == MdStyle.bold || kind == MdStyle.strike ? 2 : 1;
        final nested = {...marks};
        if (kind == MdStyle.bold ||
            kind == MdStyle.italic ||
            kind == MdStyle.strike) {
          while (left * 2 < s.length) {
            final inner = s.substring(left, s.length - left);
            final extra = inner.startsWith('**')
                ? MdStyle.bold
                : inner.startsWith('~~')
                ? MdStyle.strike
                : inner.startsWith('_')
                ? MdStyle.italic
                : inner.startsWith('`')
                ? MdStyle.code
                : null;
            if (extra == null) break;
            final mark = extra == MdStyle.bold
                ? '**'
                : extra == MdStyle.strike
                ? '~~'
                : extra == MdStyle.code
                ? '`'
                : '_';
            if (!inner.endsWith(mark) || inner.length <= mark.length * 2) break;
            nested.add(extra);
            left += mark.length;
          }
        }
        final right = kind == MdStyle.link ? s.length - s.indexOf('](') : left;
        runs.add(
          MdRun(
            pos,
            match.end,
            s.substring(left, s.length - right),
            kind: kind,
            trimLeft: left,
            trimRight: right,
            level: level,
            marks: nested,
          ),
        );
      }
      pos = match.end;
    }
    plain(text.length);
    return _lines[text] = runs;
  }
}

class EditProjection {
  EditProjection(this.source, ParagraphCache cache, {bool live = true}) {
    if (!live) {
      text = source;
      return;
    }
    final out = StringBuffer();
    void add(MdRun r) {
      offsets.add(out.length);
      runs.add(r);
      out.write(r.text);
    }

    final lines = source.split('\n');
    int start = 0;
    for (int i = 0; i < lines.length; i++) {
      final line = lines[i];
      final trim = line.trim();
      int end = start + line.length;
      MdStyle? block;
      int last = i;
      if (trim.startsWith('```') || trim.startsWith('~~~') || trim == r'$$') {
        final fence = trim == r'$$' ? trim : trim.substring(0, 3);
        var j = i + 1;
        while (j < lines.length && lines[j].trim() != fence) {
          j++;
        }
        if (j < lines.length) {
          last = j;
          block = fence == r'$$' ? MdStyle.math : MdStyle.fence;
        } else {
          add(
            MdRun(
              start,
              source.length,
              source.substring(start),
              kind: MdStyle.code,
            ),
          );
          break;
        }
      } else if (trim == '---' || trim == '***') {
        block = MdStyle.rule;
      } else if (line.contains('|') &&
          i + 1 < lines.length &&
          _tableBorder.hasMatch(lines[i + 1])) {
        block = MdStyle.table;
        last++;
        while (last + 1 < lines.length && lines[last + 1].contains('|')) {
          last++;
        }
      }
      if (block != null) {
        while (i < last) {
          end += 1 + lines[++i].length;
        }
        add(MdRun(start, end, '\uFFFC', kind: block));
      } else {
        for (final run in cache.line(line)) {
          add(run.shift(start));
        }
      }
      if (end < source.length) add(MdRun(end, end + 1, '\n'));
      start = end + 1;
    }
    text = out.toString();
  }
  final String source;
  late final String text;
  final runs = <MdRun>[];
  final offsets = <int>[];

  EditProjection._splice(this.source, String visible) {
    text = visible;
  }

  /// A normal IME edit only changes one logical line. Verify both boundaries
  /// against the actual new source (autocorrect may replace a larger range).
  /// Never splice through multiline atoms or change a block delimiter.
  EditProjection update(String next, int caret, ParagraphCache cache) {
    if (source == next) return this;
    EditProjection rebuild() => EditProjection(next, cache);
    if (caret < 0 || caret > source.length || runs.isEmpty) return rebuild();
    final start = caret == 0 ? 0 : source.lastIndexOf('\n', caret - 1) + 1;
    final nl = source.indexOf('\n', caret);
    final end = nl < 0 ? source.length : nl;
    final shift = next.length - source.length;
    final newEnd = end + shift;
    if (newEnd < start ||
        !next.startsWith(source.substring(0, start)) ||
        !next.endsWith(source.substring(end))) {
      return rebuild();
    }
    final line = next.substring(start, newEnd);
    final oldLine = source.substring(start, end);
    if (line.contains('\n') || _structural(line) || _structural(oldLine)) {
      return rebuild();
    }
    final first = _index(start - 1, raw: true) + 1;
    final after = _index(end - 1, raw: true) + 1;
    if ((first > 0 && runs[first - 1].text != '\n') ||
        (after > 0 && runs[after - 1].end > end)) {
      return rebuild();
    }
    final a = first == runs.length ? text.length : offsets[first];
    final b = after == runs.length ? text.length : offsets[after];
    final part = EditProjection(line, cache);
    final result = EditProjection._splice(
      next,
      text.replaceRange(a, b, part.text),
    );
    result.runs.addAll(runs.getRange(0, first));
    result.offsets.addAll(offsets.getRange(0, first));
    for (var i = 0; i < part.runs.length; i++) {
      result.runs.add(part.runs[i].shift(start));
      result.offsets.add(a + part.offsets[i]);
    }
    final delta = part.text.length - (b - a);
    for (var i = after; i < runs.length; i++) {
      result.runs.add(shift == 0 ? runs[i] : runs[i].shift(shift));
      result.offsets.add(offsets[i] + delta);
    }
    return result;
  }

  static bool _structural(String line) {
    final trimmed = line.trim();
    return line.contains('|') ||
        trimmed.startsWith('\x60\x60\x60') ||
        trimmed.startsWith('~~~') ||
        trimmed == r'$$';
  }

  int _index(int v, {bool raw = false}) {
    var lo = 0, hi = runs.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if ((raw ? runs[mid].start : offsets[mid]) <= v) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo - 1;
  }

  MdRun? at(int visible, {bool previous = false}) {
    final i = _index(visible - (previous ? 1 : 0));
    return i < 0 ? null : runs[i];
  }

  int raw(int v, {bool before = false}) {
    if (runs.isEmpty) return v.clamp(0, source.length);
    final i = _index(v - (before ? 1 : 0));
    if (i < 0) return 0;
    final r = runs[i];
    final d = v - offsets[i];
    if (d >= r.text.length) return r.innerEnd;
    return (r.innerStart + d).clamp(r.innerStart, r.innerEnd);
  }

  int visible(int v) {
    final i = _index(v, raw: true);
    if (i < 0) return v.clamp(0, text.length);
    final r = runs[i];
    return offsets[i] +
        (v >= r.innerEnd
            ? r.text.length
            : (v - r.innerStart).clamp(0, r.text.length));
  }

  TextSelection toSource(TextSelection s) {
    if (!s.isValid) return TextSelection.collapsed(offset: source.length);
    final a = raw(s.start);
    final b = s.isCollapsed ? a : raw(s.end, before: true);
    return TextSelection(
      baseOffset: s.baseOffset <= s.extentOffset ? a : b,
      extentOffset: s.baseOffset <= s.extentOffset ? b : a,
    );
  }

  TextSpan span(
    BuildContext context,
    TextStyle? style,
    Widget Function(MdRun, String) embed, {
    Map<(String, int, MdStyle?, int), TextSpan>? cache,
  }) {
    final colors = Theme.of(context).colorScheme;
    final children = <InlineSpan>[];
    for (final r in runs) {
      if (r.atom) {
        final raw = source.substring(r.start, r.end);
        final widget = embed(r, raw);
        final inline =
            r.kind == MdStyle.task ||
            (r.kind == MdStyle.math && !raw.startsWith(r'$$'));
        children.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: inline
                ? widget
                : Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    // RenderEditable measures placeholders at full width but
                    // reserves space for the caret when laying out text. An
                    // oversized placeholder can swallow following line breaks.
                    child: FractionallySizedBox(
                      widthFactor: 0.98,
                      child: widget,
                    ),
                  ),
          ),
        );
        continue;
      }
      if (r.text.isEmpty) continue;
      // Only plain runs are reusable. Embedded widgets capture source offsets.
      var mask = 0;
      for (final mark in r.marks) {
        mask |= 1 << mark.index;
      }
      final key = (r.text, r.level, r.kind, mask);
      final reused = cache?[key];
      if (reused != null) {
        children.add(reused);
        continue;
      }
      final code = r.has(MdStyle.code);
      final span = TextSpan(
        text: r.text,
        style: TextStyle(
          height: r.level > 0 ? 1.8 : null,
          leadingDistribution: TextLeadingDistribution.even,
          fontSize: r.level > 0
              ? (style?.fontSize ?? 16) *
                    [1, 1.65, 1.4, 1.22, 1.12, 1.06, 1.0][r.level]
              : null,
          fontWeight: r.level > 0 || r.has(MdStyle.bold)
              ? FontWeight.w700
              : null,
          fontStyle: r.has(MdStyle.italic) ? FontStyle.italic : null,
          decoration: r.kind == MdStyle.link
              ? TextDecoration.underline
              : r.has(MdStyle.strike)
              ? TextDecoration.lineThrough
              : null,
          color: r.kind == MdStyle.link
              ? colors.primary
              : r.has(MdStyle.quote)
              ? colors.onSurfaceVariant
              : null,
          fontFamily: code ? 'monospace' : null,
          backgroundColor: code ? colors.surfaceContainerHighest : null,
        ),
      );
      children.add(span);
      if (cache != null && r.text.length <= 2048) {
        if (cache.length >= 1024) cache.remove(cache.keys.first);
        cache[key] = span;
      }
    }
    return TextSpan(style: style, children: children);
  }
}

typedef EditorEmbed = Widget Function(BuildContext, MdRun, String);

/// The input method sees visible UTF-16 offsets. Storage, history and
/// restoration use the original Markdown. No document-wide reserialization.
class LiveMarkdownController extends TextEditingController {
  LiveMarkdownController(
    this.source, {
    required this.embed,
    required this.live,
  }) {
    _last = source.value;
    source.addListener(_sourceChanged);
    _rebuild();
  }
  final TextEditingController source;
  final EditorEmbed embed;
  final cache = ParagraphCache();
  final _spans = <(String, int, MdStyle?, int), TextSpan>{};
  (ColorScheme, double?)? _spanTheme;
  final history = UndoHistoryController();
  final active = ValueNotifier<Set<MdStyle>>({});
  final activeHeadingLevel = ValueNotifier<int>(0);
  final canOutdentList = ValueNotifier<bool>(false);
  final _past = <TextEditingValue>[], _future = <TextEditingValue>[];
  late TextEditingValue _last;
  late EditProjection projection;
  bool live;

  void setLive(bool value) {
    if (live == value) return;
    commitComposition();
    _pending.clear();
    onSlash?.call('');
    live = value;
    _rebuild(reset: true);
  }
  bool _replaying = false;
  int _typedAt = 0;
  final _pending = <MdStyle>{};
  TextEditingValue? _composingStart;
  void Function(String)? onSlash;
  ValueChanged<TextSelection>? onFence;

  String get selectedMarkdown {
    final s = selection;
    if (!s.isValid || s.isCollapsed) return '';
    if (!live) return s.textInside(text);
    final first = projection.at(s.start),
        last = projection.at(s.end, previous: true);
    int a = projection.raw(s.start), b = projection.raw(s.end, before: true);
    if (first != null && a == first.innerStart && b >= first.innerEnd) {
      a = first.start;
    }
    if (last != null && b == last.innerEnd && a <= last.innerStart) {
      b = last.end;
    }
    return projection.source.substring(
      s.start == 0 ? 0 : a,
      s.end == text.length ? projection.source.length : b,
    );
  }

  void Function(String, int, int)? onStructuredPaste;
  final window = ValueNotifier<int>(0);
  final _starts = <int>[0];
  int index = 0;
  int get start => _starts[index];
  int get end =>
      index + 1 < _starts.length ? _starts[index + 1] : source.text.length;
  int get count => _starts.length;
  String chunk(int i) => source.text.substring(
    _starts[i],
    i + 1 < count ? _starts[i + 1] : source.text.length,
  );
  bool _expanded = false;
  bool _updating = false;
  bool _typing = false;

  void _split() {
    _starts
      ..clear()
      ..add(0);
    final text = source.text;
    if (_expanded || !live || text.length < 16000) {
      index = 0;
      return;
    }
    final chunks = splitMarkdownIntoChunks(text, targetChunkChars: 3200).chunks;
    for (final part in chunks.skip(1)) {
      if (part.startChar > _starts.last && part.startChar < text.length) {
        _starts.add(part.startChar);
      }
    }
    index = 0;
  }

  bool _initialized = false;
  void _rebuild({bool reset = false, int? previousCaret}) {
    if (!_initialized || reset) {
      _split();
      final pos = source.selection.extentOffset;
      index = math.max(0, _starts.lastIndexWhere((v) => v <= pos));
      if (_initialized) window.value++;
      _initialized = true;
    }
    final current = chunk(index);
    projection = live && !reset && previousCaret != null
        ? projection.update(current, previousCaret - start, cache)
        : EditProjection(current, cache, live: live);
    final sel = source.selection;
    int map(int v) =>
        projection.visible((v - start).clamp(0, projection.source.length));
    _updating = true;
    final previous = super.value;
    super.value = TextEditingValue(
      text: projection.text,
      selection: TextSelection(
        baseOffset: map(sel.baseOffset),
        extentOffset: map(sel.extentOffset),
      ),
    );
    // A decoration or checkbox may change without changing the visible string.
    if (previous == super.value) notifyListeners();
    _updating = false;
    _notifyStyle();
  }

  void activate(int i, int visibleOffset) {
    if (i < 0 || i >= count) return;
    commitComposition();
    _pending.clear();
    onSlash?.call('');
    index = i;
    final part = EditProjection(chunk(i), cache);
    source.selection = TextSelection.collapsed(
      offset: start + part.raw(visibleOffset),
    );
    _rebuild();
    window.value++;
  }

  void selectDocument() {
    commitComposition();
    _expanded = true;
    source.selection = TextSelection(
      baseOffset: 0,
      extentOffset: source.text.length,
    );
    _rebuild(reset: true);
  }

  void _sourceChanged() {
    final now = source.value;
    final old = _last;
    _composingStart = null;
    _last = now;
    if (_updating) return;
    if (now.text != old.text && !_replaying) {
      final ms = DateTime.now().millisecondsSinceEpoch;
      if (!_typing ||
          ms - _typedAt > 500 ||
          _past.isEmpty ||
          !old.selection.isCollapsed) {
        _past.add(old);
        // Bound retained string snapshots for book-length documents.
        final limit = (8000000 ~/ math.max(1, old.text.length)).clamp(3, 80);
        if (_past.length > limit) _past.removeRange(0, _past.length - limit);
      }
      _typedAt = _typing ? ms : 0;
      _future.clear();
    }
    history.value = UndoHistoryValue(
      canUndo: _past.isNotEmpty,
      canRedo: _future.isNotEmpty,
    );
    final diff = now.text.length - old.text.length;
    final outside =
        now.selection.start < start ||
        now.selection.end > end + (index + 1 < count ? diff : 0);
    if (!outside) {
      for (int i = index + 1; i < count; i++) {
        _starts[i] += diff;
      }
    }
    _rebuild(
      previousCaret: old.selection.extentOffset,
      reset:
          outside ||
          (count == 1 &&
              live &&
              !_expanded &&
              now.text.length >= 16000 &&
              old.text.length < 16000) ||
          (_replaying && count > 1) ||
          (count > 1 && !_typing && now.text != old.text),
    );
  }

  void undo({bool redo = false}) {
    final from = redo ? _future : _past;
    if (from.isEmpty) return;
    (redo ? _past : _future).add(source.value);
    _typedAt = 0;
    _pending.clear();
    _replaying = true;
    source.value = from.removeLast();
    _replaying = false;
  }

  void _notifyStyle() {
    final pos = source.selection.extentOffset.clamp(0, source.text.length);
    final left = source.text.substring(
      pos == 0 ? 0 : source.text.lastIndexOf('\n', pos - 1) + 1,
      pos,
    );
    final fullPrefix = linePrefix.firstMatch(left)?[0] ?? '';
    final marker = fullPrefix.trimLeft();
    final styles = <MdStyle>{..._pending};
    final headingLevel = marker.startsWith('#')
        ? marker.trim().length.clamp(1, 6)
        : 0;
    if (headingLevel > 0) styles.add(MdStyle.heading);
    if (marker.startsWith('>')) styles.add(MdStyle.quote);
    if (marker.contains('[')) {
      styles.add(MdStyle.task);
    } else if (marker.isNotEmpty &&
        !marker.startsWith('#') &&
        !marker.startsWith('>')) {
      styles.add(
        RegExp(r'^\d').hasMatch(marker) ? MdStyle.ordered : MdStyle.list,
      );
    }
    final r = projection.at(
      selection.start,
      previous: selection.isCollapsed && selection.start > 0,
    );
    if (r?.kind != null &&
        pos - start >= r!.innerStart &&
        pos - start <= r.innerEnd) {
      styles.addAll(r.marks);
      styles.add(r.kind!);
    }
    if (!active.value.containsAll(styles) ||
        styles.length != active.value.length) {
      active.value = styles;
    }
    if (activeHeadingLevel.value != headingLevel) {
      activeHeadingLevel.value = headingLevel;
    }
    final inList = styles.any(
      const {MdStyle.list, MdStyle.ordered, MdStyle.task}.contains,
    );
    final hasIndent = inList && fullPrefix.length > marker.length;
    if (canOutdentList.value != hasIndent) {
      canOutdentList.value = hasIndent;
    }
  }

  void commitComposition() {
    if (_composingStart != null) {
      value = super.value.copyWith(composing: TextRange.empty);
    }
  }

  bool insertStructuredNewline() {
    final caret = selection;
    if (!caret.isValid || !caret.isCollapsed || _composingStart != null) {
      return false;
    }
    final inList = active.value.any(
      const {MdStyle.list, MdStyle.ordered, MdStyle.task}.contains,
    );
    if (!inList) {
      if (!live) return false;
      var pos = caret.start;
      while (pos > 0 && text.codeUnitAt(pos - 1) == 0x0A) {
        pos--;
      }
      final previous = projection.at(pos, previous: true);
      if (previous == null || !previous.atom) return false;
    }
    value = editRange(text, caret.start, caret.end, '\n');
    return true;
  }

  @override
  set value(TextEditingValue next) {
    if (_updating || !_initialized) {
      super.value = next;
      return;
    }
    if (next.composing.isValid && !next.composing.isCollapsed) {
      _composingStart ??= super.value;
      super.value = next;
      return;
    }
    final committing = _composingStart != null;
    final old = _composingStart ?? super.value;
    _composingStart = null;
    if (next.text == old.text) {
      super.value = next;
      if (!next.selection.isValid) return;
      if (next.selection == old.selection) return;
      final sel = projection.toSource(next.selection);
      _updating = true;
      source.selection = TextSelection(
        baseOffset: start + sel.baseOffset,
        extentOffset: start + sel.extentOffset,
      );
      _updating = false;
      if (old.selection != next.selection) {
        _pending.clear();
        _typedAt = 0;
      }
      _notifyStyle();
      return;
    }
    int a = 0, b = old.text.length, d = next.text.length;
    // Verify the IME's proposed splice with native string comparisons.
    // Autocorrect, composition and nonlocal edits still use the general diff.
    final lengthDelta = d - b;
    final caret = old.selection.start;
    final left = caret + math.min<int>(lengthDelta, 0);
    final right = caret + math.max<int>(lengthDelta, 0);
    if (!committing &&
        old.selection.isCollapsed &&
        left >= 0 &&
        next.selection.isCollapsed &&
        next.selection.start == right &&
        right <= d &&
        caret <= b &&
        next.text.startsWith(old.text.substring(0, left)) &&
        next.text.endsWith(old.text.substring(caret))) {
      a = left;
      b = caret;
      d = right;
    } else {
      final limit = old.selection.isValid ? old.selection.start : b;
      while (a < limit &&
          a < d &&
          old.text.codeUnitAt(a) == next.text.codeUnitAt(a)) {
        a++;
      }
      while (b > a &&
          d > a &&
          old.text.codeUnitAt(b - 1) == next.text.codeUnitAt(d - 1)) {
        b--;
        d--;
      }
      while (a < b &&
          a < d &&
          old.text.codeUnitAt(a) == next.text.codeUnitAt(a)) {
        a++;
      }
    }
    final delta = next.text.substring(a, d);
    final insert = delta == '\r\n' || delta == '\r' ? '\n' : delta;
    final raw = source.text;
    int from = start + projection.raw(a);
    int to = b == a ? from : start + projection.raw(b, before: true);
    final prev = source.selection;
    final first = projection.at(a);
    final last = projection.at(b, previous: true);
    if (a == b &&
        prev.isCollapsed &&
        prev.isValid &&
        prev.start >= start &&
        prev.start <= end &&
        projection.visible(prev.start - start) == a) {
      from = to = prev.start;
    }
    final back =
        insert.isEmpty && old.selection.isCollapsed && b == old.selection.start;
    if (a != b) {
      if (a == 0 &&
          b == old.text.length &&
          old.selection.start == 0 &&
          old.selection.end == b) {
        from = start;
        to = end;
      } else {
        if (first != null &&
            first.trimLeft > 0 &&
            from == start + first.innerStart &&
            to >= start + first.innerEnd &&
            (insert.isEmpty || first != last)) {
          from = start + first.start;
        }
        if (last != null &&
            last.trimRight > 0 &&
            to == start + last.innerEnd &&
            from <= start + last.innerStart &&
            (insert.isEmpty || first != last)) {
          to = start + last.end;
        }
      }
    }
    if (back && live && prev.start > 0) {
      final line = raw.lastIndexOf('\n', prev.start - 1) + 1;
      final prefix = raw.substring(line, prev.start);
      if (linePrefix.firstMatch(prefix)?.end == prefix.length) {
        final trimmed = prefix.replaceFirst(RegExp(r'^(?: {1,2}|\t)'), '');
        source.value = editRange(
          raw,
          line,
          prev.start,
          trimmed == prefix ? '' : trimmed,
        );
        return;
      }
    }
    if (to < from) to = from;
    final inCode =
        first?.kind == MdStyle.code &&
        first!.text.startsWith('```') &&
        first.text.contains('\n');
    // End an inline mark on Return, keeping its closing delimiter on the old line.
    if (insert == '\n' &&
        a == b &&
        last != null &&
        last.trimRight > 0 &&
        from == start + last.innerEnd) {
      from = to = start + last.end;
    }
    // A single IME update can commit the last word and the Return key.
    // Apply the word first, then calculate the next marker at the new caret.
    // Keep the operation atomic for undo and leave pasted blocks untouched.
    final combinedReturn =
        committing &&
        insert.length > 1 &&
        insert.endsWith('\n') &&
        insert.indexOf('\n') == insert.length - 1;
    TextEditingValue change;
    if (combinedReturn) {
      final word = insert
          .substring(0, insert.length - 1)
          .replaceFirst(RegExp(r'\r$'), '');
      final committed = raw.replaceRange(from, to, word);
      final caret = from + word.length;
      change = smartEdit(committed, caret, caret, '\n', inCode: inCode);
    } else {
      change = smartEdit(
        raw,
        from,
        to,
        insert,
        backspace: back,
        inCode: inCode,
      );
    }
    if (live && insert == r'$' && a == b) {
      // Let the user finish the expression before it becomes an atomic widget.
      change = editRange(raw, from, to, insert);
    }
    if (first != null && last != null && first != last && a != b) {
      // Preserve the two unselected fragments when a range crosses markup.
      final close =
          from > start + first.innerStart && from < start + first.innerEnd
          ? raw.substring(start + first.innerEnd, start + first.end)
          : '';
      final open = to > start + last.innerStart && to < start + last.innerEnd
          ? raw.substring(start + last.start, start + last.innerStart)
          : '';
      if (close.isNotEmpty || open.isNotEmpty) {
        change = editRange(
          raw,
          from,
          to,
          '$close$insert$open',
          caret: from + close.length + insert.length,
        );
      }
    }
    if (_pending.isNotEmpty &&
        insert.isNotEmpty &&
        !insert.contains('\n') &&
        a == b) {
      final open = _pending.map(_delimiter).join();
      final close = _pending.toList().reversed.map(_delimiter).join();
      change = editRange(
        raw,
        from,
        to,
        '$open$insert$close',
        caret: from + open.length + insert.length,
      );
      _pending.clear();
    }
    if (change == source.value) {
      _rebuild();
      return;
    }
    _typing =
        (insert.length <= 2 || committing) &&
        !insert.contains('\n') &&
        b - a <= 1;
    try {
      source.value = change;
    } finally {
      _typing = false;
    }
    if (live) {
      if (insert == '\n' &&
          from >= 3 &&
          change.text.length == from + 5 &&
          change.text.startsWith('\n\n```', from)) {
        final offset = change.text.lastIndexOf('\n', from - 1) + 1;
        onFence?.call(
          TextSelection(baseOffset: offset, extentOffset: from + 5),
        );
      }
      final caret = change.selection.extentOffset;
      final line = change.text.substring(
        caret == 0 ? 0 : change.text.lastIndexOf('\n', caret - 1) + 1,
        caret,
      );
      onSlash?.call(
        RegExp(r'^/[\w\u3400-\u9fff]*$').hasMatch(line) ? line : '',
      );
      if (!combinedReturn && insert.contains('\n') && !inCode) {
        final converted = structuredPaste(insert);
        if (converted != null) {
          onStructuredPaste?.call(converted, from, from + insert.length);
        }
      }
    }
  }

  String _delimiter(MdStyle k) => switch (k) {
    MdStyle.bold => '**',
    MdStyle.italic => '_',
    MdStyle.strike => '~~',
    MdStyle.code => '`',
    _ => '',
  };

  /// Cycles heading level on the active line: body -> H1 -> H2 -> H3 -> body.
  void cycleHeading() {
    final current = activeHeadingLevel.value;
    if (current <= 0) {
      toggle(MdStyle.heading, headingLevel: 1);
    } else if (current == 1) {
      toggle(MdStyle.heading, headingLevel: 2);
    } else if (current == 2) {
      toggle(MdStyle.heading, headingLevel: 3);
    } else {
      // Passing the active level removes the heading marker cleanly.
      toggle(MdStyle.heading, headingLevel: current);
    }
  }

  void toggle(MdStyle kind, {int headingLevel = 2}) {
    commitComposition();
    final raw = source.text;
    final sel = source.selection;
    if (!sel.isValid) return;
    final a = sel.start, b = sel.end;
    final mark = _delimiter(kind);
    if (mark.isNotEmpty &&
        !sel.isCollapsed &&
        sel.textInside(raw).contains('\n')) {
      final lines = sel.textInside(raw).split('\n');
      bool wrapped(String s) =>
          s.length >= mark.length * 2 && s.startsWith(mark) && s.endsWith(mark);
      final remove = lines.where((s) => s.isNotEmpty).every(wrapped);
      final newText = lines
          .map(
            (s) => s.isEmpty
                ? s
                : remove
                ? s.substring(mark.length, s.length - mark.length)
                : '$mark$s$mark',
          )
          .join('\n');
      source.value = TextEditingValue(
        text: raw.replaceRange(a, b, newText),
        selection: TextSelection(
          baseOffset: a,
          extentOffset: a + newText.length,
        ),
      );
      return;
    }
    if (mark.isNotEmpty) {
      final r = projection.at(
        selection.start,
        previous: sel.isCollapsed && selection.start > 0,
      );
      if (live &&
          r != null &&
          r.has(kind) &&
          a >= start + r.innerStart &&
          b <= start + r.innerEnd) {
        if (sel.isCollapsed && a == start + r.innerEnd) {
          source.selection = TextSelection.collapsed(offset: start + r.end);
          _pending.clear();
          _notifyStyle();
          return;
        }
        final left = raw.substring(start + r.start, start + r.innerStart);
        final right = raw.substring(start + r.innerEnd, start + r.end);
        final delimiter = left.contains(mark) ? mark : left;
        final updated =
            left.replaceFirst(delimiter, '') +
            r.text +
            right.replaceFirst(delimiter, '');
        source.value = TextEditingValue(
          text: raw.replaceRange(start + r.start, start + r.end, updated),
          selection: TextSelection(
            baseOffset: a - delimiter.length,
            extentOffset: b - delimiter.length,
          ),
        );
        return;
      }
      if (sel.isCollapsed) {
        if (!_pending.add(kind)) _pending.remove(kind);
        _notifyStyle();
        return;
      }
      final wrapped =
          a >= mark.length &&
          raw.substring(a - mark.length, a) == mark &&
          raw.startsWith(mark, b);
      final contents = raw.substring(a, b);
      final x = wrapped ? a - mark.length : a + mark.length;
      source.value = TextEditingValue(
        text: wrapped
            ? raw.replaceRange(a - mark.length, b + mark.length, contents)
            : raw.replaceRange(a, b, '$mark$contents$mark'),
        selection: TextSelection(
          baseOffset: x,
          extentOffset: x + contents.length,
        ),
      );
      return;
    }
    final line = a == 0 ? 0 : raw.lastIndexOf('\n', a - 1) + 1;
    final stop = raw.indexOf('\n', math.max(a, b - 1));
    final limit = stop < 0 ? raw.length : stop;
    final lines = raw.substring(line, limit).split('\n');
    final marker = switch (kind) {
      MdStyle.heading => '${'#' * headingLevel.clamp(1, 6)} ',
      MdStyle.quote => '> ',
      MdStyle.list => '- ',
      MdStyle.task => '- [ ] ',
      MdStyle.ordered => '1. ',
      _ => '',
    };
    int delta = 0, firstDelta = 0;
    for (int i = 0; i < lines.length; i++) {
      final current = lines[i];
      final old = linePrefix.firstMatch(current)?[0] ?? '';
      final indent = RegExp(r'^\s*').firstMatch(current)![0]!;
      if (kind == MdStyle.indent) {
        lines[i] = '  $current';
      } else if (kind == MdStyle.outdent) {
        lines[i] = current.replaceFirst(RegExp(r'^(?: {1,2}|\t)'), '');
      } else if (marker.isNotEmpty) {
        final prefix = kind == MdStyle.ordered ? '${i + 1}. ' : marker;
        final remove =
            old.trimLeft() == prefix ||
            (kind == MdStyle.task && old.contains('['));
        lines[i] =
            indent +
            (remove ? '' : prefix) +
            current.substring(old.isEmpty ? indent.length : old.length);
      }
      delta += lines[i].length - current.length;
      if (i == 0) firstDelta = delta;
    }
    final updated = raw.replaceRange(line, limit, lines.join('\n'));
    source.value = TextEditingValue(
      text: updated,
      selection: TextSelection(
        baseOffset: (a + firstDelta).clamp(line, updated.length),
        extentOffset: (b + delta).clamp(line, updated.length),
      ),
    );
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (!live || (_composingStart == null && text != projection.text)) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final theme = (Theme.of(context).colorScheme, style?.fontSize);
    if (_spanTheme != theme) {
      _spans.clear();
      _spanTheme = theme;
    }
    final base = projection.span(
      context,
      style,
      (r, s) => embed(context, r, s),
      cache: _spans,
    );
    if (_composingStart == null) {
      // Without a glyph the first empty line can inherit the preceding
      // placeholder's height. Anchor it in the painted span only, never in
      // the IME value, Markdown source, clipboard or undo history.
      if (!text.endsWith('\uFFFC\n')) return base;
      return TextSpan(
        style: style,
        children: [
          ...base.children!,
          const TextSpan(text: '\u200B', semanticsLabel: ''),
        ],
      );
    }
    // Keep unrelated inline widgets mounted while the IME is composing.
    final range = value.composing;
    final tail = text.length - range.end;
    final end = projection.text.length - tail;
    if (!range.isValid ||
        end < range.start ||
        !text.startsWith(projection.text.substring(0, range.start)) ||
        !projection.text.endsWith(text.substring(range.end))) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final output = <InlineSpan>[];
    int pos = 0;
    bool placed = false;
    void insert() {
      if (placed) return;
      placed = true;
      output.add(
        TextSpan(
          text: range.textInside(text),
          style: withComposing
              ? const TextStyle(decoration: TextDecoration.underline)
              : null,
        ),
      );
    }

    for (final span in base.children!) {
      final n = span is TextSpan ? span.text!.length : 1;
      if (pos + n <= range.start) {
        output.add(span);
      } else if (pos >= end) {
        insert();
        output.add(span);
      } else {
        if (pos < range.start && span is TextSpan) {
          output.add(
            TextSpan(
              text: span.text!.substring(0, range.start - pos),
              style: span.style,
            ),
          );
        }
        insert();
        if (pos + n > end && span is TextSpan) {
          output.add(
            TextSpan(text: span.text!.substring(end - pos), style: span.style),
          );
        }
      }
      pos += n;
    }
    insert();
    return TextSpan(style: style, children: output);
  }

  @override
  void dispose() {
    source.removeListener(_sourceChanged);
    history.dispose();
    active.dispose();
    activeHeadingLevel.dispose();
    canOutdentList.dispose();
    window.dispose();
    super.dispose();
  }
}
