import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moyue_application/app/moyue_app.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/features/settings/app_update_prompt.dart';
import 'package:moyue_application/features/settings/settings_page.dart';
import 'package:moyue_application/services/app_update_service.dart';
import 'package:package_info_plus/package_info_plus.dart';

const _downloadUrl = 'https://example.com/moyue-universal.apk';

http.Response _release({
  int latestBuild = 120,
  int? minimumBuild = 100,
  bool forceUpdate = true,
  String downloadUrl = _downloadUrl,
  Object? releaseNotes,
}) => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'android': {
        'version': '1.1.1',
        'codename': '青竹',
        'buildNumber': latestBuild,
        'minSupportedBuildNumber': ?minimumBuild,
        'forceUpdate': forceUpdate,
        'downloadUrl': downloadUrl,
        'releaseNotes': ?releaseNotes,
      },
    }),
  ),
  200,
);

void _installBuild(int build) {
  PackageInfo.setMockInitialValues(
    appName: 'Moyue',
    packageName: 'com.moyue.application',
    version: '1.1.1',
    buildNumber: '$build',
    buildSignature: '',
  );
}

void main() {
  test(
    'uses the installed APK build number and applies the strict minimum',
    () async {
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        expect(
          request.url.toString(),
          'https://api.fmcf.cc/api/v3/s/build/moyue_update.json',
        );
        return _release();
      });
      addTearDown(client.close);
      final service = AppUpdateService(client: client);

      for (final (build, status) in [
        (121, AppUpdateStatus.latest),
        (120, AppUpdateStatus.latest),
        (100, AppUpdateStatus.available),
        (99, AppUpdateStatus.required),
      ]) {
        _installBuild(build);
        final check = await service.check();
        expect(check.status, status);
        expect(check.current?.buildNumber, build);
        expect(check.release?.codename, '青竹');
        expect(check.release?.downloadUrl, Uri.parse(_downloadUrl));
      }
    },
  );

  test('disabled enforcement, empty responses, and invalid configs do not require updates', () async {
    _installBuild(99);
    for (final (response, status) in [
      (_release(forceUpdate: false), AppUpdateStatus.available),
      (http.Response('', 200), AppUpdateStatus.unavailable),
      (http.Response('{"android":null}', 200), AppUpdateStatus.unavailable),
      (http.Response('', 404), AppUpdateStatus.failed),
      (_release(minimumBuild: 121), AppUpdateStatus.failed),
      (_release(downloadUrl: 'intent://download'), AppUpdateStatus.failed),
    ]) {
      final client = MockClient((_) async => response);
      final check = await AppUpdateService(client: client).check();
      client.close();
      expect(check.status, status);
      expect(check.current?.buildNumber, 99);
    }
  });

  testWidgets(
    'the About sheet shares the startup request and opens the APK link externally',
    (tester) async {
      _installBuild(100);
      final response = Completer<http.Response>();
      var requests = 0;
      final client = MockClient((_) {
        requests++;
        return response.future;
      });
      addTearDown(client.close);
      final prompt = AppUpdatePrompt(service: AppUpdateService(client: client));
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      final messenger = tester.binding.defaultBinaryMessenger;
      const launcher = MethodChannel('plugins.flutter.io/url_launcher');
      MethodCall? launched;
      messenger.setMockMethodCallHandler(launcher, (call) async {
        launched = call;
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));
      final key = GlobalKey<SettingsPageState>();

      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            home: SettingsPage(key: key, updatePrompt: prompt),
          ),
        ),
      );
      unawaited(key.currentState!.showAbout());
      await tester.pumpAndSettle();
      unawaited(prompt.checkAtStartup(key.currentContext!));
      await tester.tap(find.text('检查更新'));
      await tester.pump();
      expect(requests, 1);
      response.complete(_release());
      await tester.pumpAndSettle();

      expect(find.text('当前版本'), findsOneWidget);
      expect(find.text('最新版本'), findsOneWidget);
      expect(find.text('构建号 100'), findsOneWidget);
      expect(find.text('构建号 120'), findsOneWidget);
      expect(find.text('1.1.1(青竹)'), findsOneWidget);
      await tester.tap(find.text('前往下载'));
      await tester.pump();
      expect(launched?.method, 'launch');
      expect(launched?.arguments['url'], _downloadUrl);
      expect(launched?.arguments['useWebView'], isFalse);
    },
  );

  testWidgets(
    'cold startup shows an update requirement that Back cannot dismiss',
    (tester) async {
      _installBuild(99);
      final client = MockClient(
        (_) async => _release(
          releaseNotes: const {
            'zh': ['新增启动更新推送', '修复已知渲染问题'],
            'en': ['Added startup update prompts', 'Fixed rendering issues'],
          },
        ),
      );
      addTearDown(client.close);
      await tester.pumpWidget(
        MoyueApp(
          initialLibrary: const MoyueLibrarySnapshot(),
          updatePrompt: AppUpdatePrompt(
            service: AppUpdateService(client: client),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Update required'), findsOneWidget);
      expect(find.text('What’s new'), findsOneWidget);
      expect(find.text('Added startup update prompts'), findsOneWidget);
      expect(find.text('Go to download'), findsOneWidget);
      expect(find.text('Close'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
    },
  );

  testWidgets(
    'cold startup shows optional updates with release notes and allows closing',
    (tester) async {
      _installBuild(100);
      final client = MockClient(
        (_) async => _release(
          forceUpdate: false,
          releaseNotes: const ['修复悬浮播放器进度条圆角', '优化阅读器性能'],
        ),
      );
      addTearDown(client.close);
      await tester.pumpWidget(
        MoyueApp(
          initialLibrary: const MoyueLibrarySnapshot(),
          updatePrompt: AppUpdatePrompt(
            service: AppUpdateService(client: client),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Update available'), findsOneWidget);
      expect(find.text('What’s new'), findsOneWidget);
      expect(find.text('修复悬浮播放器进度条圆角'), findsOneWidget);
      expect(find.text('Go to download'), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  test('forceUpdate without minSupportedBuildNumber requires latest build and parses string notes', () async {
    _installBuild(119);
    final client = MockClient(
      (_) async => _release(
        latestBuild: 120,
        minimumBuild: null,
        forceUpdate: true,
        releaseNotes: '- 第一条更新\n- 第二条更新',
      ),
    );
    addTearDown(client.close);
    final check = await AppUpdateService(client: client).check();
    expect(check.status, AppUpdateStatus.required);
    expect(check.release?.requiredBelowBuildNumber, 120);
    expect(check.release?.notesForLanguage('zh'), ['- 第一条更新', '- 第二条更新']);
  });
}
