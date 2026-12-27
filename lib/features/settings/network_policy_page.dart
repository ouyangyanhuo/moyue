import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/features/settings/info_page_layout.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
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
    final layout = InfoPageLayout(context);
    final inkMode = layout.inkMode;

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
        title: l10n.networkRemoteMediaTitle,
        endpoint: l10n.networkRemoteMediaEndpoint,
        trigger: l10n.networkRemoteMediaTrigger,
        reason: l10n.networkRemoteMediaReason,
      ),
      (
        title: l10n.networkWebViewResourcesTitle,
        endpoint: l10n.networkWebViewResourcesEndpoint,
        trigger: l10n.networkWebViewResourcesTrigger,
        reason: l10n.networkWebViewResourcesReason,
      ),
      (
        title: l10n.networkExternalLinksTitle,
        endpoint: l10n.networkExternalLinksEndpoint,
        trigger: l10n.networkExternalLinksTrigger,
        reason: l10n.networkExternalLinksReason,
      ),
    ];

    final scrollBody = CustomScrollView(
      physics: layout.physics,
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            layout.horizontalPadding,
            layout.topInset,
            layout.horizontalPadding,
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
                Divider(height: 1, thickness: 0.6, color: layout.dividerColor),
                const SizedBox(height: 6),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.symmetric(
            horizontal: math.max(0.0, layout.horizontalPadding - 16.0),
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
          padding: EdgeInsets.symmetric(horizontal: layout.horizontalPadding),
          sliver: SliverList.separated(
            itemCount: builtInEndpoints.length,
            separatorBuilder: (context, _) => layout.divider(),
            itemBuilder: (context, index) =>
                _NetworkEndpointRow(entry: builtInEndpoints[index]),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            math.max(0.0, layout.horizontalPadding - 16.0),
            6,
            math.max(0.0, layout.horizontalPadding - 16.0),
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
            layout.horizontalPadding,
            0,
            layout.horizontalPadding,
            layout.bottomInset,
          ),
          sliver: SliverList.separated(
            itemCount: userTriggeredEndpoints.length,
            separatorBuilder: (context, _) => layout.divider(),
            itemBuilder: (context, index) =>
                _NetworkEndpointRow(entry: userTriggeredEndpoints[index]),
          ),
        ),
      ],
    );

    return buildDocumentInfoPage(
      context,
      title: l10n.networkPolicy,
      pageId: 'network-policy',
      inkMode: inkMode,
      scrollBody: scrollBody,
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
