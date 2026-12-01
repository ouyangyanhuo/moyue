import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/files/sample_document.dart';
import 'package:moyue_application/features/reader/library_page.dart';
import 'package:moyue_application/features/reader/reader_detail_page.dart';
import 'package:moyue_application/l10n/app_localizations.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('空书库提供一键打开示例文档入口，并去掉旧版标语副标题', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: LibraryPage(documents: [], folders: [], loading: false),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('open-sample-document-button')),
      findsOneWidget,
    );
    expect(find.text('打开示例文档'), findsOneWidget);
    expect(find.text('本地文档，安静阅读'), findsNothing);
    expect(MoyueSampleDocument.titleFor(const Locale('zh')), '欢迎使用墨阅');
    expect(MoyueSampleDocument.contentFor(const Locale('zh')), contains('```dart'));
    expect(MoyueSampleDocument.contentFor(const Locale('en')), contains('Welcome to Moyue'));
  });

  testWidgets('阅读页轻点正文可切换沉浸态显隐顶部与底部工具栏', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final document = ReadingDocument(
      id: 'immersive-doc',
      title: '沉浸阅读测试',
      content: '# 标题\n\n第一段测试正文。\n\n第二段测试正文。',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: ReaderDetailPage(document: document),
        ),
      ),
    );
    await tester.pumpAndSettle();

    AnimatedSlide header() => tester.widget<AnimatedSlide>(
      find.byKey(const ValueKey('reader-chrome-header')),
    );
    AnimatedSlide toolbar() => tester.widget<AnimatedSlide>(
      find.byKey(const ValueKey('reader-chrome-toolbar')),
    );

    expect(header().offset, Offset.zero);
    expect(toolbar().offset, Offset.zero);

    await tester.tapAt(const Offset(200, 320));
    await tester.pumpAndSettle();

    expect(header().offset.dy, lessThan(0));
    expect(toolbar().offset.dy, greaterThan(0));

    await tester.tapAt(const Offset(200, 320));
    await tester.pumpAndSettle();

    expect(header().offset, Offset.zero);
    expect(toolbar().offset, Offset.zero);
  });
}
