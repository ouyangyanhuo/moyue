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

  int get generation => _generation;
  MoyueListChangeKind get lastKind => _lastKind;
  bool get hasDisplacedInBatch => _hasDisplacedInBatch;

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
/// Uses only compositor transforms (`Transform.translate`, `Transform.scale`)
/// and `Opacity` inside a fixed widget tree shape so stateful children such as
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

  @override
  State<MoyueAnimatedListItem> createState() => _MoyueAnimatedListItemState();
}

class _MoyueAnimatedListItemState extends State<MoyueAnimatedListItem>
    with SingleTickerProviderStateMixin {
  static const int _maxInitialStaggerItems = 8;
  static const int _initialStaggerStepMs = 34;
  static const int _initialDurationMs = 300;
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
      // Keep exited items hidden until the parent atomically unmounts them.
      if (_mode == _ItemMotionMode.exit) return;
      setState(() {
        _mode = _ItemMotionMode.idle;
        _startOffset = Offset.zero;
        _startScale = 1.0;
        _animateOpacity = false;
        _delayFraction = 0.0;
      });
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
      _mode = _ItemMotionMode.idle;
      _endOffset = Offset.zero;
      _endScale = 1.0;
      _animateOpacity = false;
      _delayFraction = 0.0;
      _controller?.value = 1;
      return;
    }

    final reduced = moyueReduceMotionOf(context);
    final controller = _ensureController(initialValue: 0);
    _mode = _ItemMotionMode.exit;
    _animateOpacity = true;

    if (reduced) {
      _endOffset = Offset.zero;
      _endScale = 1.0;
      _delayFraction = 0.0;
      _curve = Curves.easeOut;
      controller.duration = MoyueMotion.reducedFade;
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
    controller.forward(from: 0);
  }

  void _startEnterAnimation() {
    final inkMode = MoyueMotion.isInkModeOf(context);
    if (inkMode) {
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
          final controller = _ensureController();
          _mode = _ItemMotionMode.flip;
          _delayFraction = 0.0;
          _startScale = 1.0;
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
          setState(() {});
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

  Offset _currentTranslateOffset() {
    final controller = _controller;
    if (controller == null || !controller.isAnimating) return Offset.zero;
    final t = _curvedProgress(controller.value);
    return _startOffset * (1.0 - t);
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    // Outer SizedBox anchors context.findRenderObject() outside internal
    // transforms so 2D FLIP always measures true layout coordinates, while the
    // fixed inner tree never unmounts stateful children like LongPressDraggable.
    return SizedBox(
      child: AnimatedBuilder(
        animation: controller ?? kAlwaysCompleteAnimation,
        child: widget.child,
        builder: (context, child) {
          final isExit = _mode == _ItemMotionMode.exit && controller != null;
          final active =
              controller != null &&
              (_mode != _ItemMotionMode.idle ||
                  controller.isAnimating ||
                  controller.value < 1);
          final Offset offset;
          final double scale;
          final double opacity;
          if (isExit) {
            final t = _curvedProgress(controller.value);
            offset = _endOffset * t;
            scale = 1.0 + (_endScale - 1.0) * t;
            opacity = (1.0 - t).clamp(0.0, 1.0);
          } else {
            final t = active ? _curvedProgress(controller.value) : 1.0;
            offset = active ? _startOffset * (1.0 - t) : Offset.zero;
            scale = active ? _startScale + (1.0 - _startScale) * t : 1.0;
            opacity = active && _animateOpacity ? t.clamp(0.0, 1.0) : 1.0;
          }
          return Transform.translate(
            offset: offset,
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.center,
              child: Opacity(
                key: widget.opacityKey,
                opacity: opacity,
                alwaysIncludeSemantics: true,
                child: child,
              ),
            ),
          );
        },
      ),
    );
  }
}
