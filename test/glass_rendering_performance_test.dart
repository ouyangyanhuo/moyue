import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/features/editor/document_editor_page.dart';
import 'package:moyue_application/features/reader/document/document_reader_page.dart';
import 'package:moyue_application/models/reading_document.dart';
import 'package:moyue_application/widgets/moyue_glass_icon_button.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class _Pops extends NavigatorObserver {
  final popped = <Route<dynamic>>[];
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      popped.add(route);
}

MoyueMaterialPageRoute<void> _route(
  Widget child, {
  bool reduceMotion = false,
}) => MoyueMaterialPageRoute<void>(
  builder: (_) => child,
  reduceMotion: reduceMotion,
  inkMode: false,
  allowSnapshotting: false,
);

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('页面进入与返回均不会驱动底层页面的第二套动画', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: const Scaffold(body: Text('home')),
      ),
    );
    final lower = _route(const Scaffold(body: Text('lower')));
    navigator.currentState!.push(lower);
    await tester.pumpAndSettle();
    final upper = _route(const Scaffold(body: Text('upper')));
    navigator.currentState!.push(upper);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(lower.secondaryAnimation!.value, 0);
    }
    await tester.pumpAndSettle();
    navigator.currentState!.pop();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(lower.secondaryAnimation!.value, 0);
    }
    await tester.pumpAndSettle();
    expect(lower.isCurrent, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Android 普通系统返回只退出当前页面', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    final observer = _Pops();
    final theme = buildMoyueTheme(
      inkMode: false,
      brightness: Brightness.light,
      seedColor: Colors.green,
      fontFamily: MoyueFontFamily.system,
    ).copyWith(platform: TargetPlatform.android);
    expect(
      theme.pageTransitionsTheme.builders[TargetPlatform.android],
      isA<FadeForwardsPageTransitionsBuilder>(),
    );
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        navigatorObservers: [observer],
        theme: theme,
        home: const Scaffold(body: Text('home')),
      ),
    );
    final lower = _route(const Scaffold(body: Text('lower')));
    navigator.currentState!.push(lower);
    await tester.pumpAndSettle();
    final upper = _route(const Scaffold(body: Text('upper')));
    navigator.currentState!.push(upper);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(observer.popped, [upper]);
    expect(lower.isCurrent, isTrue);
    expect(tester.takeException(), isNull);
  });

  for (final editor in [false, true]) {
    testWidgets('${editor ? '编辑器' : '阅读器'}快速重复返回只退出一层', (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      final observer = _Pops();
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      final doc = ReadingDocument(
        id: 'back-test',
        title: 'Test',
        content: '# Text',
        kind: DocumentKind.markdown,
        updatedAt: DateTime(2026),
      );
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            navigatorKey: navigator,
            navigatorObservers: [observer],
            home: const Scaffold(body: Text('home')),
          ),
        ),
      );
      final lower = _route(const Scaffold(body: Text('lower')));
      navigator.currentState!.push(lower);
      await tester.pumpAndSettle();
      final upper = _route(
        editor
            ? DocumentEditorPage(document: doc)
            : DocumentReaderPage(document: doc),
      );
      navigator.currentState!.push(upper);
      await tester.pumpAndSettle();
      final back = tester
          .widget<MoyueGlassIconButton>(find.byType(MoyueGlassIconButton).first)
          .onPressed!;
      back();
      back();
      await tester.pump(const Duration(milliseconds: 20));
      back(); // The outgoing widget is still mounted during reverse animation.
      await tester.pumpAndSettle();
      expect(observer.popped, [upper]);
      expect(lower.isCurrent, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('减少动态效果时仍正常返回但没有转场时长', (tester) async {
    final route = _route(const Text('page'), reduceMotion: true);
    expect(route.transitionDuration, Duration.zero);
    expect(route.reverseTransitionDuration, Duration.zero);
    route.dispose();
  });
}
