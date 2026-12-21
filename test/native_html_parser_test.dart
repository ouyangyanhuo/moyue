import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/native/html.dart';
import 'package:moyue_application/services/native_html_preprocessor.dart';

void main() {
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
