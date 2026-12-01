import 'package:flutter/widgets.dart';
import 'package:moyue_application/features/rss/rss_webview_extractor.dart';

bool get isRssWebViewExtractorSupported => false;

class RssWebViewExtractorHost extends StatefulWidget {
  const RssWebViewExtractorHost({
    required this.url,
    required this.onCompleted,
    super.key,
  });

  final Uri url;
  final ValueChanged<RssWebViewExtractResult?> onCompleted;

  @override
  State<RssWebViewExtractorHost> createState() =>
      _RssWebViewExtractorHostState();
}

class _RssWebViewExtractorHostState extends State<RssWebViewExtractorHost> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onCompleted(null);
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
