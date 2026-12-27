import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/moyue_markdown_style.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/services/book/txt_reader_source.dart';

import 'reader_chunk_viewport.dart';

/// 从上次阅读的块向前、向后滚动，正文仅在进入视口附近时构建。
class ChunkedTxtView extends StatefulWidget {
  const ChunkedTxtView({
    required this.source,
    required this.controller,
    required this.initialIndex,
    required this.topInset,
    required this.bottomInset,
    required this.horizontalInset,
    required this.onSelectionChanged,
    super.key,
  });

  final TxtReaderSource source;
  final ScrollController controller;
  final int initialIndex;
  final double topInset;
  final double bottomInset;
  final double horizontalInset;
  final ValueChanged<bool> onSelectionChanged;

  @override
  State<ChunkedTxtView> createState() => ChunkedTxtViewState();
}

class ChunkedTxtViewState extends State<ChunkedTxtView> {
  final _viewport = ReaderChunkViewport();

  ReaderChunkAnchor? captureAnchor() => _viewport.captureAnchor(
    controller: widget.controller,
    topInset: widget.topInset,
    anchor: widget.initialIndex,
    count: widget.source.count,
    fractionForAnchor: widget.source.fraction,
  );

  @override
  Widget build(BuildContext context) {
    final style =
        buildMoyueMarkdownStyleSheet(context).p ??
        Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.75);
    return SelectionArea(
      onSelectionChanged: (selection) => widget.onSelectionChanged(
        selection != null && selection.plainText.isNotEmpty,
      ),
      child: _viewport.build(
        key: ObjectKey(widget.source),
        controller: widget.controller,
        anchor: widget.initialIndex,
        count: widget.source.count,
        topInset: widget.topInset,
        bottomInset: widget.bottomInset,
        itemBuilder: (context, i) => Padding(
          padding: EdgeInsets.symmetric(horizontal: widget.horizontalInset),
          child: _TxtBlock(widget.source, i, style),
        ),
      ),
    );
  }
}

class _TxtBlock extends StatefulWidget {
  const _TxtBlock(this.source, this.index, this.style);

  final TxtReaderSource source;
  final int index;
  final TextStyle? style;

  @override
  State<_TxtBlock> createState() => _TxtBlockState();
}

class _TxtBlockState extends State<_TxtBlock> {
  late Future<String> _text = widget.source.load(widget.index);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      initialData: widget.source.peek(widget.index),
      future: _text,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: () =>
                  setState(() => _text = widget.source.load(widget.index)),
              child: Text(context.l10n.retryOperation),
            ),
          );
        }
        final text = snapshot.data;
        if (text == null) {
          return SizedBox(height: MediaQuery.sizeOf(context).height);
        }

        // 块之间的换行由布局承担，只去掉一个换行，保留其余空行。
        final newline =
            widget.index < widget.source.count - 1 && text.endsWith('\n');
        return Padding(
          padding: EdgeInsets.only(bottom: newline ? 12 : 0),
          child: Text(
            newline ? text.substring(0, text.length - 1) : text,
            style: widget.style,
          ),
        );
      },
    );
  }
}
