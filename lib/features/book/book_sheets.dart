import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/features/book/book_cover_thumbnail.dart';
import 'package:moyue_application/models/book_models.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/services/book/txt_book_parser.dart';

bool _isChinese(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'zh';

ShapeBorder _sheetShape(bool inkMode, ColorScheme colors) =>
    RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(inkMode ? 6 : 24),
      ),
      side: inkMode
          ? BorderSide(color: colors.onSurface, width: 1.1)
          : BorderSide.none,
    );

Widget _sheetHandle(ColorScheme colors, bool inkMode) => Padding(
  padding: const EdgeInsets.only(top: 10, bottom: 6),
  child: Center(
    child: Container(
      width: 34,
      height: 4,
      decoration: BoxDecoration(
        color: colors.onSurface.withValues(alpha: inkMode ? 0.55 : 0.18),
        borderRadius: BorderRadius.circular(999),
      ),
    ),
  ),
);

/// Result of selecting an entry from the unified Directory / Bookmarks sheet.
sealed class BookNavigationSelection {
  const BookNavigationSelection();
}

class BookTocSelection extends BookNavigationSelection {
  const BookTocSelection(this.entry);
  final BookTocEntry entry;
}

class BookBookmarkSelection extends BookNavigationSelection {
  const BookBookmarkSelection(this.bookmark);
  final BookBookmark bookmark;
}

/// Shows the unified Directory & Bookmarks bottom sheet with two-segment tab
/// switcher, multi-level TOC indentation, current-chapter locator, and
/// ascending/descending order toggle.
Future<BookNavigationSelection?> showBookTocAndBookmarksSheet({
  required BuildContext context,
  required BookIndexData index,
  required int currentChapterIndex,
  required List<BookBookmark> bookmarks,
  required Future<void> Function(BookBookmark bookmark) onDeleteBookmark,
}) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final inkMode = MoyueMotion.isInkModeOf(context);
  return showModalBottomSheet<BookNavigationSelection>(
    context: context,
    isScrollControlled: true,
    backgroundColor: inkMode ? colors.surface : colors.surfaceContainerLow,
    shape: _sheetShape(inkMode, colors),
    builder: (context) => _BookTocBookmarksSheet(
      index: index,
      currentChapterIndex: currentChapterIndex,
      initialBookmarks: bookmarks,
      onDeleteBookmark: onDeleteBookmark,
    ),
  );
}

class _BookTocBookmarksSheet extends StatefulWidget {
  const _BookTocBookmarksSheet({
    required this.index,
    required this.currentChapterIndex,
    required this.initialBookmarks,
    required this.onDeleteBookmark,
  });

  final BookIndexData index;
  final int currentChapterIndex;
  final List<BookBookmark> initialBookmarks;
  final Future<void> Function(BookBookmark bookmark) onDeleteBookmark;

  @override
  State<_BookTocBookmarksSheet> createState() => _BookTocBookmarksSheetState();
}

class _BookTocBookmarksSheetState extends State<_BookTocBookmarksSheet> {
  int _tab = 0; // 0 = TOC, 1 = Bookmarks
  bool _reversed = false;
  bool _switchingViaTap = false;
  late final List<BookTocEntry> _flatToc = BookTocEntry.flatten(
    widget.index.toc.isNotEmpty
        ? widget.index.toc
        : [
            for (final item in widget.index.spine)
              BookTocEntry(title: item.title, chapterIndex: item.index),
          ],
  );
  late final List<BookBookmark> _bookmarks = List.of(widget.initialBookmarks);
  final ScrollController _tocScroll = ScrollController();
  final PageController _pageController = PageController();
  final ValueNotifier<double> _pageProgress = ValueNotifier<double>(0.0);

  @override
  void initState() {
    super.initState();
    _pageController.addListener(_handlePageScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
  }

  @override
  void dispose() {
    _pageController.removeListener(_handlePageScroll);
    _pageController.dispose();
    _pageProgress.dispose();
    _tocScroll.dispose();
    super.dispose();
  }

  void _handlePageScroll() {
    if (!_pageController.hasClients) return;
    final page = (_pageController.page ?? _tab.toDouble()).clamp(0.0, 1.0);
    if ((page - _pageProgress.value).abs() > 0.001 ||
        page == 0.0 ||
        page == 1.0) {
      _pageProgress.value = page;
    }
  }

  void _selectTab(int index, {required bool inkMode, required bool reduced}) {
    if (index == _tab) return;
    setState(() => _tab = index);
    if (!_pageController.hasClients) {
      _pageProgress.value = index.toDouble();
      return;
    }
    if (inkMode) {
      _pageController.jumpToPage(index);
      _pageProgress.value = index.toDouble();
      return;
    }
    _switchingViaTap = true;
    unawaited(
      _pageController
          .animateToPage(
            index,
            duration: reduced
                ? MoyueMotion.reducedFade
                : const Duration(milliseconds: 240),
            curve: MoyueMotion.continuityCurve,
          )
          .whenComplete(() {
            _switchingViaTap = false;
          }),
    );
  }

  int _currentDisplayIndex(List<BookTocEntry> entries) {
    var best = -1;
    for (var i = 0; i < entries.length; i++) {
      if (entries[i].chapterIndex == widget.currentChapterIndex) {
        return i;
      }
      if (!_reversed && entries[i].chapterIndex < widget.currentChapterIndex) {
        best = i;
      }
    }
    return best;
  }

  void _scrollToCurrent() {
    if (!_tocScroll.hasClients || _tab != 0) return;
    final list = _reversed ? _flatToc.reversed.toList() : _flatToc;
    final idx = _currentDisplayIndex(list);
    if (idx < 0) return;
    const estimatedExtent = 46.0;
    final target = (idx * estimatedExtent - 140).clamp(
      0.0,
      _tocScroll.position.maxScrollExtent,
    );
    _tocScroll.jumpTo(target);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    final zh = _isChinese(context);
    final entries = _reversed ? _flatToc.reversed.toList() : _flatToc;
    final currentIdx = _currentDisplayIndex(entries);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.72;

    final tocPage = ListView.builder(
      key: const PageStorageKey<String>('book-toc-list'),
      controller: _tocScroll,
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 20),
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final entry = entries[i];
        final isCurrent = i == currentIdx;
        final pct =
            widget.index.bookFractionFor(
              chapterIndex: entry.chapterIndex,
              chapterFraction: 0,
            ) *
            100;
        return _TocEntryRow(
          entry: entry,
          isCurrent: isCurrent,
          percentLabel: '${pct.round()}%',
          inkMode: inkMode,
          onTap: () => Navigator.of(context).pop(BookTocSelection(entry)),
        );
      },
    );

    final bookmarksPage = _bookmarks.isEmpty
        ? Center(
            child: Text(
              zh ? '还没有书签  轻点底部书签按钮即可记录当前位置' : 'No bookmarks yet',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          )
        : ListView.separated(
            key: const PageStorageKey<String>('book-bookmarks-list'),
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 20),
            itemCount: _bookmarks.length,
            separatorBuilder: (_, _) => Divider(
              height: 1,
              thickness: 0.6,
              color: colors.outlineVariant.withValues(alpha: 0.5),
            ),
            itemBuilder: (context, i) {
              final bm = _bookmarks[i];
              final timeLabel = DateFormat(
                'M月d日 HH:mm',
              ).format(bm.createdAt.toLocal());
              return InkWell(
                onTap: () =>
                    Navigator.of(context).pop(BookBookmarkSelection(bm)),
                borderRadius: BorderRadius.circular(inkMode ? 4 : 10),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 12,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              bm.chapterTitle.isEmpty
                                  ? (zh
                                        ? '第 ${bm.chapterIndex + 1} 章'
                                        : 'Chapter ${bm.chapterIndex + 1}')
                                  : bm.chapterTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${(bm.fraction * 100).toStringAsFixed(1)}%',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            key: ValueKey('delete-bookmark-${bm.id}'),
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 18,
                            ),
                            visualDensity: VisualDensity.compact,
                            onPressed: () async {
                              await widget.onDeleteBookmark(bm);
                              if (!mounted) return;
                              setState(() {
                                _bookmarks.removeWhere(
                                  (item) => item.id == bm.id,
                                );
                              });
                            },
                          ),
                        ],
                      ),
                      if (bm.excerpt.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          bm.excerpt,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            height: 1.5,
                          ),
                        ),
                      ],
                      const SizedBox(height: 5),
                      Text(
                        timeLabel,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant.withValues(
                            alpha: 0.72,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );

    return SafeArea(
      top: false,
      child: SizedBox(
        height: maxHeight,
        child: Column(
          children: [
            _sheetHandle(colors, inkMode),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 12, 12),
              child: SizedBox(
                height: 40,
                child: ValueListenableBuilder<double>(
                  valueListenable: _pageProgress,
                  builder: (context, progress, _) {
                    final tocActionOpacity = (1.0 - progress).clamp(0.0, 1.0);
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        _SegmentedPill(
                          key: const ValueKey('book-toc-tab-switcher'),
                          inkMode: inkMode,
                          progress: progress,
                          itemKeyPrefix: 'book-toc-tab',
                          height: 40,
                          outerPadding: 3.5,
                          itemGap: 6,
                          itemMinWidth: 68,
                          horizontalPadding: 15,
                          items: [
                            zh ? '目录' : 'Contents',
                            _bookmarks.isEmpty
                                ? (zh ? '书签' : 'Bookmarks')
                                : '${zh ? '书签' : 'Bookmarks'} ${_bookmarks.length}',
                          ],
                          selectedIndex: _tab,
                          onSelected: (index) => _selectTab(
                            index,
                            inkMode: inkMode,
                            reduced: reduced,
                          ),
                        ),
                        const Spacer(),
                        IgnorePointer(
                          ignoring: progress > 0.5,
                          child: Opacity(
                            opacity: tocActionOpacity,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  key: const ValueKey(
                                    'book-toc-locate-current',
                                  ),
                                  icon: const Icon(
                                    Icons.my_location_rounded,
                                    size: 19,
                                  ),
                                  tooltip: zh
                                      ? '定位当前章'
                                      : 'Locate current chapter',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 40,
                                    height: 40,
                                  ),
                                  onPressed: _scrollToCurrent,
                                ),
                                const SizedBox(width: 2),
                                IconButton(
                                  key: const ValueKey('book-toc-reverse-order'),
                                  icon: const Icon(
                                    Icons.swap_vert_rounded,
                                    size: 20,
                                  ),
                                  tooltip: zh ? '切换正序或倒序' : 'Reverse order',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 40,
                                    height: 40,
                                  ),
                                  onPressed: () =>
                                      setState(() => _reversed = !_reversed),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
            Divider(
              height: 1,
              thickness: inkMode ? 0.9 : 0.6,
              color: inkMode
                  ? colors.onSurface.withValues(alpha: 0.3)
                  : colors.outlineVariant.withValues(alpha: 0.55),
            ),
            Expanded(
              child: PageView(
                key: const ValueKey('book-toc-page-view'),
                controller: _pageController,
                physics: inkMode
                    ? const NeverScrollableScrollPhysics()
                    : const ClampingScrollPhysics(),
                onPageChanged: (index) {
                  if (!_switchingViaTap && _tab != index) {
                    setState(() => _tab = index);
                  }
                },
                children: [tocPage, bookmarksPage],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TocEntryRow extends StatelessWidget {
  const _TocEntryRow({
    required this.entry,
    required this.isCurrent,
    required this.percentLabel,
    required this.inkMode,
    required this.onTap,
  });

  final BookTocEntry entry;
  final bool isCurrent;
  final String percentLabel;
  final bool inkMode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final radius = BorderRadius.circular(inkMode ? 4 : 10);
    final leftIndent = 14.0 + entry.level * 16.0;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Material(
        color: isCurrent
            ? colors.onSurface.withValues(alpha: inkMode ? 0.08 : 0.06)
            : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: isCurrent && inkMode
              ? BorderSide(color: colors.onSurface, width: 1.0)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Padding(
            padding: EdgeInsets.fromLTRB(leftIndent, 12, 14, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    entry.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: entry.level > 0 ? 13.5 : 14.5,
                      fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w400,
                      color: isCurrent
                          ? colors.onSurface
                          : entry.level > 0
                          ? colors.onSurfaceVariant
                          : colors.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  percentLabel,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: isCurrent ? FontWeight.w500 : FontWeight.w400,
                    color: isCurrent
                        ? colors.onSurface.withValues(alpha: 0.82)
                        : colors.onSurfaceVariant.withValues(alpha: 0.72),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows the live half-height typography settings panel. Uses a light/clear
/// barrier so the upper half of the book remains unobstructed for real-time
/// preview while tweaking font size, line height, margins, indent, or mode.
Future<void> showBookTypographySheet({
  required BuildContext context,
  required ValueNotifier<BookReaderSettings> settingsListenable,
  required ValueChanged<BookReaderSettings> onSettingsChanged,
  required bool isTxt,
  String? currentEncoding,
  Future<void> Function(String encoding)? onEncodingSelected,
}) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final inkMode = MoyueMotion.isInkModeOf(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    barrierColor: Colors.black.withValues(alpha: inkMode ? 0.08 : 0.14),
    backgroundColor: inkMode ? colors.surface : colors.surfaceContainerLow,
    shape: _sheetShape(inkMode, colors),
    builder: (context) => _BookTypographySheet(
      settingsListenable: settingsListenable,
      onSettingsChanged: onSettingsChanged,
      isTxt: isTxt,
      initialEncoding: currentEncoding ?? TxtEncodingOption.auto,
      onEncodingSelected: onEncodingSelected,
    ),
  );
}

class _BookTypographySheet extends StatefulWidget {
  const _BookTypographySheet({
    required this.settingsListenable,
    required this.onSettingsChanged,
    required this.isTxt,
    required this.initialEncoding,
    this.onEncodingSelected,
  });

  final ValueNotifier<BookReaderSettings> settingsListenable;
  final ValueChanged<BookReaderSettings> onSettingsChanged;
  final bool isTxt;
  final String initialEncoding;
  final Future<void> Function(String encoding)? onEncodingSelected;

  @override
  State<_BookTypographySheet> createState() => _BookTypographySheetState();
}

class _BookTypographySheetState extends State<_BookTypographySheet> {
  late String _encoding = widget.initialEncoding;
  bool _reindexing = false;

  static const _lineHeightOptions = <double>[1.58, 1.82, 2.08];
  static const _paddingOptions = <double>[14.0, 22.0, 32.0];

  int _closestIndex(double value, List<double> candidates) {
    var best = 0;
    var minDiff = (value - candidates[0]).abs();
    for (var i = 1; i < candidates.length; i++) {
      final diff = (value - candidates[i]).abs();
      if (diff < minDiff) {
        minDiff = diff;
        best = i;
      }
    }
    return best;
  }

  Future<void> _applyEncoding(String encoding) async {
    if (_reindexing || widget.onEncodingSelected == null) return;
    setState(() {
      _encoding = encoding;
      _reindexing = true;
    });
    try {
      await widget.onEncodingSelected!(encoding);
    } finally {
      if (mounted) setState(() => _reindexing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final zh = _isChinese(context);

    return SafeArea(
      top: false,
      child: ValueListenableBuilder<BookReaderSettings>(
        valueListenable: widget.settingsListenable,
        builder: (context, settings, _) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _sheetHandle(colors, inkMode),
                const SizedBox(height: 6),
                _SettingRow(
                  label: zh ? '阅读方式' : 'Reading mode',
                  child: _SegmentedPill(
                    inkMode: inkMode,
                    items: [zh ? '左右翻页' : 'Paged', zh ? '上下滚动' : 'Scroll'],
                    selectedIndex:
                        settings.readingMode == BookReadingMode.paged ? 0 : 1,
                    onSelected: (index) => widget.onSettingsChanged(
                      settings.copyWith(
                        readingMode: index == 0
                            ? BookReadingMode.paged
                            : BookReadingMode.scroll,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _SettingRow(
                  label: zh ? '字号' : 'Font size',
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _StepButton(
                        key: const ValueKey('book-font-decrease'),
                        label: 'A-',
                        inkMode: inkMode,
                        onPressed: settings.fontSize <= 13
                            ? null
                            : () => widget.onSettingsChanged(
                                settings.copyWith(
                                  fontSize: (settings.fontSize - 1).clamp(
                                    13.0,
                                    26.0,
                                  ),
                                ),
                              ),
                      ),
                      SizedBox(
                        width: 40,
                        child: Text(
                          '${settings.fontSize.round()}',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      _StepButton(
                        key: const ValueKey('book-font-increase'),
                        label: 'A+',
                        inkMode: inkMode,
                        onPressed: settings.fontSize >= 26
                            ? null
                            : () => widget.onSettingsChanged(
                                settings.copyWith(
                                  fontSize: (settings.fontSize + 1).clamp(
                                    13.0,
                                    26.0,
                                  ),
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _SettingRow(
                  label: zh ? '行距' : 'Line spacing',
                  child: _SegmentedPill(
                    inkMode: inkMode,
                    items: [
                      zh ? '紧凑' : 'Tight',
                      zh ? '适中' : 'Normal',
                      zh ? '宽松' : 'Loose',
                    ],
                    selectedIndex: _closestIndex(
                      settings.lineHeight,
                      _lineHeightOptions,
                    ),
                    onSelected: (index) => widget.onSettingsChanged(
                      settings.copyWith(lineHeight: _lineHeightOptions[index]),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _SettingRow(
                  label: zh ? '页边距' : 'Margins',
                  child: _SegmentedPill(
                    inkMode: inkMode,
                    items: [
                      zh ? '窄' : 'Narrow',
                      zh ? '适中' : 'Medium',
                      zh ? '宽' : 'Wide',
                    ],
                    selectedIndex: _closestIndex(
                      settings.horizontalPadding,
                      _paddingOptions,
                    ),
                    onSelected: (index) => widget.onSettingsChanged(
                      settings.copyWith(
                        horizontalPadding: _paddingOptions[index],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                _SwitchRow(
                  label: zh ? '首行缩进' : 'First-line indent',
                  value: settings.firstLineIndent,
                  onChanged: (v) => widget.onSettingsChanged(
                    settings.copyWith(firstLineIndent: v),
                  ),
                ),
                _SwitchRow(
                  label: zh ? '显示页眉页脚' : 'Show header and footer',
                  value: settings.showHeaderFooter,
                  onChanged: (v) => widget.onSettingsChanged(
                    settings.copyWith(showHeaderFooter: v),
                  ),
                ),
                if (settings.readingMode == BookReadingMode.paged)
                  _SwitchRow(
                    label: zh ? '点击翻页' : 'Tap to turn page',
                    value: settings.tapToTurnPage,
                    onChanged: (v) => widget.onSettingsChanged(
                      settings.copyWith(tapToTurnPage: v),
                    ),
                  ),
                if (widget.isTxt) ...[
                  const SizedBox(height: 8),
                  Divider(
                    height: 1,
                    thickness: 0.6,
                    color: colors.outlineVariant.withValues(alpha: 0.5),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Text(
                        zh ? 'TXT 编码' : 'TXT Encoding',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: _reindexing
                            ? null
                            : () => _applyEncoding(_encoding),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          _reindexing
                              ? (zh ? '处理中…' : 'Updating…')
                              : (zh ? '重新分章' : 'Re-split chapters'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final enc in TxtEncodingOption.all)
                          _EncodingChip(
                            label: TxtEncodingOption.labelOf(enc, chinese: zh),
                            selected:
                                _encoding.toLowerCase() == enc.toLowerCase(),
                            inkMode: inkMode,
                            onTap: _reindexing
                                ? null
                                : () => _applyEncoding(enc),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Shows a restrained paper footnote card for EPUB note references.
Future<void> showBookFootnoteCard({
  required BuildContext context,
  required BookFootnote footnote,
}) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final inkMode = MoyueMotion.isInkModeOf(context);
  final zh = _isChinese(context);

  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    elevation: 0,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
        child: Material(
          color: inkMode ? colors.surface : colors.surfaceContainerLow,
          elevation: inkMode ? 0 : 8,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(inkMode ? 4 : 18),
            side: BorderSide(
              color: inkMode
                  ? colors.onSurface
                  : colors.outlineVariant.withValues(alpha: 0.6),
              width: inkMode ? 1.1 : 0.7,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '${zh ? '注释' : 'Note'} [${footnote.label}]',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: inkMode ? colors.onSurface : colors.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.36,
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      footnote.text,
                      style: theme.textTheme.bodyMedium?.copyWith(height: 1.65),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Action returned when the user picks an operation from [showBookDetailsSheet].
enum BookDetailsAction { rename, exportOriginal }

/// Shows the paper-styled Book Details sheet (cover, metadata, stats,
/// description, rename trigger, and original file export).
Future<BookDetailsAction?> showBookDetailsSheet({
  required BuildContext context,
  required ReadingDocument document,
  required BookIndexData? index,
  required double progressFraction,
  bool canRename = false,
}) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final inkMode = MoyueMotion.isInkModeOf(context);
  final zh = _isChinese(context);

  final author = index?.author ?? document.bookAuthor;
  final description = index?.description ?? document.bookDescription;
  final coverPath = index?.coverBlobPath ?? document.bookCoverBlobPath;
  final chapterCount = index?.chapterCount ?? document.bookChapterCount ?? 0;
  final totalChars = index?.totalChars ?? document.bookTotalChars ?? 0;
  final fileSize = index?.fileSizeBytes ?? document.bookFileSizeBytes ?? 0;
  final formatTag = document.kind == DocumentKind.epub ? 'EPUB' : 'TXT';

  return showModalBottomSheet<BookDetailsAction>(
    context: context,
    isScrollControlled: true,
    backgroundColor: inkMode ? colors.surface : colors.surfaceContainerLow,
    shape: _sheetShape(inkMode, colors),
    builder: (context) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _sheetHandle(colors, inkMode),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (document.kind == DocumentKind.epub) ...[
                  BookCoverThumbnail(
                    title: document.title,
                    coverBlobPath: coverPath,
                    width: 72,
                    height: 100,
                  ),
                  const SizedBox(width: 16),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              document.title,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                                height: 1.3,
                              ),
                            ),
                          ),
                          if (canRename)
                            IconButton(
                              key: const ValueKey('book-detail-rename-button'),
                              icon: const Icon(
                                Icons.drive_file_rename_outline,
                                size: 19,
                              ),
                              tooltip: zh ? '重命名' : 'Rename',
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(
                                width: 30,
                                height: 30,
                              ),
                              onPressed: () => Navigator.of(
                                context,
                              ).pop(BookDetailsAction.rename),
                            ),
                        ],
                      ),
                      if (author != null && author.trim().isNotEmpty) ...[
                        const SizedBox(height: 5),
                        Text(
                          author,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colors.surfaceContainerHighest.withValues(
                                alpha: 0.75,
                              ),
                              borderRadius: BorderRadius.circular(
                                inkMode ? 2 : 5,
                              ),
                              border: inkMode
                                  ? Border.all(color: colors.onSurface)
                                  : null,
                            ),
                            child: Text(
                              formatTag,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: inkMode
                                    ? colors.onSurface
                                    : colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                          if (fileSize > 0) ...[
                            const SizedBox(width: 10),
                            Text(
                              formatBookFileSize(fileSize),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                border: Border.symmetric(
                  horizontal: BorderSide(
                    color: colors.outlineVariant.withValues(alpha: 0.55),
                    width: 0.6,
                  ),
                ),
              ),
              child: Row(
                children: [
                  _DetailMetric(
                    value: zh ? '$chapterCount 章' : '$chapterCount',
                    label: zh ? '章节数' : 'Chapters',
                  ),
                  _DetailMetric(
                    value: formatBookWordCount(totalChars, chinese: zh),
                    label: zh ? '总字数' : 'Length',
                  ),
                  _DetailMetric(
                    value: '${(progressFraction * 100).toStringAsFixed(1)}%',
                    label: zh ? '阅读进度' : 'Progress',
                  ),
                ],
              ),
            ),
            if (description != null && description.trim().isNotEmpty) ...[
              const SizedBox(height: 14),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 140),
                child: SingleChildScrollView(
                  child: Text(
                    description.trim(),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.65,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(
                      context,
                    ).pop(BookDetailsAction.exportOriginal),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 42),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(inkMode ? 4 : 10),
                      ),
                    ),
                    child: Text(zh ? '导出原文件' : 'Export file'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 42),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(inkMode ? 4 : 10),
                      ),
                    ),
                    child: Text(zh ? '继续阅读' : 'Continue'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class _DetailMetric extends StatelessWidget {
  const _DetailMetric({required this.value, required this.label});
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Text(label, style: Theme.of(context).textTheme.bodyMedium),
      const Spacer(),
      child,
    ],
  );
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final inkMode = MoyueMotion.isInkModeOf(context);
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Text(label, style: Theme.of(context).textTheme.bodyMedium),
          const Spacer(),
          Semantics(
            toggled: value,
            label: label,
            child: SizedBox(
              width: 56,
              height: 44,
              child: Align(
                alignment: Alignment.centerRight,
                child: ExcludeSemantics(
                  child: GlassSwitch(
                    value: value,
                    onChanged: onChanged,
                    width: 56,
                    height: 25,
                    activeColor: inkMode ? colors.onSurface : colors.primary,
                    inactiveColor: inkMode
                        ? colors.outlineVariant
                        : colors.outlineVariant.withValues(alpha: 0.55),
                    thumbColor: inkMode ? colors.surface : Colors.white,
                    useOwnLayer: true,
                    settings: moyueGlassSettings(context),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SegmentedPill extends StatelessWidget {
  const _SegmentedPill({
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    required this.inkMode,
    this.progress,
    this.height = 34,
    this.outerPadding = 3,
    this.itemGap = 4,
    this.itemMinWidth = 0,
    this.horizontalPadding = 12,
    this.itemKeyPrefix,
    super.key,
  });

  final List<String> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool inkMode;

  /// Optional continuous tab progress (`0.0 .. items.length - 1`) driven by a
  /// [PageController] so the sliding thumb stays locked 1:1 with page motion.
  final double? progress;
  final double height;
  final double outerPadding;
  final double itemGap;
  final double itemMinWidth;
  final double horizontalPadding;
  final String? itemKeyPrefix;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reduced = moyueReduceMotionOf(context);
    final direction = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final innerHeight = (height - outerPadding * 2).clamp(24.0, height);
    final outerRadius = inkMode ? 4.0 : 11.0;
    final innerRadius = inkMode ? 2.0 : 8.0;

    final baseStyle = (theme.textTheme.labelMedium ?? const TextStyle())
        .copyWith(height: 1.1, fontWeight: FontWeight.w600);
    var maxTextWidth = 0.0;
    for (final label in items) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: baseStyle),
        maxLines: 1,
        textDirection: direction,
        textScaler: textScaler,
      )..layout();
      if (painter.width > maxTextWidth) maxTextWidth = painter.width;
      painter.dispose();
    }
    final slotWidth = math.max(
      itemMinWidth,
      maxTextWidth.ceilToDouble() + horizontalPadding * 2,
    );
    final count = items.length;
    final innerWidth =
        slotWidth * count + itemGap * math.max(0, count - 1);

    if (!inkMode && progress == null && count >= 2 && count <= 6) {
      final isDark = theme.brightness == Brightness.dark;
      final glassTotalWidth = slotWidth * count + outerPadding * 2;
      return SizedBox(
        width: glassTotalWidth,
        child: GlassSegmentedControl(
          segments: [for (final label in items) GlassSegment(label: label)],
          selectedIndex: selectedIndex.clamp(0, count - 1),
          onSegmentSelected: onSelected,
          height: math.max(36.0, height),
          borderRadius: 9999.0,
          padding: EdgeInsets.all(outerPadding),
          selectedTextStyle: baseStyle.copyWith(
            fontWeight: FontWeight.w600,
            color: colors.onSurface,
          ),
          unselectedTextStyle: baseStyle.copyWith(
            fontWeight: FontWeight.w500,
            color: colors.onSurfaceVariant,
          ),
          backgroundColor: colors.onSurface.withValues(
            alpha: isDark ? 0.12 : 0.065,
          ),
          indicatorColor: isDark ? colors.surfaceContainerHigh : colors.surface,
          useOwnLayer: true,
          quality: GlassQuality.premium,
          settings: moyueGlassSettings(context),
          interactionBehavior: reduced
              ? GlassInteractionBehavior.none
              : GlassInteractionBehavior.full,
        ),
      );
    }

    final maxIdx = math.max(0, count - 1).toDouble();
    final effectiveProgress =
        (progress ?? selectedIndex.toDouble()).clamp(0.0, maxIdx);
    final thumbLeft = effectiveProgress * (slotWidth + itemGap);

    final thumb = DecoratedBox(
      key: itemKeyPrefix == null
          ? null
          : ValueKey('$itemKeyPrefix-thumb'),
      decoration: BoxDecoration(
        color: inkMode ? colors.onSurface : colors.surface,
        borderRadius: BorderRadius.circular(innerRadius),
        border: !inkMode
            ? Border.all(
                color: colors.outlineVariant.withValues(alpha: 0.45),
                width: 0.6,
              )
            : null,
      ),
    );

    final activeColor = inkMode ? colors.surface : colors.onSurface;
    final inactiveColor = colors.onSurfaceVariant;
    final animDuration = inkMode
        ? Duration.zero
        : reduced
        ? MoyueMotion.reducedFade
        : const Duration(milliseconds: 220);

    return Container(
      height: height,
      padding: EdgeInsets.all(outerPadding),
      decoration: BoxDecoration(
        color: inkMode
            ? colors.surface
            : colors.onSurface.withValues(alpha: 0.055),
        borderRadius: BorderRadius.circular(outerRadius),
        border: inkMode ? Border.all(color: colors.onSurface) : null,
      ),
      child: SizedBox(
        width: innerWidth,
        height: innerHeight,
        child: Stack(
          children: [
            if (progress != null)
              Positioned(
                left: thumbLeft,
                top: 0,
                bottom: 0,
                width: slotWidth,
                child: thumb,
              )
            else
              AnimatedPositioned(
                duration: animDuration,
                curve: MoyueMotion.continuityCurve,
                left: thumbLeft,
                top: 0,
                bottom: 0,
                width: slotWidth,
                child: thumb,
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < count; i++) ...[
                  if (i > 0 && itemGap > 0) SizedBox(width: itemGap),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onSelected(i),
                    child: SizedBox(
                      key: itemKeyPrefix == null
                          ? null
                          : ValueKey('$itemKeyPrefix-$i'),
                      width: slotWidth,
                      height: innerHeight,
                      child: Center(
                        child: progress != null
                            ? Text(
                                items[i],
                                maxLines: 1,
                                style: baseStyle.copyWith(
                                  fontWeight:
                                      (effectiveProgress - i).abs() < 0.5
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: Color.lerp(
                                    inactiveColor,
                                    activeColor,
                                    (1.0 - (effectiveProgress - i).abs())
                                        .clamp(0.0, 1.0),
                                  ),
                                ),
                              )
                            : AnimatedDefaultTextStyle(
                                duration: animDuration,
                                curve: MoyueMotion.continuityCurve,
                                style: baseStyle.copyWith(
                                  fontWeight: i == selectedIndex
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: i == selectedIndex
                                      ? activeColor
                                      : inactiveColor,
                                ),
                                child: Text(items[i], maxLines: 1),
                              ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({
    required this.label,
    required this.inkMode,
    required this.onPressed,
    super.key,
  });

  final String label;
  final bool inkMode;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (inkMode) {
      return OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(42, 30),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
          ),
          side: BorderSide(color: colors.onSurface),
        ),
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      );
    }
    final reduced = moyueReduceMotionOf(context);
    final enabled = onPressed != null;
    final glassSettings = moyueGlassSettings(
      context,
    ).copyWith(shadowElevation: 0, shadow: const []);
    return GlassButton.custom(
      onTap: onPressed ?? () {},
      enabled: enabled,
      label: label,
      width: 48,
      height: 34,
      shape: const LiquidRoundedSuperellipse(borderRadius: 17),
      useOwnLayer: true,
      quality: GlassQuality.premium,
      settings: glassSettings,
      interactionScale: reduced ? 1.0 : 1.08,
      stretch: reduced ? 0.0 : 0.42,
      child: Text(
        label,
        style: theme.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w600,
          color: enabled
              ? colors.onSurface
              : colors.onSurface.withValues(alpha: 0.34),
        ),
      ),
    );
  }
}

class _EncodingChip extends StatelessWidget {
  const _EncodingChip({
    required this.label,
    required this.selected,
    required this.inkMode,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool inkMode;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (inkMode) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: selected ? colors.onSurface : Colors.transparent,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(
              color: selected
                  ? colors.onSurface
                  : colors.outlineVariant.withValues(alpha: 0.7),
            ),
          ),
          child: Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? colors.surface : colors.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    final reduced = moyueReduceMotionOf(context);
    final glassSettings = moyueGlassSettings(
      context,
    ).copyWith(shadowElevation: 0, shadow: const []);
    return GlassButton.custom(
      onTap: onTap ?? () {},
      enabled: onTap != null,
      label: label,
      height: 30,
      isSelected: selected,
      tintColor: selected ? colors.primary.withValues(alpha: 0.16) : null,
      shape: const LiquidRoundedSuperellipse(borderRadius: 15),
      useOwnLayer: true,
      quality: GlassQuality.premium,
      settings: glassSettings,
      interactionScale: reduced ? 1.0 : 1.06,
      stretch: reduced ? 0.0 : 0.36,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? colors.primary : colors.onSurface,
          ),
        ),
      ),
    );
  }
}
