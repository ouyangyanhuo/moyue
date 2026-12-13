import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'document_media.dart';

/// Per-page capability URLs. The HTTP request never supplies a filesystem
/// path. Only local audio/video referenced by the document can be served.
class WebViewMediaServer {
  WebViewMediaServer(this._loader);
  final DocumentMediaLoader _loader;
  final _random = Random.secure();
  final _links = <String, String>{};
  final _routes = <String, String>{};
  HttpServer? _server;
  Future<HttpServer>? _binding;
  bool _closed = false;
  String? get origin =>
      _server == null ? null : 'http://127.0.0.1:${_server!.port}/';

  Future<String?> register(String link) async {
    final uri = Uri.tryParse(link);
    if (_closed ||
        uri == null ||
        uri.hasScheme ||
        uri.hasAuthority ||
        uri.path.startsWith('/') ||
        documentMediaMimeType(uri) == null) {
      return null;
    }
    final server = await (_binding ??= HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    ));
    if (_closed) {
      await server.close(force: true);
      return null;
    }
    if (_server == null) {
      _server = server;
      server.listen(_serve);
    }
    return _links.putIfAbsent(link, () {
      final token = base64UrlEncode(
        List.generate(24, (_) => _random.nextInt(256)),
      );
      _routes['/$token'] = link;
      return '$origin$token';
    });
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    try {
      final link = _routes[request.uri.path];
      if (_closed ||
          link == null ||
          request.headers.host != '127.0.0.1' ||
          (request.method != 'GET' && request.method != 'HEAD')) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      final source = await _loader(link);
      final file = source?.path == null ? null : File(source!.path!);
      final bytes = source?.bytes;
      final length = file == null ? bytes?.length ?? 0 : await file.length();
      if (length <= 0 || _closed) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      response.headers
        ..set('Content-Type', documentMediaMimeType(Uri.parse(link))!)
        ..set('X-Content-Type-Options', 'nosniff')
        ..set('Cache-Control', 'no-store')
        ..set('Accept-Ranges', 'bytes');
      var start = 0, end = length - 1;
      final range = request.headers.value('range');
      if (range != null) {
        final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(range.trim());
        final left = match?[1] ?? '';
        final right = match?[2] ?? '';
        if (left.isEmpty) {
          start = max(0, length - (int.tryParse(right) ?? 0));
        } else {
          start = int.tryParse(left) ?? length;
          if (right.isNotEmpty) end = min(end, int.tryParse(right) ?? -1);
        }
        if (start > end || start >= length) {
          response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          response.headers.set('Content-Range', 'bytes */$length');
          return;
        }
        response.statusCode = HttpStatus.partialContent;
        response.headers.set('Content-Range', 'bytes $start-$end/$length');
      }
      response.contentLength = end - start + 1;
      if (request.method == 'HEAD') return;
      if (file != null) {
        await response.addStream(file.openRead(start, end + 1));
      } else {
        response.add(
          bytes!.buffer.asUint8List(
            bytes.offsetInBytes + start,
            end - start + 1,
          ),
        );
      }
    } on Object {
      // A seek or route change may cancel an in-flight response.
      try {
        response.statusCode = HttpStatus.notFound;
      } on Object {
        /* already sent */
      }
    } finally {
      try {
        await response.close();
      } on Object {
        /* client closed */
      }
    }
  }

  Future<void> close() async {
    _closed = true;
    _links.clear();
    _routes.clear();
    await _server?.close(force: true);
  }
}
