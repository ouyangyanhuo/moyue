import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:moyue_application/widgets/moyue_floating_glass_motion.dart';
import 'package:moyue_application/widgets/moyue_glass_action_group.dart';
import 'package:moyue_application/widgets/moyue_glass_slider.dart';
import 'package:moyue_application/widgets/moyue_glass_strip.dart';
import 'package:moyue_application/widgets/reader/reader_overlay_tone_sampler.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

class EpubReaderChrome extends StatelessWidget {
  const EpubReaderChrome({
    super.key,
    required this.visible,
    required this.chromeShowDuration,
    required this.chromeHideDuration,
    required this.headerHorizontalInset,
    required this.bottomInset,
    required this.inkMode,
    required this.isDark,
    required this.leftHanded,
    required this.fallbackBrightness,
    required this.documentTitle,
    required this.titleHeroTag,
    required this.onBack,
    required this.onRenameTitle,
    required this.overlayTone,
    required this.chromeBackdrop,
    required this.sliderBridgeMotion,
    required this.hasUndoJump,
    required this.onUndoJump,
    required this.toolbarTitle,
    required this.displayChapterTitle,
    required this.toolbarPercent,
    required this.displayFraction,
    required this.toolbarProgress,
    required this.canPrevChapter,
    required this.canNextChapter,
    required this.onPrevChapter,
    required this.onNextChapter,
    required this.onSliderChangeStart,
    required this.onSliderChanged,
    required this.onSliderChangeEnd,
    required this.bookmarkUpdates,
    required this.isBookmarked,
    required this.onOpenToc,
    required this.onOpenTypography,
    required this.onToggleBookmark,
    required this.onOpenDetails,
  });

  final bool visible;
  final Duration chromeShowDuration;
  final Duration chromeHideDuration;
  final double headerHorizontalInset;
  final double bottomInset;
  final bool inkMode;
  final bool isDark;
  final bool leftHanded;
  final Brightness fallbackBrightness;
  final String documentTitle;
  final Object? titleHeroTag;
  final VoidCallback onBack;
  final VoidCallback? onRenameTitle;
  final ValueListenable<ReaderOverlayTone?> overlayTone;
  final ReaderBackdrop chromeBackdrop;
  final ValueNotifier<({double lift, double? thumbCenterX})> sliderBridgeMotion;
  final ValueListenable<bool> hasUndoJump;
  final VoidCallback onUndoJump;
  final Listenable toolbarTitle;
  final String Function() displayChapterTitle;
  final Listenable toolbarPercent;
  final double Function() displayFraction;
  final ValueNotifier<int> toolbarProgress;
  final bool canPrevChapter;
  final bool canNextChapter;
  final VoidCallback onPrevChapter;
  final VoidCallback onNextChapter;
  final ValueChanged<double> onSliderChangeStart;
  final ValueChanged<double> onSliderChanged;
  final ValueChanged<double> onSliderChangeEnd;
  final Listenable bookmarkUpdates;
  final bool Function() isBookmarked;
  final VoidCallback onOpenToc;
  final VoidCallback onOpenTypography;
  final VoidCallback onToggleBookmark;
  final VoidCallback onOpenDetails;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final zh = context.isChinese;

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: MoyueFloatingGlassMotion(
            key: const ValueKey('book-chrome-header'),
            visible: visible,
            hiddenOffset: const Offset(0, -1.2),
            duration: chromeShowDuration,
            reverseDuration: chromeHideDuration,
            onBackdropNeededChanged: (needed) =>
                chromeBackdrop.update(header: needed),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  headerHorizontalInset,
                  8,
                  headerHorizontalInset,
                  0,
                ),
                child: ValueListenableBuilder<ReaderOverlayTone?>(
                  valueListenable: overlayTone,
                  builder: (context, tone, _) {
                    final titleFg = moyueGlassForeground(
                      context,
                      tone?.topTitle ?? fallbackBrightness,
                    );
                    return FloatingDocumentHeader(
                      title: documentTitle,
                      titleHeroTag: titleHeroTag,
                      onBack: onBack,
                      onTitleTap: onRenameTitle,
                      foregroundColor: titleFg,
                      leadingForegroundColor: moyueGlassForeground(
                        context,
                        tone?.topLeading ?? fallbackBrightness,
                      ),
                      titleForegroundColor: titleFg,
                    );
                  },
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 14,
          right: 14,
          bottom: bottomInset + 14,
          child: MoyueFloatingGlassMotion(
            key: const ValueKey('book-chrome-toolbar'),
            visible: visible,
            hiddenOffset: const Offset(0, 1.35),
            duration: chromeShowDuration,
            reverseDuration: chromeHideDuration,
            onBackdropNeededChanged: (needed) =>
                chromeBackdrop.update(toolbar: needed),
            child: ListenableBuilder(
              listenable: overlayTone,
              builder: (context, _) {
                final tone = overlayTone.value;
                final progressFg = inkMode
                    ? colors.onSurface
                    : moyueGlassForeground(
                        context,
                        tone?.secondaryBottom ??
                            tone?.bottom ??
                            fallbackBrightness,
                      );
                final progressMuted = inkMode
                    ? colors.onSurfaceVariant
                    : progressFg.withValues(alpha: 0.78);
                final progressShadows = inkMode
                    ? null
                    : moyueGlassContrastShadows(progressFg);
                Color dockSlotFg(int slot) => inkMode
                    ? colors.onSurface
                    : moyueGlassForeground(
                        context,
                        tone?.bottomAt(slot) ?? fallbackBrightness,
                      );

                return Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: MoyueGlassStrip(
                      axis: Axis.vertical,
                      experimentOnly: true,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          EpubFloatingSurface(
                            inkMode: inkMode,
                            borderRadius: inkMode ? 4 : 20,
                            padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                            bridgeMotion: sliderBridgeMotion,
                            bridgeAnchorOffsetX: 44.0,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Builder(
                                  builder: (_) {
                                    final undoJumpPill =
                                        ValueListenableBuilder<bool>(
                                          valueListenable: hasUndoJump,
                                          builder: (_, hasUndo, _) {
                                            if (!hasUndo) {
                                              return const SizedBox.shrink();
                                            }
                                            return Padding(
                                              padding: leftHanded
                                                  ? const EdgeInsets.only(
                                                      right: 8,
                                                    )
                                                  : const EdgeInsets.only(
                                                      left: 8,
                                                    ),
                                              child: InkWell(
                                                key: const ValueKey(
                                                  'book-undo-jump-button',
                                                ),
                                                onTap: onUndoJump,
                                                borderRadius:
                                                    BorderRadius.circular(
                                                      inkMode ? 2 : 999,
                                                    ),
                                                child: Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 2.5,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: inkMode
                                                        ? colors.surface
                                                        : progressFg.withValues(
                                                            alpha: 0.14,
                                                          ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          inkMode ? 2 : 999,
                                                        ),
                                                    border: inkMode
                                                        ? Border.all(
                                                            color: colors
                                                                .onSurface,
                                                          )
                                                        : null,
                                                  ),
                                                  child: Text(
                                                    zh ? '返回原处' : 'Undo jump',
                                                    style: theme
                                                        .textTheme
                                                        .labelSmall
                                                        ?.copyWith(
                                                          color: progressFg,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          shadows:
                                                              progressShadows,
                                                        ),
                                                  ),
                                                ),
                                              ),
                                            );
                                          },
                                        );
                                    return Row(
                                      children: [
                                        if (leftHanded) undoJumpPill,
                                        Expanded(
                                          child: ListenableBuilder(
                                            listenable: toolbarTitle,
                                            builder: (_, _) => Text(
                                              displayChapterTitle(),
                                              key: const ValueKey(
                                                'book-toolbar-chapter-title',
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: theme.textTheme.labelMedium
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w600,
                                                    color: progressFg,
                                                    shadows: progressShadows,
                                                  ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        ListenableBuilder(
                                          listenable: toolbarPercent,
                                          builder: (_, _) => Text(
                                            '${(displayFraction() * 100).toStringAsFixed(1)}%',
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                  color: progressMuted,
                                                  shadows: progressShadows,
                                                  fontFeatures: const [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                          ),
                                        ),
                                        if (!leftHanded) undoJumpPill,
                                      ],
                                    );
                                  },
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    IconButton(
                                      key: const ValueKey(
                                        'book-prev-chapter-button',
                                      ),
                                      icon: Icon(
                                        Icons.chevron_left_rounded,
                                        size: 20,
                                        shadows: progressShadows,
                                      ),
                                      color: progressFg,
                                      disabledColor: progressFg.withValues(
                                        alpha: 0.34,
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints.tightFor(
                                        width: 28,
                                        height: 28,
                                      ),
                                      onPressed: canPrevChapter
                                          ? onPrevChapter
                                          : null,
                                    ),
                                    Expanded(
                                      child: ListenableBuilder(
                                        listenable: toolbarProgress,
                                        builder: (_, _) {
                                          final fraction = displayFraction()
                                              .clamp(0.0, 1.0);
                                          if (inkMode) {
                                            return SliderTheme(
                                              data: SliderTheme.of(context)
                                                  .copyWith(
                                                    trackHeight: 2.8,
                                                    activeTrackColor:
                                                        progressFg,
                                                    inactiveTrackColor:
                                                        progressFg.withValues(
                                                          alpha: 0.24,
                                                        ),
                                                    thumbColor: progressFg,
                                                    overlayColor: progressFg
                                                        .withValues(
                                                          alpha: 0.14,
                                                        ),
                                                    thumbShape:
                                                        const RoundSliderThumbShape(
                                                          enabledThumbRadius:
                                                              6.5,
                                                        ),
                                                    overlayShape:
                                                        const RoundSliderOverlayShape(
                                                          overlayRadius: 14,
                                                        ),
                                                  ),
                                              child: Slider(
                                                key: const ValueKey(
                                                  'book-progress-slider',
                                                ),
                                                value: fraction,
                                                onChangeStart:
                                                    onSliderChangeStart,
                                                onChanged: onSliderChanged,
                                                onChangeEnd: onSliderChangeEnd,
                                              ),
                                            );
                                          }
                                          const thumbRadius = 14.0;
                                          final overDarkImageInLight =
                                              !isDark &&
                                              progressFg.computeLuminance() >
                                                  0.5;
                                          final sliderActiveColor =
                                              overDarkImageInLight
                                              ? Colors.white
                                              : colors.primary;
                                          final sliderInactiveColor =
                                              overDarkImageInLight
                                              ? Colors.white.withValues(
                                                  alpha: 0.28,
                                                )
                                              : colors.outlineVariant
                                                    .withValues(alpha: 0.45);
                                          return Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 2,
                                            ),
                                            child: SizedBox(
                                              key: const ValueKey(
                                                'book-progress-slider',
                                              ),
                                              child: MoyueGlassSlider(
                                                value: fraction,
                                                label: zh
                                                    ? '阅读进度'
                                                    : 'Reading progress',
                                                semanticFormatterCallback:
                                                    (v) =>
                                                        '${(v * 100).toStringAsFixed(1)}%',
                                                activeColor: sliderActiveColor,
                                                inactiveColor:
                                                    sliderInactiveColor,
                                                thumbColor: Colors.white,
                                                trackHeight: 6,
                                                thumbRadius: thumbRadius,
                                                motionNotifier:
                                                    sliderBridgeMotion,
                                                onChangeStart: (v) {
                                                  onSliderChangeStart(v);
                                                  onSliderChanged(v);
                                                  toolbarProgress.value++;
                                                },
                                                onChanged: onSliderChanged,
                                                onChangeEnd: onSliderChangeEnd,
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                    IconButton(
                                      key: const ValueKey(
                                        'book-next-chapter-button',
                                      ),
                                      icon: Icon(
                                        Icons.chevron_right_rounded,
                                        size: 20,
                                        shadows: progressShadows,
                                      ),
                                      color: progressFg,
                                      disabledColor: progressFg.withValues(
                                        alpha: 0.34,
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints.tightFor(
                                        width: 28,
                                        height: 28,
                                      ),
                                      onPressed: canNextChapter
                                          ? onNextChapter
                                          : null,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          ListenableBuilder(
                            listenable: bookmarkUpdates,
                            builder: (_, _) {
                              final bookmarked = isBookmarked();
                              final dockActions = [
                                MoyueGlassGroupAction(
                                  key: const ValueKey('book-dock-toc'),
                                  icon: const Icon(
                                    Icons.format_list_bulleted_rounded,
                                  ),
                                  label: zh ? '目录' : 'Contents',
                                  semanticLabel: zh ? '目录' : 'Contents',
                                  foregroundColor: dockSlotFg(0),
                                  onPressed: onOpenToc,
                                ),
                                MoyueGlassGroupAction(
                                  key: const ValueKey('book-dock-typography'),
                                  icon: const Icon(Icons.text_fields_rounded),
                                  label: zh ? '排版' : 'Layout',
                                  semanticLabel: zh ? '排版' : 'Layout',
                                  foregroundColor: dockSlotFg(1),
                                  onPressed: onOpenTypography,
                                ),
                                MoyueGlassGroupAction(
                                  key: const ValueKey('book-dock-bookmark'),
                                  icon: Icon(
                                    bookmarked
                                        ? Icons.bookmark_rounded
                                        : Icons.bookmark_outline_rounded,
                                  ),
                                  label: zh ? '书签' : 'Bookmark',
                                  semanticLabel: zh ? '书签' : 'Bookmark',
                                  active: bookmarked,
                                  foregroundColor: dockSlotFg(2),
                                  onPressed: onToggleBookmark,
                                ),
                                MoyueGlassGroupAction(
                                  key: const ValueKey('book-dock-more'),
                                  icon: const Icon(Icons.more_horiz_rounded),
                                  label: zh ? '更多' : 'More',
                                  semanticLabel: zh ? '更多' : 'More',
                                  foregroundColor: dockSlotFg(3),
                                  onPressed: onOpenDetails,
                                ),
                              ];
                              return MoyueGlassActionGroup(
                                key: const ValueKey('book-chrome-dock'),
                                connectAbove: true,
                                expandSlots: true,
                                height: 54,
                                iconSize: 19,
                                horizontalPadding: 6,
                                borderRadius: 27,
                                useOwnLayer: true,
                                actions: dockActions,
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class EpubFloatingSurface extends StatelessWidget {
  const EpubFloatingSurface({
    super.key,
    required this.inkMode,
    required this.borderRadius,
    required this.padding,
    required this.child,
    this.bridgeMotion,
    this.bridgeAnchorOffsetX = 0.0,
  });

  final bool inkMode;
  final double borderRadius;
  final EdgeInsetsGeometry padding;
  final Widget child;
  final ValueNotifier<({double lift, double? thumbCenterX})>? bridgeMotion;
  final double bridgeAnchorOffsetX;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (inkMode) {
      return Container(
        padding: padding,
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(borderRadius),
          border: Border.all(color: colors.onSurface, width: 1.1),
        ),
        child: child,
      );
    }
    final ancestorHold = MoyueGlassMotionHold.of(context);
    final style = moyuePrismRegularStyle(context);
    final inStrip = MoyueGlassStrip.contains(context);
    final motion = bridgeMotion;
    final Widget glassBackdrop;
    if (inStrip) {
      glassBackdrop = motion == null
          ? MoyueGlassSlot(style: style, panelRadius: borderRadius)
          : ValueListenableBuilder<({double lift, double? thumbCenterX})>(
              valueListenable: motion,
              builder: (_, value, _) => MoyueGlassSlot(
                style: style,
                panelRadius: borderRadius,
                lift: value.lift,
                anchorX: value.thumbCenterX == null
                    ? null
                    : bridgeAnchorOffsetX + value.thumbCenterX!,
              ),
            );
    } else {
      glassBackdrop = LayoutBuilder(
        builder: (context, constraints) => prism.LiquidGlass(
          style: style,
          borderRadius: BorderRadius.circular(borderRadius),
          hold: MoyueGlassMotionHold.resolveRect(
            size: constraints.biggest,
            ancestorMargin: ancestorHold,
          ),
          steadyFrost: true,
          child: const SizedBox.expand(),
        ),
      );
    }
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(child: IgnorePointer(child: glassBackdrop)),
        Padding(padding: padding, child: child),
      ],
    );
  }
}
