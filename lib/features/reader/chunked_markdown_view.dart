import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:moyue_application/features/reader/markdown_chunker.dart';
import 'package:moyue_application/features/reader/reader_scroll_controller.dart';

/// Captured reading anchor for a [ChunkedMarkdownView].
typedef MarkdownReadingAnchor = ({
  int sectionIndex,
  double sectionOffset,
  double fraction,
});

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
  final Key _centerKey = const ValueKey<String>('chunked-markdown-center');
  final Map<int, BuildContext> _mountedChunks = <int, BuildContext>{};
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
      _mountedChunks.clear();
    });
  }

  /// Computes the topmost visible section and its pixel offset relative to the
  /// reading line (`viewportTop + topInset`), plus an accurate character-based
  /// `0.0..1.0` progress fraction.
  ///
  /// Uses each chunk's `SliverMultiBoxAdaptorParentData.layoutOffset` combined
  /// with `position.pixels` rather than `localToGlobal`, so the anchor is
  /// pixel-exact immediately during `ScrollUpdateNotification` /
  /// `ScrollEndNotification` / `dispose` without waiting for a paint frame.
  MarkdownReadingAnchor? captureAnchor() {
    if (!mounted || widget.chunkDocument.chunks.isEmpty) return null;
    if (!widget.controller.hasClients ||
        !widget.controller.position.hasContentDimensions) {
      return null;
    }
    if (_mountedChunks.isEmpty) return null;

    final pos = widget.controller.position;
    final pixels = pos.pixels;
    final anchor = _clampIndex(_anchorIndex);
    final indices = _mountedChunks.keys.toList()..sort();

    int? chosenIndex;
    double chosenTop = 0;
    double chosenHeight = 0;

    for (final index in indices) {
      final ctx = _mountedChunks[index];
      if (ctx == null || !ctx.mounted) continue;
      final obj = ctx.findRenderObject();
      if (obj is! RenderBox || !obj.hasSize) continue;
      RenderObject? sliverChild = obj;
      while (sliverChild != null &&
          sliverChild.parentData is! SliverMultiBoxAdaptorParentData) {
        sliverChild = sliverChild.parent;
      }
      final parentData = sliverChild?.parentData;
      if (parentData is! SliverMultiBoxAdaptorParentData) continue;
      final layoutOffset = parentData.layoutOffset;
      if (layoutOffset == null) continue;
      final height = obj.size.height;
      final double top;
      if (anchor == 0) {
        top = layoutOffset - pixels;
      } else if (index >= anchor) {
        top = layoutOffset - pixels - widget.topInset;
      } else {
        top = -(layoutOffset + height) - pixels - widget.topInset;
      }
      final bottom = top + height;
      if (top <= 0.5 && bottom > 0.5) {
        chosenIndex = index;
        chosenTop = top;
        chosenHeight = height;
        break;
      }
      if (top > 0.5 && chosenIndex == null) {
        chosenIndex = index;
        chosenTop = top;
        chosenHeight = height;
        break;
      }
      chosenIndex = index;
      chosenTop = top;
      chosenHeight = height;
    }

    if (chosenIndex == null) return null;
    final double sectionOffset = chosenHeight > 0
        ? (-chosenTop).clamp(0.0, math.max(0.0, chosenHeight - 1.0)).toDouble()
        : 0.0;

    final lastChunkIndex = widget.chunkDocument.chunks.length - 1;
    final double fraction;
    if (chosenIndex == 0 && pos.pixels <= pos.minScrollExtent + 1.0) {
      fraction = 0.0;
    } else if (_mountedChunks.containsKey(lastChunkIndex) &&
        pos.maxScrollExtent > pos.minScrollExtent &&
        pos.pixels >= pos.maxScrollExtent - 1.0) {
      fraction = 1.0;
    } else {
      final intra = chosenHeight > 0
          ? (sectionOffset / chosenHeight).clamp(0.0, 1.0)
          : 0.0;
      fraction = widget.chunkDocument.fractionForAnchor(chosenIndex, intra);
    }

    return (
      sectionIndex: chosenIndex,
      sectionOffset: sectionOffset,
      fraction: fraction,
    );
  }

  void _registerChunk(int index, BuildContext ctx) {
    _mountedChunks[index] = ctx;
  }

  void _unregisterChunk(int index, BuildContext ctx) {
    if (identical(_mountedChunks[index], ctx)) {
      _mountedChunks.remove(index);
    }
  }

  Widget _buildChunk(BuildContext context, int chunkIndex) {
    final chunks = widget.chunkDocument.chunks;
    final chunk = chunks[chunkIndex];
    final blockSpacing = widget.styleSheet.blockSpacing ?? 16.0;
    final isLast = chunkIndex == chunks.length - 1;
    return _TrackedMarkdownChunk(
      key: ValueKey<String>('md-chunk-$_scrollViewGeneration-$chunkIndex'),
      chunkIndex: chunkIndex,
      onMount: _registerChunk,
      onUnmount: _unregisterChunk,
      child: RepaintBoundary(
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
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chunks = widget.chunkDocument.chunks;
    final anchor = _clampIndex(_anchorIndex);
    final forwardCount = chunks.length - anchor;

    return CustomScrollView(
      key: ValueKey<String>('chunked-scroll-$_scrollViewGeneration'),
      controller: widget.controller,
      center: _centerKey,
      scrollCacheExtent: const ScrollCacheExtent.pixels(140),
      slivers: [
        if (anchor > 0) ...[
          SliverToBoxAdapter(child: SizedBox(height: widget.topInset)),
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, reverseIndex) =>
                  _buildChunk(context, anchor - 1 - reverseIndex),
              childCount: anchor,
              addAutomaticKeepAlives: false,
              addRepaintBoundaries: false,
            ),
          ),
        ],
        SliverPadding(
          key: _centerKey,
          padding: EdgeInsets.only(
            top: anchor == 0 ? widget.topInset : 0,
            bottom: widget.bottomInset,
          ),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, forwardIndex) =>
                  _buildChunk(context, anchor + forwardIndex),
              childCount: forwardCount,
              addAutomaticKeepAlives: false,
              addRepaintBoundaries: false,
            ),
          ),
        ),
      ],
    );
  }
}

class _TrackedMarkdownChunk extends StatefulWidget {
  const _TrackedMarkdownChunk({
    required this.chunkIndex,
    required this.onMount,
    required this.onUnmount,
    required this.child,
    super.key,
  });

  final int chunkIndex;
  final void Function(int index, BuildContext context) onMount;
  final void Function(int index, BuildContext context) onUnmount;
  final Widget child;

  @override
  State<_TrackedMarkdownChunk> createState() => _TrackedMarkdownChunkState();
}

class _TrackedMarkdownChunkState extends State<_TrackedMarkdownChunk> {
  @override
  void initState() {
    super.initState();
    widget.onMount(widget.chunkIndex, context);
  }

  @override
  void didUpdateWidget(covariant _TrackedMarkdownChunk oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chunkIndex != widget.chunkIndex) {
      oldWidget.onUnmount(oldWidget.chunkIndex, context);
      widget.onMount(widget.chunkIndex, context);
    }
  }

  @override
  void dispose() {
    widget.onUnmount(widget.chunkIndex, context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
