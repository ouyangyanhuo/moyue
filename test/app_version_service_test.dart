import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/features/settings/open_source_licenses_page.dart';
import 'package:moyue_application/features/settings/settings_page.dart';
import 'package:moyue_application/services/app_version_service.dart';
import 'package:moyue_application/widgets/moyue_author_avatar.dart';
import 'package:moyue_application/widgets/moyue_glass_title_pill.dart';
import 'package:package_info_plus/package_info_plus.dart';

const _expectedBuildInternalVersion = String.fromEnvironment(
  'MOYUE_EXPECTED_INTERNAL_VERSION',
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

  testWidgets('关于页和开源协议页共用实际构建版本', (tester) async {
    PackageInfo.setMockInitialValues(
      appName: '墨阅',
      packageName: 'com.moyue.application',
      version: '1.0.1',
      buildNumber: '3',
      buildSignature: '',
    );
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

    final expectedVersion = AppVersionService.formatVersion(
      version: '1.0.1',
      internalVersion: AppVersionService.internalVersion.trim().isEmpty
          ? '3'
          : AppVersionService.internalVersion,
    );
    expect(find.text(expectedVersion), findsOneWidget);
    await tester.tap(find.text('开源协议'));
    await tester.pumpAndSettle();

    expect(find.text('开源协议'), findsOneWidget);
    expect(find.text('Magneto'), findsOneWidget);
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
    expect(find.text('GPL-3.0'), findsOneWidget);
    expect(find.text('https://github.com/ouyangyanhuo/moyue'), findsOneWidget);
    expect(find.text('许可证原文'), findsOneWidget);
    final scroller = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('liquid_glass_widgets'),
      220,
      scrollable: scroller,
    );
    expect(
      find.text('https://github.com/sdegenaar/liquid_glass_widgets'),
      findsOneWidget,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(find.text('开源协议'), findsNothing);
  });

  testWidgets('开源协议页与关于弹层展示作者头像、Liquid Glass 顶栏、协议筛选与墨模式适配', (
    tester,
  ) async {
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
    expect(find.byKey(const ValueKey('about-author-avatar')), findsOneWidget);
    expect(find.byType(MoyueAuthorAvatar), findsWidgets);

    await tester.tap(find.text('开源协议'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('licenses-author-avatar')), findsOneWidget);
    expect(find.byKey(const ValueKey('licenses-chrome-backdrop-group')), findsOneWidget);
    expect(find.byType(MoyueGlassTitlePill), findsOneWidget);
    expect(find.byType(GlassBackdropGroup), findsOneWidget);

    // Filter by MIT -> Flutter (BSD-3-Clause) is filtered out while MIT libs remain.
    await tester.tap(find.text('MIT').first);
    await tester.pumpAndSettle();
    expect(find.text('Flutter'), findsNothing);
    expect(find.text('liquid_glass_widgets'), findsOneWidget);

    // Toggle search and narrow down to KaTeX.
    await tester.tap(find.byKey(const ValueKey('licenses-search-toggle')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'KaTeX');
    await tester.pumpAndSettle();
    expect(find.text('https://github.com/KaTeX/KaTeX'), findsOneWidget);
    expect(find.text('liquid_glass_widgets'), findsNothing);

    // Ink Mode uses flat header without glass backdrop group.
    await display.setMode(ReadingDisplayMode.ink);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: MaterialApp(
          theme: buildMoyueTheme(
            inkMode: true,
            brightness: Brightness.light,
            seedColor: MoyuePalette.moss,
            fontFamily: MoyueFontFamily.ink,
          ),
          home: OpenSourceLicensesPage(
            version: Future.value((version: '1.0.1', internalVersion: '3')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('ink-licenses-header')), findsOneWidget);
    expect(find.byType(GlassBackdropGroup), findsNothing);
    expect(find.byKey(const ValueKey('licenses-author-avatar')), findsOneWidget);
  });
}
