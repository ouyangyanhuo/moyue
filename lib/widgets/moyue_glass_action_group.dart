import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';

/// A single icon action rendered inside a [MoyueGlassActionGroup] pill.
class MoyueGlassGroupAction {
  const MoyueGlassGroupAction({
    required this.icon,
    required this.semanticLabel,
    required this.onPressed,
    this.foregroundColor,
    this.key,
  });

  final Widget icon;
  final String semanticLabel;
  final VoidCallback? onPressed;
  final Color? foregroundColor;
  final Key? key;
}

/// iOS-style unified Liquid Glass capsule grouping multiple icon actions into a
/// single continuous pill surface (and a crisp bordered flat bar in Ink Mode).
class MoyueGlassActionGroup extends StatelessWidget {
  const MoyueGlassActionGroup({
    required this.actions,
    this.height = 44,
    this.itemWidth = 40,
    this.iconSize = 21,
    this.horizontalPadding = 4,
    this.useOwnLayer = true,
    this.settings,
    super.key,
  });

  final List<MoyueGlassGroupAction> actions;
  final double height;
  final double itemWidth;
  final double iconSize;
  final double horizontalPadding;
  final bool useOwnLayer;
  final LiquidGlassSettings? settings;

  Widget _buildActionSlot(
    BuildContext context,
    MoyueGlassGroupAction action, {
    required bool inkMode,
  }) {
    final colors = Theme.of(context).colorScheme;
    final enabled = action.onPressed != null;
    final resolvedForeground = action.foregroundColor ?? colors.onSurface;
    final iconColor = enabled
        ? resolvedForeground
        : resolvedForeground.withValues(alpha: 0.38);
    final iconShadows = inkMode || action.foregroundColor == null
        ? null
        : [
            Shadow(
              color: resolvedForeground.computeLuminance() > 0.5
                  ? const Color(0x55000000)
                  : const Color(0x45FFFFFF),
              blurRadius: 4,
            ),
          ];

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
          customBorder: inkMode
              ? const RoundedRectangleBorder()
              : const CircleBorder(),
          splashColor: resolvedForeground.withValues(alpha: 0.12),
          highlightColor: resolvedForeground.withValues(alpha: 0.08),
          child: SizedBox(
            width: itemWidth,
            height: height,
            child: Center(
              child: IconTheme(
                data: IconThemeData(
                  color: iconColor,
                  size: iconSize,
                  shadows: iconShadows,
                ),
                child: action.icon,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final inkMode = Theme.of(context).extension<MoyueInkTheme>()?.enabled ?? false;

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
          height: height,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < actions.length; i++) ...[
                if (i > 0)
                  Container(
                    width: 0.7,
                    height: height * 0.54,
                    color: colors.onSurface.withValues(alpha: 0.22),
                  ),
                _buildActionSlot(context, actions[i], inkMode: true),
              ],
            ],
          ),
        ),
      );
    }

    final radius = height / 2;
    final effectiveSettings = (settings ?? moyueGlassSettings(context))
        .copyWith(shadowElevation: 0, shadow: const []);

    return GlassContainer(
      height: height,
      useOwnLayer: useOwnLayer,
      quality: GlassQuality.premium,
      platformViewBackdrop: false,
      settings: useOwnLayer ? effectiveSettings : null,
      shape: LiquidRoundedSuperellipse(borderRadius: radius),
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final action in actions)
                  _buildActionSlot(context, action, inkMode: false),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
