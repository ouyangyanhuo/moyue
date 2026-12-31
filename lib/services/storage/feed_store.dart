import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../models/feed_models.dart';
import '../../native/hash.dart';
import '../database/index_models.dart';
import '../database/moyue_index_database.dart';
import 'package_file_store_base.dart';

class FeedStore {
  FeedStore(this._files, this._open);
  final PackageFileStore _files;
  final Future<MoyueIndexDatabase> Function() _open;
  Future<MoyueIndexDatabase> get index => _open();

  static const String _rssDefaultMarker = 'rss-feed';
  static const String _rssCustomTitleMarker = 'rss-feed:custom-title';
  static final String _emptyContentHash = sha256.convert(const []).toString();

  Future<List<FeedSource>> loadFeedSources() async {
    final rows = await (await index).rssDocuments();
    return rows
        .map((row) {
          final marker = row['marker'] as String?;
          final contentHash = row['content_hash'] as String?;
          final updatedAtMs = row['updated_at'] as int?;
          final hasCachedXml =
              contentHash != null && contentHash != _emptyContentHash;
          return FeedSource(
            id: row['folder_id']! as String,
            title: row['name']! as String,
            url: Uri.parse(row['source_url']! as String),
            rawFilePath: row['relative_path']! as String,
            hasCustomTitle: marker == _rssCustomTitleMarker,
            indexHash: hasCachedXml ? contentHash : null,
            lastRefreshedAt: hasCachedXml && updatedAtMs != null
                ? DateTime.fromMillisecondsSinceEpoch(updatedAtMs)
                : null,
          );
        })
        .toList(growable: false);
  }

  Future<FeedSource> saveFeed(FeedSource source, String xml) async {
    final now = DateTime.now();
    final folderId = source.id;
    final folderPath = 'rss/$folderId';
    final relativePath = '$folderPath/feed.xml';
    final data = Uint8List.fromList(utf8.encode(xml));
    final folder = FolderRecord(
      id: folderId,
      category: 'rss',
      name: source.title,
      single: true,
      marker: source.hasCustomTitle ? _rssCustomTitleMarker : _rssDefaultMarker,
      relativePath: folderPath,
      entryCount: 1,
      createdAt: now,
      updatedAt: now,
    );
    final document = DocumentRecord(
      id: '$folderId-feed',
      folderId: folderId,
      name: source.title,
      kind: 'rss',
      relativePath: relativePath,
      logicalPath: 'feed.xml',
      isPrimary: true,
      contentHash: await MoyueHash.bytes(data),
      createdAt: now,
      updatedAt: now,
      sourceUrl: source.url.toString(),
    );
    await (await index).upsertRss(
      folder: folder,
      document: document,
      writeFile: () => _files.writeFiles({relativePath: data}),
    );
    return source.copyWith(
      rawFilePath: relativePath,
      indexHash: document.contentHash,
      lastRefreshedAt: xml.isEmpty ? null : now,
      clearLastRefreshedAt: xml.isEmpty,
    );
  }

  Future<String?> readFeed(FeedSource source) async {
    final path = source.rawFilePath;
    if (path == null) return null;
    try {
      return await _files.readText(path);
    } on Object {
      return null;
    }
  }

  Future<Uint8List?> readFeedIcon(FeedSource source) async {
    try {
      final bytes = await _files.readBytes('rss/${source.id}/icon.bin');
      return bytes.isEmpty ? null : bytes;
    } on Object {
      return null;
    }
  }

  Future<void> saveFeedIcon(FeedSource source, Uint8List bytes) async {
    if (bytes.isEmpty) return;
    await _files.writeFiles({'rss/${source.id}/icon.bin': bytes});
  }

  Future<void> deleteFeed(FeedSource source) async {
    final folder = await (await index).folder(source.id);
    if (folder == null) return;
    await _files.deleteFolder(folder['relative_path']! as String);
    await (await index).deleteFolder(source.id);
  }
}
