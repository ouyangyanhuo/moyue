import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';

/// Describes why a list order changed so [MoyueAnimatedListItem] can pick the
/// appropriate choreographed motion.
enum MoyueListChangeKind {
  /// First transition from loading/empty into populated content.
  initial,

  /// Structural change: import, create, delete, move, or manual reorder.
  mutation,

  /// Live search / filter query update.
  filter,
}

/// Tracks scroll-invariant 2D content-space positions and batch choreography
/// roles across list & grid updates (`SliverList` and `SliverGrid`).
///
/// Coordinates a two-phase spatial motion on insertion:
/// - Phase 1 (0ms -> 280ms): surviving items glide smoothly along their true
///   2D vector `(dx, dy)` to clear space.
/// - Phase 2 (90ms delay -> 260ms): newly inserted items slide cleanly from
///   the side into the opened slot (with a 32ms micro-cascade for batches).
class MoyueListReorderTracker {
  final Map<Object, Offset> _positions = <Object, Offset>{};
  List<Object> _lastOrder = const <Object>[];
  Set<Object> _previousIds = const <Object>{};
  Map<Object, int> _insertRanks = const <Object, int>{};
  bool _hasSyncedOnce = false;
  bool _hasDisplacedInBatch = false;
  MoyueListChangeKind _lastKind = MoyueListChangeKind.mutation;
  int _generation = 0;
  int _activeAnimations = 0;

  /// True while any tracked [MoyueAnimatedListItem] is actively running a
  /// compositor transition, allowing callers to defer non-urgent text/cover
  /// backfills until the entrance wave settles.
  final ValueNotifier<bool> animating = ValueNotifier<bool>(false);

  int get generation => _generation;
  MoyueListChangeKind get lastKind => _lastKind;
  bool get hasDisplacedInBatch => _hasDisplacedInBatch;

  void _markAnimationStarted() {
    _activeAnimations++;
    if (_activeAnimations == 1 && !animating.value) {
      animating.value = true;
    }
  }

  void _markAnimationStopped() {
    if (_activeAnimations > 0) _activeAnimations--;
    if (_activeAnimations == 0 && animating.value) {
      animating.value = false;
    }
  }

  /// Call during build with the ordered list of visible item IDs.
  /// Increments [generation] only when the item set or ordering changes.
  void syncOrder(
    List<Object> ids, {
    MoyueListChangeKind kind = MoyueListChangeKind.mutation,
  }) {
    if (!_hasSyncedOnce) {
      _hasSyncedOnce = true;
      if (ids.isEmpty) {
        _lastOrder = const <Object>[];
        _previousIds = const <Object>{};
        _insertRanks = const <Object, int>{};
        _hasDisplacedInBatch = false;
        _lastKind = kind;
        return;
      }
      _lastOrder = List<Object>.of(ids, growable: false);
      _lastKind = kind;
      if (kind == MoyueListChangeKind.initial) {
        _previousIds = const <Object>{};
        _insertRanks = <Object, int>{
          for (var i = 0; i < ids.length; i++) ids[i]: i,
        };
        _hasDisplacedInBatch = false;
        _generation = 1;
      } else {
        _previousIds = _lastOrder.toSet();
        _insertRanks = const <Object, int>{};
        _hasDisplacedInBatch = false;
      }
      return;
    }

    if (listEquals(_lastOrder, ids)) return;

    _previousIds = _lastOrder.toSet();
    _lastKind = kind;

    if (ids.isEmpty) {
      _lastOrder = const <Object>[];
      _insertRanks = const <Object, int>{};
      _hasDisplacedInBatch = false;
      _positions.clear();
      _generation++;
      return;
    }

    final oldIndexOf = <Object, int>{
      for (var i = 0; i < _lastOrder.length; i++) _lastOrder[i]: i,
    };
    var hasDisplaced = false;
    final ranks = <Object, int>{};
    var nextRank = 0;
    for (var i = 0; i < ids.length; i++) {
      final id = ids[i];
      if (kind == MoyueListChangeKind.initial || !_previousIds.contains(id)) {
        ranks[id] = nextRank++;
      } else {
        final prevIndex = oldIndexOf[id];
        if (prevIndex != null && prevIndex != i) {
          hasDisplaced = true;
        }
      }
    }

    _insertRanks = ranks;
    _hasDisplacedInBatch =
        kind != MoyueListChangeKind.initial && hasDisplaced;
    _lastOrder = List<Object>.of(ids, growable: false);
    _generation++;

    final active = ids.toSet();
    _positions.removeWhere((key, _) => !active.contains(key));
  }

  /// Resets initial-load history (e.g. after retiring a preview overlay).
  void resetForInitialReveal() {
    _positions.clear();
    _lastOrder = const <Object>[];
    _previousIds = const <Object>{};
    _insertRanks = const <Object, int>{};
    _hasSyncedOnce = false;
    _hasDisplacedInBatch = false;
  }

  bool isNewlyInserted(Object id, int generation) =>
      generation > 0 && _insertRanks.containsKey(id);

  int? insertRankOf(Object id) => _insertRanks[id];

  Offset? previousPosition(Object id) => _positions[id];

  void recordPosition(Object id, Offset contentOffset) {
    _positions[id] = contentOffset;
  }

  void dispose() {
    animating.dispose();
  }
}

enum _ItemMotionMode { idle, flip, enter, exit }

/// Computes how long a caller should hold exiting rows mounted so the
/// staggered shrink-and-sweep exit wave nearly finishes before atomically
/// removing them and triggering surviving 2D FLIP compaction or empty reveal.
Duration moyueListExitDuration(BuildContext context, int exitingCount) {
  if (exitingCount <= 0 || MoyueMotion.isInkModeOf(context)) {
    return Duration.zero;
  }
  if (moyueReduceMotionOf(context)) {
    return MoyueMotion.reducedFade;
  }
  final cascadeMs = math.min(exitingCount - 1, 4) * 24;
  final totalMs = (200 * 0.85 + cascadeMs).round();
  return MoyueMotion.duration(context, Duration(milliseconds: totalMs));
}

/// Choreographed 2D FLIP, side-entry, and shrink-sweep exit animator for
/// `SliverList` and `SliverGrid` rows.
///
/// Runs 100% on GPU compositor layers (`TransformLayer` + `OpacityLayer`) over
/// a cached [RepaintBoundary] child — zero per-frame widget rebuilds and zero
/// per-frame child repaints during enter, FLIP, or exit transitions — while
/// keeping a strictly fixed widget tree shape so stateful descendants such as
/// `LongPressDraggable` are never unmounted.
class MoyueAnimatedListItem extends StatefulWidget {
  const MoyueAnimatedListItem({
    required this.itemId,
    required this.tracker,
    required this.child,
    this.opacityKey,
    this.slideFromLeft,
    this.exiting = false,
    this.exitRank = 0,
    super.key,
  });

  final Object itemId;
  final MoyueListReorderTracker tracker;
  final Widget child;
  final Key? opacityKey;

  /// Optional override for side-entry direction. When null, mirrors to left in
  /// left-handed mode and enters from right in right-handed mode (matching the
  /// `+` import button side).
  final bool? slideFromLeft;

  /// Triggers the choreographed shrink-and-sweep exit transition while this
  /// row remains temporarily mounted before atomic removal.
  final bool exiting;

  /// Order index among simultaneously exiting items for the 24ms micro-cascade.
  final int exitRank;

  /// Exposes the current compositor translation offset for tests.
  @visibleForTesting
  static Offset debugCurrentOffsetOf(BuildContext itemContext) {
    final render = _findCompositorTransform(itemContext.findRenderObject());
    return render?.currentTransform.offset ?? Offset.zero;
  }

  static RenderMoyueCompositorTransform? _findCompositorTransform(
    RenderObject? root,
  ) {
    if (root == null) return null;
    if (root is RenderMoyueCompositorTransform) return root;
    RenderMoyueCompositorTransform? found;
    root.visitChildren((child) {
      found ??= _findCompositorTransform(child);
    });
    return found;
  }

  @override
  State<MoyueAnimatedListItem> createState() => _MoyueAnimatedListItemState();
}

class _MoyueAnimatedListItemState extends State<MoyueAnimatedListItem>
    with SingleTickerProviderStateMixin {
  static const int _maxInitialStaggerItems = 8;
  static const int _initialStaggerStepMs = 24;
  static const int _initialDurationMs = 260;
  static const int _flipDurationMs = 280;
  static const int _insertClearanceDelayMs = 90;
  static const int _insertCascadeStepMs = 32;
  static const int _maxInsertCascadeItems = 5;
  static const int _insertDurationMs = 260;
  static const int _exitDurationMs = 200;
  static const int _exitCascadeStepMs = 24;
  static const int _maxExitCascadeItems = 5;
  static const double _exitSweepDistance = 24.0;
  static const double _exitEndScale = 0.93;
  static const int _filterEnterDurationMs = 180;
  static const double _sideSlideDistance = 30.0;
  static const Curve _enterCurve = Cubic(0.2, 0.9, 0.25, 1.0);
  static const Curve _exitCurve = Cubic(0.32, 0.0, 0.67, 0.0);

  AnimationController? _controller;
  Animation<double> _opacityAnimation = kAlwaysCompleteAnimation;
  _ItemMotionMode _mode = _ItemMotionMode.idle;
  Offset _startOffset = Offset.zero;
  double _startScale = 1.0;
  Offset _endOffset = Offset.zero;
  double _endScale = 1.0;
  bool _animateOpacity = false;
  double _delayFraction = 0.0;
  Curve _curve = MoyueMotion.inPlaceCurve;
  int _seenGeneration = 0;
  MoyueListChangeKind _enterKind = MoyueListChangeKind.mutation;
  int _insertRank = 0;
  bool _waitForDisplacement = false;
  bool _initializedDependencies = false;
  bool _measurementScheduled = false;
  bool _countedAsAnimating = false;

  AnimationController _ensureController({double initialValue = 1}) {
    final existing = _controller;
    if (existing != null) return existing;
    final created = AnimationController(vsync: this, value: initialValue)
      ..addStatusListener(_onAnimationStatus);
    _controller = created;
    _opacityAnimation = _DerivedOpacityAnimation(created, _evaluateOpacity);
    return created;
  }

  void _setAnimatingFlag(bool active) {
    if (_countedAsAnimating == active) return;
    _countedAsAnimating = active;
    if (active) {
      widget.tracker._markAnimationStarted();
    } else {
      widget.tracker._markAnimationStopped();
    }
  }

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) {
      _setAnimatingFlag(false);
      // Keep exited items hidden until the parent atomically unmounts them.
      if (_mode == _ItemMotionMode.exit) return;
      _mode = _ItemMotionMode.idle;
      _startOffset = Offset.zero;
      _startScale = 1.0;
      _animateOpacity = false;
      _delayFraction = 0.0;
    }
  }

  @override
  void initState() {
    super.initState();
    _seenGeneration = widget.tracker.generation;
    if (widget.tracker.isNewlyInserted(widget.itemId, _seenGeneration)) {
      _mode = _ItemMotionMode.enter;
      _enterKind = widget.tracker.lastKind;
      _insertRank = widget.tracker.insertRankOf(widget.itemId) ?? 0;
      _waitForDisplacement = widget.tracker.hasDisplacedInBatch;
      _animateOpacity = true;
      _ensureController(initialValue: 0);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initializedDependencies) return;
    _initializedDependencies = true;
    if (widget.exiting) {
      _startExitAnimation();
      return;
    }
    if (_mode == _ItemMotionMode.enter) {
      _startEnterAnimation();
      _scheduleMeasure(allowAnimate: false);
    } else {
      // Surviving items may be recreated at a new index when a parent builder
      // lacks findChildIndexCallback; animate from their previously recorded
      // 2D content position when the tracker has an active order change.
      final shouldFlipOnRemount =
          _seenGeneration > 0 &&
          widget.tracker.previousPosition(widget.itemId) != null;
      _scheduleMeasure(allowAnimate: shouldFlipOnRemount);
    }
  }

  void _startExitAnimation() {
    final inkMode = MoyueMotion.isInkModeOf(context);
    if (inkMode) {
      _setAnimatingFlag(false);
      _mode = _ItemMotionMode.idle;
      _endOffset = Offset.zero;
      _endScale = 1.0;
      _animateOpacity = false;
      _delayFraction = 0.0;
      _controller?.value = 1;
      return;
    }

    final reduced = moyueReduceMotionOf(context);
    final hadController = _controller != null;
    final controller = _ensureController(initialValue: 0);
    _mode = _ItemMotionMode.exit;
    _animateOpacity = true;
    _setAnimatingFlag(true);

    if (reduced) {
      _endOffset = Offset.zero;
      _endScale = 1.0;
      _delayFraction = 0.0;
      _curve = Curves.easeOut;
      controller.duration = MoyueMotion.reducedFade;
      if (!hadController) setState(() {});
      controller.forward(from: 0);
      return;
    }

    final delayMs =
        math.min(widget.exitRank, _maxExitCascadeItems - 1) *
        _exitCascadeStepMs;
    final totalMs = delayMs + _exitDurationMs;
    final sweepRight =
        widget.slideFromLeft ??
        DisplayPreferencesScope.isLeftHandedOf(context);
    _endOffset = Offset(
      sweepRight ? _exitSweepDistance : -_exitSweepDistance,
      0,
    );
    _endScale = _exitEndScale;
    _delayFraction = totalMs <= 0 ? 0.0 : (delayMs / totalMs).clamp(0.0, 0.92);
    _curve = _exitCurve;
    controller.duration = MoyueMotion.duration(
      context,
      Duration(milliseconds: totalMs),
    );
    if (!hadController) setState(() {});
    controller.forward(from: 0);
  }

  void _startEnterAnimation() {
    final inkMode = MoyueMotion.isInkModeOf(context);
    if (inkMode) {
      _setAnimatingFlag(false);
      _mode = _ItemMotionMode.idle;
      _startOffset = Offset.zero;
      _startScale = 1.0;
      _animateOpacity = false;
      _delayFraction = 0.0;
      _controller?.value = 1;
      return;
    }

    final reduced = moyueReduceMotionOf(context);
    final controller = _ensureController(initialValue: 0);
    _setAnimatingFlag(true);

    if (reduced) {
      _startOffset = Offset.zero;
      _startScale = 1.0;
      _animateOpacity = true;
      _delayFraction = 0.0;
      _curve = Curves.easeOut;
      controller.duration = MoyueMotion.reducedFade;
      controller.forward(from: 0);
      return;
    }

    final int delayMs;
    final int activeMs;
    switch (_enterKind) {
      case MoyueListChangeKind.initial:
        delayMs =
            math.min(_insertRank, _maxInitialStaggerItems - 1) *
            _initialStaggerStepMs;
        activeMs = _initialDurationMs;
        _startOffset = const Offset(0, 12);
        _startScale = 1.0;
        _curve = MoyueMotion.inPlaceCurve;
      case MoyueListChangeKind.filter:
        delayMs = 0;
        activeMs = _filterEnterDurationMs;
        _startOffset = Offset.zero;
        _startScale = 0.985;
        _curve = MoyueMotion.inPlaceCurve;
      case MoyueListChangeKind.mutation:
        final baseDelay = _waitForDisplacement ? _insertClearanceDelayMs : 0;
        final cascade =
            math.min(_insertRank, _maxInsertCascadeItems - 1) *
            _insertCascadeStepMs;
        delayMs = baseDelay + cascade;
        activeMs = _insertDurationMs;
        final fromLeft =
            widget.slideFromLeft ??
            DisplayPreferencesScope.isLeftHandedOf(context);
        _startOffset = Offset(
          fromLeft ? -_sideSlideDistance : _sideSlideDistance,
          0,
        );
        _startScale = 0.96;
        _curve = _enterCurve;
    }

    final totalMs = delayMs + activeMs;
    _delayFraction = totalMs <= 0 ? 0.0 : (delayMs / totalMs).clamp(0.0, 0.92);
    _animateOpacity = true;
    controller.duration = MoyueMotion.duration(
      context,
      Duration(milliseconds: totalMs),
    );
    controller.forward(from: 0);
  }

  @override
  void didUpdateWidget(covariant MoyueAnimatedListItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextGen = widget.tracker.generation;
    if (oldWidget.itemId != widget.itemId) {
      _setAnimatingFlag(false);
      _seenGeneration = nextGen;
      _mode = _ItemMotionMode.idle;
      _startOffset = Offset.zero;
      _startScale = 1.0;
      _endOffset = Offset.zero;
      _endScale = 1.0;
      _animateOpacity = false;
      _delayFraction = 0.0;
      _controller?.value = 1;
      if (widget.exiting) {
        _startExitAnimation();
      } else {
        _scheduleMeasure(allowAnimate: false);
      }
      return;
    }
    if (!oldWidget.exiting && widget.exiting) {
      _startExitAnimation();
      return;
    }
    if (oldWidget.exiting && !widget.exiting) {
      _setAnimatingFlag(false);
      _mode = _ItemMotionMode.idle;
      _startOffset = Offset.zero;
      _startScale = 1.0;
      _endOffset = Offset.zero;
      _endScale = 1.0;
      _animateOpacity = false;
      _delayFraction = 0.0;
      _controller?.value = 1;
      _seenGeneration = nextGen;
      _scheduleMeasure(allowAnimate: false);
      return;
    }
    if (widget.exiting) return;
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
          _setAnimatingFlag(false);
          _mode = _ItemMotionMode.idle;
          _startOffset = Offset.zero;
          _startScale = 1.0;
          _animateOpacity = false;
          _delayFraction = 0.0;
          _controller!.value = 1;
        }
        return;
      }
      final currentPos = _measureContentOffset();
      if (currentPos == null) return;
      final previousPos = widget.tracker.previousPosition(widget.itemId);
      widget.tracker.recordPosition(widget.itemId, currentPos);

      if (!allowAnimate) {
        return;
      }

      if (previousPos != null) {
        final delta = previousPos - currentPos;
        final dist = delta.distance;
        if (dist > 1.5 && dist < 1200) {
          final reduced = moyueReduceMotionOf(context);
          final hadController = _controller != null;
          final controller = _ensureController();
          _mode = _ItemMotionMode.flip;
          _delayFraction = 0.0;
          _startScale = 1.0;
          _setAnimatingFlag(true);
          if (reduced) {
            _startOffset = Offset.zero;
            _animateOpacity = true;
            _curve = Curves.easeOut;
            controller.duration = MoyueMotion.reducedFade;
          } else {
            // Preserve current visual offset if interrupted mid-flight.
            final currentVisual = _currentTranslateOffset();
            _startOffset = Offset(
              (delta.dx + currentVisual.dx).clamp(-1200.0, 1200.0),
              (delta.dy + currentVisual.dy).clamp(-1200.0, 1200.0),
            );
            _animateOpacity = false;
            _curve = MoyueMotion.inPlaceCurve;
            controller.duration = MoyueMotion.duration(
              context,
              const Duration(milliseconds: _flipDurationMs),
            );
          }
          if (!hadController) setState(() {});
          controller.forward(from: 0);
        }
      }
    });
  }

  Offset? _measureContentOffset() {
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return null;
    final scrollable = Scrollable.maybeOf(context);
    final scrollPixels =
        scrollable != null && scrollable.position.hasPixels
        ? scrollable.position.pixels
        : 0.0;
    final viewport = RenderAbstractViewport.maybeOf(renderObject);
    final origin = viewport != null
        ? renderObject.localToGlobal(Offset.zero, ancestor: viewport)
        : renderObject.localToGlobal(Offset.zero);
    return Offset(origin.dx, origin.dy + scrollPixels);
  }

  double _curvedProgress(double value) {
    if (_delayFraction <= 0.0) {
      return _curve.transform(value.clamp(0.0, 1.0));
    }
    if (value <= _delayFraction) return 0.0;
    final local = ((value - _delayFraction) / (1.0 - _delayFraction)).clamp(
      0.0,
      1.0,
    );
    return _curve.transform(local);
  }

  double _evaluateOpacity(double parentValue) {
    final controller = _controller;
    if (controller == null) return 1.0;
    if (_mode == _ItemMotionMode.exit) {
      return (1.0 - _curvedProgress(parentValue)).clamp(0.0, 1.0);
    }
    final active =
        _mode != _ItemMotionMode.idle ||
        controller.isAnimating ||
        parentValue < 1.0;
    if (!active || !_animateOpacity) return 1.0;
    return _curvedProgress(parentValue).clamp(0.0, 1.0);
  }

  ({Offset offset, double scale}) _evaluateTransform() {
    final controller = _controller;
    if (controller == null) {
      return const (offset: Offset.zero, scale: 1.0);
    }
    if (_mode == _ItemMotionMode.exit) {
      final t = _curvedProgress(controller.value);
      return (offset: _endOffset * t, scale: 1.0 + (_endScale - 1.0) * t);
    }
    final active =
        _mode != _ItemMotionMode.idle ||
        controller.isAnimating ||
        controller.value < 1.0;
    if (!active) {
      return const (offset: Offset.zero, scale: 1.0);
    }
    final t = _curvedProgress(controller.value);
    return (
      offset: _startOffset * (1.0 - t),
      scale: _startScale + (1.0 - _startScale) * t,
    );
  }

  Offset _currentTranslateOffset() {
    final controller = _controller;
    if (controller == null || !controller.isAnimating) return Offset.zero;
    final t = _curvedProgress(controller.value);
    return _startOffset * (1.0 - t);
  }

  @override
  void dispose() {
    _setAnimatingFlag(false);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Outer SizedBox anchors context.findRenderObject() outside compositor
    // transforms so 2D FLIP always measures true layout coordinates.
    // Inner _MoyueCompositorTransform + FadeTransition + RepaintBoundary run
    // 100% on GPU compositor layers with zero per-frame widget rebuilds and
    // zero per-frame child repaints.
    return SizedBox(
      child: MoyueCompositorTransform(
        listenable: _controller ?? kAlwaysCompleteAnimation,
        resolve: _evaluateTransform,
        child: FadeTransition(
          key: widget.opacityKey,
          opacity: _opacityAnimation,
          alwaysIncludeSemantics: true,
          child: RepaintBoundary(child: widget.child),
        ),
      ),
    );
  }
}

class _DerivedOpacityAnimation extends Animation<double>
    with AnimationWithParentMixin<double> {
  _DerivedOpacityAnimation(this.parent, this._evaluate);

  @override
  final Animation<double> parent;
  final double Function(double value) _evaluate;

  @override
  double get value => _evaluate(parent.value);
}

/// Pure GPU compositor transform (`LayerHandle<TransformLayer>`) driven by a
/// [Listenable], performing translate + centered scale with zero per-frame
/// widget rebuilds.
class MoyueCompositorTransform extends SingleChildRenderObjectWidget {
  const MoyueCompositorTransform({
    required this.listenable,
    required this.resolve,
    this.alwaysComposite = true,
    required super.child,
    super.key,
  });

  final Listenable listenable;
  final ({Offset offset, double scale}) Function() resolve;
  final bool alwaysComposite;

  @override
  RenderMoyueCompositorTransform createRenderObject(BuildContext context) =>
      RenderMoyueCompositorTransform(listenable, resolve, alwaysComposite);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderMoyueCompositorTransform renderObject,
  ) {
    renderObject
      ..listenable = listenable
      ..resolve = resolve
      ..alwaysComposite = alwaysComposite;
  }
}

class RenderMoyueCompositorTransform extends RenderProxyBox {
  RenderMoyueCompositorTransform(
    this._listenable,
    this._resolve, [
    this._alwaysComposite = true,
  ]);

  final LayerHandle<TransformLayer> _transformLayer =
      LayerHandle<TransformLayer>();

  Listenable _listenable;
  set listenable(Listenable value) {
    if (identical(_listenable, value)) return;
    if (attached) {
      _listenable.removeListener(markNeedsPaint);
      value.addListener(markNeedsPaint);
    }
    _listenable = value;
    markNeedsPaint();
  }

  ({Offset offset, double scale}) Function() _resolve;
  set resolve(({Offset offset, double scale}) Function() value) {
    _resolve = value;
    markNeedsPaint();
  }

  bool _alwaysComposite;
  set alwaysComposite(bool value) {
    if (_alwaysComposite == value) return;
    _alwaysComposite = value;
    markNeedsCompositingBitsUpdate();
  }

  ({Offset offset, double scale}) get currentTransform => _resolve();

  @override
  bool get alwaysNeedsCompositing => _alwaysComposite && child != null;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _listenable.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _listenable.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void dispose() {
    _transformLayer.layer = null;
    super.dispose();
  }

  Matrix4? _buildMatrix(({Offset offset, double scale}) state) {
    final dx = state.offset.dx;
    final dy = state.offset.dy;
    final scale = state.scale;
    if (dx == 0.0 && dy == 0.0 && scale == 1.0) return null;
    final matrix = Matrix4.identity();
    if (dx != 0.0 || dy != 0.0) {
      matrix.translateByDouble(dx, dy, 0.0, 1.0);
    }
    if (scale != 1.0) {
      final cx = size.width * 0.5;
      final cy = size.height * 0.5;
      matrix
        ..translateByDouble(cx, cy, 0.0, 1.0)
        ..scaleByDouble(scale, scale, 1.0, 1.0)
        ..translateByDouble(-cx, -cy, 0.0, 1.0);
    }
    return matrix;
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final matrix = _buildMatrix(_resolve());
    if (matrix == null) return super.hitTest(result, position: position);
    return result.addWithPaintTransform(
      transform: matrix,
      position: position,
      hitTest: (BoxHitTestResult result, Offset position) =>
          super.hitTest(result, position: position),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final matrix = _buildMatrix(_resolve());
    if (matrix != null) {
      transform.multiply(matrix);
    }
    super.applyPaintTransform(child, transform);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    final matrix = _buildMatrix(_resolve());
    if (matrix == null) {
      _transformLayer.layer = null;
      context.paintChild(child!, offset);
      return;
    }
    _transformLayer.layer = context.pushTransform(
      needsCompositing,
      offset,
      matrix,
      (context, offset) => context.paintChild(child!, offset),
      oldLayer: _transformLayer.layer,
    );
  }
}
