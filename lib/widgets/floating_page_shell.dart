import 'package:flutter/material.dart';
import 'package:moyue_application/widgets/expandable_glass_search.dart';

/// 首页（阅读/订阅/设置）通用骨架。
///
/// 标题/副标题属于滚动内容（由 [FloatingPageTitle] 作为首个 sliver 提供，
/// 随页面滚动收起）；添加/搜索按钮固定在右上角浮层，保持 premium
/// 独立渲染，不与任何玻璃容器嵌套。
class FloatingPageShell extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final hasActions =
        trailing != null || (showSearch && onSearch != null);
    return Stack(
      children: [
        Positioned.fill(child: child),
        if (hasActions)
          Positioned(
            top: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 16, 18, 0),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (trailing != null) ...[
                      trailing!,
                      if (showSearch && onSearch != null)
                        const SizedBox(width: 8),
                    ],
                    if (showSearch && onSearch != null)
                      ExpandableGlassSearch(
                        key: searchKey,
                        hintText: searchHint ?? '',
                        onChanged: onSearch!,
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 滚动区顶部的标题块：原始 PageHeading 几何，随页面滚动正常收起。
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
    return Padding(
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
    );
  }
}
