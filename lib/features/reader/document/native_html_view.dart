import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:html/dom.dart' as dom;
import 'package:moyue_application/features/reader/shared/document_media_bindings.dart';
import 'package:moyue_application/services/document_media.dart';
import 'package:moyue_application/services/native_html_preprocessor.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/widgets/image_lightbox.dart';
import 'package:moyue_application/widgets/stable_reader_image.dart';
import 'package:moyue_application/widgets/missing_resource_placeholder.dart';
import 'package:moyue_application/services/reading_progress_service.dart';

import 'reader_chunk_viewport.dart';
import 'reader_scroll_controller.dart';

/// 把 HTML/CSS 映射成原生 Flutter widget 树，不创建 WebView。
///
/// 样式表会先由 [NativeHtmlPreprocessor] 做级联和响应式展开；CSS Grid、
/// 本地背景图以及 ahtml.zip 中的交互图表由这里的原生控件补齐。
class NativeHtmlView extends StatefulWidget {
  const NativeHtmlView({
    required this.data,
    this.resourceLoader,
    this.mediaLoader,
    this.onMediaInteraction,
    this.resourceCacheKey,
    this.documentId,
    this.fingerprint,
    this.imageCache,
    this.controller,
    this.padding = EdgeInsets.zero,
    this.layout = '',
    this.takeProgress,
    this.onSelectionChanged,
    this.onNavigate,
    super.key,
  });

  final String data;
  final Future<Uint8List?> Function(String source)? resourceLoader;
  final DocumentMediaLoader? mediaLoader;
  final VoidCallback? onMediaInteraction;
  final Object? resourceCacheKey;
  final String? documentId;
  final String? fingerprint;
  final ReaderImageSessionCache? imageCache;
  final ReaderScrollController? controller;
  final EdgeInsets padding;
  final String layout;
  final ReadingProgress? Function()? takeProgress;
  final ValueChanged<bool>? onSelectionChanged;
  final VoidCallback? onNavigate;

  @override
  State<NativeHtmlView> createState() => NativeHtmlViewState();
}

class NativeHtmlViewState extends State<NativeHtmlView> {
  ReaderScrollController? _localController;
  ReaderScrollController get _controller =>
      widget.controller ?? (_localController ??= ReaderScrollController());

  // 只保留视口附近的块。字号或主题变化时可直接复用这些块的正文。
  final _mounted = <int, ({GlobalKey<HtmlWidgetState> key, String html})>{};
  late final _viewport = ReaderChunkViewport(onUnmount: _mounted.remove);
  int _center = 0;
  int _generation = 0;
  double? _pendingFraction;
  ReaderChunkAnchor? _beforeSelectAll;
  bool get selectingAll => _beforeSelectAll != null;
  bool _hasSelection = false;
  final Map<String, Future<Uint8List?>> _resourceFutures = {};
  Future<PreparedNativeHtml>? _preparedData;
  Object? _preparedSignature;
  PreparedNativeHtml? _prepared;

  final Set<String> _engineAnchors = {};
  int _period = defaultReportPeriod;
  String _weightSet = defaultReportWeights;
  int _authorIndex = defaultReportAuthor;

  @override
  void didUpdateWidget(covariant NativeHtmlView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data ||
        oldWidget.resourceCacheKey != widget.resourceCacheKey) {
      _preparedSignature = null;
      _prepared = null;
      _beforeSelectAll = null;
      _resourceFutures.clear();
      _period = defaultReportPeriod;
      _weightSet = defaultReportWeights;
      _authorIndex = defaultReportAuthor;
    }
  }

  @override
  void dispose() {
    _localController?.dispose();
    super.dispose();
  }

  ReaderChunkAnchor? captureAnchor() {
    if (selectingAll) return _beforeSelectAll;
    final data = _prepared;
    if (data == null) return null;
    return _viewport.captureAnchor(
      controller: _controller,
      topInset: widget.padding.top,
      anchor: _center,
      count: data.sections.length,
      fractionForAnchor: data.fractionForAnchor,
    );
  }

  // 双向列表以目标块为原点，跳转时不用排版它前面的所有正文。
  void _setCenter(int index, double offset) {
    _center = index;
    _generation++;
    _viewport.clear();
    _mounted.clear();
    _controller.restoreAnchor(
      index == 0 ? offset : offset - widget.padding.top,
    );
  }

  void jumpToSection(int index, {double sectionOffset = 0}) {
    setState(() {
      _beforeSelectAll = null;
      _setCenter(index, sectionOffset);
    });
  }

  void _restore(PreparedNativeHtml data) {
    final progress = widget.takeProgress?.call();
    final saved = progress?.sectionIndex;
    if (progress != null && data.sections.length == 1 && saved == null) {
      // 旧版整体滚动记录可直接用于不可拆分的单块文档。
      _setCenter(0, 0);
      _controller.restore(progress, widget.layout);
    } else if (progress != null &&
        saved != null &&
        progress.layout == widget.layout) {
      _setCenter(
        saved.clamp(0, data.sections.length - 1),
        progress.sectionOffset,
      );
    } else {
      // 旧记录没有分块下标，换行宽度变化后也只能按全文比例定位。
      final fraction = _pendingFraction ?? progress?.fraction ?? 0;
      _setCenter(data.indexForFraction(fraction), 0);
    }
    _pendingFraction = null;
  }

  Future<bool> scrollToHeading(int index) async {
    return _scrollToAnchor('moyue-heading-$index');
  }

  Future<bool> _scrollToAnchor(String anchor) async {
    final pending = _preparedData;
    if (pending == null) return false;
    final prepared = await pending;
    if (!mounted || !identical(_preparedData, pending)) return false;
    await _layoutFrame();
    if (!mounted || !identical(_prepared, prepared)) return false;
    final section = prepared.anchorSections[anchor];
    if (section == null) return false;
    widget.onNavigate?.call();
    if (!_mounted.containsKey(section)) {
      jumpToSection(section);
      await _layoutFrame();
      if (!mounted || !identical(_prepared, prepared)) return false;
    }
    // 块挂载后再由 HtmlWidget 精确定位段内 id。
    _engineAnchors.add(anchor);
    try {
      return await _mounted[section]?.key.currentState?.scrollToAnchor(
            anchor,
          ) ??
          false;
    } finally {
      _engineAnchors.remove(anchor);
    }
  }

  Future<void> _layoutFrame() async {
    WidgetsBinding.instance.scheduleFrame();
    await WidgetsBinding.instance.endOfFrame;
  }

  Future<void> _selectAll(SelectableRegionState region) async {
    final anchor = captureAnchor();
    if (anchor == null) return;
    region.clearSelection();
    setState(() {
      _beforeSelectAll = anchor;
      _viewport.clear();
      _mounted.clear();
    });
    for (var frame = 0; frame < 3; frame++) {
      await _layoutFrame();
      if (!mounted || !region.mounted || !selectingAll) return;
      if (frame == 0) {
        final target = _mounted[anchor.sectionIndex]?.key.currentContext;
        if (target != null && target.mounted) {
          await Scrollable.ensureVisible(target);
        }
      }
    }
    region.selectAll(SelectionChangedCause.toolbar);
  }

  // 等系统复制动作结束，再收起全选时临时展开的正文。
  void _selectionChanged(bool selected) {
    _hasSelection = selected;
    widget.onSelectionChanged?.call(_hasSelection);
    if (_hasSelection || !selectingAll) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final anchor = _beforeSelectAll;
      if (!mounted || _hasSelection || anchor == null) return;
      jumpToSection(anchor.sectionIndex, sectionOffset: anchor.sectionOffset);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  Widget _buildSection(BuildContext context, int index) {
    final block = _mounted.putIfAbsent(
      index,
      () => (
        key: GlobalKey<HtmlWidgetState>(),
        html: _prepared!.sections[index].html,
      ),
    );
    return RepaintBoundary(
      child: _htmlWidget(context, block.html, key: block.key, section: index),
    );
  }

  Widget _body(PreparedNativeHtml data) {
    final padding = widget.padding;
    if (selectingAll) {
      return SingleChildScrollView(
        controller: _controller,
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: List.generate(
            data.sections.length,
            (i) => _buildSection(context, i),
          ),
        ),
      );
    }
    return _viewport.build(
      key: ValueKey(_generation),
      controller: _controller,
      anchor: _center,
      count: data.sections.length,
      topInset: padding.top,
      bottomInset: padding.bottom,
      itemBuilder: (context, i) => Padding(
        padding: EdgeInsets.only(left: padding.left, right: padding.right),
        child: _buildSection(context, i),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final signature = Object.hash(
      widget.data,
      widget.resourceCacheKey,
      width.round(),
    );
    if (_preparedSignature != signature) {
      _preparedSignature = signature;
      _pendingFraction = captureAnchor()?.fraction;
      _beforeSelectAll = null;
      _preparedData = NativeHtmlPreprocessor.prepareDocument(
        cache: widget.documentId == null
            ? null
            : MoyueStorageService.instance.readerCache,
        documentId: widget.documentId,
        fingerprint: widget.fingerprint,
        data: widget.data,
        viewportWidth: width,
        resourceLoader: widget.resourceLoader,
      );
    }
    return FutureBuilder<PreparedNativeHtml>(
      future: _preparedData,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return SingleChildScrollView(
            controller: _controller,
            padding: widget.padding,
            child: SelectionArea(
              onSelectionChanged: (value) => _selectionChanged(
                value != null && value.plainText.isNotEmpty,
              ),
              child: _htmlWidget(context, widget.data),
            ),
          );
        }
        final data = snapshot.data;
        if (data == null || snapshot.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Center(child: CircularProgressIndicator.adaptive()),
          );
        }
        if (!identical(_prepared, data)) {
          _prepared = data;
          _restore(data);
        }
        return SelectionArea(
          onSelectionChanged: (value) => _selectionChanged(
            value != null && value.plainText.isNotEmpty,
          ),
          contextMenuBuilder: (context, region) {
            TextSelectionToolbarAnchors anchors;
            try {
              anchors = region.contextMenuAnchors;
            } on TypeError catch (error) {
              if (!error.toString().contains('Null check operator')) rethrow;
              anchors = TextSelectionToolbarAnchors(
                primaryAnchor: Offset(
                  MediaQuery.sizeOf(context).width / 2,
                  MediaQuery.paddingOf(context).top + 140,
                ),
              );
            }
            return AdaptiveTextSelectionToolbar.buttonItems(
              anchors: anchors,
              buttonItems: [
                for (final item in region.contextMenuButtonItems)
                  item.type == ContextMenuButtonType.selectAll && !selectingAll
                      ? ContextMenuButtonItem(
                          type: ContextMenuButtonType.selectAll,
                          onPressed: () => unawaited(_selectAll(region)),
                        )
                      : item,
              ],
            );
          },
          child: _body(data),
        );
      },
    );
  }

  Future<Uint8List?> _loadResource(String source) {
    final loader = widget.resourceLoader;
    if (loader == null) return Future<Uint8List?>.value();
    final existing = _resourceFutures[source];
    if (existing != null) return existing;
    Future<Uint8List?> read() async {
      try {
        return await loader(source);
      } on Object {
        return null;
      }
    }

    // Only coalesce in-flight requests. The session LRU owns completed bytes.
    final pending = read();
    _resourceFutures[source] = pending;
    return pending.whenComplete(() {
      if (identical(_resourceFutures[source], pending)) {
        _resourceFutures.remove(source);
      }
    });
  }

  HtmlWidget _htmlWidget(
    BuildContext context,
    String data, {
    Key? key,
    int section = 0,
  }) {
    final theme = Theme.of(context);
    return HtmlWidget(
      data,
      key: key,
      buildAsync: false,
      enableCaching: true,
      renderMode: RenderMode.column,
      textStyle: theme.textTheme.bodyLarge?.copyWith(height: 1.65),
      rebuildTriggers: [
        data,
        widget.resourceCacheKey,
        theme.brightness,
        _period,
        _weightSet,
        _authorIndex,
      ],
      customStylesBuilder: (element) =>
          _elementStyles(context, element.localName),
      customWidgetBuilder: (element) =>
          _customElement(context, element, section),
      onTapUrl: (url) async {
        final uri = Uri.tryParse(url);
        if (uri != null && !uri.hasScheme && uri.fragment.isNotEmpty) {
          // HtmlWidget.scrollToAnchor invokes this callback before its own
          // anchor resolver. Return false on that second pass, not recurse.
          if (_engineAnchors.contains(uri.fragment)) return false;
          return _scrollToAnchor(uri.fragment);
        }
        return _media.openLink(context, uri);
      },
      onErrorBuilder: (context, element, error) =>
          const ['img', 'video', 'audio', 'source'].contains(element.localName)
          ? const SizedBox(height: 120, child: MissingResourcePlaceholder())
          : _HtmlPlaceholder(
              icon: Icons.warning_amber_rounded,
              label: context.l10n.cannotRenderElement(
                element.localName ?? 'HTML',
              ),
            ),
      onLoadingBuilder: (_, _, _) => const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: LinearProgressIndicator(minHeight: 2),
      ),
    );
  }

  DocumentMediaBindings get _media => DocumentMediaBindings(
    thumbnailScope: widget.resourceCacheKey == null
        ? null
        : (widget.resourceCacheKey, widget.fingerprint),
    loadMedia: widget.mediaLoader,
    loadResource: widget.resourceLoader,
    onInteraction: widget.onMediaInteraction,
  );

  // 分块内的 DOM 路径可能重复。加入块号，避免同一媒体在不同位置串用播放状态。
  String _domInstanceKey(dom.Element element, int section) {
    final segments = <int>[];
    dom.Node? current = element;
    while (current != null) {
      final parent = current.parentNode;
      if (parent == null) break;
      segments.add(parent.nodes.indexOf(current));
      current = parent;
    }
    return 'html:$section:${segments.reversed.join('.')}';
  }

  Widget? _customElement(
    BuildContext context,
    dom.Element element,
    int section,
  ) {
    if (element.localName == 'audio' || element.localName == 'video') {
      return _media.fromElement(
        element,
        instanceKey: _domInstanceKey(element, section),
      );
    }
    if (element.classes.contains('segmented')) {
      final periodButtons = element.querySelectorAll('[data-period]');
      if (periodButtons.isNotEmpty) return _periodSelector(periodButtons);
      final weightButtons = element.querySelectorAll('[data-weight-tab]');
      if (weightButtons.isNotEmpty) return _weightSelector(weightButtons);
    }
    switch (element.id) {
      case 'authorSlider':
        return Slider(
          value: _authorIndex.toDouble(),
          min: 0,
          max: 5,
          divisions: 5,
          label: 'k = $_authorIndex',
          onChanged: (value) => setState(() => _authorIndex = value.round()),
        );
      case 'kLabel':
        return Text('k = $_authorIndex');
      case 'multiplierValue':
        return Text(
          reportAuthorMultiplier(_authorIndex).toStringAsFixed(4),
          style: TextStyle(
            color: Theme.of(context).colorScheme.primary,
            fontSize: 56,
            fontWeight: FontWeight.w700,
          ),
        );
      case 'sequence':
        return _authorSequence(context);
      case 'dotGrid':
        return _dotGrid(context);
      case 'weightList':
        return _weightList(context);
      case 'replyBar':
      case 'creatorBar':
      case 'retweetBar':
        return const SizedBox.shrink();
      case 'replyCount':
        return Text(formatReportCount(_stats.reply));
      case 'creatorCount':
        return Text(formatReportCount(_stats.creator));
      case 'retweetCount':
        return Text(formatReportCount(_stats.retweet));
      case 'replyPct':
        return Text(_percent(_stats.reply));
      case 'creatorPct':
        return Text(_percent(_stats.creator));
      case 'retweetPct':
        return Text(_percent(_stats.retweet));
    }
    if (element.classes.contains('bar')) return _compositionBar(context);
    if (element.classes.contains('profile')) {
      return _profileRow(context, element);
    }
    if (element.classes.contains('legend-item')) {
      return _flexibleRow(context, element);
    }
    if (element.classes.contains('engine-foot') ||
        element.classes.contains('footer-links') ||
        element.classes.contains('dot-legend')) {
      return _wrappingFlex(context, element);
    }
    final background = element.attributes['data-moyue-background-image'];
    if (background != null && background.isNotEmpty) {
      return _localBackground(context, element, background);
    }
    final gridColumns = int.tryParse(
      element.attributes['data-moyue-grid-columns'] ?? '',
    );
    if (gridColumns != null) {
      return _nativeGrid(context, element, gridColumns);
    }
    if (element.localName == 'img' && widget.resourceLoader != null) {
      return _localImage(context, element);
    }
    return null;
  }

  Widget _periodSelector(List<dom.Element> buttons) => SegmentedButton<int>(
    showSelectedIcon: false,
    segments: [
      for (final button in buttons)
        ButtonSegment<int>(
          value: int.parse(button.attributes['data-period']!),
          label: Text(button.text.trim()),
        ),
    ],
    selected: {_period},
    onSelectionChanged: (value) => setState(() => _period = value.single),
  );

  Widget _weightSelector(List<dom.Element> buttons) => SegmentedButton<String>(
    showSelectedIcon: false,
    segments: [
      for (final button in buttons)
        ButtonSegment<String>(
          value: button.attributes['data-weight-tab']!,
          label: Text(button.text.trim()),
        ),
    ],
    selected: {_weightSet},
    onSelectionChanged: (value) => setState(() => _weightSet = value.single),
  );

  Widget _compositionBar(BuildContext context) {
    final stats = _stats;
    final colors = Theme.of(context).colorScheme;
    final ink = DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false;
    return SizedBox(
      height: 42,
      child: Row(
        children: [
          Expanded(
            flex: stats.reply,
            child: ColoredBox(
              color: ink ? colors.onSurface : const Color(0xff343337),
            ),
          ),
          const SizedBox(width: 3),
          Expanded(
            flex: stats.creator,
            child: ColoredBox(
              color: ink ? colors.primary : const Color(0xffd1410c),
            ),
          ),
          const SizedBox(width: 3),
          Expanded(
            flex: stats.retweet,
            child: ColoredBox(
              color: ink ? colors.onSurfaceVariant : const Color(0xffbdbab5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _weightList(BuildContext context) {
    final values =
        reportWeightSets[_weightSet] ?? reportWeightSets[defaultReportWeights]!;
    final colors = Theme.of(context).colorScheme;
    final ink = DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false;
    final maximum = values
        .map((entry) => entry.$2.abs())
        .reduce((a, b) => a > b ? a : b);
    return Column(
      children: [
        for (final entry in values)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                SizedBox(width: 92, child: Text(entry.$1)),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) => Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        height: 5,
                        width: constraints.maxWidth * entry.$2.abs() / maximum,
                        color: ink
                            ? (entry.$2 < 0
                                  ? colors.onSurfaceVariant
                                  : colors.onSurface)
                            : entry.$2 < 0
                            ? const Color(0xff3a4a6b)
                            : const Color(0xff343337),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 54,
                  child: Text(
                    '${entry.$2}',
                    textAlign: TextAlign.end,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _authorSequence(BuildContext context) => Wrap(
    spacing: 4,
    runSpacing: 4,
    children: [
      for (var index = 0; index < 5; index++)
        Container(
          width: 62,
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
          decoration: BoxDecoration(
            border: Border.all(
              color: index == _authorIndex
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('k=$index', style: Theme.of(context).textTheme.labelSmall),
              Text(
                reportAuthorMultiplier(index).toStringAsFixed(3),
                style: TextStyle(
                  color: index == _authorIndex
                      ? Theme.of(context).colorScheme.primary
                      : null,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
    ],
  );

  Widget _dotGrid(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final colors = Theme.of(context).colorScheme;
      final ink = DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false;
      const columns = 20;
      const gap = 5.0;
      final size = ((constraints.maxWidth - gap * (columns - 1)) / columns)
          .clamp(3.0, 10.0);
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (var index = 0; index < 100; index++)
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: index < 58
                    ? (ink ? colors.onSurface : const Color(0xff343337))
                    : index >= 94
                    ? (ink ? colors.primary : const Color(0xffd1410c))
                    : (ink ? colors.onSurfaceVariant : const Color(0xffbdbab5)),
              ),
            ),
        ],
      );
    },
  );

  Map<String, String>? _elementStyles(BuildContext context, String? tag) {
    final styles = <String, String>{};
    final ink = DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false;
    if (tag == 'body') styles.addAll({'margin': '0', 'padding': '0'});
    if (tag == 'img') {
      styles.addAll({'max-width': '100%', 'height': 'auto'});
    }
    if (tag == 'p' && ink) styles['text-indent'] = '2em';
    if (tag == 'pre') {
      styles.addAll({
        'overflow': 'auto',
        'padding': '14px',
        'border-radius': '12px',
      });
    }
    if (tag == 'table') {
      styles.addAll({'width': '100%', 'border-collapse': 'collapse'});
    }
    if (ink) {
      final colors = Theme.of(context).colorScheme;
      styles['color'] = _cssColor(colors.onSurface);
      styles['border-color'] = _cssColor(colors.outlineVariant);
      if (tag == 'html' || tag == 'body') {
        styles['background-color'] = 'transparent';
      } else if (tag == 'pre' ||
          tag == 'code' ||
          tag == 'blockquote' ||
          tag == 'th') {
        styles['background-color'] = _cssColor(colors.surfaceContainerHigh);
      }
    }
    return styles.isEmpty ? null : styles;
  }

  String _cssColor(Color color) {
    final rgb = color.toARGB32() & 0xFFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0')}';
  }

  Widget _nativeGrid(
    BuildContext context,
    dom.Element element,
    int requestedColumns,
  ) {
    final gap =
        double.tryParse(element.attributes['data-moyue-grid-gap'] ?? '') ?? 0;
    final children = element.children.toList(growable: false);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxByWidth = (constraints.maxWidth / 150).floor().clamp(1, 6);
        final columns = requestedColumns.clamp(1, maxByWidth);
        final childWidth =
            (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final child in children)
              SizedBox(
                width: childWidth,
                child: _htmlWidget(context, child.outerHtml),
              ),
          ],
        );
      },
    );
  }

  Widget _profileRow(BuildContext context, dom.Element element) {
    final children = element.children.toList(growable: false);
    if (children.length < 2) return _wrappingFlex(context, element);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _htmlWidget(context, children.first.outerHtml),
        const SizedBox(width: 18),
        Expanded(child: _htmlWidget(context, children[1].outerHtml)),
      ],
    );
  }

  Widget _flexibleRow(BuildContext context, dom.Element element) {
    final children = element.children.toList(growable: false);
    if (children.isEmpty) return const SizedBox.shrink();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _htmlWidget(context, children.first.outerHtml),
        const SizedBox(width: 9),
        if (children.length > 1)
          Expanded(
            child: _htmlWidget(
              context,
              children.skip(1).map((child) => child.outerHtml).join(),
            ),
          ),
      ],
    );
  }

  Widget _wrappingFlex(BuildContext context, dom.Element element) => Wrap(
    spacing: 12,
    runSpacing: 8,
    children: [
      for (final child in element.children)
        _htmlWidget(context, child.outerHtml),
    ],
  );

  Widget _localBackground(
    BuildContext context,
    dom.Element element,
    String source,
  ) {
    final height = element.classes.contains('banner')
        ? (MediaQuery.sizeOf(context).width <= 820 ? 76.0 : 112.0)
        : 120.0;
    return SizedBox(
      width: double.infinity,
      height: height,
      child: StableReaderImage(
        cacheKey: '${widget.resourceCacheKey}:background:$source',
        sessionCache: widget.imageCache,
        loader: () => _loadResource(source),
        width: double.infinity,
        height: height,
        fit: BoxFit.cover,
        alignment: const Alignment(0, -0.02),
      ),
    );
  }

  Widget? _localImage(BuildContext context, dom.Element element) {
    final source = element.attributes['src']?.trim();
    if (source == null || source.isEmpty) {
      return const SizedBox(height: 120, child: MissingResourcePlaceholder());
    }
    final uri = Uri.tryParse(source);
    // Only supported inline/network images may use the HTML image provider.
    // file:/asset: references in imported documents are not app-owned assets;
    // resolve them through the safe resource loader (or show the placeholder).
    if (uri != null && const ['http', 'https', 'data'].contains(uri.scheme)) {
      return null;
    }
    final avatar = element.classes.contains('avatar');
    final declaredWidth = double.tryParse(element.attributes['width'] ?? '');
    final declaredHeight = double.tryParse(element.attributes['height'] ?? '');
    final image = StableReaderImage(
      cacheKey: '${widget.resourceCacheKey}:$source',
      sessionCache: widget.imageCache,
      loader: () => _loadResource(source),
      width: avatar ? 84 : declaredWidth,
      height: avatar ? 84 : declaredHeight,
      fit: avatar ? BoxFit.cover : BoxFit.contain,
      semanticLabel: element.attributes['alt'],
      onTapImage: (payload) => unawaited(
        ImageLightbox.show(
          context,
          payload.bytes,
          sourceRect: payload.sourceRect,
          intrinsicSize: payload.intrinsicSize,
          previewCacheWidth: payload.previewCacheWidth,
          sourceBorderRadius: avatar
              ? BorderRadius.circular(42)
              : BorderRadius.circular(8),
        ),
      ),
    );
    if (avatar) {
      return ClipOval(child: SizedBox.square(dimension: 84, child: image));
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: ClipRRect(borderRadius: BorderRadius.circular(12), child: image),
    );
  }

  ({int total, int reply, int creator, int retweet}) get _stats =>
      reportPeriods[_period] ?? reportPeriods[defaultReportPeriod]!;

  String _percent(int value) => reportPercent(value, _stats.total);
}

class _HtmlPlaceholder extends StatelessWidget {
  const _HtmlPlaceholder({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.symmetric(vertical: 10),
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [Icon(icon), const SizedBox(height: 6), Text(label)],
    ),
  );
}
