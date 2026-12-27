import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/widgets/expandable_glass_search.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'support/settings.dart';

void main() {
  testWidgets('外观设置将玻璃透度与液态融合合并为液态玻璃，默认关闭融合且重启保留选择', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    tester.view.physicalSize =
        const Size(430, 4000) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    final display = await pumpSettingsPage(tester);
    expect(display.glassFusion, isFalse);
    expect(find.text('开发与诊断'), findsNothing);
    expect(find.text('玻璃透度'), findsNothing);
    expect(find.text('液态融合实验'), findsNothing);
    expect(
      tester.widgetList<Text>(find.byType(Text)).map((text) => text.data),
      containsAllInOrder(['外观与纸面', '液态玻璃', '文字与字号']),
    );

    await tester.tap(find.text('液态玻璃'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('liquid-glass-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('glass-opacity-preview-glass')), findsOneWidget);
    expect(find.byKey(const ValueKey('liquid-glass-preview-orb')), findsOneWidget);
    expect(find.text('液态融合'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('liquid-glass-fusion-switch-touch-area')),
    );
    await tester.pumpAndSettle();
    expect(display.glassFusion, isTrue);

    final restored = MoyueDisplayPreferences();
    addTearDown(restored.dispose);
    await restored.load(includeSystemAppearance: false);
    expect(restored.glassFusion, isTrue);

    // 开启减少动态效果时，弹层内提示当前暂停融合
    display.setReduceMotion(true);
    await tester.pumpAndSettle();
    expect(find.text('已开启减少动态效果，当前暂停融合'), findsOneWidget);
    display.setReduceMotion(false);
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('liquid-glass-fusion-switch-touch-area')),
    );
    await tester.pumpAndSettle();
    expect(display.glassFusion, isFalse);
    await restored.load(includeSystemAppearance: false);
    expect(restored.glassFusion, isFalse);
  });

  testWidgets('设置分组按使用场景排列，且不再显示冗余搜索按钮', (tester) async {
    tester.view.physicalSize =
        const Size(430, 4000) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    await pumpSettingsPage(tester);

    expect(
      tester.widgetList<Text>(find.byType(Text)).map((text) => text.data),
      containsAllInOrder(['外观与纸面', '文字与字号', '阅读与内容', '交互与语言', '数据与存储']),
    );
    expect(find.byType(ExpandableGlassSearch), findsNothing);
  });
}
