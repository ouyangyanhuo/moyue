import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

/// Moves a glass row while fading both its panes and content together through
/// [prism.LiquidGlassFade] instead of a raw [FadeTransition].
///
/// Using [prism.LiquidGlassFade] keeps the panes registered with the shared
/// [prism.LiquidGlassHost] capture so refraction and blur never desynchronize
/// during show/hide motion, and pauses internal tickers once dismissed.
class MoyueFloatingGlassMotion extends StatefulWidget {
  const MoyueFloatingGlassMotion({
    required this.visible,
    required this.hiddenOffset,
    required this.duration,
    this.reverseDuration,
    this.onBackdropNeededChanged,
    required this.child,
    super.key,
  });

  final bool visible;
  final Offset hiddenOffset;
  final Duration duration;
  final Duration? reverseDuration;
  final ValueChanged<bool>? onBackdropNeededChanged;
  final Widget child;

  static bool canShareBackdropOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_GlassMotionScope>()
          ?.canShareBackdrop ??
      true;

  @override
  State<MoyueFloatingGlassMotion> createState() =>
      _MoyueFloatingGlassMotionState();
}

class _MoyueFloatingGlassMotionState extends State<MoyueFloatingGlassMotion>
    with SingleTickerProviderStateMixin {
  late final AnimationController _visibility = AnimationController(
    vsync: this,
    value: widget.visible ? 1 : 0,
  )..addStatusListener(_onStatus);

  late final CurvedAnimation _slideCurve = CurvedAnimation(
    parent: _visibility,
    curve: MoyueMotion.continuityCurve,
    reverseCurve: Curves.easeInOutCubic,
  );

  late bool _canShareBackdrop = widget.visible;
  bool _animating = false;
  bool _releaseHold = false;
  Size _extent = Size.zero;

  EdgeInsets get _motionHoldMargin {
    if (!_animating) return EdgeInsets.zero;
    // SlideTransition is relative to the whole row (including safe areas).
    final direction = widget.visible ? -1.0 : 1.0;
    final dx = widget.hiddenOffset.dx * _extent.width * direction;
    final dy = widget.hiddenOffset.dy * _extent.height * direction;
    return EdgeInsets.fromLTRB(
      dx < 0 ? -dx : 0,
      dy < 0 ? -dy : 0,
      dx > 0 ? dx : 0,
      dy > 0 ? dy : 0,
    );
  }

  @override
  void didUpdateWidget(covariant MoyueFloatingGlassMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible == oldWidget.visible &&
        widget.duration == oldWidget.duration &&
        widget.reverseDuration == oldWidget.reverseDuration) {
      return;
    }
    final activeDuration = widget.visible
        ? widget.duration
        : (widget.reverseDuration ?? widget.duration);
    final box = context.findRenderObject();
    if (box is RenderBox && box.hasSize) _extent = box.size;
    if (activeDuration == Duration.zero) {
      _visibility.value = widget.visible ? 1.0 : 0.0;
    } else if (widget.visible) {
      _visibility.animateTo(
        1.0,
        duration: activeDuration,
        curve: Curves.linear,
      );
    } else {
      _visibility.animateBack(
        0.0,
        duration: activeDuration,
        curve: Curves.linear,
      );
    }
  }

  void _onStatus(AnimationStatus status) {
    final nextShare = status != AnimationStatus.dismissed;
    final nextAnimating =
        status == AnimationStatus.forward || status == AnimationStatus.reverse;
    if (nextShare != _canShareBackdrop || nextAnimating != _animating) {
      final shareChanged = nextShare != _canShareBackdrop;
      setState(() {
        _releaseHold = _animating && status == AnimationStatus.completed;
        _canShareBackdrop = nextShare;
        _animating = nextAnimating;
      });
      if (_releaseHold) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _releaseHold) setState(() => _releaseHold = false);
        });
      }
      if (!shareChanged) return;
      final callback = widget.onBackdropNeededChanged;
      if (callback != null) {
        if (SchedulerBinding.instance.schedulerPhase ==
            SchedulerPhase.persistentCallbacks) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _canShareBackdrop == nextShare) {
              widget.onBackdropNeededChanged?.call(nextShare);
            }
          });
        } else {
          callback(nextShare);
        }
      }
    }
  }

  @override
  void dispose() {
    _slideCurve.dispose();
    _visibility.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: IgnorePointer(
        ignoring: !widget.visible,
        child: SlideTransition(
          position: _slideCurve.drive(
            Tween(begin: widget.hiddenOffset, end: Offset.zero),
          ),
          child: prism.LiquidGlassFade(
            opacity: _visibility,
            child: MoyueGlassMotionHold(
              margin: _motionHoldMargin,
              release: _releaseHold,
              child: _GlassMotionScope(
                canShareBackdrop: _canShareBackdrop,
                // Pause internal tickers (e.g. title marquee) once chrome is
                // completely hidden off-screen so immersive reading stays idle.
                child: TickerMode(
                  enabled: _canShareBackdrop,
                  child: widget.child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GlassMotionScope extends InheritedWidget {
  const _GlassMotionScope({
    required this.canShareBackdrop,
    required super.child,
  });

  final bool canShareBackdrop;

  @override
  bool updateShouldNotify(_GlassMotionScope oldWidget) =>
      canShareBackdrop != oldWidget.canShareBackdrop;
}
