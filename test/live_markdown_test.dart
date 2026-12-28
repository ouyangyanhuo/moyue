import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/rendering.dart' show RenderEditable;
import 'package:moyue_application/features/reader/document/document_reader_page.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:moyue_application/features/editor/editor_intelligence.dart';
import 'package:moyue_application/features/editor/live_markdown.dart';
import 'package:moyue_application/features/editor/document_editor_page.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

LiveMarkdownController editor([String raw = '', bool live = true]) {
  final c = TextEditingController(text: raw)
    ..selection = TextSelection.collapsed(offset: raw.length);
  final e = LiveMarkdownController(
    c,
    embed: (_, _, _) => const SizedBox(),
    live: live,
  );
  addTearDown(() {
    e.dispose();
    c.dispose();
  });
  return e;
}

void input(LiveMarkdownController e, String s) {
  e.value = editRange(e.text, e.selection.start, e.selection.end, s);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('编辑正文复用未改动的标题，字号改变时重新构建', (tester) async {
    final e = editor('# 标题\n正文');
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    TextSpan heading(double size) {
      final span = e.buildTextSpan(
        context: tester.element(find.byType(ScaffoldMessenger)),
        style: TextStyle(fontSize: size),
        withComposing: false,
      );
      return span.children!.whereType<TextSpan>().firstWhere(
        (child) => child.text == '标题',
      );
    }
    final first = heading(16);
    input(e, '新增内容');
    expect(heading(16), same(first));
    final larger = heading(20);
    expect(larger.style!.fontSize, greaterThan(first.style!.fontSize!));
    expect(e.source.text, '# 标题\n正文新增内容');
  });

  test('编辑模式独立保存，重启后恢复', () async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final a = MoyueDisplayPreferences();
    expect(a.markdownEditorMode, MarkdownEditorMode.live);
    a.setMarkdownEditorMode(MarkdownEditorMode.source);
    await Future<void>.delayed(Duration.zero);
    final b = MoyueDisplayPreferences();
    await b.load();
    expect(b.markdownEditorMode, MarkdownEditorMode.source);
    a.dispose();
    b.dispose();
  });
  test('本地标题忽略代码、图片，优先正文一级标题，限制样本长度', () {
    final t = suggestTitles(
      '```\n# 密钥\n```\n![相册](images/a.png)\n开篇\n# **星空观测**\n我们在研究星空观测，观测方法。',
    );
    expect(t.first, '星空观测');
    expect(t, hasLength(lessThanOrEqualTo(3)));
    expect(t.join(), isNot(contains('密钥')));
    expect(titleSample('字' * 6000).length, 4000);
    expect(quickTitle('![照片](images/a.png)', '图片笔记'), '图片笔记');
  });
  test('选区加粗仅改变原文，输入法提交一次，撤销和模式切换不丢失标记', () {
    final e = editor('中文');
    e.selection = const TextSelection(baseOffset: 0, extentOffset: 2);
    e.toggle(MdStyle.bold);
    expect(e.text, '中文');
    expect(e.source.text, '**中文**');
    e.selection = const TextSelection.collapsed(offset: 1);
    e.value = const TextEditingValue(
      text: '中han文',
      selection: TextSelection.collapsed(offset: 4),
      composing: TextRange(start: 1, end: 4),
    );
    expect(e.source.text, '**中文**');
    e.value = const TextEditingValue(
      text: '中汉文',
      selection: TextSelection.collapsed(offset: 2),
    );
    expect(e.source.text, '**中汉文**');
    expect(editor(e.source.text, false).text, '**中汉文**');
    e.undo();
    expect(e.source.text, '**中文**');
    e.undo();
    expect(e.text, '中文');
    e.undo(redo: true);
    expect(e.source.text, '**中文**');
  });
  test('无选区先启用样式，继续输入并结束样式不产生占位文字', () {
    final e = editor();
    e.toggle(MdStyle.bold);
    expect(e.source.text, isEmpty);
    input(e, '今');
    input(e, '天');
    expect(e.source.text, '**今天**');
    e.toggle(MdStyle.bold);
    input(e, '下雨');
    expect(e.source.text, '**今天**下雨');
    expect(e.text, '今天下雨');
  });
  testWidgets('表格末尾回车后，输入文字前光标就要落在下一行行首', (tester) async {
    tester.view.physicalSize = const Size(1200, 2670);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: DocumentEditorPage()));
    final field = find.byType(TextField).last;
    await tester.showKeyboard(field);
    final e =
        tester.widget<TextField>(field).controller! as LiveMarkdownController;
    const table = '| 列 1 | 列 2 |\n| --- | --- |\n|   |   |';
    e.source.value = editRange('', 0, 0, table);
    await tester.pump();
    final render = tester
        .state<EditableTextState>(find.byType(EditableText).last)
        .renderEditable;
    Rect caret() => render
        .getLocalRectForCaret(render.selection!.extent)
        .shift(render.localToGlobal(Offset.zero));
    final rect = tester.getRect(find.byType(Table));
    final positions = <Rect>[];
    for (int i = 1; i <= 4; i++) {
      if (i.isOdd) {
        tester.testTextInput.updateEditingValue(
          editRange(e.text, e.selection.start, e.selection.end, '\n'),
        );
      } else {
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      }
      await tester.pump();
      final breaks = '\n' * i;
      expect(e.source.text, '$table$breaks');
      expect(e.text, '\uFFFC$breaks');
      expect(e.selection.extentOffset, e.text.length);
      positions.add(caret());
    }
    expect(positions.first.top, greaterThanOrEqualTo(rect.bottom));
    expect(
      positions.first.top,
      lessThan(rect.bottom + render.preferredLineHeight),
    );
    for (final (i, pos) in positions.indexed) {
      expect(pos.left, closeTo(rect.left, 2));
      expect(
        pos.top,
        closeTo(positions.first.top + i * render.preferredLineHeight, 1),
      );
    }
    input(e, '字');
    await tester.pump();
    expect(caret().top, closeTo(positions.last.top, 1));
    expect(e.source.text, '$table\n\n\n\n字');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('表格后空行支持点击、退格、中文组词和复制，不向文档写入定位字符', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: DocumentEditorPage()));
    final field = find.byType(TextField).last;
    await tester.showKeyboard(field);
    final e =
        tester.widget<TextField>(field).controller! as LiveMarkdownController;
    const raw = '前文\n| a | b |\n| --- | --- |\n| x | y |\n';
    e.source.value = editRange('', 0, 0, raw);
    await tester.pump();
    final render = tester
        .state<EditableTextState>(find.byType(EditableText).last)
        .renderEditable;
    Rect caret() => render
        .getLocalRectForCaret(render.selection!.extent)
        .shift(render.localToGlobal(Offset.zero));
    final initial = caret();
    expect(initial.top, greaterThan(tester.getRect(find.byType(Table)).bottom));
    e.selectDocument();
    expect(e.selectedMarkdown, raw);
    await tester.pump();
    await tester.tapAt(initial.center + const Offset(100, 0));
    await tester.pump();
    expect(e.selection.isCollapsed, isTrue);
    expect(e.selection.extentOffset, e.text.length);
    expect(caret().top, closeTo(initial.top, 1));
    expect(caret().left, closeTo(initial.left, 1));
    expect(e.source.selection.extentOffset, raw.length);
    expect(e.text, '前文\n\uFFFC\n');
    e.value = editRange(e.text, e.text.length - 1, e.text.length, '');
    await tester.pump();
    expect(e.source.text, raw.trimRight());
    input(e, '\n');
    await tester.pump();
    expect(caret().top, closeTo(initial.top, 1));
    final start = e.text.length;
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: '${e.text}zi',
        selection: TextSelection.collapsed(offset: start + 2),
        composing: TextRange(start: start, end: start + 2),
      ),
    );
    await tester.pump();
    expect(caret().top, closeTo(initial.top, 1));
    tester.testTextInput.updateEditingValue(
      editRange(e.text, start, start + 2, '字'),
    );
    await tester.pump();
    expect(caret().top, closeTo(initial.top, 1));
    expect(e.source.text, '$raw字');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('工具栏创建列表后通过输入法连续换行和退出', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: DocumentEditorPage()));
    final field = find.byType(TextField).last;
    await tester.showKeyboard(field);
    await tester.pump();
    final c =
        tester.widget<TextField>(field).controller! as LiveMarkdownController;
    await tester.tap(find.byIcon(Icons.format_list_bulleted_rounded));
    await tester.pump();
    expect(c.source.text, '- ');
    Future<void> type(String s) async {
      tester.testTextInput.updateEditingValue(
        editRange(c.text, c.selection.start, c.selection.end, s),
      );
      await tester.pump();
    }

    await type('甲');
    await type('\n');
    expect(c.source.text, '- 甲\n- ');
    expect(c.text, '• 甲\n• ');
    await type('乙');
    await type('\n');
    expect(c.source.text, '- 甲\n- 乙\n- ');
    await type('\n');
    await type('段落');
    expect(c.source.text, '- 甲\n- 乙\n\n段落');
    expect(md.markdownToHtml(c.source.text), contains('</ul>\n<p>段落</p>'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('创建列表后实体键盘回车继续下一项', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: DocumentEditorPage()));
    final field = find.byType(TextField).last;
    await tester.showKeyboard(field);
    final e =
        tester.widget<TextField>(field).controller! as LiveMarkdownController;
    e.toggle(MdStyle.list);
    input(e, '甲');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(e.source.text, '- 甲\n- ');
    await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
    await tester.pump();
    expect(e.source.text, '- 甲\n\n');
    await tester.pumpWidget(const SizedBox());
  });

  test('列表中输入法同时提交中文与回车时仍续行', () {
    final e = editor();
    e.toggle(MdStyle.ordered);
    e.value = const TextEditingValue(
      text: '1. ni',
      selection: TextSelection.collapsed(offset: 5),
      composing: TextRange(start: 3, end: 5),
    );
    e.value = const TextEditingValue(
      text: '1. 你\n',
      selection: TextSelection.collapsed(offset: 5),
    );
    expect(e.source.text, '1. 你\n2. ');
    e.undo();
    expect(e.source.text, '1. ');
  });

  test('新建空列表时回车要移动光标，退出后可以继续写普通段落', () {
    for (final live in [true, false]) {
      for (final kind in [MdStyle.list, MdStyle.ordered, MdStyle.task]) {
        final e = editor('', live);
        e.toggle(kind);
        input(e, '\n');
        expect(e.text, '\n');
        expect(e.selection.extentOffset, 1);
        input(e, '正文');
        expect(e.source.text, '\n正文');
      }
    }
  });

  test('列表中按回车可分开当前项，待办续行保留缩进并取消勾选', () {
    for (final live in [true, false]) {
      final e = editor('  - [x] 第一第二', live);
      e.selection = TextSelection.collapsed(offset: e.text.indexOf('第二'));
      input(e, '\r\n');
      expect(e.source.text, '  - [x] 第一\n  - [ ] 第二');
      expect(e.selection.extentOffset, e.text.indexOf('第二'));
    }
  });

  test('任务、数字列表、引用续行和退出，配对符号及退格', () {
    for (final (before, after) in [
      ('- [x] 写完', '- [ ] '),
      ('8. 最后', '9. '),
      ('> 引用', '> '),
    ]) {
      final e = editor(before);
      input(e, '\n');
      expect(e.source.text, '$before\n$after');
      input(e, '\n');
      expect(
        e.source.text,
        before.startsWith('>') ? '$before\n' : '$before\n\n',
      );
    }
    final e = editor();
    input(e, '（');
    expect(e.source.text, '（）');
    e.value = editRange(e.text, 0, 1, '');
    expect(e.source.text, isEmpty);
  });
  test('表格、代码块、图片与公式原子化，整体选择删空支持撤销', () {
    const raw =
        '## 计划\n- [x] 好\n![图](test.png)\n| a | b |\n| --- | --- |\n|x|y|\n```dart\nx();\n```\n\$x^2\$';
    final e = editor(raw);
    expect(e.projection.runs.where((r) => r.atom).map((r) => r.kind), [
      MdStyle.task,
      MdStyle.image,
      MdStyle.table,
      MdStyle.fence,
      MdStyle.math,
    ]);
    e.selectDocument();
    input(e, '');
    expect(e.source.text, isEmpty);
    e.undo();
    expect(e.source.text, raw);
  });
  test('HTML、粘贴制表符、代码与网址', () {
    expect(
      htmlToMarkdown('<h2>标题</h2><p><b>粗体</b><script>bad</script></p>'),
      '## 标题\n\n**粗体**',
    );
    expect(structuredPaste('a\tb\nc\td'), contains('| --- | --- |'));
    expect(structuredPaste('void main(){\n}'), startsWith('```'));
    final e = editor('墨阅');
    e.selectDocument();
    input(e, 'https://example.org');
    expect(e.source.text, '[墨阅](https://example.org)');
  });
  test('跨格式删除保留未选中文字的边界，选区复制保留源码', () {
    final e = editor('**甲乙**与_丙丁_');
    e.selection = const TextSelection(baseOffset: 1, extentOffset: 4);
    input(e, '');
    expect(e.source.text, '**甲**_丁_');
    e.selectDocument();
    expect(e.selectedMarkdown, e.source.text);
  });
  test('连续输入公式直到闭合才显示，输入围栏并回车激活代码块', () {
    final e = editor();
    for (final s in [r'$', 'x', '+', '1']) {
      input(e, s);
    }
    expect(e.text, r'$x+1');
    input(e, r'$');
    expect(e.text, '\uFFFC');
    input(e, '\n');
    TextSelection? fence;
    e.onFence = (s) => fence = s;
    for (final s in ['`', '`', '`', 'dart', '\n']) {
      input(e, s);
    }
    expect(fence?.textInside(e.source.text), '```dart\n\n```');
  });
  test('加粗和斜体同时启用，不留下多余标记', () {
    final e = editor();
    e.toggle(MdStyle.bold);
    e.toggle(MdStyle.italic);
    input(e, '正文');
    expect(e.text, '正文');
    expect(e.source.text, '**_正文_**');
    e.selection = const TextSelection(baseOffset: 0, extentOffset: 2);
    e.toggle(MdStyle.italic);
    expect(e.source.text, '**正文**');
    e.toggle(MdStyle.bold);
    expect(e.source.text, '正文');
  });

  test('长文分段，重复段落复用，跨段编辑后原文可还原', () {
    final raw = List.generate(
      1000,
      (i) => '## 标题 $i\n\n相同的内容 **重点**\n\n',
    ).join();
    final e = editor(raw);
    expect(e.count, greaterThan(1));
    expect(e.cache.parsed, lessThan(200));
    e.activate(2, 3);
    input(e, '额外');
    expect(e.source.text.replaceFirst('额外', ''), raw);
    e.undo();
    expect(e.source.text, raw);
    expect(List.generate(e.count, e.chunk).join(), raw);
  });
  test('正文光标跨分段切换，非当前段内容保持原样', () {
    final raw = '文字 **强调**\n\n' * 2200;
    final e = editor(raw);
    expect(e.index, e.count - 1);
    final offset = raw.indexOf('强调', 10000);
    e.source.selection = TextSelection.collapsed(offset: offset);
    expect(e.start, lessThanOrEqualTo(offset));
    expect(e.end, greaterThan(offset));
    input(e, '重点');
    expect(e.source.text, raw.replaceRange(offset, offset, '重点'));
    expect(e.start + e.projection.raw(e.selection.start), offset + 2);
    expect(e.source.selection.start, offset + 2);
  });

  testWidgets('常驻工具栏标题按钮循环切换 H1/H2/H3，不将标记留在正文', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: DocumentEditorPage()));
    final body = find.byType(TextField).last;
    await tester.tap(body);
    await tester.pump();
    await tester.tap(find.text('H'));
    await tester.pump();
    await tester.tap(find.text('H1'));
    await tester.pump();
    await tester.tap(find.text('H2'));
    await tester.pump();
    expect(find.text('H3'), findsOneWidget);
    final e =
        tester.widget<TextField>(body).controller! as LiveMarkdownController;
    input(e, '三级标题');
    expect(e.source.text, '### 三级标题');
    expect(e.text, '三级标题');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('即时编辑器展示交互块，点击待办可切换和撤销', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: DocumentEditorPage()));
    await tester.pump();
    final body = find.byType(TextField).last;
    await tester.enterText(
      body,
      '# 标题\n- [ ] 正文\n```dart\nint a = 1;\n```\n|a|b|\n|---|---|\n|1|2|\n\$x^2\$',
    );
    await tester.pump();
    final e =
        tester.widget<TextField>(body).controller! as LiveMarkdownController;
    expect(e.text, startsWith('标题\n\uFFFC'));
    await tester.pumpAndSettle();
    // Pasting the full sample reveals its last line. Return to the task row.
    tester
        .widget<CustomScrollView>(
          find.byKey(const ValueKey('editor-body-scroll')),
        )
        .controller!
        .jumpTo(0);
    await tester.pump();
    expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget);
    await tester.tap(find.byIcon(Icons.check_box_outline_blank));
    await tester.pump();
    expect(e.source.text, contains('[x]'));
    expect(
      find.descendant(
        of: body,
        matching: find.byIcon(Icons.check_box_outlined),
      ),
      findsOneWidget,
    );
    e.undo();
    await tester.pump();
    expect(e.source.text, contains('[ ]'));
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('常驻工具栏插入待办，源码模式显示完整标记', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: DocumentEditorPage()));
    final body = find.byType(TextField).last;
    await tester.tap(body);
    await tester.pump();
    final taskButton = find.byIcon(Icons.check_box_outlined);
    await tester.ensureVisible(taskButton);
    await tester.tap(taskButton);
    await tester.pump();
    final e =
        tester.widget<TextField>(body).controller! as LiveMarkdownController;
    expect(e.source.text, '- [ ] ');
    expect(editor(e.source.text, false).text, '- [ ] ');
    await tester.pumpWidget(const SizedBox());
  });

  test('新增表格行保留分隔行和列数，粘贴的单元格换行不拆行', () {
    const original = '| 日期 | 事项 |\n| :--- | ---: |\n| 一 | 运动 |';
    final value = insertTableRow(
      const TextEditingValue(
        text: original,
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    expect(value.text, '| 日期 | 事项 |\n| :--- | ---: |\n|  |  |\n| 一 | 运动 |');
    expect(value.text[value.selection.start - 1], ' ');
    expect(
      insertTableCellBreak(const TextEditingValue(text: original)).text,
      endsWith('运动 <br>|'),
    );
    expect(
      htmlToMarkdown(
        '<table><tr><th>A</th><th>B</th></tr><tr><td>上<br>下</td><td>二</td></tr></table>',
      ),
      contains('| 上<br>下 | 二 |'),
    );
  });

  testWidgets('即时排版为表格和大标题留足行高，长单元格折行并支持显式换行', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: DocumentEditorPage()));
    final field = find.byType(TextField).last;
    const raw =
        '# 标题\n前文\n| A | B |\n| --- | --- |\n| 第一行<br>第二行 | 这里是一段很长的文字用来验证窄屏下表格中的段落可以自动折行 |\n后文';
    await tester.enterText(field, raw);
    await tester.pump();
    final c =
        tester.widget<TextField>(field).controller! as LiveMarkdownController;
    final render = tester
        .state<EditableTextState>(find.byType(EditableText).last)
        .renderEditable;
    Rect bounds(RenderEditable box, String value) {
      final i = c.text.indexOf(value);
      final selection = TextSelection(
        baseOffset: i,
        extentOffset: i + value.length,
      );
      return box
          .getBoxesForSelection(selection)
          .first
          .toRect()
          .shift(box.localToGlobal(Offset.zero));
    }

    final table = find.byType(Table);
    expect(table, findsOneWidget);
    final rect = tester.getRect(table);
    expect(rect.top, greaterThanOrEqualTo(bounds(render, '前文').bottom - 1));
    expect(rect.bottom, lessThanOrEqualTo(bounds(render, '后文').top + 1));
    expect(
      bounds(render, '标题').bottom,
      lessThanOrEqualTo(bounds(render, '前文').top + 1),
    );
    final cells = find.descendant(of: table, matching: find.byType(RichText));
    final cellText = tester
        .widgetList<RichText>(cells)
        .map((w) => w.text.toPlainText())
        .join();
    expect(cellText, contains('第一行\n第二行'));
    expect(
      tester.getSize(cells.last).height,
      greaterThan(tester.getSize(cells.first).height * 2),
    );
    await tester.tapAt(rect.center);
    await tester.pumpAndSettle();
    expect(find.text('单元格换行'), findsOneWidget);
    expect(find.text('新增行'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    final sheet = find.byKey(const ValueKey('editor-fields-action-sheet'));
    expect(sheet, findsOneWidget);
    final controller = tester
        .widget<TextField>(
          find.descendant(of: sheet, matching: find.byType(TextField)),
        )
        .controller!;
    controller.selection = TextSelection.collapsed(
      offset: controller.text.indexOf('一行'),
    );
    await tester.tap(find.text('单元格换行'));
    await tester.pump();
    expect(controller.text, contains('第<br>一行'));
    await tester.tap(find.text('新增行'));
    await tester.pump();
    expect(controller.text, endsWith('\n|  |  |'));
    await tester.tap(find.descendant(of: sheet, matching: find.text('保存')));
    await tester.pumpAndSettle();
    expect(c.source.text, endsWith('\n|  |  |\n后文'));
    expect(find.byType(Table), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('更多菜单只保留查找、统计、生成标题和复制全文', (tester) async {
    for (final mode in MarkdownEditorMode.values) {
      final leftHanded = mode == MarkdownEditorMode.source;
      final display = MoyueDisplayPreferences()
        ..setMarkdownEditorMode(mode)
        ..setLeftHandedMode(leftHanded);
      addTearDown(display.dispose);
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: const MaterialApp(home: DocumentEditorPage()),
        ),
      );
      await tester.tap(find.bySemanticsLabel('更多'));
      await tester.pumpAndSettle();
      final menu = find.byKey(const ValueKey('editor-more-menu'));
      expect(menu, findsOneWidget);
      expect(find.byType(prism.PopupMenu), findsOneWidget);
      final popupRoute =
          ModalRoute.of(tester.element(menu))! as prism.AnchoredPopupRoute<void>;
      expect(
        popupRoute.placement,
        leftHanded
            ? prism.PopupPlacement.overAnchorStart
            : prism.PopupPlacement.overAnchorEnd,
      );
      expect(popupRoute.sourceImage, isNotNull);
      expect(popupRoute.sourceImage!.value, isNotNull);
      expect(
        popupRoute.reverseTransitionDuration,
        const Duration(milliseconds: 500),
      );
      for (final label in const ['查找替换', '字数统计', '生成标题', '复制全文']) {
        expect(find.descendant(of: menu, matching: find.text(label)), findsOneWidget);
      }
      await tester.tap(find.descendant(of: menu, matching: find.text('字数统计')));
      await tester.pumpAndSettle();
      for (final statLabel in const ['字符', '行数', '词数', '用时']) {
        expect(find.descendant(of: menu, matching: find.text(statLabel)), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('自适应的 Markdown 和 HTML 使用书库背景，独立配色保留专属底色', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    for (final kind in [DocumentKind.html, DocumentKind.markdown]) {
      final doc = ReadingDocument(
        id: kind.name,
        title: '背景',
        content: kind == DocumentKind.html ? '<p>内容</p>' : '内容',
        kind: kind,
        updatedAt: DateTime(2026),
      );
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            home: DocumentReaderPage(
              key: ValueKey(kind),
              document: doc,
              readOnly: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MoyueBackdrop), findsOneWidget);
      expect(
        find.byKey(const ValueKey('moyue-normal-backdrop')),
        findsOneWidget,
      );
    }
    display.setMarkdownThemeId('github-dark');
    await tester.pumpAndSettle();
    expect(find.byType(MoyueBackdrop), findsNothing);
    expect(
      tester.widget<MoyuePaperSurface>(find.byType(MoyuePaperSurface)).color,
      const Color(0xff0d1117),
    );
    await tester.pumpWidget(const SizedBox());
  });
}
