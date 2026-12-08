import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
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
    this.trailingOpticalInset = 0,
    super.key,
  });

  final String title;

  /// 固定宽度；不传时在父级约束内伸展（如浮动头部的 Expanded）。
  final double? width;

  /// 点击标题的回调（如重命名文件夹）。
  final VoidCallback? onTap;
  final String? semanticLabel;
  final bool useOwnLayer;
  final Color? foregroundColor;
  final Object? heroTag;

  /// 状态 A（左返回按钮 + 标题框铺满右侧、无右侧按钮）下的右侧光学平衡内距。
  /// 当标题在扣除该内距后仍可单行完整显示时，文字向左侧回正以严格对齐屏幕中心；
  /// 若标题超长需要滚动，则释放全部标题框宽度以展示更多字符。
  final double trailingOpticalInset;

  Widget _buildTitleContent({
    required BuildContext context,
    required TextStyle? style,
    required double edgeFadeWidth,
    required bool useHero,
  }) {
    Widget buildText(EdgeInsetsDirectional padding) {
      final scrolling = ScrollingTitle(
        title,
        autoScroll: true,
        textAlign: TextAlign.center,
        edgeFadeWidth: edgeFadeWidth,
        style: style,
      );
      final body = useHero
          ? MoyueTitleHero(
              tag: heroTag,
              title: title,
              style: style,
              alignment: Alignment.center,
              child: scrolling,
            )
          : scrolling;
      if (padding == EdgeInsetsDirectional.zero) return body;
      return Padding(padding: padding, child: body);
    }

    if (trailingOpticalInset <= 0) {
      return buildText(EdgeInsetsDirectional.zero);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final effectiveStyle =
            style ?? DefaultTextStyle.of(context).style;
        final painter = TextPainter(
          text: TextSpan(text: title, style: effectiveStyle),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final textWidth = painter.width;
        painter.dispose();

        final availableCenteredWidth =
            constraints.maxWidth - trailingOpticalInset;
        final canCenterOnScreen =
            constraints.hasBoundedWidth &&
            availableCenteredWidth > 0 &&
            textWidth <= availableCenteredWidth;

        return buildText(
          canCenterOnScreen
              ? EdgeInsetsDirectional.only(end: trailingOpticalInset)
              : EdgeInsetsDirectional.zero,
        );
      },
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
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.center,
            child: _buildTitleContent(
              context: context,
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
    final pill = GlassContainer(
      width: width,
      height: 42,
      useOwnLayer: useOwnLayer,
      quality: GlassQuality.premium,
      platformViewBackdrop: false,
      settings: useOwnLayer ? settings : null,
      shape: const LiquidRoundedSuperellipse(borderRadius: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      alignment: Alignment.center,
      child: _buildTitleContent(
        context: context,
        style: titleStyle,
        edgeFadeWidth: 20,
        useHero: true,
      ),
    );
    if (onTap == null) return pill;
    return Semantics(
      button: true,
      label: semanticLabel,
      child: GestureDetector(onTap: onTap, child: pill),
    );
  }
}
