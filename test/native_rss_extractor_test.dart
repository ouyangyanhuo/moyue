import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/models/rss_reader_models.dart';
import 'package:moyue_application/native/rss.dart';
import 'package:moyue_application/services/rss_article_cache_service.dart';
import 'package:moyue_application/services/rss_article_extractor.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  final article = FeedArticle(
    id: 'rss-native',
    sourceId: 'test',
    sourceTitle: '站点',
    title: '',
    summary: '摘要',
    link: Uri.parse('https://example.org/blog/post'),
    publishedAt: null,
  );

  test('显式指定的新动态库包含 RSS 入口', () {
    if (const String.fromEnvironment('MOYUE_CORE_TEST_LIBRARY').isNotEmpty) {
      expect(nativeRssAvailable, isTrue);
    }
  });

  group('Lexbor 与 Dart 的正文结果一致', () {
    final paragraph = '一段足够长的中文正文，带有少量标点和链接。' * 12;
    final cases = {
      '元数据优先级、语义选区、标题去重与隐藏节点':
          '''
        <title>页面标题</title><meta property="og:title" content="正文标题">
        <meta name="author" content="作者">
        <header>导航</header><nav>菜单</nav>
        <article><h1>正文标题</h1><p>$paragraph</p>
          <div class="comment">评论</div><aside>推荐</aside>
          <p hidden>隐藏</p><p style="display: none">不可见</p>
          <div role="banner">广告</div><p>尾段</p><p>尾段</p>
        </article><p>外部文字</p>''',
      '无语义容器的段落评分与链接密度':
          '''
        <div><p><a href="/">$paragraph</a></p></div>
        <div class="story"><p>$paragraph</p><p>目标正文</p></div>''',
      '代码、行号、图注和相对地址': '''
        <pre data-lang="cpp"><code><span class="line-number">1</span>int a;<br>  int b;</code></pre>
        <figure><img src="a.jpg" data-srcset="a.jpg 1x, ../b.jpg 2x"><figcaption>图注</figcaption></figure>
        <p>前文<img data-original="/img.jpg" alt="图片">后文</p>
        <img width="1" src="/stat.gif"><img src="javascript:alert(1)">''',
      '标题、列表、分隔线、引用与行内代码': '''
        <h5>小节</h5><ul><li>甲</li><li>乙</li></ul>
        <ol><li>丙</li><li>丁</li></ol><hr><hr>
        <blockquote>第一行<br>第二行</blockquote>
        <p>运行 <code>flutter test</code> 验证。</p>''',
      'MathJax、KaTeX、MathML 和图像公式': r'''
        <p>行内<span class="katex"><math><annotation encoding="application/x-tex">x^2</annotation></math><span>重复</span></span>。</p>
        <span class="MathJax">旧内容</span><script type="math/tex; mode=display">a+b</script>
        <p>文字<math alttext="{\displaystyle y+z}"></math><img class="latex" alt="z^2"></p>
        <div data-tex="\[a=b\]"></div><script>alert('bad')</script>''',
      '空白与不完整标签': '<p>甲&nbsp;乙<br>下一行<p>末段<strong>加粗',
      '行内代码和图注不带入隐藏内容': '''
        <p>执行 <code>test<span hidden>删除</span>()</code></p>
        <figure><img src="/a.jpg"><figcaption>插图<button>复制</button></figcaption></figure>''',
      '图文混排及代码换行': '''
        <p>图前<br>换行<img src="/a.png">图后</p>
        <ol><li>甲<img src="/b.jpg">乙</li><li>丙</li></ol>
        <pre>第一行<span class="line">第二行</span>第三行</pre>''',
      '整页代码、内嵌公式和图文片段': r'''
        <p>行内 <code><span data-tex="a^2">旧值</span></code></p>
        <p>行内<mjx-container alttext="b^2"></mjx-container></p>
        <div class="mwe-math-element"><math alttext="x+y"></math>
        <img class="mwe-math-fallback-image-display" src="/eq.svg"></div>''',
    };
    for (final sample in cases.entries) {
      test(sample.key, () {
        final native = RssArticleExtractor();
        final dart = RssArticleExtractor(useNative: false);
        addTearDown(native.dispose);
        addTearDown(dart.dispose);
        for (final fragment in [true, false]) {
          RssReaderArticle extract(RssArticleExtractor extractor) {
            final parse = fragment
                ? extractor.extractFromFragmentHtml
                : extractor.extractFromDocumentHtml;
            return parse(
              html: sample.value,
              fallbackArticle: article,
              origin: RssContentOrigin.httpReadability,
            );
          }

          expect(
            extract(native).toJson(),
            extract(dart).toJson(),
            reason: 'fragment=$fragment',
          );
        }
      });
    }
    test('深层嵌套不丢首尾裸文本', () {
      final extractor = RssArticleExtractor();
      addTearDown(extractor.dispose);
      final html = '${'<div>' * 3000}开头<p>正文</p>结尾${'</div>' * 3000}';
      final result = extractor.extractFromFragmentHtml(
        html: html,
        fallbackArticle: article,
        origin: RssContentOrigin.feedFullText,
      );
      expect(result.blocks.map((b) => b.text), ['开头', '正文', '结尾']);
    });
  }, skip: !nativeRssAvailable);

  test('长网页与动态片段在后台保留元数据和最终地址', () async {
    final text = '中文正文。' * 14000;
    final html = '<article><p>$text</p><img src="a.jpg"></article>';
    final client = MockClient(
      (_) async => http.Response(
        html,
        200,
        headers: {'content-type': 'text/html; charset=utf-8'},
      ),
    );
    final extractor = RssArticleExtractor(client: client);
    addTearDown(client.close);
    addTearDown(extractor.dispose);
    final page = await extractor.fetchAndExtract(article);
    expect(page!.textLength, 70000);
    final web = await extractor.prepareWebContent(
      html: html,
      article: article,
      url: Uri.parse('https://example.org/new/post'),
      title: '完整标题',
      author: '作者',
    );
    expect(web.title, '完整标题');
    expect(web.author, '作者');
    expect(web.blocks.last.imageUrl, 'https://example.org/new/a.jpg');
  });

  test('已确认完整的中文单段正文可复用，截断片段和旧短网页不能作为全文', () async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final extractor = RssArticleExtractor();
    addTearDown(extractor.dispose);
    final text = '汉' * 150;
    final complete = await extractor.prepareEmbedded(
      article.withBody('<p>$text</p>'),
    );
    expect(complete.substantial, isTrue);
    final truncated = await extractor.prepareEmbedded(
      article.withBody('<p>$text…</p>'),
    );
    expect(truncated.substantial, isFalse);
    final cache = RssArticleCacheService.instance;
    await cache.writeArticle(complete.article!);
    expect(
      (await cache.readArticle(article.id))!.origin,
      RssContentOrigin.cache,
    );
    await cache.writeArticle(
      complete.article!.copyWith(origin: RssContentOrigin.httpReadability),
    );
    expect(await cache.readArticle(article.id), isNull);
  });
}
