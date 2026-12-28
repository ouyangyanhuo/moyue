import 'dart:typed_data';

import 'src/markdown_stub.dart'
    if (dart.library.ffi) 'src/markdown_ffi.dart'
    as native;

final nativeMarkdownAvailable = native.nativeMarkdownAvailable;

/// 顺序对应 markdown.cpp 的 LinkKind。
enum MarkdownLinkKind { image, link, htmlImage, htmlAsset, imageRef, linkRef }

/// 四个表头偏移均以 uint32 为单位，视图与原索引共享内存。
class NativeMarkdownIndex {
  NativeMarkdownIndex(String source, {int target = 0, bool chunksOnly = false})
    : _data = native.scanMarkdown(source, target, chunksOnly);

  final Uint32List _data;
  int get sizeInBytes => _data.lengthInBytes;
  Uint32List get chunks => Uint32List.sublistView(_data, 4, _data[0]);
  Uint32List get tasks => Uint32List.sublistView(_data, _data[2], _data[3]);

  Iterable<({int start, int end, int level})> get headings sync* {
    for (var i = _data[0]; i < _data[1]; i += 3) {
      yield (start: _data[i], end: _data[i + 1], level: _data[i + 2]);
    }
  }

  String definitions(String source) => [
    for (var i = _data[3]; i < _data.length; i += 4)
      source.substring(_data[i], _data[i + 1]),
  ].join('\n');

  /// 延迟解析引用，允许定义出现在图片之后。同名定义以第一次出现为准。
  Iterable<({MarkdownLinkKind kind, String url})> links(String source) sync* {
    String key(String label) =>
        label.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    final targets = <String, String>{};
    for (var i = _data[3]; i < _data.length; i += 4) {
      final start = _data[i] + 1;
      final label = source.substring(start, source.indexOf(']', start));
      targets.putIfAbsent(
        key(label),
        () => source.substring(_data[i + 2], _data[i + 3]),
      );
    }
    for (var i = _data[1]; i < _data[2]; i += 3) {
      var kind = MarkdownLinkKind.values[_data[i + 2]];
      var url = source.substring(_data[i], _data[i + 1]);
      if (kind == MarkdownLinkKind.imageRef ||
          kind == MarkdownLinkKind.linkRef) {
        final resolved = targets[key(url)];
        if (resolved == null) continue;
        url = resolved;
        kind = kind == MarkdownLinkKind.imageRef
            ? MarkdownLinkKind.image
            : MarkdownLinkKind.link;
      }
      if (kind == MarkdownLinkKind.image || kind == MarkdownLinkKind.link) {
        url = url.replaceAllMapped(
          RegExp(r'\\([\\()\[\]<>])'),
          (match) => match[1]!,
        );
      }
      yield (kind: kind, url: url);
    }
  }
}
