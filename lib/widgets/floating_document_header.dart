import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/display/moyue_responsive.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/widgets/expandable_glass_search.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/widgets/moyue_glass_strip.dart';
import 'package:moyue_application/widgets/moyue_glass_title_pill.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';
import 'package:moyue_application/widgets/moyue_prism_popup_menu.dart';
import 'package:moyue_application/widgets/reader_top_edge_scrim.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

/// 二级信息页面共用正文、顶部渐变和悬浮栏。墨模式的顶栏直接覆盖在正文上。
Widget buildSecondaryPage(
  BuildContext context, {
  required bool inkMode,
  required Widget scrollBody,
  required Widget header,
  Key? backdropKey,
  double headerHorizontalInset = 12,
}) {
  final surface = Theme.of(context).colorScheme.surface;
  final content = Stack(
    fit: StackFit.expand,
    children: [
      const Positioned.fill(child: MoyueBackdrop()),
      Positioned.fill(child: scrollBody),
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: inkMode
            ? header
            : ReaderTopEdgeScrim(
                surfaceColor: surface,
                topPadding: MediaQuery.paddingOf(context).top,
              ),
      ),
    ],
  );
  return Scaffold(
    backgroundColor: surface,
    body: inkMode
        ? content
        : Stack(
            key: backdropKey,
            fit: StackFit.expand,
            children: [
              Positioned.fill(child: content),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      headerHorizontalInset,
                      8,
                      headerHorizontalInset,
                      0,
                    ),
                    child: header,
                  ),
                ),
              ),
            ],
          ),
  );
}

/// Plain secondary pages share a fixed ink header or a floating glass title.
Widget buildDocumentInfoPage(
  BuildContext context, {
  required String title,
  required String pageId,
  required bool inkMode,
  required Widget scrollBody,
}) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  void back() => Navigator.of(context).maybePop();
  if (inkMode) {
    return Scaffold(
      backgroundColor: colors.surface,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        key: ValueKey('ink-$pageId-header'),
        backgroundColor: colors.surface,
        foregroundColor: colors.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        toolbarHeight: 52,
        centerTitle: true,
        shape: Border(bottom: BorderSide(color: colors.onSurface)),
        leadingWidth: 64,
        leading: IconButton(
          icon: const Icon(Icons.chevron_left_rounded, size: 24),
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          onPressed: back,
        ),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        titleTextStyle: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w700,
          color: colors.onSurface,
        ),
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          const Positioned.fill(child: MoyueBackdrop()),
          Positioned.fill(child: scrollBody),
        ],
      ),
    );
  }
  final layout = MoyueLayoutMetrics.of(context);
  return buildSecondaryPage(
    context,
    inkMode: false,
    scrollBody: scrollBody,
    backdropKey: ValueKey('$pageId-chrome-backdrop-group'),
    headerHorizontalInset: layout.isWide
        ? MoyueLayoutMetrics.centeredHorizontalInset(
            viewportWidth: layout.width,
            maxWidth: layout.singlePaneListMaxWidth,
            minInset: 12.0,
          )
        : 12.0,
    header: FloatingDocumentHeader(title: title, onBack: back),
  );
}

/// 二级页面统一浮动顶栏，采用紧凑自适应居中胶囊设计，严格限定为两种状态：
/// - **状态 A（无右侧操作 / 只读内容）**：左侧返回按钮 + 自适应宽度的居中标题胶囊
///   （标题短时紧贴文字居中于屏幕正中；标题超长时向右平滑扩宽至可用上限并滚动）；
/// - **状态 B（有可用右侧操作 / 搜索）**：左侧返回按钮 + 自适应居中标题胶囊 +
///   右侧操作按钮（或与首页一致的 [ExpandableGlassSearch]，展开时标题淡出让位）。
class FloatingDocumentHeader extends StatefulWidget {
  const FloatingDocumentHeader({
    required this.title,
    required this.onBack,
    this.actionIcon,
    this.actionLabel,
    this.onAction,
    this.onActionLongPress,
    this.actionKey,
    this.searchHint,
    this.onSearchChanged,
    this.searchTriggerKey,
    this.initialSearchQuery,
    this.titleKey,
    this.onTitleTap,
    this.useOwnLayer = true,
    this.shareBackdrop = false,
    this.foregroundColor,
    this.leadingForegroundColor,
    this.titleForegroundColor,
    this.actionForegroundColor,
    this.titleHeroTag,
    super.key,
  });

  static const double _buttonSize = 44;
  static const double _searchHeight = 46;
  static const double _gap = 8;
  static const double _sideSlotWidth = _buttonSize + _gap;
  static const double _maxSearchExpandedWidth = 420;

  final String title;
  final VoidCallback onBack;
  final IconData? actionIcon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final VoidCallback? onActionLongPress;
  final Key? actionKey;
  final String? searchHint;
  final ValueChanged<String>? onSearchChanged;
  final Key? searchTriggerKey;
  final String? initialSearchQuery;
  final Key? titleKey;
  final VoidCallback? onTitleTap;
  final bool useOwnLayer;
  final bool shareBackdrop;
  final Color? foregroundColor;
  final Color? leadingForegroundColor;
  final Color? titleForegroundColor;
  final Color? actionForegroundColor;
  final Object? titleHeroTag;

  bool get hasSearch => onSearchChanged != null;
  bool get hasAction => !hasSearch && actionIcon != null && onAction != null;

  @override
  State<FloatingDocumentHeader> createState() => _FloatingDocumentHeaderState();
}

class _FloatingDocumentHeaderState extends State<FloatingDocumentHeader> {
  late final ValueNotifier<double> _searchProgress = ValueNotifier<double>(
    widget.hasSearch && (widget.initialSearchQuery?.trim().isNotEmpty ?? false)
        ? 1
        : 0,
  );

  @override
  void didUpdateWidget(covariant FloatingDocumentHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.hasSearch && _searchProgress.value != 0) {
      _searchProgress.value = 0;
    }
  }

  @override
  void dispose() {
    _searchProgress.dispose();
    super.dispose();
  }

  void _handleSearchProgress(double progress) {
    if ((progress - _searchProgress.value).abs() > 0.005 ||
        progress == 0 ||
        progress == 1) {
      _searchProgress.value = progress;
    }
  }

  @override
  Widget build(BuildContext context) {
    final leadingColor =
        widget.leadingForegroundColor ?? widget.foregroundColor;
    final titleColor = widget.titleForegroundColor ?? widget.foregroundColor;
    final trailingColor =
        widget.actionForegroundColor ?? widget.foregroundColor;
    final showSearch = widget.hasSearch;
    final showAction = widget.hasAction;
    final hasTrailing = showSearch || showAction;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    final leftHanded = DisplayPreferencesScope.isLeftHandedOf(context);
    final backTooltip =
        Localizations.of<MaterialLocalizations>(
          context,
          MaterialLocalizations,
        )?.backButtonTooltip ??
        context.l10n.back;
    final preferredPillWidth = MoyueGlassTitlePill.measurePreferredWidth(
      context,
      widget.title,
    );

    final header = SizedBox(
      height: showSearch
          ? FloatingDocumentHeader._searchHeight
          : FloatingDocumentHeader._buttonSize,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final totalWidth = constraints.hasBoundedWidth
              ? constraints.maxWidth
              : math.max(0.0, MediaQuery.sizeOf(context).width - 24);
          final availableStart = leftHanded
              ? (hasTrailing
                    ? FloatingDocumentHeader._sideSlotWidth * 2
                    : FloatingDocumentHeader._sideSlotWidth)
              : FloatingDocumentHeader._sideSlotWidth;
          final availableEnd = leftHanded
              ? 0.0
              : (hasTrailing ? FloatingDocumentHeader._sideSlotWidth : 0.0);
          final maxAvailableWidth = math.max(
            0.0,
            totalWidth - availableStart - availableEnd,
          );
          final pillWidth = math.min(preferredPillWidth, maxAvailableWidth);
          final centeredStart = (totalWidth - pillWidth) / 2;
          final maxStart = math.max(
            availableStart,
            totalWidth - availableEnd - pillWidth,
          );
          final pillStart = centeredStart.clamp(availableStart, maxStart);
          final searchExpandedWidth = math.min(
            math.max(0.0, totalWidth - FloatingDocumentHeader._sideSlotWidth),
            FloatingDocumentHeader._maxSearchExpandedWidth,
          );

          final titlePill = MoyueGlassTitlePill(
            key: widget.titleKey,
            title: widget.title,
            width: pillWidth,
            onTap: widget.onTitleTap,
            semanticLabel: context.l10n.renameFolder,
            useOwnLayer: widget.useOwnLayer,
            foregroundColor: titleColor,
            heroTag: widget.titleHeroTag,
          );

          Widget buildTitleSlot() {
            if (!showSearch) return titlePill;
            return ValueListenableBuilder<double>(
              valueListenable: _searchProgress,
              child: titlePill,
              builder: (context, search, child) {
                final searchFade = (1.0 - search / 0.35).clamp(0.0, 1.0);
                if (searchFade <= 0.001) return const SizedBox.shrink();
                final titleDy = inkMode || reduced ? 0.0 : -6.0 * search;
                return IgnorePointer(
                  ignoring: search > 0.05,
                  child: Opacity(
                    opacity: searchFade,
                    child: Transform.translate(
                      offset: Offset(0, titleDy),
                      child: child,
                    ),
                  ),
                );
              },
            );
          }

          return Stack(
            clipBehavior: Clip.none,
            children: [
              PositionedDirectional(
                start: 0,
                top: 0,
                bottom: 0,
                child: Center(
                  child: Tooltip(
                    message: backTooltip,
                    child: MoyueGlassIconButton(
                      onPressed: widget.onBack,
                      icon: const Icon(Icons.chevron_left_rounded, size: 22),
                      semanticLabel: context.l10n.back,
                      size: FloatingDocumentHeader._buttonSize,
                      useOwnLayer: widget.useOwnLayer,
                      foregroundColor: leadingColor,
                    ),
                  ),
                ),
              ),
              if (pillWidth > 0)
                PositionedDirectional(
                  start: pillStart,
                  width: pillWidth,
                  top: 0,
                  bottom: 0,
                  child: Center(child: buildTitleSlot()),
                ),
              if (showAction)
                PositionedDirectional(
                  start: leftHanded
                      ? FloatingDocumentHeader._sideSlotWidth
                      : null,
                  end: leftHanded ? null : 0,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child:
                        widget.actionKey
                            is GlobalKey<MoyuePrismPopupSourceState>
                        ? MoyuePrismPopupSource(
                            key: widget.actionKey,
                            child: MoyueGlassIconButton(
                              icon: Icon(widget.actionIcon),
                              semanticLabel: widget.actionLabel ?? '',
                              onPressed: widget.onAction,
                              onLongPress: widget.onActionLongPress,
                              useOwnLayer: widget.useOwnLayer,
                              size: FloatingDocumentHeader._buttonSize,
                              foregroundColor: trailingColor,
                            ),
                          )
                        : MoyueGlassIconButton(
                            key: widget.actionKey,
                            icon: Icon(widget.actionIcon),
                            semanticLabel: widget.actionLabel ?? '',
                            onPressed: widget.onAction,
                            onLongPress: widget.onActionLongPress,
                            useOwnLayer: widget.useOwnLayer,
                            size: FloatingDocumentHeader._buttonSize,
                            foregroundColor: trailingColor,
                          ),
                  ),
                ),
              if (showSearch)
                PositionedDirectional(
                  start: leftHanded
                      ? FloatingDocumentHeader._sideSlotWidth
                      : null,
                  end: leftHanded ? null : 0,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: ExpandableGlassSearch(
                      hintText: widget.searchHint ?? context.l10n.search,
                      onChanged: widget.onSearchChanged!,
                      onProgressChanged: _handleSearchProgress,
                      expandedWidth: searchExpandedWidth,
                      triggerKey: widget.searchTriggerKey,
                      initialQuery: widget.initialSearchQuery,
                      useOwnLayer: widget.useOwnLayer,
                      expandRight: leftHanded,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
    // An expanding search field overlaps the title and needs its own depth.
    return showSearch
        ? header
        : prism.LiquidGlassGroup(
            child: MoyueGlassStrip(experimentOnly: true, child: header),
          );
  }
}

class InkDocumentHeader extends StatefulWidget {
  const InkDocumentHeader({
    required this.title,
    required this.onBack,
    this.backTooltip,
    this.onTitleTap,
    this.trailing,
    this.searchHint,
    this.searchTriggerKey,
    this.initialQuery,
    this.onSearchChanged,
    super.key,
  });

  final String title;
  final VoidCallback onBack;
  final String? backTooltip;
  final VoidCallback? onTitleTap;
  final Widget? trailing;
  final String? searchHint;
  final Key? searchTriggerKey;
  final String? initialQuery;
  final ValueChanged<String>? onSearchChanged;

  @override
  State<InkDocumentHeader> createState() => _InkDocumentHeaderState();
}

class _InkDocumentHeaderState extends State<InkDocumentHeader> {
  TextEditingController? _controller;
  FocusNode? _focusNode;
  late bool _expanded = widget.initialQuery?.trim().isNotEmpty ?? false;

  @override
  void dispose() {
    _controller?.dispose();
    _focusNode?.dispose();
    super.dispose();
  }

  void _openSearch() {
    setState(() => _expanded = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _expanded) _focusNode?.requestFocus();
    });
  }

  void _closeSearch() {
    _controller?.clear();
    widget.onSearchChanged?.call('');
    _focusNode?.unfocus();
    setState(() => _expanded = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasSearch = widget.onSearchChanged != null;
    final leftHanded = DisplayPreferencesScope.isLeftHandedOf(context);
    final title = Text(
      widget.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: theme.textTheme.titleSmall?.copyWith(
        fontWeight: FontWeight.w700,
        color: colors.onSurface,
      ),
    );
    final backButton = IconButton(
      icon: const Icon(Icons.chevron_left_rounded, size: 24),
      tooltip: widget.backTooltip ?? context.l10n.back,
      color: colors.onSurface,
      onPressed: widget.onBack,
    );
    final searchField = Expanded(
      child: SizedBox(
        height: 38,
        child: TextField(
          controller: _controller ??= TextEditingController(
            text: widget.initialQuery?.trim(),
          ),
          focusNode: _focusNode ??= FocusNode(),
          onChanged: (value) {
            setState(() {});
            widget.onSearchChanged?.call(value);
          },
          style: theme.textTheme.bodyMedium,
          decoration: InputDecoration(
            hintText: widget.searchHint,
            isDense: true,
            filled: true,
            fillColor: colors.surface,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 8,
            ),
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 18,
              color: colors.onSurfaceVariant,
            ),
            suffixIcon: _controller!.text.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.cancel_rounded, size: 18),
                    onPressed: () {
                      _controller!.clear();
                      setState(() {});
                      widget.onSearchChanged?.call('');
                    },
                  ),
          ),
        ),
      ),
    );
    final closeSearchButton = IconButton(
      icon: const Icon(Icons.close_rounded, size: 20),
      tooltip: context.l10n.closeSearch,
      color: colors.onSurface,
      onPressed: _closeSearch,
    );
    final titleSlot = Expanded(
      child: widget.onTitleTap == null
          ? title
          : InkWell(
              onTap: widget.onTitleTap,
              borderRadius: BorderRadius.circular(4),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 8,
                  ),
                  child: title,
                ),
              ),
            ),
    );
    final hasTrailingAction = hasSearch || widget.trailing != null;
    final actionSlot = hasSearch
        ? IconButton(
            key: widget.searchTriggerKey,
            icon: const Icon(Icons.search_rounded, size: 20),
            tooltip: context.l10n.search,
            color: colors.onSurface,
            onPressed: _openSearch,
          )
        : widget.trailing ?? const SizedBox(width: 48);
    final rowChildren = hasSearch && _expanded
        ? (leftHanded
              ? [backButton, closeSearchButton, searchField]
              : [backButton, searchField, closeSearchButton])
        : (leftHanded && hasTrailingAction
              ? [backButton, actionSlot, titleSlot, const SizedBox(width: 12)]
              : [backButton, titleSlot, actionSlot]);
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
              child: Row(children: rowChildren),
            ),
          ),
        ),
      ),
    );
  }
}
