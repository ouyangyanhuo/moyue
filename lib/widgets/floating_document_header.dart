import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/widgets/moyue_floating_glass_motion.dart';
import 'package:moyue_application/widgets/moyue_glass_title_pill.dart';

/// 二级页面统一浮动顶栏，采用紧凑自适应居中胶囊设计，严格限定为两种状态：
/// - **状态 A（无右侧操作 / 只读内容）**：左侧返回按钮 + 自适应宽度的居中标题胶囊
///   （标题短时紧贴文字居中于屏幕正中；标题超长时向右平滑扩宽至可用上限并滚动）；
/// - **状态 B（有可用右侧操作）**：左侧返回按钮 + 自适应居中标题胶囊 + 右侧操作按钮。
class FloatingDocumentHeader extends StatelessWidget {
  const FloatingDocumentHeader({
    required this.title,
    required this.onBack,
    this.actionIcon,
    this.actionLabel,
    this.onAction,
    this.actionKey,
    this.actionIconSize,
    this.actionColor,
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
  static const double _gap = 8;
  static const double _sideSlotWidth = _buttonSize + _gap;

  final String title;
  final VoidCallback onBack;
  final IconData? actionIcon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Key? actionKey;
  final double? actionIconSize;
  final Color? actionColor;
  final VoidCallback? onTitleTap;
  final bool useOwnLayer;
  final bool shareBackdrop;
  final Color? foregroundColor;
  final Color? leadingForegroundColor;
  final Color? titleForegroundColor;
  final Color? actionForegroundColor;
  final Object? titleHeroTag;

  bool get hasAction => actionIcon != null && onAction != null;

  @override
  Widget build(BuildContext context) {
    final leadingColor = leadingForegroundColor ?? foregroundColor;
    final titleColor = titleForegroundColor ?? foregroundColor;
    final trailingColor = actionForegroundColor ?? foregroundColor;
    final showAction = hasAction;
    final backTooltip =
        Localizations.of<MaterialLocalizations>(
          context,
          MaterialLocalizations,
        )?.backButtonTooltip ??
        context.l10n.back;
    final preferredPillWidth = MoyueGlassTitlePill.measurePreferredWidth(
      context,
      title,
    );

    final header = SizedBox(
      height: _buttonSize,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final totalWidth = constraints.hasBoundedWidth
              ? constraints.maxWidth
              : math.max(0.0, MediaQuery.sizeOf(context).width - 24);
          const availableStart = _sideSlotWidth;
          final availableEnd = showAction ? _sideSlotWidth : 0.0;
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
                      onPressed: onBack,
                      icon: const Icon(Icons.chevron_left_rounded, size: 22),
                      semanticLabel: context.l10n.back,
                      size: _buttonSize,
                      useOwnLayer: useOwnLayer,
                      settings: moyueGlassSettings(context),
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
                  child: Center(
                    child: MoyueGlassTitlePill(
                      title: title,
                      width: pillWidth,
                      onTap: onTitleTap,
                      semanticLabel: context.l10n.renameFolder,
                      useOwnLayer: useOwnLayer,
                      foregroundColor: titleColor,
                      heroTag: titleHeroTag,
                    ),
                  ),
                ),
              if (showAction)
                PositionedDirectional(
                  end: 0,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: MoyueGlassIconButton(
                      key: actionKey,
                      icon: Icon(
                        actionIcon,
                        size: actionIconSize,
                        color: actionColor,
                      ),
                      semanticLabel: actionLabel ?? '',
                      onPressed: onAction,
                      useOwnLayer: useOwnLayer,
                      settings: moyueGlassSettings(context),
                      size: _buttonSize,
                      foregroundColor: trailingColor,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
    if (!shareBackdrop || !useOwnLayer) return header;
    return GlassBackdropGroup.hoisted(
      enabled: MoyueFloatingGlassMotion.canShareBackdropOf(context),
      backdrop: const SizedBox.shrink(),
      overlay: header,
    );
  }
}
