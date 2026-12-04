import 'package:flutter/widgets.dart';

/// Moves a glass row and its opacity together. Backdrop hoisting is suspended
/// during motion so the blur is painted in the moving glass layer itself.
class MoyueFloatingGlassMotion extends StatefulWidget {
  const MoyueFloatingGlassMotion({
    required this.visible,
    required this.hiddenOffset,
    required this.duration,
    required this.child,
    super.key,
  });

  final bool visible;
  final Offset hiddenOffset;
  final Duration duration;
  final Widget child;

  static bool canShareBackdropOf(BuildContext context) =>
      !(context
              .dependOnInheritedWidgetOfExactType<_GlassMotionScope>()
              ?.moving ??
          false);

  @override
  State<MoyueFloatingGlassMotion> createState() =>
      _MoyueFloatingGlassMotionState();
}

class _MoyueFloatingGlassMotionState extends State<MoyueFloatingGlassMotion>
    with SingleTickerProviderStateMixin {
  late final _visibility = AnimationController(
    vsync: this,
    value: widget.visible ? 1 : 0,
  )..addStatusListener(_onStatus);

  @override
  void didUpdateWidget(covariant MoyueFloatingGlassMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible == oldWidget.visible &&
        widget.duration == oldWidget.duration) {
      return;
    }
    final target = widget.visible ? 1.0 : 0.0;
    if (widget.duration == Duration.zero) {
      _visibility.value = target;
    } else {
      _visibility.animateTo(
        target,
        duration: widget.duration,
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed ||
        status == AnimationStatus.dismissed) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _visibility.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !widget.visible,
    child: SlideTransition(
      position: _visibility.drive(
        Tween(begin: widget.hiddenOffset, end: Offset.zero),
      ),
      child: FadeTransition(
        opacity: _visibility,
        child: _GlassMotionScope(
          moving: _visibility.isAnimating,
          child: widget.child,
        ),
      ),
    ),
  );
}

class _GlassMotionScope extends InheritedWidget {
  const _GlassMotionScope({required this.moving, required super.child});

  final bool moving;

  @override
  bool updateShouldNotify(_GlassMotionScope oldWidget) =>
      moving != oldWidget.moving;
}
