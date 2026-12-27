import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';

int nearestWheelIndex(List<double> values, double value) {
  var result = 0;
  var distance = double.infinity;
  for (var i = 0; i < values.length; i++) {
    final diff = (values[i] - value).abs();
    if (diff < distance) {
      result = i;
      distance = diff;
    }
  }
  return result;
}

typedef WheelOption<T> = ({T value, String title, String? description});

class MoyueWheelSheet<T> extends StatefulWidget {
  const MoyueWheelSheet({
    required this.title,
    required this.wheelKey,
    required this.initialIndex,
    required this.options,
    this.tapToSelect = false,
    this.tabularFigures = false,
    super.key,
  });

  final String title;
  final Key wheelKey;
  final int initialIndex;
  final List<WheelOption<T>> options;
  final bool tapToSelect;
  final bool tabularFigures;

  @override
  State<MoyueWheelSheet<T>> createState() => _MoyueWheelSheetState<T>();
}

class _MoyueWheelSheetState<T> extends State<MoyueWheelSheet<T>> {
  late final FixedExtentScrollController _controller;
  late final ValueNotifier<int> _selectedIndex;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialIndex.clamp(0, widget.options.length - 1);
    _controller = FixedExtentScrollController(initialItem: initial);
    _selectedIndex = ValueNotifier(initial);
  }

  @override
  void dispose() {
    _selectedIndex.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _select(int index) {
    if (_selectedIndex.value == index) return;
    if (widget.tapToSelect) HapticFeedback.selectionClick();
    _selectedIndex.value = index;
  }

  void _scrollTo(int index) {
    final duration = MoyueMotion.duration(
      context,
      const Duration(milliseconds: 200),
    );
    if (duration == Duration.zero) {
      _controller.jumpToItem(index);
    } else {
      _controller.animateToItem(
        index,
        duration: duration,
        curve: Curves.easeOutCubic,
      );
    }
  }

  Widget _option(int index, bool selected) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final ink = MoyueMotion.isInkModeOf(context);
    final activeColor = ink ? colors.onSurface : colors.onSecondaryContainer;
    final item = Semantics(
      selected: selected,
      child: Container(
        width: 216,
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: selected
            ? BoxDecoration(
                color: ink ? colors.surface : colors.secondaryContainer,
                borderRadius: BorderRadius.circular(ink ? 4 : 18),
                border: ink ? Border.all(color: colors.onSurface) : null,
              )
            : null,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                widget.options[index].title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: selected
                      ? activeColor
                      : colors.onSurfaceVariant.withValues(alpha: 0.44),
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  fontFeatures: widget.tabularFigures
                      ? const [FontFeature.tabularFigures()]
                      : null,
                ),
              ),
            ),
            if (selected) ...[
              const SizedBox(width: 8),
              Icon(Icons.check_rounded, size: 18, color: activeColor),
            ],
          ],
        ),
      ),
    );
    if (!widget.tapToSelect) return Center(child: item);
    return Center(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: selected ? null : () => _scrollTo(index),
        child: item,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasDescription = widget.options.first.description != null;
    return SizedBox(
      height: hasDescription ? 400 : 360,
      child: Column(
        children: [
          Text(widget.title, style: theme.textTheme.titleLarge),
          if (hasDescription) ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: ValueListenableBuilder<int>(
                valueListenable: _selectedIndex,
                builder: (_, index, _) => Text(
                  widget.options[index].description!,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
              ),
            ),
          ],
          SizedBox(height: hasDescription ? 6 : 8),
          // 快速滚动时只更新选项和说明，保持滚轮与 delegate 不变。
          Expanded(
            child: ListWheelScrollView.useDelegate(
              key: widget.wheelKey,
              controller: _controller,
              itemExtent: 56,
              physics: const FixedExtentScrollPhysics(),
              diameterRatio: 1.55,
              onSelectedItemChanged: _select,
              childDelegate: ListWheelChildBuilderDelegate(
                childCount: widget.options.length,
                builder: (_, index) => ValueListenableBuilder<int>(
                  valueListenable: _selectedIndex,
                  builder: (_, current, _) => _option(index, current == index),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(
                  context,
                  widget.options[_controller.selectedItem].value,
                ),
                child: Text(context.l10n.apply),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
