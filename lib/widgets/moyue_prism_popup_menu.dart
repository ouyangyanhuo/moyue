import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

export 'package:prism_ui/icons/icons.dart' show Glyph, Glyphs;

/// Thin-stroke `prism_ui` [Glyph] icons (24x24 grid, 1.8dp stroke) shared by
/// Moyue's anchored [prism.PopupMenu] entries.
abstract final class MoyueMenuGlyphs {
  /// Minimal `Tt` glyph matching FlClash's size submenu icon.
  static const textSize = Glyph([
    GlyphPolyline([
      GlyphVertex(3.5, 6),
      GlyphVertex(14.5, 6),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(9, 6),
      GlyphVertex(9, 19),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(13.5, 11.5),
      GlyphVertex(20.5, 11.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(17, 11.5),
      GlyphVertex(17, 19),
    ], role: GlyphRole.line),
  ]);

  /// Three vertical bars for document statistics.
  static const stats = Glyph([
    GlyphPolyline([
      GlyphVertex(5.5, 19),
      GlyphVertex(5.5, 13),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12, 19),
      GlyphVertex(12, 5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(18.5, 19),
      GlyphVertex(18.5, 9.5),
    ], role: GlyphRole.line),
  ]);

  /// Crisp four-point star for title suggestion.
  static const sparkle = Glyph([
    GlyphPath(
      'M12 3.5C12.8 8.2 15.8 11.2 20.5 12'
      'C15.8 12.8 12.8 15.8 12 20.5'
      'C11.2 15.8 8.2 12.8 3.5 12'
      'C8.2 11.2 11.2 8.2 12 3.5Z',
      role: GlyphRole.line,
    ),
  ]);

  /// Clockwise reload arc for article extraction & library sync.
  static const extract = Glyph([
    GlyphArc(
      12,
      12,
      7.2,
      math.pi * 0.2,
      math.pi * 1.55,
      role: GlyphRole.line,
    ),
    GlyphPolyline([
      GlyphVertex(17.1, 3.6),
      GlyphVertex(17.1, 6.9, 0.4),
      GlyphVertex(13.8, 6.9),
    ], role: GlyphRole.line),
  ]);

  /// Bookmark ribbon for saving to or opening from library.
  static const bookmark = Glyph([
    GlyphPolyline([
      GlyphVertex(6, 4, 2),
      GlyphVertex(18, 4, 2),
      GlyphVertex(18, 20, 0.8),
      GlyphVertex(12, 15.8, 1),
      GlyphVertex(6, 20, 0.8),
    ], closed: true, role: GlyphRole.line),
  ]);

  /// Outward arrow from box for opening in external browser.
  static const openExternal = Glyph([
    GlyphPolyline([
      GlyphVertex(11.5, 5),
      GlyphVertex(5, 5, 2.2),
      GlyphVertex(5, 19, 2.2),
      GlyphVertex(19, 19, 2.2),
      GlyphVertex(19, 12.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(11.5, 12.5),
      GlyphVertex(19.5, 4.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(14.5, 4.5),
      GlyphVertex(19.5, 4.5, 0.4),
      GlyphVertex(19.5, 9.5),
    ], role: GlyphRole.line),
  ]);
}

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
