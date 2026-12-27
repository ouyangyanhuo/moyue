import 'dart:math' as math;
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persists per-page guide versions so each overlay shows only on first launch
/// or after an update that intentionally bumps its guide version.
class MoyueGuidePreferences {
  MoyueGuidePreferences._();

  /// Enabled in [main] for production launches; left off by default so widget
  /// tests pumping pages with empty preferences aren't blocked by first-run
  /// overlays unless they explicitly opt in.
  static bool enabled = false;

  static const int homeGuideVersion = 1;
  static const int epubGuideVersion = 1;
  static const int editorGuideVersion = 1;
  static const int folderGuideVersion = 1;

  static const String _homeKey = 'moyue_guide_version_home';
  static const String _epubKey = 'moyue_guide_version_epub';
  static const String _editorKey = 'moyue_guide_version_editor';
  static const String _folderKey = 'moyue_guide_version_folder';

  static SharedPreferencesAsync get _store => SharedPreferencesAsync();

  static Future<bool> shouldShowHomeGuide() =>
      _shouldShow(_homeKey, homeGuideVersion);

  static Future<void> markHomeGuideSeen() =>
      _markSeen(_homeKey, homeGuideVersion);

  static Future<bool> shouldShowEpubGuide() =>
      _shouldShow(_epubKey, epubGuideVersion);

  static Future<void> markEpubGuideSeen() =>
      _markSeen(_epubKey, epubGuideVersion);

  static Future<bool> shouldShowEditorGuide() =>
      _shouldShow(_editorKey, editorGuideVersion);

  static Future<void> markEditorGuideSeen() =>
      _markSeen(_editorKey, editorGuideVersion);

  static Future<bool> shouldShowFolderGuide() =>
      _shouldShow(_folderKey, folderGuideVersion);

  static Future<void> markFolderGuideSeen() =>
      _markSeen(_folderKey, folderGuideVersion);

  static Future<bool> _shouldShow(String key, int targetVersion) async {
    if (!enabled) return false;
    try {
      final seen = await _store.getInt(key);
      return (seen ?? 0) < targetVersion;
    } on Object {
      return false;
    }
  }

  static Future<void> _markSeen(String key, int version) async {
    try {
      await _store.setInt(key, version);
    } on Object {
      // Ignore storage failures in restricted or test environments.
    }
  }
}

class _SpotlightGuideStep {
  const _SpotlightGuideStep({
    required this.title,
    required this.body,
    required this.resolveSpot,
    required this.estimatedHeight,
    this.visual,
  });

  final String title;
  final String body;
  final RRect? Function() resolveSpot;
  final double estimatedHeight;
  final Widget? visual;
}

/// 3-step spotlight onboarding overlay for the Home (Library) screen.
class MoyueHomeGuideOverlay extends StatelessWidget {
  const MoyueHomeGuideOverlay({
    required this.resolveAddButtonRect,
    required this.resolveListItemRect,
    required this.resolveListAreaRect,
    required this.onDismiss,
    this.onDismissStart,
    super.key,
  });

  final RRect? Function() resolveAddButtonRect;
  final RRect? Function() resolveListItemRect;
  final RRect? Function() resolveListAreaRect;
  final VoidCallback onDismiss;
  final VoidCallback? onDismissStart;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final inkMode = MoyueMotion.isInkModeOf(context);
    return _MoyueSpotlightGuideOverlay(
      onDismiss: onDismiss,
      onDismissStart: onDismissStart,
      steps: [
        _SpotlightGuideStep(
          title: l10n.guideHomeCreateTitle,
          body: l10n.guideHomeCreateBody,
          resolveSpot: resolveAddButtonRect,
          estimatedHeight: 222,
          visual: _KvGuideSchematic(
            inkMode: inkMode,
            firstKey: l10n.guideHomeTapTag,
            firstValue: l10n.guideHomeTapDesc,
            secondKey: l10n.guideHomeLongPressTag,
            secondValue: l10n.guideHomeLongPressDesc,
          ),
        ),
        _SpotlightGuideStep(
          title: l10n.guideHomeSelectTitle,
          body: l10n.guideHomeSelectBody,
          resolveSpot: resolveListItemRect,
          estimatedHeight: 224,
          visual: _HomeLongPressSchematic(inkMode: inkMode),
        ),
        _SpotlightGuideStep(
          title: l10n.guideHomeDragTitle,
          body: l10n.guideHomeDragBody,
          resolveSpot: resolveListAreaRect,
          estimatedHeight: 244,
          visual: _HomeDragIntoFolderSchematic(inkMode: inkMode),
        ),
      ],
    );
  }
}

/// 2-step spotlight onboarding overlay for the Markdown Editor.
class MoyueEditorGuideOverlay extends StatelessWidget {
  const MoyueEditorGuideOverlay({
    required this.resolveTopActionsRect,
    required this.resolveFormatBarRect,
    required this.onDismiss,
    this.onDismissStart,
    super.key,
  });

  final RRect? Function() resolveTopActionsRect;
  final RRect? Function() resolveFormatBarRect;
  final VoidCallback onDismiss;
  final VoidCallback? onDismissStart;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final inkMode = MoyueMotion.isInkModeOf(context);
    return _MoyueSpotlightGuideOverlay(
      onDismiss: onDismiss,
      onDismissStart: onDismissStart,
      steps: [
        _SpotlightGuideStep(
          title: l10n.guideEditorTopTitle,
          body: l10n.guideEditorTopBody,
          resolveSpot: resolveTopActionsRect,
          estimatedHeight: 224,
          visual: _KvGuideSchematic(
            inkMode: inkMode,
            keyWidth: 58,
            firstKey: l10n.guideEditorTopSlideTag,
            firstValue: l10n.guideEditorTopSlideDesc,
            secondKey: l10n.guideEditorTopMoreTag,
            secondValue: l10n.guideEditorTopMoreDesc,
          ),
        ),
        _SpotlightGuideStep(
          title: l10n.guideEditorDockTitle,
          body: l10n.guideEditorDockBody,
          resolveSpot: resolveFormatBarRect,
          estimatedHeight: 228,
          visual: _EditorFormatBarSchematic(inkMode: inkMode),
        ),
      ],
    );
  }
}

/// 1-step spotlight onboarding overlay reminding users to tap the folder title
/// pill to rename any folder or subfolder.
class MoyueFolderGuideOverlay extends StatelessWidget {
  const MoyueFolderGuideOverlay({
    required this.resolveTitlePillRect,
    required this.onDismiss,
    super.key,
  });

  final RRect? Function() resolveTitlePillRect;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return _MoyueSpotlightGuideOverlay(
      onDismiss: onDismiss,
      dismissOnScrimTap: true,
      steps: [
        _SpotlightGuideStep(
          title: l10n.guideFolderRenameTitle,
          body: l10n.guideFolderRenameBody,
          resolveSpot: resolveTitlePillRect,
          estimatedHeight: 138,
        ),
      ],
    );
  }
}

class _MoyueSpotlightGuideOverlay extends StatefulWidget {
  const _MoyueSpotlightGuideOverlay({
    required this.steps,
    required this.onDismiss,
    this.onDismissStart,
    this.dismissOnScrimTap = false,
  });

  final List<_SpotlightGuideStep> steps;
  final VoidCallback onDismiss;
  final VoidCallback? onDismissStart;
  final bool dismissOnScrimTap;

  @override
  State<_MoyueSpotlightGuideOverlay> createState() =>
      _MoyueSpotlightGuideOverlayState();
}

class _MoyueSpotlightGuideOverlayState
    extends State<_MoyueSpotlightGuideOverlay>
    with TickerProviderStateMixin {
  static const double _stemGap = 24.0;
  static const double _sideMargin = 18.0;
  static const Curve _glideCurve = Curves.easeInOutCubic;

  final GlobalKey _cardKey = GlobalKey();
  int _step = 0;
  bool _dismissing = false;
  RRect? _fromSpot;
  RRect? _toSpot;
  double? _fromCardTop;
  double? _toCardTop;
  late double _measuredCardHeight = widget.steps.first.estimatedHeight;

  late final AnimationController _fadeController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
  );
  late final AnimationController _morphController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 480),
    value: 1.0,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncMeasuredCardHeight();
      final size = MediaQuery.sizeOf(context);
      final padding = MediaQuery.paddingOf(context);
      final spot = widget.steps[_step].resolveSpot();
      final top = _cardTopForSpot(spot, size, padding, _measuredCardHeight);
      setState(() {
        _fromSpot = spot;
        _toSpot = spot;
        _fromCardTop = top;
        _toCardTop = top;
      });
      final instant =
          MoyueMotion.isInkModeOf(context) || moyueReduceMotionOf(context);
      if (instant) {
        _fadeController.value = 1.0;
      } else {
        _fadeController.forward();
      }
      // Second-frame measure ensures card sits accurately relative to anchor.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final refreshedSpot = widget.steps[_step].resolveSpot();
        final heightChanged = _syncMeasuredCardHeight();
        if (heightChanged || refreshedSpot != _toSpot) {
          final nextTop = _cardTopForSpot(
            refreshedSpot,
            MediaQuery.sizeOf(context),
            MediaQuery.paddingOf(context),
            _measuredCardHeight,
          );
          setState(() {
            _fromSpot = refreshedSpot;
            _toSpot = refreshedSpot;
            _fromCardTop = nextTop;
            _toCardTop = nextTop;
          });
        }
      });
    });
  }

  @override
  void dispose() {
    _fadeController.dispose();
    _morphController.dispose();
    super.dispose();
  }

  bool _syncMeasuredCardHeight() {
    final box = _cardKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return false;
    final h = box.size.height;
    if ((h - _measuredCardHeight).abs() < 1.0) return false;
    _measuredCardHeight = h;
    return true;
  }

  double _cardTopForSpot(
    RRect? spot,
    Size size,
    EdgeInsets padding,
    double cardHeight,
  ) {
    final minTop = padding.top + 20.0;
    final maxTop = math.max(
      minTop,
      size.height - padding.bottom - cardHeight - 20.0,
    );
    if (spot == null) {
      return ((size.height - cardHeight) / 2).clamp(minTop, maxTop);
    }
    final inLowerHalf = spot.center.dy > size.height * 0.52;
    final desired = inLowerHalf
        ? spot.top - _stemGap - cardHeight
        : spot.bottom + _stemGap;
    return desired.clamp(minTop, maxTop);
  }

  RRect? _currentSpot(double t) {
    if (_fromSpot == null && _toSpot == null) return null;
    if (_fromSpot == null) return _toSpot;
    if (_toSpot == null) return _fromSpot;
    return RRect.lerp(_fromSpot, _toSpot, t);
  }

  double _currentCardTop(double t, Size size, EdgeInsets padding) {
    final fallback = _cardTopForSpot(
      _toSpot,
      size,
      padding,
      _measuredCardHeight,
    );
    final from = _fromCardTop ?? fallback;
    final to = _toCardTop ?? fallback;
    return lerpDouble(from, to, t) ?? fallback;
  }

  void _goToStep(int next) {
    final count = widget.steps.length;
    if (_dismissing || next < 0 || next >= count || next == _step) return;
    _syncMeasuredCardHeight();
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final curT = _glideCurve.transform(_morphController.value);
    final currentSpot = _currentSpot(curT);
    final currentTop = _currentCardTop(curT, size, padding);
    final targetStep = widget.steps[next];
    final targetSpot = targetStep.resolveSpot();
    final targetTop = _cardTopForSpot(
      targetSpot,
      size,
      padding,
      targetStep.estimatedHeight,
    );
    final instant =
        MoyueMotion.isInkModeOf(context) || moyueReduceMotionOf(context);

    setState(() {
      _step = next;
      _fromSpot = currentSpot;
      _toSpot = targetSpot;
      _fromCardTop = currentTop;
      _toCardTop = targetTop;
    });
    if (instant) {
      _morphController.value = 1.0;
    } else {
      _morphController.forward(from: 0.0);
    }
  }

  void _handleCardSizeChanged() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_syncMeasuredCardHeight()) return;
      final size = MediaQuery.sizeOf(context);
      final padding = MediaQuery.paddingOf(context);
      final refined = _cardTopForSpot(
        _toSpot,
        size,
        padding,
        _measuredCardHeight,
      );
      if (_toCardTop == null || (refined - _toCardTop!).abs() >= 1.5) {
        setState(() {
          _toCardTop = refined;
          if (_morphController.isCompleted) _fromCardTop = refined;
        });
      }
    });
  }

  Future<void> _dismiss() async {
    if (_dismissing) return;
    _dismissing = true;
    widget.onDismissStart?.call();
    final instant =
        MoyueMotion.isInkModeOf(context) || moyueReduceMotionOf(context);
    if (!instant) {
      await _fadeController.reverse();
    }
    if (mounted) widget.onDismiss();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final reduced = moyueReduceMotionOf(context);
    final l10n = context.l10n;
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final stepCount = widget.steps.length;
    final current = widget.steps[_step];
    final isSingleStep = stepCount <= 1;

    final scrimColor = inkMode
        ? colors.surface.withValues(alpha: 0.86)
        : isDark
        ? const Color(0xA6060605)
        : const Color(0x761A1713);
    final ringColor = inkMode
        ? colors.onSurface
        : isDark
        ? const Color(0x66F3EFE6)
        : const Color(0xB8FFFDF8);

    final maxCardWidth = math.min(400.0, size.width - _sideMargin * 2);
    final stepContent = Column(
      key: ValueKey<int>(_step),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                current.title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  fontSize: 15.5,
                  letterSpacing: -0.1,
                ),
              ),
            ),
            if (!isSingleStep)
              Text(
                '${_step + 1} / $stepCount',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          current.body,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontSize: 13.2,
            height: 1.6,
            color: colors.onSurfaceVariant,
          ),
        ),
        if (current.visual != null) ...[
          const SizedBox(height: 12),
          current.visual!,
        ],
      ],
    );

    // Built outside AnimatedBuilder so 60/120Hz glide never rebuilds the card
    // or BackdropFilter subtree.
    final card = RepaintBoundary(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: NotificationListener<SizeChangedLayoutNotification>(
          onNotification: (_) {
            _handleCardSizeChanged();
            return true;
          },
          child: SizeChangedLayoutNotifier(
            child: KeyedSubtree(
              key: _cardKey,
              child: _GuideSurfaceCard(
                inkMode: inkMode,
                maxWidth: maxCardWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedSize(
                      duration: (inkMode || reduced)
                          ? Duration.zero
                          : const Duration(milliseconds: 380),
                      curve: _glideCurve,
                      alignment: Alignment.topCenter,
                      child: AnimatedSwitcher(
                        duration: (inkMode || reduced)
                            ? Duration.zero
                            : const Duration(milliseconds: 380),
                        switchInCurve: const Interval(
                          0.4,
                          1.0,
                          curve: Curves.easeOutCubic,
                        ),
                        switchOutCurve: const Interval(
                          0.65,
                          1.0,
                          curve: Curves.easeIn,
                        ),
                        layoutBuilder: (currentChild, previousChildren) =>
                            Stack(
                              alignment: Alignment.topLeft,
                              children: [...previousChildren, ?currentChild],
                            ),
                        transitionBuilder: (child, animation) {
                          if (inkMode || reduced) return child;
                          final isIncoming = child.key == ValueKey<int>(_step);
                          if (!isIncoming) {
                            return FadeTransition(
                              opacity: animation,
                              child: child,
                            );
                          }
                          return FadeTransition(
                            opacity: animation,
                            child: SlideTransition(
                              position: Tween<Offset>(
                                begin: const Offset(0, 0.03),
                                end: Offset.zero,
                              ).animate(animation),
                              child: child,
                            ),
                          );
                        },
                        child: stepContent,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        if (!isSingleStep)
                          TextButton(
                            onPressed: _dismiss,
                            style: TextButton.styleFrom(
                              foregroundColor: colors.onSurfaceVariant,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 6,
                              ),
                              minimumSize: const Size(0, 34),
                            ),
                            child: Text(l10n.guideSkip),
                          ),
                        const Spacer(),
                        if (_step > 0)
                          TextButton(
                            onPressed: () => _goToStep(_step - 1),
                            style: TextButton.styleFrom(
                              foregroundColor: colors.onSurfaceVariant,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              minimumSize: const Size(0, 34),
                            ),
                            child: Text(l10n.guidePrevious),
                          ),
                        if (_step > 0) const SizedBox(width: 4),
                        FilledButton(
                          onPressed: _step < stepCount - 1
                              ? () => _goToStep(_step + 1)
                              : _dismiss,
                          style: FilledButton.styleFrom(
                            backgroundColor: colors.onSurface,
                            foregroundColor: colors.surface,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 7,
                            ),
                            minimumSize: const Size(0, 34),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                inkMode ? 4 : 999,
                              ),
                            ),
                          ),
                          child: Text(
                            isSingleStep
                                ? l10n.guideGotIt
                                : _step < stepCount - 1
                                ? l10n.guideNext
                                : l10n.guideStartUsing,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final combinedListenable = Listenable.merge([
      _fadeController,
      _morphController,
    ]);

    return FadeTransition(
      opacity: CurvedAnimation(
        parent: _fadeController,
        curve: Curves.easeOutCubic,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.dismissOnScrimTap ? _dismiss : () {},
          child: AnimatedBuilder(
            animation: combinedListenable,
            child: card,
            builder: (context, cachedCard) {
              final t = _glideCurve.transform(_morphController.value);
              final enterT = Curves.easeOutCubic.transform(
                _fadeController.value,
              );
              final rawSpot = _currentSpot(t);
              final spot =
                  (rawSpot != null && !inkMode && !reduced && enterT < 0.999)
                  ? _scaleRRectAroundCenter(rawSpot, 1.0 + 0.06 * (1.0 - enterT))
                  : rawSpot;

              final double spotOpacity;
              if (_fromSpot == null && _toSpot == null) {
                spotOpacity = 0.0;
              } else if (_fromSpot != null && _toSpot == null) {
                spotOpacity = 1.0 - t;
              } else if (_fromSpot == null && _toSpot != null) {
                spotOpacity = t;
              } else {
                spotOpacity = 1.0;
              }

              final cardTop = _currentCardTop(t, size, padding);
              final fromAbove =
                  _fromSpot != null && _fromSpot!.center.dy > size.height * 0.52;
              final toAbove =
                  _toSpot != null && _toSpot!.center.dy > size.height * 0.52;
              final flippedSide =
                  _fromSpot != null && _toSpot != null && fromAbove != toAbove;

              double? stemX;
              double? stemStartY;
              double? stemEndY;
              var stemAlpha = 0.0;

              if (spotOpacity > 0.01 && spot != null) {
                final clampedX = spot.center.dx.clamp(
                  _sideMargin + 24.0,
                  size.width - _sideMargin - 24.0,
                );
                if (!flippedSide) {
                  stemAlpha = spotOpacity;
                  stemX = clampedX;
                  if (toAbove) {
                    stemStartY = spot.top - 3;
                    stemEndY = cardTop + _measuredCardHeight + 2;
                  } else {
                    stemStartY = spot.bottom + 3;
                    stemEndY = cardTop - 2;
                  }
                } else if (t < 0.22 && _fromSpot != null) {
                  final retract = 1.0 - (t / 0.22);
                  stemAlpha = retract * spotOpacity;
                  stemX = _fromSpot!.center.dx.clamp(
                    _sideMargin + 24.0,
                    size.width - _sideMargin - 24.0,
                  );
                  final fromOrigin = fromAbove
                      ? _fromSpot!.top - 3
                      : _fromSpot!.bottom + 3;
                  final fromEnd = fromAbove
                      ? (_fromCardTop ?? cardTop) + _measuredCardHeight + 2
                      : (_fromCardTop ?? cardTop) - 2;
                  stemStartY = fromOrigin;
                  stemEndY = lerpDouble(fromOrigin, fromEnd, retract);
                } else if (t > 0.66 && _toSpot != null) {
                  final grow = Curves.easeOutCubic.transform(
                    ((t - 0.66) / 0.34).clamp(0.0, 1.0),
                  );
                  stemAlpha = grow * spotOpacity;
                  stemX = _toSpot!.center.dx.clamp(
                    _sideMargin + 24.0,
                    size.width - _sideMargin - 24.0,
                  );
                  final toOrigin = toAbove
                      ? _toSpot!.top - 3
                      : _toSpot!.bottom + 3;
                  final toEnd = toAbove
                      ? cardTop + _measuredCardHeight + 2
                      : cardTop - 2;
                  stemStartY = toOrigin;
                  stemEndY = lerpDouble(toOrigin, toEnd, grow);
                }
              }

              final entranceDy = (inkMode || reduced)
                  ? 0.0
                  : 8.0 * (1.0 - enterT);

              return Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _SpotlightScrimPainter(
                        scrimColor: scrimColor,
                        ringColor: ringColor.withValues(
                          alpha: ringColor.a * spotOpacity,
                        ),
                        stemColor: ringColor.withValues(
                          alpha: ringColor.a * stemAlpha,
                        ),
                        spotlight: spotOpacity > 0.01 ? spot : null,
                        dashed: inkMode,
                        stemX: stemX,
                        stemStartY: stemStartY,
                        stemEndY: stemEndY,
                      ),
                    ),
                  ),
                  Positioned(
                    left: _sideMargin,
                    right: _sideMargin,
                    top: cardTop + entranceDy,
                    child: Center(child: cachedCard),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

RRect _scaleRRectAroundCenter(RRect rrect, double scale) {
  final center = rrect.center;
  final halfW = (rrect.width * scale) / 2;
  final halfH = (rrect.height * scale) / 2;
  return RRect.fromRectAndCorners(
    Rect.fromLTRB(
      center.dx - halfW,
      center.dy - halfH,
      center.dx + halfW,
      center.dy + halfH,
    ),
    topLeft: rrect.tlRadius * scale,
    topRight: rrect.trRadius * scale,
    bottomLeft: rrect.blRadius * scale,
    bottomRight: rrect.brRadius * scale,
  );
}

/// Single-screen touch-zone and toolbar guide overlay for the EPUB reader.
class MoyueEpubGuideOverlay extends StatefulWidget {
  const MoyueEpubGuideOverlay({required this.onDismiss, super.key});

  final VoidCallback onDismiss;

  @override
  State<MoyueEpubGuideOverlay> createState() => _MoyueEpubGuideOverlayState();
}

class _MoyueEpubGuideOverlayState extends State<MoyueEpubGuideOverlay>
    with SingleTickerProviderStateMixin {
  bool _dismissing = false;
  late final AnimationController _fadeController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final instant =
          MoyueMotion.isInkModeOf(context) || moyueReduceMotionOf(context);
      if (instant) {
        _fadeController.value = 1.0;
      } else {
        _fadeController.forward();
      }
    });
  }

  @override
  void dispose() {
    _fadeController.dispose();
    super.dispose();
  }

  Future<void> _dismiss() async {
    if (_dismissing) return;
    _dismissing = true;
    final instant =
        MoyueMotion.isInkModeOf(context) || moyueReduceMotionOf(context);
    if (!instant) {
      await _fadeController.reverse();
    }
    if (mounted) widget.onDismiss();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final inkMode = MoyueMotion.isInkModeOf(context);
    final l10n = context.l10n;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;

    final scrimColor = inkMode
        ? colors.surface.withValues(alpha: 0.88)
        : isDark
        ? const Color(0xA6060605)
        : const Color(0x781A1713);
    final sideTint = inkMode
        ? colors.onSurface.withValues(alpha: 0.05)
        : isDark
        ? const Color(0x14EBE6DC)
        : const Color(0x22FBF8F2);
    final midTint = inkMode
        ? colors.surface.withValues(alpha: 0.45)
        : isDark
        ? const Color(0x05EBE6DC)
        : const Color(0x0AFBF8F2);
    final lineColor = inkMode
        ? colors.onSurface
        : isDark
        ? const Color(0x52EBE6DC)
        : const Color(0x6EFBF8F2);
    final textColor = inkMode ? colors.onSurface : const Color(0xFFFBF8F2);
    final subColor = inkMode
        ? colors.onSurfaceVariant
        : const Color(0xBDFBF8F2);

    Widget buildZone({
      required IconData icon,
      required String title,
      required String desc,
      required Color background,
    }) => ColoredBox(
      color: background,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 22, color: textColor),
              const SizedBox(height: 8),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: textColor,
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                desc,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: subColor,
                  fontSize: 11.5,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final content = Column(
      children: [
        Expanded(
          child: Builder(
            builder: (context) {
              final leftHanded = DisplayPreferencesScope.isLeftHandedOf(
                context,
              );
              final leftFlex = leftHanded ? 32 : 22;
              final midFlex = leftHanded ? 46 : 56;
              return Stack(
                fit: StackFit.expand,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        flex: leftFlex,
                        child: buildZone(
                          icon: leftHanded
                              ? Icons.chevron_right_rounded
                              : Icons.chevron_left_rounded,
                          title: leftHanded
                              ? l10n.guideEpubNextTitle
                              : l10n.guideEpubPrevTitle,
                          desc: leftHanded
                              ? l10n.guideEpubNextDesc
                              : l10n.guideEpubPrevDesc,
                          background: sideTint,
                        ),
                      ),
                      Expanded(
                        flex: midFlex,
                        child: buildZone(
                          icon: Icons.tune_rounded,
                          title: l10n.guideEpubMenuTitle,
                          desc: l10n.guideEpubMenuDesc,
                          background: midTint,
                        ),
                      ),
                      Expanded(
                        flex: 22,
                        child: buildZone(
                          icon: leftHanded
                              ? Icons.chevron_left_rounded
                              : Icons.chevron_right_rounded,
                          title: leftHanded
                              ? l10n.guideEpubPrevTitle
                              : l10n.guideEpubNextTitle,
                          desc: leftHanded
                              ? l10n.guideEpubPrevDesc
                              : l10n.guideEpubNextDesc,
                          background: sideTint,
                        ),
                      ),
                    ],
                  ),
                  IgnorePointer(
                    child: CustomPaint(
                      painter: _EpubZoneDividerPainter(
                        color: lineColor,
                        leftRatio: leftFlex / 100,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: inkMode ? colors.surface : const Color(0x22000000),
            border: inkMode
                ? Border(top: BorderSide(color: colors.onSurface, width: 1.5))
                : null,
          ),
          child: CustomPaint(
            painter: inkMode ? null : _TopDashedRulePainter(color: lineColor),
            child: Padding(
              padding: EdgeInsets.fromLTRB(22, 16, 22, bottomPadding + 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    l10n.guideEpubFooterTip,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: textColor,
                      fontSize: 12.5,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 14),
                  _EpubDismissButton(
                    label: l10n.guideGotIt,
                    inkMode: inkMode,
                    onTap: _dismiss,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );

    return FadeTransition(
      opacity: CurvedAnimation(
        parent: _fadeController,
        curve: Curves.easeOutCubic,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _dismiss,
          child: inkMode
              ? ColoredBox(color: scrimColor, child: content)
              : ClipRect(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 2.5, sigmaY: 2.5),
                    child: ColoredBox(color: scrimColor, child: content),
                  ),
                ),
        ),
      ),
    );
  }
}

class _GuideSurfaceCard extends StatelessWidget {
  const _GuideSurfaceCard({
    required this.inkMode,
    required this.maxWidth,
    required this.child,
  });

  final bool inkMode;
  final double maxWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    if (inkMode) {
      return ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: colors.onSurface, width: 1.5),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(17, 16, 17, 12),
            child: child,
          ),
        ),
      );
    }

    final bg = isDark ? const Color(0xEB262421) : const Color(0xEDFBF8F2);
    final border = isDark ? const Color(0x24FFFFFF) : const Color(0xCCFFFFFF);

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.38 : 0.14),
              blurRadius: 24,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: border, width: 1),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(17, 16, 17, 12),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EpubDismissButton extends StatelessWidget {
  const _EpubDismissButton({
    required this.label,
    required this.inkMode,
    required this.onTap,
  });

  final String label;
  final bool inkMode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    if (inkMode) {
      return FilledButton(
        onPressed: onTap,
        style: FilledButton.styleFrom(
          backgroundColor: colors.onSurface,
          foregroundColor: colors.surface,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        ),
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      );
    }

    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: isDark ? const Color(0xE0262421) : const Color(0xE8FBF8F2),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: isDark
                    ? const Color(0x28FFFFFF)
                    : const Color(0xC8FFFFFF),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 10),
              child: Text(
                label,
                style: theme.textTheme.labelLarge?.copyWith(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: colors.onSurface,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _KvGuideSchematic extends StatelessWidget {
  const _KvGuideSchematic({
    required this.inkMode,
    required this.firstKey,
    required this.firstValue,
    required this.secondKey,
    required this.secondValue,
    this.keyWidth = 42,
  });

  final bool inkMode;
  final String firstKey;
  final String firstValue;
  final String secondKey;
  final String secondValue;
  final double keyWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    Widget row(String label, String text) => Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        SizedBox(
          width: keyWidth,
          child: Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: colors.onSurface,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 12.5,
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );

    return _SchematicBox(
      inkMode: inkMode,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          row(firstKey, firstValue),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Divider(
              height: 1,
              thickness: 0.6,
              color: inkMode
                  ? colors.onSurface.withValues(alpha: 0.25)
                  : colors.outlineVariant.withValues(alpha: 0.55),
            ),
          ),
          row(secondKey, secondValue),
        ],
      ),
    );
  }
}

class _EditorFormatBarSchematic extends StatelessWidget {
  const _EditorFormatBarSchematic({required this.inkMode});

  final bool inkMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    const tokens = ['H', 'B', 'I', '☑', '⊞', '</>', '∑'];

    return _SchematicBox(
      inkMode: inkMode,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(inkMode ? 4 : 9),
              border: Border.all(
                color: inkMode
                    ? colors.onSurface
                    : colors.onSurface.withValues(alpha: 0.1),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 11,
                      children: [
                        for (final token in tokens)
                          Text(
                            token,
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: colors.onSurface.withValues(alpha: 0.85),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Text(
                    l10n.guideEditorDockSwipeHint,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 11,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 7),
          Text(
            l10n.guideEditorDockListNote,
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
              fontSize: 11.5,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }
}

class _HomeLongPressSchematic extends StatelessWidget {
  const _HomeLongPressSchematic({required this.inkMode});

  final bool inkMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;

    return _SchematicBox(
      inkMode: inkMode,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: inkMode
                  ? colors.surface
                  : colors.onSurface.withValues(alpha: 0.065),
              borderRadius: BorderRadius.circular(inkMode ? 4 : 10),
              border: Border.all(
                color: inkMode
                    ? colors.onSurface
                    : colors.onSurface.withValues(alpha: 0.14),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    Icons.description_outlined,
                    size: 16,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.guideHomeSelectSampleDoc,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                  Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      color: colors.onSurface,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.check_rounded,
                      size: 11,
                      color: colors.surface,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 7),
          Text(
            l10n.guideHomeSelectHintLeft,
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
              fontSize: 11.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _HomeDragIntoFolderSchematic extends StatelessWidget {
  const _HomeDragIntoFolderSchematic({required this.inkMode});

  final bool inkMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;

    return _SchematicBox(
      inkMode: inkMode,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: inkMode
                  ? colors.surface
                  : colors.onSurface.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(inkMode ? 4 : 10),
              border: Border.all(
                color: inkMode
                    ? colors.onSurface
                    : colors.onSurface.withValues(alpha: 0.16),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    Icons.folder_outlined,
                    size: 16,
                    color: colors.onSurface,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.guideHomeDragSampleFolder,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                  Text(
                    l10n.guideHomeDragDropBadge,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 11,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Icon(
              Icons.keyboard_arrow_up_rounded,
              size: 16,
              color: colors.onSurfaceVariant,
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(inkMode ? 4 : 10),
              border: Border.all(
                color: inkMode ? colors.onSurface : colors.outlineVariant,
              ),
              boxShadow: inkMode
                  ? const []
                  : [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.06),
                        blurRadius: 8,
                        offset: const Offset(0, 3),
                      ),
                    ],
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                children: [
                  Icon(
                    Icons.menu_book_outlined,
                    size: 15,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.guideHomeDragSampleBook,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12.5,
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                  Text(
                    l10n.guideHomeDragDragging,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 11,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SchematicBox extends StatelessWidget {
  const _SchematicBox({required this.inkMode, required this.child});

  final bool inkMode;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: inkMode
            ? colors.surface
            : colors.onSurface.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(inkMode ? 4 : 12),
        border: Border.all(
          color: inkMode
              ? colors.onSurface
              : colors.onSurface.withValues(alpha: 0.08),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
        child: child,
      ),
    );
  }
}

class _SpotlightScrimPainter extends CustomPainter {
  const _SpotlightScrimPainter({
    required this.scrimColor,
    required this.ringColor,
    required this.stemColor,
    required this.spotlight,
    required this.dashed,
    this.stemX,
    this.stemStartY,
    this.stemEndY,
  });

  final Color scrimColor;
  final Color ringColor;
  final Color stemColor;
  final RRect? spotlight;
  final bool dashed;
  final double? stemX;
  final double? stemStartY;
  final double? stemEndY;

  @override
  void paint(Canvas canvas, Size size) {
    final full = Path()..addRect(Offset.zero & size);
    final spot = spotlight;
    if (spot != null && spot.width > 1 && spot.height > 1) {
      final hole = Path()..addRRect(spot);
      final scrim = Path.combine(PathOperation.difference, full, hole);
      canvas.drawPath(scrim, Paint()..color = scrimColor);

      final ringPaint = Paint()
        ..color = ringColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = dashed ? 1.4 : 1.0;
      if (dashed) {
        _drawDashedPath(canvas, hole, ringPaint, dash: 5, gap: 4);
      } else {
        canvas.drawRRect(spot, ringPaint);
      }

      if (stemColor.a > 0.01 &&
          stemX != null &&
          stemStartY != null &&
          stemEndY != null &&
          (stemEndY! - stemStartY!).abs() > 3) {
        final stemPaint = Paint()
          ..color = stemColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = dashed ? 1.4 : 1.0;
        canvas.drawLine(
          Offset(stemX!, stemStartY!),
          Offset(stemX!, stemEndY!),
          stemPaint,
        );
      }
    } else {
      canvas.drawPath(full, Paint()..color = scrimColor);
    }
  }

  @override
  bool shouldRepaint(_SpotlightScrimPainter old) =>
      old.scrimColor != scrimColor ||
      old.ringColor != ringColor ||
      old.stemColor != stemColor ||
      old.spotlight != spotlight ||
      old.dashed != dashed ||
      old.stemX != stemX ||
      old.stemStartY != stemStartY ||
      old.stemEndY != stemEndY;
}

class _EpubZoneDividerPainter extends CustomPainter {
  const _EpubZoneDividerPainter({
    required this.color,
    this.leftRatio = 0.22,
  });

  final Color color;
  final double leftRatio;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    for (final x in [size.width * leftRatio, size.width * 0.78]) {
      final path = Path()
        ..moveTo(x, 0)
        ..lineTo(x, size.height);
      _drawDashedPath(canvas, path, paint, dash: 5, gap: 4);
    }
  }

  @override
  bool shouldRepaint(_EpubZoneDividerPainter old) =>
      old.color != color || old.leftRatio != leftRatio;
}

class _TopDashedRulePainter extends CustomPainter {
  const _TopDashedRulePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0);
    _drawDashedPath(canvas, path, paint, dash: 5, gap: 4);
  }

  @override
  bool shouldRepaint(_TopDashedRulePainter old) => old.color != color;
}

void _drawDashedPath(
  Canvas canvas,
  Path path,
  Paint paint, {
  required double dash,
  required double gap,
}) {
  for (final metric in path.computeMetrics()) {
    var distance = 0.0;
    while (distance < metric.length) {
      final end = math.min(distance + dash, metric.length);
      canvas.drawPath(metric.extractPath(distance, end), paint);
      distance += dash + gap;
    }
  }
}
