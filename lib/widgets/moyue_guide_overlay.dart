import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persists per-page guide versions so each overlay shows only on first launch
/// or after an update that intentionally bumps its guide version.
class MoyueGuidePreferences {
  MoyueGuidePreferences._();

  static const int homeGuideVersion = 2;
  static const int epubGuideVersion = 1;

  static const String _homeKey = 'moyue_guide_version_home';
  static const String _epubKey = 'moyue_guide_version_epub';

  static SharedPreferencesAsync get _store => SharedPreferencesAsync();

  static Future<bool> shouldShowHomeGuide() =>
      _shouldShow(_homeKey, homeGuideVersion);

  static Future<void> markHomeGuideSeen() =>
      _markSeen(_homeKey, homeGuideVersion);

  static Future<bool> shouldShowEpubGuide() =>
      _shouldShow(_epubKey, epubGuideVersion);

  static Future<void> markEpubGuideSeen() =>
      _markSeen(_epubKey, epubGuideVersion);

  static Future<bool> _shouldShow(String key, int targetVersion) async {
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

/// 3-step spotlight onboarding overlay for the Home (Library) screen.
class MoyueHomeGuideOverlay extends StatefulWidget {
  const MoyueHomeGuideOverlay({
    required this.resolveAddButtonRect,
    required this.resolveListItemRect,
    required this.resolveListAreaRect,
    required this.onDismiss,
    super.key,
  });

  final RRect? Function() resolveAddButtonRect;
  final RRect? Function() resolveListItemRect;
  final RRect? Function() resolveListAreaRect;
  final VoidCallback onDismiss;

  @override
  State<MoyueHomeGuideOverlay> createState() => _MoyueHomeGuideOverlayState();
}

class _MoyueHomeGuideOverlayState extends State<MoyueHomeGuideOverlay>
    with TickerProviderStateMixin {
  static const int _stepCount = 3;
  static const Curve _morphCurve = Cubic(0.22, 1.0, 0.36, 1.0);

  int _step = 0;
  bool _dismissing = false;
  RRect? _fromSpot;
  RRect? _toSpot;

  late final AnimationController _fadeController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
  );
  late final AnimationController _morphController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
    value: 1.0,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final spot = _resolveSpotForStep(_step);
      setState(() {
        _fromSpot = spot;
        _toSpot = spot;
      });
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
    _morphController.dispose();
    super.dispose();
  }

  RRect? _resolveSpotForStep(int step) => switch (step) {
    0 => widget.resolveAddButtonRect(),
    1 => widget.resolveListItemRect(),
    _ => widget.resolveListAreaRect(),
  };

  RRect? _currentSpot() {
    final t = _morphCurve.transform(_morphController.value);
    if (_fromSpot == null && _toSpot == null) return null;
    if (_fromSpot == null) return _toSpot;
    if (_toSpot == null) return _fromSpot;
    return RRect.lerp(_fromSpot, _toSpot, t);
  }

  void _goToStep(int next) {
    if (_dismissing || next < 0 || next >= _stepCount || next == _step) return;
    final current = _currentSpot();
    final target = _resolveSpotForStep(next);
    final instant =
        MoyueMotion.isInkModeOf(context) || moyueReduceMotionOf(context);
    setState(() {
      _step = next;
      _fromSpot = current;
      _toSpot = target;
    });
    if (instant) {
      _morphController.value = 1.0;
    } else {
      _morphController.forward(from: 0.0);
    }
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
    final reduced = moyueReduceMotionOf(context);
    final l10n = context.l10n;
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);

    final scrimColor = inkMode
        ? colors.surface.withValues(alpha: 0.86)
        : isDark
        ? const Color(0xA8060605)
        : const Color(0x7A1A1713);
    final ringColor = inkMode
        ? colors.onSurface
        : isDark
        ? const Color(0x78F3EFE6)
        : const Color(0xC8FFFDF8);

    final (String title, String body, Widget visual) = switch (_step) {
      0 => (
        l10n.guideHomeCreateTitle,
        l10n.guideHomeCreateBody,
        _HomeCreateSchematic(inkMode: inkMode),
      ),
      1 => (
        l10n.guideHomeSelectTitle,
        l10n.guideHomeSelectBody,
        _HomeLongPressSchematic(inkMode: inkMode),
      ),
      _ => (
        l10n.guideHomeDragTitle,
        l10n.guideHomeDragBody,
        _HomeDragIntoFolderSchematic(inkMode: inkMode),
      ),
    };

    return FadeTransition(
      opacity: _fadeController,
      child: Material(
        type: MaterialType.transparency,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          child: AnimatedBuilder(
            animation: _morphController,
            builder: (context, _) {
              final t = _morphCurve.transform(_morphController.value);
              final spot = _currentSpot();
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

              final fromAbove =
                  _fromSpot != null && _fromSpot!.center.dy > size.height * 0.52;
              final toAbove =
                  _toSpot != null && _toSpot!.center.dy > size.height * 0.52;
              final flippedSide =
                  _fromSpot != null && _toSpot != null && fromAbove != toAbove;
              final placeAbove = _toSpot != null && toAbove;
              final placeBelow = _toSpot != null && !toAbove;
              const stemGap = 28.0;
              const sideMargin = 18.0;
              final maxCardWidth = math.min(
                420.0,
                size.width - sideMargin * 2,
              );
              final stemOpacity = !flippedSide
                  ? spotOpacity
                  : ((t - 0.58) / 0.42).clamp(0.0, 1.0) * spotOpacity;
              final cardReveal = (!flippedSide || inkMode || reduced)
                  ? 1.0
                  : ((t - 0.12) / 0.88).clamp(0.0, 1.0);
              final activeAnchorSpot = flippedSide ? _toSpot : spot;

              final card = _GuideSurfaceCard(
                inkMode: inkMode,
                maxWidth: maxCardWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedSwitcher(
                      duration: (inkMode || reduced)
                          ? Duration.zero
                          : const Duration(milliseconds: 320),
                      child: Column(
                        key: ValueKey<int>(_step),
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  title,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 16,
                                  ),
                                ),
                              ),
                              Text(
                                '${_step + 1} / $_stepCount',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: colors.onSurfaceVariant,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 7),
                          Text(
                            body,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontSize: 13.2,
                              height: 1.6,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 12),
                          visual,
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        TextButton(
                          onPressed: _dismiss,
                          style: TextButton.styleFrom(
                            foregroundColor: colors.onSurfaceVariant,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 6,
                            ),
                            minimumSize: const Size(0, 36),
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
                              minimumSize: const Size(0, 36),
                            ),
                            child: Text(l10n.guidePrevious),
                          ),
                        const SizedBox(width: 4),
                        FilledButton(
                          onPressed: _step < _stepCount - 1
                              ? () => _goToStep(_step + 1)
                              : _dismiss,
                          style: FilledButton.styleFrom(
                            backgroundColor: inkMode
                                ? colors.onSurface
                                : colors.primary,
                            foregroundColor: inkMode
                                ? colors.surface
                                : colors.onPrimary,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 8,
                            ),
                            minimumSize: const Size(0, 36),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                inkMode ? 4 : 999,
                              ),
                            ),
                          ),
                          child: Text(
                            _step < _stepCount - 1
                                ? l10n.guideNext
                                : l10n.guideStartUsing,
                            style: const TextStyle(
                              fontSize: 13.2,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );

              final double? cardTop = placeBelow && activeAnchorSpot != null
                  ? math.min(
                      activeAnchorSpot.bottom + stemGap,
                      size.height - padding.bottom - 280,
                    )
                  : null;
              final double? cardBottom = placeAbove && activeAnchorSpot != null
                  ? math.min(
                      size.height - activeAnchorSpot.top + stemGap,
                      size.height - padding.top - 280,
                    )
                  : null;

              final animatedCard = cardReveal >= 0.999
                  ? card
                  : Opacity(
                      opacity: cardReveal,
                      child: Transform.translate(
                        offset: Offset(
                          0,
                          (placeBelow ? -14.0 : 14.0) * (1.0 - cardReveal),
                        ),
                        child: card,
                      ),
                    );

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
                          alpha: ringColor.a * stemOpacity,
                        ),
                        spotlight: spotOpacity > 0.01 ? spot : null,
                        dashed: inkMode,
                        stemX: stemOpacity > 0.01 && activeAnchorSpot != null
                            ? activeAnchorSpot.center.dx.clamp(
                                sideMargin + 24,
                                size.width - sideMargin - 24,
                              )
                            : null,
                        stemStartY: placeBelow && activeAnchorSpot != null
                            ? activeAnchorSpot.bottom + 3
                            : placeAbove && cardBottom != null
                            ? size.height - cardBottom + 2
                            : null,
                        stemEndY: placeBelow && cardTop != null
                            ? cardTop - 2
                            : placeAbove && activeAnchorSpot != null
                            ? activeAnchorSpot.top - 3
                            : null,
                      ),
                    ),
                  ),
                  if (placeBelow && cardTop != null)
                    Positioned(
                      left: sideMargin,
                      right: sideMargin,
                      top: cardTop,
                      child: Center(child: animatedCard),
                    )
                  else if (placeAbove && cardBottom != null)
                    Positioned(
                      left: sideMargin,
                      right: sideMargin,
                      bottom: cardBottom,
                      child: Center(child: animatedCard),
                    )
                  else
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: sideMargin,
                        ),
                        child: Center(child: animatedCard),
                      ),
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
    duration: const Duration(milliseconds: 220),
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
        : const Color(0x7D1A1713);
    final sideTint = inkMode
        ? colors.onSurface.withValues(alpha: 0.06)
        : isDark
        ? const Color(0x17EBE6DC)
        : const Color(0x28FBF8F2);
    final midTint = inkMode
        ? colors.surface.withValues(alpha: 0.45)
        : isDark
        ? const Color(0x06EBE6DC)
        : const Color(0x0DFBF8F2);
    final lineColor = inkMode
        ? colors.onSurface
        : isDark
        ? const Color(0x5CEBE6DC)
        : const Color(0x7AFBF8F2);
    final textColor = inkMode ? colors.onSurface : const Color(0xFFFBF8F2);
    final subColor = inkMode
        ? colors.onSurfaceVariant
        : const Color(0xC2FBF8F2);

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
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: inkMode ? colors.surface : Colors.transparent,
                  borderRadius: BorderRadius.circular(inkMode ? 4 : 999),
                  border: Border.all(color: lineColor, width: 1.1),
                ),
                child: Icon(icon, size: 18, color: textColor),
              ),
              const SizedBox(height: 10),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: textColor,
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                desc,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: subColor,
                  fontSize: 11.5,
                  height: 1.5,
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
          child: Stack(
            fit: StackFit.expand,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: 22,
                    child: buildZone(
                      icon: Icons.chevron_left_rounded,
                      title: l10n.guideEpubPrevTitle,
                      desc: l10n.guideEpubPrevDesc,
                      background: sideTint,
                    ),
                  ),
                  Expanded(
                    flex: 56,
                    child: buildZone(
                      icon: Icons.menu_rounded,
                      title: l10n.guideEpubMenuTitle,
                      desc: l10n.guideEpubMenuDesc,
                      background: midTint,
                    ),
                  ),
                  Expanded(
                    flex: 22,
                    child: buildZone(
                      icon: Icons.chevron_right_rounded,
                      title: l10n.guideEpubNextTitle,
                      desc: l10n.guideEpubNextDesc,
                      background: sideTint,
                    ),
                  ),
                ],
              ),
              IgnorePointer(
                child: CustomPaint(
                  painter: _EpubZoneDividerPainter(color: lineColor),
                ),
              ),
            ],
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: inkMode ? colors.surface : const Color(0x26000000),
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
                      height: 1.55,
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
      opacity: _fadeController,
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
            padding: const EdgeInsets.fromLTRB(17, 17, 17, 13),
            child: child,
          ),
        ),
      );
    }

    final bg = isDark ? const Color(0xE6262421) : const Color(0xE8FBF8F2);
    final border = isDark ? const Color(0x26FFFFFF) : const Color(0xC8FFFFFF);

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.16),
              blurRadius: 28,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: border, width: 1),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(17, 17, 17, 13),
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
              color: isDark ? const Color(0xE0262421) : const Color(0xE6FBF8F2),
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

class _HomeCreateSchematic extends StatelessWidget {
  const _HomeCreateSchematic({required this.inkMode});

  final bool inkMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;

    Widget row(String tag, String text, {bool emphasis = false}) => Row(
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: emphasis
                ? (inkMode
                      ? colors.onSurface
                      : colors.primary.withValues(alpha: 0.13))
                : (inkMode
                      ? colors.surface
                      : colors.onSurface.withValues(alpha: 0.06)),
            borderRadius: BorderRadius.circular(inkMode ? 3 : 999),
            border: Border.all(
              color: emphasis
                  ? (inkMode ? colors.onSurface : colors.primary)
                  : colors.outlineVariant,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: Text(
              tag,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: emphasis
                    ? (inkMode ? colors.surface : colors.primary)
                    : colors.onSurface,
              ),
            ),
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 12.5,
              color: colors.onSurface,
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
          row(l10n.guideHomeTapTag, l10n.guideHomeTapDesc),
          const SizedBox(height: 8),
          row(
            l10n.guideHomeLongPressTag,
            l10n.guideHomeLongPressDesc,
            emphasis: true,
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
    final accent = inkMode ? colors.onSurface : colors.primary;

    return _SchematicBox(
      inkMode: inkMode,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: inkMode ? colors.surface : accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(inkMode ? 4 : 10),
              border: Border.all(color: accent),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    Icons.description_outlined,
                    size: 16,
                    color: colors.onSurface,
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
                    width: 17,
                    height: 17,
                    decoration: BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.check_rounded,
                      size: 12,
                      color: inkMode ? colors.surface : colors.onPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                l10n.guideHomeSelectHintLeft,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontSize: 11.2,
                ),
              ),
              Text(
                l10n.guideHomeSelectHintRight,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontSize: 11.2,
                ),
              ),
            ],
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
    final accent = inkMode ? colors.onSurface : colors.primary;

    return _SchematicBox(
      inkMode: inkMode,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CustomPaint(
            painter: _DashedRRectPainter(
              color: accent,
              radius: inkMode ? 4 : 10,
              strokeWidth: 1.3,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: inkMode
                    ? colors.surface
                    : accent.withValues(alpha: 0.11),
                borderRadius: BorderRadius.circular(inkMode ? 4 : 10),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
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
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(inkMode ? 3 : 999),
                        border: Border.all(color: accent),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        child: Text(
                          l10n.guideHomeDragDropBadge,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: accent,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.arrow_upward_rounded, size: 13, color: accent),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  l10n.guideHomeDragArrowHint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 11.2,
                    fontWeight: FontWeight.w600,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(inkMode ? 4 : 10),
              border: Border.all(
                color: inkMode ? colors.onSurface : colors.outlineVariant,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                children: [
                  Icon(
                    Icons.menu_book_outlined,
                    size: 15,
                    color: colors.onSurface,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.guideHomeDragSampleBook,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12,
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
            : colors.onSurface.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(inkMode ? 4 : 13),
        border: Border.all(
          color: inkMode
              ? colors.onSurface
              : colors.onSurface.withValues(alpha: 0.1),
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
        ..strokeWidth = 1.5;
      if (dashed) {
        _drawDashedPath(canvas, hole, ringPaint, dash: 5, gap: 4);
      } else {
        canvas.drawRRect(spot, ringPaint);
      }

      if (stemColor.a > 0.01 &&
          stemX != null &&
          stemStartY != null &&
          stemEndY != null &&
          (stemEndY! - stemStartY!).abs() > 4) {
        final stemPaint = Paint()
          ..color = stemColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5;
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
  const _EpubZoneDividerPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    for (final x in [size.width * 0.22, size.width * 0.78]) {
      final path = Path()
        ..moveTo(x, 0)
        ..lineTo(x, size.height);
      _drawDashedPath(canvas, path, paint, dash: 5, gap: 4);
    }
  }

  @override
  bool shouldRepaint(_EpubZoneDividerPainter old) => old.color != color;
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

class _DashedRRectPainter extends CustomPainter {
  const _DashedRRectPainter({
    required this.color,
    required this.radius,
    required this.strokeWidth,
  });

  final Color color;
  final double radius;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(strokeWidth / 2),
          Radius.circular(radius),
        ),
      );
    _drawDashedPath(canvas, path, paint, dash: 4.5, gap: 3.5);
  }

  @override
  bool shouldRepaint(_DashedRRectPainter old) =>
      old.color != color ||
      old.radius != radius ||
      old.strokeWidth != strokeWidth;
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
