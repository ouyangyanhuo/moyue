import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:moyue_application/features/rss/rss_webview_extractor.dart';
import 'package:webview_flutter/webview_flutter.dart';

bool get isRssWebViewExtractorSupported =>
    !kIsWeb &&
    WebViewPlatform.instance != null &&
    const {
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
    }.contains(defaultTargetPlatform);

/// Mounts a temporary 1x1 clipped offscreen WebView (with a real 390x844
/// layout box so responsive pages render their article DOM properly), waits
/// for JS hydration, injects `assets/scripts/readability.js`, and returns the
/// extracted HTML payload before being unmounted by the caller.
class RssWebViewExtractorHost extends StatefulWidget {
  const RssWebViewExtractorHost({
    required this.url,
    required this.onCompleted,
    this.timeout = const Duration(seconds: 14),
    super.key,
  });

  final Uri url;
  final ValueChanged<RssWebViewExtractResult?> onCompleted;
  final Duration timeout;

  @override
  State<RssWebViewExtractorHost> createState() =>
      _RssWebViewExtractorHostState();
}

class _RssWebViewExtractorHostState extends State<RssWebViewExtractorHost> {
  WebViewController? _controller;
  Timer? _timeoutTimer;
  Timer? _extractTimer;
  bool _completed = false;
  bool _extracting = false;
  int _pageFinishCount = 0;

  @override
  void initState() {
    super.initState();
    if (!isRssWebViewExtractorSupported) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _finish(null));
      return;
    }
    _timeoutTimer = Timer(widget.timeout, () => _finish(null));
    _startWebView();
  }

  void _startWebView() {
    try {
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setUserAgent(
          'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36',
        )
        ..setNavigationDelegate(
          NavigationDelegate(
            onPageFinished: (_) {
              _pageFinishCount++;
              _scheduleExtract();
            },
            onWebResourceError: (error) {
              if (error.isForMainFrame == true) {
                _finish(null);
              }
            },
          ),
        );
      _controller = controller;
      unawaited(controller.loadRequest(widget.url));
    } on Object {
      _finish(null);
    }
  }

  void _scheduleExtract() {
    if (_completed || _extracting) return;
    _extractTimer?.cancel();
    // Wait briefly so SPA frameworks (React/Vue/Next) can hydrate the DOM.
    final delay = _pageFinishCount <= 1
        ? const Duration(milliseconds: 850)
        : const Duration(milliseconds: 500);
    _extractTimer = Timer(delay, () => unawaited(_runReadability()));
  }

  Future<void> _runReadability() async {
    if (_completed || _extracting || !mounted) return;
    final controller = _controller;
    if (controller == null) return;
    _extracting = true;
    try {
      final script = await rootBundle.loadString('assets/scripts/readability.js');
      if (_completed || !mounted) return;
      await controller.runJavaScript(script);
      var parsed = await _evaluateExtract(controller);
      // Retry once after an extra delay if an SPA is still loading article body.
      if (!_completed &&
          mounted &&
          (parsed == null || parsed.textLength < 140)) {
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        if (_completed || !mounted) return;
        await controller.runJavaScript(script);
        final retry = await _evaluateExtract(controller);
        if (retry != null &&
            (parsed == null || retry.textLength > parsed.textLength)) {
          parsed = retry;
        }
      }
      _finish(parsed);
    } on Object {
      _finish(null);
    } finally {
      _extracting = false;
    }
  }

  Future<RssWebViewExtractResult?> _evaluateExtract(
    WebViewController controller,
  ) async {
    final raw = await controller.runJavaScriptReturningResult(
      'window.__moyueExtractArticle ? window.__moyueExtractArticle() : ""',
    );
    final jsonString = _unwrapJsString(raw);
    if (jsonString == null || jsonString.isEmpty) return null;
    final decoded = jsonDecode(jsonString);
    if (decoded is! Map) return null;
    final map = decoded.cast<String, Object?>();
    final contentHtml = map['contentHtml'] as String? ?? '';
    final textLength = (map['textLength'] as num?)?.toInt() ?? 0;
    if (contentHtml.trim().isEmpty || textLength <= 0) return null;
    final rawUrl = map['url'] as String?;
    return RssWebViewExtractResult(
      title: map['title'] as String? ?? '',
      byline: map['byline'] as String? ?? '',
      contentHtml: contentHtml,
      textLength: textLength,
      finalUrl: rawUrl == null ? null : Uri.tryParse(rawUrl),
    );
  }

  String? _unwrapJsString(Object raw) {
    if (raw is! String) return raw.toString();
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed == 'null' || trimmed == 'undefined') {
      return null;
    }
    if (trimmed.startsWith('"') && trimmed.endsWith('"')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is String) return decoded;
      } on Object {
        // Fall through to raw string.
      }
    }
    return trimmed;
  }

  void _finish(RssWebViewExtractResult? result) {
    if (_completed) return;
    _completed = true;
    _timeoutTimer?.cancel();
    _extractTimer?.cancel();
    if (mounted) {
      widget.onCompleted(result);
    }
  }

  @override
  void dispose() {
    _completed = true;
    _timeoutTimer?.cancel();
    _extractTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: ExcludeSemantics(
        child: Opacity(
          opacity: 0,
          child: SizedBox(
            width: 1,
            height: 1,
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.topLeft,
                minWidth: 390,
                maxWidth: 390,
                minHeight: 844,
                maxHeight: 844,
                child: WebViewWidget(controller: controller),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
