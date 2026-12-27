import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/widgets/moyue_glass_lens.dart';
import 'package:moyue_application/widgets/moyue_glass_strip.dart';
import 'package:moyue_application/widgets/moyue_prism_popup_menu.dart';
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
    this.connectAbove = false,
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
  /// Bridge to the upper panel dynamically at the active lens position.
  final bool connectAbove;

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
    duration: const Duration(milliseconds: 140),
    bounce: 0.08,
  );
  static final _snappySpring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 280),
    bounce: 0.12,
  );
  static final _smoothSpring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 240),
  );

  late final _lensX = MoyueGlassSpring(
    this,
    widget.horizontalPadding + widget.itemWidth / 2,
  );
  late final _lensPresence = MoyueGlassSpring(this, 0);
  late final _motion = Listenable.merge([_lensX, _lensPresence]);
  final ValueNotifier<int?> _focusedIndex = ValueNotifier<int?>(null);

  int? _activePointer;
  double? _pointerDownX;
  bool _isDragging = false;

  void _setPresence(bool visible, {required bool reduced}) {
    final target = visible ? 1.0 : 0.0;
    if (reduced) {
      _lensPresence.jumpTo(target);
    } else {
      _lensPresence.springTo(target, visible ? _snappySpring : _smoothSpring);
    }
  }

  @override
  void didUpdateWidget(MoyueGlassActionGroup oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.actions.isEmpty) {
      _activePointer = null;
      _focusedIndex.value = null;
      _lensX.jumpTo(_lensX.value);
      _lensPresence.jumpTo(0);
      return;
    }
    if (_focusedIndex.value != null &&
        _focusedIndex.value! >= widget.actions.length) {
      _focusedIndex.value = null;
      _setPresence(false, reduced: moyueReduceMotionOf(context));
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
      _lensX.jumpTo(centerX);
    } else {
      _lensX.springTo(centerX, _snappySpring);
    }
    _setPresence(true, reduced: reduced);
    _focusedIndex.value = idx;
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
      _setPresence(false, reduced: reduced);
      _focusedIndex.value = null;
      return;
    }

    final firstCenter = _slotCenterX(0, slotWidth);
    final lastCenter = _slotCenterX(widget.actions.length - 1, slotWidth);
    final continuousX = event.localPosition.dx.clamp(firstCenter, lastCenter);
    final centerX = _slotCenterX(idx, slotWidth);
    final targetX = (reduced || !_isDragging) ? centerX : continuousX;

    if (reduced || _lensPresence.value < 0.08) {
      _lensX.jumpTo(targetX);
    } else {
      _lensX.springTo(targetX, _interactiveSpring);
    }
    // A quick return from outside must reverse the fade even while the lens
    // is still visible. Disabled slots never receive a release action.
    if (enabledIdx != null) {
      _setPresence(true, reduced: reduced);
      if (enabledIdx != _focusedIndex.value) HapticFeedback.selectionClick();
    }
    _focusedIndex.value = enabledIdx;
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
        _lensX.jumpTo(centerX);
      } else {
        _lensX.springTo(centerX, _snappySpring);
      }
    }
    _setPresence(false, reduced: reduced);
    _focusedIndex.value = null;
    if (targetIdx != null && targetIdx < widget.actions.length) {
      widget.actions[targetIdx].onPressed?.call();
    }
  }

  void _handlePointerCancel(PointerCancelEvent event, bool reduced) {
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    _pointerDownX = null;
    _isDragging = false;
    _setPresence(false, reduced: reduced);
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

    final isPopupSource = action.key is GlobalKey<MoyuePrismPopupSourceState>;
    final slotChild = isPopupSource
        ? MoyuePrismPopupSource(
            key: action.key,
            bare: true,
            child: animatedInner,
          )
        : animatedInner;

    if (inkMode) {
      return Semantics(
        button: true,
        enabled: enabled,
        label: action.semanticLabel,
        child: Tooltip(
          message: action.semanticLabel,
          excludeFromSemantics: true,
          child: InkResponse(
            key: isPopupSource ? null : action.key,
            onTap: action.onPressed,
            containedInkWell: true,
            customBorder: const RoundedRectangleBorder(),
            splashColor: resolvedForeground.withValues(alpha: 0.12),
            highlightColor: resolvedForeground.withValues(alpha: 0.08),
            child: SizedBox(
              width: widget.expandSlots ? null : slotWidth,
              height: widget.height,
              child: Center(child: slotChild),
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
          key: isPopupSource ? null : action.key,
          width: slotWidth,
          height: widget.height,
          child: Center(child: slotChild),
        ),
      ),
    );
  }

  Widget _buildLiquidLens({
    required double totalWidth,
    required double slotWidth,
    required bool reduced,
    required bool frostedBase,
  }) {
    final horizontalGrow = widget.expandSlots ? 12.0 : 8.0;
    final verticalGrow = widget.expandSlots ? 10.0 : 6.0;
    final restHeight = widget.height - 6;
    return IgnorePointer(
      child: MoyueGlassLensTrack(
        motion: _motion,
        barSize: Size(totalWidth, widget.height),
        restSize: Size(slotWidth, restHeight),
        shadowColor: Theme.of(context).colorScheme.shadow,
        shadowBlur: 12,
        shadowOffset: 3,
        frostedBase: frostedBase,
        frame: () {
          final lift = _lensPresence.value.clamp(0.0, 1.0);
          final growth = reduced ? 0.0 : lift;
          final stretch = reduced
              ? 0.0
              : (_lensX.velocity.abs() / 900.0).clamp(0.0, 0.22);
          return (
            center: _lensX.value.clamp(
              widget.horizontalPadding + slotWidth / 2 - 4,
              totalWidth - widget.horizontalPadding - slotWidth / 2 + 4,
            ),
            lift: lift,
            size: Size(
              (slotWidth + horizontalGrow * growth) * (1 + stretch),
              (restHeight + verticalGrow * growth) * (1 - stretch * 0.25),
            ),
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
        onPointerCancel: (e) => _handlePointerCancel(e, reduced),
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

    final stripGroup = MoyueGlassStrip.groupOf(context);
    final inStrip = stripGroup != null;
    return SizedBox(
      width: totalWidth,
      height: widget.height,
      child: prism.ElasticPress(
        enabled: hasAnyEnabled && !reduced,
        // Keep the outer pane stable while the lens crosses the slots.
        // Pulling the entire pill would invalidate the lens backdrop.
        pullPastEdges: true,
        maxGrowth: widget.expandSlots ? 8 : 6,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            if (inStrip)
              Positioned.fill(
                child: ListenableBuilder(
                  listenable: widget.connectAbove ? _motion : _lensPresence,
                  builder: (_, _) => MoyueGlassSlot(
                    style: glassStyle,
                    lift: _lensPresence.value.clamp(0.0, 1.0),
                    anchors: widget.connectAbove
                        ? (
                            count: widget.actions.length,
                            inset: widget.horizontalPadding,
                          )
                        : null,
                    anchorX: widget.connectAbove ? _lensX.value : null,
                  ),
                ),
              )
            else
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
                child: prism.LiquidGlassGroup(
                  shared: widget.connectAbove ? stripGroup : null,
                  child: _buildLiquidLens(
                    totalWidth: totalWidth,
                    slotWidth: slotWidth,
                    reduced: reduced,
                    frostedBase: widget.connectAbove && stripGroup != null,
                  ),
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
      // LayoutBuilder schedules layout when a descendant animation ticks.
      // Tight constraints stop that work here instead of relaying it to the
      // reader, which would repaint the backdrop on every drag frame.
      final padding = widget.horizontalPadding * 2;
      return LimitedBox(
        maxWidth: padding + widget.actions.length * widget.itemWidth,
        child: SizedBox(
          width: double.infinity,
          height: widget.height,
          child: RepaintBoundary(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final slotWidth = (width - padding) / widget.actions.length;
                return _buildGlassPill(
                  context,
                  totalWidth: width,
                  slotWidth: math.max(1, slotWidth),
                  reduced: reduced,
                );
              },
            ),
          ),
        ),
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
