import 'dart:async';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/widgets.dart';

import 'package:moyue_application/core/markdown/markdown_chunker.dart';

/// Keep the last complete preview visible while indexing a new revision.
/// Indexing only finds safe boundaries. Markdown parsing stays viewport-local.
class EditorMarkdownPreview extends StatefulWidget {
  const EditorMarkdownPreview({
    super.key,
    required this.source,
    required this.builder,
  });

  final TextEditingController source;
  final Widget Function(BuildContext, MarkdownChunkDocument) builder;

  @override
  State<EditorMarkdownPreview> createState() => _EditorMarkdownPreviewState();
}

MarkdownChunkDocument _indexPreview(String text) =>
    splitMarkdownIntoChunks(text, targetChunkChars: 1200);

class _EditorMarkdownPreviewState extends State<EditorMarkdownPreview> {
  late MarkdownChunkDocument _index;
  late String _requested;
  Timer? _timer;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  void _attach() {
    _requested = widget.source.text;
    _index = _indexPreview(_requested);
    widget.source.addListener(_changed);
  }

  @override
  void didUpdateWidget(EditorMarkdownPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source == widget.source) return;
    oldWidget.source.removeListener(_changed);
    _timer?.cancel();
    _attach();
  }

  void _changed() {
    final text = widget.source.text;
    if (_requested == text) return; // Selection or IME composition only.
    _requested = text;
    _timer?.cancel();
    if (text == _index.source) return;
    _timer = Timer(const Duration(milliseconds: 100), _refresh);
  }

  Future<void> _refresh() async {
    if (_busy) return;
    _busy = true;
    try {
      while (mounted && _requested != _index.source) {
        final text = _requested;
        final next = text.length < 32000
            ? _indexPreview(text)
            : await compute(_indexPreview, text, debugLabel: 'Editor preview');
        if (!mounted || (_timer?.isActive ?? false)) return;
        if (text == _requested) setState(() => _index = next);
      }
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.source.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _index);
}
