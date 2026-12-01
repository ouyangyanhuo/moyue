import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/files/sample_document.dart';
import 'package:moyue_application/features/reader/library_page.dart';
import 'package:moyue_application/features/reader/reader_detail_page.dart';
import 'package:moyue_application/l10n/app_localizations.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/widgets/paper_list_selection.dart';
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

  testWidgets('多选文档使用独立浅纸面卡片样式，无边缘提示线且相邻选中项之间有明显间隔', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final docs = [
      ReadingDocument(
        id: 'sel-1',
        title: '第一篇',
        content: '# A',
        kind: DocumentKind.markdown,
        updatedAt: DateTime(2026),
      ),
      ReadingDocument(
        id: 'sel-2',
        title: '第二篇',
        content: '# B',
        kind: DocumentKind.markdown,
        updatedAt: DateTime(2026),
      ),
    ];
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: Colors.red),
          ),
          home: Scaffold(
            body: LibraryPage(documents: docs, folders: const [], loading: false),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PaperSelectionMark), findsNothing);

    await tester.longPress(find.text('第一篇'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第二篇'));
    await tester.pumpAndSettle();

    expect(find.byType(PaperSelectionMark), findsNWidgets(2));
    final firstMaterialFinder = find
        .descendant(
          of: find.byType(PaperSelectableRow).at(0),
          matching: find.byType(Material),
        )
        .first;
    final secondMaterialFinder = find
        .descendant(
          of: find.byType(PaperSelectableRow).at(1),
          matching: find.byType(Material),
        )
        .first;
    final selectedRowMaterial = tester.widget<Material>(firstMaterialFinder);
    final scheme = Theme.of(tester.element(find.text('第一篇'))).colorScheme;
    expect(selectedRowMaterial.color, isNot(scheme.primaryContainer));
    expect(selectedRowMaterial.color, scheme.surfaceContainerLowest);

    final firstRect = tester.getRect(firstMaterialFinder);
    final secondRect = tester.getRect(secondMaterialFinder);
    expect(secondRect.top - firstRect.bottom, greaterThanOrEqualTo(6));
  });
}
