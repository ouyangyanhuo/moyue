part of 'moyue_index_database.dart';

Future<void> _createFeedIndex(Database db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS rss_feed_index (
      source_id TEXT PRIMARY KEY REFERENCES folders(id) ON DELETE CASCADE,
      content_hash TEXT NOT NULL, site_url TEXT, icon_url TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS rss_articles (
      source_id TEXT NOT NULL REFERENCES rss_feed_index(source_id) ON DELETE CASCADE,
      ordinal INTEGER NOT NULL, article_id TEXT NOT NULL,
      title TEXT NOT NULL, summary TEXT NOT NULL, link TEXT,
      published_at TEXT, author TEXT, body TEXT,
      PRIMARY KEY(source_id, ordinal)
    )
  ''');
}

extension FeedIndex on MoyueIndexDatabase {
  Future<void> indexFeed(FeedSource source, List<FeedArticle> items) async {
    if (source.indexHash == null) return;
    await (await _db).transaction((tx) async {
      // A delayed parse must never resurrect a deleted or refreshed subscription.
      final current = await tx.query(
        'documents',
        columns: ['id'],
        where: "folder_id = ? AND kind = 'rss' AND content_hash = ? AND source_url = ?",
        whereArgs: [source.id, source.indexHash, source.url.toString()],
      );
      if (current.isEmpty) return;
      await tx.insert('rss_feed_index', {
        'source_id': source.id,
        'content_hash': source.indexHash,
        'site_url': source.siteUrl?.toString(),
        'icon_url': source.iconUrl?.toString(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      final batch = tx.batch();
      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        batch.insert('rss_articles', {
          'source_id': source.id,
          'ordinal': i,
          'article_id': item.id,
          'title': item.title,
          'summary': item.summary,
          'link': item.link?.toString(),
          'published_at': item.publishedAt?.toIso8601String(),
          'author': item.author,
          'body': item.contentHtml,
        });
      }
      await batch.commit(noResult: true);
    });
  }

  Future<Map<String, IndexedFeed>> indexedFeeds(
    List<FeedSource> sources,
  ) async {
    final byId = {for (final source in sources) source.id: source};
    final result = <String, IndexedFeed>{};
    final rows = await (await _db).rawQuery('''
      SELECT f.source_id, f.content_hash, f.site_url, f.icon_url, a.ordinal,
        a.article_id, a.title, a.summary, a.link, a.published_at, a.author,
        a.body IS NOT NULL AS has_body
      FROM rss_feed_index f LEFT JOIN rss_articles a ON a.source_id = f.source_id
      ORDER BY f.source_id, a.ordinal
    ''');
    for (final row in rows) {
      final source = byId[row['source_id']];
      final hash = row['content_hash'] as String;
      if (source == null || hash != source.indexHash) continue;
      final entry = result.putIfAbsent(
        source.id,
        () => (
          source: source.copyWith(
            siteUrl: row['site_url'] == null
                ? null
                : Uri.tryParse(row['site_url'] as String),
            iconUrl: row['icon_url'] == null
                ? null
                : Uri.tryParse(row['icon_url'] as String),
          ),
          articles: <FeedArticle>[],
        ),
      );
      if (row['ordinal'] == null) continue;
      entry.articles.add(
        FeedArticle(
          id: row['article_id'] as String,
          sourceId: source.id,
          sourceTitle: source.title,
          title: row['title'] as String,
          summary: row['summary'] as String,
          link: row['link'] == null
              ? null
              : Uri.tryParse(row['link'] as String),
          publishedAt: DateTime.tryParse(row['published_at'] as String? ?? ''),
          author: row['author'] as String?,
          indexedBody: row['has_body'] == 1
              ? (hash: hash, ordinal: row['ordinal'] as int)
              : null,
        ),
      );
    }
    return result;
  }

  Future<String?> indexedBody(FeedArticle article) async {
    final key = article.indexedBody;
    if (key == null) return null;
    final rows = await (await _db).rawQuery(
      '''
      SELECT a.body FROM rss_articles a JOIN rss_feed_index f ON a.source_id = f.source_id
      WHERE a.source_id = ? AND a.ordinal = ? AND a.article_id = ? AND f.content_hash = ?
    ''',
      [article.sourceId, key.ordinal, article.id, key.hash],
    );
    return rows.isEmpty ? null : rows.single['body'] as String?;
  }
}
