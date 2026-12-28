import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/features/reader/document/document_reader_page.dart';
import 'package:moyue_application/features/settings/bundled_licenses_page.dart';
import 'package:moyue_application/features/settings/network_policy_page.dart';
import 'package:moyue_application/features/settings/settings_page.dart';
import 'package:moyue_application/services/app_version_service.dart';
import 'package:moyue_application/widgets/floating_document_header.dart';
import 'package:package_info_plus/package_info_plus.dart';

const _expectedBuildInternalVersion = String.fromEnvironment(
  'MOYUE_EXPECTED_INTERNAL_VERSION',
);
const _expectedBuildNumber = String.fromEnvironment(
  'MOYUE_EXPECTED_BUILD_NUMBER',
);
const _expectedBuildPublicVersion = String.fromEnvironment(
  'MOYUE_EXPECTED_PUBLIC_VERSION',
);
const _expectedBuildDisplayVersion = String.fromEnvironment(
  'MOYUE_EXPECTED_DISPLAY_VERSION',
);

void main() {
  test('关于页版本由公开构建版本和内部版本代号组合', () {
    expect(
      AppVersionService.formatVersion(
        version: '1.0.1',
        internalVersion: 'Apple',
      ),
      '1.0.1(Apple)',
    );
  });

  test('内部版本未配置时只显示公开构建版本', () {
    expect(
      AppVersionService.formatVersion(version: '1.0.1', internalVersion: '  '),
      '1.0.1',
    );
  });

  test('ABI 拆分包优先使用编译期传入的逻辑构建号，未传时回退平台构建号', () {
    expect(
      AppVersionService.resolveBuildNumber(
        platformBuildNumber: '2013',
        compileTimeBuildNumber: '13',
      ),
      13,
    );
    expect(
      AppVersionService.resolveBuildNumber(
        platformBuildNumber: '13',
        compileTimeBuildNumber: '',
      ),
      13,
    );
    expect(
      AppVersionService.resolveBuildNumber(
        platformBuildNumber: '2013',
        compileTimeBuildNumber: '0',
      ),
      2013,
    );
  });

  test('工作流传入的逻辑构建号会成为应用的编译期构建号', () {
    expect(AppVersionService.definedBuildNumber, _expectedBuildNumber);
    expect(
      AppVersionService.resolveBuildNumber(platformBuildNumber: '2013'),
      int.parse(_expectedBuildNumber),
    );
  }, skip: _expectedBuildNumber.isEmpty ? '仅在构建工作流传入校验值时运行' : false);

  test('工作流传入的内部版本会成为应用的编译期内部版本', () {
    expect(AppVersionService.internalVersion, _expectedBuildInternalVersion);
  }, skip: _expectedBuildInternalVersion.isEmpty ? '仅在构建工作流传入校验值时运行' : false);

  test('关于页显示值与本次工作流解析的构建版本一致', () {
    expect(
      AppVersionService.formatVersion(
        version: _expectedBuildPublicVersion,
        internalVersion: AppVersionService.internalVersion,
      ),
      _expectedBuildDisplayVersion,
    );
  }, skip: _expectedBuildDisplayVersion.isEmpty ? '仅在构建工作流传入校验值时运行' : false);

  Future<void> openAbout(WidgetTester tester) async {
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    final key = GlobalKey<SettingsPageState>();
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(home: SettingsPage(key: key)),
      ),
    );

    unawaited(key.currentState!.showAbout());
    await tester.pumpAndSettle();
  }

  testWidgets('关于页和开源协议页共用实际构建版本', (tester) async {
    PackageInfo.setMockInitialValues(
      appName: '墨阅',
      packageName: 'com.moyue.application',
      version: '1.0.1',
      buildNumber: '3',
      buildSignature: '',
    );
    await openAbout(tester);

    final expectedVersion = AppVersionService.formatVersion(
      version: '1.0.1',
      internalVersion: AppVersionService.internalVersion.trim().isEmpty
          ? '3'
          : AppVersionService.internalVersion,
    );
    expect(find.text(expectedVersion), findsOneWidget);
    await tester.tap(find.text('开源协议'));
    await tester.pumpAndSettle();

    expect(find.text('1.0.1'), findsOneWidget);
    expect(find.text('内部版本号'), findsOneWidget);
    expect(
      find.text(
        AppVersionService.internalVersion.trim().isEmpty
            ? '3'
            : AppVersionService.internalVersion.trim(),
      ),
      findsOneWidget,
    );
    expect(find.text('AGPL-3.0'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(find.text('开源协议'), findsNothing);
  });

  testWidgets('搜索许可证原文并以只读形式打开', (tester) async {
    LicenseRegistry.addLicense(
      () => Stream<LicenseEntry>.value(
        const LicenseEntryWithLineBreaks(
          ['moyue_sample_pkg'],
          'MIT License\n\nPermission is hereby granted, free of charge.',
        ),
      ),
    );
    await openAbout(tester);
    await tester.tap(find.text('开源协议'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('许可证原文'));
    await tester.pumpAndSettle();
    expect(find.byType(BundledLicensesPage), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bundled-licenses-search-toggle')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'moyue_sample_pkg');
    await tester.pumpAndSettle();

    final pkgTile = find.descendant(
      of: find.byType(InkWell),
      matching: find.text('moyue_sample_pkg'),
    );
    expect(pkgTile, findsOneWidget);
    await tester.tap(pkgTile);
    await tester.pumpAndSettle();

    expect(find.byType(DocumentReaderPage), findsOneWidget);
    final header = tester.widget<FloatingDocumentHeader>(
      find.byType(FloatingDocumentHeader),
    );
    expect(header.onAction, isNull);
    expect(
      find.textContaining('Permission is hereby granted'),
      findsOneWidget,
    );
  });

  testWidgets('关于弹层提供网络协议入口并打开独立的网络接口清单页', (tester) async {
    await openAbout(tester);
    await tester.tap(find.text('网络协议'));
    await tester.pumpAndSettle();

    expect(find.byType(NetworkPolicyPage), findsOneWidget);
    expect(find.text('应用内置接口'), findsOneWidget);
    expect(
      find.text('https://api.fmcf.cc/api/v3/s/build/moyue_update.json'),
      findsOneWidget,
    );
    expect(find.text('用户内容与操作触发'), findsOneWidget);
    expect(find.text('RSS 订阅源拉取'), findsOneWidget);

    final scroller = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('外部链接跳转'),
      220,
      scrollable: scroller,
    );
    expect(find.text('外部链接跳转'), findsOneWidget);
  });
}
