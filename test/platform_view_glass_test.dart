import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/features/reader/document/document_reader_page.dart';
import 'package:moyue_application/features/reader/document/native_html_view.dart';
import 'package:moyue_application/features/reader/document/webview_html_view.dart';
import 'package:moyue_application/models/reading_document.dart';

void main() {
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

  testWidgets('HTML 切换到原生阅读器不覆盖全局 WebView 偏好', (tester) async {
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
    expect(find.byType(NativeHtmlView), findsNothing);

    await tester.tap(find.text('用原生阅读器打开'));
    await tester.pump();
    expect(find.byType(WebViewHtmlView), findsNothing);
    expect(find.byType(NativeHtmlView), findsOneWidget);
    expect(display.htmlWebViewEnabled, isTrue);
  });
}
