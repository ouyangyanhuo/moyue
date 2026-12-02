import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_markdown_style.dart';
import 'package:moyue_application/core/files/sample_document.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/features/reader/library_page.dart';
import 'package:moyue_application/features/reader/reader_detail_page.dart';
import 'package:moyue_application/features/reader/reader_overlay_tone_sampler.dart';
import 'package:moyue_application/l10n/app_localizations.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/widgets/moyue_glass_title_pill.dart';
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

  testWidgets('Markdown 引用块在普通模式与墨模式下均无左侧粗竖线', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    BoxDecoration? paperDecoration;
    BoxDecoration? inkDecoration;

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              paperDecoration =
                  buildMoyueMarkdownStyleSheet(context).blockquoteDecoration
                      as BoxDecoration?;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(paperDecoration, isNotNull);
    final paperBorder = paperDecoration!.border! as Border;
    expect(paperBorder.left, paperBorder.right);
    expect(paperBorder.left, paperBorder.top);
    expect(paperBorder.left.width, lessThanOrEqualTo(1.0));

    await display.setMode(ReadingDisplayMode.ink);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          theme: buildMoyueTheme(
            inkMode: true,
            brightness: Brightness.light,
            seedColor: MoyuePalette.moss,
            fontFamily: MoyueFontFamily.ink,
          ),
          home: Builder(
            builder: (context) {
              inkDecoration =
                  buildMoyueMarkdownStyleSheet(context).blockquoteDecoration
                      as BoxDecoration?;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(inkDecoration, isNotNull);
    final inkBorder = inkDecoration!.border! as Border;
    expect(inkBorder.left, BorderSide.none);
    expect(inkBorder.right, BorderSide.none);
    expect(inkBorder.top.width, greaterThan(0));
    expect(inkBorder.bottom.width, greaterThan(0));
  });

  testWidgets('阅读器顶部标题栏与底部工具栏各按钮按各自背景明暗独立渲染前景色', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final document = ReadingDocument(
      id: 'tone-doc',
      title: '独立按钮配色测试',
      content: '# 标题\n\n正文内容。',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(home: ReaderDetailPage(document: document)),
      ),
    );
    await tester.pumpAndSettle();

    final sampler = tester.widget<ReaderOverlayToneSampler>(
      find.byType(ReaderOverlayToneSampler),
    );
    sampler.onChanged(
      const ReaderOverlayTone(
        top: Brightness.light,
        bottom: Brightness.light,
        topLeading: Brightness.dark,
        topTitle: Brightness.light,
        topAction: Brightness.dark,
        bottomSlots: [
          Brightness.dark,
          Brightness.light,
          Brightness.dark,
          Brightness.light,
        ],
      ),
    );
    await tester.pump();

    final header = tester.widget<FloatingDocumentHeader>(
      find.byType(FloatingDocumentHeader),
    );
    expect(header.leadingForegroundColor, Colors.white);
    expect(header.titleForegroundColor, Colors.black);
    expect(header.actionForegroundColor, Colors.white);

    final headerButtons = tester
        .widgetList<MoyueGlassIconButton>(
          find.descendant(
            of: find.byType(FloatingDocumentHeader),
            matching: find.byType(MoyueGlassIconButton),
          ),
        )
        .toList();
    expect(headerButtons[0].foregroundColor, Colors.white);
    expect(headerButtons[1].foregroundColor, Colors.white);
    final titlePill = tester.widget<MoyueGlassTitlePill>(
      find.descendant(
        of: find.byType(FloatingDocumentHeader),
        matching: find.byType(MoyueGlassTitlePill),
      ),
    );
    expect(titlePill.foregroundColor, Colors.black);

    final toolbarButtons = tester
        .widgetList<MoyueGlassIconButton>(
          find.descendant(
            of: find.byKey(const ValueKey('reader-chrome-toolbar')),
            matching: find.byType(MoyueGlassIconButton),
          ),
        )
        .toList();
    expect(toolbarButtons, hasLength(4));
    expect(toolbarButtons[0].foregroundColor, Colors.white);
    expect(toolbarButtons[1].foregroundColor, Colors.black);
    expect(toolbarButtons[2].foregroundColor, Colors.white);
    expect(toolbarButtons[3].foregroundColor, Colors.black);
  });

  testWidgets('阅读首页文件夹行与文档行高度完全一致', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final folder = LibraryFolder(
      id: 'folder-1',
      name: '技术笔记',
      updatedAt: DateTime(2026, 12, 1, 10, 0),
      documents: [
        ReadingDocument(
          id: 'in-folder-1',
          title: '内部文档',
          content: '# 内部',
          kind: DocumentKind.markdown,
          updatedAt: DateTime(2026, 12, 1, 10, 0),
          folderId: 'folder-1',
        ),
      ],
    );
    final doc = ReadingDocument(
      id: 'root-doc-1',
      title: '欢迎使用墨阅',
      content: '# 欢迎',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026, 12, 1, 12, 0),
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: Scaffold(
            body: LibraryPage(
              documents: [doc],
              folders: [folder],
              loading: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final rows = find.byType(PaperSelectableRow);
    expect(rows, findsNWidgets(2));
    final folderSize = tester.getSize(rows.at(0));
    final docSize = tester.getSize(rows.at(1));
    expect(folderSize.height, closeTo(docSize.height, 0.5));
  });
}
