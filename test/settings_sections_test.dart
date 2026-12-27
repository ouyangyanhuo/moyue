import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/widgets/expandable_glass_search.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'support/settings.dart';

void main() {
  testWidgets('普通外观设置可开关液态融合，默认关闭且重启保留选择', (tester) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    tester.view.physicalSize =
        const Size(430, 4000) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    final display = await pumpSettingsPage(tester);
    expect(display.glassFusion, isFalse);
    expect(find.text('开发与诊断'), findsNothing);
    expect(
      tester.widgetList<Text>(find.byType(Text)).map((text) => text.data),
      containsAllInOrder(['外观与纸面', '玻璃透度', '液态融合实验', '文字与字号']),
    );
    await tester.tap(find.byKey(const ValueKey('液态融合实验-switch-touch-area')));
    await tester.pumpAndSettle();
    expect(display.glassFusion, isTrue);
    final restored = MoyueDisplayPreferences();
    addTearDown(restored.dispose);
    await restored.load(includeSystemAppearance: false);
    expect(restored.glassFusion, isTrue);
    await tester.tap(find.text('液态融合实验'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('液态融合实验-detail-switch-touch-area')),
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
