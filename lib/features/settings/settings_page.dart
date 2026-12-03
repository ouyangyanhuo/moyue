import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/display/moyue_code_theme_registry.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/core/display/moyue_markdown_theme_registry.dart';
import 'package:moyue_application/core/display/moyue_motion.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/services/app_restart_service.dart';
import 'package:moyue_application/services/app_storage_maintenance_service.dart';
import 'package:moyue_application/services/app_version_service.dart';
import 'package:moyue_application/services/debug_service.dart';
import 'package:moyue_application/widgets/floating_page_shell.dart';
import 'package:moyue_application/widgets/moyue_create_menu.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';
import 'package:moyue_application/widgets/section_label.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => SettingsPageState();
}

class SettingsPageState extends State<SettingsPage> {
  static const _fontScales = <double>[0.85, 0.95, 1.0, 1.1, 1.2, 1.3, 1.4];
  static const _customColors = <int>[
    0xFFC3C6B8,
    0xFF8190A8,
    0xFF98859F,
    0xFFB18472,
    0xFF789990,
  ];

  AnimationStyle get _sheetAnimationStyle => moyueSheetAnimationStyle(context);

  Future<void> showAbout() {
    final version = AppVersionService.displayVersion();
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      sheetAnimationStyle: _sheetAnimationStyle,
      builder: (sheetContext) => _AboutSheet(version: version),
    );
  }

  Future<void> _showSettingDetail({
    required WidgetBuilder contentBuilder,
    Listenable? listenable,
  }) => showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    useSafeArea: false,
    sheetAnimationStyle: _sheetAnimationStyle,
    builder: (sheetContext) => MoyueMaterialSheet(
      child: ConstrainedBox(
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
    ),
  );

  Future<void> _showSwitchDetail({
    required Listenable listenable,
    required IconData icon,
    required String title,
    required String description,
    required bool Function() value,
    required ValueChanged<bool>? onChanged,
  }) => _showSettingDetail(
    listenable: listenable,
    contentBuilder: (context) {
      final current = value();
      return _SettingDetailSheet(
        key: ValueKey('$title-setting-detail'),
        icon: icon,
        title: title,
        description: description,
        control: Row(
          children: [
            Expanded(
              child: Text(title, style: Theme.of(context).textTheme.titleSmall),
            ),
            _PaperSwitchControl(
              touchAreaKey: ValueKey('$title-detail-switch-touch-area'),
              value: current,
              onChanged: onChanged,
              semanticLabel: title,
            ),
          ],
        ),
      );
    },
  );

  Future<void> _showNativeEngineDetail(DisplayModeController display) =>
      _showSettingDetail(
        listenable: display,
        contentBuilder: (context) {
          final l10n = context.l10n;
          final htmlUsesWebView = display.htmlWebViewEnabled;
          return _SettingDetailSheet(
            key: const ValueKey('原生排版引擎-setting-detail'),
            icon: Icons.auto_awesome_motion_outlined,
            title: l10n.nativeLayoutEngine,
            description: htmlUsesWebView
                ? l10n.nativeEngineWebViewDescription
                : l10n.nativeEngineAllDescription,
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.water_drop_outlined),
        title: Text(dialogContext.l10n.restartRequired),
        content: Text(dialogContext.l10n.inkModeRestartDescription),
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
    // 墨模式需要重启生效：这里只落盘偏好并重启，绝不在运行时热切换
    // ——热切换会让主题、玻璃质量域与纸纹在同一帧内重建，与新引擎
    // 的启动争抢资源导致卡死。重启失败时提示用户手动重启。
    await display.saveModePreference(
      enabled ? ReadingDisplayMode.ink : ReadingDisplayMode.paper,
    );
    final restarted = await AppRestartService.restart();
    if (!restarted && mounted) {
      await _showStorageResult(
        succeeded: true,
        message: l10n.inkModeSavedRestartManually,
      );
    }
  }

  Future<void> _chooseFontSize(DisplayModeController display) async {
    final l10n = context.l10n;
    final initialIndex = _nearestFontScaleIndex(display.appFontScale);
    final selected = await showModalBottomSheet<double>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      sheetAnimationStyle: _sheetAnimationStyle,
      builder: (sheetContext) => _WheelPickerSheet<double>(
        title: l10n.softwareFontSize,
        wheelKey: const ValueKey('app-font-size-wheel'),
        initialIndex: initialIndex,
        options: [
          for (final scale in _fontScales)
            _WheelPickerOption(
              value: scale,
              title: '${(scale * 100).round()}%',
              description: l10n.fontSizeDescription((scale * 100).round()),
            ),
        ],
      ),
    );
    if (selected == null || selected == display.appFontScale || !mounted) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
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
    final selected = await showModalBottomSheet<MoyueThemePreference>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      sheetAnimationStyle: _sheetAnimationStyle,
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
    final selected = await showModalBottomSheet<MoyueLocalePreference>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      sheetAnimationStyle: _sheetAnimationStyle,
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

  Future<void> _chooseFontFamily(DisplayModeController display) async {
    final l10n = context.l10n;
    final selected = await showModalBottomSheet<MoyueFontFamily>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      sheetAnimationStyle: _sheetAnimationStyle,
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

  Future<void> _chooseMarkdownRenderingMode(
    DisplayModeController display,
  ) async {
    final l10n = context.l10n;
    final selected = await showModalBottomSheet<MarkdownRenderingMode>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      sheetAnimationStyle: _sheetAnimationStyle,
      builder: (sheetContext) => _OptionPickerSheet<MarkdownRenderingMode>(
        title: l10n.markdownRenderingMode,
        selected: display.markdownRenderingMode,
        options: [
          _PickerOption(
            value: MarkdownRenderingMode.segmented,
            icon: Icons.view_stream_outlined,
            title: l10n.segmentedRendering,
            subtitle: l10n.segmentedRenderingDescription,
          ),
          _PickerOption(
            value: MarkdownRenderingMode.wholeDocument,
            icon: Icons.select_all_rounded,
            title: l10n.wholeDocumentRendering,
            subtitle: l10n.wholeDocumentRenderingDescription,
          ),
        ],
      ),
    );
    if (selected != null) display.setMarkdownRenderingMode(selected);
  }

  Future<void> _chooseMarkdownStyle(DisplayModeController display) async {
    final l10n = context.l10n;
    final themes = MoyueMarkdownThemeRegistry.themes;
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      sheetAnimationStyle: _sheetAnimationStyle,
      builder: (sheetContext) => _WheelPickerSheet<String>(
        title: l10n.markdownRenderingStyle,
        wheelKey: const ValueKey('markdown-theme-wheel'),
        initialIndex: math.max(
          0,
          themes.indexWhere((theme) => theme.id == display.markdownThemeId),
        ),
        options: [
          for (final theme in themes)
            _WheelPickerOption(
              value: theme.id,
              title: theme.label(sheetContext),
              description: theme.description(sheetContext),
            ),
        ],
      ),
    );
    if (selected != null) display.setMarkdownThemeId(selected);
  }

  Future<void> _chooseCodeBlockStyle(DisplayModeController display) async {
    final l10n = context.l10n;
    final themes = MoyueCodeThemeRegistry.themes;
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      sheetAnimationStyle: _sheetAnimationStyle,
      builder: (sheetContext) => _WheelPickerSheet<String>(
        title: l10n.codeBlockAppearance,
        wheelKey: const ValueKey('code-highlight-theme-wheel'),
        initialIndex: math.max(
          0,
          themes.indexWhere((theme) => theme.id == display.codeThemeId),
        ),
        options: [
          for (final theme in themes)
            _WheelPickerOption(
              value: theme.id,
              title: theme.label(sheetContext),
              description: theme.description(sheetContext),
            ),
        ],
      ),
    );
    if (selected != null) display.setCodeThemeId(selected);
  }

  static const _glassPresets = <double>[0.0, 0.30, 0.65];

  String _glassOpacityLabel(BuildContext context, double opacity) {
    final l10n = context.l10n;
    final percent = '${(opacity * 100).round()}%';
    if ((opacity - _glassPresets[0]).abs() <= 0.005) {
      return '${l10n.glassPresetClear} · $percent';
    }
    if ((opacity - _glassPresets[1]).abs() <= 0.005) {
      return '${l10n.glassPresetSoft} · $percent';
    }
    if ((opacity - _glassPresets[2]).abs() <= 0.005) {
      return '${l10n.glassPresetFrosted} · $percent';
    }
    return percent;
  }

  Future<void> _showGlassOpacitySheet(DisplayModeController display) =>
      _showSettingDetail(
        listenable: display,
        contentBuilder: (context) => _GlassOpacitySheet(
          key: const ValueKey('glass-opacity-sheet'),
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
            description: l10n.appColorsDescription,
            control: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(l10n.useSystemMonet)),
                    _PaperSwitchControl(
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
    final selected = await showDialog<int>(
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
      await showDialog<bool>(
        context: context,
        builder: (dialogContext) {
          final colors = Theme.of(dialogContext).colorScheme;
          return AlertDialog(
            icon: Icon(Icons.warning_amber_rounded, color: colors.error),
            title: Text(title, textAlign: TextAlign.center),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(dialogContext.l10n.cancel),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: colors.error,
                  foregroundColor: colors.onError,
                ),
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
      message: l10n.clearCacheWarning,
      actionLabel: l10n.clearCache,
    );
    if (!confirmed || !mounted) return;
    final cleared = await AppStorageMaintenanceService.clearCache();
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
  }) => showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final colors = Theme.of(dialogContext).colorScheme;
      return AlertDialog(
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

  String _markdownRenderingModeLabel(
    BuildContext context,
    MarkdownRenderingMode value,
  ) => switch (value) {
    MarkdownRenderingMode.segmented => context.l10n.segmentedRendering,
    MarkdownRenderingMode.wholeDocument => context.l10n.wholeDocumentRendering,
  };

  int _nearestFontScaleIndex(double value) {
    var result = 0;
    var distance = double.infinity;
    for (var index = 0; index < _fontScales.length; index++) {
      final next = (_fontScales[index] - value).abs();
      if (next < distance) {
        result = index;
        distance = next;
      }
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final display = DisplayPreferencesScope.of(context);
    final debug = DebugService.instance;

    return ListenableBuilder(
      listenable: debug,
      builder: (context, _) => FloatingPageShell(
        showSearch: false,
        child: CustomScrollView(
          key: const PageStorageKey('settings-scroll'),
          slivers: [
            SliverToBoxAdapter(
              child: FloatingPageTitle(
                title: l10n.settingsTitle,
                reserveActions: false,
              ),
            ),
            SliverToBoxAdapter(child: SectionLabel(l10n.displaySection)),
            SliverToBoxAdapter(
              child: _SettingsCard(
                children: [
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
                    icon: Icons.dark_mode_outlined,
                    title: l10n.nightMode,
                    status: _themePreferenceLabel(
                      context,
                      display.themePreference,
                    ),
                    onTap: () => _chooseThemePreference(display),
                  ),
                  const Divider(indent: 56),
                  _SettingSwitchTile(
                    value: display.isInkMode,
                    onChanged: (value) => _requestInkModeChange(display, value),
                    icon: Icons.water_drop_outlined,
                    title: l10n.inkMode,
                    subtitle: l10n.inkModeShort,
                    onDetails: () => _showSwitchDetail(
                      listenable: display,
                      icon: Icons.water_drop_outlined,
                      title: l10n.inkMode,
                      description: l10n.inkModeDescription,
                      value: () => display.isInkMode,
                      onChanged: (value) =>
                          _requestInkModeChange(display, value),
                    ),
                  ),
                  const Divider(indent: 56),
                  _SettingSummaryTile(
                    icon: Icons.opacity_rounded,
                    title: l10n.glassOpacity,
                    status: display.isInkMode
                        ? l10n.managedByInkMode
                        : _glassOpacityLabel(context, display.glassOpacity),
                    managed: display.isInkMode,
                    onTap: () => display.isInkMode
                        ? _showInkManagedDetail(
                            icon: Icons.opacity_rounded,
                            title: l10n.glassOpacity,
                          )
                        : _showGlassOpacitySheet(display),
                  ),
                ],
              ),
            ),
            SliverToBoxAdapter(child: SectionLabel(l10n.typographySection)),
            SliverToBoxAdapter(
              child: _SettingsCard(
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
            SliverToBoxAdapter(child: SectionLabel(l10n.readingSection)),
            SliverToBoxAdapter(
              child: _SettingsCard(
                children: [
                  _SettingSummaryTile(
                    icon: Icons.view_stream_outlined,
                    title: l10n.markdownRenderingMode,
                    status: _markdownRenderingModeLabel(
                      context,
                      display.markdownRenderingMode,
                    ),
                    onTap: () => _chooseMarkdownRenderingMode(display),
                  ),
                  const Divider(indent: 56),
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
                        : _chooseMarkdownStyle(display),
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
                        : _chooseCodeBlockStyle(display),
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
                  const Divider(indent: 56),
                  _SettingSummaryTile(
                    icon: Icons.auto_awesome_motion_outlined,
                    title: l10n.nativeLayoutEngine,
                    status: display.htmlWebViewEnabled
                        ? l10n.markdownOnly
                        : l10n.markdownAndHtml,
                    onTap: () => _showNativeEngineDetail(display),
                  ),
                ],
              ),
            ),
            SliverToBoxAdapter(child: SectionLabel(l10n.generalSection)),
            SliverToBoxAdapter(
              child: _SettingsCard(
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
                    ),
                ],
              ),
            ),
            SliverToBoxAdapter(child: SectionLabel(l10n.storageSection)),
            SliverToBoxAdapter(
              child: _SettingsCard(
                children: [
                  _SettingSummaryTile(
                    icon: Icons.cleaning_services_outlined,
                    title: l10n.clearCache,
                    status: l10n.clearCacheSummary,
                    onTap: _clearCache,
                  ),
                  const Divider(indent: 56),
                  _DangerSettingTile(
                    title: l10n.clearApplicationData,
                    status: l10n.clearApplicationDataSummary,
                    onTap: _clearApplicationData,
                  ),
                ],
              ),
            ),
            if (debug.enabled) ...[
              SliverToBoxAdapter(child: SectionLabel(l10n.debugSection)),
              SliverToBoxAdapter(
                child: _SettingsCard(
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
            ],
            const SliverPadding(padding: EdgeInsets.only(bottom: 120)),
          ],
        ),
      ),
    );
  }
}

class _AboutSheet extends StatelessWidget {
  const _AboutSheet({required this.version});

  final Future<String> version;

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
            subtitle: const Text('Magneto'),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.info_outline_rounded),
            title: Text(l10n.version),
            subtitle: FutureBuilder<String>(
              future: version,
              builder: (context, snapshot) {
                if (snapshot.hasData) return Text(snapshot.data!);
                if (snapshot.hasError) return Text(l10n.versionUnavailable);
                return Text(l10n.versionLoading);
              },
            ),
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

class _WheelPickerOption<T> {
  const _WheelPickerOption({
    required this.value,
    required this.title,
    required this.description,
  });

  final T value;
  final String title;
  final String description;
}

class _WheelPickerSheet<T> extends StatefulWidget {
  const _WheelPickerSheet({
    required this.title,
    required this.wheelKey,
    required this.initialIndex,
    required this.options,
  });

  final String title;
  final Key wheelKey;
  final int initialIndex;
  final List<_WheelPickerOption<T>> options;

  @override
  State<_WheelPickerSheet<T>> createState() => _WheelPickerSheetState<T>();
}

class _WheelPickerSheetState<T> extends State<_WheelPickerSheet<T>> {
  late final FixedExtentScrollController _controller;
  late int _selectedIndex;

  @override
  void initState() {
    super.initState();
    _selectedIndex = widget.initialIndex.clamp(0, widget.options.length - 1);
    _controller = FixedExtentScrollController(initialItem: _selectedIndex);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final selected = widget.options[_selectedIndex];
    return SizedBox(
      height: 400,
      child: Column(
        children: [
          Text(widget.title, style: theme.textTheme.titleLarge),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: AnimatedSwitcher(
              duration: moyueMotionDuration(
                context,
                const Duration(milliseconds: 160),
              ),
              child: Text(
                selected.description,
                key: ValueKey(selected.value),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.35,
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: ListWheelScrollView.useDelegate(
              key: widget.wheelKey,
              controller: _controller,
              itemExtent: 56,
              physics: const FixedExtentScrollPhysics(),
              diameterRatio: 1.55,
              overAndUnderCenterOpacity: 0.44,
              onSelectedItemChanged: (value) {
                if (_selectedIndex != value) {
                  setState(() => _selectedIndex = value);
                }
              },
              childDelegate: ListWheelChildBuilderDelegate(
                childCount: widget.options.length,
                builder: (context, index) {
                  final option = widget.options[index];
                  final isSelected = index == _selectedIndex;
                  final reduced =
                      moyueReduceMotionOf(context) ||
                      MoyueMotion.isInkModeOf(context);
                  return Center(
                    child: Semantics(
                      selected: isSelected,
                      label: option.title,
                      child: TweenAnimationBuilder<double>(
                        tween: Tween<double>(end: isSelected ? 1.0 : 0.0),
                        duration: reduced
                            ? Duration.zero
                            : MoyueMotion.duration(
                                context,
                                const Duration(milliseconds: 200),
                              ),
                        curve: MoyueMotion.inPlaceCurve,
                        builder: (context, t, child) {
                          final scaleX = reduced ? 1.0 : 0.78 + 0.22 * t;
                          final scaleY = reduced ? 1.0 : 0.94 + 0.06 * t;
                          return Transform(
                            alignment: Alignment.center,
                            transform: Matrix4.diagonal3Values(
                              scaleX,
                              scaleY,
                              1,
                            ),
                            child: Material(
                              key: isSelected
                                  ? ValueKey('${widget.wheelKey}-selected')
                                  : ValueKey(
                                      '${widget.wheelKey}-option-$index',
                                    ),
                              color: Color.lerp(
                                Colors.transparent,
                                colors.secondaryContainer,
                                t,
                              ),
                              surfaceTintColor: Colors.transparent,
                              borderRadius: BorderRadius.circular(18),
                              child: SizedBox(
                                width: 216,
                                height: 46,
                                child: child,
                              ),
                            ),
                          );
                        },
                        child: Container(
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  option.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    color: isSelected
                                        ? colors.onSecondaryContainer
                                        : colors.onSurfaceVariant,
                                    fontWeight: isSelected
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                              ),
                              if (isSelected) ...[
                                const SizedBox(width: 8),
                                Icon(
                                  Icons.check_rounded,
                                  size: 18,
                                  color: colors.onSecondaryContainer,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(context, selected.value),
                child: Text(context.l10n.apply),
              ),
            ),
          ),
        ],
      ),
    );
  }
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
  Widget build(BuildContext context) => AlertDialog(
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

class _GlassOpacitySheet extends StatelessWidget {
  const _GlassOpacitySheet({required this.display, super.key});

  final DisplayModeController display;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = context.l10n;
    final value = display.glassOpacity;
    final isDark = theme.brightness == Brightness.dark;
    String percentage(double opacity) => '${(opacity * 100).round()}%';

    final previewSettings = LiquidGlassSettings(
      ambientRim: 1,
      thickness: 30,
      blur: 3,
      chromaticAberration: 0.45,
      lightIntensity: 0.4,
      refractiveIndex: 1.59,
      saturation: 0.7,
      ambientStrength: 1,
      fresnelStrength: 1,
      lightAngle: 2.356,
      glowIntensity: 0.75,
      shadowElevation: 0,
      edgeAbsorption: 0.06,
      shadow: moyueGlassShadow(value),
      glassColor: Colors.white.withValues(alpha: value),
      platformViewFallbackColor: colors.surface,
    );
    final previewForeground = value >= 0.45
        ? const Color(0xFF16202A)
        : (isDark ? Colors.white : const Color(0xFF16202A));

    final presets = <({Key key, String label, double value})>[
      (
        key: const ValueKey('glass-preset-clear'),
        label: l10n.glassPresetClear,
        value: 0.0,
      ),
      (
        key: const ValueKey('glass-preset-soft'),
        label: l10n.glassPresetSoft,
        value: 0.30,
      ),
      (
        key: const ValueKey('glass-preset-frosted'),
        label: l10n.glassPresetFrosted,
        value: 0.65,
      ),
    ];

    return SingleChildScrollView(
      physics: const ClampingScrollPhysics(),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 4, 22, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.opacity_rounded,
                  size: 22,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    l10n.glassOpacity,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest.withValues(
                      alpha: 0.78,
                    ),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    percentage(value),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onSurface,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            ClipRRect(
              key: const ValueKey('glass-opacity-preview'),
              borderRadius: BorderRadius.circular(20),
              child: Container(
                height: 142,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: colors.outlineVariant.withValues(alpha: 0.55),
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CustomPaint(
                      painter: _GlassPreviewArtworkPainter(dark: isDark),
                    ),
                    Positioned(
                      left: 16,
                      top: 14,
                      right: 16,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.glassPreviewCaption,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.85)
                                  : const Color(
                                      0xFF22313B,
                                    ).withValues(alpha: 0.82),
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.6,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            width: 132,
                            height: 4,
                            decoration: BoxDecoration(
                              color:
                                  (isDark
                                          ? Colors.white
                                          : const Color(0xFF22313B))
                                      .withValues(alpha: 0.26),
                              borderRadius: BorderRadius.circular(99),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Container(
                            width: 92,
                            height: 4,
                            decoration: BoxDecoration(
                              color:
                                  (isDark
                                          ? Colors.white
                                          : const Color(0xFF22313B))
                                      .withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(99),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      left: 14,
                      right: 14,
                      bottom: 14,
                      child: IgnorePointer(
                        child: Row(
                          children: [
                            Expanded(
                              child: GlassContainer(
                                key: const ValueKey(
                                  'glass-opacity-preview-glass',
                                ),
                                height: 48,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                                shape: const LiquidRoundedSuperellipse(
                                  borderRadius: 24,
                                ),
                                useOwnLayer: true,
                                quality: GlassQuality.premium,
                                settings: previewSettings,
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceAround,
                                  children: [
                                    _GlassPreviewTabItem(
                                      icon: Icons.menu_book_rounded,
                                      label: l10n.readingTab,
                                      color: previewForeground,
                                      selected: true,
                                    ),
                                    _GlassPreviewTabItem(
                                      icon: Icons.rss_feed_rounded,
                                      label: l10n.subscriptionsTab,
                                      color: previewForeground.withValues(
                                        alpha: 0.72,
                                      ),
                                    ),
                                    _GlassPreviewTabItem(
                                      icon: Icons.tune_rounded,
                                      label: l10n.settingsTab,
                                      color: previewForeground.withValues(
                                        alpha: 0.72,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            GlassContainer(
                              width: 48,
                              height: 48,
                              shape: const LiquidOval(),
                              useOwnLayer: true,
                              quality: GlassQuality.premium,
                              settings: previewSettings,
                              alignment: Alignment.center,
                              child: Icon(
                                Icons.add_rounded,
                                size: 22,
                                color: previewForeground,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Divider(height: 1),
            const SizedBox(height: 16),
            Row(
              children: [
                for (var i = 0; i < presets.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: _GlassOpacityPresetButton(
                      key: presets[i].key,
                      label: presets[i].label,
                      percentText: percentage(presets[i].value),
                      selected: (value - presets[i].value).abs() <= 0.02,
                      onTap: () {
                        display.setGlassOpacity(presets[i].value);
                        unawaited(display.saveGlassOpacity());
                      },
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: GlassSlider(
                key: const ValueKey('glass-opacity-slider'),
                value: value,
                divisions: 100,
                label: l10n.glassOpacity,
                semanticFormatterCallback: percentage,
                activeColor: colors.primary,
                inactiveColor: colors.outlineVariant.withValues(alpha: 0.45),
                thumbColor: Colors.white,
                trackHeight: 6,
                thumbRadius: 14,
                useOwnLayer: true,
                settings: moyueGlassSettings(context),
                onChanged: display.setGlassOpacity,
                onChangeEnd: (_) => unawaited(display.saveGlassOpacity()),
              ),
            ),
            const SizedBox(height: 2),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    l10n.glassSliderMinLabel,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    l10n.glassSliderMaxLabel,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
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
}

class _GlassPreviewTabItem extends StatelessWidget {
  const _GlassPreviewTabItem({
    required this.icon,
    required this.label,
    required this.color,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final Color color;
  final bool selected;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 15, color: color),
      const SizedBox(width: 4),
      Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
    ],
  );
}

class _GlassOpacityPresetButton extends StatelessWidget {
  const _GlassOpacityPresetButton({
    required this.label,
    required this.percentText,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final String label;
  final String percentText;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: '$label $percentText',
      child: Material(
        color: selected ? colors.secondaryContainer : colors.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: AnimatedContainer(
            duration: moyueMotionDuration(
              context,
              const Duration(milliseconds: 160),
            ),
            curve: MoyueMotion.inPlaceCurve,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: selected
                    ? colors.primary
                    : colors.outlineVariant.withValues(alpha: 0.55),
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: selected
                        ? colors.onSecondaryContainer
                        : colors.onSurface,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  percentText,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: selected
                        ? colors.onSecondaryContainer.withValues(alpha: 0.82)
                        : colors.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GlassPreviewArtworkPainter extends CustomPainter {
  const _GlassPreviewArtworkPainter({required this.dark});

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final skyPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: dark
            ? const [Color(0xFF1F2B38), Color(0xFF2B4154), Color(0xFF3E5664)]
            : const [Color(0xFFE9DACB), Color(0xFFCAD8E0), Color(0xFF8FA8B8)],
      ).createShader(bounds);
    canvas.drawRect(bounds, skyPaint);

    // Warm sun disc gives high-contrast refraction behind the glass surface.
    final sunCenter = Offset(size.width * 0.78, size.height * 0.30);
    final sunRadius = size.height * 0.21;
    final sunPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: dark
            ? const [Color(0xFFE6A463), Color(0xFFC4644B)]
            : const [Color(0xFFF6B26B), Color(0xFFE07A5F)],
      ).createShader(Rect.fromCircle(center: sunCenter, radius: sunRadius));
    canvas.drawCircle(sunCenter, sunRadius, sunPaint);

    // Distant sage ink mountain ridge.
    final farHill = Path()
      ..moveTo(0, size.height * 0.68)
      ..quadraticBezierTo(
        size.width * 0.24,
        size.height * 0.34,
        size.width * 0.48,
        size.height * 0.62,
      )
      ..quadraticBezierTo(
        size.width * 0.75,
        size.height * 0.84,
        size.width,
        size.height * 0.48,
      )
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      farHill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [Color(0xFF3C5F58), Color(0xFF233A3B)]
              : const [Color(0xFF6B8A7A), Color(0xFF3E6259)],
        ).createShader(bounds),
    );

    // Foreground deep slate ridge behind the floating glass preview bar.
    final nearHill = Path()
      ..moveTo(0, size.height * 0.82)
      ..quadraticBezierTo(
        size.width * 0.34,
        size.height * 0.44,
        size.width * 0.66,
        size.height * 0.74,
      )
      ..quadraticBezierTo(
        size.width * 0.86,
        size.height * 0.86,
        size.width,
        size.height * 0.64,
      )
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      nearHill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xFF1F3240), Color(0xFF121E28)]
              : const [Color(0xFF3D5A6C), Color(0xFF243847)],
        ).createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(covariant _GlassPreviewArtworkPainter oldDelegate) =>
      oldDelegate.dark != dark;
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
      trailing: _PaperSwitchControl(
        touchAreaKey: ValueKey('$title-switch-touch-area'),
        value: value,
        onChanged: onChanged,
        semanticLabel: title,
      ),
      onTap: onDetails ?? (onChanged == null ? null : () => onChanged!(!value)),
    );
  }
}

class _PaperSwitchControl extends StatelessWidget {
  const _PaperSwitchControl({
    required this.touchAreaKey,
    required this.value,
    required this.onChanged,
    required this.semanticLabel,
  });

  final Key touchAreaKey;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final inkMode = DisplayPreferencesScope.maybeOf(context)?.isInkMode ?? false;
    return Semantics(
      enabled: onChanged != null,
      toggled: value,
      label: semanticLabel,
      child: SizedBox(
        key: touchAreaKey,
        width: 56,
        height: 44,
        child: Align(
          alignment: Alignment.centerRight,
          child: ExcludeSemantics(
            child: GlassSwitch(
              value: value,
              onChanged: onChanged,
              width: 56,
              height: 25,
              activeColor: inkMode ? colors.onSurface : colors.primary,
              inactiveColor: inkMode
                  ? colors.outlineVariant
                  : colors.outlineVariant.withValues(alpha: 0.55),
              thumbColor: inkMode ? colors.surface : Colors.white,
              useOwnLayer: true,
              settings: moyueGlassSettings(context),
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 18),
    child: Card(child: Column(children: children)),
  );
}
