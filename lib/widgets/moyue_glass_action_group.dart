import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';

/// A single action rendered inside a [MoyueGlassActionGroup] liquid capsule.
class MoyueGlassGroupAction {
  const MoyueGlassGroupAction({
    required this.icon,
    required this.semanticLabel,
    required this.onPressed,
    this.label,
    this.active = false,
    this.foregroundColor,
    this.key,
  });

  final Widget icon;
  final String semanticLabel;
  final VoidCallback? onPressed;

  /// Optional short visible label rendered under [icon] (used by full-width
  /// dock capsules such as the e-book reader dock).
  final String? label;

  /// Emphasizes [label] weight when this action represents an active toggle.
  final bool active;

  final Color? foregroundColor;
  final Key? key;
}

/// iOS 26-inspired unified Liquid Glass capsule grouping multiple actions into
/// a single fluid pill surface (and a crisp bordered flat bar in Ink Mode).
///
/// In Liquid Glass mode, touching or sliding across the pill combines:
/// - Whole-capsule spring inflation and directional drag stretch
///   ([GlassButton.custom] + [LiquidStretch])
/// - Touch-tracking internal specular glow ([GlassGlow])
/// - A magnetic, velocity-stretching liquid focus lens that glides across
///   slots as the finger slides and triggers the focused slot on release.
class MoyueGlassActionGroup extends StatefulWidget {
  const MoyueGlassActionGroup({
    required this.actions,
    this.height = 44,
    this.itemWidth = 40,
    this.iconSize = 21,
    this.horizontalPadding = 4,
    this.expandSlots = false,
    this.borderRadius,
    this.useOwnLayer = true,
    this.settings,
    super.key,
  });

  final List<MoyueGlassGroupAction> actions;
  final double height;
  final double itemWidth;
  final double iconSize;
  final double horizontalPadding;

  /// Expands slots evenly across the available width instead of using fixed
  /// [itemWidth] cells.
  final bool expandSlots;

  /// Corner radius in Liquid Glass mode. Defaults to `height / 2`.
  final double? borderRadius;

  final bool useOwnLayer;
  final LiquidGlassSettings? settings;

  @override
  State<MoyueGlassActionGroup> createState() => _MoyueGlassActionGroupState();
}

class _MoyueGlassActionGroupState extends State<MoyueGlassActionGroup>
    with TickerProviderStateMixin {
  static const double _horizontalSlop = 24;
  static const double _verticalSlop = 32;

  late final SingleSpringController _lensX;
  late final SingleSpringController _lensPresence;

  int? _activePointer;
  int? _focusedIndex;
  int _lastFocusedIndex = 0;

  @override
  void initState() {
    super.initState();
    _lensX = SingleSpringController(
      vsync: this,
      spring: GlassSpring.interactive(
        duration: const Duration(milliseconds: 210),
        extraBounce: 0.12,
      ),
      initialValue: widget.horizontalPadding + widget.itemWidth / 2,
    );
    _lensPresence = SingleSpringController(
      vsync: this,
      spring: GlassSpring.interactive(
        duration: const Duration(milliseconds: 180),
        extraBounce: 0.12,
      ),
      initialValue: 0,
    );
  }

  @override
  void didUpdateWidget(MoyueGlassActionGroup oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.actions.isEmpty) {
      _activePointer = null;
      _focusedIndex = null;
      _lastFocusedIndex = 0;
      _lensPresence.setValue(0);
      return;
    }
    if (_lastFocusedIndex >= widget.actions.length) {
      _lastFocusedIndex = widget.actions.length - 1;
    }
    if (_focusedIndex != null && _focusedIndex! >= widget.actions.length) {
      _focusedIndex = null;
      _lensPresence.animateTo(0);
    }
  }

  @override
  void dispose() {
    _lensX.dispose();
    _lensPresence.dispose();
    super.dispose();
  }

  double _slotCenterX(int index, double slotWidth) =>
      widget.horizontalPadding + (index + 0.5) * slotWidth;

  int? _slotIndexForPosition(
    Offset pos, {
    required double totalWidth,
    required double slotWidth,
    required bool allowSlop,
  }) {
    if (widget.actions.isEmpty || slotWidth <= 0) return null;
    final hSlop = allowSlop ? _horizontalSlop : 0.0;
    final vSlop = allowSlop ? _verticalSlop : 0.0;
    if (pos.dx < -hSlop ||
        pos.dx > totalWidth + hSlop ||
        pos.dy < -vSlop ||
        pos.dy > widget.height + vSlop) {
      return null;
    }
    final raw = ((pos.dx - widget.horizontalPadding) / slotWidth).floor();
    return raw.clamp(0, widget.actions.length - 1);
  }

  void _handlePointerDown(
    PointerDownEvent event, {
    required double totalWidth,
    required double slotWidth,
    required bool reduced,
  }) {
    if (_activePointer != null) return;
    _activePointer = event.pointer;
    final idx = _slotIndexForPosition(
      event.localPosition,
      totalWidth: totalWidth,
      slotWidth: slotWidth,
      allowSlop: false,
    );
    if (idx == null || widget.actions[idx].onPressed == null) {
      return;
    }
    final centerX = _slotCenterX(idx, slotWidth);
    if (_lensPresence.value < 0.08 || reduced) {
      _lensX.setValue(centerX);
    } else {
      _lensX.animateTo(centerX);
    }
    _lensPresence.spring = reduced
        ? GlassSpring.smooth(duration: const Duration(milliseconds: 90))
        : GlassSpring.interactive(
            duration: const Duration(milliseconds: 180),
            extraBounce: 0.14,
          );
    _lensPresence.animateTo(1.0);
    setState(() {
      _focusedIndex = idx;
      _lastFocusedIndex = idx;
    });
  }

  void _handlePointerMove(
    PointerMoveEvent event, {
    required double totalWidth,
    required double slotWidth,
    required bool reduced,
  }) {
    if (event.pointer != _activePointer) return;
    final idx = _slotIndexForPosition(
      event.localPosition,
      totalWidth: totalWidth,
      slotWidth: slotWidth,
      allowSlop: true,
    );
    final enabledIdx =
        (idx != null && widget.actions[idx].onPressed != null) ? idx : null;

    if (enabledIdx == null) {
      if (_focusedIndex != null) {
        _lensPresence.spring = GlassSpring.smooth(
          duration: const Duration(milliseconds: 180),
        );
        _lensPresence.animateTo(0.0);
        setState(() => _focusedIndex = null);
      }
      return;
    }

    final centerX = _slotCenterX(enabledIdx, slotWidth);
    final pull = reduced
        ? 0.0
        : ((event.localPosition.dx - centerX) * 0.24).clamp(
            -slotWidth * 0.22,
            slotWidth * 0.22,
          );
    final targetX = centerX + pull;

    if (_focusedIndex == null) {
      _lensX.setValue(targetX);
      _lensPresence.spring = reduced
          ? GlassSpring.smooth(duration: const Duration(milliseconds: 90))
          : GlassSpring.interactive(
              duration: const Duration(milliseconds: 180),
              extraBounce: 0.14,
            );
      _lensPresence.animateTo(1.0);
      setState(() {
        _focusedIndex = enabledIdx;
        _lastFocusedIndex = enabledIdx;
      });
      return;
    }

    if (reduced) {
      _lensX.setValue(centerX);
    } else {
      _lensX.animateTo(targetX);
    }

    if (enabledIdx != _focusedIndex) {
      HapticFeedback.selectionClick();
      setState(() {
        _focusedIndex = enabledIdx;
        _lastFocusedIndex = enabledIdx;
      });
    }
  }

  void _handlePointerUp(
    PointerUpEvent event, {
    required double slotWidth,
    required bool reduced,
  }) {
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    final targetIdx = _focusedIndex;
    if (targetIdx != null) {
      final centerX = _slotCenterX(targetIdx, slotWidth);
      if (reduced) {
        _lensX.setValue(centerX);
      } else {
        _lensX.animateTo(centerX);
      }
    }
    _lensPresence.spring = GlassSpring.smooth(
      duration: Duration(milliseconds: reduced ? 90 : 210),
    );
    _lensPresence.animateTo(0.0);
    if (_focusedIndex != null) {
      setState(() => _focusedIndex = null);
    }
    if (targetIdx != null && targetIdx < widget.actions.length) {
      widget.actions[targetIdx].onPressed?.call();
    }
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    _lensPresence.spring = GlassSpring.smooth(
      duration: const Duration(milliseconds: 180),
    );
    _lensPresence.animateTo(0.0);
    if (_focusedIndex != null) {
      setState(() => _focusedIndex = null);
    }
  }

  Widget _buildSlotContent(
    BuildContext context,
    MoyueGlassGroupAction action, {
    required bool inkMode,
    required bool isFocused,
    required bool reduced,
    required double slotWidth,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final enabled = action.onPressed != null;
    final resolvedForeground = action.foregroundColor ?? colors.onSurface;
    final effectiveColor = enabled
        ? resolvedForeground
        : resolvedForeground.withValues(alpha: 0.38);
    final shadows = inkMode || action.foregroundColor == null
        ? null
        : [
            Shadow(
              color: resolvedForeground.computeLuminance() > 0.5
                  ? const Color(0x55000000)
                  : const Color(0x45FFFFFF),
              blurRadius: 4,
            ),
          ];

    final iconWidget = IconTheme(
      data: IconThemeData(
        color: effectiveColor,
        size: widget.iconSize,
        shadows: enabled ? shadows : null,
      ),
      child: action.icon,
    );

    final inner = action.label == null
        ? iconWidget
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              iconWidget,
              const SizedBox(height: 2),
              Text(
                action.label!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 10.5,
                  fontWeight: action.active ? FontWeight.w600 : FontWeight.w500,
                  color: effectiveColor,
                  shadows: enabled ? shadows : null,
                ),
              ),
            ],
          );

    final animatedInner = inkMode || reduced
        ? inner
        : AnimatedScale(
            scale: isFocused ? 1.12 : 1.0,
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutBack,
            child: inner,
          );

    if (inkMode) {
      return Semantics(
        button: true,
        enabled: enabled,
        label: action.semanticLabel,
        child: Tooltip(
          message: action.semanticLabel,
          excludeFromSemantics: true,
          child: InkResponse(
            key: action.key,
            onTap: action.onPressed,
            containedInkWell: true,
            customBorder: const RoundedRectangleBorder(),
            splashColor: resolvedForeground.withValues(alpha: 0.12),
            highlightColor: resolvedForeground.withValues(alpha: 0.08),
            child: SizedBox(
              width: widget.expandSlots ? null : slotWidth,
              height: widget.height,
              child: Center(child: animatedInner),
            ),
          ),
        ),
      );
    }

    return Semantics(
      button: true,
      enabled: enabled,
      label: action.semanticLabel,
      onTap: enabled ? action.onPressed : null,
      child: Tooltip(
        message: action.semanticLabel,
        excludeFromSemantics: true,
        child: SizedBox(
          key: action.key,
          width: slotWidth,
          height: widget.height,
          child: Center(child: animatedInner),
        ),
      ),
    );
  }

  Widget _buildLiquidLens(
    BuildContext context, {
    required double slotWidth,
    required bool reduced,
  }) {
    final colors = Theme.of(context).colorScheme;
    final lensHeight = (widget.height - 6).clamp(24.0, widget.height);
    final lensWidth = widget.expandSlots
        ? (slotWidth - 4).clamp(36.0, 96.0)
        : (slotWidth - 2).clamp(32.0, slotWidth);
    final lensRadius = lensHeight / 2;

    return Positioned.fill(
      child: IgnorePointer(
        child: ListenableBuilder(
          listenable: Listenable.merge([_lensX, _lensPresence]),
          builder: (context, _) {
            final rawPresence = _lensPresence.value;
            if (rawPresence <= 0.008) return const SizedBox.shrink();

            final opacity = rawPresence.clamp(0.0, 1.0);
            final popScale = reduced
                ? 1.0
                : (0.76 + 0.24 * rawPresence.clamp(0.0, 1.18));
            final speed = reduced ? 0.0 : _lensX.velocity.abs();
            final jellyX = 1.0 + (speed / 780.0).clamp(0.0, 0.26);
            final jellyY = 1.0 - (speed / 1600.0).clamp(0.0, 0.12);

            final refIdx = (_focusedIndex ?? _lastFocusedIndex).clamp(
              0,
              widget.actions.length - 1,
            );
            final refFg =
                widget.actions[refIdx].foregroundColor ?? colors.onSurface;
            final isLightFg = refFg.computeLuminance() > 0.5;

            final decoration = isLightFg
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(lensRadius),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.white.withValues(alpha: 0.30 * opacity),
                        Colors.white.withValues(alpha: 0.14 * opacity),
                      ],
                    ),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.38 * opacity),
                      width: 0.85,
                    ),
                  )
                : BoxDecoration(
                    borderRadius: BorderRadius.circular(lensRadius),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.white.withValues(alpha: 0.58 * opacity),
                        refFg.withValues(alpha: 0.09 * opacity),
                      ],
                    ),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.76 * opacity),
                      width: 0.85,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: refFg.withValues(alpha: 0.09 * opacity),
                        blurRadius: 8,
                        spreadRadius: -2,
                      ),
                    ],
                  );

            final centerX = _lensX.value;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: centerX - lensWidth / 2,
                  top: (widget.height - lensHeight) / 2,
                  width: lensWidth,
                  height: lensHeight,
                  child: Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.diagonal3Values(
                      popScale * jellyX,
                      popScale * jellyY,
                      1.0,
                    ),
                    child: DecoratedBox(decoration: decoration),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildGlassPill(
    BuildContext context, {
    required double totalWidth,
    required double slotWidth,
    required bool reduced,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final radius = widget.borderRadius ?? (widget.height / 2);
    final shape = LiquidRoundedSuperellipse(borderRadius: radius);
    final hasAnyEnabled = widget.actions.any((action) => action.onPressed != null);

    final effectiveSettings = (widget.settings ?? moyueGlassSettings(context))
        .copyWith(shadowElevation: 0, shadow: const []);

    // Scale inflation inversely with pill width so compact capsules feel
    // springy (~6–7%) while wide docks expand gently (~3%) within margins.
    final double targetScale;
    final double targetStretch;
    if (!hasAnyEnabled || reduced) {
      targetScale = 1.0;
      targetStretch = 0.0;
    } else if (widget.expandSlots) {
      targetScale = 1.028;
      targetStretch = 0.14;
    } else if (widget.actions.length <= 2) {
      targetScale = 1.075;
      targetStretch = 0.24;
    } else {
      targetScale = 1.055;
      targetStretch = 0.20;
    }

    final glowColor = isDark
        ? const Color(0x2EFFFFFF)
        : const Color(0x3CFFFFFF);

    final innerInteractiveContent = Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) => _handlePointerDown(
        e,
        totalWidth: totalWidth,
        slotWidth: slotWidth,
        reduced: reduced,
      ),
      onPointerMove: (e) => _handlePointerMove(
        e,
        totalWidth: totalWidth,
        slotWidth: slotWidth,
        reduced: reduced,
      ),
      onPointerUp: (e) => _handlePointerUp(
        e,
        slotWidth: slotWidth,
        reduced: reduced,
      ),
      onPointerCancel: _handlePointerCancel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        // Claim tap and horizontal drag gestures so sliding across actions
        // never leaks through to underlying reader chrome or page-turn views.
        onTap: () {},
        onHorizontalDragStart: (_) {},
        onHorizontalDragUpdate: (_) {},
        onHorizontalDragEnd: (_) {},
        onHorizontalDragCancel: () {},
        child: SizedBox(
          width: totalWidth,
          height: widget.height,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _buildLiquidLens(
                  context,
                  slotWidth: slotWidth,
                  reduced: reduced,
                ),
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: widget.horizontalPadding,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < widget.actions.length; i++)
                        _buildSlotContent(
                          context,
                          widget.actions[i],
                          inkMode: false,
                          isFocused: _focusedIndex == i,
                          reduced: reduced,
                          slotWidth: slotWidth,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return GlassButton.custom(
      onTap: () {},
      enabled: hasAnyEnabled,
      width: totalWidth,
      height: widget.height,
      shape: shape,
      settings: widget.useOwnLayer ? effectiveSettings : null,
      useOwnLayer: widget.useOwnLayer,
      quality: GlassQuality.premium,
      platformViewBackdrop: false,
      canRequestFocus: false,
      excludeFromSemantics: true,
      interactionScale: targetScale,
      stretch: targetStretch,
      resistance: 0.015,
      anchorStretch: true,
      anchorStretchSettings: const AnchorStretchSettings(
        intensity: 0.22,
        squashFactor: 0.14,
        translationDamping: 0.14,
        bounciness: 0.16,
      ),
      persistPressOnDrag: true,
      glowColor: hasAnyEnabled ? glowColor : Colors.transparent,
      glowRadius: hasAnyEnabled ? 1.55 : 0.0,
      glowBlurRadius: 16.0,
      glowOpacity: hasAnyEnabled ? 0.9 : 0.0,
      ambientBaseLight: hasAnyEnabled ? (isDark ? 0.06 : 0.035) : 0.0,
      child: innerInteractiveContent,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.actions.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final inkMode =
        Theme.of(context).extension<MoyueInkTheme>()?.enabled ?? false;
    final reduced = moyueReduceMotionOf(context);

    if (inkMode) {
      return Material(
        color: colors.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(4),
          side: BorderSide(color: colors.onSurface, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          height: widget.height,
          child: Row(
            mainAxisSize:
                widget.expandSlots ? MainAxisSize.max : MainAxisSize.min,
            children: [
              for (var i = 0; i < widget.actions.length; i++) ...[
                if (i > 0)
                  Container(
                    width: 0.7,
                    height: widget.height * 0.54,
                    color: colors.onSurface.withValues(alpha: 0.22),
                  ),
                if (widget.expandSlots)
                  Expanded(
                    child: _buildSlotContent(
                      context,
                      widget.actions[i],
                      inkMode: true,
                      isFocused: false,
                      reduced: true,
                      slotWidth: widget.itemWidth,
                    ),
                  )
                else
                  _buildSlotContent(
                    context,
                    widget.actions[i],
                    inkMode: true,
                    isFocused: false,
                    reduced: true,
                    slotWidth: widget.itemWidth,
                  ),
              ],
            ],
          ),
        ),
      );
    }

    if (widget.expandSlots) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final fallbackWidth =
              widget.horizontalPadding * 2 +
              widget.actions.length * widget.itemWidth;
          final totalWidth = constraints.hasBoundedWidth
              ? constraints.maxWidth
              : fallbackWidth;
          final slotWidth = math.max(
            1.0,
            (totalWidth - widget.horizontalPadding * 2) / widget.actions.length,
          );
          return _buildGlassPill(
            context,
            totalWidth: totalWidth,
            slotWidth: slotWidth,
            reduced: reduced,
          );
        },
      );
    }

    final totalWidth =
        widget.horizontalPadding * 2 + widget.actions.length * widget.itemWidth;
    return _buildGlassPill(
      context,
      totalWidth: totalWidth,
      slotWidth: widget.itemWidth,
      reduced: reduced,
    );
  }
}
