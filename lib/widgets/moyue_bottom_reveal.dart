import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/display_preferences.dart';

/// One sheet, one timeline. Rapid enter/leave reverses the current position
/// rather than leaving multiple AnimatedSwitcher children exiting together.
class MoyueBottomReveal extends StatefulWidget {
  const MoyueBottomReveal({
    required this.visible,
    required this.child,
    super.key,
  });
  final bool visible;
  final Widget child;

  @override
  State<MoyueBottomReveal> createState() => _MoyueBottomRevealState();
}

class _MoyueBottomRevealState extends State<MoyueBottomReveal>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this);
  late final _position = Tween<Offset>(
    begin: const Offset(0, 1),
    end: Offset.zero,
  ).animate(_controller.drive(CurveTween(curve: Curves.easeOutCubic)));
  bool _disabled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disabled = moyueReduceMotionOf(context);
    _controller.duration = moyueMotionDuration(
      context,
      const Duration(milliseconds: 300),
    );
    _controller.reverseDuration = moyueMotionDuration(
      context,
      const Duration(milliseconds: 240),
    );
    _update();
  }

  @override
  void didUpdateWidget(covariant MoyueBottomReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible != widget.visible) _update();
  }

  void _update() {
    if (_disabled) {
      _controller.value = widget.visible ? 1 : 0;
    } else if (widget.visible) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !widget.visible,
    child: ClipRect(
      child: AnimatedBuilder(
        animation: _controller,
        child: RepaintBoundary(child: widget.child),
        builder: (context, child) => _controller.isDismissed
            ? const SizedBox.expand()
            : ExcludeSemantics(
                excluding: !widget.visible,
                child: SlideTransition(position: _position, child: child),
              ),
      ),
    ),
  );
}
