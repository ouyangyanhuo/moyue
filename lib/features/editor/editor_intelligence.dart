import 'package:flutter/material.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

/// Bounded input so generation never needs to transfer the whole document.
String titleSample(String source) =>
    source.length <= 4000 ? source : source.substring(0, 4000);

String _clean(String s) => s
    .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)|<[^>]*>|https?://\S+'), ' ')
    .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m[1]!)
    .replaceAll(
      RegExp(r'^\s*(?:#+|>|[-+*]|\d+\.)\s*|[*_~`\\/:?"<>|#\x00-\x1F]'),
      '',
    )
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

String _short(String text) =>
    _clean(text).characters.take(24).toString().trim();

String quickTitle(String source, String fallback) {
  final sample = titleSample(source);
  for (final line in sample.split('\n')) {
    if (line.trimLeft().startsWith('![')) continue;
    final clean = _short(line.split(RegExp(r'[。！？!?,，；]')).first);
    if (clean.isNotEmpty) return clean;
  }
  return fallback;
}

/// Extractive ranking, using repeated Chinese bigrams and whole Latin words
/// as evidence for phrases. Never sends document text to a service.
List<String> suggestTitles(String sample) {
  final result = <String>{};
  final phrases = <String>[];
  final words = RegExp(r'[a-zA-Z][a-zA-Z0-9.+-]*|(?=([\u3400-\u9fff]{2}))');
  final freq = <String, int>{};
  List<String> terms(String s) =>
      words.allMatches(s.toLowerCase()).map((m) => m[1] ?? m[0]!).toList();
  String? fence;
  String? first;
  for (final raw in titleSample(sample).split('\n')) {
    final line = raw.trim();
    if (fence != null) {
      if (line.startsWith(fence)) fence = null;
      continue;
    }
    if (line.startsWith('```') || line.startsWith('~~~')) {
      fence = line.substring(0, 3);
      continue;
    }
    if (line.startsWith('# ') && result.isEmpty) {
      final heading = _short(line);
      if (heading.isNotEmpty) result.add(heading);
    }
    if (line.startsWith('![') || line.startsWith('|')) continue;
    final plain = _clean(line);
    if (plain.isEmpty) continue;
    first ??= plain;
    for (final part in plain.split(RegExp(r'[。！？；，,;!?…]'))) {
      final phrase = part
          .replaceFirst(
            RegExp(
              r'^(?:最近|今天|这篇文章|我们|我)?(?:在研究|想聊聊|正在学习|来看看|关于|整理了|发现了|在学习|想要|记录一下)',
            ),
            '',
          )
          .trim();
      if (phrase.length < 2) continue;
      phrases.add(phrase);
      for (final word in terms(phrase).toSet()) {
        freq[word] = (freq[word] ?? 0) + 1;
      }
    }
  }
  if (first != null &&
      first.length <= 24 &&
      !RegExp(r'[。！？；，,;!?]').hasMatch(first)) {
    result.add(_short(first));
  }
  final ranked = <(String, double)>[];
  for (var i = 0; i < phrases.length; i++) {
    final p = phrases[i];
    final tokens = terms(p).toSet();
    final repeats = tokens.fold<int>(0, (v, t) => v + (freq[t] ?? 1) - 1);
    final score =
        5 / (i + 1) +
        repeats / (tokens.length + 1) +
        (p.length >= 5 && p.length <= 24 ? 2 : 0);
    ranked.add((p, score));
  }
  ranked.sort((a, b) => b.$2.compareTo(a.$2));
  for (final (p, _) in ranked) {
    result.add(_short(p));
    if (result.length >= 3) break;
  }
  if (first != null) result.add(_short(first));
  return result
      .where((s) => s.isNotEmpty && s != '.' && s != '..')
      .take(3)
      .toList();
}

final listPrefix = RegExp(
  r'^([ \t]*)(?:([-*+] )(\[[ xX]\] )?|(\d+)([.)] )|(>+ ))',
);
final linePrefix = RegExp(
  r'^[ \t]*(?:#{1,6} |[-*+] (?:\[[ xX]\] )?|\d+[.)] |>+ )',
);
const pairs = {
  '(': ')',
  '[': ']',
  '{': '}',
  '（': '）',
  '【': '】',
  '《': '》',
  '“': '”',
  '`': '`',
  r'$': r'$',
};

TextEditingValue editRange(
  String raw,
  int start,
  int end,
  String insert, {
  int? caret,
}) => TextEditingValue(
  text: raw.replaceRange(start, end, insert),
  selection: TextSelection.collapsed(offset: caret ?? start + insert.length),
);

TextEditingValue smartEdit(
  String raw,
  int a,
  int b,
  String added, {
  bool backspace = false,
  bool inCode = false,
}) {
  final start = a == 0 ? 0 : raw.lastIndexOf('\n', a - 1) + 1;
  final left = raw.substring(start, a);
  final right = raw.substring(b, (b + 1).clamp(b, raw.length));
  if (backspace && b == a + 1) {
    if (pairs[raw[a]] == right) return editRange(raw, a, b + 1, '');
    if (!inCode &&
        linePrefix.firstMatch(raw.substring(start, b))?.end == b - start) {
      return editRange(raw, start, b, '');
    }
  }
  if (added == '\n' && a == b) {
    if (left.trim().startsWith('```') && !inCode && right.isEmpty) {
      return editRange(raw, a, b, '\n\n```', caret: a + 1);
    }
    if (inCode) {
      return editRange(raw, a, b, '\n${RegExp(r"^\s*").firstMatch(left)![0]}');
    }
    final m = listPrefix.firstMatch(left);
    if (m != null) {
      if (left.substring(m.end).trim().isEmpty &&
          (right.isEmpty || right == '\n' || right == '\r')) {
        // Keep the Return when leaving an empty list item. A blank line
        // separates the next paragraph from Markdown's lazy continuation.
        return editRange(raw, start, b, m[6] == null ? '\n' : '');
      }
      final number = int.tryParse(m[4] ?? '');
      final marker = number != null
          ? '${number + 1}${m[5]}'
          : m[6] ?? '${m[2]}${m[3] != null ? "[ ] " : ""}';
      return editRange(raw, a, b, '\n${m[1]}$marker');
    }
  }
  if (added.length == 1 && !inCode) {
    if (a == b && right == added && pairs.containsValue(added)) {
      return editRange(raw, a, b, '', caret: b + 1);
    }
    final close = pairs[added];
    if (close != null &&
        (a != b || right.isEmpty || RegExp(r'\s|[\])}]').hasMatch(right))) {
      if ((added == '`' || added == r'$') && left.endsWith(added)) {
        return editRange(raw, a, b, added);
      }
      return editRange(
        raw,
        a,
        b,
        '$added${raw.substring(a, b)}$close',
        caret: b + 1,
      );
    }
  }
  if (added.length > 1 &&
      !inCode &&
      RegExp(r'^https?://[^\s]+$').hasMatch(added)) {
    if (a != b) return editRange(raw, a, b, '[${raw.substring(a, b)}]($added)');
  }
  return editRange(raw, a, b, added);
}

/// Keep the break inside a cell even when a new dialog places the caret
/// after the last pipe. The alignment row must remain valid Markdown.
TextEditingValue insertTableCellBreak(TextEditingValue value) {
  final text = value.text;
  int pos = value.selection.isValid ? value.selection.end : text.length;
  int start = pos == 0 ? 0 : text.lastIndexOf('\n', pos - 1) + 1;
  if (start > 0 && start == text.indexOf('\n') + 1) {
    pos = start - 1;
    start = 0;
  }
  final newline = text.indexOf('\n', pos);
  final line = text.substring(start, newline < 0 ? text.length : newline);
  final trimmed = line.trimRight();
  if (trimmed.endsWith('|') &&
      !trimmed.endsWith(r'\|') &&
      pos >= start + trimmed.length) {
    pos = start + trimmed.length - 1;
  } else if (line.trimLeft().startsWith('|') &&
      pos <= start + line.indexOf('|')) {
    pos = start + line.indexOf('|') + 1;
  }
  return editRange(text, pos, pos, '<br>');
}

/// Add a row below the current row, keeping the header and separator together.
TextEditingValue insertTableRow(TextEditingValue value) {
  final text = value.text;
  final lines = text.split('\n');
  // The separator contains no escaped pipes or inline formatting.
  final separator = lines.length > 1 ? lines[1].trim() : lines.first.trim();
  final columns = separator
      .replaceFirst(RegExp(r'^\|'), '')
      .replaceFirst(RegExp(r'\|$'), '')
      .split('|')
      .length;
  final cursor = value.selection.isValid ? value.selection.end : text.length;
  final headerEnd = lines.length > 1
      ? lines.first.length + 1 + lines[1].length
      : 0;
  final end = text.indexOf('\n', cursor < headerEnd ? headerEnd : cursor);
  final offset = end < 0 ? text.length : end;
  final row = '\n|${'  |' * columns}';
  return editRange(text, offset, offset, row, caret: offset + 3);
}

/// Append a column to every row of the Markdown table and select the new header.
TextEditingValue insertTableColumn(
  TextEditingValue value, {
  String headerLabel = '列',
}) {
  final text = value.text;
  if (text.trim().isEmpty) {
    final header = '$headerLabel 1';
    final created = '| $header |\n| --- |\n|  |';
    return TextEditingValue(
      text: created,
      selection: TextSelection(baseOffset: 2, extentOffset: 2 + header.length),
    );
  }
  final lines = text.split('\n');
  final separator = lines.length > 1 ? lines[1].trim() : lines.first.trim();
  final columns = separator
      .replaceFirst(RegExp(r'^\|'), '')
      .replaceFirst(RegExp(r'\|$'), '')
      .split('|')
      .length;
  final newHeader = '$headerLabel ${columns + 1}';

  final updated = <String>[];
  var headerStart = 0;
  var headerEnd = 0;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.trim().isEmpty) {
      updated.add(line);
      continue;
    }
    final trimmed = line.trimRight();
    final hasTrailingPipe = trimmed.endsWith('|') && !trimmed.endsWith(r'\|');
    final prefix = hasTrailingPipe ? trimmed : '$trimmed |';
    if (i == 0) {
      final nextLine = '$prefix $newHeader |';
      headerStart = prefix.length + 1;
      headerEnd = headerStart + newHeader.length;
      updated.add(nextLine);
    } else if (i == 1) {
      updated.add('$prefix --- |');
    } else {
      updated.add('$prefix  |');
    }
  }
  final result = updated.join('\n');
  return TextEditingValue(
    text: result,
    selection: TextSelection(baseOffset: headerStart, extentOffset: headerEnd),
  );
}

String? structuredPaste(String text) {
  final lines = text.trimRight().split(RegExp(r'\r?\n'));
  if (lines.length < 2 || lines.first.trim().startsWith('```')) return null;
  final columns = lines.first.split('\t').length;
  if (columns > 1 && lines.every((l) => l.split('\t').length == columns)) {
    final rows = lines
        .map((l) => '| ${l.replaceAll('|', r'\|').replaceAll('\t', ' | ')} |')
        .toList();
    rows.insert(1, '|${' --- |' * columns}');
    return rows.join('\n');
  }
  if (RegExp(
    r'^\s*(?:import |class |def |function |const |void |#include |public |fn |var )',
    multiLine: true,
  ).hasMatch(text)) {
    final fence = text.contains('```') ? '~~~~' : '```';
    return '$fence\n$text\n$fence';
  }
  return null;
}

String htmlToMarkdown(String source) {
  String convert(dom.Node node) {
    if (node is dom.Text) return node.data;
    if (node is! dom.Element) return '';
    final tag = node.localName;
    if (const {'script', 'style', 'head', 'iframe', 'object'}.contains(tag)) {
      return '';
    }
    final body = node.nodes.map(convert).join();
    if (RegExp(r'^h[1-6]$').hasMatch(tag ?? '')) {
      return '\n${'#' * int.parse(tag![1])} $body\n\n';
    }
    return switch (tag) {
      'p' || 'div' || 'section' => '$body\n\n',
      'br' => '\n',
      'b' || 'strong' => '**$body**',
      'em' || 'i' => '_${body}_',
      'strike' || 's' || 'del' => '~~$body~~',
      'blockquote' => '> ${body.trim().replaceAll('\n', '\n> ')}\n\n',
      'pre' => '\n```\n${node.text}\n```\n\n',
      'code' => '`$body`',
      'li' =>
        '${node.parent?.localName == 'ol' ? '${node.parent!.children.indexOf(node) + 1}.' : '-'} ${body.trim()}\n',
      'a' when RegExp(r'^https?://').hasMatch(node.attributes['href'] ?? '') =>
        '[$body](${node.attributes['href']})',
      'td' || 'th' => '${body.trim().replaceAll(RegExp(r"\r?\n"), "<br>")}\t',
      'tr' => '${body.trimRight()}\n',
      'table' => structuredPaste(body) ?? body,
      _ => body,
    };
  }

  return html
      .parseFragment(source)
      .nodes
      .map(convert)
      .join()
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}
