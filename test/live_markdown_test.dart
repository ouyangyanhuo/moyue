import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/features/editor/editor_intelligence.dart';
import 'package:moyue_application/features/editor/live_markdown.dart';
import 'package:moyue_application/features/editor/editor_page.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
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
    e.changeMode(false);
    expect(e.text, '**中汉文**');
    e.undo();
    expect(e.text, '**中文**');
    e.undo();
    expect(e.text, '中文');
    e.undo(redo: true);
    e.changeMode(true);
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
      expect(e.source.text, '$before\n');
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
    e.changeMode(false);
    expect(e.selection.start, offset + 2);
    e.changeMode(true);
    expect(e.source.selection.start, offset + 2);
  });

  testWidgets('斜杠标题命令不会将数字或指令留在正文', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: MarkdownEditorPage()));
    final body = find.byType(TextField).last;
    await tester.enterText(body, '/h3');
    await tester.pump();
    await tester.tap(find.textContaining('H3'));
    await tester.pump();
    final e =
        tester.widget<TextField>(body).controller! as LiveMarkdownController;
    input(e, '三级标题');
    expect(e.source.text, '### 三级标题');
    expect(e.text, '三级标题');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('即时编辑器展示交互块，点击待办可切换和撤销', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: MarkdownEditorPage()));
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
  testWidgets('斜杠菜单过滤并插入，源码切换不改正文', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: MarkdownEditorPage()));
    final body = find.byType(TextField).last;
    await tester.enterText(body, '/task');
    await tester.pump();
    await tester.tap(find.text('待办事项'));
    await tester.pump();
    final e =
        tester.widget<TextField>(body).controller! as LiveMarkdownController;
    expect(e.source.text, '- [ ] ');
    e.changeMode(false);
    await tester.pump();
    expect(e.text, '- [ ] ');
    await tester.pumpWidget(const SizedBox());
  });
}
