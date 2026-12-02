import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';

/// One sheet, one timeline. Rapid enter/leave reverses the current position
/// rather than leaving multiple AnimatedSwitcher children exiting together.
class MoyueBottomReveal extends StatefulWidget {
  const MoyueBottomReveal({
    required this.visible,
    required this.child,
    this.progressNotifier,
    super.key,
  });
  final bool visible;
  final Widget child;
  final ValueNotifier<double>? progressNotifier;

  @override
  State<MoyueBottomReveal> createState() => _MoyueBottomRevealState();
}

class _MoyueBottomRevealState extends State<MoyueBottomReveal>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this);
  late final _position = Tween<Offset>(
    begin: const Offset(0, 1),
    end: Offset.zero,
  ).animate(_controller.drive(CurveTween(curve: MoyueMotion.continuityCurve)));
  bool _disabled = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncProgress);
  }

  void _syncProgress() {
    final notifier = widget.progressNotifier;
    if (notifier == null) return;
    final value = MoyueMotion.continuityCurve.transform(_controller.value);
    if ((notifier.value - value).abs() > 0.002 || value == 0 || value == 1) {
      notifier.value = value;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disabled = moyueReduceMotionOf(context);
    final openBase = MoyueMotion.isDesktopPlatform
        ? const Duration(milliseconds: 200)
        : const Duration(milliseconds: 300);
    final closeBase = MoyueMotion.isDesktopPlatform
        ? const Duration(milliseconds: 160)
        : const Duration(milliseconds: 240);
    _controller.duration = moyueMotionDuration(context, openBase);
    _controller.reverseDuration = moyueMotionDuration(context, closeBase);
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
      _syncProgress();
    } else if (widget.visible) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_syncProgress);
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
