import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/widgets/moyue_glass_strip.dart';
import 'package:moyue_application/widgets/scrolling_title.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

/// 玻璃标题胶囊：文件夹页、阅读页与编辑页顶部的名称容器。
///
/// 通过 `prism_ui` 的共享液态玻璃宿主与双层磨砂胶囊配方渲染，
/// 兼顾折射高光与文字可读性；墨模式下切换为高对比扁平描边样式。
class MoyueGlassTitlePill extends StatefulWidget {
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
    final isInk =
        inkMode ?? (theme.extension<MoyueInkTheme>()?.enabled ?? false);
    final style =
        theme.textTheme.labelLarge ?? DefaultTextStyle.of(context).style;
    final painter = TextPainter(
      text: TextSpan(text: title, style: style),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final textWidth = painter.width;
    painter.dispose();

    final horizontalPadding = isInk
        ? _inkHorizontalPadding
        : _glassHorizontalPadding;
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

  @override
  State<MoyueGlassTitlePill> createState() => _MoyueGlassTitlePillState();
}

class _MoyueGlassTitlePillState extends State<MoyueGlassTitlePill> {
  int? _activePointer;

  bool get _pressed => _activePointer != null;

  void _handlePointerDown(PointerDownEvent event) {
    if (_activePointer != null || widget.onTap == null) return;
    setState(() => _activePointer = event.pointer);
  }

  void _handlePointerEnd(PointerEvent event) {
    if (event.pointer != _activePointer) return;
    setState(() => _activePointer = null);
  }

  @override
  void didUpdateWidget(MoyueGlassTitlePill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onTap == null && _activePointer != null) {
      _activePointer = null;
    }
  }

  Widget _buildTitleContent({
    required TextStyle? style,
    required double edgeFadeWidth,
    required bool useHero,
  }) {
    final scrolling = ScrollingTitle(
      widget.title,
      autoScroll: true,
      textAlign: TextAlign.center,
      edgeFadeWidth: edgeFadeWidth,
      style: style,
    );
    if (!useHero) return scrolling;
    return MoyueTitleHero(
      tag: widget.heroTag,
      title: widget.title,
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
        color: widget.foregroundColor ?? colors.onSurface,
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
          onTap: widget.onTap,
          child: Container(
            width: widget.width,
            height: 44,
            padding: const EdgeInsets.symmetric(
              horizontal: MoyueGlassTitlePill._inkHorizontalPadding,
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
      if (widget.onTap == null) return flat;
      return Semantics(button: true, label: widget.semanticLabel, child: flat);
    }

    final reduced = moyueReduceMotionOf(context);
    final titleStyle = theme.textTheme.labelLarge?.copyWith(
      color: widget.foregroundColor,
      shadows: moyueGlassContrastShadows(widget.foregroundColor),
    );
    final titleChild = _buildTitleContent(
      style: titleStyle,
      edgeFadeWidth: 20,
      useHero: true,
    );
    final localHoldMargin = widget.onTap != null && !reduced
        ? const EdgeInsets.all(10)
        : EdgeInsets.zero;
    final ancestorHoldMargin = MoyueGlassMotionHold.of(context);
    final style = moyuePrismPillStyle(context);
    final inStrip = MoyueGlassStrip.contains(context);
    final paddedTitle = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: MoyueGlassTitlePill._glassHorizontalPadding,
      ),
      child: Center(child: titleChild),
    );

    Widget buildPane(Size paneSize) {
      if (inStrip) {
        // The strip follows ElasticPress directly. A binary press signal
        // would snap both edges of the title to full strength on touch.
        return MoyueGlassSlot(style: style, child: paddedTitle);
      }
      return prism.LiquidGlass(
        style: style,
        hold: MoyueGlassMotionHold.resolveRect(
          size: paneSize,
          localMargin: localHoldMargin,
          ancestorMargin: ancestorHoldMargin,
        ),
        steadyFrost: true,
        pressed: widget.onTap != null && _pressed,
        child: paddedTitle,
      );
    }

    final pill = SizedBox(
      width: widget.width,
      height: 42,
      child: widget.width != null
          ? buildPane(Size(widget.width!, 42))
          : LayoutBuilder(
              builder: (context, constraints) => buildPane(
                Size(
                  constraints.hasBoundedWidth ? constraints.maxWidth : 160,
                  42,
                ),
              ),
            ),
    );

    if (widget.onTap == null) {
      return pill;
    }

    return Semantics(
      button: true,
      label: widget.semanticLabel ?? widget.title,
      onTap: widget.onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: prism.ElasticPress(
          enabled: !reduced,
          maxGrowth: 8,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: inStrip ? null : _handlePointerDown,
            onPointerUp: _handlePointerEnd,
            onPointerCancel: _handlePointerEnd,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: widget.onTap,
              child: pill,
            ),
          ),
        ),
      ),
    );
  }
}
