import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:moyue_application/widgets/moyue_floating_glass_motion.dart';
import 'package:moyue_application/widgets/moyue_glass_title_pill.dart';

class FloatingDocumentHeader extends StatelessWidget {
  const FloatingDocumentHeader({
    required this.title,
    required this.onBack,
    required this.actionIcon,
    required this.actionLabel,
    required this.onAction,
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

  final String title;
  final VoidCallback onBack;
  final IconData actionIcon;
  final String actionLabel;
  final VoidCallback? onAction;
  final Color? actionColor;
  final VoidCallback? onTitleTap;
  final bool useOwnLayer;
  final bool shareBackdrop;
  final Color? foregroundColor;
  final Color? leadingForegroundColor;
  final Color? titleForegroundColor;
  final Color? actionForegroundColor;
  final Object? titleHeroTag;

  @override
  Widget build(BuildContext context) {
    final leadingColor = leadingForegroundColor ?? foregroundColor;
    final titleColor = titleForegroundColor ?? foregroundColor;
    final trailingColor = actionForegroundColor ?? foregroundColor;
    final row = Row(
      children: [
        MoyueGlassIconButton(
          onPressed: onBack,
          icon: const Icon(Icons.chevron_left_rounded, size: 22),
          semanticLabel: context.l10n.back,
          size: 44,
          useOwnLayer: useOwnLayer,
          settings: moyueGlassSettings(context),
          foregroundColor: leadingColor,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: MoyueGlassTitlePill(
            title: title,
            onTap: onTitleTap,
            semanticLabel: context.l10n.renameFolder,
            useOwnLayer: useOwnLayer,
            foregroundColor: titleColor,
            heroTag: titleHeroTag,
          ),
        ),
        const SizedBox(width: 8),
        MoyueGlassIconButton(
          icon: Icon(actionIcon, color: actionColor),
          semanticLabel: actionLabel,
          onPressed: onAction,
          useOwnLayer: useOwnLayer,
          settings: moyueGlassSettings(context),
          size: 44,
          foregroundColor: trailingColor,
        ),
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
