// flutter test tool/rss_extraction_benchmark.dart，可通过 MOYUE_CORE_TEST_LIBRARY 指定动态库。
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/models/rss_reader_models.dart';
import 'package:moyue_application/native/rss.dart';
import 'package:moyue_application/services/rss_article_extractor.dart';

void main() {
  const article = FeedArticle(
    id: '1',
    sourceId: 'rss',
    sourceTitle: '测试',
    title: '标题',
    summary: '',
    link: null,
    publishedAt: null,
  );
  String paragraphs(int count) => List.generate(
    count,
    (i) =>
        '<p>第$i段。墨阅正文提取基准，包含<strong>中文</strong>、标点和<a href="/">链接</a>。这里是正文的其它内容。</p>',
  ).join();
  final samples = {
    'news':
        '<nav>菜单</nav><article>${paragraphs(24)}</article><aside>推荐</aside>',
    'blog':
        '<main>${paragraphs(50)}<pre><code class="language-cpp">int i;</code></pre><img data-src="https://example.org/a.jpg"></main>',
    'nested':
        '<div class="post-content">' * 60 + paragraphs(40) + '</div>' * 60,
    'large': '<article>${paragraphs(1500)}</article>',
    'fragment': paragraphs(80),
  };
  test('RSS extraction median, excluding network and rendering', () {
    final dart = RssArticleExtractor(useNative: false);
    final native = RssArticleExtractor();
    addTearDown(dart.dispose);
    addTearDown(native.dispose);
    for (final sample in samples.entries) {
      RssReaderArticle run(RssArticleExtractor extractor) {
        final extract = sample.key == 'fragment'
            ? extractor.extractFromFragmentHtml
            : extractor.extractFromDocumentHtml;
        return extract(
          html: sample.value,
          fallbackArticle: article,
          origin: RssContentOrigin.httpReadability,
        );
      }

      // 预热并核对全部字段，比较和序列化不计入提取时间。
      final expected = run(dart);
      if (nativeRssAvailable) {
        expect(run(native).encodeJson(), expected.encodeJson());
      }
      for (final extractor in [dart, if (nativeRssAvailable) native]) {
        final times = <int>[];
        for (var i = 0; i < 7; i++) {
          final watch = Stopwatch()..start();
          final current = run(extractor);
          times.add(watch.elapsedMicroseconds);
          expect(current.blocks.length, expected.blocks.length);
        }
        times.sort();
        final engine = identical(extractor, dart) ? 'Dart' : 'Lexbor';
        debugPrint(
          '${sample.key} $engine ${times[3]} us, ${expected.blocks.length} blocks',
        );
      }
    }
  });
}
