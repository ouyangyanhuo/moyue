import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';

/// Imperative suppression handle for [ReaderImmersiveTapSurface] so nested
/// interactive elements (links, images, media players, text selection) can
/// cancel the surrounding immersive chrome toggle without rebuilding widgets.
class ReaderImmersiveTapController {
  bool _suppressNextTap = false;
  bool hasActiveSelection = false;

  void suppressNextTap() {
    _suppressNextTap = true;
  }

  bool consumeSuppression() {
    final suppressed = _suppressNextTap;
    _suppressNextTap = false;
    return suppressed;
  }

  void clearSuppression() {
    _suppressNextTap = false;
  }
}

/// Translucent pointer-level tap surface shared by scrolling readers.
///
/// Tracks single-finger crisp taps (filtering drags, long presses, multi-touch,
/// active text selection, and taps consumed by inner controls) and dispatches
/// either Ink Mode directional page stepping or immersive chrome toggling.
class ReaderImmersiveTapSurface extends StatefulWidget {
  const ReaderImmersiveTapSurface({
    required this.controller,
    required this.onToggleChrome,
    required this.child,
    this.onStepInkPage,
    this.inkPagingEnabled = true,
    this.closeChromeBeforeInkStep = false,
    this.isChromeVisible,
    this.onHideChrome,
    this.inkEdgeZoneRatio = 0.22,
    this.inkBottomNextZoneRatio = 0.75,
    this.inkTopPrevZoneRatio,
    this.maxTapDrift = 10.0,
    this.maxTapDuration = const Duration(milliseconds: 280),
    this.deferToMicrotask = true,
    super.key,
  });

  final ReaderImmersiveTapController controller;
  final VoidCallback onToggleChrome;
  final ValueChanged<int>? onStepInkPage;
  final bool inkPagingEnabled;
  final bool closeChromeBeforeInkStep;
  final bool Function()? isChromeVisible;
  final VoidCallback? onHideChrome;
  final double inkEdgeZoneRatio;
  final double inkBottomNextZoneRatio;
  final double? inkTopPrevZoneRatio;
  final double maxTapDrift;
  final Duration maxTapDuration;
  final bool deferToMicrotask;
  final Widget child;

  @override
  State<ReaderImmersiveTapSurface> createState() =>
      _ReaderImmersiveTapSurfaceState();
}

class _ReaderImmersiveTapSurfaceState extends State<ReaderImmersiveTapSurface> {
  int? _pointerId;
  Offset? _downPosition;
  DateTime? _downAt;
  bool _moved = false;

  void _reset() {
    _pointerId = null;
    _downPosition = null;
    _downAt = null;
    _moved = false;
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_pointerId != null) {
      // Multi-touch cancels single-tap toggle.
      _moved = true;
      return;
    }
    _pointerId = event.pointer;
    _downPosition = event.position;
    _downAt = DateTime.now();
    _moved = false;
    // Inner child Listeners fire before this parent Listener on PointerDown;
    // never clear a suppression already armed by an interactive descendant.
    if (widget.controller.hasActiveSelection) {
      widget.controller.suppressNextTap();
    }
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointerId || _downPosition == null) return;
    if ((event.position - _downPosition!).distance > widget.maxTapDrift) {
      _moved = true;
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _pointerId) return;
    _reset();
    widget.controller.clearSuppression();
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _pointerId) return;
    final downAt = _downAt;
    final moved = _moved;
    final position = event.position;
    _reset();
    if (moved || downAt == null) {
      widget.controller.clearSuppression();
      return;
    }
    if (DateTime.now().difference(downAt) > widget.maxTapDuration) {
      widget.controller.clearSuppression();
      return;
    }
    if (widget.deferToMicrotask) {
      scheduleMicrotask(() => _dispatchTap(position));
    } else {
      _dispatchTap(position);
    }
  }

  void _dispatchTap(Offset position) {
    if (!mounted) return;
    if (widget.controller.consumeSuppression()) {
      return;
    }
    final inkMode = context.isInkMode;
    if (inkMode && widget.inkPagingEnabled && widget.onStepInkPage != null) {
      if (widget.closeChromeBeforeInkStep &&
          (widget.isChromeVisible?.call() ?? false)) {
        widget.onHideChrome?.call();
        return;
      }
      final size = MediaQuery.sizeOf(context);
      final leftHanded = DisplayPreferencesScope.isLeftHandedOf(context);
      final relX = size.width <= 0 ? 0.5 : position.dx / size.width;
      final relY = size.height <= 0 ? 0.5 : position.dy / size.height;
      final edge = widget.inkEdgeZoneRatio;
      final topPrev = widget.inkTopPrevZoneRatio;
      final prevZone = leftHanded
          ? (relX > 1.0 - edge || (topPrev != null && relY < topPrev))
          : (relX < edge || (topPrev != null && relY < topPrev));
      final nextZone = leftHanded
          ? (relX < edge || relY > widget.inkBottomNextZoneRatio)
          : (relX > 1.0 - edge || relY > widget.inkBottomNextZoneRatio);
      if (prevZone) {
        widget.onHideChrome?.call();
        widget.onStepInkPage!(-1);
        return;
      }
      if (nextZone) {
        widget.onHideChrome?.call();
        widget.onStepInkPage!(1);
        return;
      }
    }
    widget.onToggleChrome();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _onPointerDown,
    onPointerMove: _onPointerMove,
    onPointerUp: _onPointerUp,
    onPointerCancel: _onPointerCancel,
    child: widget.child,
  );
}
