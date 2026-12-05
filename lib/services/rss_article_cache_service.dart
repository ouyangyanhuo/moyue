import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:moyue_application/models/rss_reader_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persists extracted RSS articles locally (LRU cache) and remembers the user's
/// pure-text vs. illustrated RSS reading preference.
class RssArticleCacheService {
  RssArticleCacheService._();

  static final instance = RssArticleCacheService._();

  static const _indexKey = 'rss.reader.cache.index.v2';
  static const _entryPrefix = 'rss.reader.cache.entry.v2.';
  static const _textOnlyKey = 'rss.reader.text_only_mode';
  static const _savedLinksKey = 'rss.reader.saved_library_index.v1';
  static const _maxEntries = 40;
  static const Duration _ioTimeout = Duration(seconds: 2);

  final Map<String, RssReaderArticle> _memory = {};
  Map<String, String>? _savedLinks;
  bool? _textOnlyMode;

  SharedPreferencesAsync get _store => SharedPreferencesAsync();

  /// Computes a stable key for linking an RSS article to a saved library copy.
  static String articleIndexKey({required String articleId, Uri? link}) {
    if (link != null && (link.scheme == 'http' || link.scheme == 'https')) {
      final normalized = link.removeFragment().toString().trim();
      if (normalized.isNotEmpty) return 'url:$normalized';
    }
    return 'id:${articleId.trim()}';
  }

  String _storageKey(String articleId) {
    final digest = sha256.convert(utf8.encode(articleId)).toString();
    return '$_entryPrefix${digest.substring(0, 24)}';
  }

  Future<bool> readTextOnlyMode() async {
    final cached = _textOnlyMode;
    if (cached != null) return cached;
    try {
      final stored = await _store
          .getBool(_textOnlyKey)
          .timeout(_ioTimeout);
      return _textOnlyMode = stored ?? false;
    } on Object {
      return _textOnlyMode ?? false;
    }
  }

  Future<void> writeTextOnlyMode(bool value) async {
    _textOnlyMode = value;
    try {
      await _store.setBool(_textOnlyKey, value).timeout(_ioTimeout);
    } on Object {
      // Non-critical UI preference; ignore storage errors or timeouts.
    }
  }

  Future<RssReaderArticle?> readArticle(String articleId) async {
    final cached = _memory[articleId];
    if (cached != null) {
      return cached.copyWith(origin: RssContentOrigin.cache);
    }
    try {
      final raw = await _store
          .getString(_storageKey(articleId))
          .timeout(_ioTimeout);
      if (raw == null || raw.isEmpty) return null;
      final parsed = RssReaderArticle.decodeJson(raw);
      if (parsed == null) return null;
      _memory[articleId] = parsed;
      return parsed.copyWith(origin: RssContentOrigin.cache);
    } on Object {
      return null;
    }
  }

  Future<void> writeArticle(RssReaderArticle article) async {
    if (article.blocks.isEmpty ||
        article.origin == RssContentOrigin.summaryFallback) {
      return;
    }
    _memory[article.articleId] = article;
    try {
      final key = _storageKey(article.articleId);
      await _store
          .setString(key, article.encodeJson())
          .timeout(_ioTimeout);

      final index = List<String>.from(
        (await _store.getStringList(_indexKey).timeout(_ioTimeout)) ?? const [],
      );
      index.remove(key);
      index.insert(0, key);
      while (index.length > _maxEntries) {
        final evicted = index.removeLast();
        await _store.remove(evicted).timeout(_ioTimeout);
      }
      await _store.setStringList(_indexKey, index).timeout(_ioTimeout);
    } on Object {
      // Cache write failure should never interrupt reading.
    }
  }

  Future<void> removeArticle(String articleId) async {
    _memory.remove(articleId);
    try {
      final key = _storageKey(articleId);
      await _store.remove(key).timeout(_ioTimeout);
      final index = List<String>.from(
        (await _store.getStringList(_indexKey).timeout(_ioTimeout)) ?? const [],
      );
      if (index.remove(key)) {
        await _store.setStringList(_indexKey, index).timeout(_ioTimeout);
      }
    } on Object {
      // Ignore cache cleanup errors.
    }
  }

  Future<Map<String, String>> _loadSavedLinks() async {
    final cached = _savedLinks;
    if (cached != null) return cached;
    try {
      final raw = await _store
          .getString(_savedLinksKey)
          .timeout(_ioTimeout);
      if (raw == null || raw.isEmpty) {
        return _savedLinks = <String, String>{};
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return _savedLinks = <String, String>{};
      final map = <String, String>{};
      for (final entry in decoded.entries) {
        if (entry.key is String &&
            entry.value is String &&
            (entry.key as String).isNotEmpty &&
            (entry.value as String).isNotEmpty) {
          map[entry.key as String] = entry.value as String;
        }
      }
      return _savedLinks = map;
    } on Object {
      return _savedLinks = <String, String>{};
    }
  }

  Future<void> _persistSavedLinks(Map<String, String> links) async {
    try {
      await _store
          .setString(_savedLinksKey, jsonEncode(links))
          .timeout(_ioTimeout);
    } on Object {
      // Non-fatal persistence error.
    }
  }

  Future<String?> readSavedDocumentId(String articleKey) async {
    final links = await _loadSavedLinks();
    return links[articleKey];
  }

  Future<bool> hasRssLinkForDocument(String documentId) async {
    if (documentId.isEmpty) return false;
    final links = await _loadSavedLinks();
    return links.values.contains(documentId);
  }

  Future<void> linkSavedDocument({
    required String articleKey,
    required String documentId,
  }) async {
    if (articleKey.isEmpty || documentId.isEmpty) return;
    final links = await _loadSavedLinks();
    links[articleKey] = documentId;
    await _persistSavedLinks(links);
  }

  Future<void> unlinkByArticleKey(String articleKey) async {
    final links = await _loadSavedLinks();
    if (links.remove(articleKey) != null) {
      await _persistSavedLinks(links);
    }
  }

  Future<void> unlinkByDocumentId(String documentId) async {
    if (documentId.isEmpty) return;
    final links = await _loadSavedLinks();
    final before = links.length;
    links.removeWhere((_, value) => value == documentId);
    if (links.length != before) {
      await _persistSavedLinks(links);
    }
  }

  void clearMemoryCache() {
    _memory.clear();
    _savedLinks = null;
    _textOnlyMode = null;
  }
}
