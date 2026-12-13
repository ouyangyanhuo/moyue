import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/widgets/scrolling_title.dart';

/// 玻璃标题胶囊：文件夹页 / 阅读页 / 编辑页顶部的名称容器。
///
/// 与 [MoyueGlassIconButton] 走完全相同的 premium 折射管线
/// （LiquidGlass.withOwnLayer 纹理捕获 + 折射着色器），而不是
/// standard 档的普通高斯模糊观感；因此和按钮一样只能放置在
/// 滚动视口之外的静态浮层中。
class MoyueGlassTitlePill extends StatelessWidget {
  const MoyueGlassTitlePill({
    required this.title,
    this.width,
    this.onTap,
    this.semanticLabel,
    this.useOwnLayer = true,
    this.foregroundColor,
    this.heroTag,
    super.key,
  });

  static const double _glassHorizontalPadding = 18;
  static const double _inkHorizontalPadding = 14;
  static const double _minPillWidth = 80;
  static const double _subpixelSafetyMargin = 2;

  /// 计算紧贴单行标题文字所需的理想胶囊宽度（含左右内边距与最小胶囊宽度）。
  static double measurePreferredWidth(
    BuildContext context,
    String title, {
    bool? inkMode,
  }) {
    final theme = Theme.of(context);
    final isInk = inkMode ?? (theme.extension<MoyueInkTheme>()?.enabled ?? false);
    final style = theme.textTheme.labelLarge ?? DefaultTextStyle.of(context).style;
    final painter = TextPainter(
      text: TextSpan(text: title, style: style),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final textWidth = painter.width;
    painter.dispose();

    final horizontalPadding =
        isInk ? _inkHorizontalPadding : _glassHorizontalPadding;
    return math.max(
      _minPillWidth,
      textWidth.ceilToDouble() + horizontalPadding * 2 + _subpixelSafetyMargin,
    );
  }

  final String title;

  /// 固定宽度；由 [FloatingDocumentHeader] 按标题长度自适应计算并传入，
  /// 不传时则在父级约束内伸展。
  final double? width;

  /// 点击标题的回调（如重命名文件夹）。
  final VoidCallback? onTap;
  final String? semanticLabel;
  final bool useOwnLayer;
  final Color? foregroundColor;
  final Object? heroTag;

  Widget _buildTitleContent({
    required TextStyle? style,
    required double edgeFadeWidth,
    required bool useHero,
  }) {
    final scrolling = ScrollingTitle(
      title,
      autoScroll: true,
      textAlign: TextAlign.center,
      edgeFadeWidth: edgeFadeWidth,
      style: style,
    );
    if (!useHero) return scrolling;
    return MoyueTitleHero(
      tag: heroTag,
      title: title,
      style: style,
      alignment: Alignment.center,
      child: scrolling,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = theme.extension<MoyueInkTheme>()?.enabled ?? false;
    if (inkMode) {
      final inkStyle = theme.textTheme.labelLarge?.copyWith(
        color: foregroundColor ?? colors.onSurface,
      );
      final flat = Material(
        color: colors.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(4),
          side: BorderSide(color: colors.onSurface, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            width: width,
            height: 44,
            padding: const EdgeInsets.symmetric(
              horizontal: _inkHorizontalPadding,
            ),
            alignment: Alignment.center,
            child: _buildTitleContent(
              style: inkStyle,
              edgeFadeWidth: 18,
              useHero: false,
            ),
          ),
        ),
      );
      if (onTap == null) return flat;
      return Semantics(button: true, label: semanticLabel, child: flat);
    }

    // 与按钮一致：省去 premium 反向裁剪的自定义阴影，
    // 只保留折射与高光，避免移动时留下暗色缓存圆。
    final settings = moyueGlassSettings(context)
        .copyWith(shadowElevation: 0, shadow: const []);
    final textShadows = foregroundColor == null
        ? null
        : [
            Shadow(
              color: foregroundColor!.computeLuminance() > 0.5
                  ? const Color(0x55000000)
                  : const Color(0x45FFFFFF),
              blurRadius: 4,
            ),
          ];
    final titleStyle = Theme.of(context).textTheme.labelLarge?.copyWith(
      color: foregroundColor,
      shadows: textShadows,
    );
    final titleChild = _buildTitleContent(
      style: titleStyle,
      edgeFadeWidth: 20,
      useHero: true,
    );
    if (onTap == null) {
      return GlassContainer(
        width: width,
        height: 42,
        useOwnLayer: useOwnLayer,
        quality: GlassQuality.premium,
        platformViewBackdrop: false,
        settings: useOwnLayer ? settings : null,
        shape: const LiquidRoundedSuperellipse(borderRadius: 21),
        padding: const EdgeInsets.symmetric(
          horizontal: _glassHorizontalPadding,
        ),
        alignment: Alignment.center,
        child: titleChild,
      );
    }

    final isDark = theme.brightness == Brightness.dark;
    final reduced = moyueReduceMotionOf(context);
    final glowColor = isDark
        ? const Color(0x28FFFFFF)
        : const Color(0x36FFFFFF);
    return GlassButton.custom(
      onTap: onTap!,
      label: semanticLabel ?? title,
      width: width,
      height: 42,
      useOwnLayer: useOwnLayer,
      quality: GlassQuality.premium,
      platformViewBackdrop: false,
      settings: useOwnLayer ? settings : null,
      shape: const LiquidRoundedSuperellipse(borderRadius: 21),
      interactionScale: reduced ? 1.0 : 1.045,
      stretch: reduced ? 0.0 : 0.18,
      resistance: 0.016,
      anchorStretch: true,
      anchorStretchSettings: const AnchorStretchSettings(
        intensity: 0.18,
        squashFactor: 0.12,
        translationDamping: 0.12,
        bounciness: 0.14,
      ),
      persistPressOnDrag: false,
      glowColor: glowColor,
      glowRadius: 1.5,
      glowBlurRadius: 16.0,
      glowOpacity: 0.82,
      ambientBaseLight: isDark ? 0.05 : 0.03,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: _glassHorizontalPadding,
        ),
        child: Center(child: titleChild),
      ),
    );
  }
}
