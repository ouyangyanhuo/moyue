import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/widgets/expandable_glass_search.dart';
import 'package:moyue_application/widgets/moyue_glass_strip.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

/// 首页（阅读/订阅/设置）通用骨架。
///
/// 标题/副标题属于滚动内容（由 [FloatingPageTitle] 作为首个 sliver 提供，
/// 随页面滚动自然收起），相邻操作按钮共享背景采样。
class FloatingPageShell extends StatefulWidget {
  const FloatingPageShell({
    required this.child,
    this.searchHint,
    this.onSearch,
    this.showSearch = true,
    this.trailing,
    this.trailingActionCount = 0,
    this.actionsHorizontalInset,
    super.key,
  });

  /// 固定在操作区浮层上的按钮组（如多选操作）。
  final Widget? trailing;

  /// [trailing] 中包含的操作按钮个数，用于在左手模式下精确计算标题避让宽度。
  final int trailingActionCount;

  /// 宽屏居中版心时操作浮层的水平边距，默认 18.0。
  final double? actionsHorizontalInset;

  final String? searchHint;
  final ValueChanged<String>? onSearch;
  final bool showSearch;

  /// 页面滚动内容，通常是 CustomScrollView。
  final Widget child;

  /// 标题区为右侧按钮预留的宽度（搜索 44 + 间距 8 + 操作 44 + 边距）。
  static const double actionsReserve = 124;

  @override
  State<FloatingPageShell> createState() => _FloatingPageShellState();
}

class _FloatingPageShellState extends State<FloatingPageShell> {
  final ValueNotifier<double> _searchProgress = ValueNotifier<double>(0);

  @override
  void didUpdateWidget(covariant FloatingPageShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.showSearch && _searchProgress.value != 0) {
      _searchProgress.value = 0;
    }
  }

  @override
  void dispose() {
    _searchProgress.dispose();
    super.dispose();
  }

  void _handleSearchProgress(double progress) {
    // The title has completely faded by 35%. Leave its layer alone afterward.
    progress = math.min(0.35, progress);
    if ((progress - _searchProgress.value).abs() > 0.005 ||
        progress == 0 ||
        progress == 0.35) {
      _searchProgress.value = progress;
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasActions =
        widget.trailing != null ||
        (widget.showSearch && widget.onSearch != null);
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    final leftHanded = DisplayPreferencesScope.isLeftHandedOf(context);
    final hasSearch = widget.showSearch && widget.onSearch != null;

    final searchWidget = hasSearch
        ? ExpandableGlassSearch(
            hintText: widget.searchHint ?? '',
            onChanged: widget.onSearch!,
            onProgressChanged: _handleSearchProgress,
            expandRight: leftHanded,
          )
        : null;

    final actionsChild = Row(
      key: ValueKey(
        '${widget.trailing != null}-${widget.showSearch}-$leftHanded',
      ),
      mainAxisSize: MainAxisSize.min,
      children: leftHanded
          ? [
              ?searchWidget,
              if (searchWidget != null && widget.trailing != null)
                const SizedBox(width: 8),
              ?widget.trailing,
            ]
          : [
              if (widget.trailing != null) ...[
                widget.trailing!,
                if (searchWidget != null) const SizedBox(width: 8),
              ],
              ?searchWidget,
            ],
    );

    final actionEdgeInset = widget.actionsHorizontalInset ?? 18.0;
    final actionsOverlay = Positioned(
      top: 0,
      left: leftHanded ? 0 : null,
      right: leftHanded ? null : 0,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: leftHanded
              ? EdgeInsets.fromLTRB(actionEdgeInset, 16, 0, 0)
              : EdgeInsets.fromLTRB(0, 16, actionEdgeInset, 0),
          child: _MaterializeGlassActionSwitcher(
            inkMode: inkMode,
            reduced: reduced,
            alignment: leftHanded
                ? Alignment.centerLeft
                : Alignment.centerRight,
            child: !inkMode && !hasSearch && widget.trailingActionCount > 1
                ? MoyueGlassStrip(child: actionsChild)
                : actionsChild,
          ),
        ),
      ),
    );

    final Widget content = Stack(
      children: [
        Positioned.fill(child: RepaintBoundary(child: widget.child)),
        if (hasActions) actionsOverlay,
      ],
    );

    final activeActionCount =
        (widget.trailing != null
            ? (widget.trailingActionCount > 0 ? widget.trailingActionCount : 1)
            : 0) +
        (hasSearch ? 1 : 0);
    final stackTitleBelowActions = leftHanded && activeActionCount >= 3;
    final leftTitleInset = leftHanded && activeActionCount > 0 && !stackTitleBelowActions
        ? actionEdgeInset + activeActionCount * 44.0 + (activeActionCount - 1) * 8.0 + 14.0
        : null;

    return _FloatingShellMetricsScope(
      searchProgress: _searchProgress,
      leftTitleInset: leftTitleInset,
      stackTitleBelowActions: stackTitleBelowActions,
      child: content,
    );
  }
}

class _FloatingShellMetricsScope extends InheritedWidget {
  const _FloatingShellMetricsScope({
    required this.searchProgress,
    required this.leftTitleInset,
    required this.stackTitleBelowActions,
    required super.child,
  });

  final ValueListenable<double> searchProgress;
  final double? leftTitleInset;
  final bool stackTitleBelowActions;

  static _FloatingShellMetricsScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FloatingShellMetricsScope>();

  @override
  bool updateShouldNotify(covariant _FloatingShellMetricsScope oldWidget) =>
      oldWidget.searchProgress != searchProgress ||
      oldWidget.leftTitleInset != leftTitleInset ||
      oldWidget.stackTitleBelowActions != stackTitleBelowActions;
}

/// Replaces floating glass action rows without overlapping old and new
/// [GlassQuality.premium] surfaces inside the same [GlassBackdropGroup.hoisted],
/// then materializes the incoming row smoothly into place.
class _MaterializeGlassActionSwitcher extends StatefulWidget {
  const _MaterializeGlassActionSwitcher({
    required this.child,
    required this.inkMode,
    required this.reduced,
    this.alignment = Alignment.centerRight,
  });

  final Widget child;
  final bool inkMode;
  final bool reduced;
  final Alignment alignment;

  @override
  State<_MaterializeGlassActionSwitcher> createState() =>
      _MaterializeGlassActionSwitcherState();
}

class _MaterializeGlassActionSwitcherState
    extends State<_MaterializeGlassActionSwitcher>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: 1.0,
  );
  late final CurvedAnimation _curved = CurvedAnimation(
    parent: _controller,
    curve: MoyueMotion.continuityCurve,
  );
  late Widget _displayed = widget.child;

  Duration _enterDuration(BuildContext context) {
    if (widget.inkMode) return Duration.zero;
    if (widget.reduced) return MoyueMotion.reducedFade;
    return MoyueMotion.duration(context, const Duration(milliseconds: 200));
  }

  @override
  void didUpdateWidget(covariant _MaterializeGlassActionSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    final keyChanged = _displayed.key != widget.child.key;
    _displayed = widget.child;
    if (widget.inkMode) {
      _controller.value = 1.0;
      return;
    }
    if (keyChanged) {
      _controller.duration = _enterDuration(context);
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.inkMode) return _displayed;
    final faded = prism.LiquidGlassFade(
      // Keep minimum alpha above 0 during the enter swap so newly mounted
      // action buttons remain immediately discoverable to semantics on frame 0.
      opacity: _curved.drive(Tween<double>(begin: 0.02, end: 1.0)),
      child: _displayed,
    );
    if (widget.reduced) return faded;
    return ScaleTransition(
      scale: _curved.drive(Tween<double>(begin: 0.90, end: 1.0)),
      alignment: widget.alignment,
      child: faded,
    );
  }
}

/// 滚动区顶部的标题块：原始 PageHeading 几何，随页面滚动自然收起，
/// 并在搜索展开时前段淡出让位。
class FloatingPageTitle extends StatelessWidget {
  const FloatingPageTitle({
    required this.title,
    this.subtitle,
    this.reserveActions = true,
    this.horizontalInset,
    super.key,
  });

  final String title;
  final String? subtitle;
  final bool reserveActions;
  final double? horizontalInset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasSubtitle = subtitle != null && subtitle!.trim().isNotEmpty;
    final metrics = _FloatingShellMetricsScope.maybeOf(context);
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    final leftHanded = DisplayPreferencesScope.isLeftHandedOf(context);
    final stackBelow = leftHanded && reserveActions && (metrics?.stackTitleBelowActions ?? false);
    final baseHorizontal = horizontalInset ?? 22.0;
    final leftInset = !leftHanded || !reserveActions || stackBelow
        ? baseHorizontal
        : math.max(baseHorizontal, metrics?.leftTitleInset ?? 76.0);
    final topInset =
        MediaQuery.paddingOf(context).top + (stackBelow ? 72.0 : 20.0);
    final rightInset = !leftHanded && reserveActions
        ? baseHorizontal + FloatingPageShell.actionsReserve - 22.0
        : baseHorizontal;

    Widget content({required double opacity, required double titleDy}) =>
        Padding(
          // The status-bar inset belongs to the scrollable title rather than
          // the page viewport. The initial title remains clear of system
          // icons, while later content can scroll naturally behind the status
          // bar.
          padding: EdgeInsets.fromLTRB(
            leftInset,
            topInset,
            rightInset,
            hasSubtitle ? 10 : 8,
          ),
          child: Opacity(
            opacity: opacity,
            child: Transform.translate(
              offset: Offset(0, titleDy),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.headlineLarge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (hasSubtitle) ...[
                    const SizedBox(height: 5),
                    Text(
                      subtitle!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 13.5,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );

    if (metrics == null) {
      return content(opacity: 1, titleDy: 0);
    }

    return ValueListenableBuilder<double>(
      valueListenable: metrics.searchProgress,
      builder: (context, search, _) {
        final searchFade = (1.0 - search / 0.35).clamp(0.0, 1.0);
        final titleDy = inkMode || reduced ? 0.0 : -6.0 * search;
        return content(opacity: searchFade, titleDy: titleDy);
      },
    );
  }
}
