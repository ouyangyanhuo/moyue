import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/widgets/moyue_glass_strip.dart';

class ExpandableGlassSearch extends StatefulWidget {
  const ExpandableGlassSearch({
    required this.hintText,
    required this.onChanged,
    this.onProgressChanged,
    this.expandedWidth,
    this.triggerKey,
    this.initialQuery,
    this.useOwnLayer = true,
    this.expandRight = false,
    super.key,
  });

  final String hintText;
  final ValueChanged<String> onChanged;
  final ValueChanged<double>? onProgressChanged;

  /// 展开态总宽度（输入框 + 间距 + 关闭按钮）；不传时沿用首页默认宽度计算。
  final double? expandedWidth;

  /// 收起态搜索触发按钮的 Key；不传时默认 `ValueKey('round-search-button')`。
  final Key? triggerKey;

  /// 非空时初始化为已展开并预填该关键词（不自动弹出软键盘，便于直接浏览结果）。
  final String? initialQuery;
  final bool useOwnLayer;

  /// 为 `true` 时锚定在左侧并向右展开（左手模式）。
  final bool expandRight;

  @override
  State<ExpandableGlassSearch> createState() => ExpandableGlassSearchState();
}

class ExpandableGlassSearchState extends State<ExpandableGlassSearch>
    with SingleTickerProviderStateMixin {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  final _triggerFocusNode = FocusNode();
  late final AnimationController _expandController = AnimationController(
    vsync: this,
  );
  late final Animation<double> _shapeProgress = _expandController.drive(
    CurveTween(curve: MoyueMotion.continuityCurve),
  );
  late final Animation<double> _triggerMaterialize = ReverseAnimation(
    _expandController.drive(CurveTween(curve: const Interval(0.0, 0.30))),
  );
  late final Animation<double> _fieldMaterialize = _expandController.drive(
    CurveTween(
      curve: const Interval(0.40, 0.90, curve: MoyueMotion.continuityCurve),
    ),
  );
  late final Animation<double> _closeMaterialize = _expandController.drive(
    CurveTween(
      curve: const Interval(0.45, 1.0, curve: MoyueMotion.continuityCurve),
    ),
  );
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialQuery?.trim() ?? '';
    if (initial.isNotEmpty) {
      _controller.text = initial;
      _expanded = true;
      _expandController.value = 1;
    }
    _expandController.addListener(_notifyProgress);
  }

  void _notifyProgress() {
    widget.onProgressChanged?.call(_expandController.value);
    if (!_expanded && _expandController.value == 0) {
      setState(() {}); // Remove the input only once the closing motion ends.
    }
  }

  @override
  void dispose() {
    _expandController.removeListener(_notifyProgress);
    _expandController.dispose();
    _controller.dispose();
    _focusNode.dispose();
    _triggerFocusNode.dispose();
    super.dispose();
  }

  Duration _openDuration(BuildContext context) {
    if (MoyueMotion.isInkModeOf(context)) return Duration.zero;
    if (moyueReduceMotionOf(context)) return MoyueMotion.reducedFade;
    return MoyueMotion.duration(context, const Duration(milliseconds: 380));
  }

  Duration _closeDuration(BuildContext context) {
    if (MoyueMotion.isInkModeOf(context)) return Duration.zero;
    if (moyueReduceMotionOf(context)) return MoyueMotion.reducedFade;
    return MoyueMotion.duration(context, const Duration(milliseconds: 300));
  }

  void open() {
    if (_expanded) {
      _focusNode.requestFocus();
      return;
    }
    setState(() => _expanded = true);
    final duration = _openDuration(context);
    if (duration == Duration.zero) {
      _expandController.value = 1;
    } else {
      _expandController.duration = duration;
      _expandController.forward();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _expanded) _focusNode.requestFocus();
    });
  }

  void _close() {
    _controller.clear();
    widget.onChanged('');
    _focusNode.unfocus();
    setState(() => _expanded = false);
    final duration = _closeDuration(context);
    if (duration == Duration.zero) {
      _expandController.value = 0;
    } else {
      _expandController.reverseDuration = duration;
      _expandController.reverse();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_expanded) _triggerFocusNode.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = theme.extension<MoyueInkTheme>()?.enabled ?? false;
    final reduced = moyueReduceMotionOf(context);
    final expandedWidth =
        widget.expandedWidth ??
        (MediaQuery.sizeOf(context).width - 36).clamp(160.0, 268.0);

    final anchor = widget.expandRight
        ? Alignment.centerLeft
        : Alignment.centerRight;
    if (!_expanded && _expandController.value == 0) {
      return Focus(
        focusNode: _triggerFocusNode,
        child: MoyueGlassIconButton(
          key: widget.triggerKey ?? const ValueKey('round-search-button'),
          icon: const Icon(Icons.search_rounded),
          onPressed: open,
          semanticLabel: context.l10n.search,
          size: 44,
          useOwnLayer: widget.useOwnLayer,
        ),
      );
    }
    final field = Expanded(
      child: FadeTransition(
        opacity: reduced ? _expandController : _fieldMaterialize,
        child: _buildField(theme, colors, inkMode),
      ),
    );
    final close = FadeTransition(
      opacity: reduced ? _expandController : _closeMaterialize,
      alwaysIncludeSemantics: true,
      child: MoyueGlassIconButton(
        icon: const Icon(Icons.close_rounded, size: 20),
        onPressed: _close,
        semanticLabel: context.l10n.closeSearch,
        size: 44,
        useOwnLayer: widget.useOwnLayer,
      ),
    );
    final foreground = Stack(
      alignment: anchor,
      children: [
        IgnorePointer(
          ignoring: !_expanded,
          child: Row(
            textDirection: TextDirection.ltr,
            children: widget.expandRight
                ? [close, const SizedBox(width: 8), field]
                : [field, const SizedBox(width: 8), close],
          ),
        ),
        if (!reduced && !inkMode)
          IgnorePointer(
            child: AnimatedBuilder(
              animation: _triggerMaterialize,
              child: FadeTransition(
                opacity: _triggerMaterialize,
                child: const SizedBox.square(
                  dimension: 44,
                  child: Icon(Icons.search_rounded),
                ),
              ),
              builder: (_, trigger) => _triggerMaterialize.value > 0
                  ? trigger!
                  : const SizedBox.shrink(),
            ),
          ),
      ],
    );
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
      child: SizedBox(
        key: const ValueKey('expanded-search'),
        width: expandedWidth,
        height: 46,
        child: inkMode
            ? foreground
            : MoyueGlassStrip(
                searchProgress: reduced
                    ? const AlwaysStoppedAnimation(1.0)
                    : _shapeProgress,
                expandRight: widget.expandRight,
                child: foreground,
              ),
      ),
    );
  }

  Widget _buildField(ThemeData theme, ColorScheme colors, bool inkMode) {
    if (inkMode) {
      return SizedBox(
        height: 44,
        child: TextField(
          controller: _controller,
          focusNode: _focusNode,
          onChanged: _handleChanged,
          style: theme.textTheme.bodyMedium,
          decoration: InputDecoration(
            hintText: widget.hintText,
            isDense: true,
            filled: true,
            fillColor: colors.surface,
            contentPadding: EdgeInsets.symmetric(
              horizontal: widget.expandRight ? 14 : 10,
              vertical: 10,
            ),
            prefixIcon: widget.expandRight
                ? null
                : Icon(
                    Icons.search_rounded,
                    size: 19,
                    color: colors.onSurfaceVariant,
                  ),
            suffixIcon: _controller.text.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.cancel_rounded, size: 18),
                    onPressed: _clear,
                  ),
          ),
        ),
      );
    }
    return SizedBox(
      height: 46,
      child: MoyueGlassSlot(
        style: moyuePrismPillStyle(context),
        child: Padding(
          padding: EdgeInsets.only(
            left: widget.expandRight ? 16 : 12,
            right: _controller.text.isEmpty ? 14 : 6,
          ),
          child: Row(
            children: [
              if (!widget.expandRight) ...[
                Icon(
                  Icons.search_rounded,
                  size: 19,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _focusNode,
                  onChanged: _handleChanged,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurface,
                  ),
                  cursorColor: colors.primary,
                  decoration: InputDecoration(
                    hintText: widget.hintText,
                    hintStyle: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                    isCollapsed: true,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
              if (_controller.text.isNotEmpty)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _clear,
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Icon(
                      Icons.cancel_rounded,
                      size: 18,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _handleChanged(String value) {
    setState(() {});
    widget.onChanged(value);
  }

  void _clear() {
    _controller.clear();
    widget.onChanged('');
    setState(() {});
  }
}
