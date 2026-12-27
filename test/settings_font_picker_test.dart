import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/app/moyue_app.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/services/app_restart_service.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'support/settings.dart';

void main() {
  final wheel = find.byKey(const ValueKey('app-font-size-wheel'));
  const channel = MethodChannel('com.moyue.application/system');
  var restarts = 0;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    restarts = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'restartApp') return null;
      restarts++;
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });

  testWidgets('字号默认 100%，确认后保存所选字号并只重启一次', (tester) async {
    final display = await pumpSettingsPage(tester);
    await scrollSettingsUntilVisible(tester, find.text('字体大小'));
    await tester.tap(find.text('字体大小'));
    await tester.pumpAndSettle();
    expect(find.textContaining('当前选择 100%'), findsOneWidget);

    await tester.drag(wheel, const Offset(0, -56));
    await tester.pumpAndSettle();
    expect(find.textContaining('当前选择 110%'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '应用'));
    await tester.pumpAndSettle();
    expect(find.text('需要重启墨阅'), findsOneWidget);
    expect(display.appFontScale, 1);
    expect(restarts, 0);

    await tester.tap(find.text('应用并重启'));
    await tester.pumpAndSettle();
    expect(display.appFontScale, 1.1);
    final saved = MoyueDisplayPreferences();
    addTearDown(saved.dispose);
    await saved.load();
    expect(saved.appFontScale, 1.1);
    expect(restarts, 1);
  });

  testWidgets('字体风格可切换为衬线体', (tester) async {
    final display = await pumpSettingsPage(tester);
    await scrollSettingsUntilVisible(tester, find.text('字体风格'));
    await tester.tap(find.text('字体风格'));
    await tester.pumpAndSettle();

    expect(find.byType(ListWheelScrollView), findsNothing);
    final sheet = find.byType(BottomSheet);
    expect(
      find.descendant(of: sheet, matching: find.text('系统字体')),
      findsOneWidget,
    );
    expect(find.text('更富有灵动与美感的衬线书面字体'), findsOneWidget);
    final serifOption = find.descendant(
      of: sheet,
      matching: find.widgetWithText(ListTile, '衬线体'),
    );
    await tester.tap(serifOption);
    await tester.pumpAndSettle();

    expect(display.appFontFamily, MoyueFontFamily.claude);
  });

  testWidgets('字号滚轮快速反向滑动时保持滚轮稳定，取消后不更改字号', (tester) async {
    final display = MoyueDisplayPreferences()
      ..setLocalePreference(MoyueLocalePreference.chinese);
    addTearDown(display.dispose);
    await tester.pumpWidget(
      MoyueApp(display: display, initialLibrary: const MoyueLibrarySnapshot()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置').last);
    await tester.pumpAndSettle();
    await scrollSettingsUntilVisible(tester, find.text('字体大小'));
    await tester.tap(find.text('字体大小'));
    await tester.pumpAndSettle();

    final initialWheel = tester.widget<ListWheelScrollView>(wheel);
    for (var i = 0; i < 12; i++) {
      await tester.fling(wheel, Offset(0, i.isEven ? -260 : 260), 3200);
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.takeException(), isNull);
    }
    await tester.pumpAndSettle();
    expect(find.textContaining('当前选择 85%'), findsOneWidget);
    await tester.fling(wheel, const Offset(0, -260), 3200);
    await tester.pumpAndSettle();
    expect(find.textContaining('当前选择 140%'), findsOneWidget);
    expect(tester.widget<ListWheelScrollView>(wheel), same(initialWheel));
    expect(display.appFontScale, 1);
    await tester.tap(find.widgetWithText(FilledButton, '应用'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(display.appFontScale, 1);
    expect(restarts, 0);
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets('原生重启通道不可用时会安全返回 false', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => throw MissingPluginException(),
    );
    expect(await AppRestartService.restart(), isFalse);
  });
}
