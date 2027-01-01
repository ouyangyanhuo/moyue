import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/native/html.dart';
import 'package:moyue_application/native/html_sections.dart';
import 'package:moyue_application/services/book/epub_book_parser.dart';
import 'package:moyue_application/services/native_html_preprocessor.dart';

void main() {
  test('段落及行内 class 直接分块，属性容器保留继承样式和锚点', () async {
    final paragraphs = '<p class="text"><span class="em">正文</span></p>' * 36;
    if (nativeHtmlAvailable) {
      expect(prepareReaderHtml(paragraphs).sections, hasLength(3));
    }
    final result = await NativeHtmlPreprocessor.prepareDocument(
      data:
          '<style>.reader {color:red} .content {text-align:left}</style>'
          '<body class="reader" lang="zh"><div class="content">'
          '<h1 id="start">标题</h1>$paragraphs</div></body>',
      viewportWidth: 400,
    );
    if (nativeHtmlAvailable) {
      expect(result.sections, hasLength(4));
      expect(result.bytes.first, 'H'.codeUnitAt(0));
      expect(result.anchorSections['start'], 0);
      expect(result.anchorSections['moyue-heading-0'], 0);
    }
    final last = PreparedNativeHtml.fromBytes(result.bytes).sections.last.html;
    expect(last, contains('lang="zh"'));
    expect(last, contains('color:red'));
    expect(last, contains('text-align:left'));
    expect(last, contains('class="em"'));
    expect(last, contains('</div></body></html>'));
  });

  test('常规样式按来源顺序、权重、行内声明和视口宽度合并', () async {
    final links = <String>[];
    final result = await NativeHtmlPreprocessor.prepareDocument(
      data:
          '<link rel="icon" href="favicon.ico">'
          '<style>:root{--ink:purple} .text{color:blue} *{font-style:normal}</style>'
          '<link rel="stylesheet" href="main.css">'
          '<style>.text{color:green} #a{color:red} p.text.dark{color:var(--ink)!important}'
          '@media (max-width:450px){p{font-size:clamp(12px,4vw,20px)}}</style>'
          '<p id="a" class="dark text">甲</p>'
          '<p class="text" style="color:orange">乙</p>'
          '${'<p class="text">丙</p>' * 36}',
      viewportWidth: 400,
      resourceLoader: (path) async {
        links.add(path);
        return utf8.encode('.text{color:grey;font-weight:bold}');
      },
    );
    expect(links, ['main.css']);
    if (nativeHtmlAvailable) expect(result.sections.first.fragment, isFalse);
    final doc = parseReaderHtml(result.sections.first.html);
    final styles = doc
        .querySelectorAll('p')
        .map((p) => p.attributes['style']!)
        .toList();
    expect(styles[0], contains('color:purple'));
    expect(styles[1], contains('color:orange'));
    expect(styles[2], contains('color:green'));
    expect(styles[2], contains('font-weight:bold'));
    expect(styles[2], contains('font-size:16.0px'));
    expect(styles[2], contains('font-style:normal'));
  });

  test('特殊组件及跨节点选择器保留完整 DOM 处理', () async {
    final result = await NativeHtmlPreprocessor.prepareDocument(
      data:
          '<style>p + p {color:blue}</style><p class="stage">标题</p>'
          '${'<p>段落</p>' * 36}',
      viewportWidth: 390,
    );
    expect(result.sections.first.html, contains('moyue-generated-stage'));
    expect(result.sections.first.html, contains('color:blue'));
    expect(
      prepareReaderHtml('<p class="stage">标题</p>${'<p>段落</p>' * 36}').sections,
      isNull,
    );
  });

  test('长 HTML 可先读最后一块，再读取标题、原锚点及段内图片', () async {
    final html =
        '<body><h1 id="title">中文标题</h1>'
        '${'<p>中&amp;📖<strong>文</strong></p>' * 36}'
        '<p id="tail">最后<img src="a.png"></p></body>';
    if (nativeHtmlAvailable) {
      final chunks = prepareReaderHtml(html).sections!;
      expect(chunks.length, 5);
      expect(chunks.parts[1].textLength, 12 * '中&📖文'.length);
      expect(chunks.last, contains('最后'));
      expect(chunks.first, isNot(contains('最后')));
    }
    final result = await NativeHtmlPreprocessor.prepareDocument(
      data: html,
      viewportWidth: 360,
    );
    expect(result.anchorSections, {
      'title': 0,
      'moyue-heading-0': 0,
      'tail': 4,
    });
    expect(result.sections.last.images, 1);
    expect(result.sections.first.html, contains('id="title"'));
    expect(result.sections[1].html, contains('中&amp;📖'));
    final cached = PreparedNativeHtml.fromBytes(result.bytes);
    expect(cached.sections.last.html, result.sections.last.html);
    expect(cached.anchorSections, result.anchorSections);
    // ByteBuffer 的包装对象可以不同，块与原始缓存必须共享同一段数据。
    final part = cached.sections[1].bytes;
    final offset = part.offsetInBytes - cached.bytes.offsetInBytes;
    cached.bytes[offset] = 0;
    expect(part.first, 0);
  });

  test('长 XHTML 保留 UTF-16 计数、跨块书签和底部锚点', () {
    final chapter = sanitizeEpubChapter(
      chapterIndex: 0,
      title: '测试',
      chapterHref: 'OEBPS/book.xhtml',
      rawXhtml:
          '<html xmlns="http://www.w3.org/1999/xhtml"><body>'
          '<div><section><h1 id="title">卷</h1>'
          '${'<p>中　&amp;📖 <b>文</b></p>\n' * 24}'
          '<p id="end">尾</p></section></div></body></html>',
    );
    if (nativeHtmlAvailable) expect(chapter.epubSections, isA<HtmlSections>());
    expect(chapter.charCount, 2 + 24 * '中&📖文'.length);
    expect(chapter.epubAnchorSections['moyue-reading-block-11'], 1);
    expect(chapter.epubAnchorSections['end'], 2);
    expect(chapter.epubPositionIds, hasLength(26));
    expect(chapter.epubSections.last, contains('尾'));
    expect(chapter.epubSections.first, isNot(contains('尾')));
    expect(chapter.html!.split('<p '), hasLength(26));
    final restored = BookChapterContent.fromCache(
      jsonDecode(jsonEncode(chapter.toCache())),
    );
    expect(restored.epubSections.last, chapter.epubSections.last);
    expect(restored.epubPositionIds, chapter.epubPositionIds);
    expect(restored.epubAnchorSections, chapter.epubAnchorSections);
  });

  test('EPUB 空行保留排版，行内锚点不占用书签，图文段最后编号', () {
    final chapter = prepareEpubChapter(
      chapterIndex: 0,
      title: '图文',
      chapterHref: 'OPS/Text/ch.xhtml',
      bytes: utf8.encode(
        '\uFEFF<body><p id="blank"><br></p><p>　</p><p>&nbsp;</p>'
        '<p style="Color:red; TEXT-ALIGN: center; font-style: italic" '
        'bgcolor="white"><span id="moyue-reading-block-0">甲</span></p>'
        '<div class="illus"><img src="../Images/a%20b.png#view"></div>'
        '<p>乙<img src="data:image/png;base64,AA==">丙</p>'
        '<p id="repeat">丁</p><p id="repeat">戊</p>'
        '<style>p{color:blue}</style><script>bad()</script>'
        '<p>末</p>${'<p>尾</p>' * 12}</body>',
      ),
    );
    if (nativeHtmlAvailable) expect(chapter.epubSections, isA<HtmlSections>());
    final first = chapter.epubSections.first;
    expect(first, contains('<p id="blank"><br></p><p>　</p>'));
    expect(first, contains('style="text-align: center; font-style: italic"'));
    expect(first, isNot(contains('bgcolor')));
    expect(first, isNot(contains('bad()')));
    expect(first, isNot(contains('color:blue')));
    expect(first, contains('src="OPS/Images/a b.png"'));
    expect(first, contains('src="data:image/png;base64,AA=="'));
    expect(chapter.epubAnchorSections['blank'], 0);
    expect(chapter.epubAnchorSections['moyue-reading-block-0'], 0);
    expect(chapter.epubPositionIds.take(5), [
      'moyue-reading-block-1',
      'moyue-reading-block-2',
      'moyue-reading-block-3',
      'repeat',
      'moyue-reading-block-4',
    ]);
    expect(first, contains('<p id="${chapter.epubPositionIds.last}">乙'));
    // 不换行空格计入旧版字数，但单独成段时不分配书签。
    expect(chapter.charCount, 19);
  });

  test('EPUB 识别上标与嵌套脚注，普通锚点和未命中的引用保留原地址', () {
    final chapter = sanitizeEpubChapter(
      chapterIndex: 0,
      title: '注释',
      chapterHref: 'Text/book.xhtml',
      rawXhtml:
          '<body><p>文字<a href="#注1"><sup>①</sup></a>'
          '<a role="doc-noteref" href="#missing">?</a>'
          '<a href="#next">跳转</a></p>'
          '<aside epub:type="footnote" id="body"><ol>'
          '<li id="注1"><p>  甲\n 乙  </p></li></ol></aside>'
          '<p id="next">下一段</p>${'<p>正文</p>' * 17}</body>',
    );
    if (nativeHtmlAvailable) expect(chapter.epubSections, isA<HtmlSections>());
    final first = chapter.epubSections.first;
    expect(first, contains('moyue-footnote://%E6%B3%A81'));
    expect(first, contains('href="#missing"'));
    expect(first, contains('href="#next"'));
    expect(first, isNot(contains('aside')));
    expect(chapter.footnotes['注1']!.label, '①');
    expect(chapter.footnotes['注1']!.text, '甲 乙');
    expect(chapter.epubAnchorSections, isNot(contains('注1')));
    expect(chapter.epubPositionIds, isNot(contains('body')));
    final cached = BookChapterContent.fromCache(
      jsonDecode(jsonEncode(chapter.toCache())),
    );
    expect(cached.footnotes['注1']!.text, '甲 乙');
    expect(cached.epubPositionIds, chapter.epubPositionIds);
  });

  test('EPUB 短章保留整章渲染，SVG 封面转换为书内图片', () {
    const xhtml =
        '<body><div><svg><image xlink:href="../Images/cover.jpg"/>'
        '</svg></div></body>';
    if (nativeHtmlAvailable) {
      final result = prepareEpubHtml(utf8.encode(xhtml), 'OPS/Text');
      expect(result.sections, hasLength(1));
    }
    final chapter = sanitizeEpubChapter(
      chapterIndex: 0,
      title: '封面',
      chapterHref: 'OPS/Text/cover.xhtml',
      rawXhtml: xhtml,
    );
    expect(chapter.epubSections, isEmpty);
    expect(chapter.epubAnchorSections, isEmpty);
    expect(chapter.html, contains('<div><img src="OPS/Images/cover.jpg"'));
    expect(chapter.epubPositionIds, {'moyue-reading-block-0'});
    expect(chapter.charCount, 0);
  });

  test('EPUB 短章表格整章保留，图片路径只解析一次', () {
    const xhtml =
        '<body><p><img src="a.png"></p>'
        '<table><tr><td id="cell">值</td></tr></table></body>';
    if (nativeHtmlAvailable) {
      final result = prepareEpubHtml(utf8.encode(xhtml), 'Text');
      expect(result.sections, hasLength(1));
    }
    final chapter = sanitizeEpubChapter(
      chapterIndex: 0,
      title: '表格',
      chapterHref: 'Text/ch.xhtml',
      rawXhtml: xhtml,
    );
    expect(chapter.html, contains('src="Text/a.png"'));
    expect(chapter.epubPositionIds, contains('cell'));
  });

  test('EPUB 表格、列表、图注和引用不在容器内截断，只给叶子块分配书签', () {
    final chapter = sanitizeEpubChapter(
      chapterIndex: 0,
      title: '嵌套排版',
      chapterHref: 'OPS/Text/book.xhtml',
      rawXhtml:
          '<body><main><article><section>${'<p>前文</p>' * 11}'
          '<table id="table"><tr><th id="head">标题</th>'
          '<td id="cell"><p id="long">${'中文📖' * 1200}</p></td></tr></table>'
          '<ul id="list"><li id="parent">外层<ol><li id="child">内层</li></ol></li></ul>'
          '<blockquote id="quote"><p id="quoted">引文</p></blockquote>'
          '<figure><img id="img" src="../pic.png"><figcaption id="cap">图注</figcaption></figure>'
          '<dl><dt id="term">术语</dt><dd id="def">释义</dd></dl>'
          '<pre id="code">  a &lt; b</pre><p>尾</p></section></article></main></body>',
    );
    final parts = chapter.epubSections;
    if (nativeHtmlAvailable) expect(parts, isA<HtmlSections>());
    expect(parts, hasLength(2));
    expect(parts.first, endsWith('</table>'));
    expect(parts.last, startsWith('<ul id="list">'));
    expect(parts.last, contains('src="OPS/pic.png"'));
    expect(parts.last, contains('  a &lt; b'));
    expect(chapter.epubAnchorSections['cell'], 0);
    expect(chapter.epubAnchorSections['parent'], 1);
    expect(chapter.epubPositionIds.skip(11), [
      'head',
      'long',
      'child',
      'quoted',
      'img',
      'cap',
      'term',
      'def',
      'code',
      'moyue-reading-block-11',
    ]);
  });

  test('EPUB 段间不换行空格计入进度，但不创建单独的阅读块', () {
    final chapter = sanitizeEpubChapter(
      chapterIndex: 0,
      title: '空格',
      chapterHref: 'a.xhtml',
      rawXhtml: '<body>${'<p>甲</p>&nbsp;' * 24}</body>',
    );
    expect(chapter.charCount, 48);
    expect(chapter.epubSections, hasLength(2));
    expect(chapter.epubPositionIds, hasLength(24));
  });

  test('EPUB 保留混排文字与带样式容器，纯行内正文也可恢复定位', () {
    for (final body in [
      '开头${'<p>正文</p>' * 25}结尾',
      '<div class="page">开头${'<p>正文</p>' * 25}结尾</div>',
      '开头<span>正文</span>结尾',
    ]) {
      final chapter = sanitizeEpubChapter(
        chapterIndex: 0,
        title: '混排',
        chapterHref: 'a.xhtml',
        rawXhtml: '<body>$body</body>',
      );
      expect(chapter.epubSections, isEmpty);
      expect(chapter.html, contains('开头'));
      expect(chapter.html, contains('结尾'));
      expect(chapter.epubPositionIds.first, 'moyue-reading-block-0');
      if (body.contains('class')) {
        expect(chapter.html, contains('class="page"'));
      }
      if (body.contains('span')) {
        expect(chapter.html, startsWith('<div id="moyue-reading-block-0">'));
        expect(chapter.charCount, 6);
      }
    }
  });

  test('复杂 HTML 保留完整 DOM，不提前改写已经扫描到的标题', () {
    final html = '<h1 id="intro">标题</h1>${'<p>段落</p>' * 60}';
    for (final extra in [
      '<table><tr><td>单元格</td></tr></table>',
      '<p style="display:flex">正文</p>',
      '<aside epub:type="footnote">注释</aside>',
    ]) {
      final parsed = prepareReaderHtml('$html$extra');
      expect(parsed.sections, isNull);
      expect(parsed.document!.querySelector('h1')!.id, 'intro');
    }
  });

  test('HTML5 隐式闭合、实体、注释、属性、中文和 SVG 均可还原', () {
    if (const String.fromEnvironment('MOYUE_CORE_TEST_LIBRARY').isNotEmpty) {
      expect(nativeHtmlAvailable, isTrue);
    }
    final doc = parseReaderHtml(
      '<!doctype html><!--A--><body><p id="a">汉字&amp;📖<p>第二段<svg viewBox="0 0 1 1"><image href="a.png"/></svg></body>',
    );
    expect(doc.body!.querySelectorAll('p'), hasLength(2));
    expect(doc.querySelector('#a')!.text, '汉字&📖');
    expect(doc.outerHtml, contains('<!--A-->'));
    expect(doc.querySelector('svg')!.attributes['viewBox'], '0 0 1 1');
    expect(doc.querySelector('image')!.attributes['href'], 'a.png');
  });

  test('大文档外部样式和锚点经后台解析后保持一致', () async {
    final html =
        '<link rel="stylesheet" href="main.css"><body><h1>章节</h1>'
        '${'<p>段落</p>' * 3000}<p id="tail">结尾</p></body>';
    final result = await NativeHtmlPreprocessor.prepareDocument(
      data: html,
      viewportWidth: 400,
      resourceLoader: (path) async => utf8.encode('h1 { color: red; }'),
    );
    if (nativeHtmlAvailable) expect(result.sections.first.fragment, isTrue);
    expect(result.sections.first.html, contains('color:red'));
    expect(result.anchorSections['moyue-heading-0'], 0);
    expect(result.sections.length, lessThan(300));
    expect(result.anchorSections['tail'], result.sections.length - 1);
  });
}
