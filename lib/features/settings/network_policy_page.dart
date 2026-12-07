import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/widgets/moyue_glass_title_pill.dart';
import 'package:moyue_application/widgets/reader_top_edge_scrim.dart';
import 'package:moyue_application/widgets/section_label.dart';

typedef _NetworkEndpointEntry = ({
  String title,
  String endpoint,
  String trigger,
  String reason,
});

/// 与开源协议页保持一致的编辑纸面与液态玻璃风格，透明列出墨阅会访问的所有
/// 在线网络接口、触发时机及访问原因。
class NetworkPolicyPage extends StatelessWidget {
  const NetworkPolicyPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    final inkMode =
        (DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false) ||
        (theme.extension<MoyueInkTheme>()?.enabled ?? false);
    final mediaQuery = MediaQuery.of(context);
    final horizontalPadding = math.max(16.0, (mediaQuery.size.width - 680.0) / 2);
    final topInset = mediaQuery.padding.top + (inkMode ? 68.0 : 76.0);
    final bottomInset = mediaQuery.padding.bottom + 28.0;
    final backTooltip = MaterialLocalizations.of(context).backButtonTooltip;
    final dividerColor = colors.outlineVariant.withValues(
      alpha: inkMode ? 0.75 : 0.45,
    );

    final builtInEndpoints = <_NetworkEndpointEntry>[
      (
        title: l10n.networkUpdateCheckTitle,
        endpoint: 'https://api.fmcf.cc/api/v3/s/build/moyue_update.json',
        trigger: l10n.networkUpdateCheckTrigger,
        reason: l10n.networkUpdateCheckReason,
      ),
    ];

    final userTriggeredEndpoints = <_NetworkEndpointEntry>[
      (
        title: l10n.networkRssFeedTitle,
        endpoint: l10n.networkRssFeedEndpoint,
        trigger: l10n.networkRssFeedTrigger,
        reason: l10n.networkRssFeedReason,
      ),
      (
        title: l10n.networkFeedIconTitle,
        endpoint: l10n.networkFeedIconEndpoint,
        trigger: l10n.networkFeedIconTrigger,
        reason: l10n.networkFeedIconReason,
      ),
      (
        title: l10n.networkRssExtractTitle,
        endpoint: l10n.networkRssExtractEndpoint,
        trigger: l10n.networkRssExtractTrigger,
        reason: l10n.networkRssExtractReason,
      ),
      (
        title: l10n.networkRemoteImagesTitle,
        endpoint: l10n.networkRemoteImagesEndpoint,
        trigger: l10n.networkRemoteImagesTrigger,
        reason: l10n.networkRemoteImagesReason,
      ),
      (
        title: l10n.networkExternalLinksTitle,
        endpoint: l10n.networkExternalLinksEndpoint,
        trigger: l10n.networkExternalLinksTrigger,
        reason: l10n.networkExternalLinksReason,
      ),
    ];

    final scrollBody = CustomScrollView(
      physics: inkMode
          ? const ClampingScrollPhysics()
          : const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            topInset,
            horizontalPadding,
            0,
          ),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 4, 6, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.networkPolicyHeadline,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        l10n.networkPolicySummary,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.55,
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, thickness: 0.6, color: dividerColor),
                const SizedBox(height: 6),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.symmetric(
            horizontal: math.max(0.0, horizontalPadding - 16.0),
          ),
          sliver: SliverToBoxAdapter(
            child: SectionLabel(
              l10n.networkBuiltInSection,
              action: Text(
                '${builtInEndpoints.length}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
          sliver: SliverList.separated(
            itemCount: builtInEndpoints.length,
            separatorBuilder: (context, _) => Divider(
              height: 1,
              thickness: 0.6,
              indent: 6,
              endIndent: 6,
              color: dividerColor,
            ),
            itemBuilder: (context, index) =>
                _NetworkEndpointRow(entry: builtInEndpoints[index]),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            math.max(0.0, horizontalPadding - 16.0),
            6,
            math.max(0.0, horizontalPadding - 16.0),
            0,
          ),
          sliver: SliverToBoxAdapter(
            child: SectionLabel(
              l10n.networkUserTriggeredSection,
              action: Text(
                '${userTriggeredEndpoints.length}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            0,
            horizontalPadding,
            bottomInset,
          ),
          sliver: SliverList.separated(
            itemCount: userTriggeredEndpoints.length,
            separatorBuilder: (context, _) => Divider(
              height: 1,
              thickness: 0.6,
              indent: 6,
              endIndent: 6,
              color: dividerColor,
            ),
            itemBuilder: (context, index) =>
                _NetworkEndpointRow(entry: userTriggeredEndpoints[index]),
          ),
        ),
      ],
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
              child: _InkNetworkPolicyHeader(
                key: const ValueKey('ink-network-policy-header'),
                title: l10n.networkPolicy,
                backTooltip: backTooltip,
                onBack: () => Navigator.of(context).maybePop(),
              ),
            ),
          ],
        ),
      );
    }

    final glassSettings = moyueGlassSettings(context);

    return Scaffold(
      backgroundColor: colors.surface,
      body: GlassBackdropGroup.hoisted(
        key: const ValueKey('network-policy-chrome-backdrop-group'),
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
              child: Row(
                children: [
                  Tooltip(
                    message: backTooltip,
                    child: MoyueGlassIconButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.chevron_left_rounded, size: 22),
                      semanticLabel: l10n.back,
                      size: 44,
                      useOwnLayer: true,
                      settings: glassSettings,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: MoyueGlassTitlePill(
                      title: l10n.networkPolicy,
                      useOwnLayer: true,
                    ),
                  ),
                  const SizedBox(width: 52),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InkNetworkPolicyHeader extends StatelessWidget {
  const _InkNetworkPolicyHeader({
    required this.title,
    required this.backTooltip,
    required this.onBack,
    super.key,
  });

  final String title;
  final String backTooltip;
  final VoidCallback onBack;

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

class _NetworkEndpointRow extends StatelessWidget {
  const _NetworkEndpointRow({required this.entry});

  final _NetworkEndpointEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  entry.title,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w500,
                    color: colors.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                entry.trigger,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            entry.endpoint,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.primary,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            entry.reason,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}
