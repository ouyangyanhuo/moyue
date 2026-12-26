import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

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
  late final Animation<double> _triggerMaterialize = ReverseAnimation(
    _expandController.drive(CurveTween(curve: const Interval(0.0, 0.30))),
  );
  late final Animation<double> _fieldMaterialize = _expandController.drive(
    CurveTween(
      curve: const Interval(0.12, 1.0, curve: MoyueMotion.continuityCurve),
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

    return AnimatedBuilder(
      animation: _expandController,
      builder: (context, _) {
        final raw = _expandController.value;
        final t = reduced || inkMode
            ? raw
            : MoyueMotion.continuityCurve.transform(raw);

        if (raw == 0 && !_expanded) {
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

        final expandRight = widget.expandRight;
        final directionSign = expandRight ? -1.0 : 1.0;
        final anchorAlignment = expandRight
            ? Alignment.centerLeft
            : Alignment.centerRight;
        final fieldDx = reduced || inkMode
            ? 0.0
            : (1.0 - t) * 32.0 * directionSign;
        final fieldScale = reduced || inkMode ? 1.0 : 0.90 + 0.10 * t;
        final closeProgress = reduced || inkMode
            ? t.clamp(0.0, 1.0)
            : ((t - 0.45) / 0.55).clamp(0.0, 1.0);
        final closeDx = reduced || inkMode
            ? 0.0
            : (1.0 - closeProgress) * 18.0 * directionSign;
        final triggerOpacity = (1.0 - t / 0.30).clamp(0.0, 1.0);
        final fieldAnimation = reduced ? _expandController : _fieldMaterialize;
        final closeAnimation = reduced ? _expandController : _closeMaterialize;

        Widget wrapMotion(Animation<double> animation, Widget child) {
          if (inkMode) return child;
          return prism.LiquidGlassFade(
            opacity: _expanded
                ? animation.drive(Tween<double>(begin: 0.01, end: 1.0))
                : animation,
            child: child,
          );
        }

        final motionHold = _expandController.isAnimating
            ? const EdgeInsets.symmetric(horizontal: 48)
            : EdgeInsets.zero;
        final fieldSlot = Expanded(
          child: wrapMotion(
            fieldAnimation,
            MoyueGlassMotionHold(
              margin: motionHold,
              child: Transform.translate(
                offset: Offset(fieldDx, 0),
                child: Transform.scale(
                  scale: fieldScale,
                  alignment: anchorAlignment,
                  child: _buildField(theme, colors, inkMode),
                ),
              ),
            ),
          ),
        );
        final closeSlot = wrapMotion(
          closeAnimation,
          MoyueGlassMotionHold(
            margin: motionHold,
            child: Transform.translate(
              offset: Offset(closeDx, 0),
              child: MoyueGlassIconButton(
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: _close,
                semanticLabel: context.l10n.closeSearch,
                size: 44,
                useOwnLayer: widget.useOwnLayer,
              ),
            ),
          ),
        );

        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): _close,
          },
          child: SizedBox(
            key: const ValueKey('expanded-search'),
            width: expandedWidth,
            height: 46,
            child: Stack(
              alignment: anchorAlignment,
              clipBehavior: Clip.none,
              children: [
                if (triggerOpacity > 0.01 && !inkMode)
                  IgnorePointer(
                    child: prism.LiquidGlassFade(
                      opacity: _triggerMaterialize,
                      child: MoyueGlassIconButton(
                        icon: const Icon(Icons.search_rounded),
                        onPressed: null,
                        semanticLabel: context.l10n.search,
                        size: 44,
                        useOwnLayer: widget.useOwnLayer,
                      ),
                    ),
                  ),
                IgnorePointer(
                  ignoring: !_expanded,
                  child: Row(
                    children: expandRight
                        ? [closeSlot, const SizedBox(width: 8), fieldSlot]
                        : [fieldSlot, const SizedBox(width: 8), closeSlot],
                  ),
                ),
              ],
            ),
          ),
        );
      },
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
    final ancestorHold = MoyueGlassMotionHold.of(context);
    return SizedBox(
      height: 46,
      child: LayoutBuilder(
        builder: (context, constraints) => prism.LiquidGlass(
          style: moyuePrismPillStyle(context),
          hold: MoyueGlassMotionHold.resolveRect(
            size: Size(
              constraints.hasBoundedWidth ? constraints.maxWidth : 200,
              46,
            ),
            ancestorMargin: ancestorHold,
          ),
          steadyFrost: true,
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
