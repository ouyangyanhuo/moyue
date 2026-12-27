import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/features/settings/settings_page.dart';

Future<MoyueDisplayPreferences> pumpSettingsPage(WidgetTester tester) async {
  final display = MoyueDisplayPreferences();
  addTearDown(display.dispose);
  await tester.pumpWidget(
    DisplayPreferencesScope(
      controller: display,
      child: const MaterialApp(home: Scaffold(body: SettingsPage())),
    ),
  );
  return display;
}

Future<void> scrollSettingsUntilVisible(
  WidgetTester tester,
  Finder target,
) async {
  await tester.scrollUntilVisible(
    target,
    180,
    scrollable: find
        .descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
}
