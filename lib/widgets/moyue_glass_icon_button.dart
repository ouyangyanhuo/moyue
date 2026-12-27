import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/widgets/moyue_glass_strip.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

/// Moyue's standalone circular liquid glass icon button.
///
/// Renders via `prism_ui`'s shared [prism.LiquidGlassHost] refraction atlas
/// with [prism.ElasticPress] spring swell and touch-tracked press glow, and
/// falls back to a crisp flat bordered button in Ink Mode.
class MoyueGlassIconButton extends StatefulWidget {
  const MoyueGlassIconButton({
    required this.icon,
    required this.onPressed,
    required this.semanticLabel,
    this.onLongPress,
    this.size = 44,
    this.useOwnLayer = true,
    this.style,
    this.foregroundColor,
    super.key,
  });

  final Widget icon;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final String semanticLabel;
  final double size;
  final bool useOwnLayer;
  final prism.LiquidGlassStyle? style;
  final Color? foregroundColor;

  @override
  State<MoyueGlassIconButton> createState() => _MoyueGlassIconButtonState();
}

class _MoyueGlassIconButtonState extends State<MoyueGlassIconButton> {
  int? _activePointer;

  bool get _pressed => _activePointer != null;

  void _handlePointerDown(PointerDownEvent event) {
    if (_activePointer != null || widget.onPressed == null) return;
    setState(() => _activePointer = event.pointer);
  }

  void _handlePointerEnd(PointerEvent event) {
    if (event.pointer != _activePointer) return;
    setState(() => _activePointer = null);
  }

  @override
  void didUpdateWidget(MoyueGlassIconButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onPressed == null && _activePointer != null) {
      _activePointer = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = theme.extension<MoyueInkTheme>()?.enabled ?? false;
    final onSurface = colors.onSurface;
    final resolvedForeground = widget.foregroundColor ?? onSurface;
    final iconColor = enabled
        ? resolvedForeground
        : resolvedForeground.withValues(alpha: 0.38);

    if (inkMode) {
      return Semantics(
        button: true,
        enabled: enabled,
        label: widget.semanticLabel,
        child: Material(
          color: colors.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
            side: BorderSide(
              color: enabled ? colors.onSurface : colors.outlineVariant,
              width: 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onPressed,
            onLongPress: widget.onLongPress == null
                ? null
                : () {
                    HapticFeedback.mediumImpact();
                    widget.onLongPress!();
                  },
            child: SizedBox(
              width: widget.size,
              height: widget.size,
              child: Center(
                child: IconTheme(
                  data: IconThemeData(
                    color: iconColor,
                    size: widget.size * 0.48,
                  ),
                  child: widget.icon,
                ),
              ),
            ),
          ),
        ),
      );
    }

    final reduced = moyueReduceMotionOf(context);
    final glassStyle = widget.style ?? moyuePrismRegularStyle(context);
    final hold = MoyueGlassMotionHold.resolveRect(
      size: Size.square(widget.size),
      // ElasticPress(maxGrowth: 8) expands at most 4dp per side.
      localMargin: enabled && !reduced
          ? const EdgeInsets.all(6)
          : EdgeInsets.zero,
      ancestorMargin: MoyueGlassMotionHold.of(context),
    );

    final foreground = Center(
      child: IconTheme(
        data: IconThemeData(
          color: iconColor,
          size: widget.size * 0.5,
          shadows: enabled
              ? moyueGlassContrastShadows(widget.foregroundColor)
              : null,
        ),
        child: widget.icon,
      ),
    );
    final inStrip = MoyueGlassStrip.contains(context);
    final glassPane = SizedBox.square(
      dimension: widget.size,
      child: inStrip
          ? MoyueGlassSlot(style: glassStyle, child: foreground)
          : prism.LiquidGlass(
              style: glassStyle,
              hold: hold,
              steadyFrost: true,
              pressed: enabled && _pressed,
              child: foreground,
            ),
    );

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.semanticLabel,
      onTap: enabled ? widget.onPressed : null,
      onLongPress: enabled && widget.onLongPress != null
          ? widget.onLongPress
          : null,
      child: Tooltip(
        message: widget.semanticLabel,
        excludeFromSemantics: true,
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
          child: prism.ElasticPress(
            enabled: enabled && !reduced,
            maxGrowth: 8,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: inStrip ? null : _handlePointerDown,
              onPointerUp: _handlePointerEnd,
              onPointerCancel: _handlePointerEnd,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: enabled ? widget.onPressed : null,
                onLongPress: !enabled || widget.onLongPress == null
                    ? null
                    : () {
                        HapticFeedback.mediumImpact();
                        widget.onLongPress!();
                      },
                child: glassPane,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
