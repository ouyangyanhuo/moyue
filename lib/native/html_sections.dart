import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

/// 块只保留原始数据的视图，滚动或跳转到该块时才解码正文。
typedef HtmlSection = ({
  Uint8List bytes,
  int textLength,
  int images,
  int blocks,
});

/// 列表下标与锚点索引一致，供 EPUB 的 SliverList 按需读取。
class HtmlSections extends ListBase<String> {
  HtmlSections(Uint8List bytes) : byteLength = bytes.length {
    final data = ByteData.sublistView(bytes);
    var offset = 1; // 跳过分块标识 R。
    int number() {
      final value = data.getUint32(offset, Endian.host);
      offset += 4;
      return value;
    }

    while (offset < bytes.length) {
      final textLength = number();
      charCount += number();
      final images = number();
      final blocks = number();
      for (var size = number(); size != 0; size = number()) {
        final id = Uint8List.sublistView(bytes, offset, offset + size);
        anchors[utf8.decode(id)] = parts.length;
        offset += size;
      }
      final size = number();
      parts.add((
        bytes: Uint8List.sublistView(bytes, offset, offset + size),
        textLength: textLength,
        images: images,
        blocks: blocks,
      ));
      offset += size;
    }
  }

  final parts = <HtmlSection>[];
  final anchors = <String, int>{};
  final int byteLength;
  int charCount = 0;

  @override
  int get length => parts.length;

  @override
  String operator [](int index) => utf8.decode(parts[index].bytes);

  @override
  set length(int value) => throw UnsupportedError('只读章节');

  @override
  void operator []=(int index, String value) => throw UnsupportedError('只读章节');
}
