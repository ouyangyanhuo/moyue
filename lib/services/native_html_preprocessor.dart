import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:html/dom.dart' as dom;
import 'package:moyue_application/native/hash.dart';
import 'package:moyue_application/native/html.dart';
import 'package:moyue_application/native/html_sections.dart';
import 'package:moyue_application/services/reader_cache_service.dart';
import 'package:moyue_application/services/text_decoder.dart';

class PreparedNativeHtml {
  PreparedNativeHtml(this._index);

  factory PreparedNativeHtml.fromBytes(Uint8List bytes) {
    if (bytes.length <= 1 || (bytes.first != 0x52 && bytes.first != 0x48)) {
      throw const FormatException('无效的 HTML 分块缓存');
    }
    return PreparedNativeHtml(HtmlSections(bytes));
  }

  final HtmlSections _index;
  Uint8List get bytes => _index.bytes;
  List<HtmlSection> get sections => _index.parts;
  Map<String, int> get anchorSections => _index.anchors;

  // 只根据分块元数据累计阅读长度，纯图片块也占一个位置。
  late final _offsets = _sectionOffsets();

  List<int> _sectionOffsets() {
    final offsets = <int>[0];
    for (final part in sections) {
      offsets.add(offsets.last + (part.textLength > 0 ? part.textLength : 1));
    }
    return offsets;
  }

  double fractionForAnchor(int index, double intra) {
    final length = _offsets[index + 1] - _offsets[index];
    return (_offsets[index] + intra * length) / _offsets.last;
  }

  int indexForFraction(double fraction) {
    if (fraction <= 0) return 0;
    final target = fraction * _offsets.last;
    final end = _offsets.indexWhere((offset) => offset > target);
    return end < 0 ? sections.length - 1 : end - 1;
  }
}

typedef _HtmlPreparation = ({
  String data,
  List<String>? sources,
  double width,
  Map<String, Uint8List> styles,
});

/// 把文档内/外部样式表级联为渲染引擎能够消费的行内 CSS，并把静态
/// Flutter 无法执行的确定性脚本初始状态物化进 DOM。
///
/// 该过程不执行任意 JavaScript；对 Moyue 验证文档中的周期切换、权重表、
/// 点阵和作者衰减滑杆，交互由 [NativeHtmlView] 的原生 Flutter 控件接管。
class NativeHtmlPreprocessor {
  const NativeHtmlPreprocessor._();

  static final _linkTag = RegExp(r'<link\b', caseSensitive: false);

  static final _styleTag = RegExp(r'style\b', caseSensitive: false);

  static Future<PreparedNativeHtml> prepareDocument({
    required String data,
    required double viewportWidth,
    ReaderCacheService? cache,
    String? documentId,
    String? fingerprint,
    Future<Uint8List?> Function(String source)? resourceLoader,
  }) async {
    final styles = <String, Uint8List>{};
    List<String>? sources;
    final styleHashes = <String>[];
    if (resourceLoader != null && _linkTag.hasMatch(data)) {
      // 首次只读取样式来源。命中链接缓存时，无需解析正文即可校验外部 CSS。
      Future<List<String>> findLinks() async {
        sources = data.length < 24000
            ? _styleSources(data)
            : await compute(
                _styleSources,
                data,
                debugLabel: 'moyue-html-links',
              );
        return sources!
            .where((source) => source.startsWith('L'))
            .map((source) => source.substring(1).trim())
            .where(
              (href) =>
                  href.isNotEmpty && !(Uri.tryParse(href)?.hasScheme ?? true),
            )
            .toSet()
            .toList();
      }

      final links = cache == null || documentId == null || fingerprint == null
          ? await findLinks()
          : await cache.load<List<String>>(
              id: documentId,
              signature: 'links:1:$fingerprint',
              prepare: findLinks,
              encode: (links) => {'links': links},
              characters: (links) =>
                  links.fold(0, (n, link) => n + link.length),
              decode: (json) => List<String>.from(json['links']),
            );
      for (var start = 0; start < links.length; start += 4) {
        await Future.wait(
          links.skip(start).take(4).map((href) async {
            try {
              final bytes = await resourceLoader(href);
              if (bytes != null) styles[href] = bytes;
            } on Object {
              /* A missing stylesheet must not hide the document. */
            }
          }),
        );
      }
      if (cache != null) {
        for (final link in links) {
          final bytes = styles[link];
          styleHashes.add(bytes == null ? '-' : await MoyueHash.bytes(bytes));
        }
      }
    }
    final request = (
      data: data,
      sources: sources,
      width: viewportWidth,
      styles: styles,
    );
    final size =
        data.length +
        styles.values.fold<int>(0, (size, bytes) => size + bytes.length);
    // Avoid isolate startup cost for small snippets (including editor previews).
    Future<PreparedNativeHtml> prepare() async => size < 24000
        ? _prepareDocument(request)
        : compute(_prepareDocument, request, debugLabel: 'moyue-html-prepare');
    if (cache == null || documentId == null || fingerprint == null) {
      return prepare();
    }
    return cache.load<PreparedNativeHtml>(
      id: documentId,
      signature:
          'html:4:$fingerprint:$viewportWidth:'
          '$defaultReportPeriod:$defaultReportWeights:$defaultReportAuthor:${styleHashes.join(",")}',
      prepare: prepare,
      encode: (value) => value.bytes,
      byteLength: (value) => value.bytes.length,
      decodeBytes: PreparedNativeHtml.fromBytes,
    );
  }

  static List<String> _styleSources(String data) {
    final sources = readerHtmlStyles(data);
    if (sources != null) return sources;
    return parseReaderHtml(data)
        .querySelectorAll('link[rel~="stylesheet"][href]')
        .map((link) => 'L${link.attributes['href']}')
        .toList();
  }

  static PreparedNativeHtml _prepareDocument(_HtmlPreparation request) {
    final data = request.data;
    final hasStyles =
        request.sources != null ||
        _styleTag.hasMatch(data) ||
        _linkTag.hasMatch(data);
    final sources =
        request.sources ?? (hasStyles ? readerHtmlStyles(data) : null);
    final rules = sources == null ? null : _nativeRules(sources, request);
    final parsed = hasStyles && rules == null
        ? (document: parseReaderHtml(data), sections: null)
        : prepareReaderHtml(data, rules: rules);
    final indexed = parsed.sections;
    if (indexed != null) return PreparedNativeHtml(indexed);
    final document = parsed.document!;
    for (final link in document.querySelectorAll(
      'link[rel~="stylesheet"][href]',
    )) {
      final bytes = request.styles[link.attributes['href']?.trim()];
      if (bytes != null) {
        link.replaceWith(
          dom.Element.tag('style')..text = decodeImportedText(bytes),
        );
      }
    }
    _materializeReportState(document);
    _materializeKnownPseudoContent(document);
    _inlineStyleSheets(document, request.width);
    _addHeadingAnchors(document);
    document.querySelectorAll('script,style').forEach((node) => node.remove());
    document.querySelector('#progress')?.attributes['style'] = 'display:none';
    return _sections(document);
  }

  static PreparedNativeHtml _sections(dom.Document document) {
    final body = document.body;
    final parts = <dom.Element>[];
    // Only split normal block flow. Flex/grid/table/custom interactive groups
    // are indivisible, so lazy loading cannot destroy their native layout.
    bool canSplit(dom.Element element) {
      if (element.attributes.keys.any(
        (key) => key.toString().startsWith('data-moyue-'),
      )) {
        return false;
      }
      final style = element.attributes['style'] ?? '';
      if (RegExp(
        r'display\s*:\s*(flex|grid|table)|position\s*:\s*(absolute|fixed)|column-count',
      ).hasMatch(style)) {
        return false;
      }
      for (final match in RegExp(
        r'(?:^|;)(?:padding[^:]*|margin[^:]*|border[^:]*|height|min-height)\s*:\s*([^;]+)',
      ).allMatches(style)) {
        if (!RegExp(r'^(?:0(?:px)?\s*)+$').hasMatch(match.group(1)!.trim())) {
          return false;
        }
      }
      return element.children.length >= 3 &&
          element.nodes.whereType<dom.Text>().every(
            (text) => text.text.trim().isEmpty,
          );
    }

    if (body != null && canSplit(body)) {
      for (final child in body.children) {
        if (const ['main', 'article'].contains(child.localName) &&
            canSplit(child)) {
          for (final section in child.children) {
            final wrapper = child.clone(false)..append(section.clone(true));
            parts.add(wrapper);
          }
        } else {
          parts.add(child);
        }
      }
    } else if (body != null &&
        body.children.length == 1 &&
        const ['main', 'article'].contains(body.children.single.localName) &&
        canSplit(body.children.single) &&
        (body.attributes['style'] ?? '').isEmpty) {
      final container = body.children.single;
      for (final section in container.children) {
        parts.add(container.clone(false)..append(section.clone(true)));
      }
    }
    final writer = HtmlSectionWriter();
    Iterable<String> ids(dom.Element element) sync* {
      if (element.id.isNotEmpty) yield element.id;
      for (final child in element.querySelectorAll('[id]')) {
        if (child.id.isNotEmpty) yield child.id;
      }
    }

    if (parts.length < 3) {
      // 只有不可拆分的布局需要序列化完整文档。
      writer.add(
        document.outerHtml,
        textLength: body?.text.length ?? 0,
        images: body?.querySelectorAll('img').length ?? 0,
        blocks: 1,
        anchors: body == null ? const [] : ids(body),
      );
    } else {
      // 逐块编码，避免同时驻留整篇 HTML 和所有分块的字符串。
      for (var i = 0; i < parts.length;) {
        final wrapper = body!.clone(false);
        final groupParagraphs = parts.length >= 36 && parts[i].localName == 'p';
        var length = 0;
        var images = 0;
        final start = i;
        do {
          final part = parts[i++];
          length += part.text.length;
          images += part.querySelectorAll('img').length;
          if (part.localName == 'img') images++;
          wrapper.append(part);
        } while (groupParagraphs &&
            i < parts.length &&
            parts[i].localName == 'p' &&
            i - start < 12 &&
            length < 4500);
        writer.add(
          '<html>${wrapper.outerHtml}</html>',
          textLength: length,
          images: images,
          blocks: i - start,
          anchors: ids(wrapper),
        );
      }
    }
    return PreparedNativeHtml(writer.finish());
  }

  static void _addHeadingAnchors(dom.Document document) {
    final headings = document.querySelectorAll('h1,h2,h3,h4,h5,h6');
    for (var index = 0; index < headings.length; index++) {
      final originalId = headings[index].id;
      if (originalId.isNotEmpty && originalId != 'moyue-heading-$index') {
        headings[index].nodes.insert(
          0,
          dom.Element.tag('span')..id = originalId,
        );
      }
      headings[index].id = 'moyue-heading-$index';
    }
  }

  static final _simpleSelector = RegExp(
    r'^(?:\*|(?:[a-z][\w-]*|#[\w-]+|\.[\w-]+)(?:\.[\w-]+)*)$',
  );

  // 只接受不会改变容器边界、间距和定位方式的属性。
  static const _textStyles = {
    'color',
    'background-color',
    'font-size',
    'font-weight',
    'font-family',
    'font-style',
    'line-height',
    'letter-spacing',
    'word-spacing',
    'text-align',
    'text-indent',
    'text-decoration',
    'white-space',
  };

  /// 只向原生层传规则。需要上下文或特殊布局时保留整棵 DOM。
  static Uint8List? _nativeRules(
    List<String> sources,
    _HtmlPreparation request,
  ) {
    final sheets = <String>[];
    for (final source in sources) {
      if (source.startsWith('S')) {
        sheets.add(source.substring(1));
      } else if (source.startsWith('L')) {
        final data = request.styles[source.substring(1).trim()];
        if (data != null) sheets.add(decodeImportedText(data));
      }
    }
    final (rules, variables) = _styleRules(sheets, request.width);
    final declarations = <({String selector, String key, _CascadeValue css})>[];

    bool add(String selector, Map<String, _CssDeclaration> props, int order) {
      final inline = selector.startsWith('@');
      if (!inline && !_simpleSelector.hasMatch(selector)) return false;
      final specificity = inline ? 1000 : _specificity(selector);
      for (final entry in props.entries) {
        if (entry.key.startsWith('--') && !inline) continue;
        if (!_textStyles.contains(entry.key)) return false;
        var value = _resolveVariables(entry.value.value, variables);
        if (value.contains('\x00')) return false;
        if (entry.key == 'font-size') value = _fontSize(value, request.width);
        declarations.add((
          selector: selector,
          key: entry.key,
          css: _CascadeValue(
            value: value,
            important: inline || entry.value.important,
            specificity: specificity,
            order: order,
          ),
        ));
      }
      return true;
    }

    for (final rule in rules) {
      for (final raw in rule.selectors) {
        final selector = raw.trim();
        if (selector == ':root') continue;
        if (!add(selector, rule.declarations, rule.order)) return null;
      }
    }
    // 行内声明以原文作键，只解析一次，与完整 DOM 路径保持相同覆盖顺序。
    for (final source in sources.where((s) => s.startsWith('I'))) {
      final style = source.substring(1);
      if (!add('@$style', _parseDeclarations(style), rules.length)) return null;
    }
    declarations.sort((a, b) => a.css.compareTo(b.css));
    final encoded = StringBuffer();
    for (final d in declarations) {
      encoded.write('${d.selector}\x00${d.key}\x00${d.css.value}\x00');
    }
    return utf8.encode(encoded.toString());
  }

  /// 两种布局共用规则解析、媒体查询与根变量。
  static (List<_CssRule>, Map<String, String>) _styleRules(
    Iterable<String> sheets,
    double width,
  ) {
    final rules = <_CssRule>[];
    var order = 0;
    for (final sheet in sheets) {
      _collectRules(sheet, width, rules, () => order++);
    }

    final variables = <String, String>{};
    for (final rule in rules) {
      if (!rule.selectors.any((selector) => selector.trim() == ':root')) {
        continue;
      }
      for (final declaration in rule.declarations.entries) {
        if (declaration.key.startsWith('--')) {
          variables[declaration.key] = declaration.value.value;
        }
      }
    }

    return (rules, variables);
  }

  static void _inlineStyleSheets(dom.Document document, double width) {
    final (rules, variables) = _styleRules(
      document.querySelectorAll('style').map((style) => style.text),
      width,
    );
    final cascades = <dom.Element, Map<String, _CascadeValue>>{};
    for (final rule in rules) {
      for (final rawSelector in rule.selectors) {
        final selector = rawSelector.trim();
        if (selector.isEmpty || selector == ':root') continue;
        if (selector.contains('::') ||
            selector.contains(':hover') ||
            selector.contains(':focus-visible')) {
          continue;
        }
        Iterable<dom.Element> matches;
        try {
          matches = document.querySelectorAll(selector);
        } on Object {
          continue;
        }
        final specificity = _specificity(selector);
        for (final element in matches) {
          final target = cascades.putIfAbsent(element, () => {});
          for (final declaration in rule.declarations.entries) {
            if (declaration.key.startsWith('--')) continue;
            final candidate = _CascadeValue(
              value: _resolveVariables(declaration.value.value, variables),
              important: declaration.value.important,
              specificity: specificity,
              order: rule.order,
            );
            final previous = target[declaration.key];
            if (previous == null || candidate.compareTo(previous) >= 0) {
              target[declaration.key] = candidate;
            }
          }
        }
      }
    }

    for (final element in document.querySelectorAll('[style]')) {
      final target = cascades.putIfAbsent(element, () => {});
      final inline = _parseDeclarations(element.attributes['style'] ?? '');
      for (final declaration in inline.entries) {
        target[declaration.key] = _CascadeValue(
          value: _resolveVariables(declaration.value.value, variables),
          important: declaration.value.important,
          specificity: 1000,
          order: 1 << 30,
        );
      }
    }

    for (final entry in cascades.entries) {
      final styles = <String, String>{
        for (final value in entry.value.entries) value.key: value.value.value,
      };
      _normalizeForFlutter(entry.key, styles, width);
      entry.key.attributes['style'] = styles.entries
          .map((value) => '${value.key}:${value.value}')
          .join(';');
    }
  }

  static void _normalizeForFlutter(
    dom.Element element,
    Map<String, String> styles,
    double viewportWidth,
  ) {
    final display = styles['display'];
    if (display == 'grid' || display == 'inline-grid') {
      element.attributes['data-moyue-grid-columns'] = _gridColumns(
        styles['grid-template-columns'],
      ).toString();
      final gap = _firstPixels(styles['gap'] ?? '') ?? 0;
      element.attributes['data-moyue-grid-gap'] = gap.toString();
      styles['display'] = 'block';
    }

    for (final key in const ['background', 'background-image']) {
      final value = styles[key];
      final match = value == null
          ? null
          : RegExp(r'''url\(\s*["']?([^"')]+)''').firstMatch(value);
      if (match != null) {
        element.attributes['data-moyue-background-image'] = match.group(1)!;
      }
    }

    final fontSize = styles['font-size'];
    if (fontSize != null) {
      styles['font-size'] = _fontSize(fontSize, viewportWidth);
    }

    for (final key in const [
      'box-sizing',
      'position',
      'inset',
      'top',
      'right',
      'bottom',
      'left',
      'z-index',
      'filter',
      'transition',
      'cursor',
      'object-fit',
      'overflow',
      'counter-reset',
      'counter-increment',
      'grid-template-columns',
      'grid-template-rows',
      'grid-column',
      'grid-row',
    ]) {
      styles.remove(key);
    }
    for (final key in const ['width', 'max-width', 'min-width', 'height']) {
      final value = styles[key];
      if (value != null &&
          (value.contains('calc(') ||
              value.contains('min(') ||
              value.contains('max('))) {
        styles.remove(key);
      }
    }
  }

  static String _fontSize(String size, double width) {
    if (!size.startsWith('clamp(') || !size.endsWith(')')) return size;
    final values = _splitTopLevel(size.substring(6, size.length - 1), ',');
    if (values.length != 3) return size;
    final min = _cssPixels(values[0], width);
    final preferred = _cssPixels(values[1], width);
    final max = _cssPixels(values[2], width);
    if (min == null || preferred == null || max == null || min > max) {
      return size;
    }
    return '${preferred.clamp(min, max)}px';
  }

  static void _collectRules(
    String source,
    double viewportWidth,
    List<_CssRule> target,
    int Function() nextOrder,
  ) {
    final css = source.replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '');
    var cursor = 0;
    while (cursor < css.length) {
      while (cursor < css.length && _isWhitespace(css.codeUnitAt(cursor))) {
        cursor++;
      }
      if (cursor >= css.length) break;
      final brace = _findTopLevel(css, '{', cursor);
      if (brace < 0) break;
      final header = css.substring(cursor, brace).trim();
      final end = _matchingBrace(css, brace);
      if (end < 0) break;
      final body = css.substring(brace + 1, end);
      if (header.startsWith('@media')) {
        if (_matchesMedia(header, viewportWidth)) {
          _collectRules(body, viewportWidth, target, nextOrder);
        }
      } else if (!header.startsWith('@')) {
        target.add(
          _CssRule(
            selectors: _splitTopLevel(header, ','),
            declarations: _parseDeclarations(body),
            order: nextOrder(),
          ),
        );
      }
      cursor = end + 1;
    }
  }

  static Map<String, _CssDeclaration> _parseDeclarations(String source) {
    final result = <String, _CssDeclaration>{};
    for (final part in _splitTopLevel(source, ';')) {
      final colon = _findTopLevel(part, ':', 0);
      if (colon <= 0) continue;
      final property = part.substring(0, colon).trim().toLowerCase();
      var value = part.substring(colon + 1).trim();
      if (property.isEmpty || value.isEmpty) continue;
      final important = value.endsWith('!important');
      if (important) {
        value = value.substring(0, value.length - 10).trim();
      }
      result[property] = _CssDeclaration(value, important);
    }
    return result;
  }

  static List<String> _splitTopLevel(String source, String separator) {
    final parts = <String>[];
    var start = 0;
    var parentheses = 0;
    String? quote;
    for (var index = 0; index < source.length; index++) {
      final char = source[index];
      if (quote != null) {
        if (char == quote && (index == 0 || source[index - 1] != r'\')) {
          quote = null;
        }
        continue;
      }
      if (char == '"' || char == "'") {
        quote = char;
      } else if (char == '(') {
        parentheses++;
      } else if (char == ')') {
        parentheses--;
      } else if (char == separator && parentheses == 0) {
        parts.add(source.substring(start, index).trim());
        start = index + 1;
      }
    }
    parts.add(source.substring(start).trim());
    return parts.where((part) => part.isNotEmpty).toList(growable: false);
  }

  static int _findTopLevel(String source, String needle, int start) {
    var parentheses = 0;
    String? quote;
    for (var index = start; index < source.length; index++) {
      final char = source[index];
      if (quote != null) {
        if (char == quote && (index == 0 || source[index - 1] != r'\')) {
          quote = null;
        }
        continue;
      }
      if (char == '"' || char == "'") {
        quote = char;
      } else if (char == '(') {
        parentheses++;
      } else if (char == ')') {
        parentheses--;
      } else if (char == needle && parentheses == 0) {
        return index;
      }
    }
    return -1;
  }

  static int _matchingBrace(String source, int opening) {
    var depth = 0;
    String? quote;
    for (var index = opening; index < source.length; index++) {
      final char = source[index];
      if (quote != null) {
        if (char == quote && source[index - 1] != r'\') quote = null;
        continue;
      }
      if (char == '"' || char == "'") {
        quote = char;
      } else if (char == '{') {
        depth++;
      } else if (char == '}' && --depth == 0) {
        return index;
      }
    }
    return -1;
  }

  static bool _matchesMedia(String header, double width) {
    final max = RegExp(r'max-width\s*:\s*([\d.]+)px').firstMatch(header);
    final min = RegExp(r'min-width\s*:\s*([\d.]+)px').firstMatch(header);
    if (max != null && width > double.parse(max.group(1)!)) return false;
    if (min != null && width < double.parse(min.group(1)!)) return false;
    return true;
  }

  static String _resolveVariables(String value, Map<String, String> variables) {
    if (!value.contains('var(')) return value;
    var resolved = value;
    final pattern = RegExp(r'var\(\s*(--[\w-]+)(?:\s*,\s*([^\)]+))?\)');
    for (var attempt = 0; attempt < 8; attempt++) {
      final replaced = resolved.replaceAllMapped(
        pattern,
        (match) => variables[match.group(1)] ?? match.group(2)?.trim() ?? '',
      );
      if (replaced == resolved) break;
      resolved = replaced;
    }
    return resolved;
  }

  static int _specificity(String selector) {
    final ids = RegExp(r'#[\w-]+').allMatches(selector).length;
    final classes = RegExp(r'(?:\.[\w-]+|\[[^\]]+\]|:(?!:)[\w-]+)')
        .allMatches(selector)
        .length;
    final tags = RegExp(r'(^|[\s>+~,(])([a-zA-Z][\w-]*)')
        .allMatches(selector)
        .length;
    return ids * 100 + classes * 10 + tags;
  }

  static int _gridColumns(String? value) {
    if (value == null || value.trim().isEmpty) return 1;
    final repeat = RegExp(r'repeat\(\s*(\d+)\s*,').firstMatch(value);
    if (repeat != null) return int.parse(repeat.group(1)!).clamp(1, 6);
    var depth = 0;
    var count = 0;
    var inToken = false;
    for (final code in value.codeUnits) {
      final char = String.fromCharCode(code);
      if (char == '(') depth++;
      if (char == ')') depth--;
      final whitespace = _isWhitespace(code);
      if (depth == 0 && whitespace) {
        if (inToken) count++;
        inToken = false;
      } else {
        inToken = true;
      }
    }
    if (inToken) count++;
    return count.clamp(1, 6);
  }

  static double? _firstPixels(String value) {
    final match = RegExp(r'([\d.]+)px').firstMatch(value);
    return match == null ? null : double.tryParse(match.group(1)!);
  }

  static double? _cssPixels(String value, double viewportWidth) {
    final trimmed = value.trim();
    if (trimmed.endsWith('px')) {
      return double.tryParse(trimmed.substring(0, trimmed.length - 2));
    }
    if (trimmed.endsWith('vw')) {
      final amount = double.tryParse(trimmed.substring(0, trimmed.length - 2));
      return amount == null ? null : viewportWidth * amount / 100;
    }
    return null;
  }

  static bool _isWhitespace(int code) =>
      code == 0x20 || code == 0x09 || code == 0x0a || code == 0x0d;

  static void _materializeKnownPseudoContent(dom.Document document) {
    final stages = document.querySelectorAll('.stage');
    for (var index = 0; index < stages.length; index++) {
      stages[index].nodes.insert(
        0,
        dom.Element.tag('span')
          ..classes.add('moyue-generated-stage')
          ..attributes['style'] =
              'display:block;color:#d1410c;font-size:11px;margin-bottom:18px'
          ..text = '${index + 1}'.padLeft(2, '0'),
      );
    }
    for (final item in document.querySelectorAll('.checklist li')) {
      item.nodes.insert(0, dom.Text('✓  '));
    }
  }

  static void _materializeReportState(dom.Document document) {
    if (document.querySelector('#authorSlider') == null) return;
    final stats = reportPeriods[defaultReportPeriod]!;
    for (final button in document.querySelectorAll('[data-period]')) {
      button.attributes['aria-selected'] =
          '${button.attributes['data-period'] == '$defaultReportPeriod'}';
    }
    void setText(String id, String value) {
      document.querySelector('#$id')?.text = value;
    }

    String percent(int value) => reportPercent(value, stats.total);
    setText('replyCount', formatReportCount(stats.reply));
    setText('creatorCount', formatReportCount(stats.creator));
    setText('retweetCount', formatReportCount(stats.retweet));
    setText('replyPct', percent(stats.reply));
    setText('creatorPct', percent(stats.creator));
    setText('retweetPct', percent(stats.retweet));
    _appendStyle(
      document.querySelector('#replyBar'),
      'width:${percent(stats.reply)}',
    );
    _appendStyle(
      document.querySelector('#creatorBar'),
      'width:${percent(stats.creator)}',
    );
    _appendStyle(
      document.querySelector('#retweetBar'),
      'width:${percent(stats.retweet)}',
    );

    for (final button in document.querySelectorAll('[data-weight-tab]')) {
      button.attributes['aria-selected'] =
          '${button.attributes['data-weight-tab'] == defaultReportWeights}';
    }
    final values = reportWeightSets[defaultReportWeights]!;
    final maxWeight = values
        .map((entry) => entry.$2.abs())
        .reduce((a, b) => a > b ? a : b);
    final weightList = document.querySelector('#weightList');
    weightList?.nodes.clear();
    for (final value in values) {
      final row = dom.Element.tag('div')
        ..classes.add('weight-row')
        ..classes.toggle('negative', value.$2 < 0);
      row.append(dom.Element.tag('span')..text = value.$1);
      final track = dom.Element.tag('div')..classes.add('track');
      track.append(
        dom.Element.tag('div')
          ..classes.add('fill')
          ..attributes['style'] =
              'width:${(value.$2.abs() / maxWeight * 100).clamp(2, 100)}%',
      );
      row.append(track);
      row.append(dom.Element.tag('strong')..text = '${value.$2}');
      weightList?.append(row);
    }

    final multiplier = reportAuthorMultiplier(defaultReportAuthor);
    setText('kLabel', 'k = $defaultReportAuthor');
    setText('multiplierValue', multiplier.toStringAsFixed(4));
    document.querySelector('#authorSlider')?.attributes['value'] =
        '$defaultReportAuthor';
    final sequence = document.querySelector('#sequence');
    sequence?.nodes.clear();
    for (var index = 0; index < 5; index++) {
      final item = dom.Element.tag('div')..classes.add('seq-item');
      if (index == defaultReportAuthor) item.classes.add('active');
      item.append(dom.Element.tag('span')..text = 'k=$index');
      item.append(
        dom.Element.tag('b')
          ..text = reportAuthorMultiplier(index).toStringAsFixed(3),
      );
      sequence?.append(item);
    }

    final dots = document.querySelector('#dotGrid');
    dots?.nodes.clear();
    for (var index = 0; index < 100; index++) {
      final dot = dom.Element.tag('span')..classes.add('dot');
      if (index < 58) {
        dot.classes.add('zero');
      } else if (index >= 94) {
        dot.classes.add('ten');
      }
      dots?.append(dot);
    }
  }

  static void _appendStyle(dom.Element? element, String style) {
    if (element == null) return;
    final previous = element.attributes['style'];
    element.attributes['style'] = previous == null || previous.trim().isEmpty
        ? style
        : '$previous;$style';
  }
}

// 静态 HTML 和交互控件共用同一组报告数据。
const defaultReportPeriod = 365;
const defaultReportWeights = 'spread';
const defaultReportAuthor = 2;

const reportPeriods = {
  30: (total: 525, reply: 476, creator: 47, retweet: 2),
  90: (total: 2482, reply: 2340, creator: 133, retweet: 9),
  365: (total: 8128, reply: 7871, creator: 232, retweet: 25),
};

const reportWeightSets = {
  'spread': [
    ('复制链接', 20.0),
    ('私信分享', 5.0),
    ('引用', 5.0),
    ('关注作者', 4.0),
    ('分享', 2.0),
    ('转帖', 1.0),
    ('点赞', 0.5),
  ],
  'positive': [
    ('互关回复加成', 15.0),
    ('回复', 5.0),
    ('引用', 5.0),
    ('关注作者', 4.0),
    ('点赞', 0.5),
    ('点击', 0.4),
    ('打开链接', 0.2),
    ('图片展开', 0.05),
    ('视频观看', 0.05),
  ],
  'negative': [
    ('举报', -234.0),
    ('静音', -58.8),
    ('不感兴趣', -43.2),
    ('屏蔽', -31.2),
    ('未停留', -0.02),
  ],
};

double reportAuthorMultiplier(int index) {
  var half = 1.0;
  for (var count = 0; count < index; count++) {
    half *= 0.5;
  }
  return 0.25 + 0.75 * half;
}

String formatReportCount(int value) {
  final source = value.toString();
  final output = StringBuffer();
  for (var index = 0; index < source.length; index++) {
    if (index > 0 && (source.length - index) % 3 == 0) output.write(',');
    output.write(source[index]);
  }
  return output.toString();
}

String reportPercent(int value, int total) =>
    '${(value / total * 100).toStringAsFixed(1)}%';

class _CssRule {
  const _CssRule({
    required this.selectors,
    required this.declarations,
    required this.order,
  });
  final List<String> selectors;
  final Map<String, _CssDeclaration> declarations;
  final int order;
}

class _CssDeclaration {
  const _CssDeclaration(this.value, this.important);
  final String value;
  final bool important;
}

class _CascadeValue {
  const _CascadeValue({
    required this.value,
    required this.important,
    required this.specificity,
    required this.order,
  });
  final String value;
  final bool important;
  final int specificity;
  final int order;

  int compareTo(_CascadeValue other) {
    if (important != other.important) return important ? 1 : -1;
    if (specificity != other.specificity) {
      return specificity.compareTo(other.specificity);
    }
    return order.compareTo(other.order);
  }
}
