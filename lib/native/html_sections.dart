import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

/// 块只保留原始数据的视图，滚动或跳转到该块时才解码正文。
class HtmlSection {
  const HtmlSection({
    required this.bytes,
    required this.textLength,
    required this.images,
    required this.blocks,
    required this.fragment,
  });

  final Uint8List bytes;
  final int textLength, images, blocks;
  final bool fragment;

  String get content => utf8.decode(bytes, allowMalformed: true);
  String get html => fragment ? '<html><body>$content</body></html>' : content;
}

/// Dart 完成 CSS 级联后，沿用原生 R 分块的字段顺序。
/// H 表示每块已经带有 body 及其样式，不再添加外层标签。
class HtmlSectionWriter {
  final _output = BytesBuilder()..addByte(0x48); // H
  final _number = Uint32List(1);
  late final _word = _number.buffer.asUint8List();

  // 与 C++ html::writeNumber 一致，长度按本机字节序写入。
  void _write(int value) {
    _number[0] = value;
    _output.add(_word);
  }

  void _field(String value) {
    final bytes = utf8.encode(value);
    _write(bytes.length);
    _output.add(bytes);
  }

  void add(
    String html, {
    required int textLength,
    required int images,
    required int blocks,
    required Iterable<String> anchors,
  }) {
    _write(textLength);
    _write(textLength); // HTML 进度使用文本长度，不需要 EPUB 的去空白计数。
    _write(images);
    _write(blocks);
    for (final id in anchors) {
      if (id.isNotEmpty) _field(id);
    }
    _write(0);
    _field(html);
  }

  HtmlSections finish() => HtmlSections(_output.takeBytes());
}

/// 列表下标与锚点索引一致，供 EPUB 的 SliverList 按需读取。
class HtmlSections extends ListBase<String> {
  HtmlSections(this.bytes) {
    final data = ByteData.sublistView(bytes);
    final fragment = bytes.first == 0x52; // R 为原生 HTML 片段，P 为 EPUB。
    var offset = 1;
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
      parts.add(
        HtmlSection(
          fragment: fragment,
          bytes: Uint8List.sublistView(bytes, offset, offset + size),
          textLength: textLength,
          images: images,
          blocks: blocks,
        ),
      );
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
  String operator [](int index) => parts[index].content;

  @override
  set length(int value) => throw UnsupportedError('只读章节');

  @override
  void operator []=(int index, String value) => throw UnsupportedError('只读章节');
}
