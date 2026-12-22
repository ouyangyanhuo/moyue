import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// 每个字符串对应一章，首行为标题，其余各行为正文段落。
Uint8List textEpub(List<String> chapters) {
  final archive = Archive();
  void add(String path, String text) {
    final bytes = utf8.encode(text);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  add('mimetype', 'application/epub+zip');
  add(
    'META-INF/container.xml',
    '<container><rootfiles><rootfile full-path="book.opf"/></rootfiles></container>',
  );
  final manifest = StringBuffer();
  final spine = StringBuffer();
  for (final (i, chapter) in chapters.indexed) {
    manifest.write(
      '<item id="c$i" href="$i.xhtml" media-type="application/xhtml+xml"/>',
    );
    spine.write('<itemref idref="c$i"/>');
    final lines = const LineSplitter().convert(chapter).map(htmlEscape.convert);
    final body = lines.skip(1).map((line) => '<p>$line</p>').join();
    add('$i.xhtml', '<html><body><h1>${lines.first}</h1>$body</body></html>');
  }
  add(
    'book.opf',
    '<package><metadata/><manifest>$manifest</manifest>'
        '<spine>$spine</spine></package>',
  );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}
