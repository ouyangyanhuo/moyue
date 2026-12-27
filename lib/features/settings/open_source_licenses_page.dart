import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/features/settings/info_page_layout.dart';
import 'package:moyue_application/features/settings/bundled_licenses_page.dart';
import 'package:moyue_application/features/settings/open_source_projects.dart';
import 'package:moyue_application/services/app_version_service.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:moyue_application/widgets/moyue_author_avatar.dart';
import 'package:moyue_application/widgets/section_label.dart';

/// Editorial paper-and-glass Open Source Licenses page matching Moyue's
/// Library, RSS, and Reader aesthetic without decorative badges or stat boxes.
class OpenSourceLicensesPage extends StatelessWidget {
  const OpenSourceLicensesPage({required this.version, super.key});

  final Future<AppBuildVersion> version;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    final layout = InfoPageLayout(context);
    final inkMode = layout.inkMode;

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
                // Quiet editorial author & app header directly on the paper.
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 4, 6, 18),
                  child: Row(
                    children: [
                      const MoyueAuthorAvatar(
                        key: ValueKey('licenses-author-avatar'),
                        size: 52,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.appName,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.2,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Text(
                                  l10n.author,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    moyueAuthor,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w500,
                                      color: colors.onSurface,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, thickness: 0.6, color: layout.dividerColor),
                FutureBuilder<AppBuildVersion>(
                  future: version,
                  builder: (context, snapshot) {
                    final build = snapshot.data;
                    if (build == null) {
                      return _MetadataRow(
                        label: l10n.version,
                        value: snapshot.hasError
                            ? l10n.versionUnavailable
                            : l10n.versionLoading,
                      );
                    }
                    return Column(
                      children: [
                        _MetadataRow(
                          label: l10n.version,
                          value: build.version.isEmpty
                              ? l10n.versionUnavailable
                              : build.version,
                        ),
                        Divider(
                          height: 1,
                          thickness: 0.6,
                          indent: 6,
                          endIndent: 6,
                          color: layout.dividerColor,
                        ),
                        _MetadataRow(
                          label: l10n.internalBuildVersion,
                          value: build.internalVersion.isEmpty
                              ? l10n.versionUnavailable
                              : build.internalVersion,
                        ),
                      ],
                    );
                  },
                ),
                Divider(
                  height: 1,
                  thickness: 0.6,
                  indent: 6,
                  endIndent: 6,
                  color: layout.dividerColor,
                ),
                _OpenSourceLinkRow(
                  name: l10n.projectSource,
                  source: moyueProject.source,
                  license: moyueProject.license,
                  inkMode: inkMode,
                ),
                Divider(
                  height: 1,
                  thickness: 0.6,
                  indent: 6,
                  endIndent: 6,
                  color: layout.dividerColor,
                ),
                Material(
                  type: MaterialType.transparency,
                  borderRadius: BorderRadius.circular(inkMode ? 4 : 10),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => Navigator.of(context).push(
                      moyuePageRoute<void>(
                        context: context,
                        allowSnapshotting: false,
                        builder: (_) => const BundledLicensesPage(),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 14,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  l10n.bundledLicenseNotices,
                                  style: theme.textTheme.bodyLarge?.copyWith(
                                    fontWeight: FontWeight.w500,
                                    color: colors.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  l10n.bundledLicenseNoticesDescription,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 19,
                            color: colors.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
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
              l10n.thirdPartyOpenSource,
              action: Text(
                '${openSourceProjects.length}',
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
            itemCount: openSourceProjects.length,
            separatorBuilder: (context, _) => layout.divider(),
            itemBuilder: (context, index) {
              final project = openSourceProjects[index];
              return _OpenSourceLinkRow(
                name: project.name,
                source: project.source,
                license: project.license,
                inkMode: inkMode,
              );
            },
          ),
        ),
      ],
    );

    return buildDocumentInfoPage(
      context,
      title: l10n.openSourceLicenses,
      pageId: 'licenses',
      inkMode: inkMode,
      scrollBody: scrollBody,
    );
  }
}

class _MetadataRow extends StatelessWidget {
  const _MetadataRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 14),
      child: Row(
        children: [
          Text(
            label,
            style: theme.textTheme.bodyLarge?.copyWith(
              fontWeight: FontWeight.w500,
              color: colors.onSurface,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _OpenSourceLinkRow extends StatelessWidget {
  const _OpenSourceLinkRow({
    required this.name,
    required this.source,
    required this.license,
    required this.inkMode,
  });

  final String name;
  final String source;
  final String license;
  final bool inkMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      type: MaterialType.transparency,
      borderRadius: BorderRadius.circular(inkMode ? 4 : 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openMoyueExternalLink(context, Uri.parse(source)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 13),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w500,
                        color: colors.onSurface,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      source,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(
                license,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                Icons.open_in_new_rounded,
                size: 15,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
