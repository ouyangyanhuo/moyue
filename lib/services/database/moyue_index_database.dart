import 'dart:typed_data';

import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/services/database/database_connection.dart';
import 'package:moyue_application/services/database/index_models.dart';
import 'package:sqflite/sqflite.dart';

part 'feed_index.dart';

class MoyueIndexDatabase {
  MoyueIndexDatabase(this.databasePath);
  final String databasePath;
  Database? _database;

  Future<Database> get _db async => _database ??= await openIndexDatabase(
    databasePath,
    OpenDatabaseOptions(
      version: 18,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: _create,
      onUpgrade: _upgrade,
    ),
  );

  static Future<void> _create(Database db, int version) async {
    await _createCoreTablesV10(db);
    await _createBookTables(db);
    await _createTxtIndexes(db);
    await _createReaderTables(db);
    await _createFeedIndex(db);
    await _createCoreIndexes(db);
    await _createLookupIndexes(db);
    await _createCacheAccounting(db);
  }

  // Shared by fresh installs and the v10 rebuild. Keep later migrations separate.
  static Future<void> _createCoreTablesV10(Database db) async {
    await db.execute('''
      CREATE TABLE folders (
        id TEXT PRIMARY KEY,
        category TEXT NOT NULL CHECK(category IN ('markdown','html','rss','book')),
        name TEXT NOT NULL,
        single INTEGER NOT NULL CHECK(single IN (0,1)),
        marker TEXT NOT NULL,
        relative_path TEXT NOT NULL UNIQUE,
        entry_count INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        parent_id TEXT REFERENCES folders(id) ON DELETE CASCADE,
        logical_path TEXT NOT NULL DEFAULT '',
        sort_order INTEGER
      )
    ''');
    await db.execute('''
      CREATE TABLE documents (
        id TEXT PRIMARY KEY,
        folder_id TEXT NOT NULL REFERENCES folders(id) ON DELETE CASCADE,
        name TEXT NOT NULL,
        kind TEXT NOT NULL CHECK(kind IN ('markdown','html','rss','epub','txt')),
        relative_path TEXT NOT NULL UNIQUE,
        logical_path TEXT NOT NULL,
        is_primary INTEGER NOT NULL DEFAULT 0 CHECK(is_primary IN (0,1)),
        content_hash TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        source_url TEXT,
        origin TEXT,
        edited_at INTEGER,
        sort_order INTEGER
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
        size_bytes INTEGER NOT NULL,
        blob_path TEXT,
        compression_quality INTEGER
      )
    ''');
  }

  static Future<void> _createCoreIndexes(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_documents_folder ON documents(folder_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_resources_folder ON resources(folder_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_resources_blob_path ON resources(blob_path)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_folders_category ON folders(category)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_folders_parent ON folders(parent_id)',
    );
  }

  static Future<void> _createBookTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS books (
        document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
        author TEXT,
        description TEXT,
        cover_blob_path TEXT,
        encoding TEXT,
        chapter_count INTEGER NOT NULL DEFAULT 0,
        total_chars INTEGER NOT NULL DEFAULT 0,
        file_size_bytes INTEGER NOT NULL DEFAULT 0,
        toc_json TEXT NOT NULL DEFAULT '[]',
        spine_json TEXT NOT NULL DEFAULT '[]'
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS book_bookmarks (
        id TEXT PRIMARY KEY,
        document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
        chapter_index INTEGER NOT NULL,
        char_offset INTEGER NOT NULL DEFAULT 0,
        fraction REAL NOT NULL DEFAULT 0,
        chapter_title TEXT NOT NULL DEFAULT '',
        excerpt TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL,
        position_json TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_books_cover_blob ON books(cover_blob_path)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_book_bookmarks_doc ON book_bookmarks(document_id, created_at DESC)',
    );
    await _createCoverCache(db);
  }

  static Future<void> _createCoverCache(Database db) async {
    await db.execute("""
    CREATE TABLE IF NOT EXISTS book_cover_cache (
      document_id TEXT PRIMARY KEY REFERENCES books(document_id) ON DELETE CASCADE,
      preview BLOB NOT NULL
    )
    """);
  }

  Future<Uint8List?> coverPreview(String blobPath) async {
    final result = await (await _db).rawQuery(
      """
      SELECT c.preview FROM books b JOIN book_cover_cache c ON b.document_id = c.document_id
      WHERE b.cover_blob_path = ? LIMIT 1
    """,
      [blobPath],
    );
    return result.singleOrNull?['preview'] as Uint8List?;
  }

  static Future<void> _createTxtIndexes(Database db) => db.execute('''
    CREATE TABLE IF NOT EXISTS txt_indexes (
      document_id TEXT PRIMARY KEY REFERENCES books(document_id) ON DELETE CASCADE,
      content_hash TEXT NOT NULL,
      version INTEGER NOT NULL,
      encoding INTEGER NOT NULL,
      blocks BLOB NOT NULL
    )
  ''');

  static Future<void> _upgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      await db.execute('ALTER TABLE documents ADD COLUMN source_url TEXT');
    }
    if (oldVersion < 3) {
      final columns = await db.rawQuery('PRAGMA table_info(documents)');
      final hasSourceUrl = columns.any(
        (column) => column['name'] == 'source_url',
      );
      if (!hasSourceUrl) {
        await db.execute('ALTER TABLE documents ADD COLUMN source_url TEXT');
      }
    }
    if (oldVersion < 4) {
      final columns = await db.rawQuery('PRAGMA table_info(documents)');
      final hasLogicalPath = columns.any(
        (column) => column['name'] == 'logical_path',
      );
      if (!hasLogicalPath) {
        await db.execute('ALTER TABLE documents ADD COLUMN logical_path TEXT');
      }
      await db.execute('''
        UPDATE documents
        SET logical_path = COALESCE(NULLIF(logical_path, ''),
          CASE kind
            WHEN 'markdown' THEN name || '.md'
            WHEN 'html' THEN name || '.html'
            ELSE name || '.xml'
          END)
      ''');
    }
    if (oldVersion < 5) {
      final columns = await db.rawQuery('PRAGMA table_info(folders)');
      if (!columns.any((column) => column['name'] == 'parent_id')) {
        await db.execute('ALTER TABLE folders ADD COLUMN parent_id TEXT');
      }
      if (!columns.any((column) => column['name'] == 'logical_path')) {
        await db.execute(
          "ALTER TABLE folders ADD COLUMN logical_path TEXT NOT NULL DEFAULT ''",
        );
      }
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_folders_parent ON folders(parent_id)',
      );
    }
    if (oldVersion < 6) {
      await db.execute('ALTER TABLE documents ADD COLUMN origin TEXT');
      await db.execute('ALTER TABLE documents ADD COLUMN edited_at INTEGER');
    }
    if (oldVersion < 7) {
      final columns = await db.rawQuery('PRAGMA table_info(resources)');
      if (!columns.any((column) => column['name'] == 'blob_path')) {
        await db.execute('ALTER TABLE resources ADD COLUMN blob_path TEXT');
      }
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_resources_blob_path ON resources(blob_path)',
      );
    }
    if (oldVersion < 8) {
      final columns = await db.rawQuery('PRAGMA table_info(resources)');
      if (!columns.any((column) => column['name'] == 'compression_quality')) {
        await db.execute(
          'ALTER TABLE resources ADD COLUMN compression_quality INTEGER',
        );
      }
    }
    if (oldVersion < 9) {
      final folderColumns = await db.rawQuery('PRAGMA table_info(folders)');
      if (!folderColumns.any((column) => column['name'] == 'sort_order')) {
        await db.execute('ALTER TABLE folders ADD COLUMN sort_order INTEGER');
      }
      final docColumns = await db.rawQuery('PRAGMA table_info(documents)');
      if (!docColumns.any((column) => column['name'] == 'sort_order')) {
        await db.execute('ALTER TABLE documents ADD COLUMN sort_order INTEGER');
      }
    }
    if (oldVersion < 10) {
      // Relax CHECK constraints on folders.category and documents.kind to
      // allow book/epub/txt while preserving referential integrity under
      // PRAGMA foreign_keys = ON by dropping child-to-parent and restoring
      // parent-to-child.
      await db.execute('CREATE TABLE resources_v10_tmp AS SELECT * FROM resources');
      await db.execute('CREATE TABLE documents_v10_tmp AS SELECT * FROM documents');
      await db.execute('CREATE TABLE folders_v10_tmp AS SELECT * FROM folders');

      await db.execute('DROP TABLE resources');
      await db.execute('DROP TABLE documents');
      await db.execute('DROP TABLE folders');

      await _createCoreTablesV10(db);

      await db.execute('''
        INSERT INTO folders (
          id, category, name, single, marker, relative_path, entry_count,
          created_at, updated_at, parent_id, logical_path, sort_order
        )
        SELECT id, category, name, single, marker, relative_path, entry_count,
               created_at, updated_at, parent_id,
               COALESCE(logical_path, ''), sort_order
        FROM folders_v10_tmp
        ORDER BY CASE WHEN parent_id IS NULL THEN 0 ELSE 1 END,
                 LENGTH(COALESCE(logical_path, '')) ASC
      ''');
      await db.execute('''
        INSERT INTO documents (
          id, folder_id, name, kind, relative_path, logical_path, is_primary,
          content_hash, created_at, updated_at, source_url, origin, edited_at,
          sort_order
        )
        SELECT id, folder_id, name, kind, relative_path, logical_path,
               is_primary, content_hash, created_at, updated_at, source_url,
               origin, edited_at, sort_order
        FROM documents_v10_tmp
      ''');
      await db.execute('''
        INSERT INTO resources (
          id, folder_id, document_id, name, mime_type, relative_path,
          content_hash, size_bytes, blob_path, compression_quality
        )
        SELECT id, folder_id, document_id, name, mime_type, relative_path,
               content_hash, size_bytes, blob_path, compression_quality
        FROM resources_v10_tmp
      ''');

      await db.execute('DROP TABLE resources_v10_tmp');
      await db.execute('DROP TABLE documents_v10_tmp');
      await db.execute('DROP TABLE folders_v10_tmp');

      await _createBookTables(db);
      await _createCoreIndexes(db);
    }
    if (oldVersion < 11) {
      final columns = await db.rawQuery('PRAGMA table_info(book_bookmarks)');
      if (!columns.any((column) => column['name'] == 'position_json')) {
        await db.execute('ALTER TABLE book_bookmarks ADD COLUMN position_json TEXT');
      }
    }
    if (oldVersion < 12) await _createCoverCache(db);
    if (oldVersion < 13) await _createFeedIndex(db);
    if (oldVersion < 14) await _createReaderTables(db);
    if (oldVersion < 15) await _createTxtIndexes(db);
    if (oldVersion < 16) {
      // 旧 TXT 章节和分页均由原文件生成，保留书籍记录、书签及新版偏移表。
      await db.execute('DROP TABLE IF EXISTS txt_page_cache');
      await db.execute('DROP TABLE IF EXISTS txt_chapters');
      await db.execute("""
        UPDATE books SET chapter_count = 0, toc_json = '[]', spine_json = '[]'
        WHERE document_id IN (SELECT id FROM documents WHERE kind = 'txt')
      """);
    }
    if (oldVersion < 17) await _createLookupIndexes(db);
    if (oldVersion < 18) await _createCacheAccounting(db);
  }

  // Track bytes in the same transaction as the payload, including FK cascades.
  static Future<void> _createCacheAccounting(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS reader_cache_usage (
        id INTEGER PRIMARY KEY CHECK(id = 1), total INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      INSERT OR REPLACE INTO reader_cache_usage
      SELECT 1, COALESCE(SUM(bytes), 0) FROM reader_cache
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS reader_cache_insert AFTER INSERT ON reader_cache
      BEGIN UPDATE reader_cache_usage SET total = total + NEW.bytes; END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS reader_cache_delete AFTER DELETE ON reader_cache
      BEGIN UPDATE reader_cache_usage SET total = total - OLD.bytes; END
    ''');
  }

  static Future<void> _createLookupIndexes(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_resources_document ON resources(document_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_reader_cache_touched ON reader_cache(touched)',
    );
  }

  static Future<void> _createReaderTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS reader_cache (
        document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
        signature TEXT NOT NULL,
        payload TEXT NOT NULL,
        bytes INTEGER NOT NULL,
        touched INTEGER NOT NULL,
        PRIMARY KEY (document_id, signature)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS epub_entries (
        document_id TEXT NOT NULL REFERENCES books(document_id) ON DELETE CASCADE,
        path TEXT NOT NULL,
        offset INTEGER NOT NULL,
        method INTEGER NOT NULL,
        compressed INTEGER NOT NULL,
        size INTEGER NOT NULL,
        crc INTEGER NOT NULL,
        PRIMARY KEY (document_id, path)
      ) WITHOUT ROWID
    ''');
  }

  /// 同一列可以保存 JSON 文本或原生 EPUB 分块的 SQLite BLOB。
  Future<Object?> readReaderCache(String id, String key) async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT payload FROM reader_cache WHERE document_id = ? AND signature = ?',
      [id, key],
    );
    return rows.singleOrNull?['payload'];
  }

  Future<void> touchReaderCaches(Iterable<(String, String)> keys) async {
    if (keys.isEmpty) return;
    final batch = (await _db).batch();
    var timestamp = DateTime.now().microsecondsSinceEpoch - keys.length;
    for (final (id, key) in keys) {
      batch.rawUpdate(
        'UPDATE reader_cache SET touched = ? WHERE document_id = ? AND signature = ?',
        [++timestamp, id, key],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> writeReaderCache(
    String id,
    String key,
    Object payload,
    int limit,
  ) async {
    final db = await _db;
    await db.transaction((txn) async {
      // Explicit deletion keeps the accounting trigger independent of SQLite's
      // recursive_triggers setting for INSERT OR REPLACE.
      final batch = txn.batch();
      batch.rawDelete(
        'DELETE FROM reader_cache WHERE document_id = ? AND signature = ?',
        [id, key],
      );
      batch.rawInsert('''
        INSERT INTO reader_cache (document_id, signature, payload, bytes, touched)
        SELECT id, ?, data, length(CAST(data AS BLOB)), ?
        FROM documents CROSS JOIN (SELECT ? AS data) WHERE id = ?
      ''', [key, DateTime.now().microsecondsSinceEpoch, payload, id]);
      await batch.commit(noResult: true);
      var total = Sqflite.firstIntValue(
        await txn.rawQuery('SELECT total FROM reader_cache_usage WHERE id = 1'),
      )!;
      if (total <= limit) return;
      final target = limit * 85 ~/ 100;
      while (total > target) {
        final oldest = await txn.rawQuery(
          'SELECT rowid, bytes FROM reader_cache ORDER BY touched, rowid LIMIT 128',
        );
        if (oldest.isEmpty) break;
        final ids = <int>[];
        for (final row in oldest) {
          final bytes = row['bytes'] as int;
          // Avoid evicting an entire extra large chapter just for headroom.
          if (total <= limit && total - bytes < target) break;
          ids.add(row['rowid'] as int);
          total -= bytes;
          if (total <= target) break;
        }
        if (ids.isEmpty) break;
        final slots = List.filled(ids.length, '?').join(',');
        await txn.rawDelete('DELETE FROM reader_cache WHERE rowid IN ($slots)', ids);
        if (ids.length < oldest.length) break;
      }
    });
  }

  Future<void> clearBookCaches() async {
    final database = await _db;
    await database.transaction((db) async {
      await db.delete('reader_cache');
      await db.delete('book_cover_cache');
    });
  }

  Future<void> insertPackage({
    required FolderRecord folder,
    required List<DocumentRecord> documents,
    required List<ResourceRecord> resources,
    List<BookRecord> books = const [],
    bool append = false,
    Iterable<String> nestedPaths = const [],
    required Future<void> Function() writeFiles,
  }) async {
    final db = await _db;
    await db.transaction((transaction) async {
      var hasPrimary = false;
      var category = folder.category;
      if (append) {
        final roots = await transaction.query(
          'folders', columns: ['category'],
          where: 'id = ? AND relative_path = ? AND parent_id IS NULL',
          whereArgs: [folder.id, folder.relativePath],
        );
        if (roots.isEmpty) throw StateError('Import destination changed');
        category = roots.single['category']! as String;
        hasPrimary = (await transaction.query(
          'documents', columns: ['id'], where: 'folder_id = ? AND is_primary = 1',
          whereArgs: [folder.id], limit: 1,
        )).isNotEmpty;
        await transaction.rawUpdate(
          'UPDATE folders SET entry_count = entry_count + ?, updated_at = ?, '
          'single = 0 WHERE id = ?',
          [folder.entryCount, folder.updatedAt.millisecondsSinceEpoch, folder.id],
        );
      } else {
        await transaction.insert('folders', folder.toMap());
      }

      final batch = transaction.batch();
      if (nestedPaths.isNotEmpty) {
        final ids = <String, String>{'': folder.id};
        if (append) {
          for (final row in await _nestedFolders(transaction, folder.id)) {
            ids[row['logical_path']! as String] = row['id']! as String;
          }
        }
        for (final path in nestedPaths) {
          var parent = '';
          for (final name in path.split('/')) {
            final current = parent.isEmpty ? name : '$parent/$name';
            if (!ids.containsKey(current)) {
              final id = '${documents.first.id}-dir-${ids.length}';
              final child = FolderRecord(
                id: id, category: category, name: name, single: false,
                marker: 'nested-folder',
                relativePath: '${folder.relativePath}/.folders/$id',
                entryCount: 0, createdAt: folder.createdAt,
                updatedAt: folder.updatedAt, parentId: ids[parent]!,
                logicalPath: current,
              );
              batch.insert('folders', child.toMap());
              ids[current] = id;
            }
            parent = current;
          }
        }
      }
      for (final document in documents) {
        final data = document.toMap();
        if (hasPrimary) data['is_primary'] = 0;
        batch.insert('documents', data);
      }
      for (final resource in resources) {
        batch.insert('resources', resource.toMap());
      }
      await batch.commit(noResult: true);
      for (final book in books) {
        await _writeBook(transaction, book);
      }
      // SQL rows are staged first; a disk failure throws and rolls back them.
      await writeFiles();
    });
  }

  Future<void> insertDocument({
    required DocumentRecord document,
    BookRecord? book,
    required Future<void> Function() writeFile,
  }) async {
    final db = await _db;
    await db.transaction((transaction) async {
      await transaction.insert('documents', document.toMap());
      if (book != null) {
        await _writeBook(transaction, book);
      }
      await transaction.rawUpdate(
        '''
        UPDATE folders
        SET entry_count = entry_count + 1, updated_at = ?
        WHERE id = ?
      ''',
        [document.updatedAt.millisecondsSinceEpoch, document.folderId],
      );
      await writeFile();
    });
  }

  // 首页和文件夹列表只读取展示及打开文档所需的索引字段。
  static const _documentColumns = '''
    d.id, d.folder_id, d.name, d.kind, d.relative_path, d.logical_path,
    d.created_at, d.edited_at, d.origin, d.updated_at, d.sort_order,
    b.author AS book_author, b.description AS book_description,
    b.cover_blob_path AS book_cover_blob_path, b.encoding AS book_encoding,
    b.chapter_count AS book_chapter_count, b.total_chars AS book_total_chars,
    b.file_size_bytes AS book_file_size_bytes
  ''';

  Future<List<Map<String, Object?>>> primaryDocuments() async {
    final db = await _db;
    return db.rawQuery('''
      WITH folder_counts AS (
        SELECT folder_id
        FROM documents
        GROUP BY folder_id
        HAVING COUNT(*) <= 2
      )
      SELECT $_documentColumns, f.relative_path AS folder_path
      FROM documents d
      JOIN folders f ON f.id = d.folder_id
      JOIN folder_counts c ON c.folder_id = f.id
      LEFT JOIN books b ON b.document_id = d.id
      WHERE d.kind IN ('markdown','html','epub','txt')
        AND f.marker != 'user-folder'
      ORDER BY CASE WHEN d.sort_order IS NULL THEN 0 ELSE 1 END,
               d.sort_order ASC,
               d.updated_at DESC
    ''');
  }

  static const _libraryRootsQuery = '''
      SELECT f.id, f.name, f.relative_path, f.updated_at, f.sort_order
      FROM folders f
      LEFT JOIN documents d
        ON d.folder_id = f.id AND d.kind IN ('markdown','html','epub','txt')
      WHERE f.category IN ('markdown','html','book')
        AND f.parent_id IS NULL
      GROUP BY f.id
      HAVING f.marker = 'user-folder' OR COUNT(d.id) > 2
  ''';

  /// Read the complete library folder index in one snapshot, with a fixed
  /// number of queries regardless of the number or depth of folders.
  Future<
    ({
      List<Map<String, Object?>> folders,
      List<Map<String, Object?>> documents,
      List<Map<String, Object?>> descendants,
    })
  >
  libraryFolderIndex() async {
    final db = await _db;
    return db.transaction((transaction) async {
      final folders = await transaction.rawQuery(
        '$_libraryRootsQuery ORDER BY CASE WHEN f.sort_order IS NULL THEN 0 ELSE 1 END, f.sort_order ASC, f.updated_at DESC',
      );
      if (folders.isEmpty) {
        const empty = <Map<String, Object?>>[];
        return (folders: folders, documents: empty, descendants: empty);
      }
      final rootIds = [for (final row in folders) row['id']! as String];
      if (rootIds.length <= 500) {
        final placeholders = List.filled(rootIds.length, '?').join(',');
        final documents = await transaction.rawQuery('''
          SELECT $_documentColumns
          FROM documents d
          LEFT JOIN books b ON b.document_id = d.id
          WHERE d.folder_id IN ($placeholders)
            AND d.kind IN ('markdown','html','epub','txt')
          ORDER BY CASE WHEN d.sort_order IS NULL THEN 0 ELSE 1 END,
                   d.sort_order ASC,
                   d.updated_at DESC,
                   d.rowid ASC
        ''', rootIds);
        final descendants = await transaction.rawQuery('''
          WITH RECURSIVE descendants(root_id, id, logical_path, sort_order) AS (
            SELECT child.parent_id, child.id, child.logical_path, child.sort_order
            FROM folders child
            WHERE child.parent_id IN ($placeholders)
            UNION ALL
            SELECT parent.root_id, child.id, child.logical_path, child.sort_order
            FROM folders child JOIN descendants parent ON child.parent_id = parent.id
          )
          SELECT root_id, logical_path, sort_order FROM descendants
          WHERE logical_path != ''
          ORDER BY CASE WHEN sort_order IS NULL THEN 0 ELSE 1 END,
                   sort_order ASC,
                   logical_path COLLATE NOCASE
        ''', rootIds);
        return (folders: folders, documents: documents, descendants: descendants);
      }
      final documents = await transaction.rawQuery('''
        WITH roots AS ($_libraryRootsQuery)
        SELECT $_documentColumns
        FROM documents d
        JOIN roots r ON r.id = d.folder_id
        LEFT JOIN books b ON b.document_id = d.id
        WHERE d.kind IN ('markdown','html','epub','txt')
        ORDER BY CASE WHEN d.sort_order IS NULL THEN 0 ELSE 1 END,
                 d.sort_order ASC,
                 d.updated_at DESC,
                 d.rowid ASC
      ''');
      final descendants = await transaction.rawQuery('''
        WITH RECURSIVE roots AS ($_libraryRootsQuery),
        descendants(root_id, id, logical_path, sort_order) AS (
          SELECT r.id, child.id, child.logical_path, child.sort_order
          FROM folders child JOIN roots r ON child.parent_id = r.id
          UNION ALL
          SELECT parent.root_id, child.id, child.logical_path, child.sort_order
          FROM folders child JOIN descendants parent ON child.parent_id = parent.id
        )
        SELECT root_id, logical_path, sort_order FROM descendants
        WHERE logical_path != ''
        ORDER BY CASE WHEN sort_order IS NULL THEN 0 ELSE 1 END,
                 sort_order ASC,
                 logical_path COLLATE NOCASE
      ''');
      return (folders: folders, documents: documents, descendants: descendants);
    }, exclusive: false);
  }

  /// 返回根文件夹下所有显式创建的子目录。文档包原有的隐式目录仍由
  /// documents.logical_path 推导，两者会在界面层合并。
  Future<List<Map<String, Object?>>> nestedFolders(String rootId) async =>
      _nestedFolders(await _db, rootId);

  static Future<List<Map<String, Object?>>> _nestedFolders(
    DatabaseExecutor db,
    String rootId,
  ) {
    return db.rawQuery(
      '''
      WITH RECURSIVE descendants AS (
        SELECT * FROM folders WHERE parent_id = ?
        UNION ALL
        SELECT child.*
        FROM folders child
        JOIN descendants parent ON child.parent_id = parent.id
      )
      SELECT * FROM descendants ORDER BY logical_path COLLATE NOCASE
      ''',
      [rootId],
    );
  }

  Future<Map<String, Object?>?> nestedFolder(
    String rootId,
    String logicalPath,
  ) async {
    final rows = await nestedFolders(rootId);
    final matches = rows.where((row) => row['logical_path'] == logicalPath);
    return matches.isEmpty ? null : matches.first;
  }

  Future<bool> siblingFolderExists(String? parentId, String name) async {
    final db = await _db;
    final rows = parentId == null
        ? await db.query(
            'folders',
            columns: const ['id'],
            where: 'parent_id IS NULL AND name = ? COLLATE NOCASE',
            whereArgs: [name],
            limit: 1,
          )
        : await db.query(
            'folders',
            columns: const ['id'],
            where: 'parent_id = ? AND name = ? COLLATE NOCASE',
            whereArgs: [parentId, name],
            limit: 1,
          );
    return rows.isNotEmpty;
  }

  /// 批量写入或更新嵌套目录记录。[writeFolders] 与 SQL 变更处于同一
  /// 事务边界内，创建目标物理目录失败时不会留下半套层级索引。
  Future<void> upsertNestedFolders({
    required List<FolderRecord> folders,
    required Future<void> Function() writeFolders,
  }) async {
    final db = await _db;
    await db.transaction((transaction) async {
      for (final folder in folders) {
        final values = folder.toMap()..remove('id');
        final changed = await transaction.update(
          'folders',
          values,
          where: 'id = ?',
          whereArgs: [folder.id],
        );
        if (changed == 0) {
          await transaction.insert('folders', folder.toMap());
        }
      }
      await writeFolders();
    });
  }

  Future<List<Map<String, Object?>>> packageDocuments(String folderId) async {
    final db = await _db;
    return db.query('documents', where: 'folder_id = ?', whereArgs: [folderId]);
  }

  Future<Map<String, Object?>?> packageDocument(
    String folderId,
    String documentId,
  ) async {
    final db = await _db;
    final rows = await db.query(
      'documents',
      where: 'id = ? AND folder_id = ?',
      whereArgs: [documentId, folderId],
    );
    return rows.singleOrNull;
  }

  Future<List<Map<String, Object?>>> packageResources(String folderId) async {
    final db = await _db;
    return db.query('resources', where: 'folder_id = ?', whereArgs: [folderId]);
  }

  Future<Map<String, Object?>?> resourceByRelativePath(
    String relativePath,
  ) async {
    final db = await _db;
    final rows = await db.query(
      'resources',
      where: 'relative_path = ?',
      whereArgs: [relativePath],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<List<String>> resourceBlobPathsForFolder(String folderId) async {
    final db = await _db;
    final rows = await db.rawQuery(
      '''
      SELECT DISTINCT blob_path
      FROM resources
      WHERE folder_id = ? AND blob_path IS NOT NULL
      UNION
      SELECT DISTINCT b.cover_blob_path AS blob_path
      FROM books b
      JOIN documents d ON d.id = b.document_id
      WHERE d.folder_id = ? AND b.cover_blob_path IS NOT NULL
      ''',
      [folderId, folderId],
    );
    return [for (final row in rows) row['blob_path']! as String];
  }

  Future<List<String>> resourceBlobPathsForDocument(String documentId) async {
    final db = await _db;
    final rows = await db.rawQuery(
      '''
      SELECT DISTINCT blob_path
      FROM resources
      WHERE document_id = ? AND blob_path IS NOT NULL
      UNION
      SELECT DISTINCT cover_blob_path AS blob_path
      FROM books
      WHERE document_id = ? AND cover_blob_path IS NOT NULL
      ''',
      [documentId, documentId],
    );
    return [for (final row in rows) row['blob_path']! as String];
  }

  Future<bool> isBlobReferenced(String blobPath) async {
    final db = await _db;
    final rows = await db.query(
      'resources',
      columns: const ['id'],
      where: 'blob_path = ?',
      whereArgs: [blobPath],
      limit: 1,
    );
    if (rows.isNotEmpty) return true;
    final coverRows = await db.query(
      'books',
      columns: const ['document_id'],
      where: 'cover_blob_path = ?',
      whereArgs: [blobPath],
      limit: 1,
    );
    return coverRows.isNotEmpty;
  }

  Future<Set<String>> referencedBlobPaths() async {
    final db = await _db;
    final rows = await db.rawQuery('''
      SELECT DISTINCT blob_path FROM resources WHERE blob_path IS NOT NULL
      UNION
      SELECT DISTINCT cover_blob_path AS blob_path FROM books WHERE cover_blob_path IS NOT NULL
    ''');
    return {for (final row in rows) row['blob_path']! as String};
  }

  Future<void> checkDocumentVersion(String documentId, int expected) async {
    final rows = await (await _db).query(
      'documents',
      columns: ['id'],
      where: 'id = ? AND updated_at = ?',
      whereArgs: [documentId, expected],
    );
    if (rows.isEmpty) throw const DocumentSaveConflict();
  }

  Future<void> upsertBook(
    BookRecord book, {
    ({int expected, int next})? documentVersion,
  }) async {
    final db = await _db;
    await db.transaction((transaction) async {
      // updated_at 是编辑器的快照版本。正文编辑时间另存于 edited_at，
      // 单独切换编码时只推进快照版本，避免旧编辑器覆盖新选择。
      if (documentVersion != null) {
        final count = await transaction.update(
          'documents',
          {'updated_at': documentVersion.next},
          where: 'id = ? AND updated_at = ?',
          whereArgs: [book.documentId, documentVersion.expected],
        );
        if (count != 1) throw const DocumentSaveConflict();
      }
      await _writeBook(transaction, book);
    });
  }

  static Future<void> _writeBook(DatabaseExecutor transaction, BookRecord book) async {
    // 替换书籍时，外键同时清除旧编码对应的分块索引。
    await transaction.insert(
      'books',
      book.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    if (book.epubEntries.isNotEmpty) {
      await _writeEpubEntries(transaction, book.documentId, book.epubEntries);
    }
    if (book.txtIndex case final index?) {
      await _writeTxtIndex(transaction, book.documentId, index);
    }
    if (book.coverPreview case final preview?) {
      await transaction.insert('book_cover_cache', {
        'document_id': book.documentId,
        'preview': preview,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  static const _txtIndexVersion = 1;

  /// 新导入的书在原事务中写入。旧书后台补建时，原文或编码可能已被编辑。
  static Future<void> _writeTxtIndex(
    DatabaseExecutor db,
    String id,
    TxtBlockIndex index, {
    String? hash,
    String? encoding,
  }) async {
    await db.rawInsert('''
      INSERT OR REPLACE INTO txt_indexes (document_id, content_hash, version, encoding, blocks)
      SELECT d.id, d.content_hash, ?, ?, ? FROM documents d
      JOIN books b ON b.document_id = d.id
      WHERE d.id = ? AND (? IS NULL OR d.content_hash = ?)
        AND (? IS NULL OR COALESCE(b.encoding, 'auto') = ?)
    ''', [
      _txtIndexVersion, index.encoding, index.blocks, id,
      hash, hash, encoding, encoding,
    ]);
  }

  Future<void> saveTxtIndex(
    String id,
    String hash,
    String encoding,
    TxtBlockIndex index,
  ) async {
    await _writeTxtIndex(await _db, id, index, hash: hash, encoding: encoding);
  }

  Future<({String hash, String encoding, TxtBlockIndex? index})?> txtIndex(
    String id,
  ) async {
    final rows = await (await _db).rawQuery('''
      SELECT d.content_hash, b.encoding, t.encoding AS codec, t.blocks
      FROM documents d JOIN books b ON b.document_id = d.id
      LEFT JOIN txt_indexes t ON t.document_id = d.id
        AND t.content_hash = d.content_hash AND t.version = ?
      WHERE d.id = ?
    ''', [_txtIndexVersion, id]);
    if (rows.isEmpty) return null;
    final row = rows.single;
    final blocks = row['blocks'] as Uint8List?;
    return (
      hash: row['content_hash'] as String,
      encoding: row['encoding'] as String? ?? 'auto',
      index: blocks == null ? null : TxtBlockIndex(row['codec'] as int, blocks),
    );
  }

  static Future<void> _writeEpubEntries(
    DatabaseExecutor txn,
    String id,
    Map<String, EpubEntry> entries,
  ) async {
    var batch = txn.batch();
    for (final MapEntry(key: path, value: entry) in entries.entries) {
      batch.rawInsert(
        'INSERT OR REPLACE INTO epub_entries '
        '(document_id, path, offset, method, compressed, size, crc) VALUES (?,?,?,?,?,?,?)',
        [
          id,
          path,
          entry.offset,
          entry.method,
          entry.compressed,
          entry.size,
          entry.crc,
        ],
      );
      if (batch.length == 256) {
        await batch.commit(noResult: true);
        batch = txn.batch();
      }
    }
    if (batch.length > 0) await batch.commit(noResult: true);
  }

  Future<void> saveEpubEntries(
    String id,
    Map<String, EpubEntry> entries,
  ) async {
    await (await _db).transaction((txn) => _writeEpubEntries(txn, id, entries));
  }

  Future<EpubEntry?> epubEntry(String id, String path) async {
    final rows = await (await _db).rawQuery(
      'SELECT offset,method,compressed,size,crc FROM epub_entries WHERE document_id = ? AND path = ?',
      [id, path],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    return (
      offset: row['offset'] as int,
      method: row['method'] as int,
      compressed: row['compressed'] as int,
      size: row['size'] as int,
      crc: row['crc'] as int,
    );
  }

  Future<Map<String, Object?>?> bookByDocumentId(String documentId) async {
    final db = await _db;
    final rows = await db.rawQuery('''
      SELECT books.*, (SELECT content_hash FROM documents WHERE id = books.document_id) AS content_hash,
        EXISTS (SELECT 1 FROM epub_entries WHERE document_id = books.document_id) AS indexed_epub
      FROM books WHERE document_id = ?
    ''', [documentId]);
    return rows.singleOrNull;
  }

  Future<List<Map<String, Object?>>> bookmarksForDocument(
    String documentId,
  ) async {
    final db = await _db;
    return db.query(
      'book_bookmarks',
      where: 'document_id = ?',
      whereArgs: [documentId],
      orderBy: 'created_at DESC',
    );
  }

  Future<void> insertBookmark(BookBookmarkRecord record) async {
    final db = await _db;
    await db.insert(
      'book_bookmarks',
      record.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteBookmark(String bookmarkId) async {
    final db = await _db;
    await db.delete(
      'book_bookmarks',
      where: 'id = ?',
      whereArgs: [bookmarkId],
    );
  }

  Future<List<Map<String, Object?>>> rssDocuments() async {
    final db = await _db;
    return db.rawQuery('''
      SELECT d.folder_id, d.name, d.source_url, d.relative_path,
             d.content_hash, d.updated_at, f.marker
      FROM documents d
      JOIN folders f ON f.id = d.folder_id
      WHERE d.kind = 'rss' AND d.is_primary = 1
      ORDER BY d.updated_at DESC
    ''');
  }

  Future<void> upsertRss({
    required FolderRecord folder,
    required DocumentRecord document,
    required Future<void> Function() writeFile,
  }) async {
    final db = await _db;
    await db.transaction((transaction) async {
      await transaction.insert(
        'folders',
        folder.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await transaction.insert(
        'documents',
        document.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await writeFile();
    });
  }

  Future<Map<String, Object?>?> folder(String folderId) async {
    final db = await _db;
    final rows = await db.query(
      'folders',
      where: 'id = ?',
      whereArgs: [folderId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<void> updateDocument(
    DocumentRecord document, {
    Future<void> Function()? writeFile,
    String? expectedHash,
    int? expectedUpdatedAt,
    BookRecord? book,
    List<ResourceRecord> resources = const [],
    List<String>? replacedBlobs,
  }) async {
    final db = await _db;
    await db.transaction((transaction) async {
      final count = await transaction.update(
        'documents',
        document.toMap(),
        where: 'id = ? AND folder_id = ? AND relative_path = ?'
            '${expectedHash == null ? "" : " AND content_hash = ?"}'
            '${expectedUpdatedAt == null ? "" : " AND updated_at = ?"}',
        whereArgs: [
          document.id,
          document.folderId,
          document.relativePath,
          ?expectedHash,
          ?expectedUpdatedAt,
        ],
      );
      if (count != 1) throw const DocumentSaveConflict();
      await transaction.rawUpdate(
        'UPDATE folders SET name = CASE WHEN single = 1 THEN ? ELSE name END, '
        'updated_at = ? WHERE id = ?',
        [document.name, document.updatedAt.millisecondsSinceEpoch, document.folderId],
      );
      if (book != null) await _writeBook(transaction, book);
      for (final resource in resources) {
        final old = await _upsertResource(transaction, resource);
        if (old != null) replacedBlobs?.add(old);
      }
      if (writeFile != null) await writeFile();
    });
  }

  /// 将文档索引切换到另一个文件夹。文件写入在同一事务回调中执行，
  /// 写盘失败时数据库修改会回滚。
  Future<void> moveDocument({
    required DocumentRecord document,
    required String sourceFolderId,
    required List<ResourceRecord> resources,
    required Future<void> Function() writeFiles,
  }) async {
    final db = await _db;
    await db.transaction((transaction) async {
      final oldResourceCount =
          Sqflite.firstIntValue(
            await transaction.rawQuery(
              'SELECT COUNT(*) FROM resources WHERE document_id = ?',
              [document.id],
            ),
          ) ??
          0;
      await transaction.update(
        'documents',
        document.toMap(),
        where: 'id = ?',
        whereArgs: [document.id],
      );
      await transaction.delete(
        'resources',
        where: 'document_id = ?',
        whereArgs: [document.id],
      );
      for (final resource in resources) {
        await transaction.insert('resources', resource.toMap());
      }
      await transaction.rawUpdate(
        '''
        UPDATE folders
        SET entry_count = MAX(0, entry_count - ?), updated_at = ?
        WHERE id = ?
        ''',
        [
          1 + oldResourceCount,
          document.updatedAt.millisecondsSinceEpoch,
          sourceFolderId,
        ],
      );
      await transaction.rawUpdate(
        '''
        UPDATE folders
        SET entry_count = entry_count + ?, updated_at = ?
        WHERE id = ?
        ''',
        [
          1 + resources.length,
          document.updatedAt.millisecondsSinceEpoch,
          document.folderId,
        ],
      );
      await writeFiles();
    });
  }

  /// 将一个未绑定文档的包资源切换到另一个根文件夹，并同步两侧计数。
  Future<void> moveResource({
    required ResourceRecord resource,
    required String sourceFolderId,
    required Future<void> Function() writeFile,
  }) async {
    final db = await _db;
    await db.transaction((transaction) async {
      await transaction.update(
        'resources',
        resource.toMap(),
        where: 'id = ?',
        whereArgs: [resource.id],
      );
      if (sourceFolderId != resource.folderId) {
        final now = DateTime.now().millisecondsSinceEpoch;
        await transaction.rawUpdate(
          '''
          UPDATE folders
          SET entry_count = MAX(0, entry_count - 1), updated_at = ?
          WHERE id = ?
          ''',
          [now, sourceFolderId],
        );
        await transaction.rawUpdate(
          '''
          UPDATE folders
          SET entry_count = entry_count + 1, updated_at = ?
          WHERE id = ?
          ''',
          [now, resource.folderId],
        );
      }
      await writeFile();
    });
  }

  /// 插入或更新单条资源记录；若覆盖的旧记录指向不同的 CAS [blob_path]，
  /// 返回该旧路径供调用方按引用计数清理。
  Future<String?> upsertResource(ResourceRecord resource) async {
    final db = await _db;
    return db.transaction((txn) => _upsertResource(txn, resource));
  }

  static Future<String?> _upsertResource(
    DatabaseExecutor transaction,
    ResourceRecord resource,
  ) async {
    final previous = await transaction.query(
      'resources',
      columns: const ['id', 'blob_path'],
      where: 'relative_path = ?',
      whereArgs: [resource.relativePath],
      limit: 1,
    );
    final oldBlob = previous.isEmpty
        ? null
        : previous.first['blob_path'] as String?;
    await transaction.insert(
      'resources',
      resource.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    if (previous.isEmpty) {
      await transaction.rawUpdate(
        'UPDATE folders SET entry_count = entry_count + 1 WHERE id = ?',
        [resource.folderId],
      );
    }
    return oldBlob != null && oldBlob != resource.blobPath ? oldBlob : null;
  }

  Future<String?> deleteResourceByRelativePath(String relativePath) async {
    final db = await _db;
    return db.transaction((transaction) async {
      final rows = await transaction.query(
        'resources',
        columns: const ['id', 'folder_id', 'blob_path'],
        where: 'relative_path = ?',
        whereArgs: [relativePath],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      final row = rows.first;
      await transaction.delete(
        'resources',
        where: 'id = ?',
        whereArgs: [row['id']],
      );
      await transaction.rawUpdate(
        '''
        UPDATE folders
        SET entry_count = MAX(0, entry_count - 1)
        WHERE id = ?
        ''',
        [row['folder_id']],
      );
      return row['blob_path'] as String?;
    });
  }

  Future<void> deleteDocument(String documentId, String folderId) async {
    final db = await _db;
    await db.transaction((transaction) async {
      final resourceCount =
          Sqflite.firstIntValue(
            await transaction.rawQuery(
              'SELECT COUNT(*) FROM resources WHERE document_id = ?',
              [documentId],
            ),
          ) ??
          0;
      await transaction.delete(
        'resources',
        where: 'document_id = ?',
        whereArgs: [documentId],
      );
      await transaction.delete(
        'documents',
        where: 'id = ?',
        whereArgs: [documentId],
      );
      await transaction.rawUpdate(
        '''
        UPDATE folders
        SET entry_count = MAX(0, entry_count - ?), updated_at = ?
        WHERE id = ?
      ''',
        [1 + resourceCount, DateTime.now().millisecondsSinceEpoch, folderId],
      );
    });
  }

  Future<void> renameFolder(String folderId, String name) async {
    final db = await _db;
    await db.update(
      'folders',
      {'name': name, 'updated_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [folderId],
    );
  }

  /// 原子重命名根文件夹内的嵌套逻辑子目录及其全部后代文档与显式子目录路径。
  Future<void> renameSubfolderPaths({
    required String rootId,
    required String oldLogicalPath,
    required String newLogicalPath,
    required String newName,
    required DateTime updatedAt,
  }) async {
    final db = await _db;
    final ts = updatedAt.millisecondsSinceEpoch;
    final oldPrefix = '$oldLogicalPath/';
    final newPrefix = '$newLogicalPath/';
    await db.transaction((transaction) async {
      final docRows = await transaction.query(
        'documents',
        columns: const ['id', 'logical_path'],
        where: 'folder_id = ?',
        whereArgs: [rootId],
      );
      for (final row in docRows) {
        final logical = row['logical_path'] as String?;
        if (logical == null || !logical.startsWith(oldPrefix)) continue;
        final updatedLogical = '$newPrefix${logical.substring(oldPrefix.length)}';
        await transaction.update(
          'documents',
          {'logical_path': updatedLogical, 'updated_at': ts},
          where: 'id = ?',
          whereArgs: [row['id']],
        );
      }

      final nestedRows = await transaction.rawQuery(
        '''
        WITH RECURSIVE descendants AS (
          SELECT id, name, logical_path FROM folders WHERE parent_id = ?
          UNION ALL
          SELECT child.id, child.name, child.logical_path
          FROM folders child
          JOIN descendants parent ON child.parent_id = parent.id
        )
        SELECT id, name, logical_path FROM descendants
        ''',
        [rootId],
      );
      for (final row in nestedRows) {
        final logical = row['logical_path'] as String?;
        if (logical == null) continue;
        if (logical == oldLogicalPath) {
          await transaction.update(
            'folders',
            {
              'name': newName,
              'logical_path': newLogicalPath,
              'updated_at': ts,
            },
            where: 'id = ?',
            whereArgs: [row['id']],
          );
        } else if (logical.startsWith(oldPrefix)) {
          final updatedLogical =
              '$newPrefix${logical.substring(oldPrefix.length)}';
          await transaction.update(
            'folders',
            {'logical_path': updatedLogical, 'updated_at': ts},
            where: 'id = ?',
            whereArgs: [row['id']],
          );
        }
      }

      await transaction.update(
        'folders',
        {'updated_at': ts},
        where: 'id = ?',
        whereArgs: [rootId],
      );
    });
  }

  Future<void> updateRootFolderSortOrder(List<String> orderedFolderIds) async {
    if (orderedFolderIds.isEmpty) return;
    final db = await _db;
    await db.transaction((transaction) async {
      for (var i = 0; i < orderedFolderIds.length; i++) {
        await transaction.update(
          'folders',
          {'sort_order': i},
          where: 'id = ?',
          whereArgs: [orderedFolderIds[i]],
        );
      }
    });
  }

  Future<void> updateDocumentSortOrder(List<String> orderedDocumentIds) async {
    if (orderedDocumentIds.isEmpty) return;
    final db = await _db;
    await db.transaction((transaction) async {
      for (var i = 0; i < orderedDocumentIds.length; i++) {
        await transaction.update(
          'documents',
          {'sort_order': i},
          where: 'id = ?',
          whereArgs: [orderedDocumentIds[i]],
        );
      }
    });
  }

  /// 持久化同一父级下的子目录顺序；若存在由导入包文档逻辑路径推导的隐式子目录，
  /// 会在同一事务内自动补齐 folders 记录再写入 sort_order。
  Future<void> updateSubfolderSortOrder({
    required String rootId,
    required List<String> orderedSubfolderPaths,
    required DateTime updatedAt,
  }) async {
    if (orderedSubfolderPaths.isEmpty) return;
    final db = await _db;
    await db.transaction((transaction) async {
      final rootRows = await transaction.query(
        'folders',
        columns: ['category', 'relative_path'],
        where: 'id = ?',
        whereArgs: [rootId],
        limit: 1,
      );
      if (rootRows.isEmpty) return;
      final rootCategory = rootRows.first['category']! as String;
      final rootRelativePath = rootRows.first['relative_path']! as String;

      final existingRows = await transaction.rawQuery(
        '''
        WITH RECURSIVE descendants AS (
          SELECT id, logical_path FROM folders WHERE parent_id = ?
          UNION ALL
          SELECT child.id, child.logical_path
          FROM folders child
          JOIN descendants parent ON child.parent_id = parent.id
        )
        SELECT id, logical_path FROM descendants
        ''',
        [rootId],
      );
      final pathToId = <String, String>{
        for (final row in existingRows)
          if ((row['logical_path'] as String?)?.isNotEmpty ?? false)
            row['logical_path']! as String: row['id']! as String,
      };

      final ts = updatedAt.millisecondsSinceEpoch;
      var seq = 0;
      Future<String> ensureSubfolderRow(String logicalPath) async {
        final existing = pathToId[logicalPath];
        if (existing != null) return existing;
        final slash = logicalPath.lastIndexOf('/');
        final parentPath = slash < 0 ? '' : logicalPath.substring(0, slash);
        final segmentName = slash < 0
            ? logicalPath
            : logicalPath.substring(slash + 1);
        final parentId = parentPath.isEmpty
            ? rootId
            : await ensureSubfolderRow(parentPath);
        final id = '$ts-${seq++}-sub';
        await transaction.insert('folders', {
          'id': id,
          'category': rootCategory,
          'name': segmentName,
          'single': 0,
          'marker': 'user-subfolder',
          'relative_path': '$rootRelativePath/.subfolders/$id',
          'entry_count': 0,
          'created_at': ts,
          'updated_at': ts,
          'parent_id': parentId,
          'logical_path': logicalPath,
        });
        pathToId[logicalPath] = id;
        return id;
      }

      for (var i = 0; i < orderedSubfolderPaths.length; i++) {
        final path = orderedSubfolderPaths[i];
        if (path.isEmpty) continue;
        final id = await ensureSubfolderRow(path);
        await transaction.update(
          'folders',
          {'sort_order': i},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    });
  }

  Future<void> deleteFolder(String folderId) async {
    final db = await _db;
    await db.delete('folders', where: 'id = ?', whereArgs: [folderId]);
  }

  Future<void> close() async {
    await _database?.close();
    _database = null;
  }
}
