import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

String sampleHtml(int paragraphs) =>
    '<html><body><h1 id="start">标题</h1>'
    '${List.generate(paragraphs, (i) => '<p id="p$i">第 $i 段，中文 &amp; Emoji 📖 <b>正文</b>。</p>').join()}'
    '<p><img src="images/a.png"><a href="#fn1">1</a></p>'
    '<aside id="fn1" epub:type="footnote">脚注内容</aside></body></html>';

Uint8List sampleEpub({
  int paragraphs = 24,
  int images = 0,
  int chapters = 1,
  String? xhtml,
  bool storeChapter = false,
}) {
  final archive = Archive();
  void add(String path, String body) {
    final bytes = utf8.encode(body);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  add('mimetype', 'application/epub+zip');
  add(
    'META-INF/container.xml',
    '<container><rootfiles><rootfile full-path="book.opf"/></rootfiles></container>',
  );
  final manifest = StringBuffer();
  final spine = StringBuffer();
  final body = xhtml ?? sampleHtml(paragraphs);
  for (var i = 0; i < chapters; i++) {
    final path = i == 0 ? 'a.xhtml' : 'a$i.xhtml';
    manifest.write(
      '<item id="c$i" href="$path" media-type="application/xhtml+xml"/>',
    );
    spine.write('<itemref idref="c$i"/>');
    if (storeChapter) {
      final bytes = utf8.encode(body);
      archive.addFile(ArchiveFile.noCompress(path, bytes.length, bytes));
    } else {
      add(path, body);
    }
  }
  add('book.opf', '''<package xmlns:dc="http://purl.org/dc/elements/1.1/">
    <metadata><dc:title>阅读测试</dc:title></metadata>
    <manifest>$manifest</manifest>
    <spine>$spine</spine></package>''');
  archive.addFile(ArchiveFile.noCompress('images/a.png', 4, [1, 2, 3, 4]));
  for (var i = 0; i < images; i++) {
    archive.addFile(ArchiveFile.noCompress('images/$i.png', 1, [0]));
  }
  return ZipEncoder().encodeBytes(archive);
}
