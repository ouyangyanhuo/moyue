import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/widgets/moyue_external_link.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/features/reader/shared/reader_overlay_tone_sampler.dart';
import 'package:moyue_application/services/webview_document_builder.dart';
import 'package:moyue_application/services/document_media.dart';
import 'package:moyue_application/services/webview_media_server.dart';
import 'package:moyue_application/services/reading_progress_service.dart';
import 'package:moyue_application/features/reader/document/webview_reading_progress.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

/// Android must remain on Texture Layer Hybrid Composition so WebView pixels
/// participate in the same Flutter/Impeller scene sampled by premium glass.
@visibleForTesting
const bool moyueWebViewDisplayWithHybridComposition = false;

class WebViewHtmlView extends StatefulWidget {
  const WebViewHtmlView({
    required this.data,
    required this.resourceLoader,
    this.mediaLoader,
    required this.topInset,
    required this.bottomInset,
    required this.textScale,
    required this.fallbackSurfaceColor,
    this.topLeadingXRatio = 0.08,
    this.topActionXRatio = 0.92,
    this.bottomSlotXRatios = const [0.09, 0.24],
    this.onOverlayBrightnessChanged,
    this.initialProgress,
    this.progressLayout = '',
    this.onReadingPosition,
    this.onOpenNativeReader,
    super.key,
  });

  final String data;
  final Future<Uint8List?> Function(String source) resourceLoader;
  final DocumentMediaLoader? mediaLoader;
  final double topInset;
  final double bottomInset;
  final double textScale;
  final Color fallbackSurfaceColor;
  final double topLeadingXRatio;
  final double topActionXRatio;
  final List<double> bottomSlotXRatios;
  final ValueChanged<ReaderOverlayTone>? onOverlayBrightnessChanged;
  final Future<ReadingProgress?>? initialProgress;
  final String progressLayout;
  final ValueChanged<ReadingProgress>? onReadingPosition;
  final VoidCallback? onOpenNativeReader;

  @override
  State<WebViewHtmlView> createState() => WebViewHtmlViewState();
}

class WebViewHtmlViewState extends State<WebViewHtmlView> {
  static const _surfaceToneChannel = 'MoyueSurfaceTone';
  static const _progressChannel = 'MoyueReadingProgress';

  WebViewController? _controller;
  bool _loading = true;
  bool _loadFailed = false;
  ReaderOverlayTone? _lastSurfaceTone;
  ReadingProgress? _latestProgress;
  int _loadGeneration = 0;
  WebViewMediaServer? _media;

  @override
  void dispose() {
    _loadGeneration++;
    unawaited(_media?.close());
    super.dispose();
  }

  bool get _supported =>
      !kIsWeb &&
      WebViewPlatform.instance != null &&
      const {
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.macOS,
      }.contains(defaultTargetPlatform);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The resource server needs the localized missing-image label.
    if (_loadGeneration == 0) unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant WebViewHtmlView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialProgress != widget.initialProgress) {
      _latestProgress = null;
    }
    if (oldWidget.initialProgress != widget.initialProgress ||
        oldWidget.data != widget.data ||
        oldWidget.topInset != widget.topInset ||
        oldWidget.bottomInset != widget.bottomInset) {
      unawaited(_load());
    } else if (oldWidget.textScale != widget.textScale) {
      unawaited(_applyTextScale());
    } else if (oldWidget.fallbackSurfaceColor != widget.fallbackSurfaceColor) {
      unawaited(_installSurfaceToneObserver());
    }
  }

  Future<bool> scrollToHeading(int index) async {
    final controller = _controller;
    if (controller == null) return false;
    await controller.runJavaScript('''
(() => {
  window.__moyueReadingTakeOver?.();
  const heading = document.querySelectorAll('h1,h2,h3,h4,h5,h6')[$index];
  if (heading) heading.scrollIntoView({behavior: 'smooth', block: 'start'});
})();
''');
    return true;
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    unawaited(_media?.close());
    final initialProgress = widget.initialProgress;
    if (!_supported) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadFailed = true;
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _loading = true;
        _loadFailed = false;
        _controller = null;
      });
    }
    final media = _media = WebViewMediaServer(
      widget.mediaLoader ?? (_) async => null,
      resourceLoader: widget.resourceLoader,
      missingResourceLabel: context.l10n.referencedResourceMissing,
    );
    try {
      final html = await WebViewDocumentBuilder.build(
        html: widget.data,
        resourceLoader: widget.resourceLoader,
        mediaUrl: widget.mediaLoader == null ? null : media.register,
        resourceUrl: media.registerResource,
        topInset: widget.topInset,
        bottomInset: widget.bottomInset,
        missingResourceLabel: context.l10n.referencedResourceMissing,
      );
      if (!mounted || generation != _loadGeneration) return;
      final controller = WebViewController();
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setBackgroundColor(Colors.transparent);
      await controller.addJavaScriptChannel(
        _surfaceToneChannel,
        onMessageReceived: _handleSurfaceTone,
      );
      await controller.addJavaScriptChannel(
        _progressChannel,
        onMessageReceived: (message) {
          if (mounted && generation == _loadGeneration) {
            _handleReadingPosition(message);
          }
        },
      );
      await controller.setVerticalScrollBarEnabled(false);
      await controller.setHorizontalScrollBarEnabled(false);
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) async {
            final progress = _latestProgress ?? await initialProgress;
            if (!mounted || generation != _loadGeneration) return;
            await _applyTextScale();
            await _installSurfaceToneObserver();
            if (!mounted || generation != _loadGeneration) return;
            try {
              await _controller?.runJavaScript(
                buildWebViewReadingProgressScript(
                  channel: _progressChannel,
                  layout: widget.progressLayout,
                  initial: progress,
                ),
              );
            } on Object {
              // Reading stays usable if the page rejects injected scripts.
            }
            if (!mounted || generation != _loadGeneration) return;
            setState(() => _loading = false);
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame != true ||
                !mounted ||
                generation != _loadGeneration) {
              return;
            }
            logMoyueFailure(
              'Load HTML in WebView',
              error.description,
              StackTrace.current,
            );
            setState(() {
              _loading = false;
              _loadFailed = true;
            });
          },
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            final origin = media.origin;
            if (origin != null && request.url.startsWith(origin)) {
              return uri?.path == '/'
                  ? NavigationDecision.navigate
                  : NavigationDecision.prevent;
            }
            if (uri == null ||
                uri.scheme == 'data' ||
                uri.scheme == 'about' ||
                uri.scheme.isEmpty) {
              return NavigationDecision.navigate;
            }
            if (mounted && generation == _loadGeneration) {
              unawaited(openMoyueExternalLink(context, uri));
            }
            return NavigationDecision.prevent;
          },
        ),
      );
      if (!mounted || generation != _loadGeneration) return;
      _controller = controller;
      await controller.loadHtmlString(html, baseUrl: media.origin);
    } on Object catch (error, stack) {
      unawaited(media.close());
      logMoyueFailure('Initialize HTML WebView', error, stack);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  Future<void> _applyTextScale() async {
    final controller = _controller;
    if (controller == null) return;
    final percent = (widget.textScale * 100).round();
    try {
      await controller.runJavaScript(
        "document.documentElement.style.fontSize = '$percent%';",
      );
    } on Object {
      // 页面仍在创建时 onPageFinished 会再次应用。
    }
  }

  Future<void> reportReadingPosition() async {
    try {
      final result = await _controller
          ?.runJavaScriptReturningResult(
            'JSON.stringify(window.__moyueReadingSnapshot?.() ?? null)',
          )
          .timeout(const Duration(milliseconds: 500));
      if (!mounted || result is! String) return;
      _handleReadingPosition(JavaScriptMessage(message: result));
    } on Object {
      // The last throttled report remains available while the view closes.
    }
  }

  void _handleReadingPosition(JavaScriptMessage message) {
    try {
      final data = jsonDecode(message.message);
      if (data is! Map) return;
      final offset = data['offset'];
      final extent = data['extent'];
      if (offset is! num ||
          extent is! num ||
          !offset.isFinite ||
          !extent.isFinite ||
          offset < 0 ||
          extent < 0) {
        return;
      }
      final progress = ReadingProgress(
        offset: offset.toDouble().clamp(0, extent.toDouble()),
        extent: extent.toDouble(),
        layout: widget.progressLayout,
        textScale: widget.textScale,
      );
      _latestProgress = progress;
      widget.onReadingPosition?.call(progress);
    } on Object {
      // Ignore malformed messages from imported scripts.
    }
  }

  void _handleSurfaceTone(JavaScriptMessage message) {
    if (!mounted) return;
    final Object? decoded;
    try {
      decoded = jsonDecode(message.message);
    } on FormatException {
      return;
    }
    if (decoded is! Map<String, dynamic>) return;
    final topLuminance = (decoded['top'] as num?)?.toDouble();
    final bottomLuminance = (decoded['bottom'] as num?)?.toDouble();
    if (topLuminance == null ||
        bottomLuminance == null ||
        !topLuminance.isFinite ||
        !bottomLuminance.isFinite) {
      return;
    }
    final prev = _lastSurfaceTone;
    final topTitleLum = (decoded['topTitle'] as num?)?.toDouble() ?? topLuminance;
    final topLeadingLum =
        (decoded['topLeading'] as num?)?.toDouble() ?? topLuminance;
    final topActionLum =
        (decoded['topAction'] as num?)?.toDouble() ?? topLuminance;

    final topTitle = webViewSurfaceBrightness(
      topTitleLum.clamp(0, 1),
      previous: prev?.topTitle,
    );
    final topLeading = webViewSurfaceBrightness(
      topLeadingLum.clamp(0, 1),
      previous: prev?.topLeading,
    );
    final topAction = webViewSurfaceBrightness(
      topActionLum.clamp(0, 1),
      previous: prev?.topAction,
    );
    final bottom = webViewSurfaceBrightness(
      bottomLuminance.clamp(0, 1),
      previous: prev?.bottom,
    );

    final bottomSlots = <Brightness>[];
    final rawSlots = decoded['bottomSlots'];
    if (rawSlots is List) {
      for (var i = 0; i < rawSlots.length; i++) {
        final value = (rawSlots[i] as num?)?.toDouble();
        if (value == null || !value.isFinite) continue;
        bottomSlots.add(
          webViewSurfaceBrightness(
            value.clamp(0, 1),
            previous: prev != null && i < prev.bottomSlots.length
                ? prev.bottomSlots[i]
                : prev?.bottom,
          ),
        );
      }
    }

    final nextTone = ReaderOverlayTone(
      top: topTitle,
      bottom: bottom,
      topLeading: topLeading,
      topTitle: topTitle,
      topAction: topAction,
      bottomSlots: bottomSlots,
    );
    if (_lastSurfaceTone == nextTone) {
      return;
    }
    _lastSurfaceTone = nextTone;
    widget.onOverlayBrightnessChanged?.call(nextTone);
  }

  Future<void> _installSurfaceToneObserver() async {
    final controller = _controller;
    if (controller == null) return;
    final fallback = widget.fallbackSurfaceColor;
    final fallbackRed = (fallback.r * 255).round();
    final fallbackGreen = (fallback.g * 255).round();
    final fallbackBlue = (fallback.b * 255).round();
    final sampleY = (widget.topInset - 43).clamp(1, 10000).toStringAsFixed(1);
    final bottomOffset = (widget.bottomInset - 48)
        .clamp(1, 10000)
        .toStringAsFixed(1);
    final leadingX = widget.topLeadingXRatio.clamp(0.02, 0.45).toStringAsFixed(3);
    final actionX = widget.topActionXRatio.clamp(0.55, 0.98).toStringAsFixed(3);
    final bottomRatiosJs =
        '[${widget.bottomSlotXRatios.map((r) => r.clamp(0.02, 0.98).toStringAsFixed(3)).join(', ')}]';
    try {
      await controller.runJavaScript('''
(() => {
  window.__moyueSurfaceToneCleanup?.();
  const channel = window.$_surfaceToneChannel;
  if (!channel || typeof channel.postMessage !== 'function') return;
  const fallback = [$fallbackRed, $fallbackGreen, $fallbackBlue, 1];
  const bottomSlotRatios = $bottomRatiosJs;
  let frame = 0;
  let lastKey = '';

  const parseColor = (value) => {
    if (!value || value === 'transparent') return null;
    const match = value.match(
      /rgba?\\(\\s*([\\d.]+)[,\\s]+([\\d.]+)[,\\s]+([\\d.]+)(?:[,\\s\\/]+([\\d.]+))?\\s*\\)/i
    );
    if (!match) return null;
    return [
      Number(match[1]),
      Number(match[2]),
      Number(match[3]),
      match[4] == null ? 1 : Number(match[4]),
    ];
  };
  const over = (front, back) => {
    if (!front || front[3] <= 0) return back;
    const alpha = front[3] + back[3] * (1 - front[3]);
    if (alpha <= 0) return [0, 0, 0, 0];
    return [
      (front[0] * front[3] + back[0] * back[3] * (1 - front[3])) / alpha,
      (front[1] * front[3] + back[1] * back[3] * (1 - front[3])) / alpha,
      (front[2] * front[3] + back[2] * back[3] * (1 - front[3])) / alpha,
      alpha,
    ];
  };
  const gradientColor = (image) => {
    if (!image || image === 'none' || !image.includes('gradient')) return null;
    const matches = image.match(/rgba?\\([^)]*\\)/gi) || [];
    const colors = matches.map(parseColor).filter(Boolean);
    if (!colors.length) return null;
    return colors.reduce(
      (sum, color) => [
        sum[0] + color[0] / colors.length,
        sum[1] + color[1] / colors.length,
        sum[2] + color[2] / colors.length,
        sum[3] + color[3] / colors.length,
      ],
      [0, 0, 0, 0]
    );
  };
  const colorAt = (x, y) => {
    const layers = [];
    let element = document.elementFromPoint(x, y);
    while (element) {
      const style = getComputedStyle(element);
      const solid = parseColor(style.backgroundColor);
      const gradient = gradientColor(style.backgroundImage);
      if (gradient) layers.push(gradient);
      if (solid) layers.push(solid);
      element = element.parentElement;
    }
    let color = fallback;
    for (let index = layers.length - 1; index >= 0; index -= 1) {
      color = over(layers[index], color);
    }
    return color;
  };
  const linear = (value) => {
    value /= 255;
    return value <= 0.04045
      ? value / 12.92
      : Math.pow((value + 0.055) / 1.055, 2.4);
  };
  const luminanceAt = (y, ratios) => {
    const colors = ratios.map((ratio) =>
      colorAt(innerWidth * ratio, y)
    );
    return colors.reduce(
      (sum, color) =>
        sum +
        0.2126 * linear(color[0]) +
        0.7152 * linear(color[1]) +
        0.0722 * linear(color[2]),
      0
    ) / colors.length;
  };
  const report = () => {
    frame = 0;
    const topY = Math.max(1, Math.min(innerHeight - 1, $sampleY));
    const bottomY = Math.max(
      1,
      Math.min(innerHeight - 1, innerHeight - $bottomOffset)
    );
    const spot = (c) => [
      Math.max(0.01, c - 0.02),
      c,
      Math.min(0.99, c + 0.02),
    ];
    const topTitle = luminanceAt(topY, [0.34, 0.5, 0.66]);
    const topLeading = luminanceAt(topY, spot($leadingX));
    const topAction = luminanceAt(topY, spot($actionX));
    const bottomSlots = bottomSlotRatios.map((r) => luminanceAt(bottomY, spot(r)));
    const bottom = bottomSlots.length
      ? bottomSlots.reduce((a, b) => a + b, 0) / bottomSlots.length
      : luminanceAt(bottomY, [0.1, 0.25, 0.4, 0.55]);
    const values = [topTitle, topLeading, topAction, bottom, ...bottomSlots];
    const key = values.map((v) => Math.round(v * 40)).join(',');
    if (key !== lastKey) {
      lastKey = key;
      channel.postMessage(
        JSON.stringify({
          top: topTitle,
          bottom,
          topLeading,
          topTitle,
          topAction,
          bottomSlots,
        })
      );
    }
  };
  const schedule = () => {
    if (!frame) frame = requestAnimationFrame(report);
  };
  addEventListener('scroll', schedule, {passive: true, capture: true});
  addEventListener('resize', schedule, {passive: true});
  const observer = new MutationObserver(schedule);
  observer.observe(document.documentElement, {
    attributes: true,
    attributeFilter: ['class', 'style'],
    childList: true,
    subtree: true,
  });
  window.__moyueSurfaceToneCleanup = () => {
    removeEventListener('scroll', schedule, true);
    removeEventListener('resize', schedule);
    observer.disconnect();
    if (frame) cancelAnimationFrame(frame);
  };
  schedule();
  setTimeout(schedule, 120);
})();
''');
    } on Object {
      // 页面脚本仍在初始化时，后续滚动或重新加载会再次安装。
    }
  }

  Widget _buildWebView(WebViewController controller) {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return WebViewWidget.fromPlatformCreationParams(
        params: AndroidWebViewWidgetCreationParams(
          controller: controller.platform,
          // Keep WebView pixels inside Flutter's texture composition. Enabling
          // legacy Hybrid Composition (or the app-wide HCPP opt-in) moves them
          // to a separate native surface that premium glass cannot sample.
          displayWithHybridComposition:
              moyueWebViewDisplayWithHybridComposition,
        ),
      );
    }
    return WebViewWidget(controller: controller);
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final l10n = context.l10n;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (controller != null && !_loadFailed) _buildWebView(controller),
        if (_loadFailed)
          ColoredBox(
            color: Theme.of(context).colorScheme.surface,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _supported
                          ? l10n.htmlLoadFailed
                          : l10n.unsupportedWebViewPlatform,
                      textAlign: TextAlign.center,
                    ),
                    if (_supported)
                      TextButton(
                        onPressed: _load,
                        child: Text(l10n.retryOperation),
                      ),
                    if (widget.onOpenNativeReader case final openNative?)
                      TextButton(
                        onPressed: openNative,
                        child: Text(l10n.openNativeReader),
                      ),
                  ],
                ),
              ),
            ),
          )
        else if (_loading)
          const Center(child: CircularProgressIndicator.adaptive()),
      ],
    );
  }
}

@visibleForTesting
Brightness webViewSurfaceBrightness(double luminance, {Brightness? previous}) =>
    readerSurfaceBrightness(luminance, previous: previous);
