import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/display_preferences.dart';

/// Shared continuity motion tokens and helpers across Moyue.
///
/// Honors system & in-app reduced motion, Ink Mode (zero-frame e-ink), and
/// mobile vs. desktop timing differences without adding external dependencies.
abstract final class MoyueMotion {
  /// Fast-start, gentle-settle curve used for expand/collapse and navigation.
  static const Curve continuityCurve = Cubic(0.32, 0.72, 0, 1);

  /// Symmetric ease curve for in-screen position shifts and list reordering.
  static const Curve inPlaceCurve = Curves.easeInOut;

  static const Duration reducedFade = Duration(milliseconds: 150);

  static bool get isDesktopPlatform => switch (defaultTargetPlatform) {
    TargetPlatform.macOS ||
    TargetPlatform.windows ||
    TargetPlatform.linux => true,
    TargetPlatform.android ||
    TargetPlatform.iOS ||
    TargetPlatform.fuchsia => false,
  };

  static bool isDesktopLayout(BuildContext context) =>
      isDesktopPlatform || MediaQuery.sizeOf(context).width >= 720;

  static bool isInkModeOf(BuildContext context) =>
      DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false;

  /// Scales [mobileDuration] to 2/3 on desktop (and shorter on keyboard).
  /// Returns [Duration.zero] under reduced motion or Ink Mode.
  static Duration duration(
    BuildContext context,
    Duration mobileDuration, {
    bool keyboard = false,
  }) {
    if (moyueReduceMotionOf(context) || isInkModeOf(context)) {
      return Duration.zero;
    }
    var ms = mobileDuration.inMilliseconds.toDouble();
    if (isDesktopPlatform) ms *= 2 / 3;
    if (keyboard) ms *= 0.75;
    return Duration(milliseconds: ms.round().clamp(1, 2000));
  }

  /// Under reduced motion (non-ink), removes translation/scale and retains a
  /// brief 150ms cross-fade. Ink Mode stays zero-duration for e-ink panels.
  static Duration fadeDuration(
    BuildContext context, {
    Duration normal = const Duration(milliseconds: 220),
    bool keyboard = false,
  }) {
    if (isInkModeOf(context)) return Duration.zero;
    if (moyueReduceMotionOf(context)) return reducedFade;
    return duration(context, normal, keyboard: keyboard);
  }
}

/// Staggered fade-in for items inside an expanding menu/sheet.
///
/// Begins fading items after the container has opened roughly halfway (~45-50%)
/// using a 25ms stagger interval (capped so long lists stay responsive).
class MoyueStaggeredFadeItem extends StatefulWidget {
  const MoyueStaggeredFadeItem({
    required this.index,
    required this.child,
    this.initialDelay = const Duration(milliseconds: 150),
    this.step = const Duration(milliseconds: 25),
    this.maxStaggerIndex = 8,
    super.key,
  });

  final int index;
  final Widget child;
  final Duration initialDelay;
  final Duration step;
  final int maxStaggerIndex;

  @override
  State<MoyueStaggeredFadeItem> createState() => _MoyueStaggeredFadeItemState();
}

class _MoyueStaggeredFadeItemState extends State<MoyueStaggeredFadeItem>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this);
  Timer? _delayTimer;
  bool _started = false;
  bool _reduced = false;
  bool _inkMode = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _inkMode = MoyueMotion.isInkModeOf(context);
    _reduced = moyueReduceMotionOf(context);
    if (_started) return;
    _started = true;

    if (_inkMode) {
      _controller.value = 1;
      return;
    }
    if (_reduced) {
      _controller.duration = MoyueMotion.reducedFade;
      _controller.forward();
      return;
    }

    _controller.duration = MoyueMotion.duration(
      context,
      const Duration(milliseconds: 220),
    );
    final cappedIndex = widget.index.clamp(0, widget.maxStaggerIndex);
    final delayMs =
        widget.initialDelay.inMilliseconds +
        cappedIndex * widget.step.inMilliseconds;
    final scaledDelay = MoyueMotion.isDesktopPlatform
        ? (delayMs * 2 / 3).round()
        : delayMs;
    if (scaledDelay <= 0) {
      _controller.forward();
    } else {
      _delayTimer = Timer(Duration(milliseconds: scaledDelay), () {
        if (mounted) _controller.forward();
      });
    }
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_inkMode) return widget.child;
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final t = MoyueMotion.continuityCurve.transform(_controller.value);
        final dy = _reduced ? 0.0 : (1.0 - t) * 8.0;
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          alwaysIncludeSemantics: true,
          child: Transform.translate(offset: Offset(0, dy), child: child),
        );
      },
    );
  }
}

/// Shared-element Hero wrapper for single-line page titles.
///
/// Reuses one text node during flight and interpolates its font size via
/// `Transform.scale` instead of cross-fading duplicate text widgets.
class MoyueTitleHero extends StatelessWidget {
  const MoyueTitleHero({
    required this.tag,
    required this.title,
    required this.style,
    required this.child,
    this.alignment = Alignment.centerLeft,
    super.key,
  });

  final Object? tag;
  final String title;
  final TextStyle? style;
  final AlignmentGeometry alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (tag == null ||
        moyueReduceMotionOf(context) ||
        MoyueMotion.isInkModeOf(context)) {
      return child;
    }
    return Hero(
      tag: tag!,
      flightShuttleBuilder: _buildFlightShuttle,
      placeholderBuilder: (context, heroSize, child) => SizedBox(
        width: heroSize.width,
        height: heroSize.height,
        child: Opacity(opacity: 0, child: child),
      ),
      child: _MoyueTitleHeroCarrier(
        title: title,
        style: style,
        alignment: alignment,
        child: child,
      ),
    );
  }

  static Widget _buildFlightShuttle(
    BuildContext flightContext,
    Animation<double> animation,
    HeroFlightDirection flightDirection,
    BuildContext fromHeroContext,
    BuildContext toHeroContext,
  ) {
    final fromCarrier = _carrierOf(fromHeroContext);
    final toCarrier = _carrierOf(toHeroContext);
    final baseText = toCarrier?.title ?? fromCarrier?.title ?? '';
    final fromStyle =
        fromCarrier?.style ?? DefaultTextStyle.of(fromHeroContext).style;
    final toStyle =
        toCarrier?.style ?? DefaultTextStyle.of(toHeroContext).style;
    final fromSize = fromStyle.fontSize ?? 16.0;
    final toSize = toStyle.fontSize ?? 14.0;
    final referenceSize = math.max(fromSize, toSize);
    final textDirection = Directionality.of(flightContext);
    final textScaler = MediaQuery.textScalerOf(flightContext);

    Alignment resolveEffectiveAlignment(
      BuildContext heroContext,
      AlignmentGeometry fallback,
      TextStyle style,
    ) {
      final resolved = fallback.resolve(textDirection);
      if (resolved.x == -1.0 || resolved.x == 1.0) return resolved;
      // Match ScrollingTitle: centered titles align to start when overflowing.
      final renderObject = heroContext.findRenderObject();
      if (renderObject is RenderBox && renderObject.hasSize) {
        final painter = TextPainter(
          text: TextSpan(text: baseText, style: style),
          maxLines: 1,
          textDirection: textDirection,
          textScaler: textScaler,
        )..layout();
        final overflows = painter.width > renderObject.size.width + 0.5;
        painter.dispose();
        if (overflows) {
          return AlignmentDirectional.centerStart.resolve(textDirection);
        }
      }
      return resolved;
    }

    final fromAlignment = resolveEffectiveAlignment(
      fromHeroContext,
      fromCarrier?.alignment ?? Alignment.centerLeft,
      fromStyle,
    );
    final toAlignment = resolveEffectiveAlignment(
      toHeroContext,
      toCarrier?.alignment ?? Alignment.center,
      toStyle,
    );
    final isPop = flightDirection == HeroFlightDirection.pop;
    final baseFontWeight = fromStyle.fontWeight ?? toStyle.fontWeight;
    final sharedBaseStyle = fromStyle.copyWith(
      fontSize: referenceSize,
      fontWeight: baseFontWeight,
      decoration: TextDecoration.none,
    );

    return RepaintBoundary(
      child: DefaultTextStyle(
        style: sharedBaseStyle,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.clip,
        child: AnimatedBuilder(
          animation: animation,
          builder: (context, _) {
            // Flutter drives push animation 0->1 and pop animation 1->0 while
            // swapping fromHero/toHero on pop. Normalize p so 0 is ALWAYS
            // fromHero and 1 is ALWAYS toHero.
            final raw = animation.value.clamp(0.0, 1.0);
            final p = isPop ? 1.0 - raw : raw;
            final currentSize = fromSize + (toSize - fromSize) * p;
            final scale = referenceSize <= 0
                ? 1.0
                : currentSize / referenceSize;
            final aligned = Alignment.lerp(fromAlignment, toAlignment, p)!;
            final color = Color.lerp(fromStyle.color, toStyle.color, p);
            return ClipRect(
              child: Align(
                alignment: aligned,
                child: Transform.scale(
                  scale: scale,
                  alignment: aligned,
                  child: Text(
                    baseText,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.clip,
                    style: sharedBaseStyle.copyWith(color: color),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  static _MoyueTitleHeroCarrier? _carrierOf(BuildContext heroContext) {
    final hero = heroContext.widget;
    if (hero is Hero && hero.child is _MoyueTitleHeroCarrier) {
      return hero.child as _MoyueTitleHeroCarrier;
    }
    return null;
  }
}

class _MoyueTitleHeroCarrier extends StatelessWidget {
  const _MoyueTitleHeroCarrier({
    required this.title,
    required this.style,
    required this.alignment,
    required this.child,
  });

  final String title;
  final TextStyle? style;
  final AlignmentGeometry alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
