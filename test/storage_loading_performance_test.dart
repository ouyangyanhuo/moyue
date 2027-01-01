import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/features/editor/document_editor_page.dart';
import 'package:moyue_application/features/library/library_page.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/models/library_folder.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/document_package_service.dart';
import 'package:moyue_application/services/rss_image_batch.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/services/storage/storage_backend_base.dart';
import 'package:moyue_application/services/system_share_service.dart';
import 'package:moyue_application/widgets/document_content_loader.dart';
import 'package:share_plus/share_plus.dart';

ReadingDocument _document() => ReadingDocument(
  id: 'doc',
  title: '标题',
  content: '正文',
  kind: DocumentKind.markdown,
  updatedAt: DateTime(2026),
  folderId: 'folder',
  relativePath: 'markdown/folder/doc.md',
);

class _Packages extends DocumentPackageService {
  int listReads = 0;
  int moveCount = 0;

  @override
  Future<ReadingDocument> moveDocument({
    required ReadingDocument document,
    required LibraryFolder target,
    String? targetLogicalPath,
    bool preserveSourceFolder = false,
  }) async {
    if (++moveCount == 2) throw StateError('disk full');
    return document;
  }
  int folderReads = 0;
  int cleanups = 0;
  final saved = <String>[];
  Completer<void>? saveGate;
  bool failSave = false;
  ReadingDocument document = _document();
  final feeds = <String, String>{};

  @override
  Future<FeedSource> saveFeed(FeedSource source, String xml) async {
    feeds[source.id] = xml;
    return source;
  }

  @override
  Future<void> deleteFeed(FeedSource source) async {
    feeds.remove(source.id);
  }

  @override
  Future<List<ReadingDocument>> loadDocuments() async {
    listReads++;
    return [document.metadata];
  }

  @override
  Future<List<LibraryFolder>> loadFolders() async {
    folderReads++;
    return [];
  }

  @override
  Future<ReadingDocument> saveMarkdown({
    required String title,
    required String content,
    ReadingDocument? existing,
    bool background = false,
    Map<String, Uint8List> attachedImages = const {},
    RssImageBatch? stagedImages,
    bool cleanupUnusedImages = false,
    bool compressAttachedImages = true,
    Map<String, int?> attachedImageCompressionQualities = const {},
  }) async {
    saved.add(content);
    if (failSave) throw StateError('private disk path');
    await saveGate?.future;
    document = document.copyWith(
      title: title,
      content: content,
      updatedAt: DateTime(2026, 9, 27),
    );
    return document;
  }

  @override
  Future<int> cleanupUnreferencedImages(
    ReadingDocument document, {
    String? pendingContent,
  }) async {
    cleanups++;
    return 0;
  }
}

class _Backend implements MoyueStorageBackend {
  @override
  Future<List<ReadingDocument>> loadDocuments() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DelayedPackages extends _Packages {
  final documents = Completer<List<ReadingDocument>>();
  final folders = Completer<List<LibraryFolder>>();

  @override
  Future<List<ReadingDocument>> loadDocuments() =>
      ++listReads == 1 ? documents.future : Future.value([document.metadata]);

  @override
  Future<List<LibraryFolder>> loadFolders() =>
      ++folderReads == 1 ? folders.future : Future.value([]);

  @override
  Future<void> createFolder(String name) async {}
}

void main() {
  test('书库增量索引只更新受影响的位置，切换快照后丢弃旧位置', () {
    final index = LibraryRowIndex<String>((row) => row[0]);
    var rows = ['a1', 'b2', 'c3', 'd4'];
    int compare(String a, String b) => a[1].compareTo(b[1]);
    rows = index.update(rows, 'c', (_) => 'c0', compare);
    expect(rows, ['c0', 'a1', 'b2', 'd4']);
    rows = index.update(rows, 'a', (_) => 'a5', compare);
    expect(rows, ['c0', 'b2', 'd4', 'a5']);
    expect(index.update(rows, 'x', (_) => 'x1', compare), same(rows));
    rows = index.update(['a1', 'c3'], 'c', (_) => 'c0', compare);
    expect(rows, ['c0', 'a1']);
  });

  test('自动保存更新单行并保留手动排序，未排序项按时间置顶', () {
    final original = [
      for (int i = 0; i < 4; i++)
        ReadingDocument(
          id: '$i',
          title: '$i',
          content: '',
          kind: DocumentKind.markdown,
          updatedAt: DateTime(2026, 1, 4 - i),
          sortOrder: i < 2 ? null : i,
        ),
    ];
    final folder = LibraryFolder(
      id: 'folder', name: '资料', documents: original, updatedAt: DateTime(2026),
    );
    final edited = folder.updateDocument(
      original.last.copyWith(updatedAt: DateTime(2027)),
    );
    expect(edited.documents.last.id, '3');
    final next = edited.updateDocument(
      original[1].copyWith(updatedAt: DateTime(2027)),
    );
    expect(next.documents.map((item) => item.id), ['1', '0', '2', '3']);
    expect(original.first.id, '0');
  });

  test('批量移动中途失败仅刷新一次并报告已移动与剩余数量', () async {
    final packages = _Packages();
    final storage = MoyueStorageService.forTesting(
      backend: _Backend(),
      packages: packages,
    );
    addTearDown(storage.dispose);
    var changes = 0;
    storage.addListener(() => changes++);
    await storage.loadDocuments();
    await expectLater(
      storage.moveLibraryItems(
        documents: List.generate(3, (_) => _document()),
        folders: const [],
        target: LibraryFolder(
          id: 'dest', name: '目标', documents: const [], updatedAt: DateTime(2026),
        ),
      ),
      throwsA(isA<PartialMoveFailure>()
          .having((e) => e.completed, 'completed', 1)
          .having((e) => e.remaining, 'remaining', 2)),
    );
    expect(changes, 1);
    expect(packages.moveCount, 2);
    await storage.loadDocuments();
    expect(packages.listReads, 2);
  });

  test('RSS 增删保留其它来源的 XML 和书库索引快照', () async {
    final packages = _Packages()..feeds['old'] = '<rss>旧缓存</rss>';
    final storage = MoyueStorageService.forTesting(
      backend: _Backend(),
      packages: packages,
    );
    addTearDown(storage.dispose);
    var libraryChanges = 0;
    storage.addListener(() => libraryChanges++);
    final documents = storage.loadDocuments();
    final folders = storage.loadFolders();
    await Future.wait([documents, folders]);
    final source = FeedSource(
      id: 'new',
      title: '新订阅',
      url: Uri.parse('https://example.com/rss'),
    );
    await storage.addFeed(source);
    expect(packages.feeds, {'old': '<rss>旧缓存</rss>', 'new': ''});
    await storage.deleteFeed(source);
    expect(packages.feeds, {'old': '<rss>旧缓存</rss>'});
    expect(storage.loadDocuments(), same(documents));
    expect(storage.loadFolders(), same(folders));
    expect(libraryChanges, 0);
  });

  testWidgets('书库读取失败保留旧列表并提供重试', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    var retried = false;
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: Scaffold(
            body: LibraryPage(
              documents: [_document()],
              loading: false,
              loadFailed: true,
              onRetry: () => retried = true,
            ),
          ),
        ),
      ),
    );
    expect(find.text('无法读取书库。'), findsOneWidget);
    expect(find.text('标题'), findsOneWidget);
    await tester.tap(find.text('重试'));
    expect(retried, isTrue);
  });
  testWidgets('自动保存失败保留正文并可重试', (tester) async {
    final packages = _Packages()..failSave = true;
    final storage = MoyueStorageService.forTesting(
      backend: _Backend(),
      packages: packages,
    );
    final display = MoyueDisplayPreferences();
    addTearDown(storage.dispose);
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: DocumentEditorPage(
            document: packages.document,
            storage: storage,
          ),
        ),
      ),
    );
    final body = tester
        .widget<TextField>(find.byType(TextField).last)
        .controller!;
    body.text = '未保存的正文';
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(body.text, '未保存的正文');
    expect(find.text('保存失败，修改仍在编辑器中。'), findsOneWidget);
    expect(find.textContaining('private disk path'), findsNothing);
    packages.failSave = false;
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(packages.document.content, body.text);
    expect(find.text('已自动保存'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  test(
    'expired index read failures cannot evict a newer successful read',
    () async {
      final packages = _DelayedPackages();
      final storage = MoyueStorageService.forTesting(
        backend: _Backend(),
        packages: packages,
      );
      final staleDocuments = expectLater(
        storage.loadDocuments(),
        throwsStateError,
      );
      final staleFolders = expectLater(storage.loadFolders(), throwsStateError);
      await storage.createFolder('new');
      final documents = storage.loadDocuments();
      final folders = storage.loadFolders();
      await documents;
      await folders;
      packages.documents.completeError(StateError('old read'));
      packages.folders.completeError(StateError('old read'));
      await Future.wait([staleDocuments, staleFolders]);
      expect(storage.loadDocuments(), same(documents));
      expect(storage.loadFolders(), same(folders));
    },
  );
  testWidgets('旧文档元数据打开和分享时读取完整中文正文，缺失文件不挂载编辑器', (tester) async {
    final root = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('moyue-lazy-open-'),
    ))!;
    addTearDown(() => root.delete(recursive: true));
    final file = File('${root.path}/中文.md');
    const content = '# 中文标题\n\n完整正文，不是空白文件。';
    await tester.runAsync(() => file.writeAsString(content));
    final entry = ReadingDocument(
      id: file.path,
      title: '中文',
      content: '',
      contentLoaded: false,
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
      filePath: file.path,
    );
    // Wait for the actual read in real time. A fixed delay can expire before
    // the file handle closes, leaving pumpAndSettle spinning in fake time.
    Future<ReadingDocument> pendingRead() => tester
        .widget<FutureBuilder<ReadingDocument>>(
          find.byType(FutureBuilder<ReadingDocument>),
        )
        .future!
        .timeout(const Duration(seconds: 5));

    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: DocumentContentLoader(
            document: entry,
            builder: (loaded) => Scaffold(body: Text(loaded.content)),
          ),
        ),
      );
      await pendingRead();
    });
    await tester.pumpAndSettle();
    expect(find.text(content), findsOneWidget);
    final context = tester.element(find.text(content));
    final sharedBodies = <String>[];
    SystemShareService.debugShareOverride = (params) async {
      sharedBodies.add(utf8.decode(await params.files!.single.readAsBytes()));
      return const ShareResult('test', ShareResultStatus.success);
    };
    addTearDown(() => SystemShareService.debugShareOverride = null);
    await tester.runAsync(() async {
      await SystemShareService.shareDocument(context, entry);
      if (!context.mounted) return;
      await SystemShareService.shareSelection(context, documents: [entry]);
    });
    expect(sharedBodies, [content, content]);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(file.delete);
    var built = false;
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: DocumentContentLoader(
            document: entry,
            builder: (_) {
              built = true;
              return const SizedBox();
            },
          ),
        ),
      );
      await expectLater(pendingRead(), throwsA(isA<Exception>()));
    });
    await tester.pumpAndSettle();
    expect(built, isFalse);
    expect(find.text('无法读取文档，请确认文件存在后重试。'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('索引请求合并，保存通知提供精确文档且不主动重新读取索引', () async {
    final packages = _Packages();
    final service = MoyueStorageService.forTesting(
      backend: _Backend(),
      packages: packages,
    );
    addTearDown(service.dispose);
    await Future.wait([
      service.loadDocuments(),
      service.loadDocuments(),
      service.loadFolders(),
      service.loadFolders(),
    ]);
    expect(packages.listReads, 1);
    expect(packages.folderReads, 1);
    ReadingDocument? change;
    service.addListener(() => change = service.changedDocument);
    await service.saveDocument(
      title: '新标题',
      content: '新正文',
      kind: DocumentKind.markdown,
      existingDocument: packages.document,
    );
    expect(change?.content, '新正文');
    expect(change?.id, 'doc');
    expect(service.changedDocument, isNull);
    expect(packages.listReads, 1);
    expect(packages.folderReads, 1);
    expect((await service.loadDocuments()).single.title, '新标题');
    expect(packages.listReads, 2);
  });

  test('空正文和未加载正文有不同状态，文件夹仅替换目标索引', () {
    final loaded = _document().copyWith(content: '');
    expect(loaded.contentLoaded, isTrue);
    expect(loaded.metadata.contentLoaded, isFalse);
    final folder = LibraryFolder(
      id: 'folder',
      name: '目录',
      documents: [_document()],
      updatedAt: DateTime(2026),
    );
    final next = folder.updateDocument(_document().copyWith(title: '重命名'));
    expect(next.documents.single.title, '重命名');
    expect(next.documents.single.contentLoaded, isFalse);
    expect(folder.documents.single.title, '标题');
  });

  testWidgets('编辑器光标和选区不保存；写入期间的新输入保留并再次保存', (tester) async {
    const channel = MethodChannel('com.moyue.application/system');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => false,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final packages = _Packages();
    final service = MoyueStorageService.forTesting(
      backend: _Backend(),
      packages: packages,
    );
    final display = MoyueDisplayPreferences();
    addTearDown(service.dispose);
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          home: DocumentEditorPage(
            document: packages.document,
            storage: service,
          ),
        ),
      ),
    );
    await tester.pump();
    final body = tester
        .widget<TextField>(find.byType(TextField).last)
        .controller!;
    body.selection = const TextSelection(baseOffset: 0, extentOffset: 1);
    await tester.pump(const Duration(seconds: 2));
    expect(packages.saved, isEmpty);
    final gate = Completer<void>();
    packages.saveGate = gate;
    body.text = '第一次编辑';
    await tester.pump(const Duration(milliseconds: 950));
    expect(packages.saved, ['第一次编辑']);
    body.text = '保存期间继续编辑';
    gate.complete();
    await tester.pump();
    packages.saveGate = null;
    await tester.pump(const Duration(milliseconds: 950));
    await tester.pump();
    expect(packages.saved, ['第一次编辑', '保存期间继续编辑']);
    expect(packages.cleanups, 0);
    body.selection = const TextSelection.collapsed(offset: 0);
    await tester.pump(const Duration(seconds: 2));
    expect(packages.saved, hasLength(2));
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });
}
