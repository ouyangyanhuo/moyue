import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/native/html.dart';
import 'package:moyue_application/native/html_sections.dart';
import 'package:moyue_application/services/book/epub_book_parser.dart';
import 'package:moyue_application/services/native_html_preprocessor.dart';

void main() {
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
    final cached = PreparedNativeHtml.fromCache(
      jsonDecode(jsonEncode(result.toCache())),
    );
    expect(cached.sections.last.html, result.sections.last.html);
    expect(cached.html, result.html);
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
    expect(result.html, contains('color:red'));
    expect(result.anchorSections['moyue-heading-0'], 0);
    expect(result.sections.length, lessThan(300));
    expect(result.anchorSections['tail'], result.sections.length - 1);
  });
}
