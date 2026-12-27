import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';

typedef ReaderChunkAnchor = ({
  int sectionIndex,
  double sectionOffset,
  double fraction,
});

/// Markdown、TXT 与 HTML 共用的双向列表，仅追踪已挂载的块。
class ReaderChunkViewport {
  ReaderChunkViewport({this.onUnmount});

  // HTML 离开视口缓存区时同步释放解码后的正文和锚点 Key。
  final ValueChanged<int>? onUnmount;
  final Key _centerKey = const ValueKey('chunked-center');
  final _mountedChunks = <int, BuildContext>{};

  void clear() => _mountedChunks.clear();

  /// Computes the topmost visible section and its pixel offset relative to the
  /// reading line (`viewportTop + topInset`), plus an accurate character-based
  /// `0.0..1.0` progress fraction.
  ///
  /// Uses each chunk's `SliverMultiBoxAdaptorParentData.layoutOffset` combined
  /// with `position.pixels` rather than `localToGlobal`, so the anchor is
  /// pixel-exact immediately during `ScrollUpdateNotification` /
  /// `ScrollEndNotification` / `dispose` without waiting for a paint frame.
  ReaderChunkAnchor? captureAnchor({
    required ScrollController controller,
    required double topInset,
    required int anchor,
    required int count,
    required double Function(int, double) fractionForAnchor,
  }) {
    if (!controller.hasClients || !controller.position.hasContentDimensions) {
      return null;
    }
    if (_mountedChunks.isEmpty) return null;

    final pos = controller.position;
    final pixels = pos.pixels;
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
        top = layoutOffset - pixels - topInset;
      } else {
        top = -(layoutOffset + height) - pixels - topInset;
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

    final lastChunkIndex = count - 1;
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
      fraction = fractionForAnchor(chosenIndex, intra);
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
      onUnmount?.call(index);
    }
  }

  Widget build({
    required Key key,
    required ScrollController controller,
    required int anchor,
    required int count,
    required double topInset,
    required double bottomInset,
    required IndexedWidgetBuilder itemBuilder,
  }) {
    Widget buildChunk(BuildContext context, int i) => _TrackedChunk(
      key: ValueKey(i),
      chunkIndex: i,
      onMount: _registerChunk,
      onUnmount: _unregisterChunk,
      child: itemBuilder(context, i),
    );

    return CustomScrollView(
      key: key,
      controller: controller,
      center: _centerKey,
      scrollCacheExtent: const ScrollCacheExtent.pixels(140),
      slivers: [
        if (anchor > 0) ...[
          SliverToBoxAdapter(child: SizedBox(height: topInset)),
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, reverseIndex) =>
                  buildChunk(context, anchor - 1 - reverseIndex),
              childCount: anchor,
              addAutomaticKeepAlives: false,
              addRepaintBoundaries: false,
            ),
          ),
        ],
        SliverPadding(
          key: _centerKey,
          padding: EdgeInsets.only(
            top: anchor == 0 ? topInset : 0,
            bottom: bottomInset,
          ),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, forwardIndex) =>
                  buildChunk(context, anchor + forwardIndex),
              childCount: count - anchor,
              addAutomaticKeepAlives: false,
              addRepaintBoundaries: false,
            ),
          ),
        ),
      ],
    );
  }
}

class _TrackedChunk extends StatefulWidget {
  const _TrackedChunk({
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
  State<_TrackedChunk> createState() => _TrackedChunkState();
}

class _TrackedChunkState extends State<_TrackedChunk> {
  @override
  void initState() {
    super.initState();
    widget.onMount(widget.chunkIndex, context);
  }

  @override
  void didUpdateWidget(covariant _TrackedChunk oldWidget) {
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
