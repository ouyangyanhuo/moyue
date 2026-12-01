export 'rss_webview_extractor_stub.dart'
    if (dart.library.io) 'rss_webview_extractor_io.dart';

/// Raw extraction payload returned by the offscreen WebView + Readability.js
/// fallback before it is normalized into [RssContentBlock]s.
class RssWebViewExtractResult {
  const RssWebViewExtractResult({
    required this.title,
    required this.byline,
    required this.contentHtml,
    required this.textLength,
    this.finalUrl,
  });

  final String title;
  final String byline;
  final String contentHtml;
  final int textLength;
  final Uri? finalUrl;
}
