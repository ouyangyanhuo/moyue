import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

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

/// iOS 26/27-inspired unified Liquid Glass capsule grouping multiple actions
/// into a single fluid pill surface (and a crisp bordered flat bar in Ink Mode).
///
/// In Liquid Glass mode, touching or sliding across the pill combines:
/// - Whole-capsule elastic spring swell ([prism.ElasticPress])
/// - Touch-tracked internal specular press glow ([prism.LiquidGlass])
/// - A magnetic, velocity-stretching clear refractive lens
///   ([prism.LiquidGlassStyle.lens]) that glides across slots as the finger
///   slides and triggers the focused slot on release.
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
    this.style,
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
  final prism.LiquidGlassStyle? style;

  @override
  State<MoyueGlassActionGroup> createState() => _MoyueGlassActionGroupState();
}

class _MoyueGlassActionGroupState extends State<MoyueGlassActionGroup>
    with TickerProviderStateMixin {
  static const double _horizontalSlop = 24;
  static const double _verticalSlop = 32;

  static final _interactiveSpring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 220),
    bounce: 0.14,
  );
  static final _snappySpring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 280),
    bounce: 0.12,
  );
  static final _smoothSpring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 240),
  );

  late final AnimationController _lensX;
  late final AnimationController _lensPresence;
  final ValueNotifier<int?> _focusedIndex = ValueNotifier<int?>(null);

  int? _activePointer;
  int _lastFocusedIndex = 0;
  double? _pointerDownX;
  bool _isDragging = false;

  @override
  void initState() {
    super.initState();
    _lensX = AnimationController.unbounded(
      vsync: this,
      value: widget.horizontalPadding + widget.itemWidth / 2,
    );
    _lensPresence = AnimationController.unbounded(vsync: this, value: 0);
  }

  void _animateSpring(
    AnimationController controller,
    double target,
    SpringDescription spring,
  ) {
    final simulation = SpringSimulation(
      spring,
      controller.value,
      target,
      controller.velocity,
    );
    controller.animateWith(simulation);
  }

  @override
  void didUpdateWidget(MoyueGlassActionGroup oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.actions.isEmpty) {
      _activePointer = null;
      _focusedIndex.value = null;
      _lastFocusedIndex = 0;
      _lensPresence.value = 0;
      return;
    }
    if (_lastFocusedIndex >= widget.actions.length) {
      _lastFocusedIndex = widget.actions.length - 1;
    }
    if (_focusedIndex.value != null &&
        _focusedIndex.value! >= widget.actions.length) {
      _focusedIndex.value = null;
      _animateSpring(_lensPresence, 0, _smoothSpring);
    }
  }

  @override
  void dispose() {
    _focusedIndex.dispose();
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
    _pointerDownX = event.localPosition.dx;
    _isDragging = false;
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
      _lensX.value = centerX;
    } else {
      _animateSpring(_lensX, centerX, _snappySpring);
    }
    if (reduced) {
      _lensPresence.value = 1.0;
    } else {
      _animateSpring(_lensPresence, 1.0, _snappySpring);
    }
    _focusedIndex.value = idx;
    _lastFocusedIndex = idx;
  }

  void _handlePointerMove(
    PointerMoveEvent event, {
    required double totalWidth,
    required double slotWidth,
    required bool reduced,
  }) {
    if (event.pointer != _activePointer) return;
    if (!_isDragging &&
        _pointerDownX != null &&
        (event.localPosition.dx - _pointerDownX!).abs() > 6.0) {
      _isDragging = true;
    }
    final idx = _slotIndexForPosition(
      event.localPosition,
      totalWidth: totalWidth,
      slotWidth: slotWidth,
      allowSlop: true,
    );
    final enabledIdx =
        (idx != null && widget.actions[idx].onPressed != null) ? idx : null;

    if (idx == null) {
      if (_focusedIndex.value != null || _lensPresence.value > 0.01) {
        if (reduced) {
          _lensPresence.value = 0.0;
        } else {
          _animateSpring(_lensPresence, 0.0, _smoothSpring);
        }
        _focusedIndex.value = null;
      }
      return;
    }

    final firstCenter = _slotCenterX(0, slotWidth);
    final lastCenter = _slotCenterX(widget.actions.length - 1, slotWidth);
    final continuousX = event.localPosition.dx.clamp(firstCenter, lastCenter);
    final centerX = _slotCenterX(idx, slotWidth);
    final targetX = (reduced || !_isDragging) ? centerX : continuousX;

    if (enabledIdx == null) {
      if (!reduced) {
        _animateSpring(_lensX, targetX, _interactiveSpring);
      }
      _focusedIndex.value = null;
      return;
    }

    if (_lensPresence.value < 0.08) {
      _lensX.value = targetX;
      if (reduced) {
        _lensPresence.value = 1.0;
      } else {
        _animateSpring(_lensPresence, 1.0, _snappySpring);
      }
    } else if (reduced) {
      _lensX.value = centerX;
    } else {
      _animateSpring(_lensX, targetX, _interactiveSpring);
    }

    if (enabledIdx != _focusedIndex.value) {
      HapticFeedback.selectionClick();
      _focusedIndex.value = enabledIdx;
      _lastFocusedIndex = enabledIdx;
    }
  }

  void _handlePointerUp(
    PointerUpEvent event, {
    required double slotWidth,
    required bool reduced,
  }) {
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    _pointerDownX = null;
    _isDragging = false;
    final targetIdx = _focusedIndex.value;
    if (targetIdx != null) {
      final centerX = _slotCenterX(targetIdx, slotWidth);
      if (reduced) {
        _lensX.value = centerX;
      } else {
        _animateSpring(_lensX, centerX, _snappySpring);
      }
    }
    if (reduced) {
      _lensPresence.value = 0.0;
    } else {
      _animateSpring(_lensPresence, 0.0, _smoothSpring);
    }
    _focusedIndex.value = null;
    if (targetIdx != null && targetIdx < widget.actions.length) {
      widget.actions[targetIdx].onPressed?.call();
    }
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    _pointerDownX = null;
    _isDragging = false;
    _animateSpring(_lensPresence, 0.0, _smoothSpring);
    _focusedIndex.value = null;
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
    final shadows = enabled && !inkMode
        ? moyueGlassContrastShadows(action.foregroundColor)
        : null;
    final iconWidget = IconTheme(
      data: IconThemeData(
        color: effectiveColor,
        size: widget.iconSize,
        shadows: shadows,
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
                  shadows: shadows,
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
    required double totalWidth,
    required double slotWidth,
    required bool reduced,
  }) {
    final shadowColor = Theme.of(context).colorScheme.shadow;
    final horizontalGrow = reduced ? 0.0 : (widget.expandSlots ? 12.0 : 8.0);
    final verticalGrow = reduced ? 0.0 : (widget.expandSlots ? 10.0 : 6.0);

    return IgnorePointer(
      child: ListenableBuilder(
          listenable: Listenable.merge([_lensX, _lensPresence]),
          builder: (context, _) {
            final thickness = _lensPresence.value.clamp(0.0, 1.0);
            if (thickness <= 0.01) return const SizedBox.shrink();

            final speedStretch = reduced
                ? 0.0
                : (_lensX.velocity.abs() / 900.0).clamp(0.0, 0.22);
            final lensWidth =
                (slotWidth + horizontalGrow * thickness) * (1 + speedStretch);
            final lensHeight =
                ((widget.height - 6) + verticalGrow * thickness) *
                (1 - speedStretch * 0.25);
            final centerX = _lensX.value.clamp(
              widget.horizontalPadding + slotWidth / 2 - 4,
              totalWidth - widget.horizontalPadding - slotWidth / 2 + 4,
            );
            final left = centerX - lensWidth / 2;
            final top = (widget.height - lensHeight) / 2;
            final corridorHold = Rect.fromLTRB(
              -left - 24,
              -top - 24,
              totalWidth - left + 24,
              widget.height - top + 24,
            );

            return Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: left,
                  top: top,
                  width: lensWidth,
                  height: lensHeight,
                  child: prism.LiquidGlass(
                    style: moyuePrismLensStyle(context).scale(thickness),
                    hold: corridorHold,
                    steadyFrost: true,
                    shadows: [
                      BoxShadow(
                        color: shadowColor.withValues(alpha: 0.14 * thickness),
                        blurRadius: 12,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      );
  }

  Widget _buildGlassPill(
    BuildContext context, {
    required double totalWidth,
    required double slotWidth,
    required bool reduced,
  }) {
    final radius = widget.borderRadius ?? (widget.height / 2);
    final hasAnyEnabled = widget.actions.any(
      (action) => action.onPressed != null,
    );
    final glassStyle = widget.style ?? moyuePrismRegularStyle(context);
    final outerHold = MoyueGlassMotionHold.resolveRect(
      size: Size(totalWidth, widget.height),
      localMargin: hasAnyEnabled && !reduced
          ? const EdgeInsets.all(14)
          : EdgeInsets.zero,
      ancestorMargin: MoyueGlassMotionHold.of(context),
    );

    final innerInteractiveContent = RepaintBoundary(
      child: Listener(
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
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: widget.horizontalPadding,
                ),
                child: ValueListenableBuilder<int?>(
                  valueListenable: _focusedIndex,
                  builder: (context, focused, _) => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < widget.actions.length; i++)
                        _buildSlotContent(
                          context,
                          widget.actions[i],
                          inkMode: false,
                          isFocused: focused == i,
                          reduced: reduced,
                          slotWidth: slotWidth,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return SizedBox(
      width: totalWidth,
      height: widget.height,
      child: prism.ElasticPress(
        enabled: hasAnyEnabled && !reduced,
        maxGrowth: widget.expandSlots ? 8 : 6,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: prism.LiquidGlass(
                  style: glassStyle,
                  borderRadius: widget.borderRadius == null
                      ? null
                      : BorderRadius.circular(radius),
                  hold: outerHold,
                  steadyFrost: true,
                ),
              ),
            ),
            Positioned.fill(
              child: RepaintBoundary(
                child: _buildLiquidLens(
                  context,
                  totalWidth: totalWidth,
                  slotWidth: slotWidth,
                  reduced: reduced,
                ),
              ),
            ),
            Positioned.fill(child: innerInteractiveContent),
          ],
        ),
      ),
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
            mainAxisSize: widget.expandSlots
                ? MainAxisSize.max
                : MainAxisSize.min,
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
