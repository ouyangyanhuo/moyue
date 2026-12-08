import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/models/feed_models.dart';
import 'package:moyue_application/services/rss_service.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';
import 'package:moyue_application/widgets/reader_top_edge_scrim.dart';
import 'package:moyue_application/widgets/section_label.dart';

/// Shared state bridge between the top-level RSS directory (`RssPage`) and a
/// drilled-in article list page ([RssFeedArticlesPage]) so refreshes, URL/name
/// edits, and deletions stay immediately synchronized across both routes.
class RssFeedDirectoryBridge {
  const RssFeedDirectoryBridge({
    required this.listenable,
    required this.sourceById,
    required this.articlesFor,
    required this.iconFor,
    required this.failureMessageFor,
    required this.isLoadingSource,
    required this.loadingProgress,
    required this.onRefreshAll,
    required this.onRefreshSource,
    required this.onEditSource,
    required this.onDeleteSource,
    required this.onOpenArticle,
  });

  final ValueListenable<int> listenable;
  final FeedSource? Function(String id) sourceById;
  final List<FeedArticle> Function(String? sourceId) articlesFor;
  final Uint8List? Function(String sourceId) iconFor;
  final String? Function(BuildContext context, String sourceId)
  failureMessageFor;
  final bool Function(String? sourceId) isLoadingSource;
  final ValueListenable<FeedRefreshProgress?> loadingProgress;
  final Future<void> Function() onRefreshAll;
  final Future<void> Function(FeedSource source) onRefreshSource;
  final Future<void> Function(FeedSource source, {BuildContext? sheetContext})
  onEditSource;
  final Future<bool> Function(FeedSource source, {BuildContext? dialogContext})
  onDeleteSource;
  final Future<void> Function(
    BuildContext context,
    FeedArticle article, {
    Object? heroTag,
  })
  onOpenArticle;
}

/// Level-2 RSS article timeline for either all feeds (`sourceId == null`) or a
/// single feed (`sourceId != null`).
class RssFeedArticlesPage extends StatefulWidget {
  const RssFeedArticlesPage({
    required this.bridge,
    this.sourceId,
    this.initialTitle,
    this.titleHeroTag,
    super.key,
  });

  final RssFeedDirectoryBridge bridge;
  final String? sourceId;
  final String? initialTitle;
  final Object? titleHeroTag;

  @override
  State<RssFeedArticlesPage> createState() => _RssFeedArticlesPageState();
}

class _RssFeedArticlesPageState extends State<RssFeedArticlesPage> {
  Future<void> _handleRefresh(FeedSource? source) {
    if (source == null) return widget.bridge.onRefreshAll();
    return widget.bridge.onRefreshSource(source);
  }

  Future<void> _showSourceActions(FeedSource source) async {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final action = await showModalBottomSheet<_FeedAction>(
      context: context,
      sheetAnimationStyle: moyueSheetAnimationStyle(context),
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      source.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(sheetContext).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      source.url.toString(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(sheetContext).textTheme.bodySmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              Divider(
                height: 1,
                thickness: 0.6,
                color: colors.outlineVariant.withValues(alpha: 0.5),
              ),
              ListTile(
                leading: const Icon(Icons.edit_outlined, size: 21),
                title: Text(l10n.editRssSubscription),
                onTap: () => Navigator.pop(sheetContext, _FeedAction.edit),
              ),
              ListTile(
                leading: const Icon(Icons.refresh_rounded, size: 21),
                title: Text(l10n.refreshThisSource),
                onTap: () => Navigator.pop(sheetContext, _FeedAction.refresh),
              ),
              ListTile(
                leading: const Icon(Icons.link_rounded, size: 21),
                title: Text(l10n.copySubscriptionAddress),
                onTap: () => Navigator.pop(sheetContext, _FeedAction.copyUrl),
              ),
              ListTile(
                leading: Icon(
                  Icons.delete_outline_rounded,
                  size: 21,
                  color: colors.error,
                ),
                title: Text(
                  l10n.delete,
                  style: TextStyle(color: colors.error),
                ),
                onTap: () => Navigator.pop(sheetContext, _FeedAction.delete),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _FeedAction.edit:
        await widget.bridge.onEditSource(source, sheetContext: context);
      case _FeedAction.refresh:
        await widget.bridge.onRefreshSource(source);
      case _FeedAction.copyUrl:
        await Clipboard.setData(ClipboardData(text: source.url.toString()));
        if (mounted) {
          showMoyueSnackBar(context, l10n.subscriptionAddressCopied);
        }
      case _FeedAction.delete:
        final deleted = await widget.bridge.onDeleteSource(
          source,
          dialogContext: context,
        );
        if (deleted && mounted) {
          moyuePopCurrentRoute(context);
        }
    }
  }

  List<_ArticleDateSection> _groupArticlesByDate(
    BuildContext context,
    List<FeedArticle> articles,
  ) {
    final l10n = context.l10n;
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final yesterdayStart = todayStart.subtract(const Duration(days: 1));

    final today = <FeedArticle>[];
    final yesterday = <FeedArticle>[];
    final earlier = <FeedArticle>[];

    for (final article in articles) {
      final published = article.publishedAt?.toLocal();
      if (published == null) {
        earlier.add(article);
      } else if (!published.isBefore(todayStart)) {
        today.add(article);
      } else if (!published.isBefore(yesterdayStart)) {
        yesterday.add(article);
      } else {
        earlier.add(article);
      }
    }

    return [
      if (today.isNotEmpty)
        _ArticleDateSection(label: l10n.rssSectionToday, articles: today),
      if (yesterday.isNotEmpty)
        _ArticleDateSection(
          label: l10n.rssSectionYesterday,
          articles: yesterday,
        ),
      if (earlier.isNotEmpty)
        _ArticleDateSection(label: l10n.rssSectionEarlier, articles: earlier),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    final inkMode =
        (DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false) ||
        (theme.extension<MoyueInkTheme>()?.enabled ?? false);
    final mediaQuery = MediaQuery.of(context);
    final topInset = mediaQuery.padding.top + (inkMode ? 60.0 : 66.0);
    final bottomInset = mediaQuery.padding.bottom + 36.0;
    final backTooltip = MaterialLocalizations.of(context).backButtonTooltip;
    final isSingleSource = widget.sourceId != null;

    return ValueListenableBuilder<int>(
      valueListenable: widget.bridge.listenable,
      builder: (context, _, _) {
        final source = isSingleSource
            ? widget.bridge.sourceById(widget.sourceId!)
            : null;
        final title = isSingleSource
            ? (source?.title ?? widget.initialTitle ?? l10n.subscriptionsTitle)
            : l10n.allUpdates;
        final articles = widget.bridge.articlesFor(widget.sourceId);
        final failureMessage = isSingleSource
            ? widget.bridge.failureMessageFor(context, widget.sourceId!)
            : null;
        final isLoading = widget.bridge.isLoadingSource(widget.sourceId);
        final sections = _groupArticlesByDate(context, articles);

        final scrollBody = RefreshIndicator(
          edgeOffset: topInset,
          onRefresh: () => _handleRefresh(source),
          child: CustomScrollView(
            physics: inkMode
                ? const ClampingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  )
                : const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
            slivers: [
              SliverToBoxAdapter(child: SizedBox(height: topInset)),
              if (isSingleSource && source != null && isLoading)
                SliverToBoxAdapter(
                  child: ValueListenableBuilder<FeedRefreshProgress?>(
                    valueListenable: widget.bridge.loadingProgress,
                    builder: (context, progress, _) => Padding(
                      padding: const EdgeInsets.fromLTRB(22, 2, 22, 8),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.8,
                              value: progress?.fraction,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              formatRssRefreshStatus(context, progress),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (isSingleSource && source != null && failureMessage != null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(22, 4, 22, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          failureMessage,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.error,
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            TextButton(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 0,
                                  vertical: 4,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: () =>
                                  widget.bridge.onRefreshSource(source),
                              child: Text(l10n.retryOperation),
                            ),
                            const SizedBox(width: 18),
                            TextButton(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 0,
                                  vertical: 4,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: () => widget.bridge.onEditSource(
                                source,
                                sheetContext: context,
                              ),
                              child: Text(l10n.rssEditAddressAction),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Divider(
                          height: 1,
                          thickness: 0.6,
                          color: colors.outlineVariant.withValues(alpha: 0.55),
                        ),
                      ],
                    ),
                  ),
                ),
              if (articles.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(22, 28, 22, bottomInset),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isSingleSource
                              ? l10n.rssPullToRefreshFeed
                              : l10n.pullToRefreshSources,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        if (source != null) ...[
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              OutlinedButton.icon(
                                onPressed: isLoading
                                    ? null
                                    : () =>
                                          widget.bridge.onRefreshSource(source),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      inkMode ? 4 : 12,
                                    ),
                                  ),
                                  side: BorderSide(
                                    color: inkMode
                                        ? colors.onSurface
                                        : colors.outlineVariant,
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.refresh_rounded,
                                  size: 18,
                                ),
                                label: Text(l10n.refreshThisSource),
                              ),
                              const SizedBox(width: 10),
                              TextButton(
                                onPressed: () => widget.bridge.onEditSource(
                                  source,
                                  sheetContext: context,
                                ),
                                child: Text(l10n.rssEditAddressAction),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              else ...[
                for (var s = 0; s < sections.length; s++) ...[
                  SliverToBoxAdapter(
                    child: SectionLabel(
                      sections[s].label,
                      action: s == 0
                          ? Text(
                              '${articles.length}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            )
                          : null,
                    ),
                  ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      0,
                      16,
                      s == sections.length - 1 ? bottomInset : 4,
                    ),
                    sliver: SliverList.separated(
                      itemCount: sections[s].articles.length,
                      separatorBuilder: (context, _) => Divider(
                        height: 1,
                        thickness: 0.6,
                        indent: 6,
                        endIndent: 6,
                        color: colors.outlineVariant.withValues(
                          alpha: inkMode ? 0.75 : 0.5,
                        ),
                      ),
                      itemBuilder: (context, index) {
                        final article = sections[s].articles[index];
                        final heroTag =
                            'rss-article-title:${widget.sourceId ?? 'all'}:${article.id}';
                        return RssArticleRow(
                          key: ValueKey('rss-article-row-${article.id}'),
                          article: article,
                          showSource: !isSingleSource,
                          sourceIconBytes: isSingleSource
                              ? null
                              : widget.bridge.iconFor(article.sourceId),
                          titleHeroTag: heroTag,
                          onTap: () => widget.bridge.onOpenArticle(
                            context,
                            article,
                            heroTag: heroTag,
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ],
          ),
        );

        if (inkMode) {
          return Scaffold(
            backgroundColor: colors.surface,
            body: Stack(
              fit: StackFit.expand,
              children: [
                const Positioned.fill(child: MoyueBackdrop()),
                Positioned.fill(child: scrollBody),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: _InkRssArticlesHeader(
                    title: title,
                    backTooltip: backTooltip,
                    actionTooltip: source != null ? l10n.rssSourceActions : null,
                    onBack: () => moyuePopCurrentRoute(context),
                    onAction: source != null
                        ? () => _showSourceActions(source)
                        : null,
                  ),
                ),
              ],
            ),
          );
        }

        return Scaffold(
          backgroundColor: colors.surface,
          body: GlassBackdropGroup.hoisted(
            backdrop: Positioned.fill(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const Positioned.fill(child: MoyueBackdrop()),
                  Positioned.fill(child: scrollBody),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: ReaderTopEdgeScrim(
                      surfaceColor: colors.surface,
                      topPadding: mediaQuery.padding.top,
                    ),
                  ),
                ],
              ),
            ),
            overlay: Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: FloatingDocumentHeader(
                    title: title,
                    titleHeroTag: widget.titleHeroTag,
                    onBack: () => moyuePopCurrentRoute(context),
                    onTitleTap: source != null
                        ? () => widget.bridge.onEditSource(
                            source,
                            sheetContext: context,
                          )
                        : null,
                    actionKey: source != null
                        ? const ValueKey('rss-source-actions-button')
                        : null,
                    actionIcon: source != null
                        ? Icons.more_horiz_rounded
                        : null,
                    actionLabel: source != null ? l10n.rssSourceActions : null,
                    onAction: source != null
                        ? () => _showSourceActions(source)
                        : null,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

enum _FeedAction { edit, refresh, copyUrl, delete }

class _ArticleDateSection {
  const _ArticleDateSection({required this.label, required this.articles});
  final String label;
  final List<FeedArticle> articles;
}

class _InkRssArticlesHeader extends StatelessWidget {
  const _InkRssArticlesHeader({
    required this.title,
    required this.backTooltip,
    required this.onBack,
    this.actionTooltip,
    this.onAction,
  });

  final String title;
  final String backTooltip;
  final String? actionTooltip;
  final VoidCallback onBack;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surface,
      elevation: 0,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.onSurface, width: 1)),
        ),
        child: SafeArea(
          bottom: false,
          child: SizedBox(
            height: 52,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left_rounded, size: 24),
                    tooltip: backTooltip,
                    color: colors.onSurface,
                    onPressed: onBack,
                  ),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                  if (onAction != null)
                    IconButton(
                      key: const ValueKey('rss-source-actions-button'),
                      icon: const Icon(Icons.more_horiz_rounded, size: 22),
                      tooltip: actionTooltip,
                      color: colors.onSurface,
                      onPressed: onAction,
                    )
                  else
                    const SizedBox(width: 48),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Editorial article row used across both the aggregated timeline, single-feed
/// pages, and top-level search results. Uses clean spatial alignment rather
/// than middle-dot separators or badge clutter.
class RssArticleRow extends StatelessWidget {
  const RssArticleRow({
    required this.article,
    required this.onTap,
    this.showSource = true,
    this.sourceIconBytes,
    this.titleHeroTag,
    super.key,
  });

  final FeedArticle article;
  final VoidCallback onTap;
  final bool showSource;
  final Uint8List? sourceIconBytes;
  final Object? titleHeroTag;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode =
        (DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false) ||
        (theme.extension<MoyueInkTheme>()?.enabled ?? false);
    final titleText = article.title.trim().isEmpty
        ? context.l10n.untitledArticle
        : article.title;
    final timeText = _relativeTime(context, article.publishedAt);
    final authorText = article.author?.trim() ?? '';

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(inkMode ? 4 : 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(inkMode ? 4 : 10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (showSource) ...[
                Row(
                  children: [
                    _MiniSourceIcon(
                      sourceTitle: article.sourceTitle,
                      bytes: sourceIconBytes,
                      inkMode: inkMode,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        article.sourceTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          letterSpacing: 0.15,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      timeText,
                      maxLines: 1,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        letterSpacing: 0.15,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
              ],
              MoyueTitleHero(
                tag: titleHeroTag,
                title: titleText,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  height: 1.36,
                ),
                child: Text(
                  titleText,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    height: 1.36,
                  ),
                ),
              ),
              if (article.summary.isNotEmpty) ...[
                const SizedBox(height: 5),
                Text(
                  article.summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.55,
                  ),
                ),
              ],
              if (!showSource) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    Text(
                      timeText,
                      maxLines: 1,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        letterSpacing: 0.15,
                      ),
                    ),
                    if (authorText.isNotEmpty) ...[
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          authorText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            letterSpacing: 0.15,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String _relativeTime(BuildContext context, DateTime? time) {
    if (time == null) return context.l10n.unknownTime;
    final difference = DateTime.now().difference(time);
    if (difference.inMinutes < 60) {
      return context.l10n.minutesAgo(difference.inMinutes.clamp(1, 59).toInt());
    }
    if (difference.inHours < 24) {
      return context.l10n.hoursAgo(difference.inHours);
    }
    return context.l10n.daysAgo(difference.inDays);
  }
}

class _MiniSourceIcon extends StatelessWidget {
  const _MiniSourceIcon({
    required this.sourceTitle,
    required this.bytes,
    required this.inkMode,
  });

  final String sourceTitle;
  final Uint8List? bytes;
  final bool inkMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final monogram = sourceTitle.trim().isEmpty
        ? 'R'
        : sourceTitle.trim().characters.first.toUpperCase();
    final fallback = Container(
      width: 16,
      height: 16,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: inkMode
            ? Colors.transparent
            : colors.surfaceContainerHighest.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(inkMode ? 2 : 4),
        border: inkMode ? Border.all(color: colors.onSurface, width: 0.8) : null,
      ),
      child: Text(
        monogram,
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: 10,
          height: 1,
          color: colors.onSurface,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    if (bytes == null) return fallback;
    return SizedBox.square(
      dimension: 16,
      child: RssSiteIconAvatar(
        bytes: bytes!,
        borderRadius: inkMode ? 2 : 4,
        inkMode: inkMode,
        fallback: fallback,
      ),
    );
  }
}

/// Renders a feed's site icon with automatic Ink Mode grayscale conversion and
/// graceful fallback to the monogram widget.
class RssSiteIconAvatar extends StatelessWidget {
  const RssSiteIconAvatar({
    required this.bytes,
    required this.borderRadius,
    required this.inkMode,
    required this.fallback,
    super.key,
  });

  static const _inkGrayscale = ColorFilter.matrix(<double>[
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0, 0, 0, 1, 0,
  ]);

  final Uint8List bytes;
  final double borderRadius;
  final bool inkMode;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final image = Image.memory(
      bytes,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      errorBuilder: (context, error, stackTrace) => Center(child: fallback),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: inkMode
          ? ColorFiltered(colorFilter: _inkGrayscale, child: image)
          : image,
    );
  }
}

String formatRssRefreshStatus(
  BuildContext context,
  FeedRefreshProgress? progress,
) {
  final l10n = context.l10n;
  if (progress == null) return l10n.rssStatusConnecting;
  return switch (progress.phase) {
    FeedRefreshPhase.connecting => l10n.rssStatusConnecting,
    FeedRefreshPhase.downloading => () {
      if (progress.fraction == null) return l10n.rssStatusUpdating;
      final percent = (progress.fraction! * 100).round().clamp(1, 99);
      if (progress.totalBytes != null && progress.totalBytes! > 0) {
        return l10n.rssStatusDownloadingTotal(
          percent,
          _formatRssBytes(progress.totalBytes!),
        );
      }
      if (progress.receivedBytes > 0) {
        return l10n.rssStatusDownloadingReceived(
          percent,
          _formatRssBytes(progress.receivedBytes),
        );
      }
      return l10n.rssStatusDownloading(percent);
    }(),
    FeedRefreshPhase.parsing => l10n.rssStatusParsing,
    FeedRefreshPhase.completed => l10n.rssStatusUpdated,
  };
}

String _formatRssBytes(int bytes) {
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
  if (bytes >= 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '$bytes B';
}
