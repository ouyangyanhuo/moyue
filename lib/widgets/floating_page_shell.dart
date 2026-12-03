import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/widgets/expandable_glass_search.dart';

/// 首页（阅读/订阅/设置）通用骨架。
///
/// 标题/副标题属于滚动内容（由 [FloatingPageTitle] 作为首个 sliver 提供，
/// 随页面滚动自然收起）；添加/搜索按钮固定在右上角浮层，保持 premium
/// 独立渲染，不与任何玻璃容器嵌套。
class FloatingPageShell extends StatefulWidget {
  const FloatingPageShell({
    required this.child,
    this.searchHint,
    this.onSearch,
    this.searchKey,
    this.showSearch = true,
    this.trailing,
    super.key,
  });

  /// 固定在右上角的操作按钮（如新建/删除）。
  final Widget? trailing;

  final String? searchHint;
  final ValueChanged<String>? onSearch;
  final GlobalKey<ExpandableGlassSearchState>? searchKey;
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
    if ((progress - _searchProgress.value).abs() > 0.005 ||
        progress == 0 ||
        progress == 1) {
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

    return _FloatingShellMetricsScope(
      searchProgress: _searchProgress,
      child: Stack(
        children: [
          Positioned.fill(child: widget.child),
          if (hasActions)
            Positioned(
              top: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0, 16, 18, 0),
                  child: AnimatedSwitcher(
                    duration: inkMode
                        ? Duration.zero
                        : reduced
                        ? MoyueMotion.reducedFade
                        : MoyueMotion.duration(
                            context,
                            const Duration(milliseconds: 240),
                          ),
                    switchInCurve: MoyueMotion.continuityCurve,
                    switchOutCurve: Curves.easeOut,
                    transitionBuilder: (child, animation) {
                      final isIncoming =
                          child.key ==
                          ValueKey(
                            '${widget.trailing != null}-${widget.showSearch}',
                          );
                      return AnimatedBuilder(
                        animation: animation,
                        child: child,
                        builder: (context, builtChild) {
                          final value = animation.value;
                          final scaled = inkMode || reduced
                              ? builtChild!
                              : Transform.scale(
                                  scale: 0.88 + 0.12 * value,
                                  alignment: Alignment.centerRight,
                                  child: builtChild,
                                );
                          return Opacity(
                            opacity: value.clamp(0.0, 1.0),
                            alwaysIncludeSemantics: isIncoming,
                            child: scaled,
                          );
                        },
                      );
                    },
                    child: Row(
                      key: ValueKey(
                        '${widget.trailing != null}-${widget.showSearch}',
                      ),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (widget.trailing != null) ...[
                          widget.trailing!,
                          if (widget.showSearch && widget.onSearch != null)
                            const SizedBox(width: 8),
                        ],
                        if (widget.showSearch && widget.onSearch != null)
                          ExpandableGlassSearch(
                            key: widget.searchKey,
                            hintText: widget.searchHint ?? '',
                            onChanged: widget.onSearch!,
                            onProgressChanged: _handleSearchProgress,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _FloatingShellMetricsScope extends InheritedWidget {
  const _FloatingShellMetricsScope({
    required this.searchProgress,
    required super.child,
  });

  final ValueListenable<double> searchProgress;

  static _FloatingShellMetricsScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FloatingShellMetricsScope>();

  @override
  bool updateShouldNotify(covariant _FloatingShellMetricsScope oldWidget) =>
      oldWidget.searchProgress != searchProgress;
}

/// 滚动区顶部的标题块：原始 PageHeading 几何，随页面滚动自然收起，
/// 并在搜索展开时前段淡出让位。
class FloatingPageTitle extends StatelessWidget {
  const FloatingPageTitle({
    required this.title,
    this.subtitle,
    this.reserveActions = true,
    super.key,
  });

  final String title;
  final String? subtitle;
  final bool reserveActions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasSubtitle = subtitle != null && subtitle!.trim().isNotEmpty;
    final metrics = _FloatingShellMetricsScope.maybeOf(context);
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);

    Widget content({required double opacity, required double titleDy}) =>
        Padding(
          // The status-bar inset belongs to the scrollable title rather than
          // the page viewport. The initial title remains clear of system
          // icons, while later content can scroll naturally behind the status
          // bar.
          padding: EdgeInsets.fromLTRB(
            22,
            MediaQuery.paddingOf(context).top + 20,
            reserveActions ? FloatingPageShell.actionsReserve : 22,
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
