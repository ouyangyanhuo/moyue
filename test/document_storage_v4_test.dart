import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/database/moyue_index_database.dart';
import 'package:moyue_application/services/document_package_service.dart';
import 'package:moyue_application/services/storage/package_file_store_base.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _IndexedMemoryStore implements PackageFileStore {
  _IndexedMemoryStore(this.root);

  final Directory root;
  final Map<String, Uint8List> files = {};
  final List<String> reads = [];

  @override
  Future<String> databasePath() async => p.join(root.path, 'index.db');

  @override
  Future<void> createFolder(String relativePath) async {
    files['$relativePath/'] = Uint8List(0);
  }

  @override
  Future<void> writeFiles(Map<String, Uint8List> newFiles) async {
    files.addAll(newFiles);
  }

  @override
  Future<Uint8List> readBytes(String relativePath) async {
    reads.add(relativePath);
    final bytes = files[relativePath];
    if (bytes == null) throw StateError('missing $relativePath');
    return bytes;
  }

  @override
  Future<String> readText(String relativePath) async =>
      utf8.decode(await readBytes(relativePath));

  @override
  Future<bool> exists(String relativePath) async =>
      files.containsKey(relativePath);

  @override
  Future<void> deleteFile(String relativePath) async {
    files.remove(relativePath);
  }

  @override
  Future<void> deleteFolder(String relativePath) async {
    files.removeWhere(
      (path, _) => path == relativePath || path.startsWith('$relativePath/'),
    );
  }

  @override
  Future<List<String>> listFiles(String relativeDir) async {
    final prefix = '$relativeDir/';
    return files.keys
        .where((path) => path.startsWith(prefix))
        .where((path) => !path.substring(prefix.length).contains('/'))
        .toList(growable: false);
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    sqflite.databaseFactory = databaseFactoryFfi;
  });

  test('记录创建、导入和实际正文编辑，移动和原样保存保留历史', () async {
    final root = await Directory.systemTemp.createTemp('moyue-activity-');
    final service = DocumentPackageService(store: _IndexedMemoryStore(root));
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });
    final created = await service.saveMarkdown(title: '新建', content: '初稿');
    final imported = await service.importFile('旧文.md', utf8.encode('外部正文'));
    expect(created.origin, DocumentOrigin.created);
    expect(imported.origin, DocumentOrigin.imported);
    expect(created.editedAt, isNull);
    expect(imported.editedAt, isNull);

    final edited = await service.saveMarkdown(title: '新建', content: '修改正文', existing: created);
    final renamed = await service.saveMarkdown(title: '改名', content: '修改正文', existing: edited);
    expect(edited.editedAt, isNotNull);
    expect(renamed.editedAt?.millisecondsSinceEpoch, edited.editedAt?.millisecondsSinceEpoch);

    await service.createFolder('目标');
    final folder = (await service.loadFolders(includeContent: false)).single;
    await service.moveDocument(document: renamed, target: folder);
    await service.moveDocument(document: imported, target: folder);
    final moved = (await service.loadFolders(includeContent: false)).single.documents;
    final movedEdited = moved.singleWhere((document) => document.id == created.id);
    final movedImported = moved.singleWhere((document) => document.id == imported.id);
    expect(movedEdited.origin, DocumentOrigin.created);
    expect(movedEdited.createdAt?.millisecondsSinceEpoch, created.createdAt?.millisecondsSinceEpoch);
    expect(movedEdited.editedAt?.millisecondsSinceEpoch, edited.editedAt?.millisecondsSinceEpoch);
    expect(movedImported.origin, DocumentOrigin.imported);
    expect(movedImported.editedAt, isNull);
  });

  test('v5 文档升级后保留加入时间，首次实际编辑才记录修改时间', () async {
    final root = await Directory.systemTemp.createTemp('moyue-activity-v5-');
    final store = _IndexedMemoryStore(root);
    final service = DocumentPackageService(store: store);
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });
    final original = await service.saveMarkdown(title: '旧文档', content: '正文');
    await service.close();
    final v5 = await databaseFactoryFfi.openDatabase(await store.databasePath());
    try {
      await v5.execute('ALTER TABLE documents DROP COLUMN origin');
      await v5.execute('ALTER TABLE documents DROP COLUMN edited_at');
      await v5.setVersion(5);
    } finally {
      await v5.close();
    }

    final migrated = (await service.loadDocuments()).single;
    expect(migrated.id, original.id);
    expect(migrated.createdAt?.millisecondsSinceEpoch, original.createdAt?.millisecondsSinceEpoch);
    expect(migrated.origin, isNull);
    expect(migrated.editedAt, isNull);
    final edited = await service.saveMarkdown(
      title: migrated.title,
      content: '实际修改',
      existing: migrated,
    );
    expect(edited.editedAt, isNotNull);
    expect(edited.origin, isNull);
  });

  test('大篇幅 Markdown 新建和更新保存相同的字节和索引哈希', () async {
    final root = await Directory.systemTemp.createTemp('moyue-large-save-');
    final store = _IndexedMemoryStore(root);
    final service = DocumentPackageService(store: store);
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });
    final initial = '正文 😀\n' * 12000;
    final created = await service.saveMarkdown(title: '长文', content: initial);
    final revised = '$initial\n# 更新';
    final updated = await service.saveMarkdown(
      title: '编辑后的长文',
      content: revised,
      existing: created,
    );
    final bytes = utf8.encode(revised);
    final index = await service.index;
    final row = await index.packageDocument(updated.folderId!, updated.id);
    expect(created.content, initial);
    expect(updated.id, created.id);
    expect(updated.content, revised);
    expect(store.files[updated.relativePath], bytes);
    expect(row?['content_hash'], sha256.convert(bytes).toString());
  });

  test('列表只读取索引，正文按需加载；元数据移动仍携带引用图片', () async {
    final root = await Directory.systemTemp.createTemp('moyue-lazy-index-');
    final store = _IndexedMemoryStore(root);
    final service = DocumentPackageService(store: store);
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });
    final standalone = await service.importFile(
      '一.md',
      Uint8List.fromList(utf8.encode('正文一')),
    );
    await service.createFolder('目标');
    final target = (await service.loadFolders(includeContent: false)).single;
    final nested = await service.importIntoFolder(
      folder: target,
      fileName: '二.md',
      bytes: Uint8List.fromList(utf8.encode('![图片](images/test.png)')),
    );
    store.files['${p.posix.dirname(nested.relativePath!)}/images/test.png'] =
        Uint8List.fromList([1, 2, 3]);
    store.reads.clear();
    final documents = await service.loadDocuments(includeContent: false);
    final folders = await service.loadFolders(includeContent: false);
    expect(store.reads, isEmpty);
    expect(documents.single.contentLoaded, isFalse);
    expect(folders.single.documents.single.contentLoaded, isFalse);
    final loaded = await service.readDocument(documents.single);
    expect(loaded.content, '正文一');
    expect(loaded.contentLoaded, isTrue);
    expect(store.reads, [standalone.relativePath]);
    await service.readDocument(loaded);
    expect(store.reads, hasLength(1));
    final moved = await service.moveDocumentToLibrary(
      folders.single.documents.single,
    );
    expect(moved.content, '![图片](images/test.png)');
    expect(await service.readLinkedResource(moved, 'images/test.png'), [
      1,
      2,
      3,
    ]);
  });

  test('清理图片只读取同目录文档，不读取其它文件夹正文', () async {
    final root = await Directory.systemTemp.createTemp('moyue-cleanup-index-');
    final store = _IndexedMemoryStore(root);
    final service = DocumentPackageService(store: store);
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });
    final first = await service.importFile(
      'first.md',
      Uint8List.fromList(utf8.encode('![keep](images/keep.png)')),
    );
    await service.importFile(
      'unrelated.md',
      Uint8List.fromList(utf8.encode('其它正文')),
    );
    final dir = p.posix.dirname(first.relativePath!);
    store.files['$dir/images/keep.png'] = Uint8List.fromList([1]);
    store.files['$dir/images/delete.png'] = Uint8List.fromList([2]);
    store.reads.clear();
    expect(await service.cleanupUnreferencedImages(first), 1);
    expect(store.reads, [first.relativePath]);
    expect(store.files.containsKey('$dir/images/keep.png'), isTrue);
  });

  test('缺失附件的 moyue、zip 和单文档仍可导入，资源返回空值', () async {
    final root = await Directory.systemTemp.createTemp(
      'moyue-missing-resource-',
    );
    final service = DocumentPackageService(store: _IndexedMemoryStore(root));
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });
    final meta = <String, Object?>{
      'format': 'moyue',
      'format_version': 2,
      'primary_document_id': 'd1',
      'documents': [
        {
          'id': 'd1',
          'archive_path': 'docs/d1.md',
          'logical_path': 'note.md',
          'kind': 'markdown',
        },
      ],
      'blobs': {
        'missinghash': {
          'archive_path': 'blobs/missinghash.png',
          'mime_type': 'image/png',
          'size': 0,
          'optimized': true,
        },
      },
      'resources': [
        {'path': 'gone.png', 'document_id': 'd1', 'blob': 'missinghash'},
      ],
    };
    final archive = Archive()
      ..addFile(ArchiveFile.string('docs/d1.md', '正文\n\n![缺失图片](gone.png)'))
      ..addFile(ArchiveFile.string('meta.json', jsonEncode(meta)));
    final imported = await service.importFile(
      'missing.moyue',
      Uint8List.fromList(ZipEncoder().encodeBytes(archive)),
    );
    expect(imported.content, contains('正文'));
    expect(await service.readLinkedResource(imported, 'gone.png'), isNull);
    expect(await service.readLinkedResource(imported, '%FF.png'), isNull);
    expect(
      await service.readLinkedResource(imported, '../../../private.png'),
      isNull,
    );
    final zip = Archive()
      ..addFile(ArchiveFile.string('note.md', '![图片](gone.png)'))
      ..addFile(
        ArchiveFile.string('other.html', '<p>正文</p><img src="gone.png">'),
      );
    final zipped = await service.importFile(
      'missing.zip',
      Uint8List.fromList(ZipEncoder().encodeBytes(zip)),
    );
    expect(await service.readLinkedResource(zipped, 'gone.png'), isNull);
    final single = await service.importFile(
      'single.md',
      Uint8List.fromList(utf8.encode('![图片](gone.png)')),
    );
    expect(await service.readLinkedResource(single, 'gone.png'), isNull);

    // Missing attachments do not relax archive path or document validation.
    meta['resources'] = [
      {'path': '../unsafe.png', 'document_id': 'd1', 'blob': 'missinghash'},
    ];
    final unsafe = Archive()
      ..addFile(ArchiveFile.string('docs/d1.md', '正文'))
      ..addFile(ArchiveFile.string('meta.json', jsonEncode(meta)));
    await expectLater(
      service.importFile(
        'unsafe.moyue',
        Uint8List.fromList(ZipEncoder().encodeBytes(unsafe)),
      ),
      throwsFormatException,
    );
  });

  test('同一文件夹允许同名文档，物理文件互不覆盖且 moyue 可逆', () async {
    final root = await Directory.systemTemp.createTemp('moyue-storage-v4-');
    final store = _IndexedMemoryStore(root);
    final service = DocumentPackageService(store: store);
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });

    await service.createFolder('来源');
    await service.createFolder('目标');
    var folders = await service.loadFolders();
    final source = folders.singleWhere((folder) => folder.name == '来源');
    final target = folders.singleWhere((folder) => folder.name == '目标');

    var first = await service.importIntoFolder(
      folder: source,
      fileName: '同名.md',
      bytes: Uint8List.fromList(utf8.encode('# 第一份')),
    );
    final second = await service.importIntoFolder(
      folder: source,
      fileName: '同名.md',
      bytes: Uint8List.fromList(utf8.encode('# 第二份')),
    );
    final imageLink = await service.saveImageResource(
      document: first,
      fileName: '插图.png',
      bytes: Uint8List.fromList([1, 3, 5, 7]),
    );
    first = await service.saveMarkdown(
      title: first.title,
      content: '# 第一份\n\n![]($imageLink)',
      existing: first,
    );

    expect(first.logicalPath, '同名.md');
    expect(second.logicalPath, '同名.md');
    expect(first.relativePath, isNot(second.relativePath));
    expect(
      store.files[first.relativePath],
      isNot(store.files[second.relativePath]),
    );

    final export = await service.exportMoyueFolder(source.id);
    final archive = ZipDecoder().decodeBytes(export.bytes);
    final metaFile = archive.files.singleWhere(
      (file) => file.name == 'meta.json',
    );
    final meta = jsonDecode(utf8.decode(metaFile.readBytes()!)) as Map;
    expect(meta['format_version'], 2);
    final documents = (meta['documents'] as List).cast<Map>();
    expect(documents.map((item) => item['logical_path']), everyElement('同名.md'));
    expect(documents.map((item) => item['archive_path']).toSet(), hasLength(2));

    final imported = await service.importFile(export.fileName, export.bytes);
    final importedRows = await (await service.index).packageDocuments(
      imported.folderId!,
    );
    expect(
      importedRows.map((row) => row['logical_path']),
      everyElement('同名.md'),
    );
    expect(
      importedRows.map((row) => row['relative_path']).toSet(),
      hasLength(2),
    );
    expect(
      await service.readLinkedResource(imported, imageLink!),
      Uint8List.fromList([1, 3, 5, 7]),
    );

    final moved = await service.moveDocument(document: first, target: target);
    expect(moved.folderId, target.id);
    expect(moved.logicalPath, '同名.md');
    folders = await service.loadFolders();
    expect(
      folders.singleWhere((folder) => folder.id == target.id).documents,
      contains(
        predicate(
          (document) => document is ReadingDocument && document.id == first.id,
        ),
      ),
    );

    final detached = await service.moveDocumentToLibrary(moved);
    expect(detached.folderId, isNot(target.id));
    expect(detached.logicalPath, '同名.md');
    expect(
      (await service.loadDocuments()).map((document) => document.id),
      contains(first.id),
    );
    expect(
      (await service.loadFolders())
          .singleWhere((folder) => folder.id == target.id)
          .documents
          .map((document) => document.id),
      isNot(contains(first.id)),
    );
    expect(
      await service.readLinkedResource(detached, imageLink),
      Uint8List.fromList([1, 3, 5, 7]),
    );
  });

  test('选中的逻辑子文件夹会单独导出完整 moyue 文档包', () async {
    final root = await Directory.systemTemp.createTemp(
      'moyue-export-subfolder-',
    );
    final store = _IndexedMemoryStore(root);
    final service = DocumentPackageService(store: store);
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });

    await service.createFolder('整本书');
    var folder = (await service.loadFolders()).single;
    var first = await service.importIntoFolder(
      folder: folder,
      fileName: '第一章.md',
      bytes: Uint8List.fromList(utf8.encode('# 第一章')),
      logicalDirectory: '上卷',
    );
    await service.importIntoFolder(
      folder: folder,
      fileName: '第二章.html',
      bytes: Uint8List.fromList(utf8.encode('<h1>第二章</h1>')),
      logicalDirectory: '上卷/章节',
    );
    await service.importIntoFolder(
      folder: folder,
      fileName: '附录.md',
      bytes: Uint8List.fromList(utf8.encode('# 附录')),
      logicalDirectory: '附录',
    );
    final imageLink = await service.saveImageResource(
      document: first,
      fileName: '插图.png',
      bytes: Uint8List.fromList([8, 6, 4, 2]),
    );
    first = await service.saveMarkdown(
      title: first.title,
      content: '# 第一章\n\n![]($imageLink)',
      existing: first,
    );
    folder = (await service.loadFolders()).single;

    final export = await service.exportMoyueSubfolder(folder.id, '上卷');
    expect(export.fileName, '上卷.moyue');
    final archive = ZipDecoder().decodeBytes(export.bytes);
    final metaFile = archive.files.singleWhere(
      (file) => file.name == 'meta.json',
    );
    final meta = jsonDecode(utf8.decode(metaFile.readBytes()!)) as Map;
    expect(meta['format_version'], 2);
    expect(meta['display_name'], '上卷');
    expect(meta['single'], isFalse);
    final documents = (meta['documents'] as List).cast<Map>();
    expect(documents.map((item) => item['logical_path']).toSet(), {
      '第一章.md',
      '章节/第二章.html',
    });
    expect(
      documents.map((item) => item['logical_path']),
      isNot(contains('附录/附录.md')),
    );
    final blobs = (meta['blobs'] as Map);
    expect(blobs, hasLength(1));
    final resources = (meta['resources'] as List).cast<Map>();
    expect(resources, isNotEmpty);
    final firstExportId = documents.singleWhere(
      (item) => item['logical_path'] == '第一章.md',
    )['id'];
    expect(resources.any((item) => item['document_id'] == firstExportId), isTrue);
  });

  test('v3 索引升级时为旧文档补齐逻辑路径', () async {
    final root = await Directory.systemTemp.createTemp('moyue-storage-v3-');
    final databasePath = p.join(root.path, 'index.db');
    final legacy = await sqflite.openDatabase(
      databasePath,
      version: 3,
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
            updated_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE documents (
            id TEXT PRIMARY KEY,
            folder_id TEXT NOT NULL REFERENCES folders(id) ON DELETE CASCADE,
            name TEXT NOT NULL,
            kind TEXT NOT NULL,
            relative_path TEXT NOT NULL UNIQUE,
            is_primary INTEGER NOT NULL DEFAULT 0,
            content_hash TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            source_url TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE resources (
            id TEXT PRIMARY KEY,
            folder_id TEXT NOT NULL REFERENCES folders(id) ON DELETE CASCADE,
            document_id TEXT REFERENCES documents(id) ON DELETE SET NULL,
            name TEXT NOT NULL,
            mime_type TEXT NOT NULL,
            relative_path TEXT NOT NULL UNIQUE,
            content_hash TEXT NOT NULL,
            size_bytes INTEGER NOT NULL
          )
        ''');
        final now = DateTime(2026).millisecondsSinceEpoch;
        await db.insert('folders', {
          'id': 'legacy-folder',
          'category': 'markdown',
          'name': '旧文档',
          'single': 1,
          'marker': 'imported',
          'relative_path': 'markdown/legacy-folder',
          'entry_count': 1,
          'created_at': now,
          'updated_at': now,
        });
        await db.insert('documents', {
          'id': 'legacy-document',
          'folder_id': 'legacy-folder',
          'name': '旧文档',
          'kind': 'markdown',
          'relative_path': 'markdown/legacy-folder/旧文档.md',
          'is_primary': 1,
          'content_hash': 'legacy',
          'created_at': now,
          'updated_at': now,
          'source_url': null,
        });
      },
    );
    await legacy.close();

    final index = MoyueIndexDatabase(databasePath);
    addTearDown(() async {
      await index.close();
      await root.delete(recursive: true);
    });
    final rows = await index.packageDocuments('legacy-folder');
    expect(rows.single['logical_path'], '旧文档.md');
  });

  test('空的嵌套文件夹会持久化，内部文档保留逻辑目录', () async {
    final root = await Directory.systemTemp.createTemp('moyue-storage-v5-');
    final store = _IndexedMemoryStore(root);
    var service = DocumentPackageService(store: store);
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });

    await service.createFolder('书库');
    var folder = (await service.loadFolders()).single;
    await service.createSubfolder(
      rootFolder: folder,
      parentPath: '',
      name: '第一卷',
    );
    await service.createSubfolder(
      rootFolder: folder,
      parentPath: '第一卷',
      name: '插图',
    );
    folder = (await service.loadFolders()).single;
    expect(folder.subfolderPaths, ['第一卷', '第一卷/插图']);

    final document = await service.importIntoFolder(
      folder: folder,
      fileName: '序章.md',
      bytes: Uint8List.fromList(utf8.encode('# 序章')),
      logicalDirectory: '第一卷',
    );
    expect(document.logicalPath, '第一卷/序章.md');

    await service.close();
    service = DocumentPackageService(store: store);
    folder = (await service.loadFolders()).single;
    expect(folder.subfolderPaths, ['第一卷', '第一卷/插图']);
    expect(folder.documents.single.logicalPath, '第一卷/序章.md');

    await service.deleteDocument(folder.documents.single);
    folder = (await service.loadFolders()).single;
    expect(folder.documents, isEmpty);
    expect(folder.subfolderPaths, ['第一卷', '第一卷/插图']);
  });

  test('删除子文件夹会递归删除文档和显式后代并保留同级目录', () async {
    final root = await Directory.systemTemp.createTemp('moyue-delete-subdir-');
    final store = _IndexedMemoryStore(root);
    final service = DocumentPackageService(store: store);
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });

    await service.createFolder('书库');
    var folder = (await service.loadFolders()).single;
    await service.createSubfolder(
      rootFolder: folder,
      parentPath: '',
      name: '待删除',
    );
    await service.createSubfolder(
      rootFolder: folder,
      parentPath: '待删除',
      name: '下级',
    );
    await service.createSubfolder(
      rootFolder: folder,
      parentPath: '',
      name: '保留',
    );
    folder = (await service.loadFolders()).single;
    await service.importIntoFolder(
      folder: folder,
      fileName: '第一篇.md',
      bytes: Uint8List.fromList(utf8.encode('# 第一篇')),
      logicalDirectory: '待删除',
    );
    await service.importIntoFolder(
      folder: folder,
      fileName: '第二篇.md',
      bytes: Uint8List.fromList(utf8.encode('# 第二篇')),
      logicalDirectory: '待删除/下级',
    );
    await service.importIntoFolder(
      folder: folder,
      fileName: '保留.md',
      bytes: Uint8List.fromList(utf8.encode('# 保留')),
      logicalDirectory: '保留',
    );
    folder = (await service.loadFolders()).single;

    await service.deleteSubfolder(rootFolder: folder, logicalPath: '待删除');

    folder = (await service.loadFolders()).single;
    expect(folder.subfolderPaths, ['保留']);
    expect(folder.documents.map((document) => document.logicalPath), [
      '保留/保留.md',
    ]);
    expect(store.files.keys.where((path) => path.contains('第一篇.md')), isEmpty);
    expect(store.files.keys.where((path) => path.contains('第二篇.md')), isEmpty);
  });

  test('同一根文件夹内移动整棵子目录会更新逻辑路径并拒绝移入后代', () async {
    final root = await Directory.systemTemp.createTemp('moyue-move-subdir-');
    final store = _IndexedMemoryStore(root);
    final service = DocumentPackageService(store: store);
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });

    await service.createFolder('书库');
    var folder = (await service.loadFolders()).single;
    await service.createSubfolder(
      rootFolder: folder,
      parentPath: '',
      name: '甲',
    );
    await service.createSubfolder(
      rootFolder: folder,
      parentPath: '甲',
      name: '下级',
    );
    await service.createSubfolder(
      rootFolder: folder,
      parentPath: '',
      name: '乙',
    );
    folder = (await service.loadFolders()).single;
    var document = await service.importIntoFolder(
      folder: folder,
      fileName: '正文.md',
      bytes: Uint8List.fromList(utf8.encode('# 正文')),
      logicalDirectory: '甲/下级',
    );
    final originalPhysicalPath = document.relativePath;
    final imageLink = await service.saveImageResource(
      document: document,
      fileName: '图.png',
      bytes: Uint8List.fromList([2, 4, 6, 8]),
    );
    document = await service.saveMarkdown(
      title: document.title,
      content: '# 正文\n\n![]($imageLink)',
      existing: document,
    );
    folder = (await service.loadFolders()).single;

    await expectLater(
      service.moveSubfolder(
        sourceRoot: folder,
        logicalPath: '甲',
        targetRoot: folder,
        targetParentPath: '甲/下级',
      ),
      throwsA(isA<FormatException>()),
    );

    final movedPath = await service.moveSubfolder(
      sourceRoot: folder,
      logicalPath: '甲',
      targetRoot: folder,
      targetParentPath: '乙',
    );
    expect(movedPath, '乙/甲');
    folder = (await service.loadFolders()).single;
    expect(folder.subfolderPaths, ['乙', '乙/甲', '乙/甲/下级']);
    final moved = folder.documents.single;
    expect(moved.logicalPath, '乙/甲/下级/正文.md');
    expect(moved.relativePath, originalPhysicalPath);
    expect(
      await service.readLinkedResource(moved, imageLink!),
      Uint8List.fromList([2, 4, 6, 8]),
    );
  });

  test('跨根移动子目录会保留空目录和图片资源并为同名目标自动改名', () async {
    final root = await Directory.systemTemp.createTemp(
      'moyue-move-subdir-cross-root-',
    );
    final store = _IndexedMemoryStore(root);
    final service = DocumentPackageService(store: store);
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });

    await service.createFolder('来源');
    await service.createFolder('目标');
    var folders = await service.loadFolders();
    var source = folders.singleWhere((folder) => folder.name == '来源');
    var target = folders.singleWhere((folder) => folder.name == '目标');
    await service.createSubfolder(
      rootFolder: source,
      parentPath: '',
      name: '章节',
    );
    await service.createSubfolder(
      rootFolder: source,
      parentPath: '章节',
      name: '空目录',
    );
    await service.createSubfolder(
      rootFolder: target,
      parentPath: '',
      name: '章节',
    );
    folders = await service.loadFolders();
    source = folders.singleWhere((folder) => folder.id == source.id);
    target = folders.singleWhere((folder) => folder.id == target.id);
    var document = await service.importIntoFolder(
      folder: source,
      fileName: '正文.md',
      bytes: Uint8List.fromList(utf8.encode('# 正文')),
      logicalDirectory: '章节',
    );
    final imageLink = await service.saveImageResource(
      document: document,
      fileName: '封面.png',
      bytes: Uint8List.fromList([1, 2, 3, 4]),
    );
    document = await service.saveMarkdown(
      title: document.title,
      content: '# 正文\n\n![]($imageLink)',
      existing: document,
    );

    final movedPath = await service.moveSubfolder(
      sourceRoot: source,
      logicalPath: '章节',
      targetRoot: target,
    );
    expect(movedPath, '章节 (2)');
    folders = await service.loadFolders();
    source = folders.singleWhere((folder) => folder.id == source.id);
    target = folders.singleWhere((folder) => folder.id == target.id);
    expect(source.documents, isEmpty);
    expect(source.subfolderPaths, isEmpty);
    expect(target.subfolderPaths, ['章节', '章节 (2)', '章节 (2)/空目录']);
    final moved = target.documents.single;
    expect(moved.folderId, target.id);
    expect(moved.logicalPath, '章节 (2)/正文.md');
    expect(moved.relativePath, startsWith('markdown/${target.id}/'));
    final movedResources = await (await service.index).packageResources(
      target.id,
    );
    expect(movedResources, isNotEmpty);
    expect(
      movedResources,
      everyElement(
        predicate<Map<String, Object?>>(
          (row) =>
              row['folder_id'] == target.id &&
              (row['relative_path']! as String).startsWith(
                'markdown/${target.id}/',
              ),
        ),
      ),
    );
    expect(
      await service.readLinkedResource(moved, imageLink!),
      Uint8List.fromList([1, 2, 3, 4]),
    );
  });

  test('首页根文件夹可整体拖入另一文件夹并保留目录、文档和资源', () async {
    final root = await Directory.systemTemp.createTemp(
      'moyue-move-root-folder-',
    );
    final store = _IndexedMemoryStore(root);
    final service = DocumentPackageService(store: store);
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });

    await service.createFolder('来源');
    await service.createFolder('目标');
    var folders = await service.loadFolders();
    var source = folders.singleWhere((folder) => folder.name == '来源');
    final target = folders.singleWhere((folder) => folder.name == '目标');
    await service.createSubfolder(
      rootFolder: source,
      parentPath: '',
      name: '空目录',
    );
    source = (await service.loadFolders()).singleWhere(
      (folder) => folder.id == source.id,
    );
    var rootDocument = await service.importIntoFolder(
      folder: source,
      fileName: '根文档.md',
      bytes: Uint8List.fromList(utf8.encode('# 根文档')),
    );
    await service.importIntoFolder(
      folder: source,
      fileName: '章节.html',
      bytes: Uint8List.fromList(utf8.encode('<h1>章节</h1>')),
      logicalDirectory: '章节',
    );
    final imageLink = await service.saveImageResource(
      document: rootDocument,
      fileName: '封面.png',
      bytes: Uint8List.fromList([9, 7, 5, 3]),
    );
    rootDocument = await service.saveMarkdown(
      title: rootDocument.title,
      content: '# 根文档\n\n![]($imageLink)',
      existing: rootDocument,
    );

    final movedPath = await service.moveRootFolder(
      sourceRoot: source,
      targetRoot: target,
    );

    expect(movedPath, '来源');
    folders = await service.loadFolders();
    expect(folders.map((folder) => folder.id), isNot(contains(source.id)));
    final refreshedTarget = folders.singleWhere(
      (folder) => folder.id == target.id,
    );
    expect(
      refreshedTarget.subfolderPaths,
      containsAll(<String>['来源', '来源/章节', '来源/空目录']),
    );
    expect(
      refreshedTarget.documents.map((document) => document.logicalPath),
      containsAll(<String>['来源/根文档.md', '来源/章节/章节.html']),
    );
    final movedDocument = refreshedTarget.documents.singleWhere(
      (document) => document.title == rootDocument.title,
    );
    expect(movedDocument.folderId, target.id);
    expect(
      await service.readLinkedResource(movedDocument, imageLink!),
      Uint8List.fromList([9, 7, 5, 3]),
    );
  });

  test('ZIP 文档包可导入现有文件夹并保留包内目录与资源', () async {
    final root = await Directory.systemTemp.createTemp('moyue-folder-zip-');
    final store = _IndexedMemoryStore(root);
    final service = DocumentPackageService(store: store);
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });

    await service.createFolder('目标');
    final target = (await service.loadFolders()).single;
    final archive = Archive()
      ..addFile(ArchiveFile.string('开篇.md', '# 开篇'))
      ..addFile(
        ArchiveFile.string('章节/正文.htm', '<h1>正文</h1><img src="插图.png">'),
      )
      ..addFile(ArchiveFile('章节/插图.png', 4, [1, 2, 3, 4]));

    final moved = await service.importPackageIntoFolder(
      folder: target,
      fileName: '文档包.zip',
      bytes: Uint8List.fromList(ZipEncoder().encodeBytes(archive)),
      logicalDirectory: '已导入',
    );

    expect(moved, hasLength(2));
    expect(moved.map((document) => document.logicalPath).toSet(), {
      '已导入/开篇.md',
      '已导入/章节/正文.htm',
    });
    final html = moved.singleWhere(
      (document) => document.kind == DocumentKind.html,
    );
    final movedImagePath = p.posix.join(
      p.posix.dirname(html.relativePath!),
      '插图.png',
    );
    final movedResource = await (await service.index).resourceByRelativePath(
      movedImagePath,
    );
    expect(movedResource, isNotNull);
    final blobPath = movedResource!['blob_path'] as String?;
    expect(blobPath, isNotNull);
    expect(store.files.keys, contains(blobPath));
    expect(
      await service.readLinkedResource(html, '插图.png'),
      Uint8List.fromList([1, 2, 3, 4]),
    );
    final folders = await service.loadFolders();
    expect(folders, hasLength(1));
    expect(folders.single.documents, hasLength(2));
  });

  test('子文件夹可提升回阅读首页成为独立根文件夹并保留嵌套结构与资源', () async {
    final root = await Directory.systemTemp.createTemp('moyue-promote-folder-');
    final store = _IndexedMemoryStore(root);
    final service = DocumentPackageService(store: store);
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });

    await service.createFolder('资料库');
    await service.createFolder('项目A');
    var folders = await service.loadFolders();
    final target = folders.singleWhere((f) => f.name == '资料库');
    var source = folders.singleWhere((f) => f.name == '项目A');

    await service.createSubfolder(
      rootFolder: source,
      parentPath: '',
      name: '空子目录',
    );
    await service.createSubfolder(
      rootFolder: source,
      parentPath: '章节',
      name: '深层空目录',
    );
    source = (await service.loadFolders()).singleWhere(
      (f) => f.id == source.id,
    );
    var doc = await service.importIntoFolder(
      folder: source,
      fileName: '概览.md',
      bytes: Uint8List.fromList(utf8.encode('# 概览')),
    );
    await service.importIntoFolder(
      folder: source,
      fileName: '细节.html',
      bytes: Uint8List.fromList(utf8.encode('<h1>细节</h1>')),
      logicalDirectory: '章节',
    );
    final imageLink = await service.saveImageResource(
      document: doc,
      fileName: '配图.png',
      bytes: Uint8List.fromList([2, 4, 6, 8]),
    );
    doc = await service.saveMarkdown(
      title: doc.title,
      content: '# 概览\n\n![]($imageLink)',
      existing: doc,
    );

    // 先把根文件夹“项目A”移入“资料库”
    await service.moveRootFolder(sourceRoot: source, targetRoot: target);
    final refreshedTarget = (await service.loadFolders()).singleWhere(
      (f) => f.id == target.id,
    );
    expect(refreshedTarget.subfolderPaths, contains('项目A'));

    // 再把“资料库/项目A”提升回阅读首页
    final promoted = await service.moveSubfolderToLibrary(
      sourceRoot: refreshedTarget,
      logicalPath: '项目A',
    );

    expect(promoted.name, '项目A');
    final afterFolders = await service.loadFolders();
    expect(afterFolders.map((f) => f.name), containsAll(['资料库', '项目A']));
    final afterSource = afterFolders.singleWhere((f) => f.id == target.id);
    expect(afterSource.subfolderPaths, isEmpty);
    expect(afterSource.documents, isEmpty);

    final afterPromoted = afterFolders.singleWhere((f) => f.id == promoted.id);
    expect(
      afterPromoted.subfolderPaths,
      containsAll(<String>['空子目录', '章节', '章节/深层空目录']),
    );
    expect(
      afterPromoted.documents.map((d) => d.logicalPath).toSet(),
      {'概览.md', '章节/细节.html'},
    );
    final restoredDoc = afterPromoted.documents.singleWhere(
      (d) => d.title == doc.title,
    );
    expect(
      await service.readLinkedResource(restoredDoc, imageLink!),
      Uint8List.fromList([2, 4, 6, 8]),
    );
    final audit = await (await service.index).audit();
    expect(audit['mismatches'], 0);
  });

  test('子目录文档移回阅读首页后清空旧子目录路径', () async {
    final root = await Directory.systemTemp.createTemp('moyue-detach-clean-');
    final store = _IndexedMemoryStore(root);
    final service = DocumentPackageService(store: store);
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });

    await service.createFolder('文件夹一');
    await service.createFolder('文件夹二');
    final folders = await service.loadFolders();
    final first = folders.singleWhere((f) => f.name == '文件夹一');
    final second = folders.singleWhere((f) => f.name == '文件夹二');

    final doc = await service.importIntoFolder(
      folder: first,
      fileName: '笔记.md',
      bytes: Uint8List.fromList(utf8.encode('# 笔记')),
      logicalDirectory: '旧分组/二级',
    );
    final detached = await service.moveDocumentToLibrary(doc);
    expect(detached.logicalPath, '笔记.md');

    final movedToSecond = await service.moveDocument(
      document: detached,
      target: second,
    );
    expect(movedToSecond.logicalPath, '笔记.md');
    final refreshedSecond = (await service.loadFolders()).singleWhere(
      (f) => f.id == second.id,
    );
    expect(refreshedSecond.subfolderPaths, isEmpty);
  });

  test('首页根文件夹可直接移入目标文件夹的深层子目录', () async {
    final root = await Directory.systemTemp.createTemp('moyue-root-to-sub-');
    final store = _IndexedMemoryStore(root);
    final service = DocumentPackageService(store: store);
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });

    await service.createFolder('归档');
    await service.createFolder('待归档');
    var folders = await service.loadFolders();
    var archive = folders.singleWhere((f) => f.name == '归档');
    var pending = folders.singleWhere((f) => f.name == '待归档');

    await service.createSubfolder(
      rootFolder: archive,
      parentPath: '',
      name: '2026',
    );
    await service.importIntoFolder(
      folder: pending,
      fileName: '总结.md',
      bytes: Uint8List.fromList(utf8.encode('# 总结')),
    );
    folders = await service.loadFolders();
    archive = folders.singleWhere((f) => f.id == archive.id);
    pending = folders.singleWhere((f) => f.id == pending.id);

    final movedPath = await service.moveRootFolder(
      sourceRoot: pending,
      targetRoot: archive,
      targetParentPath: '2026',
    );

    expect(movedPath, '2026/待归档');
    final refreshedArchive = (await service.loadFolders()).singleWhere(
      (f) => f.id == archive.id,
    );
    expect(
      refreshedArchive.documents.map((d) => d.logicalPath),
      contains('2026/待归档/总结.md'),
    );
  });

  test('saveMarkdown 支持原子附带离线图片，彻底离线可读、移动保留且更新自动清理旧图', () async {
    final root = await Directory.systemTemp.createTemp('moyue-rss-img-save-');
    final store = _IndexedMemoryStore(root);
    final service = DocumentPackageService(store: store);
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });

    final img1 = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4]);
    final img2 = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 5, 6, 7, 8]);

    final saved = await service.saveMarkdown(
      title: '离线图文文章',
      content: '# 离线图文文章\n\n![图1](images/rss_img1.png)',
      attachedImages: {'images/rss_img1.png': img1},
    );

    expect(saved.editedAt, isNull);
    expect(
      await service.readLinkedResource(saved, 'images/rss_img1.png'),
      img1,
    );

    // 移动进文件夹后再移回首页，离线图片完整随行
    await service.createFolder('离线归档');
    final archive = (await service.loadFolders()).single;
    final movedIn = await service.moveDocument(
      document: saved,
      target: archive,
    );
    expect(
      await service.readLinkedResource(movedIn, 'images/rss_img1.png'),
      img1,
    );
    final movedBack = await service.moveDocumentToLibrary(movedIn);
    expect(
      await service.readLinkedResource(movedBack, 'images/rss_img1.png'),
      img1,
    );

    // 更新副本换图并开启清理：新图可读，旧图自动删除
    final updated = await service.saveMarkdown(
      title: movedBack.title,
      content: '# 离线图文文章\n\n![图2](images/rss_img2.jpg)',
      existing: movedBack,
      attachedImages: {'images/rss_img2.jpg': img2},
      cleanupUnusedImages: true,
    );
    expect(
      await service.readLinkedResource(updated, 'images/rss_img2.jpg'),
      img2,
    );
    expect(
      await service.readLinkedResource(updated, 'images/rss_img1.png'),
      isNull,
    );
  });

  test('renameSubfolder 可重命名二级及更深子文件夹并同步文档路径与拒绝同级重名', () async {
    final root = await Directory.systemTemp.createTemp('moyue-rename-sub-');
    final store = _IndexedMemoryStore(root);
    var service = DocumentPackageService(store: store);
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });

    await service.createFolder('书库');
    var folder = (await service.loadFolders()).single;
    await service.createSubfolder(
      rootFolder: folder,
      parentPath: '',
      name: '第一卷',
    );
    folder = (await service.loadFolders()).single;
    await service.createSubfolder(
      rootFolder: folder,
      parentPath: '第一卷',
      name: '草稿',
    );
    folder = (await service.loadFolders()).single;
    await service.createSubfolder(
      rootFolder: folder,
      parentPath: '第一卷',
      name: '正式',
    );
    folder = (await service.loadFolders()).single;
    await service.createSubfolder(
      rootFolder: folder,
      parentPath: '第一卷/草稿',
      name: '子节',
    );
    folder = (await service.loadFolders()).single;

    await service.importIntoFolder(
      folder: folder,
      fileName: '序章.md',
      bytes: Uint8List.fromList(utf8.encode('# 序章')),
      logicalDirectory: '第一卷/草稿',
    );
    await service.importIntoFolder(
      folder: folder,
      fileName: '附录.md',
      bytes: Uint8List.fromList(utf8.encode('# 附录')),
      logicalDirectory: '第一卷/草稿/子节',
    );
    folder = (await service.loadFolders()).single;

    final renamedPath = await service.renameSubfolder(
      rootFolder: folder,
      logicalPath: '第一卷/草稿',
      newName: '定稿',
    );
    expect(renamedPath, '第一卷/定稿');

    // 重新打开数据库验证持久化一致
    await service.close();
    service = DocumentPackageService(store: store);
    folder = (await service.loadFolders()).single;
    expect(
      folder.subfolderPaths,
      containsAll(['第一卷', '第一卷/定稿', '第一卷/定稿/子节', '第一卷/正式']),
    );
    expect(folder.subfolderPaths, isNot(contains('第一卷/草稿')));
    expect(
      folder.documents.map((doc) => doc.logicalPath).toSet(),
      {'第一卷/定稿/序章.md', '第一卷/定稿/子节/附录.md'},
    );

    // 同级重名应拒绝
    await expectLater(
      service.renameSubfolder(
        rootFolder: folder,
        logicalPath: '第一卷/定稿',
        newName: '正式',
      ),
      throwsA(
        isA<DocumentFailure>().having(
          (e) => e.reason,
          'reason',
          DocumentFailureReason.duplicateFolder,
        ),
      ),
    );
  });

  test('saveFeed 与 loadFeedSources 持久化自定义名称标记与最近刷新时间', () async {
    final root = await Directory.systemTemp.createTemp('moyue-rss-meta-');
    final store = _IndexedMemoryStore(root);
    var service = DocumentPackageService(store: store);
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });

    final feed = FeedSource(
      id: 'feed-1',
      title: '默认源',
      url: Uri.parse('https://example.com/rss.xml'),
    );
    await service.saveFeed(feed, '');

    var loaded = (await service.loadFeedSources()).single;
    expect(loaded.title, '默认源');
    expect(loaded.hasCustomTitle, isFalse);
    expect(loaded.lastRefreshedAt, isNull);

    await service.saveFeed(
      loaded.copyWith(title: '我的订阅', hasCustomTitle: true),
      '<rss><channel><title>原始标题</title></channel></rss>',
    );
    await service.close();
    service = DocumentPackageService(store: store);
    loaded = (await service.loadFeedSources()).single;
    expect(loaded.title, '我的订阅');
    expect(loaded.hasCustomTitle, isTrue);
    expect(loaded.lastRefreshedAt, isNotNull);

    await service.saveFeed(
      loaded.copyWith(title: '原始标题', hasCustomTitle: false),
      '<rss><channel><title>原始标题</title></channel></rss>',
    );
    loaded = (await service.loadFeedSources()).single;
    expect(loaded.title, '原始标题');
    expect(loaded.hasCustomTitle, isFalse);
    expect(loaded.lastRefreshedAt, isNotNull);
  });

  test('分区拖动排序持久保存首页文件夹、文档与嵌套子目录顺序，新增项默认置顶', () async {
    final root = await Directory.systemTemp.createTemp('moyue-sort-order-');
    final store = _IndexedMemoryStore(root);
    var service = DocumentPackageService(store: store);
    addTearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });

    // 1. 首页根文件夹排序 + 新增文件夹默认置顶
    await service.createFolder('甲');
    await service.createFolder('乙');
    await service.createFolder('丙');
    var folders = await service.loadFolders(includeContent: false);
    final byName = {for (final f in folders) f.name: f};
    await service.reorderRootFolders([
      byName['丙']!.id,
      byName['甲']!.id,
      byName['乙']!.id,
    ]);

    await service.close();
    service = DocumentPackageService(store: store);
    folders = await service.loadFolders(includeContent: false);
    expect(folders.map((f) => f.name).toList(), ['丙', '甲', '乙']);

    await service.createFolder('丁');
    folders = await service.loadFolders(includeContent: false);
    expect(folders.map((f) => f.name).toList(), ['丁', '丙', '甲', '乙']);

    // 2. 首页独立文档排序 + 新增文档默认置顶
    final d1 = await service.saveMarkdown(title: '文1', content: '# 1');
    final d2 = await service.saveMarkdown(title: '文2', content: '# 2');
    final d3 = await service.saveMarkdown(title: '文3', content: '# 3');
    await service.reorderDocuments([d3.id, d1.id, d2.id]);

    await service.close();
    service = DocumentPackageService(store: store);
    var docs = await service.loadDocuments(includeContent: false);
    expect(docs.map((d) => d.title).toList(), ['文3', '文1', '文2']);

    await service.saveMarkdown(title: '文4', content: '# 4');
    docs = await service.loadDocuments(includeContent: false);
    expect(docs.map((d) => d.title).toList(), ['文4', '文3', '文1', '文2']);

    // 3. 文件夹内显式/隐式子目录与文档排序均持久保存
    final targetRoot = folders.firstWhere((f) => f.name == '甲');
    await service.createSubfolder(
      rootFolder: targetRoot,
      parentPath: '',
      name: '章节A',
    );
    await service.createSubfolder(
      rootFolder: targetRoot,
      parentPath: '',
      name: '章节C',
    );
    // 通过文档逻辑路径制造隐式子目录「章节B」
    final inB = await service.importIntoFolder(
      folder: targetRoot,
      fileName: '隐式文.md',
      bytes: Uint8List.fromList(utf8.encode('# B')),
      logicalDirectory: '章节B',
    );
    expect(inB.logicalPath, '章节B/隐式文.md');

    final fDoc1 = await service.importIntoFolder(
      folder: targetRoot,
      fileName: '内1.md',
      bytes: Uint8List.fromList(utf8.encode('# 1')),
    );
    final fDoc2 = await service.importIntoFolder(
      folder: targetRoot,
      fileName: '内2.md',
      bytes: Uint8List.fromList(utf8.encode('# 2')),
    );

    await service.reorderSubfolders(
      rootFolder: targetRoot,
      orderedSubfolderPaths: const ['章节B', '章节C', '章节A'],
    );
    await service.reorderDocuments([fDoc2.id, fDoc1.id]);

    await service.close();
    service = DocumentPackageService(store: store);
    final reloadedRoot = (await service.loadFolders(
      includeContent: false,
    )).firstWhere((f) => f.id == targetRoot.id);
    expect(reloadedRoot.subfolderSortOrders['章节B'], 0);
    expect(reloadedRoot.subfolderSortOrders['章节C'], 1);
    expect(reloadedRoot.subfolderSortOrders['章节A'], 2);

    final reloadedDocs = reloadedRoot.documents
        .where((d) => d.id == fDoc1.id || d.id == fDoc2.id)
        .toList();
    expect(reloadedDocs.map((d) => d.id).toList(), [fDoc2.id, fDoc1.id]);
  });
}
