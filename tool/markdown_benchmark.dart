// flutter test tool/markdown_benchmark.dart -r expanded --dart-define=MOYUE_CORE_TEST_LIBRARY=<动态库绝对路径>
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/features/reader/document/markdown_chunker.dart';
import 'package:moyue_application/native/markdown.dart';

void main() {
  test('Markdown 结构索引，含原文传输、FFI 分配和结果复制', () {
    expect(nativeMarkdownAvailable, isTrue);
    final section =
        '## 小节 📝\n\n${'中文与 English 正文内容。' * 18}\n\n'
        '- [ ] 待读\n- [x] 已读\n\n![配图][cover] [音乐](audio/a.mp3)\n\n'
        '```dart\nprint("ok");\n```\n\n';
    final size = utf8.encode(section).length;
    for (final bytes in [723 * 1024, (2.66 * 1024 * 1024).round()]) {
      final source = section * (bytes ~/ size) + '[cover]: images/1.jpg';
      final kib = utf8.encode(source).length ~/ 1024;
      for (final native in [false, true]) {
        final samples = <int>[];
        for (var i = 0; i < 13; ++i) {
          final timer = Stopwatch()..start();
          final result = native
              ? splitMarkdownIntoChunks(source)
              : splitMarkdownInDart(source);
          timer.stop();
          expect(result.isMultiChunk, isTrue);
          if (i >= 4) samples.add(timer.elapsedMicroseconds);
        }
        samples.sort();
        // ignore: avoid_print
        print(
          '$kib KiB ${native ? "C++ index" : "Dart chunks"} median=${samples[4] / 1000} ms',
        );
      }
    }
  });
}
