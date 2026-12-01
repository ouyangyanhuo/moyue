import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/features/reader/reader_detail_page.dart';
import 'package:moyue_application/models/reading_document.dart';

void main() {
  ReadingDocument longDocument() => ReadingDocument(
    id: 'ink-scroll',
    title: '滚动测试',
    content: List.generate(
      48,
      (index) =>
          '## 第${index + 1}节\n\n这是第${index + 1}节的正文，用来验证墨模式与纸张模式共用同一套滚动排版，内容可以连续向下浏览。',
    ).join('\n\n'),
    kind: DocumentKind.markdown,
    updatedAt: DateTime(2026),
    folderId: 'ink-folder',
    relativePath: 'markdown/ink-folder/滚动测试.md',
  );

  Widget wrap(Widget child, {bool dark = false}) {
    final display = MoyueDisplayPreferences();
    display.setMode(ReadingDisplayMode.ink);
    return DisplayPreferencesScope(
      controller: display,
      child: MaterialApp(
        theme: buildMoyueTheme(
          inkMode: true,
          brightness: dark ? Brightness.dark : Brightness.light,
          seedColor: Colors.green,
          fontFamily: MoyueFontFamily.ink,
        ),
        home: child,
      ),
    );
  }

  testWidgets('墨模式阅读器使用滚动排版且不再显示翻页提示', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(wrap(ReaderDetailPage(document: longDocument())));
    await tester.pumpAndSettle();

    // 墨模式默认展示极简书页页脚，不遮挡正文；同时支持连续滚动与点按整屏翻页。
    expect(find.byKey(const ValueKey('ink-book-footer')), findsOneWidget);
    expect(find.byKey(const ValueKey('ink-reader-header')), findsNothing);
    expect(find.text('第1节'), findsOneWidget);
    expect(find.text('第40节'), findsNothing);

    // 点按屏幕右侧区域向前翻一整屏（瞬切无动画）。
    await tester.tapAt(const Offset(390, 450));
    await tester.pumpAndSettle();
    expect(find.text('第1节'), findsNothing);

    // 点按屏幕左侧区域回到上一屏。
    await tester.tapAt(const Offset(36, 450));
    await tester.pumpAndSettle();
    expect(find.text('第1节'), findsOneWidget);

    // 点按屏幕中央呼出不透明纸面顶栏与底栏，再次点按收起。
    await tester.tapAt(const Offset(215, 450));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ink-reader-header')), findsOneWidget);
    expect(find.byKey(const ValueKey('ink-reader-toolbar')), findsOneWidget);
    await tester.tapAt(const Offset(215, 450));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ink-reader-header')), findsNothing);

    // 内容仍可连续向下拖拽滚动。
    await tester.drag(find.text('第1节'), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('第5节'), findsOneWidget);
  });

  test('墨模式接管减少动态效果与预见性返回', () async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    expect(display.effectiveReduceMotion, isFalse);
    expect(display.effectivePredictiveBackEnabled, isTrue);

    await display.setMode(ReadingDisplayMode.ink);
    expect(display.isInkMode, isTrue);
    // 接管：减少动态效果强制开启，预见性返回强制关闭。
    expect(display.effectiveReduceMotion, isTrue);
    expect(display.effectivePredictiveBackEnabled, isFalse);

    // 回到纸张模式后恢复用户各自的偏好值。
    await display.setMode(ReadingDisplayMode.paper);
    expect(display.effectiveReduceMotion, isFalse);
    expect(display.effectivePredictiveBackEnabled, isTrue);
  });

  test('墨模式配色为中性暖灰纸墨，无绿色偏色', () {
    final light = buildMoyueTheme(
      inkMode: true,
      brightness: Brightness.light,
      seedColor: Colors.green,
      fontFamily: MoyueFontFamily.ink,
    );
    final dark = buildMoyueTheme(
      inkMode: true,
      brightness: Brightness.dark,
      seedColor: Colors.green,
      fontFamily: MoyueFontFamily.ink,
    );

    // 纸面为 Carta 石白微暖哑光灰纸，墨色为深碳黑。
    expect(light.colorScheme.surface, const Color(0xFFE6E6DF));
    expect(light.colorScheme.onSurface, const Color(0xFF141513));
    expect(dark.colorScheme.surface, const Color(0xFF181917));
    expect(dark.colorScheme.onSurface, const Color(0xFFD8D8CF));

    final grayRamp = light.extension<MoyueInkTheme>()!.grayRamp;
    expect(grayRamp.length, 16);
    int channel(Color color, int index) => switch (index) {
      0 => (color.r * 255).round(),
      1 => (color.g * 255).round(),
      _ => (color.b * 255).round(),
    };
    for (final color in grayRamp) {
      // 高度中性石白灰阶：红绿几乎相等（≤2），绿略高于蓝保持微暖哑光（≤10/255）。
      expect(
        (channel(color, 1) - channel(color, 0)).abs(),
        lessThanOrEqualTo(2),
      );
      expect(channel(color, 1) - channel(color, 2), inInclusiveRange(0, 10));
    }
  });
}
