import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals, visibleForTesting;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

/// Paint sibling panes before ANY of their icons. A later pane otherwise
/// captures an earlier icon (and every frame of its press animation).
class MoyueGlassStrip extends StatefulWidget {
  const MoyueGlassStrip({
    super.key,
    required this.child,
    this.axis = Axis.horizontal,
    this.searchProgress,
    this.expandRight = false,
    this.experimentOnly = false,
  });

  final Widget child;
  final Axis axis;
  final Animation<double>? searchProgress;
  final bool expandRight;
  final bool experimentOnly;

  static bool contains(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_StripScope>() != null;

  /// Requests the enclosing strip to repaint (for example when a slot toggles
  /// visibility while handing off to an anchored liquid glass popup droplet).
  static void markDirty(BuildContext context) =>
      context.findAncestorRenderObjectOfType<_Strip>()?.markNeedsPaint();

  /// Shared [prism.LiquidGlassGroup] token owned by the enclosing strip.
  ///
  /// Passing this to a descendant [prism.LiquidGlassGroup.shared] keeps a
  /// sliding lens on the same capture level as the strip so continuous bridge
  /// updates never trigger per-frame lens atlas recaptures.
  static Object? groupOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_StripScope>()?.group;

  /// Strip-local outline used by the shader for the connected group owning
  /// [slotContext], or `null` when that slot is currently rendered standalone.
  @visibleForTesting
  static Path? debugOutlineOf(BuildContext slotContext) {
    final strip = slotContext.findAncestorRenderObjectOfType<_Strip>();
    if (strip == null) return null;
    final slot = slotContext.findRenderObject();
    final clusterIndex = slot is _Slot ? strip._slotClusters[slot] : 0;
    if (clusterIndex == null) return null;
    final shape = strip._clusterShapes[clusterIndex];
    final origin = strip._clusterOrigins[clusterIndex];
    if (shape == null) return null;
    return origin == null || origin == Offset.zero
        ? shape.path
        : shape.path.shift(origin);
  }

  @override
  State<MoyueGlassStrip> createState() => _MoyueGlassStripState();
}

class _MoyueGlassStripState extends State<MoyueGlassStrip> {
  final Object _group = Object();

  @override
  Widget build(BuildContext context) {
    final enabled =
        DisplayPreferencesScope.maybeOf(context)?.glassFusion ?? false;
    final fuse = enabled && !moyueReduceMotionOf(context);
    if (widget.experimentOnly && !fuse) return widget.child;
    return RepaintBoundary(
      child: _StripScope(
        group: _group,
        child: _StripBox(
          axis: widget.axis,
          group: _group,
          margin: MoyueGlassMotionHold.of(context),
          fuse: fuse,
          progress: widget.searchProgress,
          expandRight: widget.expandRight,
          // Keep lens layout changes from invalidating the glass below it.
          child: RepaintBoundary(child: widget.child),
        ),
      ),
    );
  }
}

class _StripScope extends InheritedWidget {
  const _StripScope({required this.group, required super.child});
  final Object group;
  @override
  bool updateShouldNotify(_StripScope oldWidget) =>
      !identical(group, oldWidget.group);
}

/// Only the backdrop is collected by the strip. The original widget still
/// owns gestures, semantics, focus and its elastic foreground transform.
class MoyueGlassSlot extends SingleChildRenderObjectWidget {
  const MoyueGlassSlot({
    super.key,
    required this.style,
    this.lift = 0,
    this.panelRadius,
    this.anchors,
    this.anchorX,
    super.child,
  });
  final double lift;

  /// A rounded panel above a row of actions. Keep its own corner radius.
  final double? panelRadius;

  /// Geometry of the action row, independent of the current selection.
  final ({int count, double inset})? anchors;

  /// Local X coordinate of the active lens or thumb driving a vertical bridge.
  final double? anchorX;
  final prism.LiquidGlassStyle style;
  @override
  RenderProxyBox createRenderObject(BuildContext context) =>
      _Slot(style, lift, panelRadius, anchors, anchorX);
  @override
  void updateRenderObject(BuildContext context, RenderProxyBox renderObject) {
    renderObject as _Slot;
    if (renderObject.style != style ||
        renderObject.lift != lift ||
        renderObject.panelRadius != panelRadius ||
        renderObject.anchors != anchors ||
        renderObject.anchorX != anchorX) {
      renderObject.lift = lift;
      renderObject.style = style;
      renderObject.panelRadius = panelRadius;
      renderObject.anchors = anchors;
      renderObject.anchorX = anchorX;
      renderObject.strip?.markNeedsPaint();
    }
  }
}

class _Slot extends RenderProxyBox {
  _Slot(this.style, this.lift, this.panelRadius, this.anchors, this.anchorX);
  double? panelRadius;
  ({int count, double inset})? anchors;
  double? anchorX;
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
    required this.axis,
    required this.group,
    required this.margin,
    required this.fuse,
    required this.progress,
    required this.expandRight,
    required super.child,
  });
  final Axis axis;
  final Object group;
  final EdgeInsets? margin;
  final bool fuse;
  final Animation<double>? progress;
  final bool expandRight;
  @override
  _Strip createRenderObject(BuildContext context) =>
      _Strip(axis, group, fuse, progress, expandRight, margin);
  @override
  void updateRenderObject(BuildContext context, _Strip renderObject) {
    if (renderObject.axis == axis &&
        identical(renderObject.group, group) &&
        renderObject.margin == margin &&
        renderObject.fuse == fuse &&
        renderObject.progress == progress &&
        renderObject.expandRight == expandRight) {
      return;
    }
    renderObject
      ..axis = axis
      ..group = group
      ..margin = margin
      ..fuse = fuse
      ..progress = progress
      ..expandRight = expandRight
      ..markNeedsPaint();
  }
}

typedef _Part = ({
  _Slot slot,
  Rect rect,
  double lift,
  prism.LiquidGlassStyle style,
  double? panelRadius,
  ({int count, double inset})? anchors,
  double? anchorX,
});

class _Strip extends RenderProxyBox {
  _Strip(
    this.axis,
    this.group,
    this.fuse,
    this._progress,
    this.expandRight,
    this.margin,
  );
  Object group;
  EdgeInsets? margin;

  Rect? _hold(Rect rect) => margin?.inflateRect(rect.inflate(8));
  Axis axis;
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

  static const double _maxJoinGap = 24.0;

  bool expandRight;
  final slots = <_Slot>{};
  final _panes = <prism.LiquidGlassPane>[];
  final _clusterShapes = <int, prism.LiquidGlassGoo>{};
  final _clusterOrigins = <int, Offset>{};
  final _slotClusters = <_Slot, int>{};
  Offset? _touch;

  double _gapBetween(Rect before, Rect after) => axis == Axis.horizontal
      ? after.left - before.right
      : after.top - before.bottom;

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

  bool _isSlotHidden(_Slot slot) {
    RenderObject? node = slot.parent;
    while (node != null && !identical(node, this)) {
      if (node is RenderOpacity && node.opacity == 0) return true;
      node = node.parent;
    }
    return false;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final parts =
        <_Part>[
          for (final slot in slots)
            if (slot.attached &&
                slot.hasSize &&
                !slot.size.isEmpty &&
                !_isSlotHidden(slot))
              (
                slot: slot,
                rect: MatrixUtils.transformRect(
                  slot.getTransformTo(this),
                  prism.ElasticPress.paintBoundsOf(slot),
                ),
                lift: math
                    .max(slot.lift, prism.ElasticPress.liftOf(slot))
                    .clamp(0.0, 1.0),
                style: slot.style,
                panelRadius: slot.panelRadius,
                anchors: slot.anchors,
                anchorX: slot.anchorX,
              ),
        ]..sort(
          (a, b) => axis == Axis.horizontal
              ? a.rect.left.compareTo(b.rect.left)
              : a.rect.top.compareTo(b.rect.top),
        );

    // One circle grows into the field. Its trailing edge pulls away from
    // the close button; this never requires a third, overlapping pane.
    double closeFade = 1;
    final t = progress?.value;
    final closeIndex = expandRight ? 0 : 1;
    if (t != null && parts.length == 2) {
      final i = 1 - closeIndex;
      final field = parts[i];
      final rect = Rect.lerp(parts[closeIndex].rect, field.rect, t)!;
      parts[i] = (
        slot: field.slot,
        rect: rect,
        lift: field.lift,
        style: field.style,
        panelRadius: null,
        anchors: null,
        anchorX: null,
      );
      closeFade = ((t - 0.82) / 0.18).clamp(0.0, 1.0);
    }

    // Group adjacent parts into connected clusters so distant controls (e.g.
    // opposite ends of a wide tablet top bar) never allocate a giant single
    // backdrop capture spanning empty screen space.
    final clusters = <List<_Part>>[];
    if (fuse && parts.isNotEmpty) {
      var current = <_Part>[parts.first];
      for (var i = 1; i < parts.length; i++) {
        final prev = current.last;
        final next = parts[i];
        // Keep adjacent glass controls completely separate at rest so idle
        // neighbors (long top-bar titles near back buttons, EPUB's stacked
        // progress card and dock, etc.) never auto-bridge or deform until a
        // finger actively interacts with one of them or a morph animation runs.
        final activePair = t != null || math.max(prev.lift, next.lift) > 0.01;
        final closeEnough =
            t != null ||
            (activePair &&
                _gapBetween(prev.rect, next.rect) <= _maxJoinGap &&
                current.length < 6);
        if (closeEnough) {
          current.add(next);
        } else {
          clusters.add(current);
          current = <_Part>[next];
        }
      }
      clusters.add(current);
    } else {
      for (final part in parts) {
        clusters.add([part]);
      }
    }

    final count = clusters.length;
    while (_panes.length < count) {
      _panes.add(prism.LiquidGlassPane(markNeedsPaint));
    }
    while (_panes.length > count) {
      _panes.removeLast().dispose();
    }
    _clusterShapes.removeWhere((k, _) => k >= count);
    _clusterOrigins.removeWhere((k, _) => k >= count);
    _slotClusters.clear();

    var partCursor = 0;
    for (var c = 0; c < count; c++) {
      final cluster = clusters[c];
      for (final p in cluster) {
        _slotClusters[p.slot] = c;
      }
      if (fuse && cluster.length >= 2) {
        _paintJoinedCluster(c, context, offset, cluster);
      } else {
        _clusterShapes.remove(c);
        _clusterOrigins.remove(c);
        final p = cluster.single;
        final rect = p.rect.shift(offset);
        _panes[c].paint(
          context,
          rect,
          shape: prism.LiquidGlassCorners.circular(
            p.panelRadius ?? rect.shortestSide / 2,
          ),
          style: p.style,
          group: group,
          steadyFrost: true,
          fade: t != null && partCursor == closeIndex ? closeFade : 1,
          hold: t == null || partCursor == closeIndex
              ? _hold(rect)
              : t < 1
              ? offset & size
              : null,
          glow: _glow(p, rect.topLeft - offset),
        );
      }
      partCursor += cluster.length;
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
          reach: p.rect.shortestSide * 0.707,
          strength: p.lift * 0.16,
        );

  void _paintJoinedCluster(
    int index,
    PaintingContext context,
    Offset offset,
    List<_Part> parts,
  ) {
    final bounds = parts
        .map((p) => p.rect)
        .reduce((a, b) => a.expandToInclude(b));
    _clusterOrigins[index] = bounds.topLeft;
    final pills = [for (final p in parts) p.rect.shift(-bounds.topLeft)];
    final panelRadius = axis == Axis.vertical && parts.length == 2
        ? parts.first.panelRadius
        : null;
    final morphing = progress != null;
    final blends = <double>[
      for (var i = 1; i < parts.length; i++)
        panelRadius == null
            ? (morphing
                  ? 24.0
                  : 26.0 *
                        Curves.easeOutCubic.transform(
                          math.max(parts[i].lift, parts[i - 1].lift),
                        ))
            : 0.0,
    ];
    double bridgeBlend = 0.0;
    if (panelRadius != null) {
      final upper = parts.first;
      final lower = parts.last;
      final upperRect = pills.first;
      final lowerRect = pills.last;
      final gap = lowerRect.top - upperRect.bottom;
      final activeLift = math.max(upper.lift, lower.lift).clamp(0.0, 1.0);
      if (gap > 0 && gap <= 16 && activeLift > 0.01) {
        final ease = Curves.easeOutCubic.transform(activeLift);
        final fromLower = lower.lift >= upper.lift;
        final sourcePart = fromLower ? lower : upper;
        final sourceRect = fromLower ? lowerRect : upperRect;
        final cornerGuard = math.max(panelRadius, lowerRect.shortestSide / 2);
        final minX = math.max(upperRect.left, lowerRect.left) + cornerGuard;
        final maxX = math.min(upperRect.right, lowerRect.right) - cornerGuard;
        final rawX = sourcePart.anchorX != null
            ? sourceRect.left + sourcePart.anchorX!
            : sourceRect.center.dx;
        final x = minX <= maxX ? rawX.clamp(minX, maxX) : sourceRect.center.dx;
        final startY = fromLower
            ? lowerRect.top + 1.0
            : upperRect.bottom - 1.0;
        final midY = upperRect.bottom + gap / 2;
        final y = startY + (midY - startY) * ease;
        final radius = 3.5 + (gap / 2 + 1.0) * ease;
        bridgeBlend = _bridgeBlend * ease;
        pills.add(Rect.fromCircle(center: Offset(x, y), radius: radius));
        blends.add(bridgeBlend);
      }
    }
    final shape = _clusterShapes[index];
    if (shape == null ||
        shape.firstRadius != panelRadius ||
        !listEquals(shape.pills, pills) ||
        !listEquals(shape.blends, blends)) {
      _clusterShapes[index] = prism.LiquidGlassGoo(
        panelRadius == null
            ? _outline(pills, blends)
            : _panelOutline(pills, panelRadius, bridgeBlend),
        pills,
        blends,
        firstRadius: panelRadius,
      );
    }
    final pressed = parts.reduce((a, b) => b.lift > a.lift ? b : a);
    _panes[index].paint(
      context,
      bounds.shift(offset),
      shape: _clusterShapes[index]!,
      style: progress != null && expandRight
          ? parts.last.style
          : parts.first.style,
      group: group,
      hold: _hold(progress != null ? offset & size : bounds.shift(offset)),
      steadyFrost: true,
      glow: _glow(pressed, bounds.topLeft),
    );
  }

  Path _panelOutline(List<Rect> pills, double radius, double bridgeBlend) {
    final top = pills.first;
    final bar = pills[1];
    final barRadius = bar.shortestSide / 2;
    var path = Path()
      ..addRSuperellipse(
        RSuperellipse.fromRectAndRadius(top, Radius.circular(radius)),
      )
      ..addRSuperellipse(
        RSuperellipse.fromRectAndRadius(bar, Radius.circular(barRadius)),
      );
    for (final drop in pills.skip(2)) {
      final connector = Path.combine(
        PathOperation.union,
        prism.gooPairOutline(top, radius, drop, bridgeBlend, coarse: true),
        prism.gooPairOutline(bar, barRadius, drop, bridgeBlend, coarse: true),
      );
      path = Path.combine(PathOperation.union, path, connector);
    }
    return path;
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
        if (_gapBetween(before, pill) < blend) {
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

const _bridgeBlend = 12.0;
