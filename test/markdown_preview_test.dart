import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/features/editor/markdown_preview.dart';
import 'package:moyue_application/features/reader/document/markdown_chunker.dart';

void main() {
  testWidgets('分屏预览忽略选区变化，连续输入只发布最后一版并保留跨段引用', (tester) async {
    final text = '[图片][id]\n\n${'阅读段落。\n\n' * 500}[id]: https://example.com';
    final source = TextEditingController(text: text);
    addTearDown(source.dispose);
    final snapshots = <MarkdownChunkDocument>[];
    await tester.pumpWidget(
      EditorMarkdownPreview(
        source: source,
        builder: (_, index) {
          snapshots.add(index);
          return const SizedBox();
        },
      ),
    );
    expect(snapshots.single.isMultiChunk, isTrue);
    expect(
      snapshots.single.chunks.first.renderText,
      contains('[id]: https://example.com'),
    );
    source.selection = const TextSelection.collapsed(offset: 5);
    await tester.pump(const Duration(milliseconds: 200));
    expect(snapshots, hasLength(1));
    source.text = '$text\n\n输入';
    await tester.pump(const Duration(milliseconds: 60));
    source.text = '$text\n\n输入完成';
    await tester.pump(const Duration(milliseconds: 60));
    expect(snapshots, hasLength(1));
    await tester.pump(const Duration(milliseconds: 60));
    expect(snapshots, hasLength(2));
    expect(snapshots.last.source, source.text);
    expect(
      snapshots.last.chunks.first.renderText,
      snapshots.first.chunks.first.renderText,
    );
    source.text = '待取消';
    await tester.pumpWidget(const SizedBox());
  });
}
