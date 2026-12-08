import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/widgets/moyue_floating_glass_motion.dart';
import 'package:moyue_application/widgets/moyue_glass_title_pill.dart';

/// 二级页面统一浮动顶栏，严格限定为两种状态：
/// - **状态 A（无右侧操作 / 只读内容）**：左侧返回按钮 + 右侧铺满标题框，
///   标题框内文字按屏幕中心光学居中（超长时自动使用全部标题框宽度滚动）；
/// - **状态 B（有可用右侧操作）**：左侧返回按钮 + 标题框 + 右侧操作按钮。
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

  /// 左侧返回按钮与间距占用的总宽度（44 + 8 = 52），供状态 A 下将标题文字对齐屏幕中心。
  static const double leadingOpticalOffset = _buttonSize + _gap;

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
    final row = Row(
      children: [
        Tooltip(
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
        const SizedBox(width: _gap),
        Expanded(
          child: MoyueGlassTitlePill(
            title: title,
            onTap: onTitleTap,
            semanticLabel: context.l10n.renameFolder,
            useOwnLayer: useOwnLayer,
            foregroundColor: titleColor,
            heroTag: titleHeroTag,
            trailingOpticalInset: showAction ? 0 : leadingOpticalOffset,
          ),
        ),
        if (showAction) ...[
          const SizedBox(width: _gap),
          MoyueGlassIconButton(
            key: actionKey,
            icon: Icon(actionIcon, size: actionIconSize, color: actionColor),
            semanticLabel: actionLabel ?? '',
            onPressed: onAction,
            useOwnLayer: useOwnLayer,
            settings: moyueGlassSettings(context),
            size: _buttonSize,
            foregroundColor: trailingColor,
          ),
        ],
      ],
    );
    if (!shareBackdrop || !useOwnLayer) return row;
    return GlassBackdropGroup.hoisted(
      enabled: MoyueFloatingGlassMotion.canShareBackdropOf(context),
      backdrop: const SizedBox.shrink(),
      overlay: row,
    );
  }
}
