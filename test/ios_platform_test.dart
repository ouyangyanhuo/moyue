import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/services/image_compression_service.dart';
import 'package:moyue_application/widgets/moyue_switch.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

import 'support/settings.dart';

final class _LegacyDisplayController extends Fake
    implements DisplayModeController {}

final class _DelayedPreferences extends InMemorySharedPreferencesAsync {
  _DelayedPreferences() : super.empty();

  final started = Completer<void>();
  final release = Completer<void>();
  bool rejectUndo = false;

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) async {
    if (!started.isCompleted) {
      started.complete();
      await release.future;
    } else if (rejectUndo) {
      throw PlatformException(code: 'storage');
    }
    return super.setString(key, value, options);
  }
}

final class _UnavailablePreferences extends InMemorySharedPreferencesAsync {
  _UnavailablePreferences() : super.empty();

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) async => throw PlatformException(code: 'storage');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  const system = MethodChannel('com.moyue.application/system');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    messenger.setMockMethodCallHandler(system, (call) async {
      calls.add(call);
      if (call.method == 'compressImage') {
        return Uint8List.fromList('RIFF0000WEBP'.codeUnits);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(system, null));
  });

  test('旧显示控制器无需实现待生效模式的通知接口', () {
    final DisplayModeController display = _LegacyDisplayController();
    expect(display.savedMode.value, isNull);
  });

  testWidgets('iOS 保存墨模式期间释放控制器仍能写入下次启动的偏好', (tester) async {
    final display = MoyueDisplayPreferences();
    final saving = display.saveModePreference(ReadingDisplayMode.ink);
    display.dispose();
    await saving;

    final fresh = MoyueDisplayPreferences();
    addTearDown(fresh.dispose);
    await fresh.load(includeSystemAppearance: false);
    expect(fresh.mode, ReadingDisplayMode.ink);
  }, variant: ios);

  testWidgets('iOS 较早的墨模式写入不会覆盖随后立即设置的模式', (tester) async {
    final preferences = _DelayedPreferences();
    SharedPreferencesAsyncPlatform.instance = preferences;
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final first = display.saveModePreference(ReadingDisplayMode.ink);
    await preferences.started.future;
    final latest = display.setMode(ReadingDisplayMode.paper);
    preferences.release.complete();
    await Future.wait([first, latest]);
    expect(display.savedMode.value, isNull);
    final fresh = MoyueDisplayPreferences();
    addTearDown(fresh.dispose);
    await fresh.load(includeSystemAppearance: false);
    expect(fresh.mode, ReadingDisplayMode.paper);
  }, variant: ios);

  testWidgets('iOS 恢复前台读到的旧值不会回滚刚设置的模式', (tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final refresh = display.load(includeSystemAppearance: false);
    final setting = display.setMode(ReadingDisplayMode.ink);
    await Future.wait([refresh, setting]);
    expect(display.mode, ReadingDisplayMode.ink);
    expect(display.savedMode.value, isNull);
  }, variant: ios);

  testWidgets('iOS 连续保存后撤回失败仍保留上次写入的选择', (tester) async {
    final preferences = _DelayedPreferences()..rejectUndo = true;
    SharedPreferencesAsyncPlatform.instance = preferences;
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final first = display.saveModePreference(ReadingDisplayMode.ink);
    await preferences.started.future;
    final undo = expectLater(
      display.saveModePreference(ReadingDisplayMode.paper),
      throwsA(isA<PlatformException>()),
    );
    preferences.release.complete();
    await Future.wait([first, undo]);
    expect(display.mode, ReadingDisplayMode.paper);
    expect(display.savedMode.value, ReadingDisplayMode.ink);
    preferences.rejectUndo = false;
    await display.saveModePreference(ReadingDisplayMode.paper);
    expect(display.savedMode.value, isNull);
  }, variant: ios);

  testWidgets('iOS 只提供能执行的阅读缓存清理，保留图片设置', (tester) async {
    await pumpSettingsPage(tester);
    await scrollSettingsUntilVisible(tester, find.text('清空缓存'));
    expect(find.text('清空全部数据'), findsNothing);
    expect(find.text('图片压缩'), findsOneWidget);
    await tester.tap(find.text('清空缓存'));
    await tester.pumpAndSettle();
    expect(find.textContaining('书签'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
  }, variant: ios);

  testWidgets('iOS 主题颜色提供调色盘，不显示 Android 壁纸取色选项', (tester) async {
    await pumpSettingsPage(tester);
    await tester.tap(find.text('主题颜色'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Android'), findsNothing);
    expect(find.textContaining('莫奈取色'), findsNothing);
    expect(find.byTooltip('自定义颜色'), findsOneWidget);
    await tester.tap(find.byTooltip('自定义颜色'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('custom-color-wheel')), findsOneWidget);
  }, variant: ios);

  testWidgets('iOS 选择字号后立即生效且不请求进程重启', (tester) async {
    final display = await pumpSettingsPage(tester);
    await scrollSettingsUntilVisible(tester, find.text('字体大小'));
    await tester.tap(find.text('字体大小'));
    await tester.pumpAndSettle();
    expect(find.textContaining('需要重启'), findsNothing);
    expect(find.textContaining('100%，应用后立即生效'), findsOneWidget);
    await tester.drag(
      find.byKey(const ValueKey('app-font-size-wheel')),
      const Offset(0, -56),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '应用'));
    await tester.pumpAndSettle();
    expect(display.effectiveAppFontScale, 1.1);
    final fresh = MoyueDisplayPreferences();
    addTearDown(fresh.dispose);
    await fresh.load();
    expect(fresh.effectiveAppFontScale, 1.1);
    expect(find.text('应用并重启'), findsNothing);
    expect(calls, isEmpty);
  }, variant: ios);

  testWidgets('iOS 保存墨模式不会请求 Android 重启或在恢复前台时热切换', (tester) async {
    final display = await pumpSettingsPage(tester);
    await tester.tap(find.byKey(const ValueKey('墨模式-switch-touch-area')));
    await tester.pumpAndSettle();
    expect(find.text('应用并重启'), findsNothing);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(display.isInkMode, isFalse);
    await display.load();
    expect(display.isInkMode, isFalse);
    final fresh = MoyueDisplayPreferences();
    addTearDown(fresh.dispose);
    await fresh.load();
    expect(fresh.isInkMode, isTrue);
    expect(calls, isEmpty);
  }, variant: ios);

  testWidgets('iOS 墨模式开关显示下次启动的选择，可在详情中撤回', (tester) async {
    final display = await pumpSettingsPage(tester);
    final switches = find.byWidgetPredicate(
      (widget) => widget is MoyueSwitch && widget.semanticLabel == '墨模式',
    );
    await tester.tap(find.byKey(const ValueKey('墨模式-switch-touch-area')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(tester.widget<MoyueSwitch>(switches).value, isTrue);
    expect(find.text('重启墨阅后生效'), findsOneWidget);
    expect(display.isInkMode, isFalse);
    await tester.tap(find.text('墨模式'));
    await tester.pumpAndSettle();
    expect(tester.widget<MoyueSwitch>(switches.last).value, isTrue);
    await tester.tap(
      find.byKey(const ValueKey('墨模式-detail-switch-touch-area')),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<MoyueSwitch>(switches.last).value, isFalse);
    expect(find.text('重启墨阅后生效'), findsNothing);
    expect(find.text('需要重启墨阅'), findsNothing);
    final fresh = MoyueDisplayPreferences();
    addTearDown(fresh.dispose);
    await fresh.load();
    expect(fresh.isInkMode, isFalse);
    expect(calls, isEmpty);
  }, variant: ios);

  testWidgets('iOS 墨模式写入失败时保留原值并提示', (tester) async {
    SharedPreferencesAsyncPlatform.instance = _UnavailablePreferences();
    final display = await pumpSettingsPage(tester);
    await tester.tap(find.byKey(const ValueKey('墨模式-switch-touch-area')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('操作失败，请稍后重试'), findsOneWidget);
    expect(find.text('重启墨阅后生效'), findsNothing);
    expect(display.isInkMode, isFalse);
    expect(display.savedMode.value, isNull);
    expect(calls, isEmpty);
  }, variant: ios);

  testWidgets('iOS 通过原生通道压缩静态图片，原图档跳过压缩', (tester) async {
    final service = ImageCompressionService();
    final bytes = Uint8List(100 * 1024);
    final result = await service.compress(bytes: bytes, extension: 'jpg');
    expect(result.compressed, isTrue);
    expect(result.extension, 'webp');
    expect(calls.single.method, 'compressImage');
    expect(calls.single.arguments['quality'], 75);
    expect(calls.single.arguments['maxDimension'], 1920);
    service.updatePreset(MoyueImageCompressionPreset.original);
    expect(
      (await service.compress(bytes: bytes, extension: 'jpg')).bytes,
      same(bytes),
    );
    expect(calls, hasLength(1));
  }, variant: ios);
}
