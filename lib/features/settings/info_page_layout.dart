import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/widgets/section_label.dart';

/// 协议和许可页面共用排版，带搜索框的页面保留较紧凑的顶距。
class InfoPageLayout {
  InfoPageLayout(BuildContext context, {bool searchable = false}) {
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    inkMode =
        (DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false) ||
        (theme.extension<MoyueInkTheme>()?.enabled ?? false);
    horizontalPadding = math.max(16.0, (size.width - 680) / 2);
    final headerHeight = switch ((searchable, inkMode)) {
      (true, true) => 62,
      (false, false) => 76,
      _ => 68,
    };
    topInset = padding.top + headerHeight;
    bottomInset = padding.bottom + 28;
    dividerColor = theme.colorScheme.outlineVariant.withValues(
      alpha: inkMode ? 0.75 : 0.45,
    );
  }

  late final bool inkMode;
  late final double horizontalPadding;
  late final double topInset;
  late final double bottomInset;
  late final Color dividerColor;

  ScrollPhysics get physics => inkMode
      ? const ClampingScrollPhysics()
      : const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());

  Divider divider({double indent = 6}) => Divider(
    height: 1,
    thickness: 0.6,
    indent: indent,
    endIndent: indent,
    color: dividerColor,
  );

  Widget header(List<Widget> children) => SliverPadding(
    padding: EdgeInsets.fromLTRB(
      horizontalPadding,
      topInset,
      horizontalPadding,
      0,
    ),
    sliver: SliverToBoxAdapter(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );

  List<Widget> section(
    BuildContext context,
    String title,
    int count,
    IndexedWidgetBuilder itemBuilder, {
    double top = 0,
    bool last = true,
  }) {
    final theme = Theme.of(context);
    final inset = horizontalPadding - 16;
    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(inset, top, inset, 0),
        sliver: SliverToBoxAdapter(
          child: SectionLabel(
            title,
            action: Text(
              '$count',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(
          horizontalPadding,
          0,
          horizontalPadding,
          last ? bottomInset : 0,
        ),
        sliver: SliverList.separated(
          itemCount: count,
          separatorBuilder: (_, _) => divider(),
          itemBuilder: itemBuilder,
        ),
      ),
    ];
  }
}
