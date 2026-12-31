import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/widgets/reader/reader_chrome_controller.dart';
import 'package:moyue_application/widgets/reader/reader_immersive_tap_surface.dart';

void main() {
  testWidgets('ReaderChromeController 在下滑超过阈值时自动隐藏栏，回到顶部后重新展开', (
    tester,
  ) async {
    final controller = ReaderChromeController();
    final scrollController = ScrollController();
    addTearDown(() {
      controller.dispose();
      scrollController.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NotificationListener<ScrollNotification>(
            onNotification: (n) =>
                controller.handleVerticalScroll(n, inkMode: false),
            child: ListView.builder(
              controller: scrollController,
              itemCount: 60,
              itemBuilder: (_, i) => SizedBox(height: 60, child: Text('行 $i')),
            ),
          ),
        ),
      ),
    );

    expect(controller.chromeVisible.value, isTrue);

    await tester.drag(find.byType(ListView), const Offset(0, -260));
    await tester.pumpAndSettle();
    expect(controller.chromeVisible.value, isFalse);

    await tester.drag(find.byType(ListView), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(controller.chromeVisible.value, isTrue);
  });

  testWidgets('ReaderImmersiveTapSurface 支持交互抑制与墨模式左右手翻页热区', (
    tester,
  ) async {
    final display = MoyueDisplayPreferences();
    await display.setMode(ReadingDisplayMode.ink);
    final tapController = ReaderImmersiveTapController();
    addTearDown(display.dispose);

    var toggles = 0;
    final steps = <int>[];

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: Scaffold(
            body: ReaderImmersiveTapSurface(
              controller: tapController,
              onToggleChrome: () => toggles++,
              onStepInkPage: steps.add,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const SizedBox.expand(),
                  Align(
                    alignment: Alignment.topCenter,
                    child: GestureDetector(
                      key: const ValueKey('inner-interactive'),
                      behavior: HitTestBehavior.opaque,
                      onTap: tapController.suppressNextTap,
                      child: const SizedBox(width: 120, height: 60),
                    ),
                  ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Listener(
                      key: const ValueKey('inner-pointer-down'),
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (_) => tapController.suppressNextTap(),
                      child: const SizedBox(width: 120, height: 60),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    // Center tap toggles chrome.
    await tester.tapAt(const Offset(400, 300));
    await tester.pump();
    expect(toggles, 1);
    expect(steps, isEmpty);

    // Right edge tap steps forward (+1) in right-handed ink mode.
    await tester.tapAt(const Offset(760, 300));
    await tester.pump();
    expect(steps, [1]);

    // Left-handed mode mirrors right edge to previous (-1).
    display.setLeftHandedMode(true);
    await tester.pump();
    await tester.tapAt(const Offset(760, 300));
    await tester.pump();
    expect(steps, [1, -1]);

    // Inner interactive tap suppresses the surrounding chrome toggle.
    await tester.tap(find.byKey(const ValueKey('inner-interactive')));
    await tester.pump();
    expect(toggles, 1);

    // Inner PointerDown suppression (fires before parent Listener) must not be
    // cleared by parent's onPointerDown.
    await tester.tap(find.byKey(const ValueKey('inner-pointer-down')));
    await tester.pump();
    expect(toggles, 1);
    expect(steps, [1, -1]);
  });

  testWidgets('context.isInkMode 在无 Scope 时回退 MoyueInkTheme，context.isChinese 正确识别中文', (
    tester,
  ) async {
    bool? seenInk;
    bool? seenZh;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildMoyueTheme(
          inkMode: true,
          brightness: Brightness.light,
          seedColor: const Color(0xFF4F5A4E),
          fontFamily: MoyueFontFamily.ink,
        ),
        home: Builder(
          builder: (context) {
            seenInk = context.isInkMode;
            seenZh = context.isChinese;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(seenInk, isTrue);
    expect(seenZh, isTrue);
  });
}
