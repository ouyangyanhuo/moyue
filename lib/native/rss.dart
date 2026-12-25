import 'dart:convert';
import 'dart:typed_data';

import 'src/rss_stub.dart' if (dart.library.ffi) 'src/rss_ffi.dart' as native;

bool get nativeRssAvailable => native.nativeRssAvailable;

/// 对应 rss_article.cpp 的字段顺序。标题、作者之后按块读取，不重建 DOM。
class RssBlockReader {
  RssBlockReader(String html, {required bool fragment})
    : _bytes = native.extractRss(html, fragment);

  final Uint8List _bytes;
  late final _data = ByteData.sublistView(_bytes);
  int _offset = 0;

  bool get hasNext => _offset < _bytes.length;
  String tag() => String.fromCharCode(_bytes[_offset++]);

  int number() {
    final value = _data.getUint32(_offset, Endian.host);
    _offset += 4;
    return value;
  }

  String field() {
    final length = number();
    final start = _offset;
    _offset += length;
    return utf8.decode(Uint8List.sublistView(_bytes, start, _offset));
  }

  Map<String, String> _attributes(List<String> keys) => {
    for (final key in keys) key: field(),
  };

  Map<String, String> image() => _attributes(const [
    'width',
    'height',
    'class',
    'alt',
    'title',
    'data-src',
    'data-original',
    'data-actualsrc',
    'data-lazy-src',
    'data-url',
    'data-srcset',
    'srcset',
    'src',
  ]);

  List<Map<String, String>> codeLanguages() {
    final candidates = <Map<String, String>>[];
    while (tag() == '+') {
      candidates.add(
        _attributes(const [
          'data-lang',
          'data-language',
          'data-code-lang',
          'class',
        ]),
      );
    }
    return candidates;
  }
}
