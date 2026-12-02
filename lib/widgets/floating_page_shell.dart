import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/widgets/expandable_glass_search.dart';
import 'package:moyue_application/widgets/moyue_glass_title_pill.dart';

/// 首页（阅读/订阅/设置）通用骨架。
///
/// 标题/副标题属于滚动内容（由 [FloatingPageTitle] 作为首个 sliver 提供），
/// 随页面滚动平滑收入顶栏居中胶囊；添加/搜索按钮固定在右上角浮层，保持
/// premium 独立渲染，不与任何玻璃容器嵌套。
class FloatingPageShell extends StatefulWidget {
  const FloatingPageShell({
    required this.child,
    this.title,
    this.searchHint,
    this.onSearch,
    this.searchKey,
    this.showSearch = true,
    this.trailing,
    super.key,
  });

  /// 可选顶栏收起标题：页面向下滚动时，大标题平滑收入顶部控件行居中显示。
  final String? title;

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
  static const double _collapseDistance = 56.0;

  final ValueNotifier<double> _scrollCollapse = ValueNotifier<double>(0);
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
    _scrollCollapse.dispose();
    _searchProgress.dispose();
    super.dispose();
  }

  bool _handleScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    final next = (notification.metrics.pixels / _collapseDistance).clamp(
      0.0,
      1.0,
    );
    if ((next - _scrollCollapse.value).abs() > 0.008 ||
        next == 0 ||
        next == 1) {
      _scrollCollapse.value = next;
    }
    return false;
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
    final collapsedTitle = widget.title?.trim();
    final hasCollapsedTitle =
        collapsedTitle != null && collapsedTitle.isNotEmpty;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);

    return _FloatingShellMetricsScope(
      scrollCollapse: _scrollCollapse,
      searchProgress: _searchProgress,
      hasCollapsedTitle: hasCollapsedTitle,
      child: Stack(
        children: [
          Positioned.fill(
            child: NotificationListener<ScrollNotification>(
              onNotification: _handleScroll,
              child: widget.child,
            ),
          ),
          if (hasCollapsedTitle)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
                  child: ListenableBuilder(
                    listenable: Listenable.merge([
                      _scrollCollapse,
                      _searchProgress,
                    ]),
                    builder: (context, _) {
                      final collapse = _scrollCollapse.value;
                      final search = _searchProgress.value;
                      final searchFade = (1.0 - search / 0.30).clamp(0.0, 1.0);
                      final showProgress = inkMode || reduced
                          ? (collapse >= 0.65 ? 1.0 : 0.0)
                          : ((collapse - 0.45) / 0.55).clamp(0.0, 1.0);
                      final opacity = showProgress * searchFade;
                      if (opacity <= 0.01) return const SizedBox.shrink();
                      final dy = inkMode || reduced
                          ? 0.0
                          : (1.0 - showProgress) * 10.0;
                      final scale = inkMode || reduced
                          ? 1.0
                          : 0.92 + 0.08 * showProgress;
                      final maxWidth =
                          (MediaQuery.sizeOf(context).width -
                                  (hasActions ? 210.0 : 96.0))
                              .clamp(120.0, 260.0);
                      return IgnorePointer(
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: Opacity(
                            opacity: opacity,
                            child: Transform.translate(
                              offset: Offset(0, dy),
                              child: Transform.scale(
                                scale: scale,
                                child: ConstrainedBox(
                                  key: const ValueKey(
                                    'shell-collapsed-title-pill',
                                  ),
                                  constraints: BoxConstraints(
                                    maxWidth: maxWidth,
                                  ),
                                  child: MoyueGlassTitlePill(
                                    title: collapsedTitle,
                                    width: maxWidth,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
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
    required this.scrollCollapse,
    required this.searchProgress,
    required this.hasCollapsedTitle,
    required super.child,
  });

  final ValueListenable<double> scrollCollapse;
  final ValueListenable<double> searchProgress;
  final bool hasCollapsedTitle;

  static _FloatingShellMetricsScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FloatingShellMetricsScope>();

  @override
  bool updateShouldNotify(covariant _FloatingShellMetricsScope oldWidget) =>
      oldWidget.scrollCollapse != scrollCollapse ||
      oldWidget.searchProgress != searchProgress ||
      oldWidget.hasCollapsedTitle != hasCollapsedTitle;
}

/// 滚动区顶部的标题块：原始 PageHeading 几何，随页面滚动平滑收缩入顶栏，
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

    Widget content({
      required double titleOpacity,
      required double subtitleOpacity,
      required double titleScale,
      required double titleDy,
    }) => Padding(
      // The status-bar inset belongs to the scrollable title rather than the
      // page viewport. The initial title remains clear of system icons, while
      // later content can scroll naturally behind the status bar.
      padding: EdgeInsets.fromLTRB(
        22,
        MediaQuery.paddingOf(context).top + 20,
        reserveActions ? FloatingPageShell.actionsReserve : 22,
        hasSubtitle ? 10 : 8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Opacity(
            opacity: titleOpacity,
            child: Transform.translate(
              offset: Offset(0, titleDy),
              child: Transform.scale(
                scale: titleScale,
                alignment: Alignment.centerLeft,
                child: Text(
                  title,
                  style: theme.textTheme.headlineLarge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
          if (hasSubtitle) ...[
            const SizedBox(height: 5),
            Opacity(
              opacity: subtitleOpacity,
              child: Text(
                subtitle!,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 13.5,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ],
      ),
    );

    if (metrics == null) {
      return content(
        titleOpacity: 1,
        subtitleOpacity: 1,
        titleScale: 1,
        titleDy: 0,
      );
    }

    return ListenableBuilder(
      listenable: Listenable.merge([
        metrics.scrollCollapse,
        metrics.searchProgress,
      ]),
      builder: (context, _) {
        final collapse = metrics.hasCollapsedTitle
            ? metrics.scrollCollapse.value
            : 0.0;
        final search = metrics.searchProgress.value;
        final searchFade = (1.0 - search / 0.35).clamp(0.0, 1.0);
        final collapseTitleFade = inkMode || reduced
            ? (collapse >= 0.65 ? 0.0 : 1.0)
            : (1.0 - (collapse / 0.65)).clamp(0.0, 1.0);
        final collapseSubFade = inkMode || reduced
            ? (collapse >= 0.45 ? 0.0 : 1.0)
            : (1.0 - (collapse / 0.35)).clamp(0.0, 1.0);
        final titleScale = inkMode || reduced
            ? 1.0
            : (1.0 - 0.14 * collapse).clamp(0.86, 1.0);
        final titleDy = inkMode || reduced
            ? 0.0
            : -6.0 * search;

        return content(
          titleOpacity: (collapseTitleFade * searchFade).clamp(0.0, 1.0),
          subtitleOpacity: (collapseSubFade * searchFade).clamp(0.0, 1.0),
          titleScale: titleScale,
          titleDy: titleDy,
        );
      },
    );
  }
}
