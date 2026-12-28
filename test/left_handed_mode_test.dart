import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/app/moyue_app.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/features/reader/epub/epub_reader_page.dart';
import 'package:moyue_application/l10n/app_localizations.dart';
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:moyue_application/widgets/floating_page_shell.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'support/settings.dart';
import 'support/text_epub.dart';

Widget _wrapWithDisplay(
  MoyueDisplayPreferences display,
  Widget home,
) => DisplayPreferencesScope(
  controller: display,
  child: AnimatedBuilder(
    animation: display,
    builder: (context, _) => MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: buildMoyueTheme(
        inkMode: false,
        brightness: Brightness.light,
        seedColor: Color(display.effectiveSeedArgb),
        fontFamily: display.effectiveAppFontFamily,
      ),
      home: home,
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('左手模式偏好默认关闭，切换后持久化并在重启时恢复', () async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final first = MoyueDisplayPreferences();
    addTearDown(first.dispose);
    var notifierCount = 0;
    first.leftHandedModeChanges.addListener(() => notifierCount++);

    expect(first.leftHandedMode, isFalse);
    first.setLeftHandedMode(true);
    expect(first.leftHandedMode, isTrue);
    expect(notifierCount, 1);
    await Future<void>.delayed(Duration.zero);

    final restored = MoyueDisplayPreferences();
    addTearDown(restored.dispose);
    await restored.load(includeSystemAppearance: false);
    expect(restored.leftHandedMode, isTrue);
  });

  testWidgets('左手模式可从设置详情开启', (tester) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final display = await pumpSettingsPage(tester);

    final titleFinder = find.text('左手模式');
    await scrollSettingsUntilVisible(tester, titleFinder);
    expect(titleFinder, findsOneWidget);
    expect(display.leftHandedMode, isFalse);

    await tester.tap(titleFinder);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('左手模式-detail-switch-touch-area')),
    );
    await tester.pumpAndSettle();
    expect(display.leftHandedMode, isTrue);
  });

  testWidgets('左手模式将搜索入口和关闭按钮移到左侧', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    await tester.pumpWidget(
      _wrapWithDisplay(
        display,
        Scaffold(
          body: FloatingPageShell(
            searchHint: '搜索文档',
            onSearch: (_) {},
            child: const CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: FloatingPageTitle(title: '墨阅', subtitle: '3 篇文档'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final screenWidth = tester.getSize(find.byType(Scaffold)).width;
    expect(
      tester.getCenter(find.byKey(const ValueKey('round-search-button'))).dx,
      greaterThan(screenWidth / 2),
    );

    display.setLeftHandedMode(true);
    await tester.pumpAndSettle();

    final searchRect = tester.getRect(
      find.byKey(const ValueKey('round-search-button')),
    );
    expect(searchRect.center.dx, lessThan(screenWidth / 2));
    await tester.tap(find.byKey(const ValueKey('round-search-button')));
    await tester.pumpAndSettle();
    final closeCenter = tester.getCenter(find.byIcon(Icons.close_rounded));
    final searchBoxCenter = tester.getCenter(
      find.byKey(const ValueKey('expanded-search')),
    );
    expect(closeCenter.dx, lessThan(searchBoxCenter.dx));
  });

  testWidgets('左手模式将普通和墨模式顶栏操作移到左侧', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    await tester.pumpWidget(
      _wrapWithDisplay(
        display,
        Scaffold(
          body: Column(
            children: [
              FloatingDocumentHeader(
                title: '示例文档',
                onBack: () {},
                actionIcon: Icons.edit_outlined,
                actionLabel: '编辑',
                onAction: () {},
                actionKey: const ValueKey('header-edit-action'),
              ),
              InkDocumentHeader(
                title: '墨模式标题',
                onBack: () {},
                trailing: IconButton(
                  key: const ValueKey('ink-header-edit-action'),
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () {},
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final screenWidth = tester.getSize(find.byType(Scaffold)).width;
    for (final left in [false, true]) {
      display.setLeftHandedMode(left);
      await tester.pumpAndSettle();
      for (final key in ['header-edit-action', 'ink-header-edit-action']) {
        final x = tester.getCenter(find.byKey(ValueKey(key))).dx;
        expect(x < screenWidth / 2, left);
      }
    }
  });

  testWidgets('首页底部栏主操作按钮在玻璃态与墨模式下均随左手模式移至左侧', (tester) async {
    tester.view.physicalSize =
        const Size(412, 915) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.withData({'guide.home_seen': true});
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    await tester.pumpWidget(
      MoyueApp(
        display: display,
        initialLibrary: const MoyueLibrarySnapshot(),
      ),
    );
    await tester.pumpAndSettle();

    final screenWidth = tester.getSize(find.byType(MoyueApp)).width;
    final glassAddFinder = find.byIcon(Icons.add_rounded);
    expect(tester.getCenter(glassAddFinder).dx, greaterThan(screenWidth / 2));

    display.setLeftHandedMode(true);
    await tester.pumpAndSettle();
    expect(tester.getCenter(glassAddFinder).dx, lessThan(screenWidth / 2));

    await display.setMode(ReadingDisplayMode.ink);
    await tester.pumpAndSettle();
    expect(tester.getCenter(glassAddFinder).dx, lessThan(screenWidth / 2));

    display.setLeftHandedMode(false);
    await tester.pumpAndSettle();
    expect(tester.getCenter(glassAddFinder).dx, greaterThan(screenWidth / 2));
  });

  testWidgets('左手模式将 EPUB 左侧下一页热区放宽至 32%', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.withData({'guide.epub_seen': true});
    await EpubReaderPreferences.instance.update(const EpubReaderSettings());
    final display = MoyueDisplayPreferences()..setLeftHandedMode(true);
    addTearDown(display.dispose);

    final buf = StringBuffer('第一章 开始\n\n');
    for (var i = 0; i < 120; i++) {
      buf.writeln('这是用于测试左手模式点按翻页与工具栏自然顺序的正文段落第 $i 行内容。');
    }
    final doc = ReadingDocument(
      id: 'left-handed-epub-book',
      title: '左手测试书',
      content: '',
      kind: DocumentKind.epub,
      updatedAt: DateTime(2026),
    );

    await tester.pumpWidget(
      _wrapWithDisplay(
        display,
        EpubReaderPage(
          document: doc,
          initialBytes: textEpub([buf.toString()]),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final pageIndicator = find.byKey(const ValueKey('book-page-indicator'));
    expect(tester.widget<Text>(pageIndicator).data!.startsWith('1 / '), isTrue);

    final viewportSize = tester.getSize(find.byType(EpubReaderPage));
    // 左手模式：左侧放宽到 32%，轻点 28% 处直接翻到下一页（不再误触发菜单）
    await tester.tapAt(
      Offset(viewportSize.width * 0.28, viewportSize.height * 0.5),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(pageIndicator).data!.startsWith('2 / '), isTrue);

    // 轻点右侧区域（>78%）返回上一页
    await tester.tapAt(
      Offset(viewportSize.width * 0.88, viewportSize.height * 0.5),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(pageIndicator).data!.startsWith('1 / '), isTrue);
  });
}
