import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moyue_application/services/rss_image_download.dart';

void main() {
  for (final declared in [true, false]) {
    test('RSS 离线图片超限时停止接收，已知长度 $declared', () async {
      var read = 0;
      Stream<List<int>> data() async* {
        for (var i = 0; i < 10; i++) {
          read++;
          yield [i, i];
        }
      }

      final client = MockClient.streaming(
        (request, _) async => http.StreamedResponse(
          data(),
          200,
          contentLength: declared ? 20 : null,
        ),
      );
      addTearDown(client.close);
      final image = await downloadRssImage(
        client,
        'https://example.org/a.png',
        article: null,
        timeout: const Duration(seconds: 1),
        maxBytes: 4,
      );
      expect(image, isNull);
      // Cancelling an async* stream may start its first yield.
      expect(read, declared ? lessThanOrEqualTo(1) : equals(3));
    });
  }
}
