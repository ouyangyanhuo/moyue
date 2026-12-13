import 'document_media.dart';

class WebViewMediaServer {
  WebViewMediaServer(DocumentMediaLoader loader);
  String? get origin => null;
  Future<String?> register(String link) async => null;
  Future<void> close() async {}
}
