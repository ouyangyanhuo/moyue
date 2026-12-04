import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';

/// A route remains mounted throughout its reverse animation. An old callback
/// must never pop the newly revealed route, or race a system back gesture.
void moyuePopCurrentRoute<T>(BuildContext context, [T? result]) {
  if (!context.mounted) return;
  final route = ModalRoute.of(context);
  if (route == null || !route.isCurrent || route.popGestureInProgress) return;
  Navigator.of(context).pop<T>(result);
}

class MoyueMaterialPageRoute<T> extends MaterialPageRoute<T> {
  MoyueMaterialPageRoute({
    required super.builder,
    required this.reduceMotion,
    required this.inkMode,
    this.animatedBuilder,
    super.settings,
    super.allowSnapshotting,
    super.maintainState,
    super.fullscreenDialog,
  });

  final bool reduceMotion;
  final bool inkMode;
  final Widget Function(BuildContext context, Animation<double> animation)?
  animatedBuilder;

  @override
  Duration get transitionDuration => reduceMotion
      ? Duration.zero
      : inkMode
      ? super.transitionDuration + const Duration(milliseconds: 75)
      : MoyueMotion.isDesktopPlatform
      ? const Duration(milliseconds: 340)
      : const Duration(milliseconds: 520);

  @override
  Duration get reverseTransitionDuration => reduceMotion
      ? Duration.zero
      : inkMode
      ? super.reverseTransitionDuration + const Duration(milliseconds: 75)
      : MoyueMotion.isDesktopPlatform
      ? const Duration(milliseconds: 300)
      : const Duration(milliseconds: 460);

  // One visible page transition at a time. Flutter otherwise drives a second
  // slide/fade on the revealed page via secondaryAnimation. Besides moving
  // both pages, that makes both pages' premium backdrops composite at once.
  @override
  bool canTransitionTo(TransitionRoute<dynamic> nextRoute) => false;

  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;

  @override
  DelegatedTransitionBuilder? get delegatedTransition => null;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => RepaintBoundary(
    child: animatedBuilder != null
        ? Semantics(
            scopesRoute: true,
            explicitChildNodes: true,
            child: animatedBuilder!(context, animation),
          )
        : super.buildPage(context, animation, secondaryAnimation),
  );
}

MoyueMaterialPageRoute<T> moyuePageRoute<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Widget Function(BuildContext context, Animation<double> animation)?
  animatedBuilder,
  bool allowSnapshotting = false,
}) => MoyueMaterialPageRoute<T>(
  builder: builder,
  animatedBuilder: animatedBuilder,
  allowSnapshotting: allowSnapshotting,
  reduceMotion: moyueReduceMotionOf(context),
  inkMode: DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false,
);
