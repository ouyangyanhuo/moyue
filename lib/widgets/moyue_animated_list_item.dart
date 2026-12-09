import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';

/// Tracks scroll-invariant vertical positions of list items across order
/// changes (search filtering, insertion, deletion, move, re-sort) so surviving
/// items animate smoothly via `Transform.translate` without triggering layout
/// reflow or false triggers during normal scrolling.
class MoyueListReorderTracker {
  final Map<Object, double> _positions = <Object, double>{};
  List<Object> _lastOrder = const <Object>[];
  Set<Object> _previousIds = const <Object>{};
  int _generation = 0;

  int get generation => _generation;

  /// Call during build with the ordered list of visible item IDs.
  /// Increments [generation] only when the item set or ordering changes.
  void syncOrder(List<Object> ids) {
    if (_listEquals(_lastOrder, ids)) return;
    if (_lastOrder.isNotEmpty) {
      _previousIds = _lastOrder.toSet();
      _generation++;
    }
    _lastOrder = List<Object>.of(ids, growable: false);
    final active = ids.toSet();
    _positions.removeWhere((key, _) => !active.contains(key));
  }

  bool isNewlyInserted(Object id, int generation) =>
      generation > 0 && !_previousIds.contains(id);

  double? previousPosition(Object id) => _positions[id];

  void recordPosition(Object id, double contentY) {
    _positions[id] = contentY;
  }

  static bool _listEquals(List<Object> a, List<Object> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// FLIP-based vertical reorder & enter animator for SliverList / ListView rows.
///
/// Uses only `Transform.translate` and `Opacity` — never animates height or
/// margins — and ignores pure scroll movement by tracking content-space Y.
class MoyueAnimatedListItem extends StatefulWidget {
  const MoyueAnimatedListItem({
    required this.itemId,
    required this.tracker,
    required this.child,
    super.key,
  });

  final Object itemId;
  final MoyueListReorderTracker tracker;
  final Widget child;

  @override
  State<MoyueAnimatedListItem> createState() => _MoyueAnimatedListItemState();
}

class _MoyueAnimatedListItemState extends State<MoyueAnimatedListItem>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  double _startOffsetY = 0;
  bool _fadeIn = false;
  int _seenGeneration = 0;
  bool _measurementScheduled = false;

  AnimationController _ensureController({double initialValue = 1}) {
    final existing = _controller;
    if (existing != null) return existing;
    final created = AnimationController(vsync: this, value: initialValue)
      ..addStatusListener(_onAnimationStatus);
    _controller = created;
    return created;
  }

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) {
      setState(() {
        _startOffsetY = 0;
        _fadeIn = false;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _seenGeneration = widget.tracker.generation;
    _fadeIn = widget.tracker.isNewlyInserted(widget.itemId, _seenGeneration);
    if (_fadeIn) {
      _ensureController(initialValue: 0);
    }
    _scheduleMeasure(allowAnimate: _fadeIn);
  }

  @override
  void didUpdateWidget(covariant MoyueAnimatedListItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextGen = widget.tracker.generation;
    if (oldWidget.itemId != widget.itemId) {
      _seenGeneration = nextGen;
      _fadeIn = false;
      _startOffsetY = 0;
      _controller?.value = 1;
      _scheduleMeasure(allowAnimate: false);
      return;
    }
    if (nextGen != _seenGeneration) {
      _seenGeneration = nextGen;
      _scheduleMeasure(allowAnimate: true);
    }
  }

  void _scheduleMeasure({required bool allowAnimate}) {
    if (_measurementScheduled) return;
    _measurementScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measurementScheduled = false;
      if (!mounted) return;
      final inkMode = MoyueMotion.isInkModeOf(context);
      if (inkMode) {
        if (_controller != null) {
          _startOffsetY = 0;
          _fadeIn = false;
          _controller!.value = 1;
        }
        return;
      }
      final currentY = _measureContentY();
      if (currentY == null) return;
      final previousY = widget.tracker.previousPosition(widget.itemId);
      widget.tracker.recordPosition(widget.itemId, currentY);

      if (!allowAnimate) {
        final controller = _controller;
        if (controller != null && !controller.isAnimating) {
          controller.value = 1;
        }
        return;
      }

      final reduced = moyueReduceMotionOf(context);

      if (previousY != null) {
        final delta = previousY - currentY;
        if (delta.abs() > 1.5 && delta.abs() < 900) {
          final controller = _ensureController();
          if (reduced) {
            _startOffsetY = 0;
            _fadeIn = true;
            controller.duration = MoyueMotion.reducedFade;
          } else {
            // Preserve current visual offset when interrupted mid-flight.
            final currentVisual = _currentTranslateY();
            _startOffsetY = (delta + currentVisual).clamp(-900.0, 900.0);
            _fadeIn = false;
            controller.duration = MoyueMotion.duration(
              context,
              const Duration(milliseconds: 300),
            );
          }
          setState(() {});
          controller.forward(from: 0);
          return;
        }
      }

      if (_fadeIn) {
        final controller = _ensureController(initialValue: 0);
        _startOffsetY = reduced ? 0 : 10;
        controller.duration = reduced
            ? MoyueMotion.reducedFade
            : MoyueMotion.duration(context, const Duration(milliseconds: 240));
        setState(() {});
        controller.forward(from: 0);
      }
    });
  }

  double? _measureContentY() {
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return null;
    final scrollable = Scrollable.maybeOf(context);
    final scrollPixels =
        scrollable != null && scrollable.position.hasPixels
        ? scrollable.position.pixels
        : 0.0;
    final viewport = RenderAbstractViewport.maybeOf(renderObject);
    if (viewport != null) {
      final offset = renderObject.localToGlobal(
        Offset.zero,
        ancestor: viewport,
      );
      return offset.dy + scrollPixels;
    }
    return renderObject.localToGlobal(Offset.zero).dy + scrollPixels;
  }

  double _currentTranslateY() {
    final controller = _controller;
    if (controller == null || !controller.isAnimating) return 0;
    final t = MoyueMotion.inPlaceCurve.transform(controller.value);
    return _startOffsetY * (1.0 - t);
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    // Keep a strictly stable widget tree shape (AnimatedBuilder -> Transform ->
    // Opacity -> widget.child) so starting or finishing a FLIP animation never
    // unmounts stateful children such as LongPressDraggable.
    return AnimatedBuilder(
      animation: controller ?? kAlwaysCompleteAnimation,
      child: widget.child,
      builder: (context, child) {
        final active =
            controller != null &&
            (controller.isAnimating || controller.value < 1);
        final t = active
            ? MoyueMotion.inPlaceCurve.transform(controller.value)
            : 1.0;
        final dy = active ? _startOffsetY * (1.0 - t) : 0.0;
        final opacity = active && _fadeIn ? t.clamp(0.0, 1.0) : 1.0;
        return Transform.translate(
          offset: Offset(0, dy),
          child: Opacity(
            opacity: opacity,
            alwaysIncludeSemantics: true,
            child: child,
          ),
        );
      },
    );
  }
}
