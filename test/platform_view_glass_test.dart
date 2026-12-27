import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/features/reader/document/document_reader_page.dart';
import 'package:moyue_application/features/reader/document/native_html_view.dart';
import 'package:moyue_application/features/reader/document/webview_html_view.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/widgets/moyue_glass_title_pill.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

void main() {
  testWidgets('共享 prism_ui 玻璃配方按玻璃透度映射 tint alpha 并保留折射与边缘高光', (
    tester,
  ) async {
    late prism.LiquidGlassStyle clearStyle;
    late prism.LiquidGlassStyle frostedStyle;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorSchemeSeed: Colors.indigo),
        home: Builder(
          builder: (context) {
            clearStyle = moyuePrismRegularStyle(context, opacityOverride: 0.0);
            frostedStyle = moyuePrismRegularStyle(
              context,
              opacityOverride: MoyueDisplayPreferences.maxGlassOpacity,
            );
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(
      clearStyle.tint.a,
      closeTo(moyuePrismTintAlpha(0.0, brightness: Brightness.light), 0.001),
    );
    expect(frostedStyle.tint.a, greaterThan(clearStyle.tint.a));
    expect(clearStyle.refraction, greaterThan(0));
    expect(clearStyle.rim, greaterThan(0));
  });

  test('Android WebView 禁用独立 Surface 合成', () {
    expect(moyueWebViewDisplayWithHybridComposition, isFalse);
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    expect(
      manifest,
      isNot(contains('io.flutter.embedding.android.EnableHcpp')),
    );
  });

  testWidgets('WebView 与原生阅读器复用同一 prism_ui 玻璃组件树', (tester) async {
    final display = MoyueDisplayPreferences()..setHtmlWebViewEnabled(true);
    addTearDown(display.dispose);
    final webDocument = ReadingDocument(
      id: 'premium-webview-html',
      title: '网页玻璃测试',
      content: '<h1>网页正文</h1>',
      kind: DocumentKind.html,
      updatedAt: DateTime(2026),
    );

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(home: DocumentReaderPage(document: webDocument)),
      ),
    );
    await tester.pump();

    expect(find.byType(WebViewHtmlView), findsOneWidget);
    final webHeaderStyles = _headerGlassStyles(tester);
    final webTitleStyle = _titleGlassStyle(tester);
    expect(webHeaderStyles, hasLength(1));

    await tester.tap(find.text('用原生阅读器打开'));
    await tester.pump();
    expect(find.byType(WebViewHtmlView), findsNothing);
    expect(find.byType(NativeHtmlView), findsOneWidget);
    expect(display.htmlWebViewEnabled, isTrue);

    await tester.pumpWidget(
      MaterialApp(
        home: DocumentReaderPage(
          document: ReadingDocument(
            id: 'premium-markdown',
            title: '原生玻璃测试',
            content: '# 正文',
            kind: DocumentKind.markdown,
            updatedAt: DateTime(2026),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(_headerGlassStyles(tester), everyElement(webHeaderStyles.single));
    expect(_titleGlassStyle(tester), webTitleStyle);
  });
}

List<prism.LiquidGlassStyle> _headerGlassStyles(WidgetTester tester) => tester
    .widgetList<prism.LiquidGlass>(
      find.descendant(
        of: find.descendant(
          of: find.byType(FloatingDocumentHeader),
          matching: find.byType(MoyueGlassIconButton),
        ),
        matching: find.byType(prism.LiquidGlass),
      ),
    )
    .map((pane) => pane.style)
    .toList(growable: false);

prism.LiquidGlassStyle _titleGlassStyle(WidgetTester tester) => tester
    .widget<prism.LiquidGlass>(
      find.descendant(
        of: find.descendant(
          of: find.byType(FloatingDocumentHeader),
          matching: find.byType(MoyueGlassTitlePill),
        ),
        matching: find.byType(prism.LiquidGlass),
      ),
    )
    .style;
