import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;
import 'package:moyue_application/core/moyue_error_log.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/services/text_decoder.dart';
import 'package:rss_dart/dart_rss.dart';

enum FeedRefreshPhase { connecting, downloading, parsing, completed }

enum FeedLoadFailure {
  notFound,
  accessDenied,
  server,
  timeout,
  tooLarge,
  invalidFeed,
  network,
}

class FeedRefreshProgress {
  const FeedRefreshProgress({
    required this.phase,
    this.fraction,
    this.hasExactRatio = false,
    this.receivedBytes = 0,
    this.totalBytes,
  });

  final FeedRefreshPhase phase;

  /// Null while indeterminate (connecting); 0.0..1.0 during download/parse/done.
  final double? fraction;

  /// True when derived from an explicit HTTP `Content-Length` header.
  final bool hasExactRatio;
  final int receivedBytes;
  final int? totalBytes;
}

class FeedLoadResult {
  const FeedLoadResult({
    required this.title,
    required this.articles,
    required this.rawBody,
    this.siteUrl,
    this.iconUrl,
    this.failure,
  });
  final String title;
  final List<FeedArticle> articles;
  final String rawBody;
  final Uri? siteUrl;
  final Uri? iconUrl;
  final FeedLoadFailure? failure;
}

class RssService {
  RssService({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  static const int _maxFeedBytes = 8 * 1024 * 1024;
  static const int _isolateParseThresholdBytes = 32 * 1024;
  static const Duration _progressMinInterval = Duration(milliseconds: 60);
  static const Duration _maxDownloadDuration = Duration(seconds: 30);

  Future<FeedLoadResult> load(
    FeedSource source, {
    void Function(FeedRefreshProgress progress)? onProgress,
  }) async {
    try {
      onProgress?.call(
        const FeedRefreshProgress(phase: FeedRefreshPhase.connecting),
      );
      final request = http.Request('GET', source.url)
        ..headers.addAll(const {
          'accept': 'application/rss+xml, application/atom+xml, text/xml',
          'user-agent': 'Moyue/1.0 RSS Reader',
        });
      final response = await _client
          .send(request)
          .timeout(const Duration(seconds: 12));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.stream.listen(null).cancel();
        logMoyueFailure(
          'Load RSS feed',
          'HTTP ${response.statusCode}',
          StackTrace.current,
        );
        return FeedLoadResult(
          title: source.title,
          articles: const [],
          rawBody: '',
          failure: switch (response.statusCode) {
            404 || 410 => FeedLoadFailure.notFound,
            401 || 403 => FeedLoadFailure.accessDenied,
            _ => FeedLoadFailure.server,
          },
        );
      }

      final contentLength = response.contentLength;
      final hasExact = contentLength != null && contentLength > 0;
      if (hasExact && contentLength > _maxFeedBytes) {
        await response.stream.listen(null).cancel();
        return FeedLoadResult(
          title: source.title,
          articles: const [],
          rawBody: '',
          failure: FeedLoadFailure.tooLarge,
        );
      }
      final builder = BytesBuilder(copy: false);
      var received = 0;
      final totalWatch = Stopwatch()..start();
      final progressWatch = Stopwatch()..start();
      var lastReportedFraction = 0.08;

      onProgress?.call(
        FeedRefreshProgress(
          phase: FeedRefreshPhase.downloading,
          fraction: 0.08,
          hasExactRatio: hasExact,
          receivedBytes: 0,
          totalBytes: hasExact ? contentLength : null,
        ),
      );

      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 12),
      )) {
        if (totalWatch.elapsed > _maxDownloadDuration) {
          return FeedLoadResult(
            title: source.title,
            articles: const [],
            rawBody: '',
            failure: FeedLoadFailure.timeout,
          );
        }
        received += chunk.length;
        if (received > _maxFeedBytes) {
          return FeedLoadResult(
            title: source.title,
            articles: const [],
            rawBody: '',
            failure: FeedLoadFailure.tooLarge,
          );
        }
        builder.add(chunk);
        final double fraction;
        if (hasExact) {
          final raw = (received / contentLength).clamp(0.0, 1.0);
          fraction = 0.08 + raw * 0.82;
        } else {
          final estimated = 1.0 - math.exp(-received / 65536.0);
          fraction = 0.12 + estimated * 0.76;
        }
        final clamped = fraction.clamp(0.08, 0.90);
        final shouldEmit =
            progressWatch.elapsed >= _progressMinInterval ||
            (clamped - lastReportedFraction).abs() >= 0.04;
        if (shouldEmit) {
          progressWatch.reset();
          lastReportedFraction = clamped;
          onProgress?.call(
            FeedRefreshProgress(
              phase: FeedRefreshPhase.downloading,
              fraction: clamped,
              hasExactRatio: hasExact,
              receivedBytes: received,
              totalBytes: hasExact ? contentLength : null,
            ),
          );
        }
      }

      onProgress?.call(
        FeedRefreshProgress(
          phase: FeedRefreshPhase.parsing,
          fraction: 0.94,
          hasExactRatio: hasExact,
          receivedBytes: received,
          totalBytes: hasExact ? contentLength : null,
        ),
      );
      final bytes = builder.takeBytes();
      try {
        if (bytes.length >= _isolateParseThresholdBytes) {
          return await compute(_decodeAndParseFeedInIsolate, (
            source: source,
            bytes: bytes,
          ));
        }
        return parse(source, decodeImportedText(bytes));
      } on Object catch (error, stack) {
        logMoyueFailure('Parse RSS feed', error, stack);
        return _failure(source, FeedLoadFailure.invalidFeed);
      }
    } on TimeoutException catch (error, stack) {
      logMoyueFailure('RSS request timed out', error, stack);
      return _failure(source, FeedLoadFailure.timeout);
    } on Object catch (error, stack) {
      logMoyueFailure('Load RSS feed', error, stack);
      return _failure(source, FeedLoadFailure.network);
    }
  }

  FeedLoadResult _failure(FeedSource source, FeedLoadFailure failure) =>
      FeedLoadResult(
        title: source.title,
        articles: const [],
        rawBody: '',
        failure: failure,
      );

  Future<FeedLoadResult> parseAsync(FeedSource source, String body) {
    if (body.length >= _isolateParseThresholdBytes) {
      return compute(_parseFeedTextInIsolate, (source: source, body: body));
    }
    return Future<FeedLoadResult>.value(parse(source, body));
  }

  FeedLoadResult parse(FeedSource source, String body) =>
      parseFeed(source, body);

  static FeedLoadResult parseFeed(FeedSource source, String body) {
    if (_looksLikeAtom(body)) {
      final feed = AtomFeed.parse(body);
      final sourceTitle = _clean(feed.title) ?? source.title;
      final siteUrl = _resolveHttpUri(
        _pickAtomLink(feed.links),
        base: source.url,
      );
      final iconUrl = _resolveHttpUri(
        _clean(feed.icon) ?? _clean(feed.logo),
        base: siteUrl ?? source.url,
      );
      return FeedLoadResult(
        title: sourceTitle,
        rawBody: body,
        siteUrl: siteUrl,
        iconUrl: iconUrl,
        articles: feed.items
            .take(30)
            .map((item) {
              final link = _pickAtomLink(item.links);
              final rawHtml = _clean(item.content) ?? _clean(item.summary);
              final author = item.authors
                  .map((person) => _clean(person.name))
                  .whereType<String>()
                  .firstOrNull;
              return FeedArticle(
                id: item.id ?? link ?? '${source.id}-${item.title}',
                sourceId: source.id,
                sourceTitle: sourceTitle,
                title: _clean(item.title) ?? '',
                summary: _plainText(item.summary ?? item.content ?? ''),
                link: link == null ? null : Uri.tryParse(link),
                publishedAt: DateTime.tryParse(
                  item.updated ?? item.published ?? '',
                ),
                contentHtml: rawHtml,
                author: author,
              );
            })
            .toList(growable: false),
      );
    }

    final feed = RssFeed.parse(body);
    final sourceTitle = _clean(feed.title) ?? source.title;
    final siteUrl = _resolveHttpUri(_clean(feed.link), base: source.url);
    final iconUrl = _resolveHttpUri(
      _clean(feed.image?.url),
      base: siteUrl ?? source.url,
    );
    return FeedLoadResult(
      title: sourceTitle,
      rawBody: body,
      siteUrl: siteUrl,
      iconUrl: iconUrl,
      articles: feed.items
          .take(30)
          .map((item) {
            final encoded = _clean(item.content?.value);
            final description = _clean(item.description);
            final rawHtml = encoded ?? description;
            final author = _clean(item.dc?.creator) ?? _clean(item.author);
            return FeedArticle(
              id: item.guid ?? item.link ?? '${source.id}-${item.title}',
              sourceId: source.id,
              sourceTitle: sourceTitle,
              title: _clean(item.title) ?? '',
              summary: _plainText(description ?? encoded ?? ''),
              link: item.link == null ? null : Uri.tryParse(item.link!),
              publishedAt: _parseRssDate(item.pubDate),
              contentHtml: rawHtml,
              author: author,
            );
          })
          .toList(growable: false),
    );
  }

  static Uri? _resolveHttpUri(String? raw, {required Uri base}) {
    final cleaned = _clean(raw);
    if (cleaned == null) return null;
    final parsed = Uri.tryParse(cleaned);
    if (parsed == null) return null;
    final resolved = parsed.hasScheme ? parsed : base.resolveUri(parsed);
    if ((resolved.scheme == 'http' || resolved.scheme == 'https') &&
        resolved.host.isNotEmpty) {
      return resolved;
    }
    return null;
  }

  static String? _pickAtomLink(List<AtomLink> links) {
    if (links.isEmpty) return null;
    for (final link in links) {
      final rel = link.rel?.toLowerCase();
      if ((rel == null || rel.isEmpty || rel == 'alternate') &&
          _clean(link.href) != null) {
        return link.href!.trim();
      }
    }
    return _clean(links.first.href);
  }

  static bool _looksLikeAtom(String value) {
    final prefix = value.substring(0, value.length.clamp(0, 600)).toLowerCase();
    return prefix.contains('<feed') && prefix.contains('atom');
  }

  static String _plainText(String value) {
    final text = (html_parser.parseFragment(value).text ?? '').trim();
    return text.replaceAll(RegExp(r'\s+'), ' ');
  }

  static String? _clean(String? value) {
    final clean = value?.trim();
    return clean == null || clean.isEmpty ? null : clean;
  }

  static DateTime? _parseRssDate(String? value) {
    final clean = _clean(value);
    if (clean == null) return null;
    final iso = DateTime.tryParse(clean);
    if (iso != null) return iso;
    // RFC 822 / RFC 2822: e.g. "Mon, 17 Aug 2026 09:41:00 +0800" or "GMT".
    final match = RegExp(
      r'^(?:[A-Za-z]{3},\s*)?(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})\s+(\d{2}):(\d{2})(?::(\d{2}))?\s*(GMT|UTC|[+-]\d{4})?$',
      caseSensitive: false,
    ).firstMatch(clean);
    if (match == null) return null;
    const months = {
      'jan': 1,
      'feb': 2,
      'mar': 3,
      'apr': 4,
      'may': 5,
      'jun': 6,
      'jul': 7,
      'aug': 8,
      'sep': 9,
      'oct': 10,
      'nov': 11,
      'dec': 12,
    };
    final month = months[match.group(2)!.toLowerCase()];
    if (month == null) return null;
    final day = int.parse(match.group(1)!);
    final year = int.parse(match.group(3)!);
    final hour = int.parse(match.group(4)!);
    final minute = int.parse(match.group(5)!);
    final second = int.parse(match.group(6) ?? '0');
    final tz = match.group(7)?.toUpperCase();
    var utc = DateTime.utc(year, month, day, hour, minute, second);
    if (tz != null && (tz.startsWith('+') || tz.startsWith('-')) && tz.length == 5) {
      final sign = tz.startsWith('+') ? 1 : -1;
      final tzHours = int.tryParse(tz.substring(1, 3)) ?? 0;
      final tzMinutes = int.tryParse(tz.substring(3, 5)) ?? 0;
      utc = utc.subtract(Duration(minutes: sign * (tzHours * 60 + tzMinutes)));
    }
    return utc;
  }

  void dispose() => _client.close();
}

FeedLoadResult _decodeAndParseFeedInIsolate(
  ({FeedSource source, Uint8List bytes}) input,
) => RssService.parseFeed(input.source, decodeImportedText(input.bytes));

FeedLoadResult _parseFeedTextInIsolate(
  ({FeedSource source, String body}) input,
) => RssService.parseFeed(input.source, input.body);

class RssLoadException implements Exception {
  const RssLoadException(this.message);
  final String message;

  @override
  String toString() => message;
}
