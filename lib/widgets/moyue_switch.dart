import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';

class MoyueSwitch extends StatelessWidget {
  const MoyueSwitch({
    super.key,
    this.touchAreaKey,
    required this.value,
    required this.onChanged,
    required this.semanticLabel,
  });

  final Key? touchAreaKey;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final inkMode = MoyueMotion.isInkModeOf(context);
    return Semantics(
      enabled: onChanged != null,
      toggled: value,
      label: semanticLabel,
      child: SizedBox(
        key: touchAreaKey,
        width: 56,
        height: 44,
        child: Align(
          alignment: Alignment.centerRight,
          child: ExcludeSemantics(
            child: GlassSwitch(
              value: value,
              onChanged: onChanged,
              width: 56,
              height: 25,
              activeColor: inkMode ? colors.onSurface : colors.primary,
              inactiveColor: inkMode
                  ? colors.outlineVariant
                  : colors.outlineVariant.withValues(alpha: 0.55),
              thumbColor: inkMode ? colors.surface : Colors.white,
              useOwnLayer: true,
              settings: moyueGlassSettings(context),
            ),
          ),
        ),
      ),
    );
  }
}
