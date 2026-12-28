import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('纸纹背景静止时不持续请求绘制 ${brightness.name}', (tester) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      final theme = buildMoyueTheme(
        inkMode: false,
        brightness: brightness,
        seedColor: const Color(0xFFC3C6B8),
        fontFamily: MoyueFontFamily.system,
      );
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(theme: theme, home: const MoyueBackdrop()),
        ),
      );

      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('切换纸纹生效，强度为零时关闭', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: MoyueBackdrop()),
      ),
    );

    DecorationImage? currentGrain() {
      final backdrop = tester.widget<DecoratedBox>(
        find.byKey(const ValueKey('moyue-normal-backdrop')),
      );
      return (backdrop.decoration as BoxDecoration).image;
    }

    final original = currentGrain()!.image;
    display.setPaperStyle(MoyuePaperStyle.cotton);
    await tester.pump();
    expect(currentGrain()!.image, isNot(original));

    display.setPaperTextureStrength(0.0);
    await tester.pump();
    expect(currentGrain(), isNull);
  });

  testWidgets('纸纹位于内容下方且不拦截点击', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: MoyuePaperSurface(
          color: const Color(0xfff0eee5),
          child: Center(
            child: TextButton(
              onPressed: () => taps++,
              child: const Text('正文按钮'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('正文按钮'));
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(find.byType(IgnorePointer), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
