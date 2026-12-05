import 'package:flutter/material.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/features/settings/open_source_projects.dart';
import 'package:moyue_application/services/app_version_service.dart';
import 'package:moyue_application/widgets/section_label.dart';

class OpenSourceLicensesPage extends StatelessWidget {
  const OpenSourceLicensesPage({required this.version, super.key});

  final Future<AppBuildVersion> version;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.openSourceLicenses)),
      body: SafeArea(
        top: false,
        child: CustomScrollView(
          slivers: [
            SliverList.list(
              children: [
                SectionLabel(l10n.appName),
                ListTile(
                  title: Text(l10n.author),
                  subtitle: const Text(moyueAuthor),
                ),
                FutureBuilder<AppBuildVersion>(
                  future: version,
                  builder: (context, snapshot) {
                    final build = snapshot.data;
                    if (build == null) {
                      return ListTile(
                        title: Text(l10n.version),
                        subtitle: Text(
                          snapshot.hasError
                              ? l10n.versionUnavailable
                              : l10n.versionLoading,
                        ),
                      );
                    }
                    return Column(
                      children: [
                        ListTile(
                          title: Text(l10n.version),
                          subtitle: Text(
                            build.version.isEmpty
                                ? l10n.versionUnavailable
                                : build.version,
                          ),
                        ),
                        ListTile(
                          title: Text(l10n.internalBuildVersion),
                          subtitle: Text(
                            build.internalVersion.isEmpty
                                ? l10n.versionUnavailable
                                : build.internalVersion,
                          ),
                        ),
                      ],
                    );
                  },
                ),
                _ProjectTile(
                  project: (
                    name: l10n.projectSource,
                    license: moyueProject.license,
                    source: moyueProject.source,
                  ),
                ),
                const Divider(indent: 20, endIndent: 20),
                ListTile(
                  leading: const Icon(Icons.description_outlined),
                  title: Text(l10n.bundledLicenseNotices),
                  subtitle: Text(l10n.bundledLicenseNoticesDescription),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: l10n.appName,
                  ),
                ),
                SectionLabel(l10n.thirdPartyOpenSource),
              ],
            ),
            SliverList.builder(
              itemCount: openSourceProjects.length,
              itemBuilder: (context, index) =>
                  _ProjectTile(project: openSourceProjects[index]),
            ),
            const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
          ],
        ),
      ),
    );
  }
}

class _ProjectTile extends StatelessWidget {
  const _ProjectTile({required this.project});

  final OpenSourceProject project;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      title: Text(project.name),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(project.license),
          Text(
            project.source,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
      trailing: const Icon(Icons.open_in_new_rounded),
      onTap: () => openMoyueExternalLink(context, Uri.parse(project.source)),
    );
  }
}
