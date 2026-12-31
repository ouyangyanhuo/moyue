import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Limit both declared and actual lengths, including chunked responses.
/// The deadline includes DNS, headers and the last byte of the response.
Future<({Uint8List bytes, String? contentType})?> downloadRssImage(
  http.Client client,
  String url, {
  required Uri? article,
  required Duration timeout,
  int? maxBytes,
}) async {
  final uri = Uri.tryParse(url);
  if (uri == null ||
      !uri.hasAuthority ||
      (uri.scheme != 'http' && uri.scheme != 'https')) {
    return null;
  }
  final aborted = Completer<void>();
  void abort() {
    if (!aborted.isCompleted) aborted.complete();
  }

  Future<({Uint8List bytes, String? contentType})?> fetch() async {
    final request =
        http.AbortableRequest('GET', uri, abortTrigger: aborted.future)
          ..headers.addAll({
            'user-agent': 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36',
            'referer': '${article?.origin ?? uri.origin}/',
            'accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
          });
    final response = await client.send(request);
    if (aborted.isCompleted ||
        response.statusCode < 200 ||
        response.statusCode >= 300 ||
        (maxBytes != null && (response.contentLength ?? 0) > maxBytes)) {
      abort();
      response.stream.listen(null, onError: (Object _) {}).cancel().ignore();
      return null;
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (aborted.isCompleted ||
          (maxBytes != null && chunk.length > maxBytes - bytes.length)) {
        abort();
        return null;
      }
      bytes.add(chunk);
    }
    if (bytes.isEmpty) return null;
    return (
      bytes: bytes.takeBytes(),
      contentType: response.headers['content-type'],
    );
  }

  try {
    return await fetch().timeout(
      timeout,
      onTimeout: () {
        abort();
        return null;
      },
    );
  } on Object {
    abort();
    return null;
  }
}
