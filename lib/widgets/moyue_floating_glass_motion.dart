import 'package:flutter/widgets.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// Moves a glass row while dissolving its blur, tint, and refraction through
/// [GlassMaterializeTransition] (`LiquidGlassSettings.visibility`) instead of
/// an ancestor [FadeTransition].
///
/// An ancestor `OpacityLayer` splits Impeller into a separate render pass that
/// desynchronizes Pass-1 blur and Pass-2 refraction coordinates during motion.
/// Driving `visibility` directly keeps blur sigma and glass geometry locked
/// frame-for-frame with [SlideTransition], and backdrop hoisting is enabled
/// only while fully visible at rest.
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
    if (widget.duration == Duration.zero) {
      _visibility.value = widget.visible ? 1.0 : 0.0;
    } else if (widget.visible) {
      _visibility.animateTo(
        1.0,
        duration: widget.duration,
        curve: Curves.easeOutCubic,
      );
    } else {
      _visibility.animateBack(
        0.0,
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
  Widget build(BuildContext context) {
    final canShareBackdrop = _visibility.status == AnimationStatus.completed;
    return IgnorePointer(
      ignoring: !widget.visible,
      child: SlideTransition(
        position: _visibility.drive(
          Tween(begin: widget.hiddenOffset, end: Offset.zero),
        ),
        child: GlassMaterializeTransition(
          animation: _visibility,
          scaleFrom: 1.0,
          contentSigma: 0.0,
          child: _GlassMotionScope(
            canShareBackdrop: canShareBackdrop,
            child: widget.child,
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
