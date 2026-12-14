import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/widgets/expandable_glass_search.dart';

import 'support/settings.dart';

void main() {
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
