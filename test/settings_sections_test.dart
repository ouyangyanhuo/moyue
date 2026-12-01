import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/features/settings/settings_page.dart';
import 'package:moyue_application/widgets/expandable_glass_search.dart';
import 'package:moyue_application/widgets/floating_page_shell.dart';
import 'package:moyue_application/widgets/section_label.dart';

void main() {
  testWidgets('设置分组按使用场景排列，且不再显示冗余搜索按钮', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: Scaffold(body: SettingsPage())),
      ),
    );
    List<String> sections() => tester
        .widget<CustomScrollView>(
          find.byKey(const PageStorageKey('settings-scroll')),
        )
        .slivers
        .whereType<SliverToBoxAdapter>()
        .map((sliver) => sliver.child)
        .whereType<SectionLabel>()
        .map((header) => header.label)
        .toList();

    expect(sections(), ['外观与纸面', '文字与字号', '阅读与内容', '交互与语言', '数据与存储']);
    expect(
      tester
          .widget<FloatingPageShell>(find.byType(FloatingPageShell))
          .showSearch,
      isFalse,
    );
    expect(find.byType(ExpandableGlassSearch), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
