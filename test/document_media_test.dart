import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/features/reader/shared/document_media_bindings.dart';
import 'package:moyue_application/features/reader/document/native_html_view.dart';
import 'package:moyue_application/services/document_media.dart';
import 'package:moyue_application/services/package_archive_codec.dart';
import 'package:moyue_application/services/webview_document_builder.dart';
import 'package:moyue_application/widgets/moyue_wheel_sheet.dart';
import 'package:moyue_application/widgets/document_media_player.dart';
import 'package:moyue_application/widgets/missing_resource_placeholder.dart';

Widget _page(Widget child) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(child: SizedBox(width: 330, child: child)),
  ),
);

void main() {
  testWidgets('倍速滚轮点击切换，按应用后返回所选倍率', (tester) async {
    await tester.pumpWidget(_page(const SizedBox()));
    final result = showModalBottomSheet<double>(
      context: tester.element(find.byType(Scaffold)),
      builder: (_) => const MoyueWheelSheet<double>(
        title: '播放速度',
        wheelKey: ValueKey('playback-speed-wheel'),
        initialIndex: 0,
        tapToSelect: true,
        tabularFigures: true,
        options: [
          (value: 1.0, title: '1.0×', description: null),
          (value: 1.5, title: '1.5×', description: null),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('1.5×'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(await result, 1.5);
  });

  test('Media URL detection uses the decoded path, not query or fragment', () {
    for (final entry in documentMediaTypes.entries) {
      final path = '媒体/Track.${entry.key.toUpperCase()}';
      expect(PackageArchiveCodec.allowedPath(path), isTrue);
      expect(PackageArchiveCodec.shouldStoreUncompressed(path), isTrue);
      expect(
        DocumentMediaKind.fromUri(
          Uri.parse('https://example.org/$path?v=1#t=2'),
        ),
        entry.value.startsWith('audio')
            ? DocumentMediaKind.audio
            : DocumentMediaKind.video,
      );
    }
    expect(
      DocumentMediaKind.fromUri(Uri.parse('image.jpg?video=.mp4')),
      isNull,
    );
    expect(DocumentMediaKind.fromUri(Uri.parse('bad%FF.mp3')), isNull);
    expect(PackageArchiveCodec.allowedPath('track.mp3.exe'), isFalse);
  });

  test(
    'Optional HTML WebView receives correct local media MIME types',
    () async {
      final html = await WebViewDocumentBuilder.build(
        html: '<audio src="a.mp3"></audio><video><source src="v.mp4"></video>',
        resourceLoader: (_) async => Uint8List.fromList([1, 2, 3]),
        topInset: 0,
        bottomInset: 0,
      );
      expect(html, contains('data:audio/mpeg;base64,AQID'));
      expect(html, contains('data:video/mp4;base64,AQID'));
    },
  );

  testWidgets(
    'A direct media link opens a player without launching another app',
    (tester) async {
      await tester.pumpWidget(
        _page(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => const DocumentMediaBindings().openLink(
                context,
                Uri.parse('https://example.org/film.mp4?token=1'),
              ),
              child: const Text('video'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('video'));
      await tester.pumpAndSettle();
      final player = tester.widget<DocumentMediaPlayer>(
        find.byType(DocumentMediaPlayer),
      );
      expect(player.kind, DocumentMediaKind.video);
      expect(player.sources, ['https://example.org/film.mp4?token=1']);
    },
  );

  testWidgets(
    'Markdown images, inline and standalone media tags are lazy, code is literal',
    (tester) async {
      final reads = <String>[];
      final media = DocumentMediaBindings(
        loadMedia: (path) async {
          reads.add(path);
          return null;
        },
      );
      await tester.pumpWidget(
        _page(
          MarkdownBody(
            data: '''
![音乐](sound.mp3)

<video controls>
  <source src="a.mp4" type="video/mp4">
  <source src="b.webm">
</video>

音乐 <audio src="song.ogg"></audio>

`<audio src="hidden.mp3"></audio>`

```html
<video src="hidden.mp4"></video>
```
''',
            builders: media.builders,
            blockSyntaxes: [MediaBlockSyntax()],
            inlineSyntaxes: [MediaInlineSyntax()],
            imageBuilder: (uri, title, alt) => media.fromUri(uri, alt)!,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final players = find.byType(DocumentMediaPlayer);
      expect(players, findsNWidgets(3));
      // Audio tags stay completely lazy on layout; idle video without poster
      // may resolve local paths to extract its cover thumbnail.
      expect(reads, isNot(contains('sound.mp3')));
      expect(reads, isNot(contains('song.ogg')));
      expect(tester.widget<DocumentMediaPlayer>(players.at(1)).sources, [
        'a.mp4',
        'b.webm',
      ]);
      reads.clear();
      await tester.tap(players.at(1));
      await tester.pumpAndSettle();
      expect(reads, ['a.mp4', 'b.webm']);
      expect(find.byType(MissingResourcePlaceholder), findsOneWidget);
    },
  );

  testWidgets(
    'Native HTML dispatches both media tags without fetching on layout',
    (tester) async {
      final reads = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NativeHtmlView(
              data: '<audio controls src="x.mp3"></audio><video controls src="https://example.org/v.mp4"></video>',
              mediaLoader: (source) async {
                reads.add(source);
                return null;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(reads, isEmpty);
      final players = find.byType(DocumentMediaPlayer);
      expect(players, findsNWidgets(2));
      await tester.tap(players.first);
      await tester.pumpAndSettle();
      expect(reads, ['x.mp3']);
      expect(find.byType(MissingResourcePlaceholder), findsOneWidget);
    },
  );

  testWidgets('HTML 同源视频分块独立，离屏卸载后返回复用原标识', (tester) async {
    final key = GlobalKey<NativeHtmlViewState>();
    const videoTag =
        '<video controls src="movie.mp4" poster="poster.png"></video>';
    var requests = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NativeHtmlView(
            key: key,
            data: '$videoTag${'<p>长篇正文</p>' * 150}<h2>末尾</h2>$videoTag',
            resourceLoader: (_) async => null,
            mediaLoader: (source) async {
              requests++;
              return null;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final video = find.byType(DocumentMediaPlayer, skipOffstage: false);
    expect(video, findsOneWidget);
    final first = tester.widget<DocumentMediaPlayer>(video).instanceKey;
    final firstElement = tester.element(video);
    final pending = key.currentState!.scrollToHeading(0);
    await tester.pumpAndSettle();
    expect(await pending, isTrue);
    expect(firstElement.mounted, isFalse);
    expect(tester.widget<DocumentMediaPlayer>(video).instanceKey, isNot(first));
    key.currentState!.jumpToSection(0);
    await tester.pumpAndSettle();
    expect(video, findsOneWidget);
    expect(tester.widget<DocumentMediaPlayer>(video).instanceKey, first);
    expect(requests, 0);
  });

  testWidgets(
    'Switching players invalidates stale loads and refuses arbitrary URI schemes',
    (tester) async {
      final pending = Completer<DocumentMediaSource?>();
      final media = DocumentMediaBindings(
        loadMedia: (link) {
          expect(link, 'slow.mp3');
          return pending.future;
        },
      );
      await tester.pumpWidget(
        _page(
          Column(
            children: [
              media.fromUri(Uri.parse('slow.mp3'), 'A')!,
              media.fromUri(Uri.parse('file:///private.mp3'), 'B')!,
            ],
          ),
        ),
      );
      await tester.tap(find.text('A'));
      await tester.pump();
      await tester.tap(find.text('B'));
      await tester.pump();
      pending.complete(null);
      await tester.pumpAndSettle();
      expect(find.text('A'), findsOneWidget);
      expect(find.byType(MissingResourcePlaceholder), findsOneWidget);
    },
  );
}
