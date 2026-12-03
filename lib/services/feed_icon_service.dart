import 'dart:convert';
import 'dart:typed_data';

import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;
import 'package:moyue_application/models/feed_models.dart';

/// Fetches, validates, and caches site icons (favicons / feed logos) for RSS
/// subscription sources, returning `null` when no renderable raster icon can be
/// obtained so the UI can cleanly fall back to a text monogram avatar.
class FeedIconService {
  FeedIconService({http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  static final FeedIconService instance = FeedIconService();

  static const int _maxIconBytes = 512 * 1024;
  static const int _maxHtmlHeadBytes = 64 * 1024;
  static const Duration _requestTimeout = Duration(seconds: 5);
  static const Map<String, String> _imageHeaders = {
    'accept': 'image/png, image/webp, image/jpeg, image/x-icon, image/*;q=0.8',
    'user-agent': 'Moyue/1.0 RSS Reader',
  };
  static const Map<String, String> _htmlHeaders = {
    'accept': 'text/html, application/xhtml+xml;q=0.9',
    'user-agent': 'Moyue/1.0 RSS Reader',
  };

  final http.Client _client;
  final bool _ownsClient;
  final Map<String, Uint8List?> _memoryCache = <String, Uint8List?>{};
  final Map<String, Future<Uint8List?>> _inFlight =
      <String, Future<Uint8List?>>{};

  /// Synchronous memory lookup so already-fetched icons appear on frame 0.
  Uint8List? peekCached(String sourceId) => _memoryCache[sourceId];

  /// Clears cached icon bytes for [sourceId] (or all sources if omitted).
  void evict([String? sourceId]) {
    if (sourceId == null) {
      _memoryCache.clear();
    } else {
      _memoryCache.remove(sourceId);
    }
  }

  /// Resolves a renderable raster icon for [source], checking:
  /// 1. In-memory cache (unless [forceRefresh] is true)
  /// 2. Optional disk cache via [readDiskCache] (unless [forceRefresh] is true)
  /// 3. Feed explicit `iconUrl` (`<image>`, `<icon>`, `<logo>`)
  /// 4. Site `<origin>/apple-touch-icon.png` and `<origin>/favicon.ico`
  /// 5. Homepage HTML `<link rel="apple-touch-icon|icon|shortcut icon">`
  Future<Uint8List?> resolveIcon(
    FeedSource source, {
    bool forceRefresh = false,
    Future<Uint8List?> Function(FeedSource source)? readDiskCache,
    Future<void> Function(FeedSource source, Uint8List bytes)? writeDiskCache,
  }) {
    if (!forceRefresh && _memoryCache.containsKey(source.id)) {
      return Future<Uint8List?>.value(_memoryCache[source.id]);
    }
    final existing = _inFlight[source.id];
    if (existing != null && !forceRefresh) {
      return existing;
    }
    final task = _resolveImpl(
      source,
      forceRefresh: forceRefresh,
      readDiskCache: readDiskCache,
      writeDiskCache: writeDiskCache,
    );
    _inFlight[source.id] = task;
    return task.whenComplete(() {
      if (identical(_inFlight[source.id], task)) {
        _inFlight.remove(source.id);
      }
    });
  }

  Future<Uint8List?> _resolveImpl(
    FeedSource source, {
    required bool forceRefresh,
    Future<Uint8List?> Function(FeedSource source)? readDiskCache,
    Future<void> Function(FeedSource source, Uint8List bytes)? writeDiskCache,
  }) async {
    if (!forceRefresh && readDiskCache != null) {
      try {
        final cached = await readDiskCache(source);
        final validated = cached == null
            ? null
            : extractRenderableImageBytes(cached);
        if (validated != null) {
          _memoryCache[source.id] = validated;
          return validated;
        }
      } on Object {
        // Ignore disk cache errors and fall through to network fetch.
      }
    }

    final siteOrigin = _originOf(source.siteUrl) ?? _originOf(source.url);
    final attempted = <String>{};

    // 1. Try explicit feed XML icon/logo and standard well-known paths first.
    final directCandidates = <Uri>[
      if (source.iconUrl != null && _isSupportedCandidateUri(source.iconUrl!))
        source.iconUrl!,
      if (siteOrigin != null) ...[
        siteOrigin.resolve('/apple-touch-icon.png'),
        siteOrigin.resolve('/favicon.ico'),
      ],
    ];

    for (final candidate in directCandidates) {
      final key = candidate.toString();
      if (!attempted.add(key)) continue;
      final bytes = await _fetchIcon(candidate);
      if (bytes != null) {
        return _storeSuccess(source, bytes, writeDiskCache: writeDiskCache);
      }
    }

    // 2. Discover <link rel="...icon..."> from the site homepage <head>.
    if (siteOrigin != null) {
      final discovered = await _discoverIconsFromHomepage(siteOrigin);
      for (final candidate in discovered.take(3)) {
        if (candidate.scheme == 'data') {
          final bytes = _decodeDataIconUri(candidate);
          if (bytes != null) {
            return _storeSuccess(source, bytes, writeDiskCache: writeDiskCache);
          }
          continue;
        }
        final key = candidate.toString();
        if (!attempted.add(key)) continue;
        final bytes = await _fetchIcon(candidate);
        if (bytes != null) {
          return _storeSuccess(source, bytes, writeDiskCache: writeDiskCache);
        }
      }
    }

    _memoryCache[source.id] = null;
    return null;
  }

  Future<Uint8List> _storeSuccess(
    FeedSource source,
    Uint8List bytes, {
    Future<void> Function(FeedSource source, Uint8List bytes)? writeDiskCache,
  }) async {
    _memoryCache[source.id] = bytes;
    if (writeDiskCache != null) {
      try {
        await writeDiskCache(source, bytes);
      } on Object {
        // Disk cache write is best-effort.
      }
    }
    return bytes;
  }

  Future<Uint8List?> _fetchIcon(Uri uri) async {
    try {
      final request = http.Request('GET', uri)..headers.addAll(_imageHeaders);
      final response = await _client.send(request).timeout(_requestTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.stream.drain<void>();
        return null;
      }
      final contentType = (response.headers['content-type'] ?? '')
          .toLowerCase();
      if (contentType.contains('text/html') ||
          contentType.contains('image/svg')) {
        await response.stream.drain<void>();
        return null;
      }
      final contentLength = response.contentLength;
      if (contentLength != null && contentLength > _maxIconBytes) {
        await response.stream.drain<void>();
        return null;
      }
      final bytes = await _readBoundedBytes(
        response.stream,
        maxBytes: _maxIconBytes,
        failOnOverflow: true,
      ).timeout(_requestTimeout);
      if (bytes == null) return null;
      return extractRenderableImageBytes(bytes);
    } on Object {
      return null;
    }
  }

  Future<Uint8List?> _readBoundedBytes(
    Stream<List<int>> stream, {
    required int maxBytes,
    required bool failOnOverflow,
  }) async {
    final builder = BytesBuilder(copy: false);
    var received = 0;
    await for (final chunk in stream) {
      if (failOnOverflow) {
        received += chunk.length;
        if (received > maxBytes) return null;
        builder.add(chunk);
      } else {
        final remaining = maxBytes - received;
        if (remaining <= 0) break;
        if (chunk.length <= remaining) {
          builder.add(chunk);
          received += chunk.length;
        } else {
          builder.add(chunk.sublist(0, remaining));
          received += remaining;
          break;
        }
      }
    }
    return builder.takeBytes();
  }

  Future<List<Uri>> _discoverIconsFromHomepage(Uri siteOrigin) async {
    try {
      final request = http.Request('GET', siteOrigin)
        ..headers.addAll(_htmlHeaders);
      final response = await _client.send(request).timeout(_requestTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.stream.drain<void>();
        return const [];
      }
      final rawBytes = await _readBoundedBytes(
        response.stream,
        maxBytes: _maxHtmlHeadBytes,
        failOnOverflow: false,
      ).timeout(_requestTimeout);
      if (rawBytes == null || rawBytes.isEmpty) return const [];
      final html = utf8.decode(rawBytes, allowMalformed: true);
      final document = html_parser.parse(html);
      final scored = <({int score, Uri uri})>[];
      for (final link in document.querySelectorAll('link[rel][href]')) {
        final rel = (link.attributes['rel'] ?? '').toLowerCase();
        if (!rel.contains('icon')) continue;
        final href = (link.attributes['href'] ?? '').trim();
        if (href.isEmpty) continue;
        final type = (link.attributes['type'] ?? '').toLowerCase();
        if (type.contains('svg') || _looksLikeSvgPath(href)) continue;

        final parsed = Uri.tryParse(href);
        if (parsed == null) continue;
        final resolved = parsed.hasScheme ? parsed : siteOrigin.resolveUri(parsed);
        if (resolved.scheme != 'http' &&
            resolved.scheme != 'https' &&
            resolved.scheme != 'data') {
          continue;
        }
        var score = 0;
        if (rel.contains('apple-touch-icon')) score += 40;
        if (type.contains('png') || resolved.path.toLowerCase().endsWith('.png')) {
          score += 25;
        } else if (type.contains('webp') ||
            resolved.path.toLowerCase().endsWith('.webp')) {
          score += 20;
        } else if (type.contains('jpeg') ||
            resolved.path.toLowerCase().endsWith('.jpg') ||
            resolved.path.toLowerCase().endsWith('.jpeg')) {
          score += 15;
        } else if (resolved.path.toLowerCase().endsWith('.ico')) {
          score += 5;
        }
        final sizes = link.attributes['sizes'] ?? '';
        final sizeMatch = RegExp(r'(\d+)x(\d+)').firstMatch(sizes);
        if (sizeMatch != null) {
          final dim = int.tryParse(sizeMatch.group(1)!) ?? 0;
          if (dim >= 64 && dim <= 256) {
            score += 20;
          } else if (dim >= 32) {
            score += 12;
          }
        }
        scored.add((score: score, uri: resolved));
      }
      scored.sort((a, b) => b.score.compareTo(a.score));
      return scored.map((entry) => entry.uri).toList(growable: false);
    } on Object {
      return const [];
    }
  }

  static Uri? _originOf(Uri? uri) {
    if (uri == null) return null;
    if ((uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      return null;
    }
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
    );
  }

  static bool _isSupportedCandidateUri(Uri uri) {
    if ((uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      return false;
    }
    return !_looksLikeSvgPath(uri.path);
  }

  static bool _looksLikeSvgPath(String path) =>
      path.toLowerCase().split('?').first.endsWith('.svg');

  static Uint8List? _decodeDataIconUri(Uri uri) {
    final data = uri.data;
    if (data == null) return null;
    final mime = data.mimeType.toLowerCase();
    if (mime.contains('svg') || !mime.startsWith('image/')) return null;
    try {
      final bytes = data.contentAsBytes();
      if (bytes.length > _maxIconBytes) return null;
      return extractRenderableImageBytes(bytes);
    } on Object {
      return null;
    }
  }

  /// Validates raster image magic headers and returns bytes Flutter's native
  /// `Image.memory` decoder can render.
  ///
  /// For `.ico` containers, extracts the largest embedded PNG frame when
  /// present so high-resolution favicons render identically on all platforms.
  static Uint8List? extractRenderableImageBytes(Uint8List bytes) {
    if (bytes.length < 12) return null;
    if (_isPng(bytes) ||
        _isJpeg(bytes) ||
        _isWebP(bytes) ||
        _isGif(bytes) ||
        _isBmp(bytes)) {
      return bytes;
    }
    if (_isIco(bytes)) {
      return _extractLargestPngFromIco(bytes) ?? _validateIco(bytes);
    }
    return null;
  }

  static bool _isPng(Uint8List b) =>
      b.length >= 8 &&
      b[0] == 0x89 &&
      b[1] == 0x50 &&
      b[2] == 0x4E &&
      b[3] == 0x47 &&
      b[4] == 0x0D &&
      b[5] == 0x0A &&
      b[6] == 0x1A &&
      b[7] == 0x0A;

  static bool _isJpeg(Uint8List b) =>
      b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;

  static bool _isWebP(Uint8List b) =>
      b.length >= 12 &&
      b[0] == 0x52 &&
      b[1] == 0x49 &&
      b[2] == 0x46 &&
      b[3] == 0x46 &&
      b[8] == 0x57 &&
      b[9] == 0x45 &&
      b[10] == 0x42 &&
      b[11] == 0x50;

  static bool _isGif(Uint8List b) =>
      b.length >= 6 &&
      b[0] == 0x47 &&
      b[1] == 0x49 &&
      b[2] == 0x46 &&
      b[3] == 0x38 &&
      (b[4] == 0x37 || b[4] == 0x39) &&
      b[5] == 0x61;

  static bool _isBmp(Uint8List b) =>
      b.length >= 26 && b[0] == 0x42 && b[1] == 0x4D;

  static bool _isIco(Uint8List b) =>
      b.length >= 22 &&
      b[0] == 0x00 &&
      b[1] == 0x00 &&
      b[2] == 0x01 &&
      b[3] == 0x00;

  static Uint8List? _extractLargestPngFromIco(Uint8List bytes) {
    final view = ByteData.sublistView(bytes);
    final count = view.getUint16(4, Endian.little);
    if (count == 0 || 6 + count * 16 > bytes.length) return null;

    Uint8List? bestPng;
    var bestArea = -1;
    for (var i = 0; i < count; i++) {
      final entryOffset = 6 + i * 16;
      final width = bytes[entryOffset] == 0 ? 256 : bytes[entryOffset];
      final height = bytes[entryOffset + 1] == 0 ? 256 : bytes[entryOffset + 1];
      final size = view.getUint32(entryOffset + 8, Endian.little);
      final dataOffset = view.getUint32(entryOffset + 12, Endian.little);
      if (size < 8 || dataOffset + size > bytes.length) continue;
      final slice = Uint8List.sublistView(bytes, dataOffset, dataOffset + size);
      if (_isPng(slice)) {
        final area = width * height;
        if (area > bestArea) {
          bestArea = area;
          bestPng = Uint8List.fromList(slice);
        }
      }
    }
    return bestPng;
  }

  static Uint8List? _validateIco(Uint8List bytes) {
    final view = ByteData.sublistView(bytes);
    final count = view.getUint16(4, Endian.little);
    if (count == 0 || 6 + count * 16 > bytes.length) return null;
    for (var i = 0; i < count; i++) {
      final entryOffset = 6 + i * 16;
      final size = view.getUint32(entryOffset + 8, Endian.little);
      final dataOffset = view.getUint32(entryOffset + 12, Endian.little);
      if (size > 0 && dataOffset + size <= bytes.length) {
        return bytes;
      }
    }
    return null;
  }

  void dispose() {
    if (_ownsClient) _client.close();
  }
}
