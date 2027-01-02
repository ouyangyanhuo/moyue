import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/features/reader/epub/epub_scroll_anchors.dart';
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/services/book/epub_reader_engine.dart';
import 'package:moyue_application/widgets/image_lightbox.dart';
import 'package:moyue_application/widgets/ink_page_turn_guide.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';
import 'package:moyue_application/widgets/stable_reader_image.dart';

class EpubPageSurface extends StatelessWidget {
  const EpubPageSurface({
    super.key,
    required this.captureKey,
    required this.loading,
    required this.error,
    required this.settings,
    required this.topInset,
    required this.bottomInset,
    required this.horizontalPadding,
    required this.chapterTitle,
    required this.inkMode,
    required this.reducedMotion,
    required this.scrubSlideAnim,
    required this.scrubRecedeAnim,
    required this.scrubMotionDirection,
    required this.scrubMotionVertical,
    required this.pageTurnGuide,
    required this.positionChanges,
    required this.pageIndicatorText,
    required this.bookFraction,
    required this.content,
  });

  final GlobalKey captureKey;
  final bool loading;
  final String? error;
  final EpubReaderSettings settings;
  final double topInset;
  final double bottomInset;
  final double horizontalPadding;
  final String chapterTitle;
  final bool inkMode;
  final bool reducedMotion;
  final Animation<double> scrubSlideAnim;
  final Animation<double> scrubRecedeAnim;
  final int scrubMotionDirection;
  final bool scrubMotionVertical;
  final InkPageTurnGuideController pageTurnGuide;
  final Listenable positionChanges;
  final String Function() pageIndicatorText;
  final double Function() bookFraction;
  final Widget content;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final zh = context.isChinese;

    return RepaintBoundary(
      key: captureKey,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const Positioned.fill(child: MoyueBackdrop()),
          Positioned.fill(
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            error!,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 16),
                          OutlinedButton(
                            onPressed: () => moyuePopCurrentRoute(context),
                            child: Text(zh ? '返回' : 'Back'),
                          ),
                        ],
                      ),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(height: topInset + 6),
                      if (settings.showHeaderFooter)
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            horizontalPadding,
                            2,
                            horizontalPadding,
                            8,
                          ),
                          child: Text(
                            chapterTitle,
                            key: const ValueKey('book-running-header'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.onSurfaceVariant.withValues(
                                alpha: inkMode ? 0.85 : 0.68,
                              ),
                            ),
                          ),
                        ),
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            AnimatedBuilder(
                              key: const ValueKey('book-scrub-motion-layer'),
                              animation: Listenable.merge([
                                scrubSlideAnim,
                                scrubRecedeAnim,
                              ]),
                              child: content,
                              builder: (context, child) {
                                final recedeRaw = (inkMode || reducedMotion)
                                    ? 0.0
                                    : scrubRecedeAnim.value;
                                final slideAnimating =
                                    !inkMode &&
                                    !reducedMotion &&
                                    scrubSlideAnim.value < 1.0 &&
                                    scrubMotionDirection != 0;
                                double scale = 1.0;
                                double dx = 0.0;
                                double dy = 0.0;
                                double opacity = 1.0;
                                if (recedeRaw > 0.0005) {
                                  final recedeT = Curves.easeOutCubic.transform(
                                    recedeRaw.clamp(0.0, 1.0),
                                  );
                                  scale = 1.0 - 0.015 * recedeT;
                                }
                                if (slideAnimating) {
                                  final slideT = Curves.easeOutCubic.transform(
                                    scrubSlideAnim.value.clamp(0.0, 1.0),
                                  );
                                  final remaining = 1.0 - slideT;
                                  if (scrubMotionVertical) {
                                    dy =
                                        scrubMotionDirection *
                                        18.0 *
                                        remaining;
                                  } else {
                                    dx =
                                        scrubMotionDirection *
                                        20.0 *
                                        remaining;
                                  }
                                  opacity = (0.74 + 0.26 * slideT).clamp(
                                    0.0,
                                    1.0,
                                  );
                                }
                                // Keep fixed tree depth so CustomScrollView /
                                // HtmlWidget / ScrollController never remount
                                // when scrub animations start or settle.
                                final matrix =
                                    (scale == 1.0 && dx == 0.0 && dy == 0.0)
                                    ? Matrix4.identity()
                                    : (Matrix4.translationValues(dx, dy, 0.0)
                                        ..multiply(
                                          Matrix4.diagonal3Values(
                                            scale,
                                            scale,
                                            1.0,
                                          ),
                                        ));
                                return Opacity(
                                  opacity: opacity,
                                  child: Transform(
                                    alignment: Alignment.center,
                                    transform: matrix,
                                    child: child,
                                  ),
                                );
                              },
                            ),
                            Positioned.fill(
                              child: InkPageTurnGuideOverlay(
                                controller: pageTurnGuide,
                                horizontalInset: horizontalPadding,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (settings.showHeaderFooter)
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            horizontalPadding,
                            6,
                            horizontalPadding,
                            bottomInset + 10,
                          ),
                          child: ListenableBuilder(
                            listenable: positionChanges,
                            builder: (context, _) => Row(
                              children: [
                                Text(
                                  pageIndicatorText(),
                                  key: const ValueKey('book-page-indicator'),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.onSurfaceVariant.withValues(
                                      alpha: inkMode ? 0.85 : 0.68,
                                    ),
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  '${(bookFraction() * 100).toStringAsFixed(1)}%',
                                  key: const ValueKey('book-progress-footer'),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.onSurfaceVariant.withValues(
                                      alpha: inkMode ? 0.85 : 0.68,
                                    ),
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        SizedBox(height: bottomInset + 10),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class EpubReaderContentView extends StatelessWidget {
  const EpubReaderContentView({
    super.key,
    required this.chapter,
    required this.chapterIndex,
    required this.viewportGeneration,
    required this.pivot,
    required this.htmlKey,
    required this.pageClipKey,
    required this.scrollController,
    required this.scrollAnchors,
    required this.settings,
    required this.bodyStyle,
    required this.titleStyle,
    required this.horizontalPadding,
    required this.engine,
    required this.imageCache,
    required this.onTailSpacerChanged,
    required this.wrapScrollListeners,
    required this.onTapUrl,
    required this.onOpenChapter,
  });

  final BookChapterContent? chapter;
  final int chapterIndex;
  final int viewportGeneration;
  final int pivot;
  final GlobalKey<HtmlWidgetState> htmlKey;
  final GlobalKey pageClipKey;
  final ScrollController scrollController;
  final EpubScrollAnchors scrollAnchors;
  final EpubReaderSettings settings;
  final TextStyle bodyStyle;
  final TextStyle titleStyle;
  final double horizontalPadding;
  final EpubReaderEngine? engine;
  final ReaderImageSessionCache imageCache;
  final ValueChanged<double> onTailSpacerChanged;
  final Widget Function(Widget child) wrapScrollListeners;
  final Future<bool> Function(String url, BookChapterContent chapter) onTapUrl;
  final ValueChanged<int> onOpenChapter;

  @override
  Widget build(BuildContext context) {
    final activeChapter = chapter;
    if (activeChapter == null) return const SizedBox.shrink();

    final isPaged = settings.readingMode == EpubReadingMode.paged;
    final sections = activeChapter.epubSections;
    const center = ValueKey('epub-center');
    return LayoutBuilder(
      builder: (context, viewportConstraints) {
        final viewportHeight = viewportConstraints.maxHeight.isFinite
            ? viewportConstraints.maxHeight
            : MediaQuery.sizeOf(context).height;
        final tailSpacer = isPaged ? math.max(0.0, viewportHeight) : 0.0;
        onTailSpacerChanged(tailSpacer);
        final maxImageHeight = isPaged
            ? math.max(180.0, viewportHeight - 24.0)
            : null;

        Widget html(String htmlContent, {int? section}) => HtmlWidget(
          htmlContent,
          key: section == null || section == pivot ? htmlKey : ValueKey(section),
          renderMode: section == null
              ? RenderMode.sliverList
              : RenderMode.column,
          factoryBuilder: () => EpubPositionFactory(
            scrollAnchors,
            (id) => activeChapter.epubPositionIds.contains(id),
          ),
          textStyle: bodyStyle,
          customStylesBuilder: (element) {
            if (element.localName == 'p') {
              return {
                'margin':
                    '0 0 ${(settings.fontSize * 0.65).toStringAsFixed(1)}px 0',
                'text-align': 'justify',
                if (settings.firstLineIndent) 'text-indent': '2em',
              };
            }
            if (element.localName == 'h1' ||
                element.localName == 'h2' ||
                element.localName == 'h3') {
              return {'font-weight': '600', 'margin': '14px 0 12px 0'};
            }
            if (element.localName == 'blockquote') {
              return {
                'margin': '10px 0 14px 12px',
                'padding': '4px 0 4px 12px',
              };
            }
            return null;
          },
          customWidgetBuilder: (element) {
            if (element.localName != 'img') return null;
            final src = element.attributes['src'];
            if (src == null || src.isEmpty) return null;
            final sourceType = src.toLowerCase();
            if (sourceType.startsWith('http://') ||
                sourceType.startsWith('https://') ||
                sourceType.startsWith('data:')) {
              return null;
            }
            final width = double.tryParse(element.attributes['width'] ?? '');
            final height = double.tryParse(element.attributes['height'] ?? '');
            final ratio = (width ?? 0) / (height ?? 0);
            // Custom widgets bypass the HTML factory's buildImage hook.
            return EpubScrollMarker(
              anchors: scrollAnchors,
              blockId: element.id,
              isImage: true,
              child: EpubInlineImage(
                placeholderRatio: ratio.isFinite && ratio > 0 ? ratio : null,
                maxHeight: maxImageHeight,
                archivePath: src,
                engine: engine!,
                cache: imageCache,
              ),
            );
          },
          onTapUrl: (url) => onTapUrl(url, activeChapter),
        );
        Widget block(int index) => Padding(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            index == 0 ? 8 : 0,
            horizontalPadding,
            index == sections.length - 1 && isPaged ? 16 : 0,
          ),
          child: html(sections[index], section: index),
        );
        return KeyedSubtree(
          key: ValueKey('epub-scroll-view-$chapterIndex'),
          child: EpubPageClipBox(
            key: pageClipKey,
            enabled: isPaged,
            child: wrapScrollListeners(
              CustomScrollView(
                key: ValueKey((chapterIndex, viewportGeneration)),
                controller: scrollController,
                center: sections.isEmpty ? null : center,
                physics: isPaged
                    ? const NeverScrollableScrollPhysics()
                    : const BouncingScrollPhysics(),
                slivers: [
                  if (sections.isNotEmpty) ...[
                    if (pivot > 0)
                      SliverList.builder(
                        itemCount: pivot,
                        itemBuilder: (_, i) => block(pivot - 1 - i),
                      ),
                    SliverList.builder(
                      key: center,
                      itemCount: sections.length - pivot,
                      itemBuilder: (_, i) => block(pivot + i),
                    ),
                  ] else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        horizontalPadding,
                        8,
                        horizontalPadding,
                        isPaged ? 16 : 0,
                      ),
                      sliver: (activeChapter.html ?? '').trim().isEmpty
                          ? SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 40,
                                ),
                                child: Text(
                                  activeChapter.title,
                                  style: titleStyle,
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            )
                          : html(activeChapter.html!),
                    ),
                  if (isPaged)
                    SliverToBoxAdapter(child: SizedBox(height: tailSpacer))
                  else
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          settings.horizontalPadding,
                          0,
                          settings.horizontalPadding,
                          48,
                        ),
                        child: EpubChapterFooterNav(
                          hasPrev: chapterIndex > 0,
                          hasNext:
                              engine != null &&
                              chapterIndex + 1 < engine!.chapterCount,
                          onPrevious: () => onOpenChapter(chapterIndex - 1),
                          onNext: () => onOpenChapter(chapterIndex + 1),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class EpubChapterFooterNav extends StatelessWidget {
  const EpubChapterFooterNav({
    super.key,
    required this.hasPrev,
    required this.hasNext,
    required this.onPrevious,
    required this.onNext,
  });

  final bool hasPrev;
  final bool hasNext;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final zh = context.isChinese;
    final colors = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 16),
      child: Column(
        children: [
          Divider(
            height: 1,
            thickness: 0.6,
            color: colors.outlineVariant.withValues(alpha: 0.55),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: hasPrev ? onPrevious : null,
                  child: Text(zh ? '上一章' : 'Previous'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: hasNext ? onNext : null,
                  child: Text(zh ? '下一章' : 'Next chapter'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class EpubInlineImage extends StatelessWidget {
  const EpubInlineImage({
    super.key,
    required this.archivePath,
    this.placeholderRatio,
    this.maxHeight,
    required this.engine,
    required this.cache,
  });

  final String archivePath;
  final double? placeholderRatio;
  final double? maxHeight;
  final EpubReaderEngine engine;
  final ReaderImageSessionCache cache;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: StableReaderImage(
          loader: () => engine.loadResource(archivePath),
          placeholderAspectRatio: placeholderRatio ?? 16 / 9,
          maxHeight: maxHeight,
          prepareDimensions: placeholderRatio == null,
          cacheKey: 'epub:$archivePath',
          sessionCache: cache,
          onTapImage: (payload) {
            unawaited(
              ImageLightbox.show(
                context,
                payload.bytes,
                sourceRect: payload.sourceRect,
                intrinsicSize: payload.intrinsicSize,
                previewCacheWidth: payload.previewCacheWidth,
              ),
            );
          },
        ),
      ),
    );
  }
}
