import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/moyue_code_theme_registry.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_markdown_theme_registry.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/display/moyue_responsive.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/widgets/moyue_glass_slider.dart';
import 'package:moyue_application/widgets/moyue_glass_strip.dart';
import 'package:moyue_application/widgets/moyue_switch.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:moyue_application/widgets/moyue_wheel_sheet.dart';
import 'package:moyue_application/widgets/moyue_alert_dialog.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/features/settings/app_update_prompt.dart';
import 'package:moyue_application/features/settings/network_policy_page.dart';
import 'package:moyue_application/features/settings/open_source_licenses_page.dart';
import 'package:moyue_application/features/settings/open_source_projects.dart';
import 'package:moyue_application/services/app_restart_service.dart';
import 'package:moyue_application/services/app_storage_maintenance_service.dart';
import 'package:moyue_application/services/app_version_service.dart';
import 'package:moyue_application/services/debug_service.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/widgets/floating_page_shell.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';
import 'package:moyue_application/widgets/moyue_create_menu.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';
import 'package:moyue_application/widgets/section_label.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({this.updatePrompt, super.key});

  final AppUpdatePrompt? updatePrompt;

  @override
  State<SettingsPage> createState() => SettingsPageState();
}

class SettingsPageState extends State<SettingsPage> {
  bool get _isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  int _selectedCategoryIndex = 0;
  static const _fontScales = <double>[0.85, 0.95, 1.0, 1.1, 1.2, 1.3, 1.4];
  static const _customColors = <int>[
    0xFFC3C6B8,
    0xFF8190A8,
    0xFF98859F,
    0xFFB18472,
    0xFF789990,
  ];

  AnimationStyle get _sheetAnimationStyle => moyueSheetAnimationStyle(context);

  Future<void> showAbout() async {
    final version = AppVersionService.readBuildVersion();
    final updatePrompt = widget.updatePrompt;
    final checkForUpdates = await showMoyueModalSheet<bool>(
      context: context,
      sheetAnimationStyle: _sheetAnimationStyle,
      builder: (sheetContext) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.78,
        ),
        child: SingleChildScrollView(
          child: _AboutSheet(
            version: version,
            showUpdateCheck: updatePrompt != null,
          ),
        ),
      ),
    );
    if (checkForUpdates == true && mounted && updatePrompt != null) {
      await updatePrompt.showManualCheck(context);
    }
  }

  Future<void> _showSettingDetail({
    required WidgetBuilder contentBuilder,
    Listenable? listenable,
  }) => showMoyueModalSheet<void>(
    context: context,
    sheetAnimationStyle: _sheetAnimationStyle,
    builder: (sheetContext) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.78,
      ),
      child: SingleChildScrollView(
        child: listenable == null
            ? Builder(builder: contentBuilder)
            : ListenableBuilder(
                listenable: listenable,
                builder: (context, _) => contentBuilder(context),
              ),
      ),
    ),
  );

  Future<void> _showSwitchDetail({
    required Listenable listenable,
    required IconData icon,
    required String title,
    required String description,
    required bool Function() value,
    required ValueChanged<bool>? onChanged,
    Widget Function(BuildContext context, bool current)? previewBuilder,
  }) => _showSettingDetail(
    listenable: listenable,
    contentBuilder: (context) {
      final current = value();
      final switchRow = Row(
        children: [
          Expanded(
            child: Text(title, style: Theme.of(context).textTheme.titleSmall),
          ),
          MoyueSwitch(
            touchAreaKey: ValueKey('$title-detail-switch-touch-area'),
            value: current,
            onChanged: onChanged,
            semanticLabel: title,
          ),
        ],
      );
      return _SettingDetailSheet(
        key: ValueKey('$title-setting-detail'),
        icon: icon,
        title: title,
        description: description,
        control: previewBuilder == null
            ? switchRow
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  previewBuilder(context, current),
                  const SizedBox(height: 14),
                  switchRow,
                ],
              ),
      );
    },
  );

  Future<void> _showInkManagedDetail({
    required IconData icon,
    required String title,
  }) => _showSettingDetail(
    contentBuilder: (context) => _SettingDetailSheet(
      icon: icon,
      title: title,
      description: context.l10n.managedByInkModeDescription,
    ),
  );

  Future<void> _requestInkModeChange(
    DisplayModeController display,
    bool enabled,
  ) async {
    final l10n = context.l10n;
    final mode = enabled ? ReadingDisplayMode.ink : ReadingDisplayMode.paper;
    if (_isIOS && mode == display.mode) {
      // Reverting a pending choice leaves the current rendering unchanged.
      await _saveIOSMode(display, mode);
      return;
    }
    final confirmed = await showMoyueDialog<bool>(
      context: context,
      builder: (dialogContext) => moyueAlertDialog(
        icon: const Icon(Icons.water_drop_outlined),
        title: Text(dialogContext.l10n.restartRequired),
        content: Text(
          _isIOS
              ? dialogContext.l10n.iosInkModeRestartDescription
              : dialogContext.l10n.inkModeRestartDescription,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(dialogContext.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(
              _isIOS
                  ? dialogContext.l10n.save
                  : dialogContext.l10n.applyAndRestart,
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (_isIOS) {
      await _saveIOSMode(display, mode);
      return;
    }
    // 墨模式需要重启生效：这里只落盘偏好并重启，绝不在运行时热切换
    // ——热切换会让主题、玻璃质量域与纸纹在同一帧内重建，与新引擎
    // 的启动争抢资源导致卡死。重启失败时提示用户手动重启。
    await display.saveModePreference(mode);
    final restarted = await AppRestartService.restart();
    if (!restarted && mounted) {
      await _showStorageResult(
        succeeded: true,
        message: l10n.inkModeSavedRestartManually,
      );
    }
  }

  Future<void> _saveIOSMode(
    DisplayModeController display,
    ReadingDisplayMode mode,
  ) async {
    try {
      await display.saveModePreference(mode);
    } on Object {
      if (!mounted) return;
      await _showStorageResult(
        succeeded: false,
        message: context.l10n.storageOperationFailed,
      );
    }
  }

  Future<T?> _showPicker<T>({
    required WidgetBuilder builder,
    bool isScrollControlled = true,
  }) => showMoyueModalSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    sheetAnimationStyle: _sheetAnimationStyle,
    builder: builder,
  );

  Future<void> _chooseFontSize(DisplayModeController display) async {
    final l10n = context.l10n;
    final initialIndex = nearestOptionIndex(_fontScales, display.appFontScale);
    final selected = await _showPicker<double>(
      builder: (sheetContext) => MoyueWheelSheet<double>(
        title: l10n.softwareFontSize,
        wheelKey: const ValueKey('app-font-size-wheel'),
        initialIndex: initialIndex,
        options: [
          for (final scale in _fontScales)
            (
              value: scale,
              title: '${(scale * 100).round()}%',
              description: _isIOS
                  ? l10n.iosFontSizeDescription((scale * 100).round())
                  : l10n.fontSizeDescription((scale * 100).round()),
            ),
        ],
      ),
    );
    if (selected == null || selected == display.appFontScale || !mounted) {
      return;
    }
    if (_isIOS) {
      // The app-level MediaQuery already listens to this preference.
      await display.setAppFontScale(selected);
      return;
    }
    final confirmed = await showMoyueDialog<bool>(
      context: context,
      builder: (dialogContext) => moyueAlertDialog(
        title: Text(dialogContext.l10n.restartRequired),
        content: Text(dialogContext.l10n.restartRequiredDescription),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(dialogContext.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(dialogContext.l10n.applyAndRestart),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await display.setAppFontScale(selected);
    final restarted = await AppRestartService.restart();
    if (!restarted && mounted) {
      showMoyueSnackBar(context, l10n.fontSavedRestartManually);
    }
  }

  Future<void> _chooseThemePreference(DisplayModeController display) async {
    final l10n = context.l10n;
    final selected = await _showPicker<MoyueThemePreference>(
      builder: (sheetContext) => _OptionPickerSheet<MoyueThemePreference>(
        title: l10n.nightMode,
        selected: display.themePreference,
        options: [
          _PickerOption(
            value: MoyueThemePreference.system,
            icon: Icons.brightness_auto_rounded,
            title: l10n.followSystem,
            subtitle: l10n.followSystemThemeDescription,
          ),
          _PickerOption(
            value: MoyueThemePreference.light,
            icon: Icons.light_mode_outlined,
            title: l10n.lightMode,
            subtitle: l10n.lightModeDescription,
          ),
          _PickerOption(
            value: MoyueThemePreference.dark,
            icon: Icons.dark_mode_outlined,
            title: l10n.darkMode,
            subtitle: l10n.darkModeDescription,
          ),
        ],
      ),
    );
    if (selected != null) display.setThemePreference(selected);
  }

  Future<void> _chooseLocalePreference(DisplayModeController display) async {
    final l10n = context.l10n;
    final selected = await _showPicker<MoyueLocalePreference>(
      builder: (sheetContext) => _OptionPickerSheet<MoyueLocalePreference>(
        title: l10n.language,
        selected: display.localePreference,
        options: [
          _PickerOption(
            value: MoyueLocalePreference.system,
            icon: Icons.language_rounded,
            title: l10n.followSystem,
            subtitle: l10n.systemPreferredLanguage,
          ),
          _PickerOption(
            value: MoyueLocalePreference.chinese,
            icon: Icons.translate_rounded,
            title: l10n.chinese,
            subtitle: l10n.simplifiedChinese,
          ),
          _PickerOption(
            value: MoyueLocalePreference.english,
            icon: Icons.translate_rounded,
            title: l10n.english,
            subtitle: l10n.english,
          ),
        ],
      ),
    );
    if (selected != null) display.setLocalePreference(selected);
  }

  Future<void> _chooseImageCompression(DisplayModeController display) async {
    final l10n = context.l10n;
    final selected = await _showPicker<MoyueImageCompressionPreset>(
      isScrollControlled: true,
      builder: (sheetContext) => _OptionPickerSheet<MoyueImageCompressionPreset>(
        title: l10n.imageCompression,
        selected: display.imageCompressionPreset,
        options: [
          _PickerOption(
            value: MoyueImageCompressionPreset.original,
            icon: Icons.photo_size_select_actual_outlined,
            title: l10n.imageCompressionOriginal,
            subtitle: l10n.imageCompressionOriginalDescription,
          ),
          _PickerOption(
            value: MoyueImageCompressionPreset.high,
            icon: Icons.hd_outlined,
            title: l10n.imageCompressionHigh,
            subtitle: l10n.imageCompressionHighDescription,
          ),
          _PickerOption(
            value: MoyueImageCompressionPreset.balanced,
            icon: Icons.compress_rounded,
            title: l10n.imageCompressionBalanced,
            subtitle: l10n.imageCompressionBalancedDescription,
          ),
          _PickerOption(
            value: MoyueImageCompressionPreset.compact,
            icon: Icons.photo_size_select_large_outlined,
            title: l10n.imageCompressionCompact,
            subtitle: l10n.imageCompressionCompactDescription,
          ),
        ],
      ),
    );
    if (selected != null) display.setImageCompressionPreset(selected);
  }

  Future<void> _chooseFontFamily(DisplayModeController display) async {
    final l10n = context.l10n;
    final selected = await _showPicker<MoyueFontFamily>(
      builder: (sheetContext) => _OptionPickerSheet<MoyueFontFamily>(
        title: l10n.sansSerifFont,
        selected: display.appFontFamily,
        options: [
          _PickerOption(
            value: MoyueFontFamily.system,
            icon: Icons.smartphone_rounded,
            title: l10n.systemSans,
            subtitle: l10n.systemFontDescription,
          ),
          _PickerOption(
            value: MoyueFontFamily.claude,
            icon: Icons.menu_book_rounded,
            title: l10n.claudeStyleSans,
            subtitle: l10n.serifFontDescription,
          ),
          _PickerOption(
            value: MoyueFontFamily.rounded,
            icon: Icons.rounded_corner_rounded,
            title: l10n.roundedSans,
            subtitle: l10n.roundedFontDescription,
          ),
        ],
      ),
    );
    if (selected != null) display.setAppFontFamily(selected);
  }

  Future<void> _chooseEditorMode(DisplayModeController display) async {
    final l = context.l10n;
    final selected = await _showPicker<MarkdownEditorMode>(
      builder: (_) => _OptionPickerSheet<MarkdownEditorMode>(
        title: l.editorMode,
        selected: display.markdownEditorMode,
        options: [
          _PickerOption(
            value: MarkdownEditorMode.live,
            icon: Icons.edit_note,
            title: l.liveWriting,
            subtitle: l.liveWritingDetail,
          ),
          _PickerOption(
            value: MarkdownEditorMode.source,
            icon: Icons.code,
            title: l.sourceWriting,
            subtitle: l.sourceWritingDetail,
          ),
        ],
      ),
    );
    if (selected != null) display.setMarkdownEditorMode(selected);
  }

  Future<void> _chooseReaderTheme(
    DisplayModeController display, {
    required bool code,
  }) async {
    final l10n = context.l10n;
    final current = code ? display.codeThemeId : display.markdownThemeId;
    final selected = await _showPicker<String>(
      builder: (context) {
        final options = <WheelOption<String>>[
          if (code)
            for (final theme in MoyueCodeThemeRegistry.themes)
              (
                value: theme.id,
                title: theme.label(context),
                description: theme.description(context),
              )
          else
            for (final theme in MoyueMarkdownThemeRegistry.themes)
              (
                value: theme.id,
                title: theme.label(context),
                description: theme.description(context),
              ),
        ];
        return MoyueWheelSheet<String>(
          title: code ? l10n.codeBlockAppearance : l10n.markdownRenderingStyle,
          wheelKey: ValueKey(
            code ? 'code-highlight-theme-wheel' : 'markdown-theme-wheel',
          ),
          initialIndex: options.indexWhere((option) => option.value == current),
          options: options,
        );
      },
    );
    if (selected == null) return;
    if (code) {
      display.setCodeThemeId(selected);
    } else {
      display.setMarkdownThemeId(selected);
    }
  }

  Future<void> _showLiquidGlassSheet(DisplayModeController display) =>
      _showSettingDetail(
        listenable: Listenable.merge([display, display.glassOpacityChanges]),
        contentBuilder: (context) => _LiquidGlassSheet(
          key: const ValueKey('liquid-glass-sheet'),
          display: display,
        ),
      );

  Future<void> _showPaperAppearanceSheet(DisplayModeController display) =>
      _showSettingDetail(
        listenable: display.paperAppearanceChanges,
        contentBuilder: (context) => _PaperAppearanceSheet(
          key: const ValueKey('paper-appearance-sheet'),
          display: display,
        ),
      );

  Future<void> _showColorSettings(DisplayModeController display) =>
      _showSettingDetail(
        listenable: display,
        contentBuilder: (context) {
          final l10n = context.l10n;
          final systemAvailable = display.dynamicColorSupported;
          return _SettingDetailSheet(
            key: const ValueKey('应用配色-setting-detail'),
            icon: Icons.palette_outlined,
            title: l10n.appColors,
            description: _isIOS
                ? l10n.iosAppColorsDescription
                : l10n.appColorsDescription,
            control: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!_isIOS) ...[
                  Row(
                    children: [
                      Expanded(child: Text(l10n.useSystemMonet)),
                      MoyueSwitch(
                        touchAreaKey: const ValueKey(
                          'dynamic-color-switch-touch-area',
                        ),
                        value: display.useDynamicColor && systemAvailable,
                        onChanged: systemAvailable
                            ? display.setUseDynamicColor
                            : null,
                        semanticLabel: l10n.monetColors,
                      ),
                    ],
                  ),
                  if (!systemAvailable)
                    Text(
                      l10n.monetUnavailable,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  const SizedBox(height: 8),
                ],
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final value in _customColors)
                      _ColorChoice(
                        color: Color(value),
                        selected:
                            !display.useDynamicColor &&
                            display.customSeedArgb == value,
                        onTap: () => display.setCustomSeedArgb(value),
                      ),
                    _CustomColorButton(
                      color: Color(display.customSeedArgb),
                      onTap: () => _chooseCustomColor(display),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      );

  Future<void> _chooseCustomColor(DisplayModeController display) async {
    final selected = await showMoyueDialog<int>(
      context: context,
      builder: (context) =>
          _ColorWheelDialog(initialArgb: display.customSeedArgb),
    );
    if (selected != null) display.setCustomSeedArgb(selected);
  }

  Future<bool> _confirmDangerousAction({
    required String title,
    required String message,
    required String actionLabel,
  }) async =>
      await showMoyueDialog<bool>(
        context: context,
        builder: (dialogContext) {
          final colors = Theme.of(dialogContext).colorScheme;
          return moyueAlertDialog(
            icon: Icon(Icons.warning_amber_rounded, color: colors.error),
            title: Text(title, textAlign: TextAlign.center),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(dialogContext.l10n.cancel),
              ),
              FilledButton(
                style: moyueDestructiveButtonStyle(dialogContext),
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(actionLabel),
              ),
            ],
          );
        },
      ) ??
      false;

  Future<void> _clearCache() async {
    final l10n = context.l10n;
    final confirmed = await _confirmDangerousAction(
      title: l10n.clearCacheQuestion,
      message: _isIOS ? l10n.iosClearCacheWarning : l10n.clearCacheWarning,
      actionLabel: l10n.clearCache,
    );
    if (!confirmed || !mounted) return;
    final cleared = await AppStorageMaintenanceService.clearCache();
    if (!_isIOS) {
      unawaited(
        MoyueStorageService.instance.sweepOrphanBlobs().catchError((_) => 0),
      );
    }
    if (!mounted) return;
    await _showStorageResult(
      succeeded: cleared,
      message: cleared ? l10n.cacheCleared : l10n.storageOperationFailed,
    );
  }

  Future<void> _clearApplicationData() async {
    final l10n = context.l10n;
    final confirmed = await _confirmDangerousAction(
      title: l10n.clearApplicationDataQuestion,
      message: l10n.clearApplicationDataWarning,
      actionLabel: l10n.clearApplicationData,
    );
    if (!confirmed || !mounted) return;
    final started = await AppStorageMaintenanceService.clearApplicationData();
    if (!started && mounted) {
      await _showStorageResult(
        succeeded: false,
        message: l10n.storageOperationFailed,
      );
    }
  }

  Future<void> _showStorageResult({
    required bool succeeded,
    required String message,
  }) => showMoyueDialog<void>(
    context: context,
    builder: (dialogContext) {
      final colors = Theme.of(dialogContext).colorScheme;
      return moyueAlertDialog(
        icon: Icon(
          succeeded ? Icons.check_circle_outline_rounded : Icons.error_outline,
          color: succeeded ? colors.primary : colors.error,
        ),
        content: Text(message, textAlign: TextAlign.center),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(dialogContext.l10n.gotIt),
          ),
        ],
      );
    },
  );

  String _themePreferenceLabel(
    BuildContext context,
    MoyueThemePreference value,
  ) => switch (value) {
    MoyueThemePreference.system => context.l10n.followSystem,
    MoyueThemePreference.light => context.l10n.lightMode,
    MoyueThemePreference.dark => context.l10n.darkMode,
  };

  String _localePreferenceLabel(
    BuildContext context,
    MoyueLocalePreference value,
  ) => switch (value) {
    MoyueLocalePreference.system => context.l10n.followSystem,
    MoyueLocalePreference.chinese => context.l10n.chinese,
    MoyueLocalePreference.english => context.l10n.english,
  };

  String _imageCompressionLabel(
    BuildContext context,
    MoyueImageCompressionPreset value,
  ) => switch (value) {
    MoyueImageCompressionPreset.original =>
      context.l10n.imageCompressionOriginal,
    MoyueImageCompressionPreset.high => context.l10n.imageCompressionHigh,
    MoyueImageCompressionPreset.balanced =>
      context.l10n.imageCompressionBalanced,
    MoyueImageCompressionPreset.compact => context.l10n.imageCompressionCompact,
  };

  String _paperStyleLabel(BuildContext context, MoyuePaperStyle value) =>
      switch (value) {
        MoyuePaperStyle.daolin => context.l10n.paperStyleDaolin,
        MoyuePaperStyle.cotton => context.l10n.paperStyleCotton,
        MoyuePaperStyle.xuan => context.l10n.paperStyleXuan,
      };

  String _fontFamilyLabel(BuildContext context, MoyueFontFamily value) =>
      switch (value) {
        MoyueFontFamily.system => context.l10n.systemSans,
        MoyueFontFamily.claude => context.l10n.claudeStyleSans,
        MoyueFontFamily.rounded => context.l10n.roundedSans,
        MoyueFontFamily.ink => context.l10n.inkTypeface,
      };

  String _markdownThemeLabel(BuildContext context, String id) =>
      MoyueMarkdownThemeRegistry.resolve(id).label(context);

  String _codeThemeLabel(BuildContext context, String id) =>
      MoyueCodeThemeRegistry.resolve(id).label(context);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    final display = DisplayPreferencesScope.of(context);
    final debug = DebugService.instance;
    final inkMode = display.isInkMode;
    final layout = MoyueLayoutMetrics.of(context);
    final shellMetrics = MoyueShellDockMetrics.maybeOf(context);
    final bottomClearance = MoyueShellDockMetrics.bottomClearanceOf(
      context,
      fallback: 120.0,
    );
    final availableWidth = math.max(
      1.0,
      layout.width - (shellMetrics?.horizontalInset ?? 0.0),
    );

    return ListenableBuilder(
      listenable: debug,
      builder: (context, _) {
        final sections = <({IconData icon, String title, Widget card})>[
          (
            icon: Icons.palette_outlined,
            title: l10n.displaySection,
            card: _SettingsCard(
              children: [
                _SettingSummaryTile(
                  icon: Icons.dark_mode_outlined,
                  title: l10n.nightMode,
                  status: _themePreferenceLabel(
                    context,
                    display.themePreference,
                  ),
                  onTap: () => _chooseThemePreference(display),
                ),
                const Divider(indent: 56),
                _SettingSummaryTile(
                  icon: Icons.palette_outlined,
                  title: l10n.appColors,
                  status: display.isInkMode
                      ? l10n.inkPaperPalette
                      : display.useDynamicColor &&
                            display.dynamicColorSupported
                      ? l10n.monetColors
                      : l10n.customColor,
                  managed: display.isInkMode,
                  onTap: () => display.isInkMode
                      ? _showInkManagedDetail(
                          icon: Icons.palette_outlined,
                          title: l10n.appColors,
                        )
                      : _showColorSettings(display),
                ),
                const Divider(indent: 56),
                _SettingSummaryTile(
                  icon: Icons.opacity_rounded,
                  title: l10n.liquidGlass,
                  status: display.isInkMode
                      ? l10n.managedByInkMode
                      : l10n.liquidGlassDescription,
                  managed: display.isInkMode,
                  onTap: () => display.isInkMode
                      ? _showInkManagedDetail(
                          icon: Icons.opacity_rounded,
                          title: l10n.liquidGlass,
                        )
                      : _showLiquidGlassSheet(display),
                ),
                const Divider(indent: 56),
                ValueListenableBuilder<MoyuePaperAppearance>(
                  valueListenable: display.paperAppearanceChanges,
                  builder: (context, appearance, _) => _SettingSummaryTile(
                    icon: Icons.texture_rounded,
                    title: l10n.paperAppearance,
                    status: display.isInkMode
                        ? l10n.managedByInkMode
                        : '${_paperStyleLabel(context, appearance.style)} ${(appearance.strength * 100).round()}%',
                    managed: display.isInkMode,
                    onTap: () => display.isInkMode
                        ? _showInkManagedDetail(
                            icon: Icons.texture_rounded,
                            title: l10n.paperAppearance,
                          )
                        : _showPaperAppearanceSheet(display),
                  ),
                ),
                const Divider(indent: 56),
                ValueListenableBuilder<ReadingDisplayMode?>(
                  valueListenable: display.savedMode,
                  builder: (context, saved, _) => _SettingSwitchTile(
                    value: (saved ?? display.mode) == ReadingDisplayMode.ink,
                    onChanged: (value) => _requestInkModeChange(display, value),
                    icon: Icons.water_drop_outlined,
                    title: l10n.inkMode,
                    subtitle: saved != null && saved != display.mode
                        ? l10n.iosInkModePending
                        : l10n.inkModeShort,
                    onDetails: () => _showSwitchDetail(
                      listenable: Listenable.merge([display, display.savedMode]),
                      icon: Icons.water_drop_outlined,
                      title: l10n.inkMode,
                      description: l10n.inkModeDescription,
                      value: () => (display.savedMode.value ?? display.mode) ==
                          ReadingDisplayMode.ink,
                      onChanged: (value) => _requestInkModeChange(display, value),
                    ),
                  ),
                ),
              ],
            ),
          ),
          (
            icon: Icons.text_fields_rounded,
            title: l10n.typographySection,
            card: _SettingsCard(
              children: [
                _SettingSummaryTile(
                  icon: Icons.font_download_outlined,
                  title: l10n.sansSerifFont,
                  status: display.isInkMode
                      ? l10n.inkTypeface
                      : _fontFamilyLabel(context, display.appFontFamily),
                  managed: display.isInkMode,
                  onTap: () => display.isInkMode
                      ? _showInkManagedDetail(
                          icon: Icons.font_download_outlined,
                          title: l10n.sansSerifFont,
                        )
                      : _chooseFontFamily(display),
                ),
                const Divider(indent: 56),
                _SettingSummaryTile(
                  icon: Icons.text_fields_rounded,
                  title: l10n.softwareFontSize,
                  status: display.isInkMode
                      ? l10n.managedByInkMode
                      : '${(display.appFontScale * 100).round()}%',
                  managed: display.isInkMode,
                  onTap: () => display.isInkMode
                      ? _showInkManagedDetail(
                          icon: Icons.text_fields_rounded,
                          title: l10n.softwareFontSize,
                        )
                      : _chooseFontSize(display),
                ),
              ],
            ),
          ),
          (
            icon: Icons.auto_stories_rounded,
            title: l10n.readingSection,
            card: _SettingsCard(
              children: [
                _SettingSummaryTile(
                  icon: Icons.auto_stories_rounded,
                  title: l10n.markdownRenderingStyle,
                  status: display.isInkMode
                      ? l10n.inkReaderStyle
                      : _markdownThemeLabel(context, display.markdownThemeId),
                  managed: display.isInkMode,
                  onTap: () => display.isInkMode
                      ? _showInkManagedDetail(
                          icon: Icons.auto_stories_rounded,
                          title: l10n.markdownRenderingStyle,
                        )
                      : _chooseReaderTheme(display, code: false),
                ),
                const Divider(indent: 56),
                _SettingSummaryTile(
                  icon: Icons.code_rounded,
                  title: l10n.codeBlockAppearance,
                  status: display.isInkMode
                      ? l10n.inkReaderStyle
                      : _codeThemeLabel(context, display.codeThemeId),
                  managed: display.isInkMode,
                  onTap: () => display.isInkMode
                      ? _showInkManagedDetail(
                          icon: Icons.code_rounded,
                          title: l10n.codeBlockAppearance,
                        )
                      : _chooseReaderTheme(display, code: true),
                ),
                const Divider(indent: 56),
                _SettingSummaryTile(
                  icon: Icons.edit_note_rounded,
                  title: l10n.editorMode,
                  status:
                      display.markdownEditorMode == MarkdownEditorMode.live
                      ? l10n.liveWriting
                      : l10n.sourceWriting,
                  onTap: () => _chooseEditorMode(display),
                ),
                const Divider(indent: 56),
                _SettingSwitchTile(
                  value: display.htmlWebViewEnabled,
                  onChanged: display.setHtmlWebViewEnabled,
                  icon: Icons.language_rounded,
                  title: l10n.webReader,
                  subtitle: l10n.webReaderShort,
                  onDetails: () => _showSwitchDetail(
                    listenable: display,
                    icon: Icons.language_rounded,
                    title: l10n.webReader,
                    description: l10n.webReaderDescription,
                    value: () => display.htmlWebViewEnabled,
                    onChanged: display.setHtmlWebViewEnabled,
                  ),
                ),
              ],
            ),
          ),
          (
            icon: Icons.tune_rounded,
            title: l10n.generalSection,
            card: _SettingsCard(
              children: [
                _SettingSummaryTile(
                  icon: Icons.translate_rounded,
                  title: l10n.language,
                  status: _localePreferenceLabel(
                    context,
                    display.localePreference,
                  ),
                  onTap: () => _chooseLocalePreference(display),
                ),
                const Divider(indent: 56),
                _SettingSwitchTile(
                  value: display.leftHandedMode,
                  onChanged: display.setLeftHandedMode,
                  icon: Icons.front_hand_outlined,
                  title: l10n.leftHandedMode,
                  subtitle: l10n.leftHandedModeShort,
                  onDetails: () => _showSwitchDetail(
                    listenable: display,
                    icon: Icons.front_hand_outlined,
                    title: l10n.leftHandedMode,
                    description: l10n.leftHandedModeDescription,
                    value: () => display.leftHandedMode,
                    onChanged: display.setLeftHandedMode,
                    previewBuilder: (context, enabled) =>
                        _LeftHandedLayoutPreview(leftHanded: enabled),
                  ),
                ),
                const Divider(indent: 56),
                // 墨模式开启时由墨模式接管：强制减少动态效果。
                if (display.isInkMode)
                  _SettingSummaryTile(
                    icon: Icons.motion_photos_off_outlined,
                    title: l10n.reduceMotion,
                    status: l10n.managedByInkMode,
                    managed: true,
                    onTap: () => _showInkManagedDetail(
                      icon: Icons.motion_photos_off_outlined,
                      title: l10n.reduceMotion,
                    ),
                  )
                else
                  _SettingSwitchTile(
                    value: display.reduceMotion,
                    onChanged: display.setReduceMotion,
                    icon: Icons.motion_photos_off_outlined,
                    title: l10n.reduceMotion,
                    subtitle: l10n.reduceMotionShort,
                    onDetails: () => _showSwitchDetail(
                      listenable: display,
                      icon: Icons.motion_photos_off_outlined,
                      title: l10n.reduceMotion,
                      description: l10n.reduceMotionDescription,
                      value: () => display.reduceMotion,
                      onChanged: display.setReduceMotion,
                    ),
                  ),
              ],
            ),
          ),
          (
            icon: Icons.storage_outlined,
            title: l10n.storageSection,
            card: _SettingsCard(
              children: [
                _SettingSummaryTile(
                  icon: Icons.compress_rounded,
                  title: l10n.imageCompression,
                  status: _imageCompressionLabel(
                    context,
                    display.imageCompressionPreset,
                  ),
                  onTap: () => _chooseImageCompression(display),
                ),
                const Divider(indent: 56),
                _SettingSwitchTile(
                  value: display.saveRssImagesLocally,
                  onChanged: display.setSaveRssImagesLocally,
                  icon: Icons.image_outlined,
                  title: l10n.rssSaveImagesLocally,
                  subtitle: l10n.rssSaveImagesLocallyShort,
                  onDetails: () => _showSwitchDetail(
                    listenable: display,
                    icon: Icons.image_outlined,
                    title: l10n.rssSaveImagesLocally,
                    description: l10n.rssSaveImagesLocallyDescription,
                    value: () => display.saveRssImagesLocally,
                    onChanged: display.setSaveRssImagesLocally,
                  ),
                ),
                const Divider(indent: 56),
                _SettingSummaryTile(
                  icon: Icons.cleaning_services_outlined,
                  title: l10n.clearCache,
                  status: l10n.clearCacheSummary,
                  onTap: _clearCache,
                ),
                if (!_isIOS) ...[
                  const Divider(indent: 56),
                  _DangerSettingTile(
                    title: l10n.clearApplicationData,
                    status: l10n.clearApplicationDataSummary,
                    onTap: _clearApplicationData,
                  ),
                ],
              ],
            ),
          ),
          if (debug.enabled)
            (
              icon: Icons.bug_report_outlined,
              title: l10n.debugSection,
              card: _SettingsCard(
                children: [
                  _SettingSwitchTile(
                    value: debug.fpsBadgeVisible,
                    onChanged: (value) => debug.fpsBadgeVisible = value,
                    icon: Icons.speed_rounded,
                    title: l10n.fpsDisplay,
                    subtitle: l10n.fpsDisplayShort,
                  ),
                ],
              ),
            ),
        ];

        final rootInset = MoyueLayoutMetrics.centeredHorizontalInset(
          viewportWidth: availableWidth,
          maxWidth: layout.rootTabMaxWidth,
          minInset: 16.0,
        );

        if (layout.supportsDualPane) {
          final activeIdx = _selectedCategoryIndex.clamp(
            0,
            sections.length - 1,
          );
          final active = sections[activeIdx];
          final topInset = MediaQuery.paddingOf(context).top;
          final dualOuterInset = layout.hasVerticalHinge
              ? 0.0
              : math.max(0.0, rootInset - 16.0);
          return FloatingPageShell(
            showSearch: false,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: dualOuterInset),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 232,
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(
                        16,
                        topInset + 20,
                        12,
                        bottomClearance,
                      ),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 0, 12, 16),
                          child: Text(
                            l10n.settingsTitle,
                            style: theme.textTheme.headlineLarge,
                          ),
                        ),
                        for (var i = 0; i < sections.length; i++)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Material(
                              color: i == activeIdx
                                  ? (inkMode
                                        ? colors.onSurface
                                        : colors.primary.withValues(
                                            alpha: 0.14,
                                          ))
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(
                                inkMode ? 4 : 14,
                              ),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(
                                  inkMode ? 4 : 14,
                                ),
                                onTap: () =>
                                    setState(() => _selectedCategoryIndex = i),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 11,
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        sections[i].icon,
                                        size: 19,
                                        color: i == activeIdx
                                            ? (inkMode
                                                  ? colors.surface
                                                  : colors.primary)
                                            : colors.onSurfaceVariant,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          sections[i].title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.titleSmall
                                              ?.copyWith(
                                                fontWeight: i == activeIdx
                                                    ? FontWeight.w700
                                                    : FontWeight.w500,
                                                color: i == activeIdx
                                                    ? (inkMode
                                                          ? colors.surface
                                                          : colors.onSurface)
                                                    : colors.onSurfaceVariant,
                                              ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (layout.hasVerticalHinge)
                    SizedBox(width: layout.centerSeamGap)
                  else
                    VerticalDivider(
                      width: 1,
                      thickness: 0.8,
                      color: colors.outlineVariant.withValues(alpha: 0.65),
                    ),
                  Expanded(
                    child: CustomScrollView(
                      key: ValueKey('settings-pane-$activeIdx'),
                      slivers: [
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            12,
                            topInset + 16,
                            0,
                            bottomClearance,
                          ),
                          sliver: SliverToBoxAdapter(
                            child: Align(
                              alignment: Alignment.topLeft,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 640,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    SectionLabel(active.title),
                                    active.card,
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        final extraHorizontal = math.max(0.0, rootInset - 18.0);

        return FloatingPageShell(
          showSearch: false,
          child: CustomScrollView(
            key: const PageStorageKey('settings-scroll'),
            slivers: [
              SliverToBoxAdapter(
                child: FloatingPageTitle(
                  title: l10n.settingsTitle,
                  reserveActions: false,
                  horizontalInset: math.max(22.0, rootInset + 4.0),
                ),
              ),
              for (final section in sections) ...[
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: extraHorizontal),
                  sliver: SliverToBoxAdapter(child: SectionLabel(section.title)),
                ),
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: extraHorizontal),
                  sliver: SliverToBoxAdapter(child: section.card),
                ),
              ],
              SliverPadding(
                padding: EdgeInsets.only(bottom: bottomClearance),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _AboutSheet extends StatelessWidget {
  const _AboutSheet({required this.version, required this.showUpdateCheck});

  final Future<AppBuildVersion> version;
  final bool showUpdateCheck;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.appName,
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(l10n.aboutTagline),
          const SizedBox(height: 22),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.person_outline_rounded),
            title: Text(l10n.author),
            subtitle: const Text(moyueAuthor),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.info_outline_rounded),
            title: Text(l10n.version),
            subtitle: FutureBuilder<AppBuildVersion>(
              future: version,
              builder: (context, snapshot) {
                if (snapshot.data case final build?) {
                  return Text(
                    AppVersionService.formatVersion(
                      version: build.version,
                      internalVersion: build.internalVersion,
                    ),
                  );
                }
                if (snapshot.hasError) return Text(l10n.versionUnavailable);
                return Text(l10n.versionLoading);
              },
            ),
          ),
          if (showUpdateCheck)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.system_update_outlined),
              title: Text(l10n.checkForUpdates),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                if (ModalRoute.of(context)?.isCurrent == true) {
                  Navigator.of(context).pop(true);
                }
              },
            ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.public_outlined),
            title: Text(l10n.networkPolicy),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () {
              if (ModalRoute.of(context)?.isCurrent != true) return;
              Navigator.of(context).pushReplacement<void, bool>(
                moyuePageRoute<void>(
                  context: context,
                  builder: (_) => const NetworkPolicyPage(),
                ),
              );
            },
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.code_rounded),
            title: Text(l10n.openSourceLicenses),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () {
              if (ModalRoute.of(context)?.isCurrent != true) return;
              Navigator.of(context).pushReplacement<void, bool>(
                moyuePageRoute<void>(
                  context: context,
                  builder: (_) => OpenSourceLicensesPage(version: version),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _SettingDetailSheet extends StatelessWidget {
  const _SettingDetailSheet({
    required this.icon,
    required this.title,
    required this.description,
    this.control,
    super.key,
  });

  final IconData icon;
  final String title;
  final String description;
  final Widget? control;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 6, 22, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 22, color: colors.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(child: Text(title, style: theme.textTheme.titleLarge)),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            description,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
              height: 1.55,
            ),
          ),
          if (control != null) ...[
            const SizedBox(height: 18),
            const Divider(),
            const SizedBox(height: 12),
            control!,
          ],
        ],
      ),
    );
  }
}

class _PickerOption<T> {
  const _PickerOption({
    required this.value,
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final T value;
  final IconData icon;
  final String title;
  final String subtitle;
}

class _OptionPickerSheet<T> extends StatelessWidget {
  const _OptionPickerSheet({
    required this.title,
    required this.selected,
    required this.options,
  });

  final String title;
  final T selected;
  final List<_PickerOption<T>> options;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.76,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 2, 18, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
              child: Text(title, style: Theme.of(context).textTheme.titleLarge),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: options.length,
                itemBuilder: (context, index) {
                  final option = options[index];
                  final isSelected = option.value == selected;
                  return MoyueStaggeredFadeItem(
                    index: index,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: AnimatedContainer(
                        duration: moyueMotionDuration(
                          context,
                          const Duration(milliseconds: 180),
                        ),
                        curve: MoyueMotion.inPlaceCurve,
                        decoration: BoxDecoration(
                          color: isSelected
                              ? colors.secondaryContainer
                              : colors.surfaceContainer,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Material(
                          type: MaterialType.transparency,
                          borderRadius: BorderRadius.circular(18),
                          child: ListTile(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                            leading: Icon(option.icon),
                            title: Text(option.title),
                            subtitle: Text(option.subtitle),
                            trailing: isSelected
                                ? Icon(
                                    Icons.check_circle_rounded,
                                    color: colors.primary,
                                  )
                                : null,
                            onTap: () => Navigator.pop(context, option.value),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ColorChoice extends StatelessWidget {
  const _ColorChoice({
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: '#${color.toARGB32().toRadixString(16).substring(2).toUpperCase()}',
    child: InkResponse(
      onTap: onTap,
      radius: 28,
      child: AnimatedContainer(
        duration: moyueMotionDuration(
          context,
          const Duration(milliseconds: 160),
        ),
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color,
          border: Border.all(
            color: selected
                ? Theme.of(context).colorScheme.onSurface
                : Theme.of(context).colorScheme.outlineVariant,
            width: selected ? 3 : 1,
          ),
        ),
        child: selected
            ? Icon(
                Icons.check_rounded,
                color:
                    ThemeData.estimateBrightnessForColor(color) ==
                        Brightness.dark
                    ? Colors.white
                    : Colors.black,
              )
            : null,
      ),
    ),
  );
}

class _CustomColorButton extends StatelessWidget {
  const _CustomColorButton({required this.color, required this.onTap});

  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: context.l10n.customColor,
    child: InkResponse(
      onTap: onTap,
      radius: 28,
      child: Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: SweepGradient(
            colors: [
              color,
              const Color(0xFFEF5350),
              const Color(0xFFFFCA28),
              const Color(0xFF66BB6A),
              const Color(0xFF42A5F5),
              const Color(0xFFAB47BC),
              color,
            ],
          ),
          border: Border.all(color: Theme.of(context).colorScheme.outline),
        ),
        child: const Icon(Icons.edit_rounded, size: 18, color: Colors.white),
      ),
    ),
  );
}

class _ColorWheelDialog extends StatefulWidget {
  const _ColorWheelDialog({required this.initialArgb});

  final int initialArgb;

  @override
  State<_ColorWheelDialog> createState() => _ColorWheelDialogState();
}

class _ColorWheelDialogState extends State<_ColorWheelDialog> {
  late HSVColor _color;

  @override
  void initState() {
    super.initState();
    _color = HSVColor.fromColor(Color(widget.initialArgb));
  }

  void _updateWheel(Offset position, double size) {
    final center = Offset(size / 2, size / 2);
    final vector = position - center;
    final radius = size / 2;
    final saturation = (vector.distance / radius).clamp(0.0, 1.0);
    final radians = math.atan2(vector.dy, vector.dx);
    final hue = (radians * 180 / math.pi + 360) % 360;
    setState(() => _color = _color.withHue(hue).withSaturation(saturation));
  }

  @override
  Widget build(BuildContext context) => moyueAlertDialog(
    title: Text(context.l10n.customAppColor),
    content: SizedBox(
      width: 292,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final size = math.min(constraints.maxWidth, 252.0);
              return Semantics(
                label: context.l10n.customAppColor,
                value: _color.toColor().toARGB32().toRadixString(16),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (details) =>
                      _updateWheel(details.localPosition, size),
                  onPanStart: (details) =>
                      _updateWheel(details.localPosition, size),
                  onPanUpdate: (details) =>
                      _updateWheel(details.localPosition, size),
                  child: CustomPaint(
                    key: const ValueKey('custom-color-wheel'),
                    size: Size.square(size),
                    painter: _HsvColorWheelPainter(_color),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              const Icon(Icons.brightness_low_rounded, size: 20),
              Expanded(
                child: Slider(
                  key: const ValueKey('custom-color-value-slider'),
                  value: _color.value,
                  min: 0.15,
                  onChanged: (value) =>
                      setState(() => _color = _color.withValue(value)),
                ),
              ),
              const Icon(Icons.brightness_high_rounded, size: 20),
            ],
          ),
          Container(
            height: 32,
            decoration: BoxDecoration(
              color: _color.toColor(),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _color.toColor().toARGB32()),
        child: Text(context.l10n.apply),
      ),
    ],
  );
}

class _HsvColorWheelPainter extends CustomPainter {
  const _HsvColorWheelPainter(this.color);

  final HSVColor color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final bounds = Rect.fromCircle(center: center, radius: radius);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = const SweepGradient(
          colors: [
            Color(0xFFFF0000),
            Color(0xFFFFFF00),
            Color(0xFF00FF00),
            Color(0xFF00FFFF),
            Color(0xFF0000FF),
            Color(0xFFFF00FF),
            Color(0xFFFF0000),
          ],
        ).createShader(bounds),
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = const RadialGradient(
          colors: [Colors.white, Color(0x00FFFFFF)],
        ).createShader(bounds),
    );
    if (color.value < 1) {
      canvas.drawCircle(
        center,
        radius,
        Paint()..color = Colors.black.withValues(alpha: 1 - color.value),
      );
    }

    final angle = color.hue * math.pi / 180;
    final selector =
        center +
        Offset(math.cos(angle), math.sin(angle)) * radius * color.saturation;
    canvas.drawCircle(
      selector,
      11,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = Colors.white,
    );
    canvas.drawCircle(
      selector,
      12.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.black.withValues(alpha: 0.42),
    );
  }

  @override
  bool shouldRepaint(_HsvColorWheelPainter oldDelegate) =>
      oldDelegate.color != color;
}

Widget _appearanceControls(
  BuildContext context, {
  required String title,
  required double value,
  required List<Widget> preview,
  required Widget presets,
  required Key sliderKey,
  required String sliderLabel,
  required ValueChanged<double> onChanged,
  required VoidCallback save,
  Key? percentageKey,
  Widget? extra,
}) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  String percentage(double normalized) => '${(normalized * 100).round()}%';

  return SingleChildScrollView(
    physics: const ClampingScrollPhysics(),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(child: Text(title, style: theme.textTheme.titleLarge)),
                Text(
                  percentage(value),
                  key: percentageKey,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          ClipRSuperellipse(
            borderRadius: BorderRadius.circular(28),
            child: SizedBox(
              height: 148,
              child: Stack(fit: StackFit.expand, children: preview),
            ),
          ),
          const SizedBox(height: 18),
          Divider(
            height: 1,
            color: colors.outlineVariant.withValues(alpha: 0.35),
          ),
          const SizedBox(height: 18),
          presets,
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: MoyueGlassSlider(
              key: sliderKey,
              value: value,
              divisions: 100,
              label: sliderLabel,
              semanticFormatterCallback: percentage,
              activeColor: colors.primary,
              inactiveColor: colors.outlineVariant.withValues(alpha: 0.45),
              thumbColor: Colors.white,
              trackHeight: 6,
              thumbRadius: 14,
              onChanged: onChanged,
              onChangeEnd: (_) => save(),
            ),
          ),
          if (extra != null) ...[
            const SizedBox(height: 16),
            Divider(
              height: 1,
              color: colors.outlineVariant.withValues(alpha: 0.35),
            ),
            const SizedBox(height: 14),
            extra,
          ],
        ],
      ),
    ),
  );
}

class _LiquidGlassSheet extends StatelessWidget {
  const _LiquidGlassSheet({required this.display, super.key});

  static const double _maxActualOpacity =
      MoyueDisplayPreferences.maxGlassOpacity;
  static const List<double> _presetLevels = <double>[0.0, 0.5, 1.0];

  final DisplayModeController display;

  int _nearestPresetIndex(double level) {
    if (level < 0.25) return 0;
    if (level < 0.75) return 1;
    return 2;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    final actualOpacity = display.glassOpacity.clamp(0.0, _maxActualOpacity);
    final level = (actualOpacity / _maxActualOpacity).clamp(0.0, 1.0);
    final isDark = theme.brightness == Brightness.dark;
    final activePreset = _nearestPresetIndex(level);
    final fusionPaused = display.glassFusion && moyueReduceMotionOf(context);

    final previewStyle = moyuePrismRegularStyle(
      context,
      opacityOverride: actualOpacity,
      tintColor: isDark ? const Color(0xFF202020) : Colors.white,
    );

    final presets = <({Key key, String label, double level})>[
      (
        key: const ValueKey('glass-preset-clear'),
        label: l10n.glassPresetClear,
        level: _presetLevels[0],
      ),
      (
        key: const ValueKey('glass-preset-soft'),
        label: l10n.glassPresetSoft,
        level: _presetLevels[1],
      ),
      (
        key: const ValueKey('glass-preset-frosted'),
        label: l10n.glassPresetFrosted,
        level: _presetLevels[2],
      ),
    ];

    void applyLevel(double nextLevel, {required bool persist}) {
      final clamped = nextLevel.clamp(0.0, 1.0);
      display.setGlassOpacity(clamped * _maxActualOpacity);
      if (persist) unawaited(display.saveGlassOpacity());
    }

    return _appearanceControls(
      context,
      title: l10n.liquidGlass,
      value: level,
      preview: [
        Image.asset(
          'assets/textures/glass_preview_backdrop.jpg',
          fit: BoxFit.cover,
          alignment: const Alignment(0, 0.25),
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
        ),
        if (isDark) ColoredBox(color: Colors.black.withValues(alpha: 0.36)),
        Center(
          child: _LiquidGlassPreviewCluster(
            previewStyle: previewStyle,
            fusionEnabled: display.glassFusion,
            reduced: moyueReduceMotionOf(context),
          ),
        ),
      ],
      presets: _SegmentedPillControl(
        items: [
          for (final preset in presets) (key: preset.key, label: preset.label),
        ],
        selectedIndex: activePreset,
        onSelected: (index) => applyLevel(presets[index].level, persist: true),
      ),
      sliderKey: const ValueKey('glass-opacity-slider'),
      sliderLabel: l10n.liquidGlassTranslucency,
      onChanged: (next) => applyLevel(next, persist: false),
      save: () => unawaited(display.saveGlassOpacity()),
      extra: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => display.setGlassFusion(!display.glassFusion),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.liquidGlassFusion,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      fusionPaused
                          ? l10n.liquidGlassFusionPaused
                          : l10n.liquidGlassFusionDescription,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              MoyueSwitch(
                touchAreaKey: const ValueKey(
                  'liquid-glass-fusion-switch-touch-area',
                ),
                value: display.glassFusion,
                onChanged: display.setGlassFusion,
                semanticLabel: l10n.liquidGlassFusion,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiquidGlassPreviewCluster extends StatefulWidget {
  const _LiquidGlassPreviewCluster({
    required this.previewStyle,
    required this.fusionEnabled,
    required this.reduced,
  });

  final prism.LiquidGlassStyle previewStyle;
  final bool fusionEnabled;
  final bool reduced;

  @override
  State<_LiquidGlassPreviewCluster> createState() =>
      _LiquidGlassPreviewClusterState();
}

class _LiquidGlassPreviewClusterState extends State<_LiquidGlassPreviewCluster>
    with SingleTickerProviderStateMixin {
  late final AnimationController _demoPulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
    reverseDuration: const Duration(milliseconds: 420),
  );

  @override
  void didUpdateWidget(covariant _LiquidGlassPreviewCluster oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reduced || !widget.fusionEnabled) {
      if (_demoPulse.value != 0 || _demoPulse.isAnimating) {
        _demoPulse.stop();
        _demoPulse.value = 0;
      }
      return;
    }
    if (!oldWidget.fusionEnabled && widget.fusionEnabled) {
      unawaited(
        _demoPulse.forward(from: 0).then<void>((_) {
          if (mounted && widget.fusionEnabled && !widget.reduced) {
            unawaited(_demoPulse.reverse());
          }
        }),
      );
    }
  }

  @override
  void dispose() {
    _demoPulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = moyueGlassForeground(
      context,
      isDark ? Brightness.dark : Brightness.light,
    );
    final mutedFg = fg.withValues(alpha: 0.56);

    return MoyueGlassStrip(
      child: AnimatedBuilder(
        animation: _demoPulse,
        builder: (context, _) {
          final demoLift = widget.fusionEnabled && !widget.reduced
              ? Curves.easeInOutCubic.transform(_demoPulse.value)
              : 0.0;
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              prism.ElasticPress(
                enabled: !widget.reduced,
                maxGrowth: 8,
                child: SizedBox(
                  key: const ValueKey('glass-opacity-preview-glass'),
                  width: 138,
                  height: 52,
                  child: MoyueGlassSlot(
                    style: widget.previewStyle,
                    lift: demoLift,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        Icon(Icons.menu_book_rounded, size: 19, color: fg),
                        Icon(Icons.rss_feed_rounded, size: 19, color: mutedFg),
                        Icon(Icons.tune_rounded, size: 19, color: mutedFg),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              prism.ElasticPress(
                enabled: !widget.reduced,
                maxGrowth: 8,
                child: SizedBox(
                  key: const ValueKey('liquid-glass-preview-orb'),
                  width: 52,
                  height: 52,
                  child: MoyueGlassSlot(
                    style: widget.previewStyle,
                    lift: demoLift,
                    child: Center(
                      child: Icon(Icons.add_rounded, size: 22, color: fg),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _PaperAppearanceSheet extends StatelessWidget {
  const _PaperAppearanceSheet({required this.display, super.key});

  final DisplayModeController display;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final appearance = display.paperAppearanceChanges.value;
    final strength = appearance.strength.clamp(0.0, 1.0);

    final styles = <({Key key, MoyuePaperStyle style, String label})>[
      (
        key: const ValueKey('paper-style-daolin'),
        style: MoyuePaperStyle.daolin,
        label: l10n.paperStyleDaolin,
      ),
      (
        key: const ValueKey('paper-style-cotton'),
        style: MoyuePaperStyle.cotton,
        label: l10n.paperStyleCotton,
      ),
      (
        key: const ValueKey('paper-style-xuan'),
        style: MoyuePaperStyle.xuan,
        label: l10n.paperStyleXuan,
      ),
    ];
    final selectedIndex = math.max(
      0,
      styles.indexWhere((item) => item.style == appearance.style),
    );

    return _appearanceControls(
      context,
      title: l10n.paperAppearance,
      value: strength,
      percentageKey: const ValueKey('paper-strength-percentage'),
      preview: [
        MoyueBackdrop(appearanceOverride: appearance, textureScale: 1.45),
        IgnorePointer(
          child: Image.asset(
            'assets/textures/paper_preview_scene.webp',
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
            opacity: AlwaysStoppedAnimation<double>(isDark ? 0.45 : 1.0),
          ),
        ),
      ],
      presets: _SegmentedPillControl(
        items: [for (final item in styles) (key: item.key, label: item.label)],
        selectedIndex: selectedIndex,
        onSelected: (index) => display.setPaperStyle(styles[index].style),
      ),
      sliderKey: const ValueKey('paper-strength-slider'),
      sliderLabel: l10n.paperTextureStrength,
      onChanged: display.setPaperTextureStrength,
      save: () => unawaited(display.savePaperTextureStrength()),
    );
  }
}

class _SegmentedPillControl extends StatelessWidget {
  const _SegmentedPillControl({
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<({Key key, String label})> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final duration = moyueMotionDuration(
      context,
      const Duration(milliseconds: 240),
    );
    final alignmentX = items.length <= 1
        ? 0.0
        : -1.0 + (2.0 * selectedIndex / (items.length - 1));

    return Container(
      height: 44,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(
          alpha: isDark ? 0.55 : 0.72,
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final segmentWidth = constraints.maxWidth / items.length;
          return Stack(
            children: [
              AnimatedAlign(
                duration: duration,
                curve: MoyueMotion.continuityCurve,
                alignment: Alignment(alignmentX, 0),
                child: Container(
                  width: segmentWidth,
                  height: double.infinity,
                  decoration: BoxDecoration(
                    color: isDark
                        ? colors.surfaceContainerLow
                        : colors.surface,
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: isDark
                        ? null
                        : [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.06),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < items.length; i++)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: i == selectedIndex,
                        child: GestureDetector(
                          key: items[i].key,
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onSelected(i),
                          child: Center(
                            child: AnimatedDefaultTextStyle(
                              duration: duration,
                              curve: MoyueMotion.inPlaceCurve,
                              style:
                                  theme.textTheme.labelLarge!.copyWith(
                                    color: i == selectedIndex
                                        ? colors.onSurface
                                        : colors.onSurfaceVariant,
                                    fontWeight: i == selectedIndex
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                  ),
                              child: Text(
                                items[i].label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SettingSummaryTile extends StatelessWidget {
  const _SettingSummaryTile({
    required this.icon,
    required this.title,
    required this.status,
    required this.onTap,
    this.managed = false,
  });

  final IconData icon;
  final String title;
  final String status;
  final VoidCallback onTap;
  final bool managed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      key: ValueKey('$title-setting-summary'),
      minTileHeight: 66,
      leading: Icon(icon, size: 21, color: theme.colorScheme.onSurfaceVariant),
      title: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        status,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      trailing: Icon(
        managed ? Icons.lock_outline_rounded : Icons.chevron_right_rounded,
        size: 20,
      ),
      onTap: onTap,
    );
  }
}

class _DangerSettingTile extends StatelessWidget {
  const _DangerSettingTile({
    required this.title,
    required this.status,
    required this.onTap,
  });

  final String title;
  final String status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = theme.colorScheme.error;
    return ListTile(
      key: ValueKey('$title-danger-setting'),
      minTileHeight: 66,
      leading: Icon(Icons.delete_forever_outlined, size: 21, color: error),
      title: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(
          color: error,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        status,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      trailing: Icon(Icons.chevron_right_rounded, size: 20, color: error),
      onTap: onTap,
    );
  }
}

class _SettingSwitchTile extends StatelessWidget {
  const _SettingSwitchTile({
    required this.value,
    required this.onChanged,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.onDetails,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onDetails;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListTile(
      key: ValueKey('$title-switch-row-touch-area'),
      minTileHeight: 68,
      leading: Icon(icon, size: 21, color: colors.onSurfaceVariant),
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(
          color: colors.onSurfaceVariant,
        ),
      ),
      trailing: MoyueSwitch(
        touchAreaKey: ValueKey('$title-switch-touch-area'),
        value: value,
        onChanged: onChanged,
        semanticLabel: title,
      ),
      onTap: onDetails ?? (onChanged == null ? null : () => onChanged!(!value)),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 18),
    child: Card(
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    ),
  );
}

/// 左手模式设置详情页的迷你布局示意图（首页布局 + 阅读翻页热区）。
class _LeftHandedLayoutPreview extends StatelessWidget {
  const _LeftHandedLayoutPreview({required this.leftHanded});

  final bool leftHanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inkMode = context.isInkMode;
    final zh = context.isChinese;
    final borderColor = inkMode
        ? colors.onSurface
        : colors.outlineVariant.withValues(alpha: 0.7);
    final frameBg = inkMode ? colors.surface : colors.surfaceContainerLowest;
    final accentFill = inkMode
        ? colors.onSurface.withValues(alpha: 0.14)
        : colors.primary.withValues(alpha: 0.16);
    final accentBorder = inkMode
        ? colors.onSurface
        : colors.primary.withValues(alpha: 0.55);
    final mutedFill = colors.onSurface.withValues(alpha: inkMode ? 0.12 : 0.08);

    Widget miniPhone({required String caption, required Widget body}) =>
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                height: 112,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: frameBg,
                  borderRadius: BorderRadius.circular(inkMode ? 6 : 14),
                  border: Border.all(color: borderColor, width: 1),
                ),
                child: body,
              ),
              const SizedBox(height: 6),
              Text(
                caption,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        );

    Widget dot({bool accent = false, double size = 14}) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: accent ? accentFill : mutedFill,
        border: accent ? Border.all(color: accentBorder, width: 1) : null,
      ),
    );

    Widget line({double width = double.infinity, double height = 6}) =>
        Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: mutedFill,
            borderRadius: BorderRadius.circular(3),
          ),
        );

    final homeTopRow = leftHanded
        ? Row(
            children: [
              dot(accent: true),
              const SizedBox(width: 6),
              line(width: 34, height: 8),
            ],
          )
        : Row(
            children: [
              line(width: 34, height: 8),
              const Spacer(),
              dot(accent: true),
            ],
          );

    final homeBottomRow = leftHanded
        ? Row(
            children: [
              dot(accent: true, size: 16),
              const SizedBox(width: 6),
              Expanded(child: line(height: 16)),
            ],
          )
        : Row(
            children: [
              Expanded(child: line(height: 16)),
              const SizedBox(width: 6),
              dot(accent: true, size: 16),
            ],
          );

    final readerTopRow = leftHanded
        ? Row(
            children: [
              dot(size: 12),
              const SizedBox(width: 4),
              dot(accent: true, size: 12),
              const SizedBox(width: 6),
              Expanded(child: line(height: 7)),
            ],
          )
        : Row(
            children: [
              dot(size: 12),
              const SizedBox(width: 6),
              Expanded(child: line(height: 7)),
              const SizedBox(width: 6),
              dot(accent: true, size: 12),
            ],
          );

    final leftZoneFlex = leftHanded ? 32 : 22;
    final midZoneFlex = leftHanded ? 46 : 56;
    const rightZoneFlex = 22;

    Widget zoneBox({
      required int flex,
      required String label,
      required bool isNext,
    }) => Expanded(
      flex: flex,
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isNext ? accentFill : mutedFill.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(4),
          border: isNext ? Border.all(color: accentBorder, width: 1) : null,
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.clip,
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: 9.5,
            fontWeight: isNext ? FontWeight.w700 : FontWeight.w500,
            color: isNext
                ? (inkMode ? colors.onSurface : colors.primary)
                : colors.onSurfaceVariant,
          ),
        ),
      ),
    );

    return KeyedSubtree(
      key: const ValueKey('left-handed-layout-preview'),
      child: Row(
        children: [
          miniPhone(
            caption: zh ? '首页与底部栏' : 'Home & dock',
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                homeTopRow,
                const SizedBox(height: 8),
                line(width: 56),
                const SizedBox(height: 5),
                line(width: 78),
                const SizedBox(height: 5),
                line(width: 64),
                const Spacer(),
                homeBottomRow,
              ],
            ),
          ),
          const SizedBox(width: 12),
          miniPhone(
            caption: zh ? '阅读页与翻页区' : 'Reader & tap zones',
            body: Column(
              children: [
                readerTopRow,
                const SizedBox(height: 8),
                Expanded(
                  child: Row(
                    children: [
                      zoneBox(
                        flex: leftZoneFlex,
                        label: leftHanded
                            ? (zh ? '下页' : 'Next')
                            : (zh ? '上页' : 'Prev'),
                        isNext: leftHanded,
                      ),
                      const SizedBox(width: 3),
                      zoneBox(
                        flex: midZoneFlex,
                        label: zh ? '菜单' : 'Menu',
                        isNext: false,
                      ),
                      const SizedBox(width: 3),
                      zoneBox(
                        flex: rightZoneFlex,
                        label: leftHanded
                            ? (zh ? '上页' : 'Prev')
                            : (zh ? '下页' : 'Next'),
                        isNext: !leftHanded,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
