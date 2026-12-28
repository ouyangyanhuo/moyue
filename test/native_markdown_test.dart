import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/features/reader/document/markdown_chunker.dart';
import 'package:moyue_application/native/markdown.dart';
import 'package:moyue_application/services/document_package_service.dart';

void main() {
  test('阅读器和编辑器使用同一套 UTF-16 边界，引用仅在渲染时补入', () {
    final source = [
      for (var i = 0; i < 90; ++i)
        '## 第 $i 节 📝\r\n\r\n[文字][ref] ${"普通段落。" * 44}',
      '[ref]: https://example.org',
    ].join('\r\n\r\n');
    for (final target in [480, 3200]) {
      final actual = splitMarkdownIntoChunks(source, targetChunkChars: target);
      final expected = splitMarkdownInDart(source, targetChunkChars: target);
      expect(
        actual.chunks.map((c) => (c.startChar, c.endChar, c.firstHeadingIndex)),
        expected.chunks.map(
          (c) => (c.startChar, c.endChar, c.firstHeadingIndex),
        ),
      );
      expect(actual.chunks.first.text, isNot(contains('[ref]:')));
      expect(
        actual.chunks.first.renderText,
        endsWith('[ref]: https://example.org'),
      );
      if (target == 3200) {
        expect(
          markdownEditorStarts(source),
          actual.chunks.skip(1).map((c) => c.startChar),
        );
      }
    }
  });

  test('空文、短文和未闭合围栏保持原文', () {
    for (final text in ['', '\r\n短文📝\r\n', '~~~\n${"a\n\n" * 1000}']) {
      expect(splitMarkdownIntoChunks(text).chunks.single.renderText, text);
    }
  });

  if (!nativeMarkdownAvailable) {
    test('只有未指定动态库时允许使用 Dart 分块', () {
      expect(const String.fromEnvironment('MOYUE_CORE_TEST_LIBRARY'), isEmpty);
    });
    return;
  }

  test('重名、带格式、引用、Setext 标题定位正确，代码和公式不计入索引', () {
    final text = [
      '# **重名** #',
      '````dart\n```\n# 假标题\n- [x] 假任务\n![x](ignore.jpg)\n````',
      r'$$'
          '\n## 公式\n- [ ] 假任务\n'
          r'$$',
      '    # 缩进代码',
      '    - [x] 假任务',
      '> ### 引用',
      '🧭 标题\r\n===',
      '📖' * 1000,
      '## **重名**',
      '> 1. [X] 真任务',
      '- [ ] 第二项',
    ].join('\r\n\r\n');
    final doc = splitMarkdownIntoChunks(text);
    final index = doc.nativeIndex!;
    final headings = index.headings.toList();
    expect(headings.map((h) => text.substring(h.start, h.end).trim()), [
      '**重名**',
      '引用',
      '🧭 标题',
      '**重名**',
    ]);
    expect(headings.map((h) => h.level), [1, 3, 1, 2]);
    expect(headings.last.start, text.lastIndexOf('**重名**'));
    final last = doc.chunks[doc.chunkIndexForCharOffset(headings.last.start)];
    expect(last.firstHeadingIndex, 3);
    expect(index.links(text), isEmpty);
    expect(index.tasks, [text.indexOf('X] 真任务'), text.indexOf(' ] 第二项')]);
    expect(doc.chunks.expand((c) => c.tasks!), index.tasks);
    final pos = index.tasks.last;
    final changed = doc.withTaskChange(text.replaceRange(pos, pos + 1, 'x'));
    expect(changed.nativeIndex, same(index));
    expect(changed.chunks.last.text, contains('[x] 第二项'));
    expect(doc.chunks.last.text, contains('[ ] 第二项'));
  });

  test('跨行图片、视频和内嵌样式资源均可随文档移动', () {
    const source = '''
![跨行](
  images/photo.jpg)
![定义][ref]
[ref]:
  images/ref.jpg
`url(images/code.png)`
<video
    poster="images/poster.jpg"
    src="video/a.mp4">
<source src=video/b.webm>
</video>
<img
   src="images/另一张.png">
<div style="background-image:url('images/bg.png')"></div>
''';
    final images = {
      'images/photo.jpg',
      'images/ref.jpg',
      'images/poster.jpg',
      'images/另一张.png',
    };
    expect(DocumentPackageService.extractImageReferences(source), images);
    expect(
      DocumentPackageService.extractImageReferences(
        source,
        includeAttachments: true,
      ),
      {...images, 'video/a.mp4', 'video/b.webm', 'images/bg.png'},
    );
  });

  test('引用图片、嵌套路径、媒体、封面按用途提取，排除代码和远程地址', () {
    const text = '''
![a][Cover] ![thumb][] ![small]
[![x](images/示例(1).png)](audio/music.mp3)
![y](<images/cover 2.jpg> "文字")
![网络](https://example.org/a.png) ![站外](//example.org/b.png)
[文档](notes.md) [音频][sound]
`![行内代码](images/ignore.png)`
~~~md
![围栏](images/ignore2.jpg)
~~~
<video src="v.mp4" poster='images/v.png'><source src='v2.webm'></video>
<IMG data-src="ignore.png" SRC="images/html.jpg">
[cover]: ./images/a%201.png?v=1
[thumb]: images/b.png
[small]: images/c.png
[sound]: sound.ogg
''';
    final images = {
      'images/a 1.png',
      'images/b.png',
      'images/c.png',
      'images/示例(1).png',
      'images/cover 2.jpg',
      'images/v.png',
      'images/html.jpg',
    };
    expect(DocumentPackageService.extractImageReferences(text), images);
    expect(
      DocumentPackageService.extractImageReferences(
        text,
        includeAttachments: true,
      ),
      {...images, 'audio/music.mp3', 'sound.ogg', 'v.mp4', 'v2.webm'},
    );
  });
}
