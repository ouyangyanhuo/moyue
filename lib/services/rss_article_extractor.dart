import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/models/rss_reader_models.dart';
import 'package:moyue_application/native/rss.dart';
import 'package:moyue_application/services/text_decoder.dart';

typedef PreparedFeedContent = ({RssReaderArticle? article, bool substantial});

// 后台只接收可传递的数据。解析器在发起 HTTP 请求时才创建客户端。
PreparedFeedContent _prepareEmbeddedInBackground(
  ({FeedArticle article, bool native}) data,
) => RssArticleExtractor(useNative: data.native)._prepareEmbedded(data.article);

RssReaderArticle _extractWebContent(
  ({
    String html,
    FeedArticle article,
    Uri url,
    String title,
    String author,
    bool native,
  }) data,
) => RssArticleExtractor(useNative: data.native).extractFromFragmentHtml(
  html: data.html,
  fallbackArticle: data.article,
  baseUrl: data.url,
  titleOverride: data.title,
  authorOverride: data.author,
  origin: RssContentOrigin.webViewReadability,
);

RssReaderArticle _extractPage(
  ({Uint8List bytes, FeedArticle article, Uri url, bool native}) data,
) => RssArticleExtractor(useNative: data.native).extractFromDocumentHtml(
  html: decodeImportedText(data.bytes),
  fallbackArticle: data.article,
  baseUrl: data.url,
  origin: RssContentOrigin.httpReadability,
);

/// 原生平台由 Lexbor 选取正文，Web 和未加载原生库的平台沿用 Dart DOM。
class RssArticleExtractor {
  RssArticleExtractor({http.Client? client, bool useNative = true})
    : _client = client,
      _useNative = useNative && nativeRssAvailable,
      _ownsClient = client == null;

  http.Client? _client;
  final bool _useNative;
  final bool _ownsClient;

  static const _stripTags = {
    'script',
    'style',
    'noscript',
    'iframe',
    'svg',
    'canvas',
    'nav',
    'footer',
    'aside',
    'form',
    'button',
    'input',
    'select',
    'textarea',
    'dialog',
    'template',
    'object',
    'embed',
    'audio',
    'video',
    'source',
    'track',
  };

  static final _negativePattern = RegExp(
    r'(combx|comment|community|disqus|extra|foot|header|menu|remark|rss|shoutbox|sidebar|sponsor|ad-break|agegate|pagination|pager|popup|modal|cookie|gdpr|consent|share|social|related|recommend|breadcrumb|toolbar|navbar|topbar|bottombar|copyright|subscribe|newsletter|promo|banner|widget|advert|ad_|ads_|ad-|ads-|login|signup|paywall|toc|table-of-contents)',
    caseSensitive: false,
  );

  static final _positivePattern = RegExp(
    r'(article|body|content|entry|hentry|h-entry|main|page|post|text|blog|story|markdown|prose|rich_media_content|js_content)',
    caseSensitive: false,
  );

  static final _noiseImagePattern = RegExp(
    r'(avatar|icon|logo|emoji|smiley|badge|spacer|blank|pixel|tracker|analytics|gravatar|doubleclick|googlesyndication|1x1)',
    caseSensitive: false,
  );

  static final _truncationTeaserPattern = RegExp(
    r'(阅读全文|查看原文|继续阅读|展开全文|点击查看|read\s+more|continue\s+reading|\[\.{3}\]|\.{3}|…)\s*$',
    caseSensitive: false,
  );

  static final _punctuationPattern = RegExp(r'[，。；！？、,.!?;:]');

  static final _displayMathPattern = RegExp(
    r'(?:\$\$([\s\S]+?)\$\$)|(?:\\\[([\s\S]+?)\\\])',
  );

  static final _mathScriptTypePattern = RegExp(
    r'^math/(?:tex|latex|asciimath)',
    caseSensitive: false,
  );

  static final _displayStyleWrapperPattern = RegExp(
    r'^\{\s*\\(?:display|text)style\s+([\s\S]+)\}$',
  );

  static const _semanticSelectors = [
    '#js_content',
    '.rich_media_content',
    '[itemprop="articleBody"]',
    'article',
    'main',
    '[role="main"]',
    '.article-content',
    '.post-content',
    '.entry-content',
    '.markdown-body',
    '.article-body',
    '.post-body',
  ];

  Future<PreparedFeedContent> prepareEmbedded(FeedArticle article) async {
    if ((article.contentHtml?.length ?? 0) < backgroundDocumentTextThreshold) {
      return _prepareEmbedded(article);
    }
    return compute(
      _prepareEmbeddedInBackground,
      (article: article, native: _useNative),
      debugLabel: 'Prepare RSS article',
    );
  }

  PreparedFeedContent _prepareEmbedded(FeedArticle article) {
    final extracted = extractFeedContent(article);
    if (extracted == null || extracted.blocks.isEmpty) {
      return (article: null, substantial: false);
    }
    // 中文按两个单位计入。超过截断判断上限后，不再拼接或扫描后续正文。
    var effectiveLength = 0;
    var lastText = '';
    for (final block in extracted.blocks) {
      if (block.isImage) continue;
      final text = block.text.trim();
      if (text.isEmpty) continue;
      lastText = text;
      effectiveLength += text.length;
      if (effectiveLength >= 1000) break;
      for (final unit in text.codeUnits) {
        if (unit >= 0x4e00 && unit <= 0x9fff) effectiveLength++;
      }
      if (effectiveLength >= 1000) break;
    }
    final looksTruncated = effectiveLength < 1000 &&
        _truncationTeaserPattern.hasMatch(lastText);
    final raw = article.contentHtml ?? '';
    final hasStructure =
        extracted.blocks.length >= 3 ||
        extracted.imageCount > 0 ||
        raw.contains('<p') ||
        raw.contains('<h2') ||
        raw.contains('<blockquote') ||
        raw.contains('<pre');
    return (
      article: extracted,
      substantial: effectiveLength >= 300 && hasStructure && !looksTruncated,
    );
  }

  /// Parses whatever embedded HTML the feed provides, even when short, so L4
  /// offline fallback can keep structured paragraphs & images over plain text.
  RssReaderArticle? extractFeedContent(FeedArticle article) {
    final raw = article.contentHtml?.trim();
    if (raw == null || raw.isEmpty) return null;
    final extracted = extractFromFragmentHtml(
      html: raw,
      baseUrl: article.link,
      fallbackArticle: article,
      origin: RssContentOrigin.feedFullText,
    );
    return extracted.blocks.isEmpty ? null : extracted;
  }

  /// Fetches the article's web page over HTTP and extracts its readable body.
  Future<RssReaderArticle?> fetchAndExtract(FeedArticle article) async {
    final link = article.link;
    if (link == null) return null;
    try {
      final response = await (_client ??= http.Client())
          .get(
            link,
            headers: const {
              'user-agent':
                  'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36',
              'accept':
                  'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
              'accept-language': 'zh-CN,zh;q=0.9,en;q=0.8',
            },
          )
          .timeout(const Duration(seconds: 12));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }
      final url = response.request?.url ?? link;
      final bytes = response.bodyBytes;
      if (bytes.isEmpty) return null;
      // 大网页的字符集解码、解析和内容块组装在同一后台任务内完成。
      if (bytes.length >= backgroundDocumentTextThreshold) {
        return await compute(
          _extractPage,
          (bytes: bytes, article: article, url: url, native: _useNative),
          debugLabel: 'Extract RSS page',
        );
      }
      return extractFromDocumentHtml(
        html: decodeImportedText(bytes),
        baseUrl: url,
        fallbackArticle: article,
        origin: RssContentOrigin.httpReadability,
      );
    } on Object {
      return null;
    }
  }

  /// 动态网页只传正文和元数据到后台，避免捕获 WebView 控制器。
  Future<RssReaderArticle> prepareWebContent({
    required String html,
    required FeedArticle article,
    required Uri url,
    required String title,
    required String author,
  }) async {
    final data = (
      html: html,
      article: article,
      url: url,
      title: title,
      author: author,
      native: _useNative,
    );
    if (html.length < backgroundDocumentTextThreshold) {
      return _extractWebContent(data);
    }
    return compute(_extractWebContent, data, debugLabel: 'Extract RSS fragment');
  }

  /// Extracts a clean [RssReaderArticle] from a full HTML document (fetched via
  /// HTTP or captured from WebView).
  RssReaderArticle extractFromDocumentHtml({
    required String html,
    required FeedArticle fallbackArticle,
    required RssContentOrigin origin,
    Uri? baseUrl,
    String? titleOverride,
    String? authorOverride,
  }) {
    return _extract(
      html,
      fallbackArticle,
      origin,
      baseUrl: baseUrl,
      titleOverride: titleOverride,
      authorOverride: authorOverride,
      fragment: false,
    );
  }

  /// 订阅全文和深度提取返回的片段已经选定正文，保留所有有效段落。
  RssReaderArticle extractFromFragmentHtml({
    required String html,
    required FeedArticle fallbackArticle,
    required RssContentOrigin origin,
    Uri? baseUrl,
    String? titleOverride,
    String? authorOverride,
  }) {
    return _extract(
      html,
      fallbackArticle,
      origin,
      baseUrl: baseUrl,
      titleOverride: titleOverride,
      authorOverride: authorOverride,
      fragment: true,
    );
  }

  RssReaderArticle _extract(
    String html,
    FeedArticle article,
    RssContentOrigin origin, {
    Uri? baseUrl,
    String? titleOverride,
    String? authorOverride,
    required bool fragment,
  }) {
    RssBlockReader? reader;
    dom.Element? root;
    String? metaTitle;
    String? metaAuthor;
    if (_useNative) {
      reader = RssBlockReader(html, fragment: fragment);
      metaTitle = reader.field();
      metaAuthor = _cleanText(reader.field());
    } else {
      if (fragment) {
        root = dom.Element.tag('div');
        final nodes = html_parser.parseFragment(html).nodes.toList(growable: false);
        for (final node in nodes) {
          root.append(node);
        }
      } else {
        final document = html_parser.parse(html);
        metaTitle = _extractMetaTitle(document);
        metaAuthor = _extractMetaAuthor(document);
        root = document.body;
        if (root == null) return RssReaderArticle.fromSummaryFallback(article);
      }
      _normalizeMathElements(root);
      _pruneNoise(root, keepHeaderTags: fragment);
      if (!fragment) root = _selectMainContainer(root) ?? root;
    }
    final title = _pickTitle(
      preferred: titleOverride,
      articleTitle: article.title,
      metaTitle: metaTitle,
      sourceTitle: article.sourceTitle,
    );
    final url = baseUrl ?? article.link;
    return RssReaderArticle(
      articleId: article.id,
      title: title,
      sourceTitle: article.sourceTitle,
      author: _cleanText(authorOverride) ??
          _cleanText(article.author) ??
          metaAuthor,
      publishedAt: article.publishedAt,
      link: url,
      blocks: _extractBlocks(root, reader, baseUrl: url, articleTitle: title),
      origin: origin,
    );
  }

  void _normalizeMathElements(dom.Element root) {
    // 1. MathJax v2 <script type="math/tex"> / <script type="math/tex; mode=display">
    for (final script in root.querySelectorAll('script').toList(growable: false)) {
      final type = (script.attributes['type'] ?? '').trim();
      if (!_mathScriptTypePattern.hasMatch(type)) continue;
      final tex = _cleanLatexSource(script.text);
      final display = type.toLowerCase().contains('mode=display');
      _removeMathJaxSiblings(script);
      if (tex.isEmpty) {
        script.remove();
        continue;
      }
      script.replaceWith(_buildMathMarker(tex, display: display));
    }

    // 2. KaTeX display & inline containers (.katex-display, .katex)
    for (final el in root.querySelectorAll('.katex-display').toList(growable: false)) {
      if (el.parent == null) continue;
      final tex = _extractTexFromElement(el);
      if (tex != null) {
        el.replaceWith(_buildMathMarker(tex, display: true));
      }
    }
    for (final el in root.querySelectorAll('.katex').toList(growable: false)) {
      if (el.parent == null) continue;
      final tex = _extractTexFromElement(el);
      if (tex != null) {
        el.replaceWith(_buildMathMarker(tex, display: false));
      }
    }

    // 3. MathJax v3 <mjx-container>
    for (final el in root.querySelectorAll('mjx-container').toList(growable: false)) {
      if (el.parent == null) continue;
      final tex = _extractTexFromElement(el);
      if (tex != null) {
        final display =
            el.attributes['display']?.toLowerCase() == 'true' ||
            (el.attributes['jax']?.toUpperCase() == 'CHTML' &&
                el.classes.contains('MathJax_Display'));
        el.replaceWith(_buildMathMarker(tex, display: display));
      }
    }

    // 4. Explicit TeX data attributes (Zhihu .ztext-math, CSDN, Juejin, Notion, etc.)
    for (final el in root
        .querySelectorAll('[data-tex], [data-latex], [data-formula]')
        .toList(growable: false)) {
      if (el.parent == null) continue;
      final raw =
          el.attributes['data-tex'] ??
          el.attributes['data-latex'] ??
          el.attributes['data-formula'];
      final tex = _cleanLatexSource(raw ?? '');
      if (tex.isEmpty) continue;
      final display = _looksLikeDisplayMathElement(el);
      el.replaceWith(_buildMathMarker(tex, display: display));
    }

    // 5. Standard MathML <math> (Wikipedia, ar5iv, LaTeXML, MathML annotations)
    for (final el in root.querySelectorAll('math').toList(growable: false)) {
      if (el.parent == null) continue;
      final tex = _extractTexFromElement(el);
      if (tex != null) {
        final display =
            el.attributes['display']?.toLowerCase() == 'block' ||
            (el.parent?.classes.contains('mwe-math-element') == true &&
                (el.parent?.querySelector('.mwe-math-fallback-image-display') !=
                    null));
        // If wrapped in Wikipedia's `.mwe-math-element`, replace the wrapper so
        // its fallback SVG/PNG image doesn't render alongside the formula.
        final target =
            el.parent?.classes.contains('mwe-math-element') == true
            ? el.parent!
            : el;
        target.replaceWith(_buildMathMarker(tex, display: display));
      }
    }

    // 6. Fallback math images (Wikipedia / WordPress / LaTeX-to-PNG sites)
    for (final img in root.querySelectorAll('img').toList(growable: false)) {
      if (img.parent == null) continue;
      final classes = (img.attributes['class'] ?? '').toLowerCase();
      final isMathImg =
          classes.contains('mwe-math-fallback-image') ||
          classes.contains('latex') ||
          RegExp(r'(?:^|\s)(?:tex|math|formula)(?:\s|$)').hasMatch(classes);
      if (!isMathImg) continue;
      final alt = _cleanLatexSource(img.attributes['alt'] ?? '');
      if (alt.isEmpty) continue;
      final display =
          classes.contains('display') ||
          classes.contains('block') ||
          (img.parent?.localName?.toLowerCase() == 'p' &&
              _normalizedText(img.parent!).isEmpty);
      img.replaceWith(_buildMathMarker(alt, display: display));
    }
  }

  void _removeMathJaxSiblings(dom.Element script) {
    final parent = script.parent;
    if (parent == null) return;
    final siblings = parent.children;
    final idx = siblings.indexOf(script);
    if (idx <= 0) return;
    for (var i = idx - 1; i >= math.max(0, idx - 2); i--) {
      final prev = siblings[i];
      final cls = prev.attributes['class'] ?? '';
      if (cls.contains('MathJax') || cls.contains('MJX')) {
        prev.remove();
      }
    }
  }

  String? _extractTexFromElement(dom.Element element) {
    for (final annotation in element.querySelectorAll('annotation')) {
      final encoding = (annotation.attributes['encoding'] ?? '').toLowerCase();
      if (encoding.contains('tex') || encoding.contains('latex')) {
        final tex = _cleanLatexSource(annotation.text);
        if (tex.isNotEmpty) return tex;
      }
    }
    final attr =
        element.attributes['alttext'] ??
        element.attributes['data-tex'] ??
        element.attributes['data-latex'] ??
        element.attributes['data-formula'];
    if (attr != null) {
      final tex = _cleanLatexSource(attr);
      if (tex.isNotEmpty) return tex;
    }
    final nestedMath = element.querySelector('math[alttext]');
    if (nestedMath != null) {
      final tex = _cleanLatexSource(nestedMath.attributes['alttext'] ?? '');
      if (tex.isNotEmpty) return tex;
    }
    return null;
  }

  bool _looksLikeDisplayMathElement(dom.Element element) {
    final tag = element.localName?.toLowerCase() ?? '';
    final cls = (element.attributes['class'] ?? '').toLowerCase();
    if (element.attributes['display']?.toLowerCase() == 'block' ||
        element.attributes['display']?.toLowerCase() == 'true') {
      return true;
    }
    if (cls.contains('display') || cls.contains('block')) return true;
    if (tag == 'div' || tag == 'p' || tag == 'figure') return true;
    return false;
  }

  dom.Element _buildMathMarker(String tex, {required bool display}) {
    final marker = dom.Element.tag(display ? 'div' : 'span');
    marker.attributes[display
            ? 'data-moyue-math-block'
            : 'data-moyue-math-inline'] =
        '1';
    marker.text = tex;
    return marker;
  }

  String _cleanLatexSource(String raw) {
    var tex = raw.trim();
    if (tex.isEmpty) return '';
    if (tex.startsWith(r'$$') && tex.endsWith(r'$$') && tex.length > 4) {
      tex = tex.substring(2, tex.length - 2).trim();
    } else if (tex.startsWith(r'\[') && tex.endsWith(r'\]') && tex.length > 4) {
      tex = tex.substring(2, tex.length - 2).trim();
    } else if (tex.startsWith(r'\(') && tex.endsWith(r'\)') && tex.length > 4) {
      tex = tex.substring(2, tex.length - 2).trim();
    } else if (tex.startsWith(r'$') &&
        tex.endsWith(r'$') &&
        !tex.startsWith(r'$$') &&
        tex.length > 2) {
      tex = tex.substring(1, tex.length - 1).trim();
    }
    final styleMatch = _displayStyleWrapperPattern.firstMatch(tex);
    if (styleMatch != null) {
      tex = styleMatch.group(1)!.trim();
    }
    return tex;
  }

  String _wrapInlineLatex(String raw) {
    final tex = _cleanLatexSource(raw);
    if (tex.isEmpty) return '';
    if (tex.contains(r'$')) return r'\(' + tex + r'\)';
    return r'$' + tex + r'$';
  }

  void _pruneNoise(dom.Element root, {bool keepHeaderTags = false}) {
    final toRemove = <dom.Element>[];
    void walk(dom.Element element) {
      for (final child in element.children) {
        if (child.attributes.containsKey('data-moyue-math-block') ||
            child.attributes.containsKey('data-moyue-math-inline')) {
          continue;
        }
        final tag = child.localName?.toLowerCase() ?? '';
        if (_stripTags.contains(tag)) {
          toRemove.add(child);
          continue;
        }
        if (!keepHeaderTags && tag == 'header' && !_insideArticle(child)) {
          toRemove.add(child);
          continue;
        }
        if (_isHiddenElement(child)) {
          toRemove.add(child);
          continue;
        }
        if (tag != 'body' && tag != 'article' && tag != 'main') {
          final marker = _classAndId(child);
          final role = (child.attributes['role'] ?? '').toLowerCase();
          final isRoleNoise =
              role == 'navigation' ||
              role == 'banner' ||
              role == 'complementary' ||
              role == 'contentinfo' ||
              role == 'search';
          if (isRoleNoise ||
              (_negativePattern.hasMatch(marker) &&
                  !_positivePattern.hasMatch(marker))) {
            // Protect very long containers that happen to have a noisy wrapper name.
            final textLen = _normalizedText(child).length;
            if (isRoleNoise || textLen < 600 || _linkDensity(child) > 0.35) {
              toRemove.add(child);
              continue;
            }
          }
        }
        walk(child);
      }
    }

    walk(root);
    for (final element in toRemove) {
      element.remove();
    }
  }

  bool _insideArticle(dom.Element element) {
    var parent = element.parent;
    while (parent != null) {
      if (parent.localName?.toLowerCase() == 'article') return true;
      parent = parent.parent;
    }
    return false;
  }

  bool _isHiddenElement(dom.Element element) {
    if (element.attributes.containsKey('hidden')) return true;
    if (element.attributes['aria-hidden']?.toLowerCase() == 'true') return true;
    final style = (element.attributes['style'] ?? '')
        .toLowerCase()
        .replaceAll(' ', '');
    return style.contains('display:none') || style.contains('visibility:hidden');
  }

  dom.Element? _selectMainContainer(dom.Element body) {
    // 1. Check high-confidence semantic selectors first.
    dom.Element? bestSemantic;
    double bestSemanticScore = 0;
    for (final selector in _semanticSelectors) {
      for (final candidate in body.querySelectorAll(selector)) {
        final score = _scoreContainer(candidate, semanticBonus: 35);
        if (score > bestSemanticScore) {
          bestSemanticScore = score;
          bestSemantic = candidate;
        }
      }
    }
    if (bestSemantic != null && _normalizedText(bestSemantic).length >= 160) {
      return bestSemantic;
    }

    // 2. Fall back to Readability-style paragraph-weighted container scoring.
    final scores = <dom.Element, double>{};
    final textBlocks = body.querySelectorAll('p, pre, blockquote, section, div');
    for (final node in textBlocks) {
      final tag = node.localName?.toLowerCase() ?? '';
      if ((tag == 'div' || tag == 'section') &&
          node.querySelector('p, article, section') != null) {
        continue;
      }
      final text = _normalizedText(node);
      if (text.length < 24) continue;
      final punctCount = _punctuationPattern.allMatches(text).length;
      final points = 1.0 + punctCount + math.min(text.length / 80.0, 5.0);

      final parent = node.parent;
      if (parent != null) {
        scores[parent] = (scores[parent] ?? _initialClassScore(parent)) + points;
      }
      final grandParent = parent?.parent;
      if (grandParent != null) {
        scores[grandParent] =
            (scores[grandParent] ?? _initialClassScore(grandParent)) +
            points * 0.5;
      }
    }

    dom.Element? winner = bestSemantic;
    double bestScore = bestSemanticScore;
    for (final entry in scores.entries) {
      final element = entry.key;
      final linkDensity = _linkDensity(element);
      final adjusted = entry.value * (1.0 - linkDensity.clamp(0.0, 0.85));
      if (adjusted > bestScore) {
        bestScore = adjusted;
        winner = element;
      }
    }
    return winner;
  }

  double _scoreContainer(dom.Element element, {double semanticBonus = 0}) {
    final text = _normalizedText(element);
    if (text.length < 40) return 0;
    final linkDensity = _linkDensity(element);
    if (linkDensity > 0.6) return 0;
    final paragraphs = element.querySelectorAll('p').length;
    final punctCount = _punctuationPattern.allMatches(text).length;
    final raw =
        semanticBonus +
        _initialClassScore(element) +
        math.min(text.length / 40.0, 80.0) +
        paragraphs * 4.0 +
        math.min(punctCount * 1.5, 60.0);
    return raw * (1.0 - linkDensity.clamp(0.0, 0.85));
  }

  double _initialClassScore(dom.Element element) {
    final tag = element.localName?.toLowerCase() ?? '';
    var score = switch (tag) {
      'article' || 'main' => 25.0,
      'section' => 8.0,
      'div' => 5.0,
      'td' => 2.0,
      _ => 0.0,
    };
    final marker = _classAndId(element);
    if (_positivePattern.hasMatch(marker)) score += 20;
    if (_negativePattern.hasMatch(marker)) score -= 25;
    return score;
  }

  double _linkDensity(dom.Element element) {
    final total = _normalizedText(element).length;
    if (total == 0) return 0;
    var linkLength = 0;
    for (final anchor in element.querySelectorAll('a')) {
      linkLength += _normalizedText(anchor).length;
    }
    return (linkLength / total).clamp(0.0, 1.0);
  }

  List<RssContentBlock> _extractBlocks(
    dom.Element? root,
    RssBlockReader? reader, {
    required Uri? baseUrl,
    required String articleTitle,
  }) {
    final blocks = <RssContentBlock>[];
    final normalizedTitle = _normalizeForCompare(articleTitle);
    var skippedInitialTitle = false;

    void emitMathBlock(String rawTex) {
      final tex = _cleanLatexSource(rawTex);
      if (tex.isEmpty) return;
      blocks.add(RssContentBlock(type: RssBlockType.mathBlock, text: tex));
    }

    void emitTextParagraphs(String text, {RssBlockType type = RssBlockType.paragraph}) {
      if (type == RssBlockType.paragraph &&
          (text.contains(r'$$') || text.contains(r'\['))) {
        final matches = _displayMathPattern.allMatches(text).toList(growable: false);
        if (matches.isNotEmpty) {
          var cursor = 0;
          for (final match in matches) {
            if (match.start > cursor) {
              emitTextParagraphs(text.substring(cursor, match.start), type: type);
            }
            final tex = match.group(1) ?? match.group(2) ?? '';
            emitMathBlock(tex);
            cursor = match.end;
          }
          if (cursor < text.length) {
            emitTextParagraphs(text.substring(cursor), type: type);
          }
          return;
        }
      }
      for (final chunk in text.split(RegExp(r'\n{2,}'))) {
        final clean = _cleanParagraph(chunk);
        if (clean.isEmpty) continue;
        if (!skippedInitialTitle &&
            blocks.isEmpty &&
            _normalizeForCompare(clean) == normalizedTitle) {
          skippedInitialTitle = true;
          continue;
        }
        blocks.add(RssContentBlock(type: type, text: clean));
      }
    }

    void addImage(Map<Object, String> attributes, String? captionOverride) {
      final resolved = _resolveImageUrl(attributes, baseUrl);
      if (resolved == null) return;
      final caption =
          _cleanText(captionOverride) ??
          _cleanText(attributes['alt']) ??
          _cleanText(attributes['title']) ??
          '';
      blocks.add(
        RssContentBlock(
          type: RssBlockType.image,
          text: caption,
          imageUrl: resolved,
        ),
      );
    }

    void emitHeading(String raw, int level) {
      final text = _cleanParagraph(raw);
      if (text.isEmpty) return;
      if (!skippedInitialTitle &&
          blocks.isEmpty &&
          _normalizeForCompare(text) == normalizedTitle) {
        skippedInitialTitle = true;
        return;
      }
      blocks.add(
        RssContentBlock(
          type: RssBlockType.heading,
          text: text,
          level: level.clamp(1, 4),
        ),
      );
    }

    void emitQuote(String raw) {
      final text = raw
          .split('\n')
          .map(_cleanParagraph)
          .where((line) => line.isNotEmpty)
          .join('\n');
      if (text.isNotEmpty) {
        blocks.add(
          RssContentBlock(type: RssBlockType.blockquote, text: text),
        );
      }
    }

    void emitImage(dom.Element img, {String? captionOverride}) =>
        addImage(img.attributes, captionOverride);

    void walk(dom.Element element) {
      if (element.attributes.containsKey('data-moyue-math-block')) {
        emitMathBlock(element.text);
        return;
      }
      if (element.attributes.containsKey('data-moyue-math-inline')) {
        emitTextParagraphs(_wrapInlineLatex(element.text));
        return;
      }
      final tag = element.localName?.toLowerCase() ?? '';
      if (_stripTags.contains(tag) || _isHiddenElement(element)) return;

      switch (tag) {
        case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
          emitHeading(_textWithBreaks(element), int.parse(tag.substring(1)));
          return;

        case 'pre':
          final code = _extractCodeText(element);
          if (code.trim().isNotEmpty) {
            blocks.add(
              RssContentBlock(
                type: RssBlockType.codeBlock,
                text: code,
                language: _extractCodeLanguage(element),
              ),
            );
          }
          return;

        case 'blockquote':
          emitQuote(_textWithBreaks(element));
          return;

        case 'ul' || 'ol':
          final ordered = tag == 'ol';
          var index = 1;
          for (final item in element.children) {
            if (item.localName?.toLowerCase() != 'li') continue;
            final text = _cleanParagraph(_textWithBreaks(item));
            if (text.isNotEmpty) {
              blocks.add(
                RssContentBlock(
                  type: RssBlockType.listItem,
                  text: text,
                  ordered: ordered,
                  level: index,
                ),
              );
              index++;
            }
            for (final img in item.querySelectorAll('img')) {
              emitImage(img);
            }
          }
          return;

        case 'figure':
          if (element.classes.contains('highlight') ||
              element.querySelector('pre') != null) {
            final codeCell = element.querySelector('td.code pre') ??
                element.querySelector('pre');
            if (codeCell != null) {
              final code = _extractCodeText(codeCell);
              if (code.trim().isNotEmpty) {
                blocks.add(
                  RssContentBlock(
                    type: RssBlockType.codeBlock,
                    text: code,
                    language:
                        _extractCodeLanguage(codeCell) ??
                        _extractCodeLanguage(element),
                  ),
                );
                return;
              }
            }
          }
          final caption = element.querySelector('figcaption')?.text;
          final imgs = element.querySelectorAll('img');
          if (imgs.isNotEmpty) {
            for (final img in imgs) {
              emitImage(img, captionOverride: caption);
            }
            return;
          }
          break;

        case 'img':
          emitImage(element);
          return;

        case 'hr':
          if (blocks.isNotEmpty && blocks.last.type != RssBlockType.divider) {
            blocks.add(const RssContentBlock(type: RssBlockType.divider));
          }
          return;

        case 'p':
          _walkParagraphWithInlineMedia(
            element,
            emitTextParagraphs,
            emitImage,
            emitMathBlock,
          );
          return;
      }

      // Container elements (div, section, article, main, table, etc.):
      // Walk child nodes in document order so bare text between elements isn't lost.
      final hasBlockChild = element.children.any(_isBlockElement);
      if (!hasBlockChild) {
        _walkParagraphWithInlineMedia(
          element,
          emitTextParagraphs,
          emitImage,
          emitMathBlock,
        );
        return;
      }

      final inlineBuffer = StringBuffer();
      void flushInline() {
        final raw = inlineBuffer.toString();
        inlineBuffer.clear();
        if (raw.trim().isNotEmpty) {
          emitTextParagraphs(raw);
        }
      }

      for (final node in element.nodes) {
        if (node is dom.Text) {
          inlineBuffer.write(node.text);
        } else if (node is dom.Element) {
          final childTag = node.localName?.toLowerCase() ?? '';
          if (node.attributes.containsKey('data-moyue-math-block')) {
            flushInline();
            emitMathBlock(node.text);
          } else if (node.attributes.containsKey('data-moyue-math-inline')) {
            inlineBuffer.write(_wrapInlineLatex(node.text));
          } else if (childTag == 'br') {
            inlineBuffer.write('\n\n');
          } else if (childTag == 'img') {
            flushInline();
            emitImage(node);
          } else if (_isBlockElement(node) ||
              node.querySelector('img, [data-moyue-math-block]') != null) {
            flushInline();
            walk(node);
          } else {
            inlineBuffer.write(_textWithBreaks(node));
          }
        }
      }
      flushInline();
    }

    if (reader == null) {
      walk(root!);
      return _deduplicateBlocks(blocks);
    }

    // F 和 K 只附加行内内容，块结束时再统一处理标题、空白和公式。
    final inline = StringBuffer();
    while (reader.hasNext) {
      final tag = reader.tag();
      if (tag == 'F' || tag == 'K') {
        inline.write(reader.field());
        final raw = reader.field();
        inline.write(tag == 'F' ? _wrapInlineLatex(raw) : _wrapInlineCode(raw));
        continue;
      }
      if (tag == 'D') {
        blocks.add(const RssContentBlock(type: RssBlockType.divider));
        continue;
      }
      var text = reader.field();
      if (inline.isNotEmpty) {
        text = '$inline$text';
        inline.clear();
      }
      switch (tag) {
        case 'P':
          emitTextParagraphs(text);
        case 'Q':
          emitQuote(text);
        case 'M':
          emitMathBlock(text);
        case 'I':
          addImage(reader.image(), text);
        case 'C':
          final language = _codeLanguage(reader.codeLanguages());
          final code = text.trimRight();
          if (code.isNotEmpty) {
            blocks.add(RssContentBlock(
              type: RssBlockType.codeBlock,
              text: code,
              language: language,
            ));
          }
        case 'O' || 'U':
          blocks.add(RssContentBlock(
            type: RssBlockType.listItem,
            text: _cleanParagraph(text),
            ordered: tag == 'O',
            level: reader.number(),
          ));
        default:
          emitHeading(text, int.parse(tag));
      }
    }
    return _deduplicateBlocks(blocks);
  }

  void _walkParagraphWithInlineMedia(
    dom.Element element,
    void Function(String text, {RssBlockType type}) emitText,
    void Function(dom.Element img, {String? captionOverride}) emitImage,
    void Function(String rawTex) emitMathBlock,
  ) {
    if (element.querySelector('img, [data-moyue-math-block]') == null) {
      emitText(_textWithBreaks(element));
      return;
    }
    final buffer = StringBuffer();
    void flush() {
      final raw = buffer.toString();
      buffer.clear();
      if (raw.trim().isNotEmpty) emitText(raw);
    }

    void collect(dom.Node node) {
      if (node is dom.Text) {
        buffer.write(node.text);
      } else if (node is dom.Element) {
        if (node.attributes.containsKey('data-moyue-math-block')) {
          flush();
          emitMathBlock(node.text);
          return;
        }
        if (node.attributes.containsKey('data-moyue-math-inline')) {
          buffer.write(_wrapInlineLatex(node.text));
          return;
        }
        final tag = node.localName?.toLowerCase() ?? '';
        if (_stripTags.contains(tag) || _isHiddenElement(node)) return;
        if (tag == 'br') {
          buffer.write('\n\n');
        } else if (tag == 'img') {
          flush();
          emitImage(node);
        } else if (tag == 'code' &&
            node.querySelector('[data-moyue-math-inline], [data-moyue-math-block]') ==
                null) {
          buffer.write(_wrapInlineCode(node.text));
        } else {
          for (final child in node.nodes) {
            collect(child);
          }
        }
      }
    }

    for (final child in element.nodes) {
      collect(child);
    }
    flush();
  }

  List<RssContentBlock> _deduplicateBlocks(List<RssContentBlock> input) {
    final result = <RssContentBlock>[];
    for (final block in input) {
      if (result.isNotEmpty) {
        final prev = result.last;
        if (prev.type == block.type &&
            prev.text == block.text &&
            prev.imageUrl == block.imageUrl) {
          continue;
        }
      }
      result.add(block);
    }
    while (result.isNotEmpty && result.first.type == RssBlockType.divider) {
      result.removeAt(0);
    }
    while (result.isNotEmpty && result.last.type == RssBlockType.divider) {
      result.removeLast();
    }
    return result;
  }

  bool _isBlockElement(dom.Element element) {
    const blockTags = {
      'article',
      'aside',
      'blockquote',
      'dd',
      'details',
      'div',
      'dl',
      'dt',
      'figcaption',
      'figure',
      'footer',
      'h1',
      'h2',
      'h3',
      'h4',
      'h5',
      'h6',
      'header',
      'hr',
      'li',
      'main',
      'nav',
      'ol',
      'p',
      'pre',
      'section',
      'table',
      'tbody',
      'td',
      'th',
      'thead',
      'tr',
      'ul',
    };
    return blockTags.contains(element.localName?.toLowerCase());
  }

  String _textWithBreaks(dom.Element element) {
    final buffer = StringBuffer();
    void collect(dom.Node node) {
      if (node is dom.Text) {
        buffer.write(node.text);
      } else if (node is dom.Element) {
        if (node.attributes.containsKey('data-moyue-math-inline')) {
          buffer.write(_wrapInlineLatex(node.text));
          return;
        }
        if (node.attributes.containsKey('data-moyue-math-block')) {
          final tex = _cleanLatexSource(node.text);
          if (tex.isNotEmpty) {
            buffer.write('\n\n\$\$\n$tex\n\$\$\n\n');
          }
          return;
        }
        final tag = node.localName?.toLowerCase() ?? '';
        if (_stripTags.contains(tag) || _isHiddenElement(node)) return;
        if (tag == 'br') {
          buffer.write('\n');
        } else if (tag == 'code' &&
            node.querySelector('[data-moyue-math-inline], [data-moyue-math-block]') ==
                null) {
          buffer.write(_wrapInlineCode(node.text));
        } else {
          for (final child in node.nodes) {
            collect(child);
          }
        }
      }
    }

    for (final child in element.nodes) {
      collect(child);
    }
    return buffer.toString();
  }

  String _wrapInlineCode(String raw) {
    final cleaned = raw.replaceAll('\r\n', '\n').replaceAll('\n', ' ').trim();
    if (cleaned.isEmpty) return '';
    if (!cleaned.contains('`')) return '`$cleaned`';
    return '`` $cleaned ``';
  }

  static final _codeLanguagePattern = RegExp(
    r'(?:^|\s)(?:language|lang|highlight-source|brush:)-?\s*([a-zA-Z0-9_+#.-]+)',
    caseSensitive: false,
  );

  static const _ignoredCodeClasses = {
    'highlight',
    'hljs',
    'code',
    'codehilite',
    'sourcecode',
    'prettyprint',
    'linenums',
    'line-numbers',
    'notranslate',
    'copyable',
    'code-block',
    'wp-block-code',
  };

  String? _extractCodeLanguage(dom.Element element) {
    final candidates = <dom.Element>[
      ...element.querySelectorAll('code'),
      element,
      if (element.parent != null) element.parent!,
    ];
    return _codeLanguage(candidates.map((node) => node.attributes));
  }

  String? _codeLanguage(Iterable<Map<Object, String>> candidates) {
    for (final attributes in candidates) {
      for (final attr in const ['data-lang', 'data-language', 'data-code-lang']) {
        final value = _cleanCodeLanguage(attributes[attr]);
        if (value != null) return value;
      }
      final className = attributes['class'] ?? '';
      if (className.isEmpty) continue;
      final match = _codeLanguagePattern.firstMatch(className);
      if (match != null) {
        final value = _cleanCodeLanguage(match.group(1));
        if (value != null) return value;
      }
      final classes = className.split(RegExp(r'\s+'));
      if (classes.contains('highlight')) {
        for (final token in classes) {
          final lower = token.toLowerCase();
          if (_ignoredCodeClasses.contains(lower)) continue;
          final value = _cleanCodeLanguage(token);
          if (value != null) return value;
        }
      }
    }
    return null;
  }

  String? _cleanCodeLanguage(String? raw) {
    if (raw == null) return null;
    final cleaned = raw.trim().toLowerCase().replaceAll(RegExp(r'^:+|:+$'), '');
    if (cleaned.isEmpty ||
        cleaned.length > 24 ||
        _ignoredCodeClasses.contains(cleaned)) {
      return null;
    }
    if (!RegExp(r'^[a-z0-9_+#.-]+$').hasMatch(cleaned)) return null;
    return cleaned;
  }

  String _extractCodeText(dom.Element element) {
    final hasExplicitBreaks = element.querySelector('br') != null;
    final buffer = StringBuffer();
    void collect(dom.Node node) {
      if (node is dom.Text) {
        buffer.write(node.text);
        return;
      }
      if (node is! dom.Element) return;
      final tag = node.localName?.toLowerCase() ?? '';
      if (tag == 'br') {
        buffer.write('\n');
        return;
      }
      final cls = (node.attributes['class'] ?? '').toLowerCase();
      if (cls.contains('gutter') ||
          cls.contains('line-number') ||
          cls.contains('hljs-ln-numbers') ||
          cls.contains('copy-button') ||
          tag == 'button') {
        return;
      }
      final isLineBlock =
          tag == 'div' ||
          tag == 'p' ||
          tag == 'tr' ||
          (!hasExplicitBreaks && node.classes.contains('line'));
      if (isLineBlock &&
          buffer.isNotEmpty &&
          !buffer.toString().endsWith('\n')) {
        buffer.write('\n');
      }
      for (final child in node.nodes) {
        collect(child);
      }
      if (isLineBlock && !buffer.toString().endsWith('\n')) {
        buffer.write('\n');
      }
    }

    collect(element);
    return buffer.toString().replaceAll('\r\n', '\n').trimRight();
  }

  String? _resolveImageUrl(Map<Object, String> attributes, Uri? baseUrl) {
    final width = int.tryParse(attributes['width'] ?? '');
    final height = int.tryParse(attributes['height'] ?? '');
    if ((width != null && width > 0 && width <= 32) ||
        (height != null && height > 0 && height <= 32)) {
      return null;
    }

    final candidates = <String?>[
      attributes['data-src'],
      attributes['data-original'],
      attributes['data-actualsrc'],
      attributes['data-lazy-src'],
      attributes['data-url'],
      _pickSrcsetUrl(attributes['data-srcset']),
      _pickSrcsetUrl(attributes['srcset']),
      attributes['src'],
    ];

    String? chosen;
    for (final candidate in candidates) {
      final clean = _cleanText(candidate);
      if (clean == null) continue;
      if (clean.startsWith('data:')) continue;
      chosen = clean;
      break;
    }
    if (chosen == null) return null;

    Uri? uri = Uri.tryParse(chosen);
    if (uri == null) return null;
    if (!uri.hasScheme) {
      if (chosen.startsWith('//')) {
        uri = Uri.tryParse('${baseUrl?.scheme ?? 'https'}:$chosen');
      } else if (baseUrl != null) {
        uri = baseUrl.resolveUri(uri);
      }
    }
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }

    final urlString = uri.toString();
    final marker = '${attributes['class'] ?? ''} ${attributes['alt'] ?? ''} $urlString';
    if (_noiseImagePattern.hasMatch(marker) &&
        width != null &&
        width < 120) {
      return null;
    }
    if (urlString.toLowerCase().endsWith('.svg') ||
        _noiseImagePattern.hasMatch(urlString)) {
      return null;
    }
    return urlString;
  }

  String? _pickSrcsetUrl(String? srcset) {
    final clean = _cleanText(srcset);
    if (clean == null) return null;
    String? bestUrl;
    var bestWeight = -1.0;
    for (final part in clean.split(',')) {
      final tokens = part.trim().split(RegExp(r'\s+'));
      if (tokens.isEmpty || tokens.first.isEmpty) continue;
      var weight = 1.0;
      if (tokens.length > 1) {
        final descriptor = tokens[1].toLowerCase();
        if (descriptor.endsWith('w')) {
          weight = double.tryParse(descriptor.substring(0, descriptor.length - 1)) ?? 1;
        } else if (descriptor.endsWith('x')) {
          weight = (double.tryParse(descriptor.substring(0, descriptor.length - 1)) ?? 1) * 500;
        }
      }
      if (weight >= bestWeight) {
        bestWeight = weight;
        bestUrl = tokens.first;
      }
    }
    return bestUrl;
  }

  String? _extractMetaTitle(dom.Document document) {
    final selectors = [
      'meta[property="og:title"]',
      'meta[name="twitter:title"]',
      'meta[name="title"]',
    ];
    for (final selector in selectors) {
      final value = _cleanText(document.querySelector(selector)?.attributes['content']);
      if (value != null) return value;
    }
    final h1 = _cleanText(document.querySelector('article h1, main h1, h1')?.text);
    if (h1 != null && h1.length >= 4) return h1;
    return _cleanText(document.querySelector('title')?.text);
  }

  String? _extractMetaAuthor(dom.Document document) {
    final selectors = [
      'meta[name="author"]',
      'meta[property="article:author"]',
      'meta[name="twitter:creator"]',
      '[rel="author"]',
      '[itemprop="author"]',
    ];
    for (final selector in selectors) {
      final element = document.querySelector(selector);
      final value = _cleanText(
        element?.attributes['content'] ?? element?.text,
      );
      if (value != null && value.length <= 60) return value;
    }
    return null;
  }

  String _pickTitle({
    required String? preferred,
    required String articleTitle,
    required String? metaTitle,
    required String sourceTitle,
  }) {
    final cleanPreferred = _cleanText(preferred);
    if (cleanPreferred != null && cleanPreferred.length >= 2) {
      return cleanPreferred;
    }
    final cleanArticle = _cleanText(articleTitle);
    if (cleanArticle != null && cleanArticle.isNotEmpty) {
      return cleanArticle;
    }
    return _cleanText(metaTitle) ?? _cleanText(sourceTitle) ?? '';
  }

  String _classAndId(dom.Element element) =>
      '${element.attributes['class'] ?? ''} ${element.attributes['id'] ?? ''}';

  String _normalizedText(dom.Element element) =>
      element.text.replaceAll(RegExp(r'\s+'), ' ').trim();

  String _cleanParagraph(String value) =>
      value.replaceAll('\u00A0', ' ').replaceAll(RegExp(r'[ \t\r\f\v]+'), ' ').trim();

  String _normalizeForCompare(String value) =>
      value.replaceAll(RegExp(r'\s+'), '').toLowerCase();

  String? _cleanText(String? value) {
    if (value == null) return null;
    final clean = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    return clean.isEmpty ? null : clean;
  }

  void dispose() {
    if (_ownsClient) _client?.close();
  }
}
