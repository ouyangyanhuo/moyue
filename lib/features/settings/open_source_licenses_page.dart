import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/features/settings/open_source_projects.dart';
import 'package:moyue_application/services/app_version_service.dart';
import 'package:moyue_application/widgets/moyue_author_avatar.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/widgets/moyue_glass_title_pill.dart';
import 'package:moyue_application/widgets/reader_top_edge_scrim.dart';

enum _LicenseFilter { all, mit, bsd, apache, other }

class OpenSourceLicensesPage extends StatefulWidget {
  const OpenSourceLicensesPage({required this.version, super.key});

  final Future<AppBuildVersion> version;

  @override
  State<OpenSourceLicensesPage> createState() => _OpenSourceLicensesPageState();
}

class _OpenSourceLicensesPageState extends State<OpenSourceLicensesPage> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  _LicenseFilter _filter = _LicenseFilter.all;
  bool _searchVisible = false;
  String _query = '';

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

  bool _matchesFilter(String license) => switch (_filter) {
    _LicenseFilter.all => true,
    _LicenseFilter.mit => license == 'MIT',
    _LicenseFilter.bsd => license.startsWith('BSD'),
    _LicenseFilter.apache => license.startsWith('Apache'),
    _LicenseFilter.other =>
      license != 'MIT' &&
          !license.startsWith('BSD') &&
          !license.startsWith('Apache'),
  };

  List<OpenSourceProject> _filteredProjects() {
    final normalized = _query.trim().toLowerCase();
    return [
      for (final project in openSourceProjects)
        if (_matchesFilter(project.license) &&
            (normalized.isEmpty ||
                project.name.toLowerCase().contains(normalized) ||
                project.license.toLowerCase().contains(normalized) ||
                project.source.toLowerCase().contains(normalized)))
          project,
    ];
  }

  String _filterLabel(BuildContext context, _LicenseFilter filter) {
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    return switch (filter) {
      _LicenseFilter.all => isZh ? '全部' : 'All',
      _LicenseFilter.mit => 'MIT',
      _LicenseFilter.bsd => 'BSD',
      _LicenseFilter.apache => 'Apache-2.0',
      _LicenseFilter.other => isZh ? '其他' : 'Other',
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    final dark = theme.brightness == Brightness.dark;
    final inkMode =
        (DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false) ||
        (theme.extension<MoyueInkTheme>()?.enabled ?? false);
    final mediaQuery = MediaQuery.of(context);
    final viewportWidth = mediaQuery.size.width;
    final horizontalPadding = math.max(16.0, (viewportWidth - 680.0) / 2);
    final topInset = mediaQuery.padding.top + (inkMode ? 66.0 : 72.0);
    final bottomInset = mediaQuery.padding.bottom + 28.0;
    final projects = _filteredProjects();
    final isFiltered =
        _filter != _LicenseFilter.all || _query.trim().isNotEmpty;
    final countText = isFiltered
        ? '${projects.length} / ${openSourceProjects.length}'
        : '${openSourceProjects.length}';
    final backTooltip = MaterialLocalizations.of(context).backButtonTooltip;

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
                if (_searchVisible) ...[
                  _LicensesSearchBar(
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
                  const SizedBox(height: 14),
                ],
                _HeroAuthorLicenseCard(
                  version: widget.version,
                  inkMode: inkMode,
                ),
                const SizedBox(height: 22),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.thirdPartyOpenSource,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: inkMode
                              ? colors.surfaceContainerHighest
                              : colors.primary.withValues(
                                  alpha: dark ? 0.18 : 0.11,
                                ),
                          borderRadius: BorderRadius.circular(
                            inkMode ? 4 : 999,
                          ),
                          border: inkMode
                              ? Border.all(
                                  color: colors.outlineVariant,
                                  width: 0.8,
                                )
                              : null,
                        ),
                        child: Text(
                          countText,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: inkMode ? colors.onSurface : colors.primary,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final filter in _LicenseFilter.values)
                      _LicenseFilterChip(
                        label: _filterLabel(context, filter),
                        selected: _filter == filter,
                        inkMode: inkMode,
                        onTap: () => setState(() => _filter = filter),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
        if (projects.isEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              0,
              horizontalPadding,
              bottomInset,
            ),
            sliver: SliverToBoxAdapter(
              child: _GlassSurfaceContainer(
                inkMode: inkMode,
                borderRadius: BorderRadius.circular(inkMode ? 6 : 20),
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 28,
                ),
                child: Text(
                  Localizations.localeOf(context).languageCode == 'zh'
                      ? '没有匹配的开源项目'
                      : 'No matching open-source projects',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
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
            sliver: SliverList.builder(
              itemCount: projects.length,
              itemBuilder: (context, index) => _ProjectRow(
                project: projects[index],
                inkMode: inkMode,
                isFirst: index == 0,
                isLast: index == projects.length - 1,
              ),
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
              child: _InkLicensesHeader(
                key: const ValueKey('ink-licenses-header'),
                title: l10n.openSourceLicenses,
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
        key: const ValueKey('licenses-chrome-backdrop-group'),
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
                      title: l10n.openSourceLicenses,
                      useOwnLayer: true,
                    ),
                  ),
                  const SizedBox(width: 8),
                  MoyueGlassIconButton(
                    key: const ValueKey('licenses-search-toggle'),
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

class _InkLicensesHeader extends StatelessWidget {
  const _InkLicensesHeader({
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
          border: Border(
            bottom: BorderSide(color: colors.onSurface, width: 1),
          ),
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
                    key: const ValueKey('licenses-search-toggle'),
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

class _LicensesSearchBar extends StatelessWidget {
  const _LicensesSearchBar({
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

class _HeroAuthorLicenseCard extends StatelessWidget {
  const _HeroAuthorLicenseCard({
    required this.version,
    required this.inkMode,
  });

  final Future<AppBuildVersion> version;
  final bool inkMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    final dark = theme.brightness == Brightness.dark;
    final dividerColor = inkMode
        ? colors.outline.withValues(alpha: 0.45)
        : colors.outlineVariant.withValues(alpha: dark ? 0.28 : 0.45);
    final actionSurface = inkMode
        ? colors.surfaceContainerLow
        : colors.onSurface.withValues(alpha: dark ? 0.06 : 0.04);

    final inner = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const MoyueAuthorAvatar(
              key: ValueKey('licenses-author-avatar'),
              size: 64,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        l10n.appName,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                        ),
                      ),
                      _LicenseBadge(
                        label: moyueProject.license,
                        inkMode: inkMode,
                        emphasized: true,
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Text(
                        l10n.author,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          moyueAuthor,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: colors.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    l10n.aboutTagline,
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
          ],
        ),
        const SizedBox(height: 16),
        Divider(height: 1, thickness: 0.7, color: dividerColor),
        const SizedBox(height: 14),
        FutureBuilder<AppBuildVersion>(
          future: version,
          builder: (context, snapshot) {
            final build = snapshot.data;
            if (build == null) {
              return _VersionChip(
                label: l10n.version,
                value: snapshot.hasError
                    ? l10n.versionUnavailable
                    : l10n.versionLoading,
                inkMode: inkMode,
              );
            }
            return Row(
              children: [
                Expanded(
                  child: _VersionChip(
                    label: l10n.version,
                    value: build.version.isEmpty
                        ? l10n.versionUnavailable
                        : build.version,
                    inkMode: inkMode,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _VersionChip(
                    label: l10n.internalBuildVersion,
                    value: build.internalVersion.isEmpty
                        ? l10n.versionUnavailable
                        : build.internalVersion,
                    inkMode: inkMode,
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        _HeroActionTile(
          title: l10n.projectSource,
          subtitle: moyueProject.source,
          icon: Icons.open_in_new_rounded,
          backgroundColor: actionSurface,
          inkMode: inkMode,
          onTap: () =>
              openMoyueExternalLink(context, Uri.parse(moyueProject.source)),
        ),
        const SizedBox(height: 8),
        _HeroActionTile(
          title: l10n.bundledLicenseNotices,
          subtitle: l10n.bundledLicenseNoticesDescription,
          icon: Icons.chevron_right_rounded,
          backgroundColor: actionSurface,
          inkMode: inkMode,
          onTap: () => showLicensePage(
            context: context,
            applicationName: l10n.appName,
          ),
        ),
      ],
    );

    if (inkMode) {
      return _GlassSurfaceContainer(
        inkMode: true,
        borderRadius: BorderRadius.circular(6),
        padding: const EdgeInsets.all(18),
        child: inner,
      );
    }

    return GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      settings: moyueGlassSettings(context).copyWith(
        blur: 14,
        thickness: 14,
        glassColor: moyueGlassTint(
          theme.brightness,
          math.max(0.56, DisplayPreferencesScope.glassOpacityOf(context)),
        ),
      ),
      shape: const LiquidRoundedSuperellipse(borderRadius: 22),
      padding: const EdgeInsets.all(18),
      child: inner,
    );
  }
}

class _VersionChip extends StatelessWidget {
  const _VersionChip({
    required this.label,
    required this.value,
    required this.inkMode,
  });

  final String label;
  final String value;
  final bool inkMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: inkMode
            ? colors.surfaceContainerLow
            : colors.primary.withValues(alpha: dark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(inkMode ? 4 : 14),
        border: inkMode
            ? Border.all(color: colors.outlineVariant, width: 0.8)
            : Border.all(
                color: colors.primary.withValues(alpha: dark ? 0.2 : 0.12),
                width: 0.6,
              ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: colors.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroActionTile extends StatelessWidget {
  const _HeroActionTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.backgroundColor,
    required this.inkMode,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color backgroundColor;
  final bool inkMode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final radius = BorderRadius.circular(inkMode ? 4 : 14);
    return Material(
      color: backgroundColor,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: inkMode
            ? BorderSide(color: colors.outlineVariant, width: 0.8)
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colors.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(icon, size: 18, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class _LicenseFilterChip extends StatelessWidget {
  const _LicenseFilterChip({
    required this.label,
    required this.selected,
    required this.inkMode,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool inkMode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final radius = BorderRadius.circular(inkMode ? 4 : 999);
    final bg = selected
        ? (inkMode ? colors.onSurface : colors.primary)
        : (inkMode
              ? colors.surface
              : colors.surface.withValues(alpha: dark ? 0.56 : 0.72));
    final fg = selected
        ? (inkMode ? colors.surface : colors.onPrimary)
        : colors.onSurface;
    final borderColor = selected
        ? Colors.transparent
        : (inkMode
              ? colors.onSurface
              : colors.outlineVariant.withValues(alpha: dark ? 0.36 : 0.55));
    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: borderColor, width: inkMode ? 0.9 : 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          child: Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: fg,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _ProjectRow extends StatelessWidget {
  const _ProjectRow({
    required this.project,
    required this.inkMode,
    required this.isFirst,
    required this.isLast,
  });

  final OpenSourceProject project;
  final bool inkMode;
  final bool isFirst;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final r = Radius.circular(inkMode ? 6 : 20);
    final radius = BorderRadius.vertical(
      top: isFirst ? r : Radius.zero,
      bottom: isLast ? r : Radius.zero,
    );
    final surface = inkMode
        ? colors.surface
        : colors.surface.withValues(alpha: dark ? 0.62 : 0.68);
    final edgeColor = inkMode
        ? colors.onSurface
        : (dark
              ? Colors.white.withValues(alpha: 0.14)
              : Colors.white.withValues(alpha: 0.85));
    final dividerColor = inkMode
        ? colors.outlineVariant
        : colors.outlineVariant.withValues(alpha: dark ? 0.24 : 0.42);

    final borderSide = BorderSide(color: edgeColor, width: inkMode ? 1 : 0.9);
    return ClipRRect(
      borderRadius: radius,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: surface,
          border: Border(
            top: isFirst ? borderSide : BorderSide.none,
            bottom: isLast ? borderSide : BorderSide.none,
            left: borderSide,
            right: borderSide,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              InkWell(
                onTap: () =>
                    openMoyueExternalLink(context, Uri.parse(project.source)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 13,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              project.name,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: colors.onSurface,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              project.source,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                                height: 1.3,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      _LicenseBadge(label: project.license, inkMode: inkMode),
                      const SizedBox(width: 6),
                      Icon(
                        Icons.open_in_new_rounded,
                        size: 16,
                        color: colors.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
              if (!isLast)
                Divider(
                  height: 1,
                  thickness: 0.6,
                  indent: 15,
                  endIndent: 15,
                  color: dividerColor,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LicenseBadge extends StatelessWidget {
  const _LicenseBadge({
    required this.label,
    required this.inkMode,
    this.emphasized = false,
  });

  final String label;
  final bool inkMode;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: emphasized ? 9 : 8,
        vertical: emphasized ? 3 : 2.5,
      ),
      decoration: BoxDecoration(
        color: inkMode
            ? colors.surfaceContainerHighest
            : colors.primary.withValues(
                alpha: emphasized
                    ? (dark ? 0.22 : 0.14)
                    : (dark ? 0.14 : 0.09),
              ),
        borderRadius: BorderRadius.circular(inkMode ? 4 : 999),
        border: inkMode
            ? Border.all(color: colors.outlineVariant, width: 0.7)
            : null,
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: inkMode ? colors.onSurface : colors.primary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _GlassSurfaceContainer extends StatelessWidget {
  const _GlassSurfaceContainer({
    required this.inkMode,
    required this.borderRadius,
    required this.padding,
    required this.child,
  });

  final bool inkMode;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: inkMode
            ? colors.surface
            : colors.surface.withValues(alpha: dark ? 0.62 : 0.68),
        borderRadius: borderRadius,
        border: Border.all(
          color: inkMode
              ? colors.onSurface
              : (dark
                    ? Colors.white.withValues(alpha: 0.16)
                    : Colors.white.withValues(alpha: 0.85)),
          width: inkMode ? 1 : 0.9,
        ),
      ),
      child: child,
    );
  }
}
