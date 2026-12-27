import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

/// Opens a `prism_ui` anchored [prism.PopupMenu] aligned to [anchorKey].
///
/// In standard mode, inherits the enclosing [MoyuePrismHost] Liquid Glass
/// refraction, continuous superellipse rim, spring opening, and native inline
/// submenus (`subItems`). In Ink Mode or Reduce Motion, disables glass blur and
/// transitions instantaneously with zero duration.
Future<void> showMoyuePrismPopupMenu(
  BuildContext context, {
  required GlobalKey anchorKey,
  required List<prism.PopupMenuItem> items,
  Key? menuKey,
  prism.PopupPlacement placement = prism.PopupPlacement.overAnchorEnd,
  int? maxVisibleItems,
}) {
  final navigator = Navigator.of(context, rootNavigator: false);
  final inkMode = MoyueMotion.isInkModeOf(context);
  final reduced = inkMode || moyueReduceMotionOf(context);

  Rect? resolveAnchor() {
    final renderBox =
        anchorKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.attached || !renderBox.hasSize) {
      return null;
    }
    final navigatorBox = navigator.context.findRenderObject() as RenderBox?;
    final origin = renderBox.localToGlobal(
      Offset.zero,
      ancestor: navigatorBox,
    );
    return origin & renderBox.size;
  }

  return navigator.push<void>(
    _MoyueAnchoredPopupMenuRoute(
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      anchorOf: resolveAnchor,
      placement: placement,
      inkMode: inkMode,
      reduced: reduced,
      builder: (_) => prism.PopupMenu(
        key: menuKey,
        maxVisibleItems: maxVisibleItems,
        items: items,
      ),
    ),
  );
}

class _MoyueAnchoredPopupMenuRoute extends prism.AnchoredPopupRoute<void> {
  _MoyueAnchoredPopupMenuRoute({
    required super.builder,
    required super.anchorOf,
    required super.barrierLabel,
    required super.placement,
    required this.inkMode,
    required this.reduced,
  });

  final bool inkMode;
  final bool reduced;

  @override
  Duration get transitionDuration =>
      reduced ? Duration.zero : super.transitionDuration;

  @override
  Duration get reverseTransitionDuration =>
      reduced ? Duration.zero : super.reverseTransitionDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    if (!inkMode) {
      return super.buildPage(context, animation, secondaryAnimation);
    }
    return prism.LiquidGlassScope(
      enabled: false,
      child: Builder(
        builder: (inner) =>
            super.buildPage(inner, animation, secondaryAnimation),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (!inkMode) {
      return super.buildTransitions(context, animation, secondaryAnimation, child);
    }
    return prism.LiquidGlassScope(
      enabled: false,
      child: Builder(
        builder: (inner) =>
            super.buildTransitions(inner, animation, secondaryAnimation, child),
      ),
    );
  }
}
