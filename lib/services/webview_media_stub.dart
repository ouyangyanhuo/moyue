import 'dart:typed_data';

import 'document_media.dart';

class WebViewMediaServer {
  WebViewMediaServer(
    DocumentMediaLoader loader, {
    Future<Uint8List?> Function(String)? resourceLoader,
    String missingResourceLabel = '引用的资源不存在',
  });
  Future<String?> registerResource(String link) async => null;
  String? get origin => null;
  Future<String?> register(String link) async => null;
  Future<void> close() async {}
}
