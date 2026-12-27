import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:moyue_application/features/reader/document/native_html_view.dart';
import 'package:moyue_application/features/reader/document/webview_html_view.dart';
import 'package:moyue_application/services/native_html_preprocessor.dart';
import 'package:moyue_application/services/reading_progress_service.dart';
import 'package:moyue_application/services/webview_document_builder.dart';

void main() {
  testWidgets('长正文首屏不构建末块，目录可以直接展开末尾标题', (tester) async {
    final key = GlobalKey<NativeHtmlViewState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NativeHtmlView(
            key: key,
            data: '<h1>开始</h1>${'<p>中文段落</p>' * 360}<h2 id="last">末尾标题</h2>',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // 原 id 的空 span 会在 RichText 中产生一个内嵌占位符。
    final tail = find.textContaining('末尾标题', findRichText: true);
    expect(tail, findsNothing);
    expect(find.byType(HtmlWidget).evaluate().length, lessThan(10));
    final jump = key.currentState!.scrollToHeading(1);
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(await jump, isTrue);
    expect(tail, findsOneWidget);
    expect(tester.getCenter(tail).dy, inInclusiveRange(0, 600));
    expect(find.byType(HtmlWidget).evaluate().length, lessThan(15));
  });

  testWidgets('旧进度或排版改变时按全文比例定位，向前滚动仍可阅读', (tester) async {
    final html = List.generate(
      100,
      (i) =>
          '<section><h2>标题${i.toString().padLeft(2, '0')}</h2><p>内容</p></section>',
    ).join();
    for (final savedIndex in [null, 5]) {
      final key = GlobalKey<NativeHtmlViewState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NativeHtmlView(
              key: key,
              data: html,
              layout: 'new',
              padding: const EdgeInsets.only(top: 60),
              takeProgress: () => ReadingProgress(
                layout: 'old',
                textScale: 1,
                offset: 600,
                extent: 1000,
                sectionIndex: savedIndex,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(key.currentState!.captureAnchor()!.sectionIndex, 60);
      expect(find.text('标题60', findRichText: true), findsOneWidget);
      expect(find.text('标题00', findRichText: true), findsNothing);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 500));
      await tester.pumpAndSettle();
      expect(key.currentState!.captureAnchor()!.sectionIndex, lessThan(60));
    }
  });

  for (final source in [
    'missing.png',
    'file:///missing.png',
    'data:image/png;base64,not-valid-base64!',
    'https://example.invalid/missing.png',
  ]) {
    testWidgets('HTML 图片 $source 失败显示统一占位', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NativeHtmlView(
              data: '<p>保留正文</p><img src="$source">',
              resourceLoader: (_) async => null,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('引用的资源不存在'), findsOneWidget);
    });
  }

  testWidgets('HTML 缺少样式和图片时保留正文并显示缺失占位', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NativeHtmlView(
            data:
                '<link rel="stylesheet" href="gone.css"><p>正文仍可阅读</p>'
                '<img src="gone.png" width="160" height="90">',
            resourceLoader: (_) async => throw StateError('resource missing'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('正文仍可阅读', findRichText: true), findsOneWidget);
    expect(find.text('引用的资源不存在'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('WebView 缺失资源不会中断正文和其他脚本', () async {
    final built = await WebViewDocumentBuilder.build(
      html:
          '<link rel="stylesheet" href="gone.css">'
          '<script src="gone.js"></script><p>正文</p>'
          '<img src="gone.png"><script>window.original = true;</script>'
          '<div style="background-image:url(gone-bg.png)">背景正文</div>'
          '<img src="https://example.invalid/gone.png">',
      resourceLoader: (_) async => throw StateError('missing'),
      topInset: 72,
      bottomInset: 92,
    );
    final document = html_parser.parse(built);
    expect(document.querySelector('p')?.text, '正文');
    expect(document.querySelector('.moyue-missing-resource')?.text, '引用的资源不存在');
    expect(document.querySelector('script[src]'), isNull);
    expect(document.querySelector('link[href]'), isNull);
    expect(
      document.querySelector('script')?.text,
      contains('window.original = true'),
    );
    expect(
      document.querySelector('div')?.attributes['style'],
      contains('data:image/svg+xml;base64,'),
    );
    expect(
      document.querySelector('img')?.attributes['src'],
      'https://example.invalid/gone.png',
    );
    expect(
      document.querySelectorAll('script').last.text,
      contains("addEventListener('error'"),
    );
  });

  test('WebView 顶部背景亮度带迟滞切换，避免标题颜色反复闪动', () {
    expect(webViewSurfaceBrightness(0.9), Brightness.light);
    expect(webViewSurfaceBrightness(0.1), Brightness.dark);
    expect(
      webViewSurfaceBrightness(0.48, previous: Brightness.light),
      Brightness.light,
    );
    expect(
      webViewSurfaceBrightness(0.52, previous: Brightness.dark),
      Brightness.dark,
    );
    expect(
      webViewSurfaceBrightness(0.4, previous: Brightness.light),
      Brightness.dark,
    );
    expect(
      webViewSurfaceBrightness(0.6, previous: Brightness.dark),
      Brightness.light,
    );
  });

  testWidgets('HTML 由 Flutter 文本和区块组件直接渲染', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: NativeHtmlView(
            data: '<h1>原生 HTML</h1><p>支持 <strong>强调</strong> 排版。</p>',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('原生 HTML', findRichText: true), findsOneWidget);
    expect(find.textContaining('支持', findRichText: true), findsOneWidget);
    expect(find.byType(HtmlWidget), findsAtLeastNWidgets(1));
  });

  testWidgets('HTML 会读取包内相对 CSS 并内联到原生渲染树', (tester) async {
    final requested = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NativeHtmlView(
            data: '<link rel="stylesheet" href="styles/site.css"><p>正文</p>',
            resourceLoader: (path) async {
              requested.add(path);
              return Uint8List.fromList('.article { color: red; }'.codeUnits);
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(requested, ['styles/site.css']);
    expect(find.text('正文', findRichText: true), findsOneWidget);
  });

  test('CSS 变量、响应式规则、Grid 和确定性脚本状态会被原生化', () async {
    final prepared = await NativeHtmlPreprocessor.prepareDocument(
      viewportWidth: 390,
      data: '''
        <style>
          :root { --accent: #d1410c; }
          .grid { display:grid; grid-template-columns:repeat(3, 1fr); gap:8px; }
          .grid > div { color:var(--accent); }
          @media (max-width: 820px) {
            .grid { grid-template-columns:1fr; }
          }
        </style>
        <div class="grid"><div>甲</div><div>乙</div></div>
        <script>throw new Error('Flutter 不应执行脚本')</script>
      ''',
    );
    final document = html_parser.parse(prepared.sections.map((s) => s.html).join());
    final grid = document.querySelector('.grid')!;
    expect(grid.attributes['data-moyue-grid-columns'], '1');
    expect(grid.children.first.attributes['style'], contains('color:#d1410c'));
    expect(document.querySelectorAll('script,style'), isEmpty);
  });

  const charts = '''
    <div class="segmented"><button data-period="30">30 天</button>
      <button data-period="365">全年</button></div>
    <div id="replyCount"></div>
    <div class="segmented"><button data-weight-tab="spread">传播</button>
      <button data-weight-tab="negative">负向</button></div>
    <input type="range" id="authorSlider">
    <div id="kLabel"></div><div id="multiplierValue"></div>
    <div id="weightList"></div><div id="sequence"></div><div id="dotGrid"></div>
  ''';
  const report =
      '''
    <style>.banner { background-image: url(header.png); }
      .grid { display:grid; grid-template-columns:1fr 1fr; }</style>
    <h1 class="banner">报告</h1><img src="avatar.png">
    $charts
    <script>const periods = [30, 365];</script>
  ''';

  test('长 HTML 报告映射样式、包内背景和动态图表', () async {
    const grid = '<div class="grid"><div>甲</div><div>乙</div></div>';
    final prepared = await NativeHtmlPreprocessor.prepareDocument(
      data: report + grid * 600,
      viewportWidth: 390,
    );
    final document = html_parser.parse(prepared.sections.map((s) => s.html).join());
    expect(document.querySelectorAll('script,style'), isEmpty);
    expect(
      document.querySelectorAll('[data-moyue-grid-columns]'),
      hasLength(600),
    );
    expect(
      document
          .querySelector('.banner')
          ?.attributes['data-moyue-background-image'],
      'header.png',
    );
    expect(document.querySelectorAll('#weightList .weight-row'), hasLength(7));
    expect(document.querySelectorAll('#sequence .seq-item'), hasLength(5));
    expect(document.querySelectorAll('#dotGrid .dot'), hasLength(100));
    expect(document.querySelectorAll('[id^="moyue-heading-"]'), isNotEmpty);
  });

  testWidgets('手机宽度下可切换报告周期、权重和作者衰减系数', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: NativeHtmlView(data: charts),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('30 天'));
    await tester.pumpAndSettle();
    expect(find.text('476'), findsOneWidget);

    await tester.tap(find.text('负向'));
    await tester.pumpAndSettle();
    expect(find.text('举报'), findsWidgets);
    expect(find.text('-234.0'), findsWidgets);

    tester.widget<Slider>(find.byType(Slider)).onChanged?.call(4);
    await tester.pump();
    expect(find.text('k = 4'), findsWidgets);
    expect(find.text('0.2969'), findsWidgets);
  });

  test('WebView 保留报告脚本并内嵌图片和 CSS 背景', () async {
    final pixel = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
    );
    final built = await WebViewDocumentBuilder.build(
      html: report,
      resourceLoader: (path) async =>
          const {'header.png', 'avatar.png'}.contains(path) ? pixel : null,
      topInset: 96,
      bottomInset: 92,
    );
    final document = html_parser.parse(built);

    expect(document.querySelector('script')?.text, contains('const periods'));
    expect(
      document.querySelector('img')?.attributes['src'],
      startsWith('data:image/png;base64,'),
    );
    expect(
      document.querySelectorAll('style').map((style) => style.text).join(),
      allOf(
        contains('data:image/png;base64,'),
        contains('padding-top: 96.0px'),
        contains('padding-bottom: 92.0px'),
        contains('scrollbar-width: none'),
        contains('::-webkit-scrollbar'),
      ),
    );
  });
}
