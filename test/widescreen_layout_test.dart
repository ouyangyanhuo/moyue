import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/app/moyue_app.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_responsive.dart';
import 'package:moyue_application/features/editor/document_editor_page.dart';
import 'package:moyue_application/features/reader/epub/epub_sheets.dart';
import 'package:moyue_application/features/rss/rss_article_reader_page.dart';
import 'package:moyue_application/features/settings/settings_page.dart';
import 'package:moyue_application/l10n/app_localizations.dart';
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:moyue_application/widgets/moyue_action_menu.dart';
import 'package:moyue_application/widgets/moyue_create_menu.dart';

Widget _wrapWideApp({
  required MoyueDisplayPreferences display,
  required Widget child,
}) => DisplayPreferencesScope(
  controller: display,
  child: MaterialApp(
    locale: const Locale('zh'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  ),
);

void main() {
  test('MoyueLayoutMetrics 在超宽屏取消多余左推并保持大屏居中与折痕避让', () {
    const tablet = MoyueLayoutMetrics(
      size: Size(1024, 768),
      verticalHinge: null,
    );
    expect(tablet.verticalDockBodyInset(safeEdge: 0), 78.0);
    expect(tablet.verticalDockEdgeOffset(safeEdge: 0), 12.0);

    const desktop = MoyueLayoutMetrics(
      size: Size(1920, 1080),
      verticalHinge: null,
    );
    expect(desktop.verticalDockBodyInset(safeEdge: 0), 0.0);
    expect(desktop.verticalDockEdgeOffset(safeEdge: 0), 960.0 - 668.0);

    const foldable = MoyueLayoutMetrics(
      size: Size(800, 720),
      verticalHinge: DisplayFeature(
        bounds: Rect.fromLTWH(396, 0, 8, 720),
        type: DisplayFeatureType.hinge,
        state: DisplayFeatureState.postureFlat,
      ),
    );
    expect(foldable.verticalDockBodyInset(safeEdge: 0), 78.0);
  });

  testWidgets('横屏竖向 Dock 遵循左手模式在左右两侧镜像停靠', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    await tester.pumpWidget(
      MoyueApp(
        display: display,
        initialLibrary: const MoyueLibrarySnapshot(
          documents: [],
          folders: [],
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final dockFinder = find.byKey(const ValueKey('moyue-vertical-dock'));
    expect(dockFinder, findsOneWidget);
    final rightHandRect = tester.getRect(dockFinder);
    expect(rightHandRect.left, lessThan(100));

    display.setLeftHandedMode(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final leftHandRect = tester.getRect(dockFinder);
    expect(leftHandRect.right, greaterThan(1180));
  });

  testWidgets('设置页双栏右侧卡片在超大屏下限宽且选择弹层使用悬浮卡片', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    await tester.pumpWidget(
      _wrapWideApp(
        display: display,
        child: const Scaffold(body: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    final paneCard = find.descendant(
      of: find.byKey(const ValueKey('settings-pane-0')),
      matching: find.byType(Card),
    );
    expect(paneCard, findsOneWidget);
    expect(tester.getSize(paneCard).width, lessThanOrEqualTo(640.0));

    await tester.tap(find.text('夜间模式'));
    await tester.pumpAndSettle();
    expect(find.byType(MoyueMaterialSheet), findsOneWidget);
    final sheetRect = tester.getRect(find.byType(MoyueMaterialSheet));
    expect(sheetRect.width, lessThanOrEqualTo(520.0));
  });

  testWidgets('宽屏下 EPUB 排版设置与文档目录均以侧边悬浮抽屉呈现并遵循左手模式', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final display = MoyueDisplayPreferences();
    final settings = ValueNotifier(const EpubReaderSettings());
    addTearDown(() {
      display.dispose();
      settings.dispose();
    });

    await tester.pumpWidget(
      _wrapWideApp(
        display: display,
        child: Builder(
          builder: (context) => Scaffold(
            body: Row(
              children: [
                TextButton(
                  onPressed: () => showEpubTypographySheet(
                    context: context,
                    settingsListenable: settings,
                    onSettingsChanged: (next) => settings.value = next,
                  ),
                  child: const Text('打开排版'),
                ),
                TextButton(
                  onPressed: () => showMoyueActionMenu<int>(
                    context: context,
                    title: '目录',
                    preferSideDrawerOnWide: true,
                    actions: const [
                      MoyueMenuAction(
                        value: 0,
                        label: '第一章',
                        icon: Icons.segment_rounded,
                      ),
                    ],
                  ),
                  child: const Text('打开目录'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开排版'));
    await tester.pumpAndSettle();
    final typographyTitle = find.text('排版设置');
    expect(typographyTitle, findsOneWidget);
    expect(tester.getRect(typographyTitle).left, greaterThan(800));
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开目录'));
    await tester.pumpAndSettle();
    final tocItem = find.text('第一章');
    expect(tocItem, findsOneWidget);
    expect(tester.getRect(tocItem).right, lessThan(420));
    await tester.tap(tocItem);
    await tester.pumpAndSettle();

    display.setLeftHandedMode(true);
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开排版'));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('排版设置')).right, lessThan(420));
  });

  testWidgets('RSS 全文阅读页在宽屏下顶栏随阅读列收拢对齐', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    await tester.pumpWidget(
      _wrapWideApp(
        display: display,
        child: const RssArticleReaderPage(
          article: FeedArticle(
            id: 'a-1',
            sourceId: 's-1',
            sourceTitle: '示例源',
            title: '宽屏排版测试文章',
            link: null,
            publishedAt: null,
            summary: '这是一段足够清晰的正文摘要，用于验证宽屏阅读页顶栏收拢效果。',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    final headerFinder = find.byType(FloatingDocumentHeader);
    expect(headerFinder, findsOneWidget);
    final headerRect = tester.getRect(headerFinder);
    expect(headerRect.left, greaterThan(250));
    expect(headerRect.width, lessThanOrEqualTo(840));
  });

  testWidgets('长文双栏预览按视口加载并保持整栏宽度和末段可达', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final paragraph = '段落内容与 **加粗** 文字。' * 16;
    await tester.pumpWidget(_wrapWideApp(
      display: display,
      child: DocumentEditorPage(
        document: ReadingDocument(
          id: 'md-wide-long',
          title: '分屏',
          content: '${'$paragraph\n\n' * 48}最后一段',
          kind: DocumentKind.markdown,
          updatedAt: DateTime(2026),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.visibility_outlined));
    await tester.pumpAndSettle();
    final preview = find.byKey(const ValueKey('split-preview'));
    final parts = find.descendant(of: preview, matching: find.byType(MarkdownBody));
    expect(parts, findsWidgets);
    expect(tester.widget<MarkdownBody>(parts.first).fitContent, isFalse);
    bool reachedEnd() => tester.widgetList<MarkdownBody>(parts).any(
      (part) => part.data.contains('最后一段'),
    );
    expect(reachedEnd(), isFalse);
    final scroll = tester.widget<ListView>(
      find.descendant(of: preview, matching: find.byType(ListView)).first,
    ).controller!;
    for (var i = 0; i < 8 && !reachedEnd(); i++) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
    }
    expect(reachedEnd(), isTrue);
  });

  testWidgets('Markdown 双栏分屏编辑器在超大屏下限制总宽并居中', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    await tester.pumpWidget(
      _wrapWideApp(
        display: display,
        child: DocumentEditorPage(
          document: ReadingDocument(
            id: 'md-wide-1',
            title: '宽屏写作测试',
            content: '# 标题\n\n一段正文内容。',
            kind: DocumentKind.markdown,
            updatedAt: DateTime(2026),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    await tester.tap(find.byIcon(Icons.visibility_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    final splitFinder = find.byKey(const ValueKey('editor-split-view'));
    expect(splitFinder, findsOneWidget);
    final splitRect = tester.getRect(splitFinder);
    expect(splitRect.width, closeTo(1360.0, 1.0));
    expect(splitRect.left, closeTo(280.0, 1.0));
  });
}
