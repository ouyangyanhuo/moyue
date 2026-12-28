import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/features/reader/document/document_reader_page.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/widgets/ink_page_turn_guide.dart';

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

  testWidgets('墨模式支持点按翻页、切换工具栏和手动滚动', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(wrap(DocumentReaderPage(document: longDocument())));
    await tester.pumpAndSettle();

    // 墨模式默认展示极简书页页脚，不遮挡正文；同时支持连续滚动与点按整屏翻页。
    expect(find.text('第1节'), findsOneWidget);

    await tester.tapAt(const Offset(390, 450));
    await tester.pump();
    expect(find.text('第1节'), findsNothing);
    await tester.tapAt(const Offset(36, 450));
    await tester.pump();
    expect(find.text('第1节'), findsOneWidget);
    await tester.tapAt(const Offset(215, 450));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ink-reader-header')), findsOneWidget);
    await tester.tapAt(const Offset(215, 450));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ink-reader-header')), findsNothing);

    // 内容仍可连续向下拖拽滚动。
    await tester.drag(find.text('第1节'), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('第5节'), findsOneWidget);
  });

  test('墨模式接管减少动态效果', () async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    expect(display.effectiveReduceMotion, isFalse);

    await display.setMode(ReadingDisplayMode.ink);
    expect(display.isInkMode, isTrue);
    expect(display.effectiveReduceMotion, isTrue);

    // 回到纸张模式后恢复用户各自的偏好值。
    await display.setMode(ReadingDisplayMode.paper);
    expect(display.effectiveReduceMotion, isFalse);
  });

  test('墨模式翻页步长扣除顶部和底部障碍并精确映射续接标线坐标', () {
    // 典型手机视口 840dp，顶部状态栏 40dp，底部页脚+手势区 60dp -> 可视正文 740dp。
    final forward = computeInkPageTurnPlan(
      currentPixels: 0,
      minScrollExtent: 0,
      maxScrollExtent: 3000,
      viewportDimension: 840,
      topObstacle: 40,
      bottomObstacle: 60,
      textScale: 1.0,
      direction: 1,
    );
    expect(forward, isNotNull);
    // 重叠区为 78dp -> 步长 740 - 78 = 662dp，标线精准落在 40 + 78 = 118dp。
    expect(forward!.targetPixels, closeTo(662, 0.01));
    expect(forward.guideY, closeTo(118, 0.01));
    expect(forward.direction, 1);

    // 末页触底截断：仅滚动 200dp 即到底，标线精确落在 visibleBottom(780) - 200 = 580dp。
    final clampedEnd = computeInkPageTurnPlan(
      currentPixels: 2800,
      minScrollExtent: 0,
      maxScrollExtent: 3000,
      viewportDimension: 840,
      topObstacle: 40,
      bottomObstacle: 60,
      textScale: 1.0,
      direction: 1,
    );
    expect(clampedEnd, isNotNull);
    expect(clampedEnd!.targetPixels, closeTo(3000, 0.01));
    expect(clampedEnd.guideY, closeTo(580, 0.01));

    // 向上翻页：步长同样 662dp，标线精确落在 visibleTop(40) + 662 = 702dp（底部重叠区上沿）。
    final backward = computeInkPageTurnPlan(
      currentPixels: 1500,
      minScrollExtent: 0,
      maxScrollExtent: 3000,
      viewportDimension: 840,
      topObstacle: 40,
      bottomObstacle: 60,
      textScale: 1.0,
      direction: -1,
    );
    expect(backward, isNotNull);
    expect(backward!.targetPixels, closeTo(838, 0.01));
    expect(backward.guideY, closeTo(702, 0.01));
    expect(backward.direction, -1);

    // 放大字号时重叠区随之增大，避免大字号翻页丢行。
    final largeText = computeInkPageTurnPlan(
      currentPixels: 0,
      minScrollExtent: 0,
      maxScrollExtent: 3000,
      viewportDimension: 840,
      topObstacle: 40,
      bottomObstacle: 60,
      textScale: 1.4,
      direction: 1,
    );
    expect(largeText!.targetPixels, lessThan(forward.targetPixels));
    expect(largeText.guideY, greaterThan(forward.guideY));

    // 已在顶部再向上翻页返回 null。
    expect(
      computeInkPageTurnPlan(
        currentPixels: 0,
        minScrollExtent: 0,
        maxScrollExtent: 3000,
        viewportDimension: 840,
        topObstacle: 40,
        bottomObstacle: 60,
        textScale: 1.0,
        direction: -1,
      ),
      isNull,
    );
  });
}
