import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/features/library/library_page.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/widgets/scrolling_title.dart';

const _first = '第一篇超长文档的文件名';
const _second = '第二篇超长文档的文件名';
const _short = '短标题';
final _mask = find.byKey(const ValueKey('scrolling-title-edge-fade'));

Finder _title(String name) =>
    find.byWidgetPredicate((w) => w is ScrollingTitle && w.text == name);

Future<void> _swipe(WidgetTester tester, String name, [double dx = -60]) async {
  await tester.drag(_title(name), Offset(dx, 0));
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

Widget _list({bool reduced = false}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduced),
    child: Scaffold(
      body: SizedBox(
        width: 96,
        child: ListView(
          itemExtent: 48,
          children: const [
            ScrollingTitle(_first),
            ScrollingTitle(_second),
            ScrollingTitle(_short),
          ],
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('左滑只预览当前长标题，末尾停留后平滑复位且不循环', (tester) async {
    await tester.pumpWidget(_list());
    final before = tester.getTopLeft(find.text(_first));
    await _swipe(tester, _short);
    expect(_mask, findsNothing);
    await _swipe(tester, _first);
    expect(_mask, findsOneWidget);
    expect(tester.getTopLeft(find.text(_first)).dx, lessThan(before.dx));
    await tester.pump(const Duration(seconds: 12));
    final end = tester.getTopLeft(find.text(_first)).dx;
    expect(tester.getTopRight(find.text(_first)).dx, closeTo(96, 0.5));
    await tester.pump(const Duration(milliseconds: 1190));
    expect(tester.getTopLeft(find.text(_first)).dx, end);
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump(const Duration(milliseconds: 180));
    expect(
      tester.getTopLeft(find.text(_first)).dx,
      inExclusiveRange(end, before.dx),
    );
    await tester.pump(const Duration(milliseconds: 180));
    await tester.pump();
    expect(_mask, findsNothing);
    expect(tester.getTopLeft(find.text(_first)), before);
    await tester.pump(const Duration(seconds: 3));
    expect(_mask, findsNothing);
  });

  testWidgets('切换预览、右滑、关闭 TickerMode 及时取消并释放滚动视图', (tester) async {
    Widget app(bool enabled) => TickerMode(enabled: enabled, child: _list());
    await tester.pumpWidget(app(true));
    await _swipe(tester, _first);
    await _swipe(tester, _second);
    expect(_mask, findsOneWidget);
    expect(tester.getTopLeft(find.text(_first)).dx, 0);
    expect(tester.getTopLeft(find.text(_second)).dx, lessThan(0));
    await _swipe(tester, _second, 60);
    await tester.pumpAndSettle();
    expect(_mask, findsNothing);
    await _swipe(tester, _first);
    await tester.pumpWidget(app(false));
    await tester.pumpWidget(app(true));
    expect(_mask, findsNothing);
  });

  testWidgets('减少动态效果时第一下滑动就能手动查看，松手停在原处', (tester) async {
    await tester.pumpWidget(_list(reduced: true));
    await _swipe(tester, _first);
    final offset = tester.getTopLeft(find.text(_first)).dx;
    expect(offset, closeTo(-60, 1));
    await tester.pump(const Duration(seconds: 10));
    expect(tester.getTopLeft(find.text(_first)).dx, offset);
    await _swipe(tester, _first, 80);
    expect(_mask, findsNothing);
  });

  testWidgets('预览中点按仍能打开文件夹，子目录和文档独立预览，返回后不续播', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final directory = '资料目录' * 20;
    final nested = '子目录' * 30;
    final document = '章节' * 40;
    final folder = LibraryFolder(
      id: 'folder-1',
      name: directory,
      updatedAt: DateTime(2026),
      subfolderPaths: [nested],
      documents: [
        ReadingDocument(
          id: 'inside',
          title: document,
          folderId: 'folder-1',
          relativePath: 'markdown/folder-1/inside.md',
          kind: DocumentKind.markdown,
          content: '',
          updatedAt: DateTime(2026),
        ),
      ],
    );
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: Scaffold(
            body: LibraryPage(
              loading: false,
              documents: const [],
              folders: [folder],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _swipe(tester, directory);
    expect(_mask, findsOneWidget);
    await tester.tap(_title(directory));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    Finder preview(String name) =>
        find.descendant(of: _title(name), matching: _mask);
    await _swipe(tester, nested);
    expect(preview(nested), findsOneWidget);
    await _swipe(tester, document);
    expect(preview(nested), findsNothing);
    expect(preview(document), findsOneWidget);
    Navigator.of(tester.element(_title(document))).pop();
    await tester.pumpAndSettle();
    expect(_title(directory), findsOneWidget);
    expect(_mask, findsNothing);
  });

  testWidgets('书库文件及文件夹横滑不打开，纵滑和长按仍归列表处理', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final title = '资料集' * 32;
    final name = '文件夹' * 32;
    final docs = [
      for (var i = 0; i < 16; i++)
        ReadingDocument(
          id: 'item-$i',
          title: i == 0 ? title : '文档 $i',
          kind: DocumentKind.markdown,
          content: '',
          updatedAt: DateTime(2026, 1, 20 - i),
          folderId: 'dir-$i',
          relativePath: 'markdown/dir-$i/note.md',
          sortOrder: i,
        ),
    ];
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: Scaffold(
            body: LibraryPage(
              loading: false,
              documents: docs,
              folders: [
                LibraryFolder(
                  id: 'f',
                  name: name,
                  documents: const [],
                  updatedAt: DateTime(2026),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final tag = tester.getTopLeft(find.text('MD').first);
    await _swipe(tester, name);
    expect(_mask, findsOneWidget);
    await _swipe(tester, title);
    expect(_mask, findsOneWidget);
    expect(tester.getTopLeft(find.text('MD').first), tag);
    expect(
      tester.getTopLeft(find.text(title)).dx,
      lessThan(tester.getTopLeft(_title(title)).dx),
    );
    final top = tester.getTopLeft(_title(title)).dy;
    await tester.drag(_title(title), const Offset(0, -55));
    await tester.pumpAndSettle();
    expect(_mask, findsNothing);
    expect(tester.getTopLeft(_title(title)).dy, lessThan(top));
    await _swipe(tester, title);
    final hold = await tester.startGesture(tester.getCenter(_title(title)));
    await tester.pump(const Duration(milliseconds: 650));
    expect(find.byKey(const ValueKey('library-drag-delete')), findsOneWidget);
    expect(_mask, findsNothing);
    await hold.up();
    await tester.pumpAndSettle();
  });
}
