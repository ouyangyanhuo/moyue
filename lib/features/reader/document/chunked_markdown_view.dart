import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:moyue_application/features/reader/document/markdown_chunker.dart';
import 'package:moyue_application/features/reader/document/reader_scroll_controller.dart';

import 'reader_chunk_viewport.dart';

export 'reader_chunk_viewport.dart' show ReaderChunkAnchor;

/// Lazily-parsed, bidirectional Markdown reader backed by
/// `CustomScrollView(center: ...)`.
///
/// Only chunks entering the viewport (and a narrow cache band) are parsed into
/// Markdown ASTs and laid out. When opening at a saved [initialSectionIndex],
/// chunks above the center anchor live in the reverse sliver and incur zero
/// Frame-0 parse/layout work until the user scrolls upward.
class ChunkedMarkdownView extends StatefulWidget {
  const ChunkedMarkdownView({
    required this.chunkDocument,
    required this.controller,
    required this.topInset,
    required this.bottomInset,
    required this.horizontalInset,
    required this.styleSheet,
    required this.blockSyntaxes,
    required this.inlineSyntaxes,
    required this.buildersForChunk,
    this.checkboxBuilderForChunk,
    required this.imageBuilder,
    this.imageBuilderForChunk,
    required this.onTapLink,
    this.initialSectionIndex = 0,
    super.key,
  });

  final MarkdownChunkDocument chunkDocument;
  final ReaderScrollController controller;
  final double topInset;
  final double bottomInset;
  final double horizontalInset;
  final MarkdownStyleSheet styleSheet;
  final List<md.BlockSyntax> blockSyntaxes;
  final List<md.InlineSyntax> inlineSyntaxes;
  final Map<String, MarkdownElementBuilder> Function(MarkdownChunk chunk)
  buildersForChunk;
  final MarkdownCheckboxBuilder? Function(MarkdownChunk chunk)?
  checkboxBuilderForChunk;
  final MarkdownImageBuilder imageBuilder;
  final MarkdownImageBuilder Function(MarkdownChunk chunk)?
  imageBuilderForChunk;
  final MarkdownTapLinkCallback onTapLink;
  final int initialSectionIndex;

  @override
  State<ChunkedMarkdownView> createState() => ChunkedMarkdownViewState();
}

class ChunkedMarkdownViewState extends State<ChunkedMarkdownView> {
  final _viewport = ReaderChunkViewport();
  late int _anchorIndex;
  int _scrollViewGeneration = 0;

  int get anchorIndex => _anchorIndex;

  @override
  void initState() {
    super.initState();
    _anchorIndex = _clampIndex(widget.initialSectionIndex);
  }

  @override
  void didUpdateWidget(covariant ChunkedMarkdownView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.chunkDocument, widget.chunkDocument)) {
      _anchorIndex = _clampIndex(_anchorIndex);
    }
  }

  int _clampIndex(int index) {
    final count = widget.chunkDocument.chunks.length;
    if (count <= 0) return 0;
    return index.clamp(0, count - 1);
  }

  /// Re-anchors the bidirectional scroll view directly at [sectionIndex]
  /// without laying out skipped sections in between (used for TOC jumps).
  void jumpToSection(int sectionIndex, {double sectionOffset = 0}) {
    final target = _clampIndex(sectionIndex);
    final initialPixels = target == 0
        ? math.max(0.0, sectionOffset)
        : sectionOffset - widget.topInset;
    widget.controller.restoreAnchor(initialPixels);
    setState(() {
      _anchorIndex = target;
      _scrollViewGeneration++;
      _viewport.clear();
    });
  }

  ReaderChunkAnchor? captureAnchor() => _viewport.captureAnchor(
    controller: widget.controller,
    topInset: widget.topInset,
    anchor: _clampIndex(_anchorIndex),
    count: widget.chunkDocument.chunks.length,
    fractionForAnchor: widget.chunkDocument.fractionForAnchor,
  );

  Widget _buildChunk(BuildContext context, int chunkIndex) {
    // 仅在视口请求该块时截取正文，引用定义由整篇文档共享。
    final chunks = widget.chunkDocument.chunks;
    final chunk = chunks[chunkIndex];
    final blockSpacing = widget.styleSheet.blockSpacing ?? 16.0;
    final isLast = chunkIndex == chunks.length - 1;
    return RepaintBoundary(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          widget.horizontalInset,
          0,
          widget.horizontalInset,
          isLast ? 0 : blockSpacing,
        ),
        child: MarkdownBody(
          data: chunk.renderText,
          selectable: false,
          blockSyntaxes: widget.blockSyntaxes,
          inlineSyntaxes: widget.inlineSyntaxes,
          builders: widget.buildersForChunk(chunk),
          checkboxBuilder: widget.checkboxBuilderForChunk?.call(chunk),
          imageBuilder:
              widget.imageBuilderForChunk?.call(chunk) ?? widget.imageBuilder,
          onTapLink: widget.onTapLink,
          styleSheet: widget.styleSheet,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _viewport.build(
    key: ValueKey('chunked-scroll-$_scrollViewGeneration'),
    controller: widget.controller,
    anchor: _clampIndex(_anchorIndex),
    count: widget.chunkDocument.chunks.length,
    topInset: widget.topInset,
    bottomInset: widget.bottomInset,
    itemBuilder: _buildChunk,
  );
}
