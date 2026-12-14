import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/features/editor/live_markdown.dart';
import 'package:moyue_application/services/document_media.dart';
import 'package:moyue_application/services/package_stream.dart';
import 'package:moyue_application/services/webview_document_builder.dart';
import 'package:moyue_application/services/webview_media_server.dart';

void main() {
  test(
    'WebView assets are read on request, including nested CSS paths',
    () async {
      final reads = <String>[];
      final server = WebViewMediaServer(
        (_) async => null,
        resourceLoader: (link) async {
          reads.add(link);
          return switch (link) {
            'css/main.css' => utf8.encode('p{background:url(../photo.jpg)}'),
            'photo.jpg' => utf8.encode('image'),
            _ => null,
          };
        },
      );
      addTearDown(server.close);
      final html = await WebViewDocumentBuilder.build(
        html: '<link rel="stylesheet" href="css/main.css"><img src="photo.jpg"><script src="x.js"></script>',
        resourceLoader: (_) async => fail('unexpected eager resource read'),
        resourceUrl: server.registerResource,
        topInset: 0,
        bottomInset: 0,
      );
      final url = (await server.registerResource('photo.jpg'))!;
      expect(html, contains(url));
      expect(html, contains('loading="lazy"'));
      expect(await server.registerResource('file:///data/test.png'), isNull);
      expect(await server.registerResource('other.md'), isNull);
      expect(reads, isEmpty);
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() => client.close(force: true));
      Future<HttpClientResponse> get(String path) async => (await client.getUrl(
        Uri.parse((await server.registerResource(path))!),
      )).close();
      expect(await utf8.decodeStream(await get('css/main.css')), contains(url));
      expect(reads, ['css/main.css']);
      expect(await utf8.decodeStream(await get('photo.jpg')), 'image');
      expect((await get('missing.png')).statusCode, 404);
    },
  );

  if (const bool.fromEnvironment('MOYUE_BENCHMARK')) {
    test('compare one-line edits with full projection using a warm cache', () {
      final original = List.generate(
        180,
        (i) => '第$i 行 **重点** 与 *标记* 文字',
      ).join('\n');
      final caret = original.indexOf('文字', original.length ~/ 2);
      final edits = List.generate(
        200,
        (i) => original.replaceRange(caret, caret, '字$i'),
      );
      int measure(bool splice) {
        final cache = ParagraphCache();
        var result = EditProjection(original, cache);
        final clock = Stopwatch()..start();
        for (final edit in edits) {
          result = splice
              ? result.update(edit, caret, cache)
              : EditProjection(edit, cache);
        }
        clock.stop();
        expect(result.text, contains('字199'));
        return clock.elapsedMicroseconds;
      }

      for (final splice in [true, false]) {
        measure(splice);
        final runs = List.generate(7, (_) => measure(splice))..sort();
        // ignore: avoid_print
        print('splice=$splice, 200 edits median ${runs[3]} us');
      }
    });
  }

  test('single-line projection splices agree with full Markdown parsing', () {
    final cache = ParagraphCache();
    for (final source in [
      '# 标题\n正文 **粗体**\n\n- 清单\n尾行\n',
      '\n\n\n',
      '文字\n~~~dart\n代码\n~~~\n行尾',
      '未闭合\n~~~\n代码\n',
      '|表格|列|\n|---|---|\n|1|2|\n正文',
      'a\n---\nb\n\$\$\nx = y\n\$\$\n末尾',
    ]) {
      final old = EditProjection(source, cache);
      for (var i = 0; i <= source.length; i++) {
        for (final edit in ['字', '**', '\n', '|', '~~~', '']) {
          final next = source.replaceRange(
            i,
            edit.isEmpty && i < source.length ? i + 1 : i,
            edit,
          );
          final result = old.update(next, i, cache);
          final full = EditProjection(next, ParagraphCache());
          expect(result.text, full.text, reason: next);
          expect(result.offsets, full.offsets, reason: next);
          List<Object> runs(EditProjection p) => [
            for (final r in p.runs)
              (
                r.start,
                r.end,
                r.text,
                r.kind,
                r.trimLeft,
                r.trimRight,
                r.level,
                r.marks.join(),
              ),
          ];
          expect(runs(result), runs(full), reason: next);
        }
      }
    }
    final before = EditProjection('首行\n中间\n末尾', cache);
    final after = before.update('首行\n中间字\n末尾', 5, cache);
    expect(after.runs.first, same(before.runs.first));
  });

  test(
    'local media is loaded only on request and supports byte ranges',
    () async {
      final root = await Directory.systemTemp.createTemp('moyue-media-test-');
      addTearDown(() => root.delete(recursive: true));
      final file = await File('${root.path}/clip.mp4')
          .writeAsBytes([1, 2, 3, 4, 5, 6]);
      var loads = 0;
      final server = WebViewMediaServer((link) async {
        loads++;
        return link == 'clip.mp4' ? DocumentMediaSource.file(file.path) : null;
      });
      addTearDown(server.close);
      final html = await WebViewDocumentBuilder.build(
        html: '<video><source src="clip.mp4"></video>',
        resourceLoader: (_) async => fail('unexpected eager read'),
        mediaUrl: server.register,
        topInset: 0,
        bottomInset: 0,
      );
      final url = (await server.register('clip.mp4'))!;
      expect(html, contains(url));
      expect(html, contains('preload="none"'));
      expect(await server.register('https://example.com/a.mp4'), isNull);
      expect(await server.register('a.txt'), isNull);
      expect(loads, 0);
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() => client.close(force: true));
      Future<List<int>> request(
        String link,
        int status, {
        String? range,
        String method = 'GET',
      }) async {
        final req = await client.openUrl(method, Uri.parse(link));
        if (range != null) req.headers.set('Range', range);
        final response = await req.close();
        expect(response.statusCode, status);
        if (status == 206) {
          expect(response.headers.value('Content-Range'), endsWith('/6'));
        }
        return response.expand((bytes) => bytes).toList();
      }

      await request('${server.origin}unknown', 404);
      expect(loads, 0);
      expect(await request(url, 200, method: 'HEAD'), isEmpty);
      expect(await request(url, 206, range: 'bytes=1-3'), [2, 3, 4]);
      expect(await request(url, 206, range: 'bytes=-2'), [5, 6]);
      expect(await request(url, 206, range: 'bytes=3-'), [4, 5, 6]);
      await request(url, 416, range: 'bytes=8-9');
      await request((await server.register('missing.mp3'))!, 404);
      await server.close();
      expect(await server.register('clip.mp4'), isNull);
    },
  );

  test(
    'streamed packages reject unsafe paths and corrupted file checksums',
    () async {
      for (final invalidName in [true, false]) {
        final archive = Archive()
          ..addFile(ArchiveFile.bytes('note.md', utf8.encode('note')))
          ..addFile(
            ArchiveFile.bytes(invalidName ? '../clip.mp4' : 'clip.mp4', [
              70,
              71,
              72,
              73,
              74,
            ])..compression = CompressionType.none,
          );
        final bytes = ZipEncoder().encode(archive);
        if (!invalidName) {
          final offset = latin1.decode(bytes).indexOf('FGHIJ');
          expect(offset, greaterThan(0));
          bytes[offset] = 0;
        }
        await expectLater(
          openPackageStream(Stream.value(bytes)),
          throwsA(isA<DocumentFailure>()),
        );
      }
    },
  );
}
