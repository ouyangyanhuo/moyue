import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/features/reader/chunked_markdown_view.dart';
import 'package:moyue_application/features/reader/markdown_math.dart';
import 'package:moyue_application/features/reader/reader_detail_page.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('整体渲染允许重复块公式和缺失图片共存', (tester) async {
    final display = MoyueDisplayPreferences()
      ..setMarkdownRenderingMode(MarkdownRenderingMode.wholeDocument);
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: ReaderDetailPage(
            document: ReadingDocument(
              id: 'repeat-math-missing-image',
              title: '公式与缺失图片',
              content: '\$\$a+b\$\$\n\n![missing](missing.png)\n\n\$\$a+b\$\$',
              kind: DocumentKind.markdown,
              updatedAt: DateTime(2026),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('引用的资源不存在'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('markdown-latex-block')),
      findsNWidgets(2),
    );
  });

  for (final expression in [
    r'\frac{a}{b}+\sqrt[3]{x}',
    r'\sum_{i=1}^{n}x_i',
    r'\begin{matrix}a&b\\c&d\end{matrix}',
    r'\begin{aligned}a&=b\\c&=d\end{aligned}',
    r'\phantom{x}+\hat{y}',
    'é+a',
  ]) {
    testWidgets('相同复杂公式同时显示时不共享渲染 Key: $expression', (tester) async {
      final cache = MoyueLatexRenderCache();
      Widget formula() => cache.resolve(
        expression: expression,
        display: true,
        style: const TextStyle(fontSize: 16, color: Colors.black),
        errorColor: Colors.grey,
        fallbackText: expression,
        textScaleFactor: 1,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: Column(children: [formula(), formula()])),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(Math), findsNWidgets(2));
      expect(find.byKey(const ValueKey('markdown-latex-error')), findsNothing);
      expect(cache.debugParseCount, 1);
    });
  }

  test('Markdown LaTeX 语法识别行内与块级公式', () {
    final nodes =
        md.Document(
          extensionSet: md.ExtensionSet.gitHubWeb,
          blockSyntaxes: buildMoyueMarkdownBlockSyntaxes(),
          inlineSyntaxes: buildMoyueMarkdownInlineSyntaxes(),
        ).parse(r'''
行内公式 $E = mc^2$ 与 \(a^2+b^2=c^2\)。

$$
\frac{-b \pm \sqrt{b^2-4ac}}{2a}
$$

\[
\int_0^1 x^2\,dx
\]
''');

    final formulas = <md.Element>[];
    void collect(md.Node node) {
      if (node case final md.Element element) {
        if (element.tag == moyueInlineLatexTag ||
            element.tag == moyueBlockLatexTag) {
          formulas.add(element);
        }
        for (final child in element.children ?? const <md.Node>[]) {
          collect(child);
        }
      }
    }

    for (final node in nodes) {
      collect(node);
    }
    expect(
      formulas.where((formula) => formula.tag == moyueInlineLatexTag),
      hasLength(2),
    );
    expect(
      formulas.where((formula) => formula.tag == moyueBlockLatexTag),
      hasLength(2),
    );
    expect(
      formulas.map((formula) => formula.textContent),
      contains(r'\frac{-b \pm \sqrt{b^2-4ac}}{2a}'),
    );
  });

  test('LaTeX 解析结果使用有界 LRU 缓存', () {
    final cache = MoyueLatexRenderCache(maximumEntries: 2);
    const style = TextStyle(fontSize: 16, color: Colors.black);
    Widget resolve(String expression) => cache.resolve(
      expression: expression,
      display: false,
      style: style,
      errorColor: Colors.grey,
      fallbackText: '\$$expression\$',
      textScaleFactor: 1,
    );

    final first = resolve('a+b');
    final reused = resolve('a+b');
    // Reuse parsing, but never mount one keyed math subtree twice.
    expect(identical(first, reused), isFalse);
    expect(cache.debugParseCount, 1);

    resolve('c+d');
    resolve('e+f');
    expect(cache.debugEntryCount, 2);
    expect(cache.debugParseCount, 3);
  });

  testWidgets('Markdown 阅读器原生渲染公式', (tester) async {
    final document = ReadingDocument(
      id: 'latex-reader',
      title: '公式.md',
      content:
          r'行内 $E=mc^2$'
          '\n\n'
          r'$$\frac{a}{b}$$',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      MaterialApp(home: ReaderDetailPage(document: document)),
    );
    await tester.pumpAndSettle();

    expect(find.byType(Math), findsNWidgets(2));
    expect(find.byKey(const ValueKey('markdown-latex-inline')), findsOneWidget);
    expect(find.byKey(const ValueKey('markdown-latex-block')), findsOneWidget);
    expect(find.byKey(const ValueKey('markdown-latex-error')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('长公式文档仅解析视口附近内容', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    moyueLatexRenderCache.debugClear();
    addTearDown(moyueLatexRenderCache.debugClear);
    final document = ReadingDocument(
      id: 'latex-performance',
      title: '长公式.md',
      content: List<String>.generate(
        100,
        (index) => '\$\$\nx_{$index}=\\frac{$index}{${index + 1}}\n\$\$',
      ).join('\n\n'),
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      MaterialApp(home: ReaderDetailPage(document: document)),
    );
    await tester.pumpAndSettle();

    final initialParseCount = moyueLatexRenderCache.debugParseCount;
    expect(initialParseCount, greaterThan(0));
    expect(initialParseCount, lessThan(20));
    expect(
      find.byKey(
        const ValueKey('markdown-latex-placeholder'),
        skipOffstage: false,
      ),
      findsWidgets,
    );

    await tester.drag(
      find.byKey(const ValueKey('markdown-document-selection-area')),
      const Offset(0, -2200),
    );
    await tester.pumpAndSettle();

    expect(
      moyueLatexRenderCache.debugParseCount,
      greaterThan(initialParseCount),
    );
    expect(moyueLatexRenderCache.debugParseCount, lessThan(100));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Markdown 可跨段全选并复制', (tester) async {
    String? copiedText;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copiedText =
            (call.arguments as Map<Object?, Object?>)['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    final document = ReadingDocument(
      id: 'select-reader',
      title: '选择.md',
      content:
          r'# 跨段选择'
          '\n\n'
          r'第一段正文 $E=mc^2$。'
          '\n\n'
          r'$$\frac{a}{b}$$'
          '\n\n第二段正文。',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      MaterialApp(home: ReaderDetailPage(document: document)),
    );
    await tester.pumpAndSettle();

    final markdown = tester.widget<Markdown>(find.byType(Markdown));
    expect(markdown.selectable, isFalse);
    final selectionArea = tester.state<SelectionAreaState>(
      find.byKey(const ValueKey('markdown-document-selection-area')),
    );
    selectionArea.selectableRegion.contextMenuButtonItems
        .firstWhere((item) => item.type == ContextMenuButtonType.selectAll)
        .onPressed!();
    await tester.pump();
    selectionArea.selectableRegion.contextMenuButtonItems
        .firstWhere((item) => item.type == ContextMenuButtonType.copy)
        .onPressed!();
    await tester.pump();

    expect(copiedText, contains('跨段选择'));
    expect(copiedText, contains('第一段正文'));
    expect(copiedText, contains('E=mc^2'));
    expect(copiedText, contains(r'\frac{a}{b}'));
    expect(copiedText, contains('第二段正文。'));
  });

  testWidgets('整体渲染可选择并复制尚未滚动到的全文', (tester) async {
    String? copiedText;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copiedText =
            (call.arguments as Map<Object?, Object?>)['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final display = MoyueDisplayPreferences()
      ..setMarkdownRenderingMode(MarkdownRenderingMode.wholeDocument);
    addTearDown(display.dispose);
    final document = ReadingDocument(
      id: 'whole-document-selection',
      title: '全文选择.md',
      content: [
        '# 全文选择',
        ...List<String>.generate(120, (index) => '第 $index 段正文。'),
        '全文末尾标记。',
      ].join('\n\n'),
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

    expect(
      find.byKey(const ValueKey('markdown-whole-document-renderer')),
      findsOneWidget,
    );
    expect(find.byType(MarkdownBody), findsOneWidget);
    expect(find.byType(Markdown), findsNothing);
    final selectionArea = tester.state<SelectionAreaState>(
      find.byKey(const ValueKey('markdown-document-selection-area')),
    );
    selectionArea.selectableRegion.contextMenuButtonItems
        .firstWhere((item) => item.type == ContextMenuButtonType.selectAll)
        .onPressed!();
    await tester.pump();
    selectionArea.selectableRegion.contextMenuButtonItems
        .firstWhere((item) => item.type == ContextMenuButtonType.copy)
        .onPressed!();
    await tester.pump();

    expect(copiedText, contains('全文选择'));
    expect(copiedText, contains('第 119 段正文。'));
    expect(copiedText, contains('全文末尾标记。'));
  });

  testWidgets('分段渲染长文全选时展开完整内容并复制未加载的末尾', (tester) async {
    String? copiedText;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copiedText =
            (call.arguments as Map<Object?, Object?>)['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final document = ReadingDocument(
      id: 'segmented-select-all',
      title: '分段全选.md',
      content: [
        '# 分段全选',
        ...List<String>.generate(
          120,
          (index) => '第 $index 段：这是用于测试分段渲染和选择操作的正文。',
        ),
        '全文末尾标记。',
      ].join('\n\n'),
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      MaterialApp(home: ReaderDetailPage(document: document)),
    );
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('markdown-document-selection-area')),
      const Offset(0, -600),
    );
    await tester.pump();
    final areaFinder = find.byKey(
      const ValueKey('markdown-document-selection-area'),
    );
    ChunkedMarkdownViewState chunks() =>
        tester.state<ChunkedMarkdownViewState>(find.byType(ChunkedMarkdownView));
    chunks().jumpToSection(2, sectionOffset: 125);
    await tester.pumpAndSettle();
    final inactiveArea = tester.widget<SelectionArea>(areaFinder);
    final beforeCopy = chunks().captureAnchor()!;
    expect(beforeCopy.sectionIndex, 2);
    final inactiveRegion = tester.state<SelectionAreaState>(areaFinder);
    final inactiveMenu = inactiveArea.contextMenuBuilder!(
      tester.element(areaFinder),
      inactiveRegion.selectableRegion,
    ) as AdaptiveTextSelectionToolbar;
    expect(inactiveMenu.anchors.primaryAnchor.dx.isFinite, isTrue);
    expect(inactiveMenu.anchors.primaryAnchor.dy.isFinite, isTrue);
    await tester.longPressAt(const Offset(110, 300));
    await tester.pump();
    final selectionArea = tester.state<SelectionAreaState>(
      find.byKey(const ValueKey('markdown-document-selection-area')),
    );
    final area = tester.widget<SelectionArea>(
      find.byKey(const ValueKey('markdown-document-selection-area')),
    );
    final menu = area.contextMenuBuilder!(
      tester.element(
        find.byKey(const ValueKey('markdown-document-selection-area')),
      ),
      selectionArea.selectableRegion,
    ) as AdaptiveTextSelectionToolbar;
    menu.buttonItems!
        .firstWhere((item) => item.type == ContextMenuButtonType.selectAll)
        .onPressed!();
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(find.byType(MarkdownBody), findsOneWidget);
    expect(find.byType(Markdown), findsNothing);
    expect(
      tester.state<SelectionAreaState>(
        find.byKey(const ValueKey('markdown-document-selection-area')),
      ),
      same(selectionArea),
    );
    final expandedMenu = tester.widget<SelectionArea>(areaFinder).contextMenuBuilder!(
      tester.element(areaFinder),
      selectionArea.selectableRegion,
    ) as AdaptiveTextSelectionToolbar;
    expandedMenu.buttonItems!
        .firstWhere((item) => item.type == ContextMenuButtonType.copy)
        .onPressed!();
    await tester.pumpAndSettle();
    expect(copiedText, contains('全文末尾标记。'));
    expect(find.byKey(const ValueKey('markdown-whole-document-renderer')), findsNothing);
    final restored = chunks().captureAnchor()!;
    expect(restored.sectionIndex, beforeCopy.sectionIndex);
    expect(restored.sectionOffset, closeTo(beforeCopy.sectionOffset, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('UnderNode 与 StretchyOpNode 重复出现且超宽行内公式不会报错或溢出', (
    tester,
  ) async {
    moyueLatexRenderCache.debugClear();
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final errors = <String>[];
    final oldOnError = FlutterError.onError;
    FlutterError.onError = (details) => errors.add(details.exceptionAsString());
    addTearDown(() => FlutterError.onError = oldOnError);

    final document = ReadingDocument(
      id: 'math-under-stretchy-overflow',
      title: '公式兼容性测试',
      content: r'''
# 公式兼容性

稳态误差定义为 $e_{\mathrm{ss}}=\lim_{t\rightarrow\infty}e(t)$，再次出现 $e_{\mathrm{ss}}=\lim_{t\rightarrow\infty}e(t)$。

带上下标伸长箭头 $A \xrightarrow{f} B$ 与 $A \xleftarrow[g]{f} B$ 以及 $\underset{x \to 0}{\text{min}} f(x)$。

超宽行内公式：$\boxed{G_\delta(s)=\frac{\Delta(s)}{U_\delta(s)}\frac{K_{t,s}}{L_sJ_\delta s^3+(R_sJ_\delta+L_sB_\delta)s^2+(R_sB_\delta+L_sK_\delta+K_{e,s}K_{t,s})s+R_sK_\delta}}$
''',
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );

    await tester.pumpWidget(
      MaterialApp(home: ReaderDetailPage(document: document)),
    );
    await tester.pumpAndSettle();

    expect(errors, isEmpty);
    expect(find.byKey(const ValueKey('markdown-latex-error')), findsNothing);
    expect(
      find.byKey(const ValueKey('markdown-latex-inline')),
      findsAtLeastNWidgets(6),
    );

    // 同步验证 RSS 行内富文本渲染超宽公式和 \lim 也不溢出不报错。
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: EdgeInsets.all(16),
            child: MoyueRichMathText(
              text:
                  r'RSS 行内：$e_{\mathrm{ss}}=\lim_{t\rightarrow\infty}e(t)$ 以及超宽公式 $\boxed{G_\delta(s)=\frac{\Delta(s)}{U_\delta(s)}\frac{K_{t,s}}{L_sJ_\delta s^3+(R_sJ_\delta+L_sB_\delta)s^2+(R_sB_\delta+L_sK_\delta+K_{e,s}K_{t,s})s+R_sK_\delta}}$',
              style: TextStyle(fontSize: 16, color: Colors.black),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(errors, isEmpty);
    expect(find.byKey(const ValueKey('rss-latex-inline')), findsNWidgets(2));
  });
}
