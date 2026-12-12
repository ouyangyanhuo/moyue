import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:moyue_application/models/book_models.dart';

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
