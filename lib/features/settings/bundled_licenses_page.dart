import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/features/reader/reader_detail_page.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/widgets/moyue_glass_title_pill.dart';
import 'package:moyue_application/widgets/reader_top_edge_scrim.dart';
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
/// for [ReaderDetailPage].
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
/// [ReaderDetailPage] in read-only mode.
class BundledLicensesPage extends StatefulWidget {
  const BundledLicensesPage({super.key});

  @override
  State<BundledLicensesPage> createState() => _BundledLicensesPageState();
}

class _BundledLicensesPageState extends State<BundledLicensesPage> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  late final Future<List<BundledPackageLicenses>> _licensesFuture =
      _loadBundledLicenses();
  bool _searchVisible = false;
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

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    setState(() {
      _searchVisible = !_searchVisible;
      if (!_searchVisible) {
        _searchController.clear();
        _query = '';
        _searchFocus.unfocus();
      }
    });
    if (_searchVisible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _searchVisible) _searchFocus.requestFocus();
      });
    }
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
      readerDetailRoute(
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
    final inkMode =
        (DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false) ||
        (theme.extension<MoyueInkTheme>()?.enabled ?? false);
    final mediaQuery = MediaQuery.of(context);
    final horizontalPadding = math.max(16.0, (mediaQuery.size.width - 680.0) / 2);
    final topInset = mediaQuery.padding.top + (inkMode ? 62.0 : 68.0);
    final bottomInset = mediaQuery.padding.bottom + 28.0;
    final backTooltip = MaterialLocalizations.of(context).backButtonTooltip;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';

    final scrollBody = FutureBuilder<List<BundledPackageLicenses>>(
      future: _licensesFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Center(
            child: Padding(
              padding: EdgeInsets.only(top: topInset),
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
                    if (_searchVisible) ...[
                      _BundledLicenseSearchField(
                        controller: _searchController,
                        focusNode: _searchFocus,
                        inkMode: inkMode,
                        hintText: l10n.search,
                        onChanged: (value) => setState(() => _query = value),
                        onClear: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      ),
                      const SizedBox(height: 8),
                    ],
                    SectionLabel(
                      l10n.bundledLicenseNoticesDescription,
                      action: Text(
                        '${packages.length}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (packages.isEmpty)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  horizontalPadding + 6,
                  24,
                  horizontalPadding + 6,
                  bottomInset,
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
                  horizontalPadding,
                  0,
                  horizontalPadding,
                  bottomInset,
                ),
                sliver: SliverList.separated(
                  itemCount: packages.length,
                  separatorBuilder: (context, _) => Divider(
                    height: 1,
                    thickness: 0.6,
                    indent: 8,
                    endIndent: 8,
                    color: colors.outlineVariant.withValues(
                      alpha: inkMode ? 0.75 : 0.45,
                    ),
                  ),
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
              child: _InkBundledLicensesHeader(
                key: const ValueKey('ink-bundled-licenses-header'),
                title: l10n.bundledLicenseNotices,
                backTooltip: backTooltip,
                searchVisible: _searchVisible,
                searchTooltip: _searchVisible ? l10n.closeSearch : l10n.search,
                onBack: () => Navigator.of(context).maybePop(),
                onToggleSearch: _toggleSearch,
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
        key: const ValueKey('bundled-licenses-backdrop-group'),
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
                      title: l10n.bundledLicenseNotices,
                      useOwnLayer: true,
                    ),
                  ),
                  const SizedBox(width: 8),
                  MoyueGlassIconButton(
                    key: const ValueKey('bundled-licenses-search-toggle'),
                    onPressed: _toggleSearch,
                    icon: Icon(
                      _searchVisible
                          ? Icons.close_rounded
                          : Icons.search_rounded,
                      size: 20,
                    ),
                    semanticLabel: _searchVisible
                        ? l10n.closeSearch
                        : l10n.search,
                    size: 44,
                    useOwnLayer: true,
                    settings: glassSettings,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InkBundledLicensesHeader extends StatelessWidget {
  const _InkBundledLicensesHeader({
    required this.title,
    required this.backTooltip,
    required this.searchVisible,
    required this.searchTooltip,
    required this.onBack,
    required this.onToggleSearch,
    super.key,
  });

  final String title;
  final String backTooltip;
  final bool searchVisible;
  final String searchTooltip;
  final VoidCallback onBack;
  final VoidCallback onToggleSearch;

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
                  IconButton(
                    key: const ValueKey('bundled-licenses-search-toggle'),
                    icon: Icon(
                      searchVisible
                          ? Icons.close_rounded
                          : Icons.search_rounded,
                      size: 20,
                    ),
                    tooltip: searchTooltip,
                    color: colors.onSurface,
                    onPressed: onToggleSearch,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BundledLicenseSearchField extends StatelessWidget {
  const _BundledLicenseSearchField({
    required this.controller,
    required this.focusNode,
    required this.inkMode,
    required this.hintText,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool inkMode;
  final String hintText;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (inkMode) {
      return SizedBox(
        height: 44,
        child: TextField(
          controller: controller,
          focusNode: focusNode,
          onChanged: onChanged,
          style: theme.textTheme.bodyMedium,
          decoration: InputDecoration(
            hintText: hintText,
            isDense: true,
            filled: true,
            fillColor: colors.surface,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 19,
              color: colors.onSurfaceVariant,
            ),
            suffixIcon: controller.text.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.cancel_rounded, size: 18),
                    onPressed: onClear,
                  ),
          ),
        ),
      );
    }
    return GlassTextField.search(
      controller: controller,
      focusNode: focusNode,
      placeholder: hintText,
      prefixIcon: const Icon(Icons.search_rounded, size: 19),
      onChanged: onChanged,
      suffixIcon: controller.text.isEmpty
          ? null
          : const Icon(Icons.cancel_rounded, size: 18),
      onSuffixTap: controller.text.isEmpty ? null : onClear,
      useOwnLayer: true,
      quality: GlassQuality.standard,
      settings: moyueGlassSettings(context),
      interactionBehavior: GlassInteractionBehavior.scaleOnly,
      height: 46,
    );
  }
}
