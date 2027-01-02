import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:moyue_application/core/display/moyue_code_theme_registry.dart';
import 'package:moyue_application/core/display/moyue_markdown_theme_registry.dart';
import 'package:moyue_application/core/display/system_appearance.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum ReadingDisplayMode { paper, ink }

enum MoyueThemePreference { system, light, dark }

enum MoyueLocalePreference { system, chinese, english }

enum MoyueFontFamily { system, claude, rounded, ink }

enum MarkdownEditorMode { live, source }

enum MoyuePaperStyle { daolin, cotton, xuan }

@immutable
class MoyuePaperAppearance {
  const MoyuePaperAppearance({
    this.style = MoyuePaperStyle.daolin,
    this.strength = defaultStrength,
  });

  static const double defaultStrength = 0.60;

  final MoyuePaperStyle style;

  /// Normalized paper texture intensity in `0.0 .. 1.0` (`0% .. 100%`).
  final double strength;

  MoyuePaperAppearance copyWith({MoyuePaperStyle? style, double? strength}) =>
      MoyuePaperAppearance(
        style: style ?? this.style,
        strength: strength ?? this.strength,
      );

  @override
  bool operator ==(Object other) =>
      other is MoyuePaperAppearance &&
      other.style == style &&
      other.strength == strength;

  @override
  int get hashCode => Object.hash(style, strength);
}

enum MoyueImageCompressionPreset {
  original(quality: 100, maxDimension: 0),
  high(quality: 90, maxDimension: 2560),
  balanced(quality: 75, maxDimension: 1920),
  compact(quality: 60, maxDimension: 1280);

  const MoyueImageCompressionPreset({
    required this.quality,
    required this.maxDimension,
  });

  final int quality;
  final int maxDimension;

  bool get enabled => this != original;
}

/// A small boundary that can later be backed by platform e-ink controls.
abstract interface class DisplayModeController implements Listenable {
  ReadingDisplayMode get mode;
  bool get isInkMode;
  bool get reduceMotion;
  bool get glassFusion;

  /// 生效值：墨模式强制减少动态效果，接管用户偏好。
  bool get effectiveReduceMotion;
  bool get leftHandedMode;
  ValueListenable<bool> get leftHandedModeChanges;
  double get glassOpacity;
  ValueListenable<double> get glassOpacityChanges;
  MoyuePaperStyle get paperStyle;
  double get paperTextureStrength;
  ValueListenable<MoyuePaperAppearance> get paperAppearanceChanges;
  bool get htmlWebViewEnabled;
  bool get saveRssImagesLocally;
  MoyueImageCompressionPreset get imageCompressionPreset;
  double get appFontScale;
  MoyueThemePreference get themePreference;
  MoyueLocalePreference get localePreference;
  MoyueFontFamily get appFontFamily;
  MoyueFontFamily get effectiveAppFontFamily;
  double get effectiveAppFontScale;
  String get effectiveMarkdownThemeId;
  String get effectiveCodeThemeId;
  String get markdownThemeId;
  String get codeThemeId;
  MarkdownEditorMode get markdownEditorMode;
  bool get dynamicColorSupported;
  bool get useDynamicColor;
  int get effectiveSeedArgb;
  int get customSeedArgb;

  Future<void> setMode(ReadingDisplayMode mode);

  /// 保存下次启动的模式，不修改本次运行的主题。
  ///
  /// 供需要重启才能生效的切换使用（如墨模式）：先落盘偏好再重启，
  /// 由新的引擎在启动时通过 [load] 应用，避免运行时热切换。
  Future<void> saveModePreference(ReadingDisplayMode mode);
  void setReduceMotion(bool value);
  void setGlassFusion(bool value);
  void setLeftHandedMode(bool value);
  void setHtmlWebViewEnabled(bool value);
  void setSaveRssImagesLocally(bool value);
  void setImageCompressionPreset(MoyueImageCompressionPreset value);
  Future<void> setAppFontScale(double value);
  void setGlassOpacity(double value);
  Future<void> saveGlassOpacity();
  void setPaperStyle(MoyuePaperStyle value);
  void setPaperTextureStrength(double value);
  Future<void> savePaperTextureStrength();
  void setThemePreference(MoyueThemePreference value);
  void setLocalePreference(MoyueLocalePreference value);
  void setAppFontFamily(MoyueFontFamily value);
  void setMarkdownThemeId(String value);
  void setCodeThemeId(String value);
  void setMarkdownEditorMode(MarkdownEditorMode value);
  void setUseDynamicColor(bool value);
  void setCustomSeedArgb(int value);
}

/// Controllers without a next-launch preference keep showing the active mode.
extension SavedDisplayMode on DisplayModeController {
  ValueListenable<ReadingDisplayMode?> get savedMode => switch (this) {
    MoyueDisplayPreferences preferences => preferences._savedMode,
    _ => const AlwaysStoppedAnimation<ReadingDisplayMode?>(null),
  };
}

class MoyueDisplayPreferences extends ChangeNotifier
    implements DisplayModeController {
  static ValueChanged<MoyueImageCompressionPreset>? _imageCompressionSync;

  /// Registers a callback invoked whenever the image compression preset is
  /// loaded or changed, keeping [core/display] decoupled from [services/].
  static void registerImageCompressionSync(
    ValueChanged<MoyueImageCompressionPreset>? sync,
  ) {
    _imageCompressionSync = sync;
  }

  /// Maximum actual tint opacity for Liquid Glass surfaces (maps to 100% UI).
  static const double maxGlassOpacity = 0.65;

  ReadingDisplayMode _mode = ReadingDisplayMode.paper;
  final _savedMode = ValueNotifier<ReadingDisplayMode?>(null);
  Future<void> _modeWrites = Future<void>.value();
  ReadingDisplayMode? _storedModeDuringWrite;
  bool _disposed = false;
  bool _reduceMotion = false;
  bool _glassFusion = false;
  final _leftHandedMode = ValueNotifier<bool>(false);
  bool _htmlWebViewEnabled = false;
  bool _saveRssImagesLocally = true;
  MoyueImageCompressionPreset _imageCompressionPreset =
      MoyueImageCompressionPreset.balanced;
  double _appFontScale = 1;
  final _glassOpacity = ValueNotifier<double>(0);
  bool _glassOpacityEdited = false;
  Future<void> _glassOpacityWrite = Future<void>.value();
  final _paperAppearance = ValueNotifier<MoyuePaperAppearance>(
    const MoyuePaperAppearance(),
  );
  bool _paperAppearanceEdited = false;
  Future<void> _paperAppearanceWrite = Future<void>.value();
  MoyueThemePreference _themePreference = MoyueThemePreference.system;
  MoyueLocalePreference _localePreference = MoyueLocalePreference.system;
  MoyueFontFamily _appFontFamily = MoyueFontFamily.system;
  String _markdownThemeId = MoyueMarkdownThemeRegistry.defaultThemeId;
  String _codeThemeId = MoyueCodeThemeRegistry.defaultThemeId;
  MarkdownEditorMode _markdownEditorMode = MarkdownEditorMode.live;
  bool _dynamicColorSupported = false;
  bool _useDynamicColor = false;
  int? _dynamicSeedArgb;
  static const _defaultCustomSeedArgb = 0xFFC3C6B8;
  static const _legacyDefaultSeedArgb = 0xFFBBBEAE;

  int _customSeedArgb = _defaultCustomSeedArgb;

  static const _htmlWebViewKey = 'reader.html_webview_enabled';
  static const _saveRssImagesLocallyKey = 'rss.save_images_locally';
  static const _imageCompressionPresetKey = 'storage.image_compression';
  static const _displayModeKey = 'display.reading_mode';
  static const _reduceMotionKey = 'display.reduce_motion';
  static const _glassFusionKey = 'display.glass_fusion';
  static const _leftHandedModeKey = 'interaction.left_handed_mode';
  static const _appFontScaleKey = 'display.app_font_scale';
  static const _glassOpacityKey = 'display.glass_opacity';
  static const _paperStyleKey = 'display.paper_style';
  static const _paperTextureStrengthKey = 'display.paper_texture_strength';
  static const _themePreferenceKey = 'display.theme_preference';
  static const _localePreferenceKey = 'i18n.locale_preference';
  static const _fontFamilyKey = 'display.app_font_family';
  static const _markdownStyleKey = 'reader.markdown_style';
  static const _codeBlockStyleKey = 'reader.code_block_style';
  static const _markdownEditorModeKey = 'editor.markdown_mode';
  static const _useDynamicColorKey = 'display.use_dynamic_color';
  static const _customSeedArgbKey = 'display.custom_seed_argb';
  static const _cachedDynamicSeedArgbKey = 'display.cached_dynamic_seed_argb';
  static const _preferenceKeys = {
    _htmlWebViewKey,
    _saveRssImagesLocallyKey,
    _imageCompressionPresetKey,
    _displayModeKey,
    _reduceMotionKey,
    _glassFusionKey,
    _leftHandedModeKey,
    _appFontScaleKey,
    _glassOpacityKey,
    _paperStyleKey,
    _paperTextureStrengthKey,
    _themePreferenceKey,
    _localePreferenceKey,
    _fontFamilyKey,
    _markdownStyleKey,
    _codeBlockStyleKey,
    _markdownEditorModeKey,
    _useDynamicColorKey,
    _customSeedArgbKey,
    _cachedDynamicSeedArgbKey,
  };

  @override
  ReadingDisplayMode get mode => _mode;
  @override
  bool get isInkMode => _mode == ReadingDisplayMode.ink;
  @override
  bool get reduceMotion => _reduceMotion;
  @override
  bool get glassFusion => _glassFusion;
  @override
  bool get effectiveReduceMotion => _reduceMotion || isInkMode;
  @override
  bool get leftHandedMode => _leftHandedMode.value;
  @override
  ValueListenable<bool> get leftHandedModeChanges => _leftHandedMode;
  @override
  double get glassOpacity => _glassOpacity.value;
  @override
  ValueListenable<double> get glassOpacityChanges => _glassOpacity;
  @override
  MoyuePaperStyle get paperStyle => _paperAppearance.value.style;
  @override
  double get paperTextureStrength => _paperAppearance.value.strength;
  @override
  ValueListenable<MoyuePaperAppearance> get paperAppearanceChanges =>
      _paperAppearance;
  @override
  bool get htmlWebViewEnabled => _htmlWebViewEnabled;
  @override
  bool get saveRssImagesLocally => _saveRssImagesLocally;
  @override
  MoyueImageCompressionPreset get imageCompressionPreset =>
      _imageCompressionPreset;
  @override
  double get appFontScale => _appFontScale;
  @override
  MoyueThemePreference get themePreference => _themePreference;
  @override
  MoyueLocalePreference get localePreference => _localePreference;
  @override
  MoyueFontFamily get appFontFamily => _appFontFamily;
  @override
  MoyueFontFamily get effectiveAppFontFamily =>
      isInkMode ? MoyueFontFamily.ink : _appFontFamily;
  @override
  double get effectiveAppFontScale => isInkMode ? 1 : _appFontScale;
  @override
  String get effectiveMarkdownThemeId =>
      isInkMode ? 'moyue-ink' : _markdownThemeId;
  @override
  String get effectiveCodeThemeId => isInkMode ? 'moyue-ink' : _codeThemeId;
  @override
  String get markdownThemeId => _markdownThemeId;
  @override
  String get codeThemeId => _codeThemeId;
  @override
  MarkdownEditorMode get markdownEditorMode => _markdownEditorMode;

  @override
  bool get dynamicColorSupported => _dynamicColorSupported;
  @override
  bool get useDynamicColor => _useDynamicColor;
  @override
  int get customSeedArgb => _customSeedArgb;
  @override
  int get effectiveSeedArgb => _useDynamicColor && _dynamicSeedArgb != null
      ? _dynamicSeedArgb!
      : _customSeedArgb;
  Locale? get locale => switch (_localePreference) {
    MoyueLocalePreference.system => null,
    MoyueLocalePreference.chinese => const Locale('zh'),
    MoyueLocalePreference.english => const Locale('en'),
  };

  Future<void> load({bool includeSystemAppearance = true}) async {
    try {
      // A foreground refresh must not apply a next-launch choice or a stale
      // read that overlapped a mode write, even when the user undid it.
      final modeWrites = _modeWrites;
      final keepMode =
          _savedMode.value != null || _storedModeDuringWrite != null;
      final preferences = SharedPreferencesAsync();
      final Map<String, Object?> values;
      SystemAppearance? appearance;
      if (includeSystemAppearance) {
        final (loadedValues, loadedAppearance) = await (
          preferences.getAll(allowList: _preferenceKeys),
          SystemAppearanceService.load(),
        ).wait;
        values = loadedValues;
        appearance = loadedAppearance;
      } else {
        values = await preferences.getAll(allowList: _preferenceKeys);
      }
      if (_disposed) return;
      T? read<T>(String key) {
        final value = values[key];
        return value is T ? value : null;
      }

      final modeValue = keepMode || modeWrites != _modeWrites
          ? _mode
          : _enumByName(
              ReadingDisplayMode.values,
              read<String>(_displayModeKey),
              ReadingDisplayMode.paper,
            );
      final htmlValue = read<bool>(_htmlWebViewKey) ?? false;
      final saveRssImagesValue = read<bool>(_saveRssImagesLocallyKey) ?? true;
      final imageCompressionValue = _enumByName(
        MoyueImageCompressionPreset.values,
        read<String>(_imageCompressionPresetKey),
        MoyueImageCompressionPreset.balanced,
      );
      final reduceMotionValue = read<bool>(_reduceMotionKey) ?? false;
      final glassFusionValue = read<bool>(_glassFusionKey) ?? false;
      final leftHandedModeValue = read<bool>(_leftHandedModeKey) ?? false;
      final fontValue = read<num>(_appFontScaleKey)?.toDouble() ?? 1.0;
      final storedOpacity = read<num>(_glassOpacityKey)?.toDouble() ?? 0.0;
      final paperStyleValue = _enumByName(
        MoyuePaperStyle.values,
        read<String>(_paperStyleKey),
        MoyuePaperStyle.daolin,
      );
      final storedPaperStrength =
          read<num>(_paperTextureStrengthKey)?.toDouble() ??
          MoyuePaperAppearance.defaultStrength;
      final themeValue = _enumByName(
        MoyueThemePreference.values,
        read<String>(_themePreferenceKey),
        MoyueThemePreference.system,
      );
      final localeValue = _enumByName(
        MoyueLocalePreference.values,
        read<String>(_localePreferenceKey),
        MoyueLocalePreference.system,
      );
      final familyValue = _enumByName(
        MoyueFontFamily.values,
        read<String>(_fontFamilyKey),
        MoyueFontFamily.system,
      );
      final markdownThemeValue = MoyueMarkdownThemeRegistry.migrateLegacyId(
        read<String>(_markdownStyleKey),
      );
      final codeThemeValue = MoyueCodeThemeRegistry.migrateLegacyId(
        read<String>(_codeBlockStyleKey),
      );
      final editorMode = _enumByName(
        MarkdownEditorMode.values,
        read<String>(_markdownEditorModeKey),
        MarkdownEditorMode.live,
      );
      final useDynamicValue = read<bool>(_useDynamicColorKey) ?? false;
      final storedCustomSeed = read<int>(_customSeedArgbKey);
      final cachedDynamicSeed = read<int>(_cachedDynamicSeedArgbKey);
      final customSeedValue = storedCustomSeed == _legacyDefaultSeedArgb
          ? _defaultCustomSeedArgb
          : storedCustomSeed ?? _defaultCustomSeedArgb;
      if (storedCustomSeed == _legacyDefaultSeedArgb) {
        unawaited(_saveInt(_customSeedArgbKey, customSeedValue));
      }
      final nextFont = fontValue.clamp(0.8, 1.4);
      // A foreground refresh may overlap with an active slider drag.
      final nextOpacity = _glassOpacityEdited
          ? glassOpacity
          : storedOpacity.isFinite
          ? storedOpacity.clamp(0.0, maxGlassOpacity)
          : 0.0;
      final nextPaperAppearance = _paperAppearanceEdited
          ? _paperAppearance.value
          : MoyuePaperAppearance(
              style: paperStyleValue,
              strength: storedPaperStrength.isFinite
                  ? storedPaperStrength.clamp(0.0, 1.0)
                  : MoyuePaperAppearance.defaultStrength,
            );
      final nextDynamicSupported =
          appearance?.dynamicColorSupported ?? _dynamicColorSupported;
      final nextDynamicSeed = appearance != null
          ? appearance.seedArgb
          : (_dynamicSeedArgb ?? cachedDynamicSeed);
      if (appearance?.seedArgb case final liveSeed?
          when liveSeed != cachedDynamicSeed) {
        unawaited(_saveInt(_cachedDynamicSeedArgbKey, liveSeed));
      }
      final changed =
          _mode != modeValue ||
          _htmlWebViewEnabled != htmlValue ||
          _saveRssImagesLocally != saveRssImagesValue ||
          _imageCompressionPreset != imageCompressionValue ||
          _reduceMotion != reduceMotionValue ||
          _glassFusion != glassFusionValue ||
          _leftHandedMode.value != leftHandedModeValue ||
          _appFontScale != nextFont ||
          _themePreference != themeValue ||
          _localePreference != localeValue ||
          _appFontFamily != familyValue ||
          _markdownThemeId != markdownThemeValue ||
          _codeThemeId != codeThemeValue ||
          _markdownEditorMode != editorMode ||
          _useDynamicColor != useDynamicValue ||
          _customSeedArgb != customSeedValue ||
          _dynamicColorSupported != nextDynamicSupported ||
          _dynamicSeedArgb != nextDynamicSeed;
      _mode = modeValue;
      _htmlWebViewEnabled = htmlValue;
      _saveRssImagesLocally = saveRssImagesValue;
      _imageCompressionPreset = imageCompressionValue;
      _imageCompressionSync?.call(imageCompressionValue);
      _reduceMotion = reduceMotionValue;
      _glassFusion = glassFusionValue;
      _appFontScale = nextFont;
      _themePreference = themeValue;
      _localePreference = localeValue;
      _appFontFamily = familyValue;
      _markdownThemeId = markdownThemeValue;
      _codeThemeId = codeThemeValue;
      _markdownEditorMode = editorMode;
      _useDynamicColor = useDynamicValue;
      _customSeedArgb = customSeedValue;
      _dynamicColorSupported = nextDynamicSupported;
      _dynamicSeedArgb = nextDynamicSeed;
      _glassOpacity.value = nextOpacity;
      _paperAppearance.value = nextPaperAppearance;
      _leftHandedMode.value = leftHandedModeValue;
      if (changed) notifyListeners();
    } on Object {
      // 测试环境或平台存储暂不可用时保留安全的原生 HTML 默认值。
    }
  }

  /// Fetches live Android Monet wallpaper appearance after the first frame so
  /// cold start never blocks the splash screen on WallpaperManager IPC.
  Future<void> refreshSystemAppearance() async {
    try {
      final appearance = await SystemAppearanceService.load();
      final changed =
          _dynamicColorSupported != appearance.dynamicColorSupported ||
          _dynamicSeedArgb != appearance.seedArgb;
      final seedChanged = _dynamicSeedArgb != appearance.seedArgb;
      _dynamicColorSupported = appearance.dynamicColorSupported;
      _dynamicSeedArgb = appearance.seedArgb;
      if (seedChanged && appearance.seedArgb != null) {
        unawaited(_saveInt(_cachedDynamicSeedArgbKey, appearance.seedArgb!));
      }
      if (changed) notifyListeners();
    } on Object {
      // Keep the cached or default seed if the platform channel is unavailable.
    }
  }

  @override
  Future<void> setMode(ReadingDisplayMode mode) async {
    if (_mode == mode &&
        _savedMode.value == null &&
        _storedModeDuringWrite == null) {
      return;
    }
    final saving = saveModePreference(mode);
    _mode = mode;
    _savedMode.value = null;
    notifyListeners();
    try {
      await saving;
    } on Object {
      // As with the other live preferences, keep the running app's choice.
    }
  }

  @override
  Future<void> saveModePreference(ReadingDisplayMode mode) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return _saveString(_displayModeKey, mode.name);
    }
    // Serialize iOS writes. Only the last request publishes the value that
    // reached storage, so a failed undo keeps the previous successful choice.
    final previous = _modeWrites;
    final finished = Completer<void>();
    _modeWrites = finished.future;
    _storedModeDuringWrite ??= _savedMode.value ?? _mode;
    try {
      await previous;
      await SharedPreferencesAsync().setString(_displayModeKey, mode.name);
      _storedModeDuringWrite = mode;
    } finally {
      finished.complete();
      if (_modeWrites == finished.future) {
        final stored = _storedModeDuringWrite;
        _storedModeDuringWrite = null;
        if (!_disposed) _savedMode.value = stored == _mode ? null : stored;
      }
    }
  }

  @override
  void setReduceMotion(bool value) {
    if (_reduceMotion == value) return;
    _reduceMotion = value;
    notifyListeners();
    unawaited(_saveBool(_reduceMotionKey, value));
  }

  @override
  void setGlassFusion(bool value) {
    if (_glassFusion == value) return;
    _glassFusion = value;
    notifyListeners();
    unawaited(_saveBool(_glassFusionKey, value));
  }

  @override
  void setLeftHandedMode(bool value) {
    if (_leftHandedMode.value == value) return;
    _leftHandedMode.value = value;
    notifyListeners();
    unawaited(_saveBool(_leftHandedModeKey, value));
  }

  @override
  void setHtmlWebViewEnabled(bool value) {
    if (_htmlWebViewEnabled == value) return;
    _htmlWebViewEnabled = value;
    notifyListeners();
    unawaited(_saveBool(_htmlWebViewKey, value));
  }

  @override
  void setSaveRssImagesLocally(bool value) {
    if (_saveRssImagesLocally == value) return;
    _saveRssImagesLocally = value;
    notifyListeners();
    unawaited(_saveBool(_saveRssImagesLocallyKey, value));
  }

  @override
  void setImageCompressionPreset(MoyueImageCompressionPreset value) {
    if (_imageCompressionPreset == value) return;
    _imageCompressionPreset = value;
    _imageCompressionSync?.call(value);
    notifyListeners();
    unawaited(_saveString(_imageCompressionPresetKey, value.name));
  }

  @override
  Future<void> setAppFontScale(double value) async {
    final next = value.clamp(0.8, 1.4);
    if (_appFontScale == next) return;
    _appFontScale = next;
    notifyListeners();
    await _saveDouble(_appFontScaleKey, next);
  }

  @override
  void setGlassOpacity(double value) {
    if (!value.isFinite) return;
    final next = value.clamp(0.0, maxGlassOpacity);
    if (glassOpacity == next) return;
    _glassOpacityEdited = true;
    _glassOpacity.value = next;
  }

  @override
  Future<void> saveGlassOpacity() {
    final value = glassOpacity;
    return _glassOpacityWrite = _glassOpacityWrite.then(
      (_) => _saveDouble(_glassOpacityKey, value),
    );
  }

  @override
  void setPaperStyle(MoyuePaperStyle value) {
    if (paperStyle == value) return;
    _paperAppearanceEdited = true;
    _paperAppearance.value = _paperAppearance.value.copyWith(style: value);
    unawaited(_saveString(_paperStyleKey, value.name));
  }

  @override
  void setPaperTextureStrength(double value) {
    if (!value.isFinite) return;
    final next = value.clamp(0.0, 1.0);
    if (paperTextureStrength == next) return;
    _paperAppearanceEdited = true;
    _paperAppearance.value = _paperAppearance.value.copyWith(strength: next);
  }

  @override
  Future<void> savePaperTextureStrength() {
    final value = paperTextureStrength;
    return _paperAppearanceWrite = _paperAppearanceWrite.then(
      (_) => _saveDouble(_paperTextureStrengthKey, value),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _savedMode.dispose();
    _leftHandedMode.dispose();
    _glassOpacity.dispose();
    _paperAppearance.dispose();
    super.dispose();
  }

  @override
  void setThemePreference(MoyueThemePreference value) {
    if (_themePreference == value) return;
    _themePreference = value;
    notifyListeners();
    unawaited(_saveString(_themePreferenceKey, value.name));
  }

  @override
  void setLocalePreference(MoyueLocalePreference value) {
    if (_localePreference == value) return;
    _localePreference = value;
    notifyListeners();
    unawaited(_saveString(_localePreferenceKey, value.name));
  }

  @override
  void setAppFontFamily(MoyueFontFamily value) {
    if (_appFontFamily == value) return;
    _appFontFamily = value;
    notifyListeners();
    unawaited(_saveString(_fontFamilyKey, value.name));
  }

  @override
  void setMarkdownThemeId(String value) {
    final next = value.trim();
    if (next.isEmpty || _markdownThemeId == next) return;
    _markdownThemeId = next;
    notifyListeners();
    unawaited(_saveString(_markdownStyleKey, next));
  }

  @override
  void setCodeThemeId(String value) {
    final next = value.trim();
    if (next.isEmpty || _codeThemeId == next) return;
    _codeThemeId = next;
    notifyListeners();
    unawaited(_saveString(_codeBlockStyleKey, next));
  }

  @override
  void setMarkdownEditorMode(MarkdownEditorMode value) {
    if (_markdownEditorMode == value) return;
    _markdownEditorMode = value;
    notifyListeners();
    unawaited(_saveString(_markdownEditorModeKey, value.name));
  }

  @override
  void setUseDynamicColor(bool value) {
    if (_useDynamicColor == value) return;
    _useDynamicColor = value;
    notifyListeners();
    unawaited(_saveBool(_useDynamicColorKey, value));
  }

  @override
  void setCustomSeedArgb(int value) {
    final next = value | 0xFF000000;
    if (_customSeedArgb == next && !_useDynamicColor) return;
    _customSeedArgb = next;
    _useDynamicColor = false;
    notifyListeners();
    unawaited(_saveInt(_customSeedArgbKey, next));
    unawaited(_saveBool(_useDynamicColorKey, false));
  }

  Future<void> _saveDouble(String key, double value) async {
    try {
      await SharedPreferencesAsync().setDouble(key, value);
    } on Object {
      // 当前进程状态仍保持有效。
    }
  }

  Future<void> _saveString(String key, String value) async {
    try {
      await SharedPreferencesAsync().setString(key, value);
    } on Object {
      // 当前进程状态仍保持有效。
    }
  }

  Future<void> _saveBool(String key, bool value) async {
    try {
      await SharedPreferencesAsync().setBool(key, value);
    } on Object {
      // 当前进程状态仍保持有效。
    }
  }

  Future<void> _saveInt(String key, int value) async {
    try {
      await SharedPreferencesAsync().setInt(key, value);
    } on Object {
      // 当前进程状态仍保持有效。
    }
  }

  static T _enumByName<T extends Enum>(
    List<T> values,
    String? name,
    T fallback,
  ) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    return fallback;
  }
}

/// Returns a zero duration when Moyue's reduce-motion preference is enabled.
/// Custom animations use this in addition to Flutter's global
/// `MediaQuery.disableAnimations` accessibility signal.
bool moyueReduceMotionOf(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ||
    (DisplayPreferencesScope.maybeOf(context)?.effectiveReduceMotion ?? false);

Duration moyueMotionDuration(BuildContext context, Duration normal) =>
    moyueReduceMotionOf(context) ? Duration.zero : normal;

AnimationStyle moyueSheetAnimationStyle(BuildContext context) {
  final isDesktop = switch (defaultTargetPlatform) {
    TargetPlatform.macOS ||
    TargetPlatform.windows ||
    TargetPlatform.linux => true,
    TargetPlatform.android ||
    TargetPlatform.iOS ||
    TargetPlatform.fuchsia => false,
  };
  final openDuration = isDesktop
      ? const Duration(milliseconds: 260)
      : const Duration(milliseconds: 400);
  final closeDuration = isDesktop
      ? const Duration(milliseconds: 220)
      : const Duration(milliseconds: 340);
  return AnimationStyle(
    duration: moyueMotionDuration(context, openDuration),
    reverseDuration: moyueMotionDuration(context, closeDuration),
    curve: const Cubic(0.32, 0.72, 0, 1),
    reverseCurve: const Cubic(0.32, 0.72, 0, 1),
  );
}

class DisplayPreferencesScope extends StatelessWidget {
  const DisplayPreferencesScope({
    required this.controller,
    required this.child,
    super.key,
  });

  final DisplayModeController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) => _DisplayPreferencesNotifier(
    notifier: controller,
    child: _LeftHandedModeNotifier(
      notifier: controller.leftHandedModeChanges,
      child: _GlassOpacityNotifier(
        notifier: controller.glassOpacityChanges,
        child: _PaperAppearanceNotifier(
          notifier: controller.paperAppearanceChanges,
          child: child,
        ),
      ),
    ),
  );

  static DisplayModeController of(BuildContext context) {
    final controller = maybeOf(context);
    assert(controller != null, 'DisplayPreferencesScope is missing.');
    return controller!;
  }

  static DisplayModeController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_DisplayPreferencesNotifier>()
      ?.notifier;

  static bool isLeftHandedOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_LeftHandedModeNotifier>()
          ?.notifier
          ?.value ??
      false;

  static double glassOpacityOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_GlassOpacityNotifier>()
          ?.notifier
          ?.value ??
      0;

  static MoyuePaperAppearance paperAppearanceOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_PaperAppearanceNotifier>()
          ?.notifier
          ?.value ??
      const MoyuePaperAppearance();
}

class _DisplayPreferencesNotifier
    extends InheritedNotifier<DisplayModeController> {
  const _DisplayPreferencesNotifier({
    required super.notifier,
    required super.child,
  });
}

class _LeftHandedModeNotifier extends InheritedNotifier<ValueListenable<bool>> {
  const _LeftHandedModeNotifier({
    required super.notifier,
    required super.child,
  });
}

class _GlassOpacityNotifier extends InheritedNotifier<ValueListenable<double>> {
  const _GlassOpacityNotifier({required super.notifier, required super.child});
}

class _PaperAppearanceNotifier
    extends InheritedNotifier<ValueListenable<MoyuePaperAppearance>> {
  const _PaperAppearanceNotifier({
    required super.notifier,
    required super.child,
  });
}
