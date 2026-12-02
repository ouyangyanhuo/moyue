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
  static const _maxEntries = 40;

  final Map<String, RssReaderArticle> _memory = {};

  String _storageKey(String articleId) {
    final digest = sha256.convert(utf8.encode(articleId)).toString();
    return '$_entryPrefix${digest.substring(0, 24)}';
  }

  Future<bool> readTextOnlyMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_textOnlyKey) ?? false;
    } on Object {
      return false;
    }
  }

  Future<void> writeTextOnlyMode(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_textOnlyKey, value);
    } on Object {
      // Non-critical UI preference; ignore storage errors.
    }
  }

  Future<RssReaderArticle?> readArticle(String articleId) async {
    final cached = _memory[articleId];
    if (cached != null) {
      return cached.copyWith(origin: RssContentOrigin.cache);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey(articleId));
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
      final prefs = await SharedPreferences.getInstance();
      final key = _storageKey(article.articleId);
      await prefs.setString(key, article.encodeJson());

      final index = List<String>.from(prefs.getStringList(_indexKey) ?? const []);
      index.remove(key);
      index.insert(0, key);
      while (index.length > _maxEntries) {
        final evicted = index.removeLast();
        await prefs.remove(evicted);
      }
      await prefs.setStringList(_indexKey, index);
    } on Object {
      // Cache write failure should never interrupt reading.
    }
  }

  Future<void> removeArticle(String articleId) async {
    _memory.remove(articleId);
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = _storageKey(articleId);
      await prefs.remove(key);
      final index = List<String>.from(prefs.getStringList(_indexKey) ?? const []);
      if (index.remove(key)) {
        await prefs.setStringList(_indexKey, index);
      }
    } on Object {
      // Ignore cache cleanup errors.
    }
  }

  void clearMemoryCache() => _memory.clear();
}
