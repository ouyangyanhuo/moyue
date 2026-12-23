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
  HtmlSections(this.bytes) {
    final data = ByteData.sublistView(bytes);
    var offset = 1; // R 为通用分块，P 额外携带 EPUB 脚注和书签。
    int number() {
      final value = data.getUint32(offset, Endian.host);
      offset += 4;
      return value;
    }

    String field(int size) {
      final start = offset;
      offset += size;
      return utf8.decode(
        Uint8List.sublistView(bytes, start, offset),
        allowMalformed: true,
      );
    }

    if (bytes.first == 'P'.codeUnitAt(0)) {
      final count = number();
      for (var i = 0; i < count; i++) {
        final id = field(number());
        final label = field(number()).trim();
        final text = field(number()).replaceAll(RegExp(r'\s+'), ' ').trim();
        notes[id] = (label: label.isEmpty ? id : label, text: text);
      }
      final positions = number();
      for (var i = 0; i < positions; i++) {
        positionIds.add(field(number()));
      }
    }

    while (offset < bytes.length) {
      final textLength = number();
      charCount += number();
      final images = number();
      final blocks = number();
      for (var size = number(); size != 0; size = number()) {
        anchors[field(size)] ??= parts.length;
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
  final notes = <String, ({String label, String text})>{};
  final positionIds = <String>{};
  final anchors = <String, int>{};

  /// 持久化时直接写入原生结果，避免遍历列表并解码全部正文。
  final Uint8List bytes;
  int get byteLength => bytes.length;
  int charCount = 0;

  @override
  int get length => parts.length;

  @override
  String operator [](int index) =>
      utf8.decode(parts[index].bytes, allowMalformed: true);

  @override
  set length(int value) => throw UnsupportedError('只读章节');

  @override
  void operator []=(int index, String value) => throw UnsupportedError('只读章节');
}
