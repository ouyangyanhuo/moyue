import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

/// Moyue's adaptive toggle switch backed by `prism_ui`'s [prism.Switch].
///
/// In Liquid Glass mode, pressing or dragging lifts the thumb into a clear
/// refractive glass lens over the track; in Ink Mode (`LiquidGlassScope`
/// disabled), it renders a crisp flat switch with zero motion blur.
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
    return Semantics(
      enabled: onChanged != null,
      toggled: value,
      label: semanticLabel,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: SizedBox(
        key: touchAreaKey,
        width: 56,
        height: 44,
        child: Align(
          alignment: Alignment.centerRight,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: ExcludeSemantics(
              child: prism.Switch(
                value: value,
                onChanged: onChanged,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
