import 'dart:math' as math;
import 'dart:ui' show DisplayFeature, DisplayFeatureType;

import 'package:material_ui/material_ui.dart';

/// Root shell navigation dock posture across phone, portrait wide, and
/// landscape wide (tablet / unfolded foldable) layouts.
enum MoyueDockLayout {
  /// Phone (< 600dp): standard full-width floating bottom dock.
  phoneBottom,

  /// Tablet portrait or foldable portrait (>= 600dp, height >= width):
  /// split-corner bottom dock (296dp dock pill + circular action button on
  /// opposite corners, mirrored in Left-Handed Mode).
  portraitSplitBottom,

  /// Tablet landscape or foldable book posture (>= 600dp, width > height):
  /// slim 60dp left floating vertical dock, releasing full vertical height.
  landscapeVerticalLeft,
}

/// Centralized responsive breakpoints and foldable `DisplayFeature` geometry.
@immutable
class MoyueLayoutMetrics {
  const MoyueLayoutMetrics({
    required this.size,
    required this.verticalHinge,
  });

  static const double wideBreakpoint = 600.0;
  static const double landscapeWideBreakpoint = 840.0;
  static const double minTabletLandscapeHeight = 560.0;
  static const double expandedBreakpoint = 960.0;
  static const double portraitDockPillWidth = 296.0;
  static const double verticalDockWidth = 60.0;
  static const double verticalDockOuterInset = 12.0;
  static const double verticalDockReserve = 78.0;

  /// Maximum horizontal distance from the content center to the left edge of
  /// the vertical dock. Devices under ~13" (<= 1280dp landscape) never hit
  /// this cap and keep the dock pinned to the left edge; larger screens
  /// (> 13" tablets / desktop monitors) keep the dock anchored comfortably
  /// alongside the centered content instead of drifting to the far bezel.
  static const double verticalDockMaxDistanceFromCenter = 668.0;
  static const double modalSheetMaxWidth = 480.0;
  static const double epubSideDrawerWidth = 360.0;

  final Size size;
  final DisplayFeature? verticalHinge;

  factory MoyueLayoutMetrics.of(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final displayFeatures = MediaQuery.displayFeaturesOf(context);
    return MoyueLayoutMetrics(
      size: size,
      verticalHinge: _findVerticalHinge(size, displayFeatures),
    );
  }

  static DisplayFeature? _findVerticalHinge(
    Size size,
    List<DisplayFeature> features,
  ) {
    if (size.width <= 0 || size.height <= 0) return null;
    for (final feature in features) {
      final isFoldOrHinge =
          feature.type == DisplayFeatureType.hinge ||
          feature.type == DisplayFeatureType.fold;
      if (!isFoldOrHinge) continue;
      final bounds = feature.bounds;
      final isVertical =
          bounds.height >= size.height * 0.5 && bounds.height > bounds.width;
      final centerX = bounds.center.dx;
      final nearHorizontalCenter =
          centerX >= size.width * 0.30 && centerX <= size.width * 0.70;
      if (isVertical && nearHorizontalCenter) {
        return feature;
      }
    }
    return null;
  }

  double get width => size.width;
  double get height => size.height;

  bool get isLandscape => width > height;
  bool get isPortraitWide => width >= wideBreakpoint && height >= width;
  bool get isLandscapeWide =>
      (isLandscape &&
          width >= landscapeWideBreakpoint &&
          height >= minTabletLandscapeHeight) ||
      (hasVerticalHinge && isLandscape && width >= 660.0);
  bool get isWide => isPortraitWide || isLandscapeWide;
  bool get isExpanded => isWide && width >= expandedBreakpoint;

  bool get hasVerticalHinge => verticalHinge != null;

  /// Gap reserved across the center seam when rendering two-pane layouts
  /// (EPUB spread, Markdown split editor, RSS master-detail).
  double get centerSeamGap {
    final hinge = verticalHinge;
    if (hinge == null) return 0.0;
    return math.max(hinge.bounds.width + 16.0, 26.0);
  }

  MoyueDockLayout get dockLayout {
    if (isLandscapeWide) return MoyueDockLayout.landscapeVerticalLeft;
    if (isPortraitWide) return MoyueDockLayout.portraitSplitBottom;
    return MoyueDockLayout.phoneBottom;
  }

  /// Whether the screen has enough horizontal space for two side-by-side panes
  /// (EPUB two-page spread, Markdown split preview, RSS master-detail,
  /// Settings dual-pane).
  bool get supportsDualPane =>
      isLandscapeWide || (hasVerticalHinge && width >= 660.0);

  /// Adaptive column count for Library and Folder grids.
  int get libraryColumns {
    if (isExpanded) return 3;
    if (isWide) return 2;
    return 1;
  }

  /// Centered maximum reading column width for single-column prose/documents.
  double get readingMaxWidth {
    if (isExpanded) return 700.0;
    if (isWide) return 660.0;
    return double.infinity;
  }

  /// Unified maximum content width shared by all three root tabs
  /// (Library, Subscriptions, Settings) so switching tabs never shifts
  /// the page title or outer content edges horizontally.
  double get rootTabMaxWidth {
    if (isExpanded) return 1040.0;
    if (isWide) return 780.0;
    return double.infinity;
  }

  /// Centered maximum width for Library and Folder grids.
  double get libraryMaxWidth => rootTabMaxWidth;

  double get singlePaneListMaxWidth => isWide ? 680.0 : double.infinity;

  /// Body inset required on the vertical dock side so root tab content stays
  /// clear of the 60dp dock without pushing centered content off-center on
  /// wide (> 13") tablets and desktop monitors.
  double verticalDockBodyInset({
    required double safeEdge,
    double minContentInset = 16.0,
  }) {
    final maxReserve = safeEdge + verticalDockReserve;
    final maxWidth = rootTabMaxWidth;
    if (hasVerticalHinge || !maxWidth.isFinite) return maxReserve;
    final minContentEdge = maxReserve + minContentInset;
    final needed = 2.0 * minContentEdge - (width - maxWidth);
    return needed.clamp(0.0, maxReserve);
  }

  /// Outer-edge offset (left in standard mode, right in Left-Handed Mode) for
  /// the slim vertical dock in landscape wide mode.
  double verticalDockEdgeOffset({required double safeEdge}) {
    final minOffset = safeEdge + verticalDockOuterInset;
    final bodyInset = verticalDockBodyInset(safeEdge: safeEdge);
    final bodyCenterFromEdge =
        bodyInset + math.max(0.0, width - bodyInset) / 2;
    return math.max(
      minOffset,
      bodyCenterFromEdge - verticalDockMaxDistanceFromCenter,
    );
  }

  /// Left offset for the slim vertical dock in landscape wide mode.
  double verticalDockLeft({required double safeLeft}) =>
      verticalDockEdgeOffset(safeEdge: safeLeft);

  /// Horizontal inset that centers content of [maxWidth] inside [viewportWidth]
  /// while guaranteeing at least [minInset] on both sides.
  static double centeredHorizontalInset({
    required double viewportWidth,
    required double maxWidth,
    required double minInset,
  }) {
    if (!maxWidth.isFinite || viewportWidth <= maxWidth + minInset * 2) {
      return minInset;
    }
    return math.max(minInset, (viewportWidth - maxWidth) / 2);
  }
}

/// Propagates root shell dock clearance (left/right vertical dock or bottom
/// dock) to root tab pages without duplicating layout math.
class MoyueShellDockMetrics extends InheritedWidget {
  const MoyueShellDockMetrics({
    required this.dockLayout,
    required this.leftInset,
    this.rightInset = 0.0,
    required this.bottomScrollClearance,
    required super.child,
    super.key,
  });

  final MoyueDockLayout dockLayout;
  final double leftInset;
  final double rightInset;
  final double bottomScrollClearance;

  double get horizontalInset => leftInset + rightInset;

  static MoyueShellDockMetrics? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MoyueShellDockMetrics>();

  static double bottomClearanceOf(
    BuildContext context, {
    double fallback = 118.0,
  }) => maybeOf(context)?.bottomScrollClearance ?? fallback;

  @override
  bool updateShouldNotify(covariant MoyueShellDockMetrics oldWidget) =>
      oldWidget.dockLayout != dockLayout ||
      oldWidget.leftInset != leftInset ||
      oldWidget.rightInset != rightInset ||
      oldWidget.bottomScrollClearance != bottomScrollClearance;
}
