import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('普通模式${brightness.name}背景默认轻型书纸并使用静态无缝纸纹与漫射光', (tester) async {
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

      final backdrop = tester.widget<DecoratedBox>(
        find.byKey(const ValueKey('moyue-normal-backdrop')),
      );
      final decoration = backdrop.decoration as BoxDecoration;
      final gradient = decoration.gradient! as LinearGradient;
      final grain = decoration.image!;
      expect(grain.image, isA<AssetImage>());
      expect(
        (grain.image as AssetImage).assetName,
        'assets/textures/paper_daolin.webp',
      );
      expect(grain.repeat, ImageRepeat.repeat);
      expect(grain.fit, BoxFit.none);
      expect(grain.scale, 2);
      expect(
        grain.opacity,
        closeTo(
          brightness == Brightness.dark
              ? MoyuePaperAppearance.defaultStrength * 0.58
              : MoyuePaperAppearance.defaultStrength,
          0.001,
        ),
      );
      expect(gradient.begin, Alignment.topLeft);
      expect(gradient.end, Alignment.bottomRight);
      expect(gradient.colors, hasLength(3));
      expect(gradient.colors, everyElement(isNot(equals(Colors.white))));
      if (brightness == Brightness.light) {
        expect(theme.scaffoldBackgroundColor, MoyuePalette.paper);
        expect(<Color>[
          theme.colorScheme.surface,
          theme.colorScheme.surfaceBright,
          theme.colorScheme.surfaceContainerLowest,
          theme.colorScheme.surfaceContainerLow,
          theme.colorScheme.surfaceContainer,
          theme.colorScheme.surfaceContainerHigh,
          theme.colorScheme.surfaceContainerHighest,
        ], everyElement(isNot(equals(Colors.white))));
      }
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('moyue-normal-backdrop')),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Container &&
                widget.decoration is BoxDecoration &&
                (widget.decoration! as BoxDecoration).shape == BoxShape.circle,
          ),
        ),
        findsNothing,
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('纸纹风格与强度变化会实时同步到背景且 0% 关闭纸纹', (tester) async {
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

    display.setPaperStyle(MoyuePaperStyle.cotton);
    await tester.pump();
    expect(
      (currentGrain()!.image as AssetImage).assetName,
      'assets/textures/paper_cotton.webp',
    );

    display.setPaperStyle(MoyuePaperStyle.xuan);
    display.setPaperTextureStrength(1.0);
    await tester.pump();
    expect(
      (currentGrain()!.image as AssetImage).assetName,
      'assets/textures/paper_xuan.webp',
    );
    expect(currentGrain()!.opacity, closeTo(1.0, 0.001));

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
