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
  bool _completed = false;
  int _navigation = 0;
  int _finishedPages = 0;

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
            onPageStarted: (_) => _navigation++,
            onPageFinished: (_) {
              _finishedPages++;
              unawaited(_runReadability(++_navigation));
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

  bool _active(int page) => mounted && !_completed && page == _navigation;

  // 只探测正文容器，避免导航栏或页脚的字数让空壳页面提前结束等待。
  static const _probe = '''
    (function () {
      var root = document.querySelector(
        '#js_content, .rich_media_content, [itemprop="articleBody"], article, main, [role="main"], .post-content, .article-content'
      );
      return root ? (root.innerText || '').trim().length : 0;
    })()
  ''';

  /// 正文连续两次稳定即可开始。无语义容器的页面沿用原来的等待上限。
  Future<int> _waitForBody(
    WebViewController controller,
    int page,
    int milliseconds, {
    int previous = 0,
  }) async {
    final watch = Stopwatch()..start();
    var length = 0;
    while (_active(page)) {
      final raw = await controller.runJavaScriptReturningResult(_probe);
      final current = int.tryParse(raw.toString()) ?? 0;
      if (current >= 180 && current == length && current > previous) break;
      length = current;
      final remaining = milliseconds - watch.elapsedMilliseconds;
      if (remaining <= 0 || !_active(page)) break;
      await Future<void>.delayed(
        Duration(milliseconds: remaining.clamp(1, 120)),
      );
      if (watch.elapsedMilliseconds >= milliseconds) break;
    }
    return length;
  }

  Future<void> _runReadability(int page) async {
    final controller = _controller;
    if (controller == null || !_active(page)) return;
    try {
      final initial = await _waitForBody(
        controller,
        page,
        _finishedPages == 1 ? 850 : 500,
      );
      if (!_active(page)) return;
      final script = await rootBundle.loadString('assets/scripts/readability.js');
      if (!_active(page)) return;
      await controller.runJavaScript(script);
      if (!_active(page)) return;
      var parsed = await _evaluateExtract(controller);
      // SPA 首次只返回占位内容时，等待正文增长，再复用已注入的脚本。
      if (_active(page) && (parsed == null || parsed.textLength < 140)) {
        await _waitForBody(controller, page, 1200, previous: initial);
        if (!_active(page)) return;
        final retry = await _evaluateExtract(controller);
        if (retry != null &&
            (parsed == null || retry.textLength > parsed.textLength)) {
          parsed = retry;
        }
      }
      if (_active(page)) _finish(parsed);
    } on Object {
      if (_active(page)) _finish(null);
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
    if (mounted) {
      widget.onCompleted(result);
    }
  }

  @override
  void dispose() {
    _completed = true;
    _timeoutTimer?.cancel();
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
