import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/features/settings/info_page_layout.dart';
import 'package:moyue_application/features/reader/document/document_reader_page.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:moyue_application/widgets/section_label.dart';

class BundledPackageLicenses {
  const BundledPackageLicenses({
    required this.packageName,
    required this.entries,
  });

  final String packageName;
  final List<LicenseEntry> entries;
}

/// Converts a package's [LicenseRegistry] entries into clean readable Markdown
/// for [DocumentReaderPage].
String formatBundledLicenseMarkdown(BundledPackageLicenses bundle) {
  final buffer = StringBuffer()
    ..writeln('# ${bundle.packageName}')
    ..writeln();
  for (var i = 0; i < bundle.entries.length; i++) {
    if (i > 0) {
      buffer
        ..writeln('---')
        ..writeln();
    }
    for (final paragraph in bundle.entries[i].paragraphs) {
      final text = paragraph.text.trim();
      if (text.isEmpty) continue;
      if (paragraph.indent == LicenseParagraph.centeredIndent) {
        buffer
          ..writeln('### ${_escapeMarkdownHeading(text)}')
          ..writeln();
      } else if (paragraph.indent > 0) {
        final quoted = text
            .split('\n')
            .map((line) => '> ${line.trim()}')
            .join('\n');
        buffer
          ..writeln(quoted)
          ..writeln();
      } else {
        buffer
          ..writeln(text)
          ..writeln();
      }
    }
  }
  return buffer.toString().trimRight();
}

String _escapeMarkdownHeading(String raw) =>
    raw.replaceAll('\n', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

/// Liquid Glass browser for Flutter's [LicenseRegistry] notices.
///
/// Selecting any package opens its full license text inside Moyue's native
/// [DocumentReaderPage] in read-only mode.
class BundledLicensesPage extends StatefulWidget {
  const BundledLicensesPage({super.key});

  @override
  State<BundledLicensesPage> createState() => _BundledLicensesPageState();
}

class _BundledLicensesPageState extends State<BundledLicensesPage> {
  late final Future<List<BundledPackageLicenses>> _licensesFuture =
      _loadBundledLicenses();
  String _query = '';

  static Future<List<BundledPackageLicenses>> _loadBundledLicenses() async {
    final grouped = <String, List<LicenseEntry>>{};
    await for (final entry in LicenseRegistry.licenses) {
      for (final package in entry.packages) {
        final trimmed = package.trim();
        if (trimmed.isEmpty) continue;
        (grouped[trimmed] ??= <LicenseEntry>[]).add(entry);
      }
    }
    final result = [
      for (final item in grouped.entries)
        BundledPackageLicenses(packageName: item.key, entries: item.value),
    ]..sort(
      (a, b) =>
          a.packageName.toLowerCase().compareTo(b.packageName.toLowerCase()),
    );
    return result;
  }

  void _openPackageInReader(BundledPackageLicenses bundle, Object heroTag) {
    final document = ReadingDocument(
      id: 'bundled-license:${bundle.packageName}',
      title: bundle.packageName,
      content: formatBundledLicenseMarkdown(bundle),
      kind: DocumentKind.markdown,
      updatedAt: DateTime(2026),
    );
    Navigator.of(context).push(
      documentReaderRoute(
        context,
        document,
        titleHeroTag: heroTag,
        readOnly: true,
      ),
    );
  }

  String _entryCountLabel(BuildContext context, int count) {
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    if (isZh) return '$count 条许可';
    return count == 1 ? '1 license' : '$count licenses';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    final layout = InfoPageLayout(context, searchable: true);
    final inkMode = layout.inkMode;
    final backTooltip = MaterialLocalizations.of(context).backButtonTooltip;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';

    final scrollBody = FutureBuilder<List<BundledPackageLicenses>>(
      future: _licensesFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Center(
            child: Padding(
              padding: EdgeInsets.only(top: layout.topInset),
              child: const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        final allPackages = snapshot.data ?? const <BundledPackageLicenses>[];
        final normalized = _query.trim().toLowerCase();
        final packages = normalized.isEmpty
            ? allPackages
            : [
                for (final pkg in allPackages)
                  if (pkg.packageName.toLowerCase().contains(normalized)) pkg,
              ];

        return CustomScrollView(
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
                child: SectionLabel(
                  l10n.bundledLicenseNoticesDescription,
                  action: Text(
                    '${packages.length}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
            if (packages.isEmpty)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  layout.horizontalPadding + 6,
                  24,
                  layout.horizontalPadding + 6,
                  layout.bottomInset,
                ),
                sliver: SliverToBoxAdapter(
                  child: Text(
                    isZh ? '没有匹配的依赖包' : 'No matching packages',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  layout.horizontalPadding,
                  0,
                  layout.horizontalPadding,
                  layout.bottomInset,
                ),
                sliver: SliverList.separated(
                  itemCount: packages.length,
                  separatorBuilder: (context, _) => layout.divider(indent: 8),
                  itemBuilder: (context, index) {
                    final pkg = packages[index];
                    final heroTag = 'bundled-license-title:${pkg.packageName}';
                    return Material(
                      type: MaterialType.transparency,
                      borderRadius: BorderRadius.circular(inkMode ? 4 : 10),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => _openPackageInReader(pkg, heroTag),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 14,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: MoyueTitleHero(
                                  tag: heroTag,
                                  title: pkg.packageName,
                                  style: theme.textTheme.bodyLarge?.copyWith(
                                    fontWeight: FontWeight.w500,
                                  ),
                                  child: Text(
                                    pkg.packageName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyLarge?.copyWith(
                                      fontWeight: FontWeight.w500,
                                      color: colors.onSurface,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                _entryCountLabel(context, pkg.entries.length),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 18,
                                color: colors.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );

    const searchKey = ValueKey('bundled-licenses-search-toggle');
    void search(String value) => setState(() => _query = value);
    void back() => Navigator.of(context).maybePop();

    return buildSecondaryPage(
      context,
      inkMode: inkMode,
      scrollBody: scrollBody,
      backdropKey: const ValueKey('bundled-licenses-backdrop-group'),
      header: inkMode
          ? InkDocumentHeader(
              key: const ValueKey('ink-bundled-licenses-header'),
              title: l10n.bundledLicenseNotices,
              backTooltip: backTooltip,
              searchHint: l10n.search,
              searchTriggerKey: searchKey,
              onBack: back,
              onSearchChanged: search,
            )
          : FloatingDocumentHeader(
              title: l10n.bundledLicenseNotices,
              onBack: back,
              searchHint: l10n.search,
              searchTriggerKey: searchKey,
              onSearchChanged: search,
            ),
    );
  }
}
