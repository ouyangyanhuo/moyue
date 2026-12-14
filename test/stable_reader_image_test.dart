import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/widgets/stable_reader_image.dart';

void main() {
  for (final reverse in [false, true]) {
    testWidgets('load only on actual viewport overlap (reverse=$reverse)', (
      tester,
    ) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      var reads = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 100,
              height: 200,
              child: SingleChildScrollView(
                controller: controller,
                reverse: reverse,
                child: Column(
                  children: [
                    const SizedBox(height: 300),
                    StableReaderImage(
                      width: 100,
                      height: 40,
                      cacheKey: 'edge',
                      loader: () async {
                        reads++;
                        return null;
                      },
                    ),
                    const SizedBox(height: 300),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(reads, 0);
      controller.jumpTo(100); // Touching the edge, no visible pixels.
      await tester.pumpAndSettle();
      expect(reads, 0);
      controller.jumpTo(101);
      await tester.pumpAndSettle();
      expect(reads, 1);
    });
  }

  testWidgets(
    'collapsing an already loaded image to zero width does not throw',
    (tester) async {
      final bytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
      Widget page(double width) => MaterialApp(
        home: Center(
          child: SizedBox(
            width: width,
            child: StableReaderImage(
              cacheKey: 'resize',
              loader: () async => bytes,
            ),
          ),
        ),
      );
      await tester.pumpWidget(page(100));
      await tester.pumpAndSettle();
      await tester.pumpWidget(page(0));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(page(100));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('stable-reader-image-content')),
        findsOneWidget,
      );
    },
  );
  testWidgets('清空会话后旧图片加载不会污染新的同名缓存', (tester) async {
    final cache = ReaderImageSessionCache();
    final pending = Completer<Uint8List?>();
    var reads = 0;
    Widget page(Future<Uint8List?> Function() loader) => MaterialApp(
      home: StableReaderImage(
        cacheKey: 'same',
        sessionCache: cache,
        width: 100,
        height: 100,
        loader: loader,
      ),
    );
    await tester.pumpWidget(
      page(() {
        reads++;
        return pending.future;
      }),
    );
    await tester.pump();
    expect(reads, 1);
    await tester.pumpWidget(const SizedBox());
    cache.clear();
    await tester.pumpWidget(
      page(() async {
        reads++;
        return null;
      }),
    );
    await tester.pumpAndSettle();
    pending.complete(null);
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(cache.length, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    cache.clear();
  });

  testWidgets('已加载图片换资源后恢复懒加载监听', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    var reads = 0;
    Widget page(String key) => MaterialApp(
      home: SingleChildScrollView(
        controller: controller,
        child: Column(
          children: [
            const SizedBox(height: 1200),
            StableReaderImage(
              cacheKey: key,
              width: 100,
              height: 100,
              loader: () async {
                reads++;
                return null;
              },
            ),
            const SizedBox(height: 1200),
          ],
        ),
      ),
    );
    await tester.pumpWidget(page('first'));
    await tester.pump();
    expect(reads, 0);
    controller.jumpTo(1150);
    await tester.pumpAndSettle();
    expect(reads, 1);
    controller.jumpTo(0);
    await tester.pumpWidget(page('second'));
    await tester.pumpAndSettle();
    expect(reads, 1);
    controller.jumpTo(1150);
    await tester.pumpAndSettle();
    expect(reads, 2);
    await tester.pumpWidget(const SizedBox());
  });
  test('正文图片按屏幕物理像素解码，保持比例且不放大小图', () {
    expect(
      readerImageDecodeWidth(
        source: const Size(4000, 3000),
        display: const Size(300, 225),
        pixelRatio: 3,
      ),
      900,
    );
    expect(
      readerImageDecodeWidth(
        source: const Size(100, 80),
        display: const Size(300, 240),
        pixelRatio: 3,
      ),
      isNull,
    );
    expect(
      readerImageDecodeWidth(
        source: const Size(4000, 2000),
        display: const Size(200, 200),
        pixelRatio: 2,
        fit: BoxFit.cover,
      ),
      800,
    );
  });
  for (final failure in ['missing', 'throws', 'corrupt']) {
    testWidgets('图片 $failure 显示缺失占位且缓存失败结果', (tester) async {
      final cache = ReaderImageSessionCache();
      addTearDown(cache.clear);
      var reads = 0;
      Widget image() => MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 160,
              height: 80,
              child: StableReaderImage(
                cacheKey: failure,
                sessionCache: cache,
                loader: () async {
                  reads++;
                  if (failure == 'throws') {
                    throw StateError('missing private/path.png');
                  }
                  return failure == 'missing'
                      ? null
                      : Uint8List.fromList([1, 2, 3]);
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(image());
      await tester.pumpAndSettle();
      expect(find.text('引用的资源不存在'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(image());
      await tester.pumpAndSettle();
      expect(reads, 1);
      expect(find.text('引用的资源不存在'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('阅读器图片在最终尺寸的占位符上显示', (tester) async {
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwC'
      'AAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 120,
              child: StableReaderImage(
                cacheKey: 'one-pixel',
                loader: () async => bytes,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final placeholder = find.byKey(
      const ValueKey('stable-reader-image-placeholder'),
    );
    final content = find.byKey(const ValueKey('stable-reader-image-content'));
    expect(placeholder, findsOneWidget);
    expect(content, findsOneWidget);
    expect(tester.getSize(placeholder), tester.getSize(content));
    expect(tester.widget<AnimatedOpacity>(content).opacity, 1);
  });

  testWidgets('EPUB 近屏图片预读尺寸，进入视口才创建图片且不重复读取', (tester) async {
    final cache = ReaderImageSessionCache();
    final controller = ScrollController();
    addTearDown(cache.clear);
    addTearDown(controller.dispose);
    var reads = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 100,
            height: 200,
            child: SingleChildScrollView(
              controller: controller,
              child: Column(
                children: [
                  const SizedBox(height: 250),
                  StableReaderImage(
                    cacheKey: 'epub-measure',
                    sessionCache: cache,
                    prepareDimensions: true,
                    loader: () async {
                      reads++;
                      return base64Decode(
                        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
                      );
                    },
                  ),
                  const SizedBox(height: 250),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(reads, 1);
    expect(find.byType(Image), findsNothing);
    controller.jumpTo(180);
    await tester.pumpAndSettle();
    expect(reads, 1);
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('图片只在进入视口后加载且返回时不会再次读取', (tester) async {
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwC'
      'AAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    final controller = ScrollController();
    final cache = ReaderImageSessionCache();
    var loadCount = 0;
    addTearDown(controller.dispose);
    addTearDown(cache.clear);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            controller: controller,
            scrollCacheExtent: const ScrollCacheExtent.pixels(0),
            children: [
              const SizedBox(height: 900),
              StableReaderImage(
                key: const ValueKey('lazy-reader-image'),
                cacheKey: 'lazy-image',
                sessionCache: cache,
                width: 120,
                height: 80,
                loader: () async {
                  loadCount += 1;
                  return bytes;
                },
              ),
              const SizedBox(height: 900),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(loadCount, 0);
    expect(cache.length, 0);

    controller.jumpTo(760);
    await tester.pumpAndSettle();
    expect(loadCount, 1);
    expect(cache.length, 1);
    expect(
      find.byKey(const ValueKey('stable-reader-image-content')),
      findsOneWidget,
    );

    controller.jumpTo(0);
    await tester.pump();
    controller.jumpTo(760);
    await tester.pumpAndSettle();
    expect(loadCount, 1);
    expect(
      find.byKey(const ValueKey('stable-reader-image-content')),
      findsOneWidget,
    );
  });

  testWidgets('超过缓存预算时保留可见图片，释放已离屏的旧图片', (tester) async {
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwC'
      'AAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    final cache = ReaderImageSessionCache(maxEncodedBytes: bytes.length);
    addTearDown(cache.clear);
    Widget image(String key) => StableReaderImage(
      key: ValueKey(key),
      cacheKey: key,
      sessionCache: cache,
      width: 40,
      height: 40,
      loader: () async => bytes,
    );
    Widget view(bool both) => MaterialApp(
      home: Column(children: [if (both) image('old'), image('current')]),
    );
    await tester.pumpWidget(view(true));
    await tester.pumpAndSettle();
    expect(cache.length, 2);
    await tester.pumpWidget(view(false));
    await tester.pumpAndSettle();
    expect(cache.cachedBytesFor('old'), isNull);
    expect(cache.cachedBytesFor('current'), bytes);
  });

  testWidgets('解码预算只释放离屏像素，仍保留原始字节', (tester) async {
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwC'
      'AAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    final cache = ReaderImageSessionCache(maxDecodedBytes: 4);
    addTearDown(cache.clear);
    Widget image(String key) => StableReaderImage(
      key: ValueKey(key),
      cacheKey: key,
      sessionCache: cache,
      width: 40,
      height: 40,
      loader: () async => bytes,
    );
    Widget view(bool both) => MaterialApp(
      home: Column(children: [if (both) image('old'), image('current')]),
    );
    await tester.pumpWidget(view(true));
    await tester.pumpAndSettle();
    expect(cache.estimatedDecodedBytes, 8);
    await tester.pumpWidget(view(false));
    await tester.pumpAndSettle();
    expect(cache.estimatedDecodedBytes, 4);
    expect(cache.cachedBytesFor('old'), bytes);
    expect(cache.cachedBytesFor('current'), bytes);
  });

  testWidgets('已阅图片即使 Widget 被回收也会从阅读会话缓存直接恢复', (tester) async {
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwC'
      'AAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    final cache = ReaderImageSessionCache();
    final visible = ValueNotifier(true);
    var loadCount = 0;
    addTearDown(cache.clear);
    addTearDown(visible.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: visible,
            builder: (context, show, _) => show
                ? StableReaderImage(
                    cacheKey: 'recreated-image',
                    sessionCache: cache,
                    width: 120,
                    height: 80,
                    loader: () async {
                      loadCount += 1;
                      return bytes;
                    },
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(loadCount, 1);

    visible.value = false;
    await tester.pump();
    visible.value = true;
    await tester.pump();

    expect(loadCount, 1);
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.byKey(const ValueKey('stable-reader-image-content')),
          )
          .opacity,
      1,
    );
  });
}
