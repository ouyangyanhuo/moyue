import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/widgets/ink_page_turn_guide.dart';

/// Shared immersive chrome, scroll auto-hide, scroll progress, and ink-mode
/// page-stepping state machine shared across Moyue's scrolling readers
/// (Document Reader and RSS Article Reader).
class ReaderChromeController {
  ReaderChromeController({bool initialChromeVisible = true})
    : chromeVisible = ValueNotifier<bool>(initialChromeVisible);

  static const double scrollHideDistance = 108.0;
  static const double topSafeZone = 64.0;
  static const double topRevealThreshold = 12.0;

  final ValueNotifier<bool> chromeVisible;
  final ValueNotifier<double> scrollProgress = ValueNotifier<double>(0.0);
  final InkPageTurnGuideController inkPageGuide = InkPageTurnGuideController();

  bool _initialized = false;
  bool _userScrolling = false;
  bool _scrolledPastTop = false;
  double? _scrollHideAnchor;

  bool get isUserScrolling => _userScrolling;

  /// One-shot display initialization: Ink Mode starts immersed with chrome
  /// hidden so the paper opens unobstructed.
  void initializeForDisplay({required bool inkMode}) {
    if (_initialized) return;
    _initialized = true;
    if (inkMode) chromeVisible.value = false;
  }

  /// Resets scroll progress, ink page guide, and scroll-hide tracking when
  /// switching to a different document inside the same mounted reader route.
  void resetForNewDocument({required bool inkMode}) {
    scrollProgress.value = 0.0;
    inkPageGuide.clear();
    _userScrolling = false;
    _scrolledPastTop = false;
    _scrollHideAnchor = null;
    chromeVisible.value = !inkMode;
  }

  void showChrome() {
    if (!chromeVisible.value) chromeVisible.value = true;
  }

  void hideChrome() {
    if (chromeVisible.value) chromeVisible.value = false;
  }

  void toggleChrome({bool blocked = false}) {
    if (blocked) return;
    inkPageGuide.clear();
    chromeVisible.value = !chromeVisible.value;
  }

  void updateScrollProgressFrom(ScrollController controller) {
    if (!controller.hasClients) return;
    final position = controller.position;
    final maxExtent = position.maxScrollExtent;
    final progress = maxExtent <= 0
        ? 0.0
        : (position.pixels / maxExtent).clamp(0.0, 1.0);
    if ((progress - scrollProgress.value).abs() >= 0.005 ||
        progress == 0 ||
        progress == 1) {
      scrollProgress.value = progress;
    }
  }

  /// Processes vertical [ScrollNotification] events for auto-hiding floating
  /// chrome while scrolling down and revealing it again when returning to top.
  bool handleVerticalScroll(
    ScrollNotification notification, {
    required bool inkMode,
    VoidCallback? onUserDragStart,
    void Function(ScrollUpdateNotification update)? onScrollUpdate,
    void Function(ScrollEndNotification end)? onScrollEnd,
  }) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      inkPageGuide.clear();
      onUserDragStart?.call();
      _userScrolling = true;
      _scrollHideAnchor = notification.metrics.pixels;
    } else if (notification is UserScrollNotification &&
        notification.direction != ScrollDirection.idle) {
      onUserDragStart?.call();
      _userScrolling = true;
      _scrollHideAnchor ??= notification.metrics.pixels;
    } else if (notification is ScrollUpdateNotification) {
      onScrollUpdate?.call(notification);
      if (_userScrolling || notification.dragDetails != null) {
        final pixels = notification.metrics.pixels;
        final distFromTop = pixels - notification.metrics.minScrollExtent;
        if (distFromTop > topSafeZone) _scrolledPastTop = true;
        if (distFromTop <= topRevealThreshold && _scrolledPastTop) {
          _scrolledPastTop = false;
          _scrollHideAnchor = pixels;
          if (!inkMode && !chromeVisible.value) {
            chromeVisible.value = true;
          }
        } else if (chromeVisible.value) {
          final anchor = _scrollHideAnchor ?? pixels;
          if (pixels < anchor) {
            _scrollHideAnchor = pixels;
          } else if (distFromTop > topSafeZone &&
              pixels - anchor >= scrollHideDistance) {
            chromeVisible.value = false;
          }
        }
      }
    } else if (notification is ScrollEndNotification) {
      final distFromTop =
          notification.metrics.pixels - notification.metrics.minScrollExtent;
      if (_userScrolling &&
          distFromTop <= topRevealThreshold &&
          _scrolledPastTop &&
          !inkMode) {
        _scrolledPastTop = false;
        chromeVisible.value = true;
      }
      onScrollEnd?.call(notification);
      _userScrolling = false;
      _scrollHideAnchor = null;
    }
    return false;
  }

  /// Steps one readable screen in Ink Mode and triggers the reading guide mark.
  void stepInkPage(
    ScrollController controller, {
    required EdgeInsets padding,
    required double footerHeight,
    required double textScale,
    required int direction,
  }) {
    if (!controller.hasClients) return;
    final position = controller.position;
    if (!position.hasContentDimensions) return;
    inkPageGuide.step(
      position,
      padding: padding,
      footerHeight: footerHeight,
      textScale: textScale,
      direction: direction,
    );
  }

  void dispose() {
    chromeVisible.dispose();
    scrollProgress.dispose();
    inkPageGuide.dispose();
  }
}
