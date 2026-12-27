import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/services/debug_service.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

/// Paint sibling panes before ANY of their icons. A later pane otherwise
/// captures an earlier icon (and every frame of its press animation).
class MoyueGlassStrip extends StatelessWidget {
  const MoyueGlassStrip({
    super.key,
    required this.child,
    this.searchProgress,
    this.expandRight = false,
    this.experimentOnly = false,
  });

  final Widget child;
  final Animation<double>? searchProgress;
  final bool expandRight;
  final bool experimentOnly;

  static bool contains(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_StripScope>() != null;

  @override
  Widget build(BuildContext context) {
    final debug = DebugService.instance;
    final reduced = moyueReduceMotionOf(context);
    return ListenableBuilder(
      listenable: debug,
      child: child,
      builder: (context, content) {
        final fuse = debug.glassFusion && !reduced;
        if (experimentOnly && !fuse) return content!;
        return RepaintBoundary(
          child: _StripScope(
            child: _StripBox(
              fuse: fuse,
              progress: searchProgress,
              expandRight: expandRight,
              // Lens constraints change while dragging. Keep that layout
              // repaint from invalidating the glass it refracts.
              child: RepaintBoundary(child: content!),
            ),
          ),
        );
      },
    );
  }
}

class _StripScope extends InheritedWidget {
  const _StripScope({required super.child});
  @override
  bool updateShouldNotify(_StripScope oldWidget) => false;
}

/// Only the backdrop is collected by the strip. The original widget still
/// owns gestures, semantics, focus and its elastic foreground transform.
class MoyueGlassSlot extends SingleChildRenderObjectWidget {
  const MoyueGlassSlot({
    super.key,
    required this.style,
    this.lift = 0,
    super.child,
  });
  final double lift;
  final prism.LiquidGlassStyle style;
  @override
  RenderProxyBox createRenderObject(BuildContext context) => _Slot(style, lift);
  @override
  void updateRenderObject(BuildContext context, RenderProxyBox renderObject) {
    renderObject as _Slot;
    if (renderObject.style != style || renderObject.lift != lift) {
      renderObject.lift = lift;
      renderObject.style = style;
      renderObject.strip?.markNeedsPaint();
    }
  }
}

class _Slot extends RenderProxyBox {
  _Slot(this.style, this.lift);
  double lift;
  prism.LiquidGlassStyle style;
  _Strip? strip;
  VoidCallback? _unsubscribe;
  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    for (var ancestor = parent; ancestor != null; ancestor = ancestor.parent) {
      if (ancestor is _Strip) {
        strip = ancestor..slots.add(this);
        _unsubscribe = prism.ElasticPress.followPresses(
          this,
          ancestor.markNeedsPaint,
        );
        ancestor.markNeedsPaint();
        break;
      }
    }
  }

  @override
  void detach() {
    _unsubscribe?.call();
    _unsubscribe = null;
    strip
      ?..slots.remove(this)
      ..markNeedsPaint();
    strip = null;
    super.detach();
  }

  @override
  void performLayout() {
    super.performLayout();
    strip?.markNeedsPaint();
  }
}

class _StripBox extends SingleChildRenderObjectWidget {
  const _StripBox({
    required this.fuse,
    required this.progress,
    required this.expandRight,
    required super.child,
  });
  final bool fuse;
  final Animation<double>? progress;
  final bool expandRight;
  @override
  _Strip createRenderObject(BuildContext context) =>
      _Strip(fuse, progress, expandRight);
  @override
  void updateRenderObject(BuildContext context, _Strip renderObject) {
    if (renderObject.fuse == fuse &&
        renderObject.progress == progress &&
        renderObject.expandRight == expandRight) {
      return;
    }
    renderObject
      ..fuse = fuse
      ..progress = progress
      ..expandRight = expandRight
      ..markNeedsPaint();
  }
}

typedef _Part = ({Rect rect, double lift, prism.LiquidGlassStyle style});

class _Strip extends RenderProxyBox {
  _Strip(this.fuse, this._progress, this.expandRight);
  bool fuse;
  Animation<double>? _progress;
  Animation<double>? get progress => _progress;
  set progress(Animation<double>? value) {
    if (_progress == value) return;
    if (attached) _progress?.removeListener(markNeedsPaint);
    _progress = value;
    if (attached) _progress?.addListener(markNeedsPaint);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _progress?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _progress?.removeListener(markNeedsPaint);
    super.detach();
  }

  bool expandRight;
  final slots = <_Slot>{};
  final _panes = <prism.LiquidGlassPane>[];
  final _group = Object();
  prism.LiquidGlassGoo? _lastShape;
  Offset? _touch;

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is PointerDownEvent || event is PointerMoveEvent) {
      _touch = event.localPosition;
    }
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void dispose() {
    for (final pane in _panes) {
      pane.dispose();
    }
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final parts = <_Part>[
      for (final slot in slots)
        if (slot.attached && slot.hasSize && !slot.size.isEmpty)
          (
            rect: MatrixUtils.transformRect(
              slot.getTransformTo(this),
              prism.ElasticPress.paintBoundsOf(slot),
            ),
            lift: math
                .max(slot.lift, prism.ElasticPress.liftOf(slot))
                .clamp(0.0, 1.0),
            style: slot.style,
          ),
    ]..sort((a, b) => a.rect.left.compareTo(b.rect.left));

    // One circle grows into the field. Its trailing edge pulls away from
    // the close button; this never requires a third, overlapping pane.
    double closeFade = 1;
    final t = progress?.value;
    final closeIndex = expandRight ? 0 : 1;
    if (t != null && parts.length == 2) {
      final i = 1 - closeIndex;
      final field = parts[i];
      final rect = Rect.lerp(parts[closeIndex].rect, field.rect, t)!;
      parts[i] = (rect: rect, lift: field.lift, style: field.style);
      closeFade = ((t - 0.82) / 0.18).clamp(0.0, 1.0);
    }
    final join = fuse && parts.length >= 2 && parts.length <= 6;
    final count = join ? 1 : parts.length;
    while (_panes.length < count) {
      _panes.add(prism.LiquidGlassPane(markNeedsPaint));
    }
    while (_panes.length > count) {
      _panes.removeLast().dispose();
    }
    if (join) {
      _paintJoined(context, offset, parts);
    } else {
      _lastShape = null;
      for (var i = 0; i < parts.length; i++) {
        final p = parts[i];
        final rect = p.rect.shift(offset);
        _panes[i].paint(
          context,
          rect,
          shape: prism.LiquidGlassCorners.circular(rect.shortestSide / 2),
          style: p.style,
          group: _group,
          steadyFrost: true,
          fade: t != null && i == closeIndex ? closeFade : 1,
          hold: t == null || i == closeIndex
              ? rect.inflate(8)
              : t < 1
              ? offset & size
              : null,
          glow: _glow(p, rect.topLeft - offset),
        );
      }
    }
    super.paint(context, offset);
  }

  prism.LiquidGlassGlow _glow(_Part p, Offset origin) => p.lift == 0
      ? prism.LiquidGlassGlow.none
      : prism.LiquidGlassGlow(
          center:
              (_touch != null && p.rect.contains(_touch!)
                  ? _touch!
                  : p.rect.center) -
              origin,
          reach: p.rect.height * 0.707,
          strength: p.lift * 0.16,
        );

  void _paintJoined(PaintingContext context, Offset offset, List<_Part> parts) {
    final bounds = parts
        .map((p) => p.rect)
        .reduce((a, b) => a.expandToInclude(b));
    final pills = [for (final p in parts) p.rect.shift(-bounds.topLeft)];
    // An 8dp gap needs a blend above 16dp to produce a visible neck,
    // including for the dock whose outer shell doesn't grow on press.
    final blends = [
      for (var i = 1; i < parts.length; i++)
        8.0 + 12.0 * math.max(parts[i].lift, parts[i - 1].lift),
    ];
    final shape = _lastShape;
    if (shape == null ||
        !listEquals(shape.pills, pills) ||
        !listEquals(shape.blends, blends)) {
      _lastShape = prism.LiquidGlassGoo(_outline(pills, blends), pills, blends);
    }
    final pressed = parts.reduce((a, b) => b.lift > a.lift ? b : a);
    _panes.single.paint(
      context,
      bounds.shift(offset),
      shape: _lastShape!,
      style: progress != null && expandRight
          ? parts.last.style
          : parts.first.style,
      hold: (offset & size).inflate(8),
      steadyFrost: true,
      glow: _glow(pressed, bounds.topLeft),
    );
  }

  Path _outline(List<Rect> pills, List<double> blends) {
    Path path = Path();
    // Use the public pair outline, only solving a bridge for a close pair.
    for (var i = 0; i < pills.length; i++) {
      final pill = pills[i];
      final radius = Radius.circular(pill.shortestSide / 2);
      if (i > 0) {
        final before = pills[i - 1];
        final blend = blends[i - 1];
        if (pill.left - before.right < blend) {
          final pair = prism.gooPairOutline(
            before,
            before.shortestSide / 2,
            pill,
            blend,
          );
          path = i == 1 ? pair : Path.combine(PathOperation.union, path, pair);
          continue;
        }
      }
      path.addRSuperellipse(RSuperellipse.fromRectAndRadius(pill, radius));
    }
    return path;
  }
}
