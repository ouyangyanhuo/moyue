import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:moyue_application/models/book_models.dart';

/// Measured clean bottom boundary for a single EPUB paged screen.
typedef EpubPageBreak = ({
  double clipHeight,
  bool clippedAtBoundary,
  bool hasContentBelow,
});

/// Describes a text line or image straddling the top edge (`y = 0`) of the page.
typedef EpubEdgeCrossing = ({double top, double bottom, bool isImage});

/// Tracks only the text and image blocks that are currently mounted in the viewport.
class BookScrollAnchors {
  BookScrollAnchors(this.onLayout);

  static const _readingInset = 6.0;
  final VoidCallback onLayout;
  final _blocks = <String, _AnchorBox>{};

  BookContentPosition? capture() {
    _AnchorBox? first;
    var firstTop = double.infinity;
    double readingY = 0;
    for (final block in _blocks.values) {
      final viewport = _viewportOf(block);
      if (viewport == null) continue;
      final viewportTop = viewport.localToGlobal(Offset.zero).dy;
      final top = block.localToGlobal(Offset.zero).dy;
      if (top + block.size.height <= viewportTop + _readingInset ||
          top >= viewportTop + viewport.size.height) {
        continue;
      }
      // A mixed paragraph can contain a single inline placeholder spanning
      // many screens. Its caret cannot distinguish positions inside the image.
      final line = viewportTop + _readingInset;
      if (block.isImage && top <= line) {
        return BookContentPosition(
          block.blockId,
          0,
          imageFraction: (line - top) / block.size.height,
        );
      }
      if (top < firstTop || (top == firstTop && block.isImage)) {
        first = block;
        firstTop = top;
        readingY = line;
      }
    }
    if (first == null) return null;
    if (first.isImage) {
      return BookContentPosition(
        first.blockId,
        0,
        imageFraction: 0,
        anchorDy: firstTop - readingY,
      );
    }
    // Restoring a freshly captured position must not move the viewport.
    // In particular the last page can start partway through a line above
    // the final illustration. Snapping to the caret would undo the last turn.
    final runs = first._textRuns();
    final offset = first.textOffsetAt(readingY, runs);
    return BookContentPosition(
      first.blockId,
      offset,
      anchorDy: first.globalYFor(offset, runs) - readingY,
    );
  }

  String excerpt(BookContentPosition? position) {
    if (position == null) return '';
    final block = _blocks[position.blockId];
    if (block == null) return '';
    final text = block
        ._textRuns()
        .map(
          (run) => switch (run) {
            RenderParagraph(:final text) => text.toPlainText(
              includeSemanticsLabels: false,
            ),
            RenderEditable(:final text) =>
              text?.toPlainText(includeSemanticsLabels: false) ?? '',
            _ => '',
          },
        )
        .join();
    final start = (position.textOffset + block.indentLength).clamp(
      0,
      text.length,
    );
    return text.substring(start, (start + 64).clamp(start, text.length)).trim();
  }

  double? pixelsFor(BookContentPosition position, ScrollPosition scroll) {
    final block = _blocks[position.blockId];
    final viewport = block == null ? null : _viewportOf(block);
    if (block == null || viewport == null || !scroll.hasContentDimensions) {
      return null;
    }
    final target = block.isImage
        ? block
              .localToGlobal(
                Offset(0, block.size.height * (position.imageFraction ?? 0)),
              )
              .dy
        : block.globalYFor(position.textOffset, block._textRuns());
    final readingY = viewport.localToGlobal(Offset.zero).dy + _readingInset;
    return (scroll.pixels + (target - readingY - position.anchorDy)).clamp(
      scroll.minScrollExtent,
      scroll.maxScrollExtent,
    );
  }

  RenderBox? _viewportOf(_AnchorBox block) {
    if (!block.attached || !block.hasSize) return null;
    final Object? viewport = RenderAbstractViewport.maybeOf(block);
    return viewport is RenderBox && viewport.hasSize ? viewport : null;
  }
}

class BookScrollMarker extends SingleChildRenderObjectWidget {
  const BookScrollMarker({
    required this.anchors,
    required this.blockId,
    this.indentLength = 0,
    this.isImage = false,
    required super.child,
    super.key,
  });

  final BookScrollAnchors anchors;
  final String blockId;
  final int indentLength;
  final bool isImage;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _AnchorBox(anchors, blockId, indentLength, isImage);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _AnchorBox).update(
      anchors,
      blockId,
      indentLength,
      isImage,
    );
  }
}

class _AnchorBox extends RenderProxyBox {
  _AnchorBox(this._anchors, this.blockId, this.indentLength, this.isImage);

  BookScrollAnchors _anchors;
  String blockId;
  int indentLength;
  bool isImage;

  void update(BookScrollAnchors anchors, String id, int indent, bool image) {
    if (_anchors != anchors || blockId != id) {
      if (attached) _unregister();
      _anchors = anchors;
      blockId = id;
      if (attached) _register();
    }
    indentLength = indent;
    isImage = image;
  }

  void _register() => _anchors._blocks[blockId] = this;

  void _unregister() {
    if (identical(_anchors._blocks[blockId], this)) {
      _anchors._blocks.remove(blockId);
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _register();
  }

  @override
  void detach() {
    _unregister();
    super.detach();
  }

  @override
  void performLayout() {
    final oldSize = hasSize ? size : null;
    super.performLayout();
    if (oldSize != size) _anchors.onLayout();
  }

  List<RenderBox> _textRuns() {
    final runs = <RenderBox>[];
    void visit(RenderObject node) {
      if (node is RenderParagraph) {
        if (node.hasSize) runs.add(node);
      } else if (node is RenderEditable) {
        if (node.hasSize) runs.add(node);
      } else {
        node.visitChildren(visit);
      }
    }

    if (child case final root?) visit(root);
    return runs;
  }

  int _length(RenderBox run) {
    final span = switch (run) {
      RenderParagraph(:final text) => text,
      RenderEditable(:final text) => text,
      _ => null,
    };
    return span?.toPlainText(includeSemanticsLabels: false).length ?? 0;
  }

  int textOffsetAt(double globalY, List<RenderBox> runs) {
    var before = 0;
    for (final run in runs) {
      final origin = run.localToGlobal(Offset.zero);
      if (globalY < origin.dy + run.size.height) {
        final y = (globalY - origin.dy).clamp(0.0, run.size.height);
        final position = switch (run) {
          RenderParagraph() => run.getPositionForOffset(Offset(0, y)),
          RenderEditable() => run.getPositionForPoint(
            run.localToGlobal(Offset(0, y)),
          ),
          _ => const TextPosition(offset: 0),
        };
        return (before + position.offset - indentLength).clamp(
          0,
          before + _length(run),
        );
      }
      before += _length(run);
    }
    return (before - indentLength).clamp(0, before);
  }

  double globalYFor(int offset, List<RenderBox> runs) {
    var remaining = offset + indentLength;
    for (var i = 0; i < runs.length; i++) {
      final run = runs[i];
      final length = _length(run);
      if (remaining < length || i == runs.length - 1) {
        final position = TextPosition(offset: remaining.clamp(0, length));
        final caret = switch (run) {
          RenderParagraph() =>
            run.getOffsetForCaret(position, Rect.zero) +
                Offset(0, run.getFullHeightForCaret(position) / 2),
          RenderEditable() => run.getLocalRectForCaret(position).center,
          _ => Offset.zero,
        };
        return run.localToGlobal(caret).dy;
      }
      remaining -= length;
    }
    return localToGlobal(Offset.zero).dy;
  }
}

class BookEpubPositionFactory extends WidgetFactory {
  BookEpubPositionFactory(this.anchors, this.isReadingBlock);

  final BookScrollAnchors anchors;
  final bool Function(String) isReadingBlock;

  @override
  Widget? buildImage(BuildTree tree, ImageMetadata data) {
    final image = super.buildImage(tree, data);
    final id = tree.element.id;
    if (image == null || !isReadingBlock(id)) return image;
    return BookScrollMarker(
      anchors: anchors,
      blockId: id,
      isImage: true,
      child: image,
    );
  }

  @override
  void parse(BuildTree tree) {
    super.parse(tree);
    final id = tree.element.id;
    if (!isReadingBlock(id) || tree.element.localName == 'img') return;
    Widget marker(Widget child) =>
        BookScrollMarker(anchors: anchors, blockId: id, child: child);
    tree.register(
      BuildOp(
        onRenderBlock: (_, placeholder) =>
            placeholder.wrapWith((_, child) => marker(child)),
      ),
    );
  }
}

/// Clips an EPUB paged viewport right above any text line or image that would
/// otherwise be sliced across the bottom edge, and exposes the exact pixel
/// break coordinate so turning to the next page starts cleanly at that boundary.
class EpubPageClipBox extends SingleChildRenderObjectWidget {
  const EpubPageClipBox({
    required this.enabled,
    required super.child,
    super.key,
  });

  final bool enabled;

  @override
  RenderEpubPageClipBox createRenderObject(BuildContext context) =>
      RenderEpubPageClipBox(enabled);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderEpubPageClipBox renderObject,
  ) {
    renderObject.enabled = enabled;
  }
}

class RenderEpubPageClipBox extends RenderProxyBox {
  RenderEpubPageClipBox(this._enabled);

  bool _enabled;
  bool get enabled => _enabled;
  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    markNeedsPaint();
  }

  final LayerHandle<ClipRectLayer> _clipRectLayer =
      LayerHandle<ClipRectLayer>();

  @override
  void dispose() {
    _clipRectLayer.layer = null;
    super.dispose();
  }

  ({
    List<({double top, double bottom})> lines,
    List<({double top, double bottom})> images,
    bool hasBelowViewport,
  })
  _collectVisibleBands(double viewportHeight) {
    final lines = <({double top, double bottom})>[];
    final images = <({double top, double bottom})>[];
    var hasBelowViewport = false;
    final root = child;
    if (root == null || !attached || !hasSize) {
      return (lines: lines, images: images, hasBelowViewport: false);
    }

    void addParagraphLines(RenderParagraph paragraph, double originY) {
      final plain = paragraph.text.toPlainText(includeSemanticsLabels: false);
      if (plain.isEmpty) return;
      final rawBoxes = <TextBox>[];
      var segStart = -1;
      for (var i = 0; i <= plain.length; i++) {
        final isPlaceholder =
            i == plain.length || plain.codeUnitAt(i) == 0xFFFC;
        if (!isPlaceholder) {
          if (segStart < 0) segStart = i;
        } else if (segStart >= 0) {
          rawBoxes.addAll(
            paragraph.getBoxesForSelection(
              TextSelection(baseOffset: segStart, extentOffset: i),
            ),
          );
          segStart = -1;
        }
      }
      if (rawBoxes.isEmpty) return;
      rawBoxes.sort((a, b) => a.top.compareTo(b.top));
      var curTop = originY + rawBoxes.first.top;
      var curBottom = originY + rawBoxes.first.bottom;
      for (var i = 1; i < rawBoxes.length; i++) {
        final t = originY + rawBoxes[i].top;
        final b = originY + rawBoxes[i].bottom;
        if (t < curBottom - 1.5) {
          if (t < curTop) curTop = t;
          if (b > curBottom) curBottom = b;
        } else {
          if (curBottom > 0.5 && curTop < viewportHeight + 4.0) {
            lines.add((top: curTop, bottom: curBottom));
          } else if (curTop >= viewportHeight - 0.5) {
            hasBelowViewport = true;
          }
          curTop = t;
          curBottom = b;
        }
      }
      if (curBottom > 0.5 && curTop < viewportHeight + 4.0) {
        lines.add((top: curTop, bottom: curBottom));
      } else if (curTop >= viewportHeight - 0.5) {
        hasBelowViewport = true;
      }
    }

    void visit(RenderObject node) {
      if (node is RenderBox) {
        if (!node.hasSize || !node.attached) return;
        final rect = MatrixUtils.transformRect(
          node.getTransformTo(this),
          Offset.zero & node.size,
        );
        if (rect.bottom <= -4.0) return;
        if (rect.top >= viewportHeight + 4.0) {
          if (rect.height > 1.0 &&
              (node is _AnchorBox ||
                  node is RenderParagraph ||
                  node is RenderImage)) {
            hasBelowViewport = true;
          }
          return;
        }
        if (node is _AnchorBox && node.isImage) {
          if (rect.height > 1.0) {
            images.add((top: rect.top, bottom: rect.bottom));
          }
          return;
        }
        if (node is RenderParagraph) {
          addParagraphLines(node, rect.top);
          // Inline WidgetSpans (e.g. <p>caption<img/></p>) are children of
          // RenderParagraph; visit them so embedded images are recorded too.
          if (node.childCount > 0) {
            node.visitChildren(visit);
          }
          return;
        }
        if (node is RenderImage) {
          if (rect.height > 1.0) {
            images.add((top: rect.top, bottom: rect.bottom));
          }
          return;
        }
      }
      node.visitChildren(visit);
    }

    visit(root);
    return (lines: lines, images: images, hasBelowViewport: hasBelowViewport);
  }

  /// Measures the clean bottom clip height for the current scroll offset.
  EpubPageBreak measurePageBreak() {
    if (!attached || !hasSize || size.isEmpty) {
      return (
        clipHeight: hasSize ? size.height : 0.0,
        clippedAtBoundary: false,
        hasContentBelow: false,
      );
    }
    final viewportHeight = size.height;
    final collected = _collectVisibleBands(viewportHeight);
    var cutY = viewportHeight;
    var clipped = false;

    for (var pass = 0; pass < 4; pass++) {
      var nextCut = cutY;
      for (final img in collected.images) {
        // An image crossing the bottom edge that does not start at the very
        // top of the page moves intact onto the next page.
        if (img.top < nextCut - 0.5 && img.bottom > nextCut + 0.5) {
          if (img.top > 8.0) {
            nextCut = math.min(nextCut, img.top);
            clipped = true;
          }
        }
      }
      for (final line in collected.lines) {
        // A text line partially sliced by the bottom edge moves intact onto
        // the next page.
        if (line.top < nextCut - 0.5 && line.bottom > nextCut + 0.5) {
          if (line.top > 4.0) {
            nextCut = math.min(nextCut, line.top);
            clipped = true;
          }
        }
      }
      if ((cutY - nextCut).abs() < 0.5) break;
      cutY = nextCut;
    }

    // If a standalone large illustration starts near the top of this page and
    // fills most of the viewport (>= 78%), keep it cleanly on its own page
    // rather than squeezing an orphan line underneath.
    for (final img in collected.images) {
      final imgHeight = img.bottom - img.top;
      if (img.top >= -1.0 &&
          img.top <= 24.0 &&
          img.bottom <= cutY + 0.5 &&
          imgHeight >= viewportHeight * 0.78) {
        final hasLineBelowImage = collected.lines.any(
          (line) => line.top >= img.bottom - 1.0 && line.top < cutY - 0.5,
        );
        if (hasLineBelowImage) {
          cutY = math.min(cutY, img.bottom);
          clipped = true;
        }
      }
    }

    if (cutY < 24.0) {
      cutY = viewportHeight;
      clipped = false;
    }

    final hasBelow =
        collected.hasBelowViewport ||
        collected.images.any((img) => img.bottom > cutY + 1.0) ||
        collected.lines.any((line) => line.bottom > cutY + 1.0);
    return (
      clipHeight: cutY.clamp(0.0, viewportHeight),
      clippedAtBoundary: clipped,
      hasContentBelow: hasBelow,
    );
  }

  /// Returns a text line or image straddling the top edge (`y = 0`), if any.
  EpubEdgeCrossing? measureTopCrossing() {
    if (!attached || !hasSize || size.isEmpty) return null;
    final collected = _collectVisibleBands(size.height);
    for (final img in collected.images) {
      if (img.top < -0.5 && img.bottom > 0.5) {
        return (top: img.top, bottom: img.bottom, isImage: true);
      }
    }
    for (final line in collected.lines) {
      if (line.top < -0.5 && line.bottom > 0.5) {
        return (top: line.top, bottom: line.bottom, isImage: false);
      }
    }
    return null;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_enabled || !hasSize || size.isEmpty) {
      _clipRectLayer.layer = null;
      super.paint(context, offset);
      return;
    }
    final pageBreak = measurePageBreak();
    if (pageBreak.clipHeight >= size.height - 0.5) {
      _clipRectLayer.layer = null;
      super.paint(context, offset);
      return;
    }
    _clipRectLayer.layer = context.pushClipRect(
      needsCompositing,
      offset,
      Rect.fromLTWH(0, 0, size.width, pageBreak.clipHeight),
      super.paint,
      oldLayer: _clipRectLayer.layer,
    );
  }
}
