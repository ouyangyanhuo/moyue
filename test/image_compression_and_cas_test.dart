import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/services/database/database_connection.dart';
import 'package:moyue_application/services/database/moyue_index_database.dart';
import 'package:moyue_application/services/document_package_service.dart';
import 'package:moyue_application/services/image_compression_service.dart';
import 'package:moyue_application/services/rss_image_batch.dart';
import 'package:moyue_application/services/package_import_task.dart';
import 'package:moyue_application/services/webview_document_builder.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/package_stores.dart';

/// 模拟写入新 blob 后发生磁盘错误。
class _FailingBlobStore extends MemoryPackageStore {
  @override
  Future<void> writeFiles(Map<String, Uint8List> newFiles) async {
    await super.writeFiles(newFiles);
    if (newFiles.keys.any((path) => path.startsWith('blobs/'))) {
      throw const FileSystemException('模拟写入失败');
    }
  }
}

class _LocalMediaStore extends DiskPackageStore {
  _LocalMediaStore(super.root);

  @override
  Future<Uint8List> readBytes(String relativePath) {
    if (relativePath.endsWith('.mp4')) throw StateError('Unexpected full read');
    return super.readBytes(relativePath);
  }
}

Uint8List _fakeLargePng(int seed, {int size = 120 * 1024}) {
  final bytes = Uint8List(size);
  bytes.setRange(0, 8, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  for (var i = 8; i < size; i++) {
    bytes[i] = (i + seed) & 0xFF;
  }
  return bytes;
}

Uint8List _fakeWebpBytes(int quality, int seed) {
  final body = Uint8List(4096);
  // RIFF....WEBP header
  body.setRange(0, 4, const [0x52, 0x49, 0x46, 0x46]);
  body.setRange(8, 12, const [0x57, 0x45, 0x42, 0x50]);
  body[12] = quality;
  body[13] = seed;
  return body;
}

Uint8List _zipBytes(Map<String, List<int>> entries) {
  final archive = Archive();
  for (final entry in entries.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('ImageCompressionService', () {
    test('四档预设参数正确且默认均衡档为 75%', () {
      final service = ImageCompressionService();
      expect(service.preset, MoyueImageCompressionPreset.balanced);
      expect(MoyueImageCompressionPreset.original.enabled, isFalse);
      expect(MoyueImageCompressionPreset.high.quality, 90);
      expect(MoyueImageCompressionPreset.high.maxDimension, 2560);
      expect(MoyueImageCompressionPreset.balanced.quality, 75);
      expect(MoyueImageCompressionPreset.balanced.maxDimension, 1920);
      expect(MoyueImageCompressionPreset.compact.quality, 60);
      expect(MoyueImageCompressionPreset.compact.maxDimension, 1280);
    });

    test('按档位调用压缩器，跳过原图/小图/GIF/动图WebP/SVG 并防膨胀回退', () async {
      final calls = <({int quality, int maxDimension})>[];
      var returnOversized = false;
      final service = ImageCompressionService(
        compressor: ({
          required Uint8List bytes,
          required int quality,
          required int maxDimension,
        }) async {
          calls.add((quality: quality, maxDimension: maxDimension));
          if (returnOversized) {
            return Uint8List(bytes.length + 100);
          }
          return _fakeWebpBytes(quality, bytes[8]);
        },
      );

      final largePng = _fakeLargePng(7);

      // 默认均衡档（75%, 1920）
      final balanced = await service.compress(bytes: largePng, extension: 'png');
      expect(balanced.compressed, isTrue);
      expect(balanced.extension, 'webp');
      expect(calls.single, (quality: 75, maxDimension: 1920));

      // 原图档不调用压缩器
      service.updatePreset(MoyueImageCompressionPreset.original);
      final original = await service.compress(bytes: largePng, extension: 'png');
      expect(original.compressed, isFalse);
      expect(original.extension, 'png');
      expect(calls.length, 1);

      // 高画质 90% & 省空间 60%
      service.updatePreset(MoyueImageCompressionPreset.high);
      await service.compress(bytes: largePng, extension: 'jpg');
      expect(calls.last, (quality: 90, maxDimension: 2560));

      service.updatePreset(MoyueImageCompressionPreset.compact);
      await service.compress(bytes: largePng, extension: 'jpg');
      expect(calls.last, (quality: 60, maxDimension: 1280));

      // 小于 80KB 跳过
      final smallPng = _fakeLargePng(1, size: 10 * 1024);
      final smallResult = await service.compress(
        bytes: smallPng,
        extension: 'png',
      );
      expect(smallResult.compressed, isFalse);
      expect(calls.length, 3);

      // GIF 跳过
      final gif = Uint8List(100 * 1024)
        ..setRange(0, 6, utf8.encode('GIF89a'));
      final gifResult = await service.compress(bytes: gif, extension: 'gif');
      expect(gifResult.compressed, isFalse);
      expect(gifResult.extension, 'gif');

      // 动图 WebP（VP8X + ANIM flag 0x02）跳过
      final animWebp = Uint8List(100 * 1024)
        ..setRange(0, 4, utf8.encode('RIFF'))
        ..setRange(8, 12, utf8.encode('WEBP'))
        ..setRange(12, 16, utf8.encode('VP8X'))
        ..[20] = 0x02;
      final animResult = await service.compress(
        bytes: animWebp,
        extension: 'webp',
      );
      expect(animResult.compressed, isFalse);

      // 防膨胀回退原图
      returnOversized = true;
      final bloated = await service.compress(bytes: largePng, extension: 'png');
      expect(bloated.compressed, isFalse);
      expect(bloated.extension, 'png');
      expect(bloated.bytes.length, largePng.length);
    });
  });

  group('Global CAS deduplication & compression pipeline', () {
    late Directory temp;
    late MemoryPackageStore store;
    late ImageCompressionService compressor;
    late DocumentPackageService service;
    late int compressionCalls;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('moyue_cas_test_');
      store = MemoryPackageStore(temp);
      compressionCalls = 0;
      compressor = ImageCompressionService(
        compressor: ({
          required Uint8List bytes,
          required int quality,
          required int maxDimension,
        }) async {
          compressionCalls++;
          return _fakeWebpBytes(quality, bytes[8]);
        },
      );
      service = DocumentPackageService(
        store: store,
        imageCompressor: compressor,
      );
    });

    tearDown(() async {
      await service.close();
      if (await temp.exists()) await temp.delete(recursive: true);
    });

    test('多图 RSS 副本新建和更新复用暂存文件，保存后不依赖临时目录', () async {
      const path = 'images/rss_0123456789.png';
      final first = _fakeLargePng(1, size: 1200000);
      final second = _fakeLargePng(2, size: 1200000);
      final batch = RssImageBatch();
      addTearDown(batch.close);
      await batch.add(path, first);
      expect(batch.inlineImages, isEmpty);
      final original = await service.saveMarkdown(
        title: 'RSS',
        content: '![图]($path)',
        stagedImages: batch,
        compressAttachedImages: false,
      );
      await batch.close();
      expect(await service.readLinkedResource(original, path), first);
      final update = RssImageBatch();
      addTearDown(update.close);
      await update.add(path, second);
      await update.add('images/rss_a.png', _fakeLargePng(3));
      final updated = await service.saveMarkdown(
        title: 'RSS',
        existing: original,
        content: '![图]($path)\n![图](images/rss_a.png)',
        stagedImages: update,
        compressAttachedImages: false,
        cleanupUnusedImages: true,
      );
      await update.close();
      expect(await service.readLinkedResource(updated, path), second);
      expect(await service.readLinkedResource(updated, 'images/rss_a.png'), _fakeLargePng(3));
      expect(compressionCalls, 0);
    });

    test('RSS index loads metadata before bodies and rejects stale writes', () async {
      final source = await service.saveFeed(
        FeedSource(id: 'feed-1', title: '源', url: Uri.parse('https://example.org/rss')),
        'first',
      );
      final db = await service.index;
      const article = FeedArticle(
        id: 'a', sourceId: 'feed-1', sourceTitle: '源', title: '标题',
        summary: '摘要', link: null, publishedAt: null, contentHtml: '<p>正文</p>',
      );
      await db.indexFeed(source, [article, article]);
      final entries = await db.indexedFeeds(await service.loadFeedSources());
      final items = entries[source.id]!.articles;
      expect(items, hasLength(2));
      expect(items.first.contentHtml, isNull);
      expect(await db.indexedBody(items.last), article.contentHtml);
      final updated = await service.saveFeed(source, 'second');
      await db.indexFeed(source, [article]);
      expect(await db.indexedFeeds([updated]), isEmpty);
      expect(await db.indexedBody(items.first), isNull);
      await db.indexFeed(updated, []);
      expect((await db.indexedFeeds([updated]))[source.id]!.articles, isEmpty);
      await service.deleteFeed(updated);
      expect(await db.indexedFeeds([updated]), isEmpty);
    });

    test('跨文档插图与 RSS 附带图片共享唯一 blob，引用计数归零才物理删盘', () async {
      final rawPhoto = _fakeLargePng(42);
      final expectedCompressed = _fakeWebpBytes(75, rawPhoto[8]);

      final docA = await service.saveMarkdown(title: '笔记A', content: '# A');
      final docB = await service.saveMarkdown(
        title: 'RSS文章B',
        content: '# B\n![cover](images/rss_1234.png)',
        attachedImages: {'images/rss_1234.png': rawPhoto},
      );

      final linkA = await service.saveImageResource(
        document: docA,
        fileName: 'photo.png',
        bytes: rawPhoto,
      );
      expect(linkA, isNotNull);
      expect(linkA!.endsWith('.webp'), isTrue);

      // 物理存储里 blobs/ 下只有 1 份文件，且内容为压缩后的 WebP
      final blobs = await store.listFiles('blobs');
      expect(blobs.length, 1);
      expect(store.files[blobs.single], expectedCompressed);
      expect(
        store.files.keys.where((k) => k.contains('/images/')),
        isEmpty,
      );

      // 两篇文档都能通过各自的相对链接读到同一份图片字节
      expect(await service.readLinkedResource(docA, linkA), expectedCompressed);
      expect(
        await service.readLinkedResource(docB, 'images/rss_1234.png'),
        expectedCompressed,
      );

      // 删除文档 A 后，文档 B 仍引用该 blob，物理文件必须保留
      await service.deleteDocument(docA);
      expect(await store.listFiles('blobs'), hasLength(1));
      expect(
        await service.readLinkedResource(docB, 'images/rss_1234.png'),
        expectedCompressed,
      );

      // 删除文档 B 后，引用计数归零，blob 自动物理释放
      await service.deleteDocument(docB);
      expect(await store.listFiles('blobs'), isEmpty);
    });

    test('设备端按相对路径解析媒体，不经 Dart 整文件读取', () async {
      final local = DocumentPackageService(store: _LocalMediaStore(temp));
      try {
        final doc = await local.importFile(
          'video.zip',
          _zipBytes({
            'index.html': utf8.encode(
              '<video src="images/film%202.mp4"></video>',
            ),
            'images/film 2.mp4': [1, 2, 3],
          }),
        );
        final source = await local.linkedMedia(doc, 'images/film%202.mp4');
        expect(source?.path, endsWith('images/film 2.mp4'));
        expect(source?.bytes, isNull);
        expect(await local.linkedMedia(doc, '/images/film%202.mp4'), isNull);
        expect(await local.linkedMedia(doc, 'images%5Cfilm%202.mp4'), isNull);
      } finally {
        await local.close();
      }
    });

    test('本地文档包按条目落盘和导出，重新导入无需整份读取视频', () async {
      final disk = DocumentPackageService(store: _LocalMediaStore(temp));
      try {
        final clip = Uint8List.fromList(List.generate(300001, (i) => i % 251));
        final archive = _zipBytes({
          '文章.md': utf8.encode('![片段](media/video.mp4)'),
          'media/video.mp4': clip,
        });
        final doc = await disk.importArchive(
          '原文.zip',
          Stream.fromIterable([archive.sublist(0, 11), archive.sublist(11)]),
        );
        final exported = await disk.exportMoyue(doc);
        expect(exported.path, isNotNull);
        final file = File(exported.path!);
        try {
          final copy = await disk.importArchive(
            exported.fileName, const Stream.empty(), path: file.path,
          );
          expect(copy.content, doc.content);
          final video = await disk.linkedMedia(copy, 'media/video.mp4');
          expect(await File(video!.path!).readAsBytes(), clip);
          await disk.createFolder('归档');
          final folder = (await disk.loadFolders()).firstWhere((f) => f.name == '归档');
          final moved = (await disk.moveImportedPackage(copy, folder, '书摘')).single;
          final movedVideo = await disk.linkedMedia(moved, 'media/video.mp4');
          expect(await File(movedVideo!.path!).readAsBytes(), clip);
        } finally {
          await file.parent.delete(recursive: true);
        }
      } finally {
        await disk.close();
      }
    });

    test('ZIP 媒体可离线读取、导出并重新导入，拒绝越界路径', () async {
      final audio = utf8.encode('audio sample');
      final video = utf8.encode('video sample');
      final doc = await service.importFile(
        'media.zip',
        _zipBytes({
          'notes.md': utf8.encode(
            '![听](assets/song.mp3)\n\n<video src="assets/电影.mp4"></video>',
          ),
          'assets/song.mp3': audio,
          'assets/电影.mp4': video,
        }),
      );
      final archive = await service.exportMoyue(doc);
      final copy = await service.importFile(archive.fileName, archive.bytes!);
      for (final item in [doc, copy]) {
        expect(
          (await service.linkedMedia(item, './assets/song.mp3?t=1'))?.bytes,
          audio,
        );
        expect(
          (await service.linkedMedia(item, 'assets/电影.mp4'))?.bytes,
          video,
        );
        expect(
          await service.linkedMedia(item, 'file:///assets/song.mp3'),
          isNull,
        );
        expect(await service.linkedMedia(item, '../../outside.mp3'), isNull);
        expect(await service.linkedMedia(item, 'missing.mp3'), isNull);
        expect(await service.linkedMedia(item, 'notes.md'), isNull);
      }
    });

    test('压缩期间取消不提交暂存图片，也不会删除已有 CAS 文件', () async {
      final task = PackageImportTask();
      addTearDown(task.dispose);
      final existing = _fakeLargePng(1, size: 1024);
      final path = 'blobs/${sha256.convert(existing)}.png';
      store.files[path] = existing;
      final importer = DocumentPackageService(
        store: store,
        imageCompressor: ImageCompressionService(
          compressor:
              ({
                required Uint8List bytes,
                required int quality,
                required int maxDimension,
              }) async {
                if (++compressionCalls == 2) task.cancel();
                return _fakeWebpBytes(quality, bytes[8]);
              },
        ),
      );
      addTearDown(importer.close);
      final zip = _zipBytes({
        'doc.md': utf8.encode('# 取消'),
        'existing.png': existing,
        'a.png': _fakeLargePng(2),
        'b.png': _fakeLargePng(3),
        'c.png': _fakeLargePng(4),
      });
      await expectLater(
        importer.importArchive('cancel.zip', Stream.value(zip), task: task),
        throwsA(isA<ImportCancelled>()),
      );
      expect(compressionCalls, 2);
      expect(store.files, {path: existing});
      expect(await importer.loadFolders(), isEmpty);
    });

    test('指定目录写入失败不会删除既有目录及文稿，不遗留部分索引', () async {
      final disk = _FailingBlobStore();
      final importer = DocumentPackageService(store: disk);
      addTearDown(importer.close);
      await importer.createFolder('保留');
      final target = (await importer.loadFolders()).single;
      final original = await importer.importIntoFolder(
        folder: target, fileName: '原稿.md', bytes: utf8.encode('保留正文'),
      );
      final before = disk.files.keys.toSet();
      await expectLater(importer.importPackageIntoFolder(
        folder: target, fileName: '失败.zip',
        bytes: _zipBytes({
          '原稿.md': utf8.encode('另一份同名文档'),
          '章节.md': utf8.encode('第二篇'),
          '新图.png': _fakeLargePng(1, size: 1024),
        }),
      ), throwsA(isA<FileSystemException>()));
      expect(disk.files.keys.toSet(), before);
      expect((await importer.loadFolders()).single.documents.single.id, original.id);
      expect(await disk.readText(original.relativePath!), '保留正文');
    });

    test('导入失败只清理本批新文件，已有 CAS 文件仍可读取', () async {
      final disk = _FailingBlobStore();
      final importer = DocumentPackageService(store: disk);
      addTearDown(importer.close);
      final existing = _fakeLargePng(1, size: 1024);
      final added = _fakeLargePng(2, size: 1024);
      final path = 'blobs/${sha256.convert(existing)}.png';
      disk.files[path] = existing;
      final zip = _zipBytes({
        'doc.md': utf8.encode('# 回滚'),
        'existing.png': existing,
        'new.png': added,
        'copy.png': added,
      });
      await expectLater(
        importer.importFile('failed.zip', zip),
        throwsA(isA<FileSystemException>()),
      );
      expect(disk.files, {path: existing});
    });

    test('同内容不同扩展名遵守各自压缩规则，改变预设后重新计算', () async {
      final photo = _fakeLargePng(31);
      final zip = _zipBytes({
        'index.md': utf8.encode('# 图片'),
        'a.png': photo,
        'b.png': photo,
        'c.gif': photo,
      });
      final first = await service.importArchive('a.zip', Stream.value(zip));
      expect(compressionCalls, 1);
      expect(await service.readLinkedResource(first, 'c.gif'), photo);
      expect(
        await service.readLinkedResource(first, 'b.png'),
        _fakeWebpBytes(75, photo[8]),
      );
      expect(
        await store.listFiles('blobs'),
        contains('blobs/${sha256.convert(photo)}.png'),
      );

      compressor.updatePreset(MoyueImageCompressionPreset.compact);
      final second = await service.importArchive('b.zip', Stream.value(zip));
      expect(compressionCalls, 2);
      expect(
        await service.readLinkedResource(second, 'a.png'),
        _fakeWebpBytes(60, photo[8]),
      );
      expect(await store.listFiles('blobs'), hasLength(3));
    });

    test('.zip 与 .moyue 导入自动压缩并全局去重，且移动/导出/WebView 内联均正常', () async {
      final sharedPhoto = _fakeLargePng(99);
      final expectedWebp = _fakeWebpBytes(75, sharedPhoto[8]);

      final zipA = _zipBytes({
        'index.html': utf8.encode(
          '<html><body><img src="assets/hero.png"><img src="assets/hero_copy.png"></body></html>',
        ),
        'assets/hero.png': sharedPhoto,
        'assets/hero_copy.png': sharedPhoto,
      });

      final importedA = await service.importFile('article.zip', zipA);
      expect(compressionCalls, 1);
      expect(
        await store.listFiles('blobs'),
        contains('blobs/${sha256.convert(expectedWebp)}.webp'),
      );

      // 同一压缩包内重复图片也去重，blobs/ 只有 1 份
      expect(await store.listFiles('blobs'), hasLength(1));
      expect(
        await service.readLinkedResource(importedA, 'assets/hero.png'),
        expectedWebp,
      );
      expect(
        await service.readLinkedResource(importedA, 'assets/hero_copy.png'),
        expectedWebp,
      );

      // WebViewDocumentBuilder 嗅探字节头，即使 HTML 仍写 .png 后缀也生成 data:image/webp
      final builtHtml = await WebViewDocumentBuilder.build(
        html: importedA.content,
        resourceLoader: (src) => service.readLinkedResource(importedA, src),
        topInset: 0,
        bottomInset: 0,
      );
      expect(builtHtml, contains('data:image/webp;base64,'));

      // 导出为 .moyue 再重新导入，依然全局去重且保持唯一 blob
      final exported = await service.exportMoyue(importedA);
      final importedB = await service.importFile(
        exported.fileName,
        exported.bytes!,
      );
      expect(await store.listFiles('blobs'), hasLength(1));
      expect(
        await service.readLinkedResource(importedB, 'assets/hero.png'),
        expectedWebp,
      );

      // 移动到用户文件夹后仍可读取，且不额外复制图片字节
      await service.createFolder('归档');
      final folder = (await service.loadFolders()).single;
      final moved = await service.moveDocument(
        document: importedA,
        target: folder,
      );
      expect(
        await service.readLinkedResource(moved, 'assets/hero.png'),
        expectedWebp,
      );
      expect(await store.listFiles('blobs'), hasLength(1));

      // 删掉 importedB 与文件夹后，blob 彻底释放
      await service.deleteDocument(importedB);
      expect(await store.listFiles('blobs'), hasLength(1));
      await service.deleteFolderById(folder.id);
      expect(await store.listFiles('blobs'), isEmpty);
    });

    test('cleanupUnreferencedImages 清理未引用的 CAS 图片并释放 blob，sweepOrphanBlobs 清理孤儿', () async {
      final img1 = _fakeLargePng(11);
      final img2 = _fakeLargePng(22);
      final doc = await service.saveMarkdown(title: '草稿', content: '# 草稿');
      final link1 = (await service.saveImageResource(
        document: doc,
        fileName: 'keep.png',
        bytes: img1,
      ))!;
      final link2 = (await service.saveImageResource(
        document: doc,
        fileName: 'drop.png',
        bytes: img2,
      ))!;
      expect(await store.listFiles('blobs'), hasLength(2));

      final deleted = await service.cleanupUnreferencedImages(
        doc,
        pendingContent: '# 草稿\n![keep]($link1)',
      );
      expect(deleted, 1);
      expect(await store.listFiles('blobs'), hasLength(1));
      expect(await service.readLinkedResource(doc, link1), isNotNull);
      expect(await service.readLinkedResource(doc, link2), isNull);

      // 注入一个孤儿 blob 文件，sweepOrphanBlobs 仅删除孤儿而保留有效 blob
      await store.writeFiles({
        'blobs/deadbeef.webp': Uint8List.fromList([1, 2, 3]),
      });
      expect(await store.listFiles('blobs'), hasLength(2));
      final swept = await service.sweepOrphanBlobs();
      expect(swept, 1);
      expect(await store.listFiles('blobs'), hasLength(1));
    });

    test('数据库 v6 升级到 v7 保留历史资源且可正常读取', () async {
      final dbPath = await store.databasePath();
      final legacyDb = await openIndexDatabase(
        dbPath,
        OpenDatabaseOptions(
          version: 6,
          onCreate: (db, _) async {
            await db.execute('''
              CREATE TABLE folders (
                id TEXT PRIMARY KEY,
                category TEXT NOT NULL,
                name TEXT NOT NULL,
                single INTEGER NOT NULL,
                marker TEXT NOT NULL,
                relative_path TEXT NOT NULL UNIQUE,
                entry_count INTEGER NOT NULL DEFAULT 0,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                parent_id TEXT,
                logical_path TEXT NOT NULL DEFAULT ''
              )
            ''');
            await db.execute('''
              CREATE TABLE documents (
                id TEXT PRIMARY KEY,
                folder_id TEXT NOT NULL,
                name TEXT NOT NULL,
                kind TEXT NOT NULL,
                relative_path TEXT NOT NULL UNIQUE,
                logical_path TEXT NOT NULL,
                is_primary INTEGER NOT NULL DEFAULT 0,
                content_hash TEXT NOT NULL,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                source_url TEXT,
                origin TEXT,
                edited_at INTEGER
              )
            ''');
            await db.execute('''
              CREATE TABLE resources (
                id TEXT PRIMARY KEY,
                folder_id TEXT NOT NULL,
                document_id TEXT,
                name TEXT NOT NULL,
                mime_type TEXT NOT NULL,
                relative_path TEXT NOT NULL UNIQUE,
                content_hash TEXT NOT NULL,
                size_bytes INTEGER NOT NULL
              )
            ''');
            final now = DateTime(2026).millisecondsSinceEpoch;
            await db.insert('folders', {
              'id': 'f-old',
              'category': 'markdown',
              'name': '旧笔记',
              'single': 1,
              'marker': 'imported',
              'relative_path': 'markdown/f-old',
              'entry_count': 2,
              'created_at': now,
              'updated_at': now,
            });
            await db.insert('documents', {
              'id': 'd-old',
              'folder_id': 'f-old',
              'name': '旧笔记',
              'kind': 'markdown',
              'relative_path': 'markdown/f-old/note.md',
              'logical_path': 'note.md',
              'is_primary': 1,
              'content_hash': 'abc',
              'created_at': now,
              'updated_at': now,
            });
            await db.insert('resources', {
              'id': 'r-old',
              'folder_id': 'f-old',
              'document_id': 'd-old',
              'name': 'old.png',
              'mime_type': 'image/png',
              'relative_path': 'markdown/f-old/images/old.png',
              'content_hash': 'xyz',
              'size_bytes': 4,
            });
          },
        ),
      );
      await legacyDb.close();

      await store.writeFiles({
        'markdown/f-old/note.md': Uint8List.fromList(
          utf8.encode('# 旧笔记\n![](images/old.png)'),
        ),
        'markdown/f-old/images/old.png': Uint8List.fromList([1, 2, 3, 4]),
      });

      final migratedDb = MoyueIndexDatabase(dbPath);
      final row = await migratedDb.resourceByRelativePath(
        'markdown/f-old/images/old.png',
      );
      expect(row, isNotNull);
      expect(row!['blob_path'], isNull);
      await migratedDb.close();

      final docs = await service.loadDocuments();
      expect(docs.single.id, 'd-old');
      expect(
        await service.readLinkedResource(docs.single, 'images/old.png'),
        Uint8List.fromList([1, 2, 3, 4]),
      );
    });

    test('Moyue Format v2 拒绝 v1 旧包，支持包内去重、媒体 STORE 直存、空目录与时间戳保真且不二次压缩', () async {
      // 1. 明确拒绝 v1 旧版 .moyue
      final legacyV1 = _zipBytes({
        'meta.json': utf8.encode(
          jsonEncode({
            'format': 'moyue',
            'format_version': 1,
            'documents': [
              {'id': 'd1', 'path': 'note.md'},
            ],
          }),
        ),
        'note.md': utf8.encode('# 旧包'),
      });
      await expectLater(
        service.importFile('legacy.moyue', legacyV1),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('暂不支持此 .moyue 格式版本'),
          ),
        ),
      );

      // 2. 在用户文件夹中创建两篇共享同一图片的文档 + 一个空子目录
      await service.createFolder('知识库');
      final rootFolder = (await service.loadFolders()).single;
      await service.createSubfolder(
        rootFolder: rootFolder,
        parentPath: '',
        name: '空目录',
      );
      await service.createSubfolder(
        rootFolder: rootFolder,
        parentPath: '空目录',
        name: '子目录',
      );
      var doc1 = await service.importIntoFolder(
        folder: rootFolder,
        fileName: '一.md',
        bytes: Uint8List.fromList(utf8.encode('# 一')),
      );
      var doc2 = await service.importIntoFolder(
        folder: rootFolder,
        fileName: '二.md',
        bytes: Uint8List.fromList(utf8.encode('# 二')),
      );
      final sharedPhoto = _fakeLargePng(77);
      final link1 = (await service.saveImageResource(
        document: doc1,
        fileName: 'shared.png',
        bytes: sharedPhoto,
      ))!;
      final link2 = (await service.saveImageResource(
        document: doc2,
        fileName: 'shared_copy.png',
        bytes: sharedPhoto,
      ))!;
      doc1 = await service.saveMarkdown(
        title: doc1.title,
        content: '# 一\n\n![]($link1)',
        existing: doc1,
      );
      doc2 = await service.saveMarkdown(
        title: doc2.title,
        content: '# 二\n\n![]($link2)',
        existing: doc2,
      );

      // 3. 导出为 .moyue v2，验证包内去重 + 分级压缩（文本 Deflate，媒体 STORE）
      final exported = await service.exportMoyueFolder(rootFolder.id);
      final zipDir = ZipDirectory()..read(InputMemoryStream(exported.bytes!));
      final headersByName = {
        for (final h in zipDir.fileHeaders) h.filename: h,
      };
      final blobHeaders = headersByName.entries
          .where((e) => e.key.startsWith('blobs/'))
          .toList();
      expect(blobHeaders, hasLength(1));
      expect(
        blobHeaders.single.value.file!.compressionMethod,
        CompressionType.none,
      );
      expect(
        headersByName['meta.json']!.file!.compressionMethod,
        CompressionType.deflate,
      );
      expect(
        headersByName['docs/d1.md']!.file!.compressionMethod,
        CompressionType.deflate,
      );

      final decodedZip = ZipDecoder().decodeBytes(exported.bytes!);
      final metaJson =
          jsonDecode(
                utf8.decode(
                  decodedZip.files
                      .singleWhere((f) => f.name == 'meta.json')
                      .readBytes()!,
                ),
              )
              as Map<String, Object?>;
      expect(metaJson['format_version'], 2);
      expect(
        (metaJson['folders'] as List),
        containsAll(['空目录', '空目录/子目录']),
      );
      expect((metaJson['blobs'] as Map), hasLength(1));
      expect((metaJson['resources'] as List), hasLength(2));

      // 4. 导入到全新的空白设备，验证：
      //    - optimized: true 跳过二次压缩（压缩器调用次数 == 0）
      //    - 嵌套空目录、文档创建/编辑时间均完整保留
      final freshTemp = await Directory.systemTemp.createTemp('moyue_v2_fresh_');
      final freshStore = MemoryPackageStore(freshTemp);
      var recompressCalls = 0;
      final freshService = DocumentPackageService(
        store: freshStore,
        imageCompressor: ImageCompressionService(
          compressor: ({
            required Uint8List bytes,
            required int quality,
            required int maxDimension,
          }) async {
            recompressCalls++;
            return _fakeWebpBytes(quality, bytes[8]);
          },
        ),
      );
      addTearDown(() async {
        await freshService.close();
        if (await freshTemp.exists()) await freshTemp.delete(recursive: true);
      });

      final importedPrimary = await freshService.importFile(
        exported.fileName,
        exported.bytes!,
      );
      expect(recompressCalls, 0);
      expect(await freshStore.listFiles('blobs'), hasLength(1));
      expect(
        await freshService.readLinkedResource(importedPrimary, link1),
        _fakeWebpBytes(75, sharedPhoto[8]),
      );
      final freshFolders = await freshService.loadFolders();
      expect(freshFolders, hasLength(1));
      expect(
        freshFolders.single.subfolderPaths,
        containsAll(['空目录', '空目录/子目录']),
      );
      expect(
        importedPrimary.createdAt?.millisecondsSinceEpoch,
        doc1.createdAt?.millisecondsSinceEpoch,
      );
      expect(
        importedPrimary.editedAt?.millisecondsSinceEpoch,
        doc1.editedAt?.millisecondsSinceEpoch,
      );
    });

    test('原图档导出标记 optimized=false，导入压缩端只压缩一次，再导再导不再二次压缩', () async {
      // 设备 A：不压缩（原图）
      final tempA = await Directory.systemTemp.createTemp('moyue_orig_a_');
      final storeA = MemoryPackageStore(tempA);
      final compressorA = ImageCompressionService(
        compressor: ({
          required Uint8List bytes,
          required int quality,
          required int maxDimension,
        }) async => _fakeWebpBytes(quality, bytes[8]),
      )..updatePreset(MoyueImageCompressionPreset.original);
      final serviceA = DocumentPackageService(
        store: storeA,
        imageCompressor: compressorA,
      );
      addTearDown(() async {
        await serviceA.close();
        if (await tempA.exists()) await tempA.delete(recursive: true);
      });

      final rawPhoto = _fakeLargePng(55);
      final docA = await serviceA.saveMarkdown(title: '原图笔记', content: '# 原图');
      final linkA = (await serviceA.saveImageResource(
        document: docA,
        fileName: 'camera.png',
        bytes: rawPhoto,
      ))!;
      expect(linkA.endsWith('.png'), isTrue);

      final exportedFromA = await serviceA.exportMoyue(docA);
      final metaA =
          jsonDecode(
                utf8.decode(
                  ZipDecoder()
                      .decodeBytes(exportedFromA.bytes!)
                      .files
                      .singleWhere((f) => f.name == 'meta.json')
                      .readBytes()!,
                ),
              )
              as Map<String, Object?>;
      final blobMetaA = (metaA['blobs'] as Map).values.single as Map;
      expect(blobMetaA['optimized'], isFalse);
      expect(blobMetaA.containsKey('compression_quality'), isFalse);

      // 设备 B：开启均衡（75%）导入设备 A 的原图包 -> 正常压缩 1 次并打上标记
      final tempB = await Directory.systemTemp.createTemp('moyue_bal_b_');
      final storeB = MemoryPackageStore(tempB);
      var compressCallsB = 0;
      final serviceB = DocumentPackageService(
        store: storeB,
        imageCompressor: ImageCompressionService(
          compressor: ({
            required Uint8List bytes,
            required int quality,
            required int maxDimension,
          }) async {
            compressCallsB++;
            return _fakeWebpBytes(quality, bytes[8]);
          },
        ),
      );
      addTearDown(() async {
        await serviceB.close();
        if (await tempB.exists()) await tempB.delete(recursive: true);
      });

      final importedOnB = await serviceB.importFile(
        exportedFromA.fileName,
        exportedFromA.bytes!,
      );
      expect(compressCallsB, 1);
      expect(
        await serviceB.readLinkedResource(importedOnB, linkA),
        _fakeWebpBytes(75, rawPhoto[8]),
      );

      // 设备 B 再次导出 -> 此时标记 optimized=true, compression_quality=75
      final exportedFromB = await serviceB.exportMoyue(importedOnB);
      final metaB =
          jsonDecode(
                utf8.decode(
                  ZipDecoder()
                      .decodeBytes(exportedFromB.bytes!)
                      .files
                      .singleWhere((f) => f.name == 'meta.json')
                      .readBytes()!,
                ),
              )
              as Map<String, Object?>;
      final blobMetaB = (metaB['blobs'] as Map).values.single as Map;
      expect(blobMetaB['optimized'], isTrue);
      expect(blobMetaB['compression_quality'], 75);

      // 设备 C（省空间 60%）导入设备 B 的已压缩包 -> 跳过二次压缩，调用次数为 0
      final tempC = await Directory.systemTemp.createTemp('moyue_cmp_c_');
      final storeC = MemoryPackageStore(tempC);
      var compressCallsC = 0;
      final compressorC = ImageCompressionService(
        compressor: ({
          required Uint8List bytes,
          required int quality,
          required int maxDimension,
        }) async {
          compressCallsC++;
          return _fakeWebpBytes(quality, bytes[8]);
        },
      )..updatePreset(MoyueImageCompressionPreset.compact);
      final serviceC = DocumentPackageService(
        store: storeC,
        imageCompressor: compressorC,
      );
      addTearDown(() async {
        await serviceC.close();
        if (await tempC.exists()) await tempC.delete(recursive: true);
      });

      final importedOnC = await serviceC.importFile(
        exportedFromB.fileName,
        exportedFromB.bytes!,
      );
      expect(compressCallsC, 0);
      expect(
        await serviceC.readLinkedResource(importedOnC, linkA),
        _fakeWebpBytes(75, rawPhoto[8]),
      );
    });
  });
}
