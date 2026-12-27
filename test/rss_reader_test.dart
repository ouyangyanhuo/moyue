import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_markdown_style.dart';
import 'package:moyue_application/core/display/moyue_markdown_theme_registry.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/features/editor/document_editor_page.dart';
import 'package:moyue_application/features/reader/document/document_reader_page.dart';
import 'package:moyue_application/features/rss/rss_article_reader_page.dart';
import 'package:moyue_application/features/rss/rss_page.dart';
import 'package:moyue_application/features/rss/rss_webview_extractor.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/models/rss_reader_models.dart';
import 'package:moyue_application/services/document_package_service.dart';
import 'package:moyue_application/services/feed_icon_service.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/services/rss_article_cache_service.dart';
import 'package:moyue_application/services/rss_article_extractor.dart';
import 'package:moyue_application/services/rss_service.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:moyue_application/widgets/missing_resource_placeholder.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:moyue_application/widgets/moyue_backdrop.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';
import 'package:moyue_application/widgets/play_download_progress_icon.dart';
import 'package:moyue_application/widgets/stable_reader_image.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

// Valid 1x1 transparent PNG bytes for testing inline image rendering without network.
final Uint8List _samplePng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aK1cAAAAASUVORK5CYII=',
);

class _FakeStorage implements MoyueStorageService {
  final List<FeedSource> sources;
  final Map<String, String> feedXmlById;
  final List<
    ({
      String title,
      String content,
      DocumentKind kind,
      Map<String, Uint8List> attachedImages,
      bool cleanupUnusedImages,
    })
  >
  savedDocs = [];
  final List<ReadingDocument> storedDocs = [];

  _FakeStorage({this.sources = const [], this.feedXmlById = const {}});

  @override
  Future<List<FeedSource>> loadFeedSources() async => sources;

  @override
  Future<String?> readFeedXml(FeedSource source) async =>
      feedXmlById[source.id];

  @override
  Future<List<ReadingDocument>> loadDocuments() async =>
      List<ReadingDocument>.of(storedDocs);

  @override
  Future<List<LibraryFolder>> loadFolders() async => const [];

  @override
  Future<ReadingDocument> saveDocument({
    required String title,
    required String content,
    required DocumentKind kind,
    String? encoding,
    ReadingDocument? existingDocument,
    Map<String, Uint8List> attachedImages = const {},
    bool cleanupUnusedImages = false,
    bool compressAttachedImages = true,
    Map<String, int?> attachedImageCompressionQualities = const {},
  }) async {
    savedDocs.add((
      title: title,
      content: content,
      kind: kind,
      attachedImages: Map<String, Uint8List>.of(attachedImages),
      cleanupUnusedImages: cleanupUnusedImages,
    ));
    if (existingDocument != null) {
      final updated = ReadingDocument(
        id: existingDocument.id,
        title: title,
        content: content,
        kind: kind,
        updatedAt: DateTime(2026, 12, 2),
      );
      storedDocs.removeWhere((doc) => doc.id == existingDocument.id);
      storedDocs.add(updated);
      return updated;
    }
    final created = ReadingDocument(
      id: 'saved-${storedDocs.length + 1}',
      title: title,
      content: content,
      kind: kind,
      updatedAt: DateTime(2026, 12, 1),
    );
    storedDocs.add(created);
    return created;
  }

  @override
  Future<FeedSource> saveFeedXml(FeedSource source, String xml) async => source;

  @override
  Future<FeedSource> addFeed(FeedSource source) async => source;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StreamingRssService extends RssService {
  void Function(FeedRefreshProgress progress)? _onProgress;
  final Completer<FeedLoadResult> completer = Completer<FeedLoadResult>();

  void emit(FeedRefreshProgress progress) => _onProgress?.call(progress);

  @override
  Future<FeedLoadResult> load(
    FeedSource source, {
    void Function(FeedRefreshProgress progress)? onProgress,
  }) {
    _onProgress = onProgress;
    onProgress?.call(
      const FeedRefreshProgress(phase: FeedRefreshPhase.connecting),
    );
    return completer.future;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    RssArticleCacheService.instance.clearMemoryCache();
  });

  test('长 RSS 内嵌稿在后台提取并保留相对图片地址', () async {
    final extractor = RssArticleExtractor();
    addTearDown(extractor.dispose);
    final paragraphs = List.generate(
      600,
      (index) => '<p>第 $index 段 ${'一段完整的订阅正文。' * 14}</p>',
    ).join();
    final article = FeedArticle(
      id: 'long-embedded-article',
      sourceId: 'feed',
      sourceTitle: '订阅',
      title: '长篇正文',
      summary: '摘要',
      contentHtml: '$paragraphs<img src="/photo.png" alt="插图">',
      link: Uri.parse('https://example.com/article'),
      publishedAt: DateTime(2026),
    );
    final prepared = await extractor.prepareEmbedded(article);
    expect(prepared.substantial, isTrue);
    final blocks = prepared.article!.blocks;
    expect(blocks.first.text, startsWith('第 0 段'));
    expect(blocks.last.imageUrl.toString(), 'https://example.com/photo.png');
  });

  group('RssService full content & metadata parsing', () {
    test('preserves RSS content:encoded HTML, author, and RFC-822 pubDate', () {
      const xml = '''
      <rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:dc="http://purl.org/dc/elements/1.1/">
        <channel>
          <title>深潜周刊</title>
          <item>
            <guid>post-1</guid>
            <title>纸上阅读的回归</title>
            <dc:creator>林青</dc:creator>
            <pubDate>Mon, 17 Aug 2026 09:41:00 +0800</pubDate>
            <link>https://example.com/posts/paper-reading</link>
            <description>这是一段简短摘要。</description>
            <content:encoded><![CDATA[
              <p>第一段完整正文，讲述电子墨水与纸张排版的关系。</p>
              <img data-src="/assets/ink.png" alt="墨水屏纹理" />
              <p>第二段完整正文，展开讨论对比度与行距对专注力的影响。</p>
            ]]></content:encoded>
          </item>
        </channel>
      </rss>
      ''';
      final service = RssService();
      addTearDown(service.dispose);
      final parsed = service.parse(
        FeedSource(
          id: 's1',
          title: '占位',
          url: Uri.parse('https://example.com/feed.xml'),
        ),
        xml,
      );

      expect(parsed.articles, hasLength(1));
      final article = parsed.articles.single;
      expect(article.author, '林青');
      expect(article.publishedAt, isNotNull);
      expect(article.publishedAt!.toUtc(), DateTime.utc(2026, 8, 17, 1, 41));
      expect(article.summary, '这是一段简短摘要。');
      expect(article.contentHtml, contains('第一段完整正文'));
      expect(article.contentHtml, contains('/assets/ink.png'));
    });
  });

  group('RssArticleExtractor (Stage 1 + Stage 2)', () {
    test('strips nav/sidebar/ads and keeps clean sentences, code, quotes, and lazy images', () {
      const html = '''
      <!doctype html>
      <html>
        <head>
          <title>站点标题 - 纸质阅读器原理</title>
          <meta property="og:title" content="纸质阅读器原理" />
          <meta name="author" content="沈默" />
        </head>
        <body>
          <header><nav><a href="/">首页</a><a href="/about">关于</a></nav></header>
          <div class="sidebar">相关推荐：广告一、广告二、热门排行</div>
          <main>
            <article class="article-content">
              <h1>纸质阅读器原理</h1>
              <p>电子墨水屏依靠微胶囊里的黑白带电粒子在电场中上下移动，呈现出接近纸张印刷的反射式显示效果。</p>
              <figure>
                <img data-src="/images/carta.jpg" width="800" height="450" alt="Carta 微胶囊示意" />
                <figcaption>Carta 微胶囊结构示意</figcaption>
              </figure>
              <img src="https://tracker.example.com/pixel.gif" width="1" height="1" />
              <h2>为什么阅读模式更专注</h2>
              <p>剥离导航栏、侧边推荐和弹窗之后，读者只需要把视线留给连续的句子和有意义的正文插图。</p>
              <blockquote>好的排版应该像清澈的玻璃杯，让人忘记容器本身。</blockquote>
              <ul>
                <li>保留标题层次与引用</li>
                <li>支持一键切到纯文字</li>
              </ul>
              <pre><code>final mode = ReadingDisplayMode.ink;</code></pre>
            </article>
          </main>
          <section class="comments">用户评论区：沙发！</section>
          <footer>Copyright 2026</footer>
        </body>
      </html>
      ''';

      final extractor = RssArticleExtractor();
      addTearDown(extractor.dispose);
      final article = FeedArticle(
        id: 'art-1',
        sourceId: 'src-1',
        sourceTitle: '排版志',
        title: '纸质阅读器原理',
        summary: '简短摘要',
        link: Uri.parse('https://example.com/post/1'),
        publishedAt: DateTime(2026, 8, 17),
      );

      final result = extractor.extractFromDocumentHtml(
        html: html,
        baseUrl: article.link,
        fallbackArticle: article,
        origin: RssContentOrigin.httpReadability,
      );

      expect(result.title, '纸质阅读器原理');
      expect(result.author, '沈默');
      expect(result.origin, RssContentOrigin.httpReadability);
      expect(result.isSubstantial, isTrue);

      final allText = result.blocks.map((b) => b.text).join('\n');
      expect(allText, contains('电子墨水屏依靠微胶囊'));
      expect(allText, contains('为什么阅读模式更专注'));
      expect(allText, contains('清澈的玻璃杯'));
      expect(allText, contains('final mode = ReadingDisplayMode.ink;'));
      // Noise must be gone.
      expect(allText, isNot(contains('相关推荐')));
      expect(allText, isNot(contains('用户评论区')));
      expect(allText, isNot(contains('Copyright 2026')));
      // Duplicate initial H1 matching title is skipped.
      expect(
        result.blocks.where(
          (b) => b.type == RssBlockType.heading && b.text == '纸质阅读器原理',
        ),
        isEmpty,
      );

      // Lazy image resolved to absolute URL; 1x1 tracking pixel filtered out.
      final images = result.blocks.where((b) => b.isImage).toList();
      expect(images, hasLength(1));
      expect(images.single.imageUrl, 'https://example.com/images/carta.jpg');
      expect(images.single.text, 'Carta 微胶囊结构示意');

      // Markdown export respects includeImages switch.
      final mdWithImg = result.toMarkdown(includeImages: true);
      final mdTextOnly = result.toMarkdown(includeImages: false);
      expect(mdWithImg, contains('![Carta 微胶囊结构示意](https://example.com/images/carta.jpg)'));
      expect(mdTextOnly, isNot(contains('carta.jpg')));
      expect(mdTextOnly, contains('电子墨水屏依靠微胶囊'));
    });

    test('rejects short truncated RSS feed content so HTTP extraction takes over', () async {
      final extractor = RssArticleExtractor();
      addTearDown(extractor.dispose);
      final teaserArticle = FeedArticle(
        id: 'teaser-1',
        sourceId: 's1',
        sourceTitle: '快讯',
        title: '短摘要文章',
        summary: '这是一篇只有两句话的摘要，点击阅读全文',
        contentHtml: '<p>这是一篇只有两句话的摘要，点击阅读全文</p>',
        link: Uri.parse('https://example.com/teaser'),
        publishedAt: null,
      );

      final prepared = await extractor.prepareEmbedded(teaserArticle);
      expect(prepared.substantial, isFalse);
    });
  });

  group('RssArticleReaderPage widget integration', () {
    testWidgets('tapping an RSS article opens built-in reader, toggles text-only mode, and saves to library', (tester) async {
      final longBodyHtml = '''
        <p>第一段：墨阅内置阅读模式会剥离网页里的侧边栏、导航和推荐卡片，让 RSS 文章直接以纸面排版呈现，每一句话都清晰易读。</p>
        <p>第二段：默认保留文章中的关键插图，方便理解图表与摄影内容；如果只想安静地读纯文字，点击顶部的图文/纯文字开关就能立刻隐藏全部配图。</p>
        <img src="https://example.com/photo.png" alt="配图说明文字" />
        <p>第三段：同时支持把喜欢的订阅文章一键转存为本地 Markdown 文档，放进你的私人书库离线保存与继续批注，不再担心原网页失效或链接丢失。</p>
        <p>第四段：在墨水屏模式下，阅读页会自动切换为暖灰石白底色、关闭玻璃动效，并提供点按翻页与页脚阅读进度。</p>
      ''';

      final source = FeedSource(
        id: 'feed-1',
        title: '墨阅通讯',
        url: Uri.parse('https://example.com/rss.xml'),
      );
      final feedXml = '''
        <rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/">
          <channel>
            <title>墨阅通讯</title>
            <item>
              <guid>full-1</guid>
              <title>在阅读模式里安静读完一篇文章</title>
              <link>https://example.com/article/full-1</link>
              <description>这是一篇自带全文的 RSS 示例文章。</description>
              <content:encoded><![CDATA[$longBodyHtml]]></content:encoded>
            </item>
          </channel>
        </rss>
      ''';

      final storage = _FakeStorage(
        sources: [source],
        feedXmlById: {source.id: feedXml},
      );
      final imageClient = MockClient((_) async => http.Response.bytes(_samplePng, 200));
      addTearDown(imageClient.close);

      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);

      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            home: Scaffold(
              body: RssPage(initialSources: [source], storage: storage),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap the recent article directly from RssPage -> enters built-in reader.
      await tester.tap(find.text('在阅读模式里安静读完一篇文章'));
      await tester.pumpAndSettle();

      expect(find.byType(RssArticleReaderPage), findsOneWidget);
      expect(find.textContaining('第一段：墨阅内置阅读模式'), findsOneWidget);
      expect(find.text('配图说明文字'), findsOneWidget);
      expect(find.byType(StableReaderImage), findsOneWidget);

      // Toggle pure-text mode: image block disappears immediately while sentences remain.
      await tester.tap(find.byKey(const ValueKey('rss-text-only-toggle')));
      await tester.pumpAndSettle();

      expect(find.byType(StableReaderImage), findsNothing);
      expect(find.text('配图说明文字'), findsNothing);
      expect(find.textContaining('第一段：墨阅内置阅读模式'), findsOneWidget);
      expect(await RssArticleCacheService.instance.readTextOnlyMode(), isTrue);

      // Save to library via the reader action menu.
      await tester.tap(find.byIcon(Icons.more_horiz_rounded));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('rss-more-menu')),
          matching: find.text('存入书库'),
        ),
      );
      await tester.pumpAndSettle();

      expect(storage.savedDocs, hasLength(1));
      expect(storage.savedDocs.single.kind, DocumentKind.markdown);
      expect(storage.savedDocs.single.title, '在阅读模式里安静读完一篇文章');
      expect(storage.savedDocs.single.content, contains('第一段：墨阅内置阅读模式'));
      // Saved in text-only mode -> omits image links.
      expect(storage.savedDocs.single.content, isNot(contains('photo.png')));
    });

    testWidgets('falls back to WebView Readability extractor when HTTP returns a JS-only SPA shell', (tester) async {
      final httpClient = MockClient((_) async {
        return http.Response(
          '<html><body><div id="app"></div><script src="/bundle.js"></script></body></html>',
          200,
          headers: {'content-type': 'text/html; charset=utf-8'},
        );
      });
      final extractor = RssArticleExtractor(client: httpClient);
      addTearDown(extractor.dispose);
      addTearDown(httpClient.close);

      var webViewCalls = 0;
      final article = FeedArticle(
        id: 'spa-1',
        sourceId: 's1',
        sourceTitle: '前沿周报',
        title: '动态渲染文章',
        summary: '简短摘要',
        link: Uri.parse('https://spa.example.com/post/1'),
        publishedAt: DateTime(2026, 11, 20),
      );

      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);

      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            home: RssArticleReaderPage(
              article: article,
              extractor: extractor,
              webViewExtractorOverride: (url) async {
                webViewCalls++;
                return RssWebViewExtractResult(
                  title: '动态渲染文章',
                  byline: '周刊作者',
                  contentHtml: '''
                    <p>这段正文是通过离屏 WebView 执行 Readability.js 后提取出来的完整内容，专门用于处理纯 HTTP 抓取不到的单页应用网站。</p>
                    <p>提取完成后 WebView 会立刻销毁释放内存，正文仍然交由墨阅原生 Flutter 排版引擎进行渲染，保证流畅滚动与墨水屏兼容。</p>
                    <p>同时结果会自动写入本地缓存，下一次点开这篇文章时无需等待即可秒开阅读。</p>
                  ''',
                  textLength: 210,
                  finalUrl: url,
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(webViewCalls, 1);
      expect(find.textContaining('离屏 WebView 执行 Readability.js'), findsOneWidget);
      expect(find.text('深度提取'), findsOneWidget);

      // Verify article was persisted in the local cache.
      final cached = await RssArticleCacheService.instance.readArticle('spa-1');
      expect(cached, isNotNull);
      expect(cached!.origin, RssContentOrigin.cache);
      expect(cached.textLength, greaterThan(100));
    });

    testWidgets('renders Ink Mode book footer and flat layout in ink mode', (tester) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await display.setMode(ReadingDisplayMode.ink);

      final article = FeedArticle(
        id: 'ink-rss-1',
        sourceId: 's1',
        sourceTitle: '纸上杂志',
        title: '墨水屏下的 RSS 阅读',
        summary: '简短摘要',
        contentHtml: '''
          <p>第一段：在墨水屏模式下，RSS 内置阅读器会使用哑光石白底色与高对比碳墨正文，彻底去除玻璃模糊与阴影。</p>
          <p>第二段：页面底部会展示静默的书页页脚进度，轻触屏幕左右区域即可直接翻页，阅读长文时就像翻阅纸书一样从容。</p>
          <p>第三段：如果只想专注阅读文字句子，也可以随时切到纯文字模式，只保留文字段落并记住偏好设置。</p>
        ''',
        link: Uri.parse('https://example.com/ink-post'),
        publishedAt: DateTime(2026, 11, 28),
      );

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
            home: RssArticleReaderPage(article: article),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('在墨水屏模式下'), findsOneWidget);
      expect(find.text('已读 0%'), findsOneWidget);
      // Ink Mode starts immersive without floating pill chrome overlapping the status bar.
      expect(find.byType(FloatingDocumentHeader), findsNothing);
      expect(find.byKey(const ValueKey('rss-ink-reader-header')), findsNothing);

      // Tapping the middle zone toggles the flat full-width ink header matching Markdown reader.
      final size = tester.getSize(find.byType(RssArticleReaderPage));
      await tester.tapAt(Offset(size.width / 2, size.height / 2));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rss-ink-reader-header')), findsOneWidget);
      expect(find.byType(FloatingDocumentHeader), findsNothing);

      // Tapping again hides it cleanly.
      await tester.tapAt(Offset(size.width / 2, size.height / 2));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rss-ink-reader-header')), findsNothing);
    });

    testWidgets('Ink Mode switching from text-only to illustrated renders images without stalling', (
      tester,
    ) async {
      await RssArticleCacheService.instance.writeTextOnlyMode(true);
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await display.setMode(ReadingDisplayMode.ink);

      final imageClient = MockClient(
        (_) async => http.Response.bytes(_samplePng, 200),
      );
      addTearDown(imageClient.close);

      final article = FeedArticle(
        id: 'ink-rss-toggle-1',
        sourceId: 's1',
        sourceTitle: '纸上杂志',
        title: '纯文字切图文测试',
        summary: '摘要',
        contentHtml: '''
          <p>第一段正文。</p>
          <img src="https://example.com/a.png" alt="图一" />
          <p>第二段正文。</p>
          <img src="https://example.com/b.png" alt="图二" />
          <p>第三段正文。</p>
          <img src="https://example.com/c.png" alt="图三" />
        ''',
        link: null,
        publishedAt: DateTime(2026, 12, 5),
      );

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
            home: RssArticleReaderPage(
              article: article,
              imageClient: imageClient,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Starts in text-only mode: no images mounted.
      expect(find.byType(StableReaderImage), findsNothing);
      expect(find.text('纯文字'), findsWidgets);

      // Toggle from text-only -> illustrated mode in Ink Mode.
      await tester.tap(find.text('纯文字').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(StableReaderImage), findsWidgets);
      expect(await RssArticleCacheService.instance.readTextOnlyMode(), isFalse);
      expect(tester.takeException(), isNull);
    });

    test('extracts KaTeX, MathJax script, Zhihu data-tex, MathML alttext, and raw TeX delimiters', () {
      const html = r'''
      <html><body><article>
        <p>行内 KaTeX：<span class="katex"><span class="katex-mathml"><math><semantics><annotation encoding="application/x-tex">E = mc^2</annotation></semantics></math></span><span class="katex-html">E=mc2GARBAGE</span></span> 结束。</p>
        <div class="katex-display"><span class="katex"><span class="katex-mathml"><math><semantics><annotation encoding="application/x-tex">\int_0^\infty e^{-x^2}\,dx = \frac{\sqrt{\pi}}{2}</annotation></semantics></math></span><span class="katex-html">GARBAGE</span></span></div>
        <p>MathJax 行内：<span class="MathJax">OLD</span><script type="math/tex">\alpha + \beta</script>，知乎公式：<span class="ztext-math" data-tex="\sum_{i=1}^n i">fallback</span>。</p>
        <span class="MathJax_Display">OLD_DISPLAY</span><script type="math/tex; mode=display">a^2 + b^2 = c^2</script>
        <p>维基公式：<span class="mwe-math-element"><math alttext="{\displaystyle \nabla \cdot \mathbf{E} = \frac{\rho}{\varepsilon_0}}"><mi>E</mi></math><img class="mwe-math-fallback-image-inline" src="/math.svg" alt="{\displaystyle \nabla \cdot \mathbf{E}}" /></span>。</p>
        <p>原始公式前文 $$\lim_{n\to\infty}\left(1+\frac{1}{n}\right)^n = e$$ 原始公式后文。</p>
      </article></body></html>
      ''';

      final extractor = RssArticleExtractor();
      addTearDown(extractor.dispose);
      final article = FeedArticle(
        id: 'math-extract-1',
        sourceId: 's1',
        sourceTitle: '数学札记',
        title: '公式测试',
        summary: '',
        link: Uri.parse('https://example.com/math'),
        publishedAt: null,
      );

      final result = extractor.extractFromDocumentHtml(
        html: html,
        baseUrl: article.link,
        fallbackArticle: article,
        origin: RssContentOrigin.httpReadability,
      );

      final allText = result.blocks.map((b) => b.text).join('\n');
      expect(allText, isNot(contains('GARBAGE')));
      expect(allText, isNot(contains('OLD_DISPLAY')));
      expect(allText, contains(r'$E = mc^2$'));
      expect(allText, contains(r'$\alpha + \beta$'));
      expect(allText, contains(r'$\sum_{i=1}^n i$'));
      expect(allText, contains(r'$\nabla \cdot \mathbf{E} = \frac{\rho}{\varepsilon_0}$'));

      final mathBlocks = result.blocks
          .where((b) => b.type == RssBlockType.mathBlock)
          .map((b) => b.text)
          .toList();
      expect(mathBlocks, hasLength(3));
      expect(mathBlocks[0], r'\int_0^\infty e^{-x^2}\,dx = \frac{\sqrt{\pi}}{2}');
      expect(mathBlocks[1], r'a^2 + b^2 = c^2');
      expect(mathBlocks[2], r'\lim_{n\to\infty}\left(1+\frac{1}{n}\right)^n = e');

      final markdown = result.toMarkdown();
      expect(markdown, contains('\$\$\na^2 + b^2 = c^2\n\$\$'));
      expect(markdown, contains(r'$E = mc^2$'));
    });

    testWidgets('renders inline and display LaTeX natively via flutter_math_fork and preserves math in text-only mode', (tester) async {
      final article = FeedArticle(
        id: 'math-widget-1',
        sourceId: 's1',
        sourceTitle: '物理评论',
        title: r'欧拉公式 $e^{i\pi} + 1 = 0$',
        summary: '包含行内与块级公式的文章。',
        contentHtml: r'''
          <p>第一段：最优雅的恒等式之一是行内公式 $e^{i\pi} + 1 = 0$，它把五个最重要的数学常数连接在了一起，在分析学和物理学中都极为常见。</p>
          <p>$$ \int_{-\infty}^{\infty} e^{-x^2}\,dx = \sqrt{\pi} $$</p>
          <img src="https://example.com/diagram.png" alt="配图" />
          <p>第二段：此外也可以用括号分隔符 \(\sum_{k=1}^{n} k = \frac{n(n+1)}{2}\) 书写行内公式，即使切到纯文字模式也会继续作为矢量公式完整渲染。</p>
        ''',
        link: Uri.parse('https://example.com/euler'),
        publishedAt: DateTime(2026, 12, 1),
      );

      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);

      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(home: RssArticleReaderPage(article: article)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('rss-latex-inline')), findsNWidgets(3));
      expect(find.byKey(const ValueKey('rss-latex-block')), findsOneWidget);
      // Viewport-visible formulas activate lazily via Moyue's shared TeX cache.
      expect(find.byType(Math), findsAtLeastNWidgets(3));
      expect(find.byType(StableReaderImage), findsOneWidget);

      // Switching to text-only hides images, bringing all 4 formulas into view.
      await tester.tap(find.byKey(const ValueKey('rss-text-only-toggle')));
      await tester.pumpAndSettle();

      expect(find.byType(StableReaderImage), findsNothing);
      expect(find.byType(Math), findsNWidgets(4));
    });

    test('RssService.load reports streaming connecting -> downloading -> parsing progress', () async {
      final xmlBytes = utf8.encode('''
        <rss version="2.0"><channel>
          <title>流式订阅</title>
          <item><guid>1</guid><title>文章一</title><description>正文</description></item>
        </channel></rss>
      ''');
      final client = MockClient.streaming((request, bodyStream) async {
        final half = xmlBytes.length ~/ 2;
        final stream = Stream<List<int>>.fromIterable([
          xmlBytes.sublist(0, half),
          xmlBytes.sublist(half),
        ]);
        return http.StreamedResponse(
          stream,
          200,
          contentLength: xmlBytes.length,
        );
      });
      final service = RssService(client: client);
      addTearDown(service.dispose);

      final phases = <FeedRefreshPhase>[];
      final fractions = <double>[];
      final result = await service.load(
        FeedSource(
          id: 'stream-1',
          title: '占位',
          url: Uri.parse('https://example.com/stream.xml'),
        ),
        onProgress: (p) {
          phases.add(p.phase);
          if (p.fraction != null) fractions.add(p.fraction!);
        },
      );

      expect(result.failure, isNull);
      expect(result.title, '流式订阅');
      expect(phases.first, FeedRefreshPhase.connecting);
      expect(phases, contains(FeedRefreshPhase.downloading));
      expect(phases.last, FeedRefreshPhase.parsing);
      expect(fractions.length, greaterThanOrEqualTo(3));
      expect(fractions.last, greaterThan(fractions.first));
    });

    testWidgets('RSS 刷新使用类谷歌商店内缩图标与外圈环形进度条，完成后回弹恢复', (tester) async {
      final source = FeedSource(
        id: 'play-1',
        title: '墨阅周刊',
        url: Uri.parse('https://weekly.example.com/rss.xml'),
      );
      final rss = _StreamingRssService();
      addTearDown(rss.dispose);
      final storage = _FakeStorage(sources: [source]);
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);

      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            home: Scaffold(
              body: RssPage(
                initialSources: [source],
                rssService: rss,
                storage: storage,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      AnimatedScale innerScale() => tester.widget<AnimatedScale>(
        find.byKey(const ValueKey('play-progress-inner-scale')),
      );
      final initialProgressState = tester.state(
        find.byType(PlayDownloadProgressIcon),
      );
      expect(
        find.descendant(
          of: find.byType(PlayDownloadProgressIcon),
          matching: find.byType(RepaintBoundary),
        ),
        findsAtLeastNWidgets(1),
      );
      expect(innerScale().scale, 1.0);
      expect(find.text('墨'), findsOneWidget);
      expect(find.text('weekly.example.com'), findsOneWidget);

      // Trigger refresh -> icon shrinks to center while monogram stays visible.
      unawaited(
        tester.state<RssPageState>(find.byType(RssPage)).refreshSource(source),
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        identical(
          tester.state(find.byType(PlayDownloadProgressIcon)),
          initialProgressState,
        ),
        isTrue,
      );
      expect(innerScale().scale, closeTo(0.62, 0.01));
      expect(find.text('墨'), findsOneWidget);
      expect(find.text('正在连接…'), findsOneWidget);
      expect(find.byKey(const ValueKey('rss-refresh-status')), findsOneWidget);
      expect(find.byKey(const ValueKey('play-progress-ring')), findsOneWidget);

      // Determinate download progress updates wavy ring & plain-text status subtitle.
      rss.emit(
        const FeedRefreshProgress(
          phase: FeedRefreshPhase.downloading,
          fraction: 0.91,
          receivedBytes: 116 * 1024,
          totalBytes: 128 * 1024,
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('91%（共 128.0 KB）'), findsOneWidget);
      expect(
        tester
            .widget<PlayDownloadProgressIcon>(
              find.byType(PlayDownloadProgressIcon),
            )
            .progress,
        closeTo(0.91, 0.001),
      );

      // Finish refresh -> flattens ring at 100%, then springs back to full icon size.
      rss.completer.complete(
        const FeedLoadResult(
          title: '墨阅周刊',
          rawBody: '<rss/>',
          articles: [],
        ),
      );
      await tester.pumpAndSettle();

      expect(innerScale().scale, 1.0);
      expect(find.byKey(const ValueKey('rss-refresh-status')), findsNothing);
      expect(find.text('weekly.example.com'), findsOneWidget);
      expect(
        identical(
          tester.state(find.byType(PlayDownloadProgressIcon)),
          initialProgressState,
        ),
        isTrue,
      );
    });

    test('RssService.parseAsync 在后台 Isolate 正常解析超过 32KB 的大订阅源', () async {
      final service = RssService();
      addTearDown(service.dispose);
      final source = FeedSource(
        id: 'large-feed',
        title: '大型订阅源',
        url: Uri.parse('https://large.example.com/rss.xml'),
      );
      final paragraph = '<p>${'长正文测试段落内容用于触发后台 Isolate 解析。' * 60}</p>';
      final items = List.generate(
        25,
        (i) =>
            '<item><title>文章 $i</title>'
            '<link>https://large.example.com/$i</link>'
            '<description><![CDATA[$paragraph]]></description></item>',
      ).join();
      final xml =
          '<?xml version="1.0" encoding="UTF-8"?>'
          '<rss version="2.0"><channel><title>大型周刊</title>$items</channel></rss>';
      expect(xml.length, greaterThan(32 * 1024));

      final parsed = await service.parseAsync(source, xml);
      expect(parsed.failure, isNull);
      expect(parsed.title, '大型周刊');
      expect(parsed.articles, hasLength(25));
      expect(parsed.articles.first.title, '文章 0');
    });

    testWidgets('没有 Material Scaffold 时 RSS 刷新报错不会抛异常也不会卡死', (tester) async {
      final source = FeedSource(
        id: 'err-source',
        title: '故障源',
        url: Uri.parse('https://broken.example.com/rss.xml'),
      );
      final rss = _StreamingRssService();
      addTearDown(rss.dispose);
      final storage = _FakeStorage(sources: [source]);
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);

      // 与 MoyueShell 使用 GlassScaffold 一致：不包裹 Material Scaffold。
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            home: Material(
              child: RssPage(
                initialSources: [source],
                rssService: rss,
                storage: storage,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      unawaited(
        tester.state<RssPageState>(find.byType(RssPage)).refreshSource(source),
      );
      await tester.pump(const Duration(milliseconds: 50));

      rss.completer.complete(
        const FeedLoadResult(
          title: '故障源',
          rawBody: '',
          articles: [],
          failure: FeedLoadFailure.accessDenied,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('moyue-floating-toast')), findsOneWidget);
      expect(find.text('刷新 故障源 失败：网站拒绝访问此订阅源。'), findsOneWidget);
      expect(find.text('更新失败'), findsOneWidget);
      expect(find.byKey(const ValueKey('rss-refresh-status')), findsNothing);

      // 浮层提示自动消失，不残留定时器和加载锁。
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('moyue-floating-toast')), findsNothing);
    });

    test('RssService.parse 提取 RSS 与 Atom 的站点地址与图标地址', () {
      final service = RssService();
      addTearDown(service.dispose);

      final rssSource = FeedSource(
        id: 'rss-1',
        title: '周刊',
        url: Uri.parse('https://feeds.example.com/rss.xml'),
      );
      final rssParsed = service.parse(
        rssSource,
        '''
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0">
  <channel>
    <title>示例周刊</title>
    <link>https://blog.example.com/</link>
    <image>
      <url>/assets/logo.png</url>
      <title>示例周刊</title>
      <link>https://blog.example.com/</link>
    </image>
  </channel>
</rss>''',
      );
      expect(rssParsed.siteUrl, Uri.parse('https://blog.example.com/'));
      expect(
        rssParsed.iconUrl,
        Uri.parse('https://blog.example.com/assets/logo.png'),
      );

      final atomSource = FeedSource(
        id: 'atom-1',
        title: 'Atom',
        url: Uri.parse('https://news.example.org/atom.xml'),
      );
      final atomParsed = service.parse(
        atomSource,
        '''
<?xml version="1.0" encoding="utf-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <title>新闻源</title>
  <link rel="alternate" href="https://news.example.org/" />
  <icon>/favicon.png</icon>
</feed>''',
      );
      expect(atomParsed.siteUrl, Uri.parse('https://news.example.org/'));
      expect(
        atomParsed.iconUrl,
        Uri.parse('https://news.example.org/favicon.png'),
      );
    });

    test('FeedIconService 支持直链、ICO 内嵌 PNG 与首页 HTML link 发现，失败返回 null', () async {
      // Build a minimal valid ICO wrapper containing _samplePng.
      final icoBytes = BytesBuilder()
        ..add([0x00, 0x00, 0x01, 0x00, 0x01, 0x00]) // header: 1 image
        ..add([
          0x20, 0x20, 0x00, 0x00, 0x01, 0x00, 0x20, 0x00, // 32x32 32bpp
          _samplePng.length & 0xFF,
          (_samplePng.length >> 8) & 0xFF,
          (_samplePng.length >> 16) & 0xFF,
          (_samplePng.length >> 24) & 0xFF,
          22, 0, 0, 0, // data offset = 6 + 16
        ])
        ..add(_samplePng);

      final client = MockClient((request) async {
        final url = request.url.toString();
        if (url == 'https://ico.example.com/favicon.ico') {
          return http.Response.bytes(
            icoBytes.takeBytes(),
            200,
            headers: {'content-type': 'image/x-icon'},
          );
        }
        if (url == 'https://html.example.com') {
          return http.Response(
            '<html><head>'
            '<link rel="icon" type="image/svg+xml" href="/logo.svg">'
            '<link rel="apple-touch-icon" sizes="180x180" href="/icons/touch.png">'
            '</head></html>',
            200,
            headers: {'content-type': 'text/html'},
          );
        }
        if (url == 'https://html.example.com/icons/touch.png') {
          return http.Response.bytes(
            _samplePng,
            200,
            headers: {'content-type': 'image/png'},
          );
        }
        return http.Response('not found', 404);
      });
      final iconService = FeedIconService(client: client);
      addTearDown(iconService.dispose);

      // 1. ICO with embedded PNG -> extracts valid PNG bytes cleanly.
      final icoResolved = await iconService.resolveIcon(
        FeedSource(
          id: 'ico-src',
          title: 'ICO 站',
          url: Uri.parse('https://ico.example.com/feed.xml'),
        ),
      );
      expect(icoResolved, equals(_samplePng));

      // 2. HTML <link rel="apple-touch-icon"> discovery (skipping SVG).
      final htmlResolved = await iconService.resolveIcon(
        FeedSource(
          id: 'html-src',
          title: 'HTML 站',
          url: Uri.parse('https://html.example.com/feed.xml'),
        ),
      );
      expect(htmlResolved, equals(_samplePng));

      // 3. Unreachable / 404 -> returns null for text monogram fallback.
      final missing = await iconService.resolveIcon(
        FeedSource(
          id: 'missing-src',
          title: '缺图站',
          url: Uri.parse('https://missing.example.com/feed.xml'),
        ),
      );
      expect(missing, isNull);
    });

    testWidgets('RssPage 获取到站点图标时展示图标，获取失败时回退为文字头像', (tester) async {
      final hasIcon = FeedSource(
        id: 'with-icon',
        title: '有图标周刊',
        url: Uri.parse('https://good.example.com/rss.xml'),
        iconUrl: Uri.parse('https://good.example.com/logo.png'),
      );
      final noIcon = FeedSource(
        id: 'without-icon',
        title: '纯文字周刊',
        url: Uri.parse('https://none.example.com/rss.xml'),
      );

      final iconClient = MockClient((request) async {
        if (request.url.toString() == 'https://good.example.com/logo.png') {
          return http.Response.bytes(
            _samplePng,
            200,
            headers: {'content-type': 'image/png'},
          );
        }
        return http.Response('not found', 404);
      });
      final iconService = FeedIconService(client: iconClient);
      addTearDown(iconService.dispose);

      final storage = _FakeStorage(sources: [hasIcon, noIcon]);
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);

      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            home: Material(
              child: RssPage(
                initialSources: [hasIcon, noIcon],
                storage: storage,
                iconService: iconService,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 有图标的站点显示图片头像，不显示文字首字母。
      expect(
        find.byKey(const ValueKey('rss-site-icon-with-icon')),
        findsOneWidget,
      );
      expect(find.text('有'), findsNothing);

      // 获取不到图标的站点自动回退为文字头像。
      expect(
        find.byKey(const ValueKey('rss-site-icon-without-icon')),
        findsNothing,
      );
      expect(find.text('纯'), findsOneWidget);
    });

    testWidgets('RSS 阅读页更多菜单使用 prism PopupMenu 并支持二级字号子菜单与点击外部关闭', (tester) async {
      final storage = _FakeStorage();
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      final article = FeedArticle(
        id: 'drag-sheet-1',
        sourceId: 's1',
        sourceTitle: '墨阅周刊',
        title: '悬浮菜单测试文章',
        summary: '一段简短摘要',
        contentHtml: '<p>${'正文内容段落。' * 30}</p>',
        link: Uri.parse('https://example.com/drag-sheet'),
        publishedAt: DateTime(2026, 12, 3),
      );

      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            home: RssArticleReaderPage(article: article, storage: storage),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.more_horiz_rounded));
      await tester.pumpAndSettle();

      final menu = find.byKey(const ValueKey('rss-more-menu'));
      expect(menu, findsOneWidget);
      expect(find.byType(prism.PopupMenu), findsOneWidget);
      final popupRoute =
          ModalRoute.of(tester.element(menu))! as prism.AnchoredPopupRoute<void>;
      expect(popupRoute.sourceImage, isNotNull);
      expect(popupRoute.sourceImage!.value, isNotNull);
      expect(
        popupRoute.reverseTransitionDuration,
        const Duration(milliseconds: 500),
      );
      for (final label in const ['字号', '正文提取', '存入书库', '浏览器打开', '纯文字']) {
        expect(find.descendant(of: menu, matching: find.text(label)), findsOneWidget);
      }

      await tester.tap(find.descendant(of: menu, matching: find.text('字号')));
      await tester.pumpAndSettle();
      expect(find.descendant(of: menu, matching: find.text('增大')), findsOneWidget);
      expect(find.descendant(of: menu, matching: find.text('减小')), findsOneWidget);

      await tester.tapAt(const Offset(20, 300));
      await tester.pumpAndSettle();

      expect(menu, findsNothing);
    });

    testWidgets('RSS 保存书库建立索引避免重复创建，编辑本地副本弹窗提醒并在保存修改后删除索引', (tester) async {
      final storage = _FakeStorage();
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);

      final article = FeedArticle(
        id: 'dedupe-1',
        sourceId: 's1',
        sourceTitle: '深度周刊',
        title: '去重索引测试文章',
        summary: '简短摘要',
        contentHtml: '''
          <p>第一段：这是一篇用于验证 RSS 保存到本地书库后建立双向索引、避免重复新建文档的完整示例文章内容，包含足够丰富的段落文本让阅读器直接识别为订阅源全文。</p>
          <p>第二段：已保存的文章再次打开时，底部操作栏与右上角菜单都会自动切换为“在书库打开”和“更新书库副本”，点击更新会在原文件上原地覆盖而不产生重复文档。</p>
          <p>第三段：一旦用户在本地书库编辑器中修改并保存了这份文档，系统会自动解除对应的 RSS 索引，从而完整保护用户的个人批注与笔记不被后续同步覆盖。</p>
        ''',
        link: Uri.parse('https://example.com/dedupe-article'),
        publishedAt: DateTime(2026, 12, 2),
      );

      // 1. First open: unsaved -> shows "保存到本地书库".
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            home: RssArticleReaderPage(article: article, storage: storage),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('存入书库'), findsOneWidget);
      expect(find.text('打开书库'), findsNothing);
      expect(find.text('更新副本'), findsNothing);

      // Save once -> creates 1 document, records index, switches buttons.
      await tester.ensureVisible(find.text('存入书库'));
      await tester.tap(find.text('存入书库'));
      await tester.pumpAndSettle();

      expect(storage.storedDocs, hasLength(1));
      final savedDoc = storage.storedDocs.single;
      expect(
        await RssArticleCacheService.instance.hasRssLinkForDocument(savedDoc.id),
        isTrue,
      );
      expect(find.text('打开书库'), findsOneWidget);
      expect(find.text('更新副本'), findsOneWidget);
      expect(find.text('存入书库'), findsNothing);

      // 2. Tap "更新副本" -> updates existing doc in place, still only 1 doc!
      await tester.tap(find.text('更新副本'));
      await tester.pumpAndSettle();

      expect(storage.storedDocs, hasLength(1));
      expect(storage.storedDocs.single.id, savedDoc.id);

      // 3. Open saved doc in DocumentReaderPage and tap Edit -> warning dialog appears.
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(home: DocumentReaderPage(document: savedDoc)),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();

      expect(find.text('编辑来自 RSS 的文档？'), findsOneWidget);
      expect(find.textContaining('删除对应的 RSS 索引'), findsOneWidget);

      // Cancel warning -> stays in reader and keeps RSS link intact.
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();
      expect(find.byType(DocumentEditorPage), findsNothing);
      expect(
        await RssArticleCacheService.instance.hasRssLinkForDocument(savedDoc.id),
        isTrue,
      );

      // Confirm "继续编辑" -> opens editor; modifying and saving removes RSS link.
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            home: DocumentEditorPage(document: savedDoc, storage: storage),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Enter text in body editor and trigger save via back navigation.
      final bodyField = find.byType(TextField).last;
      await tester.enterText(bodyField, '${savedDoc.content}\n\n我的个人批注');
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pumpAndSettle();

      expect(
        await RssArticleCacheService.instance.hasRssLinkForDocument(savedDoc.id),
        isFalse,
      );

      // 4. Reopen RSS article -> index is gone, cleanly back to "存入书库".
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            home: RssArticleReaderPage(article: article, storage: storage),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('存入书库'), findsOneWidget);
      expect(find.text('打开书库'), findsNothing);
      expect(find.text('更新副本'), findsNothing);
    });

    test('extracts code block language, strips line-number gutter, and preserves inline code', () {
      const html = '''
      <html><body><article>
        <p>调用 <code>flutter test</code> 运行单测。</p>
        <pre><code class="language-dart">void main() {\n  print('hi');\n}</code></pre>
        <figure class="highlight python">
          <table><tr>
            <td class="gutter"><pre><span class="line">1</span><br><span class="line">2</span></pre></td>
            <td class="code"><pre><span class="line">def fib(n):</span><br><span class="line">    return n</span></pre></td>
          </tr></table>
        </figure>
      </article></body></html>
      ''';
      final extractor = RssArticleExtractor();
      addTearDown(extractor.dispose);
      final article = FeedArticle(
        id: 'code-extract-1',
        sourceId: 's1',
        sourceTitle: '工程博客',
        title: '代码块测试',
        summary: '',
        link: Uri.parse('https://example.com/code'),
        publishedAt: null,
      );

      final result = extractor.extractFromDocumentHtml(
        html: html,
        baseUrl: article.link,
        fallbackArticle: article,
        origin: RssContentOrigin.httpReadability,
      );

      expect(result.blocks.first.text, contains('`flutter test`'));
      final codeBlocks = result.blocks
          .where((b) => b.type == RssBlockType.codeBlock)
          .toList();
      expect(codeBlocks, hasLength(2));
      expect(codeBlocks[0].language, 'dart');
      expect(codeBlocks[0].text, contains("print('hi');"));
      expect(codeBlocks[1].language, 'python');
      expect(codeBlocks[1].text, 'def fib(n):\n    return n');

      final roundTripped = RssReaderArticle.decodeJson(result.encodeJson())!;
      final rtCodes = roundTripped.blocks
          .where((b) => b.type == RssBlockType.codeBlock)
          .toList();
      expect(rtCodes[0].language, 'dart');
      expect(rtCodes[1].language, 'python');

      final md = result.toMarkdown();
      expect(md, contains('```dart\n'));
      expect(md, contains('```python\n'));
    });

    testWidgets('RSS reader renders code blocks with MoyueCodeBlock matching Markdown reader', (tester) async {
      final article = FeedArticle(
        id: 'rss-code-widget-1',
        sourceId: 's1',
        sourceTitle: '代码周刊',
        title: '统一代码块渲染',
        summary: '验证 RSS 代码块复用 Markdown 高亮卡片。',
        contentHtml: '''
          <p>在正文中引用行内代码 <code>buildMoyueCodeBlockWidget</code> 以及行内公式 \$x + 1\$，确保体验与 Markdown 阅读器一致。</p>
          <pre><code class="language-dart">int add(int a, int b) {\n  return a + b;\n}</code></pre>
        ''',
        link: Uri.parse('https://example.com/unified-code'),
        publishedAt: DateTime(2026, 12, 4),
      );
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);

      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(home: RssArticleReaderPage(article: article)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(MoyueCodeBlock), findsOneWidget);
      final codeBlock = tester.widget<MoyueCodeBlock>(
        find.byType(MoyueCodeBlock),
      );
      expect(codeBlock.language, 'dart');
      expect(find.text('Dart'), findsOneWidget);
      expect(find.byIcon(Icons.content_copy_rounded), findsOneWidget);
      expect(find.byKey(const ValueKey('rss-latex-inline')), findsOneWidget);
    });

    testWidgets('Markdown reader loads http://, https://, and data: images without missing-resource placeholder', (tester) async {
      final requestedUris = <Uri>[];
      final mockClient = MockClient((request) async {
        requestedUris.add(request.url);
        return http.Response.bytes(_samplePng, 200);
      });
      DocumentPackageService.debugRemoteClientOverride = mockClient;
      addTearDown(() {
        DocumentPackageService.debugRemoteClientOverride = null;
        mockClient.close();
      });

      final service = DocumentPackageService(httpClient: mockClient);
      addTearDown(service.close);
      final doc = ReadingDocument(
        id: 'md-http-img',
        title: '远程图片测试',
        content:
            '# 远程图片\n\n![HTTP图片](http://img.example.com/photo.png)\n\n![HTTPS图片](https://img.example.com/secure.png)',
        kind: DocumentKind.markdown,
        updatedAt: DateTime(2026, 12, 4),
      );

      final httpBytes = await service.readLinkedResource(
        doc,
        'http://img.example.com/photo.png',
      );
      final dataBytes = await service.readLinkedResource(
        doc,
        'data:image/png;base64,${base64Encode(_samplePng)}',
      );
      final blockedFile = await service.readLinkedResource(
        doc,
        'file:///etc/passwd',
      );
      expect(httpBytes, _samplePng);
      expect(dataBytes, _samplePng);
      expect(blockedFile, isNull);

      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(home: DocumentReaderPage(document: doc)),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        requestedUris.map((u) => u.toString()),
        contains('http://img.example.com/photo.png'),
      );
      expect(find.byType(MissingResourcePlaceholder), findsNothing);
      expect(find.byType(StableReaderImage), findsNWidgets(2));
    });

    testWidgets(
      'saving RSS article downloads images locally when enabled, uses floating pill toast, and dismisses on pop',
      (tester) async {
        const goodUrl = 'https://img.example.com/photo?id=42';
        const brokenUrl = 'https://img.example.com/missing';
        final article = FeedArticle(
          id: 'rss-offline-img-1',
          sourceId: 's1',
          sourceTitle: '图文周刊',
          title: '离线图片保存验证',
          summary: '包含图片的文章。',
          contentHtml: '''
            <p>第一段：这是一篇用于验证 RSS 图片离线保存功能的完整文章正文，包含两张远程图片链接，其中第一张没有文件扩展名，用来验证魔数嗅探识别图片格式并落盘。</p>
            <p><img src="$goodUrl" alt="第一张图" /></p>
            <p>第二段：文章中的第二张图片模拟防盗链或失效链接返回 404，应当容错降级保留原链接而不阻断整篇文章保存，同时给出清晰的浮层胶囊提示。</p>
            <p><img src="$brokenUrl" alt="失效图" /></p>
            <p>第三段：补充更多正文文字，确保文章提取器直接将其识别为订阅源自带的完整全文，避免触发网络抓取回退为纯摘要模式。</p>
          ''',
          link: Uri.parse('https://example.com/offline-img-1'),
          publishedAt: DateTime(2026, 12, 7),
        );
        final storage = _FakeStorage();
        final mockClient = MockClient((request) async {
          if (request.url.toString() == goodUrl) {
            return http.Response.bytes(_samplePng, 200);
          }
          return http.Response('not found', 404);
        });
        addTearDown(mockClient.close);

        final display = MoyueDisplayPreferences();
        addTearDown(display.dispose);
        expect(display.saveRssImagesLocally, isTrue);

        await tester.pumpWidget(
          DisplayPreferencesScope(
            controller: display,
            child: MaterialApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: TextButton(
                      onPressed: () => Navigator.of(context).push(
                        rssArticleReaderRoute(
                          context,
                          article,
                          storage: storage,
                          imageClient: mockClient,
                        ),
                      ),
                      child: const Text('打开RSS'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('打开RSS'));
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.more_horiz_rounded));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('rss-more-menu')),
            matching: find.text('存入书库'),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 560));
        await tester.pump(const Duration(milliseconds: 100));

        // 验证已用本地相对路径重写成功图片，保留失败图片的原链接。
        expect(storage.savedDocs, hasLength(1));
        final saved = storage.savedDocs.single;
        expect(saved.attachedImages, hasLength(1));
        final localImagePath = saved.attachedImages.keys.single;
        expect(localImagePath, startsWith('images/rss_'));
        expect(localImagePath, endsWith('.png'));
        expect(saved.attachedImages[localImagePath], _samplePng);
        expect(saved.content, contains('![第一张图]($localImagePath)'));
        expect(saved.content, contains('![失效图]($brokenUrl)'));

        // 使用与退出提示统一的浮层胶囊 MoyueFloatingPill，而不是原生 SnackBar。
        expect(find.byType(SnackBar), findsNothing);
        expect(find.byType(MoyueFloatingPill), findsOneWidget);
        expect(find.text('已保存到书库，1 张图片未能离线保存'), findsOneWidget);

        // 立刻关闭阅读页返回上层页面时，提示必须同步消失不残留。
        Navigator.of(
          tester.element(find.byType(RssArticleReaderPage)),
        ).pop();
        await tester.pumpAndSettle();
        expect(find.byType(MoyueFloatingPill), findsNothing);
      },
    );

    testWidgets(
      'saving RSS article keeps remote links when saveRssImagesLocally is disabled and auto-dismisses toast',
      (tester) async {
        const imgUrl = 'https://img.example.com/remote-only.png';
        var fetchedForSave = 0;
        final article = FeedArticle(
          id: 'rss-offline-img-off',
          sourceId: 's1',
          sourceTitle: '轻阅读',
          title: '关闭离线图片保存',
          summary: '摘要',
          contentHtml: '''
            <p>第一段：这是一篇用于验证关闭“保存 RSS 图片到本地”开关后的完整测试文章，包含足够丰富的段落文本以确保直接识别为订阅源全文。</p>
            <p><img src="$imgUrl" alt="远程图" /></p>
            <p>第二段：关闭该开关后，保存到本地书库时不应额外下载图片附件，正文应保留原始远程链接，并弹出可自动消失的浮层提示。</p>
            <p>第三段：补足第三段说明文字，保证阅读器完整渲染并跳过网络二次抽取，确保测试结果稳定可重复。</p>
          ''',
          link: Uri.parse('https://example.com/offline-img-off'),
          publishedAt: DateTime(2026, 12, 7),
        );
        final storage = _FakeStorage();
        final mockClient = MockClient((request) async {
          fetchedForSave++;
          return http.Response.bytes(_samplePng, 200);
        });
        addTearDown(mockClient.close);

        final display = MoyueDisplayPreferences()
          ..setSaveRssImagesLocally(false);
        addTearDown(display.dispose);

        await tester.pumpWidget(
          DisplayPreferencesScope(
            controller: display,
            child: MaterialApp(
              home: RssArticleReaderPage(
                article: article,
                storage: storage,
                imageClient: mockClient,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final fetchesBeforeSave = fetchedForSave;
        await tester.tap(find.byIcon(Icons.more_horiz_rounded));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('rss-more-menu')),
            matching: find.text('存入书库'),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 560));
        await tester.pump(const Duration(milliseconds: 100));

        expect(fetchedForSave, fetchesBeforeSave);
        expect(storage.savedDocs, hasLength(1));
        expect(storage.savedDocs.single.attachedImages, isEmpty);
        expect(storage.savedDocs.single.content, contains('![远程图]($imgUrl)'));
        expect(find.byType(MoyueFloatingPill), findsOneWidget);
        expect(find.text('已保存到书库'), findsOneWidget);

        // 等待 2 秒自动淡出，不应常驻。
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(find.byType(MoyueFloatingPill), findsNothing);
      },
    );

    testWidgets('RSS 文章阅读器背景与 Markdown 阅读器保持一致（默认纸纹底色 / 自定义主题纸纹 / 墨水模式）', (
      tester,
    ) async {
      final article = FeedArticle(
        id: 'rss-paper-backdrop-test',
        sourceId: 'src-paper',
        sourceTitle: 'Paper Feed',
        title: '背景一致测试',
        link: Uri.parse('https://example.com/rss-paper-backdrop-test'),
        summary: '摘要',
        contentHtml: '<p>这是一篇用于验证 RSS 阅读背景的测试文章。</p>',
        publishedAt: DateTime(2026, 4, 20),
      );
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);

      Widget buildApp({bool inkMode = false}) => DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          theme: buildMoyueTheme(
            brightness: Brightness.light,
            inkMode: inkMode,
            seedColor: MoyuePalette.moss,
            fontFamily: MoyueFontFamily.system,
          ),
          home: RssArticleReaderPage(article: article),
        ),
      );

      // 1. 默认自适应主题：与 Markdown 一致使用 MoyuePaperSurface(useAppBackdrop: true) -> MoyueBackdrop
      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();
      final adaptiveSurface = tester.widget<MoyuePaperSurface>(
        find.byType(MoyuePaperSurface),
      );
      expect(adaptiveSurface.useAppBackdrop, isTrue);
      expect(find.byType(MoyueBackdrop), findsOneWidget);

      // 2. 切换自定义 Markdown 主题：使用对应主题底色并保留纸纹肌理
      final customTheme = MoyueMarkdownThemeRegistry.themes.firstWhere(
        (item) => item.id != MoyueMarkdownThemeRegistry.defaultThemeId,
      );
      display.setMarkdownThemeId(customTheme.id);
      await tester.pumpAndSettle();
      final themedSurface = tester.widget<MoyuePaperSurface>(
        find.byType(MoyuePaperSurface),
      );
      expect(themedSurface.useAppBackdrop, isFalse);
      expect(find.byType(MoyueBackdrop), findsNothing);

      // 3. 墨水模式：与 Markdown 墨水模式一致渲染 MoyueInkPaperTexture
      display.setMode(ReadingDisplayMode.ink);
      await tester.pumpWidget(buildApp(inkMode: true));
      await tester.pumpAndSettle();
      expect(find.byType(MoyueInkPaperTexture), findsOneWidget);
    });
  });
}
