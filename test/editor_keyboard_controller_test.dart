import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/theme/moyue_theme.dart';
import 'package:moyue_application/features/editor/editor_keyboard_controller.dart';
import 'package:moyue_application/features/editor/document_editor_page.dart';

const _system = MethodChannel('com.moyue.application/system');
const _events = MethodChannel('com.moyue.application/editor_keyboard');
const _codec = StandardMethodCodec();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  var cancellations = 0;

  setUp(() {
    cancellations = 0;
    messenger.setMockMethodCallHandler(_system, (call) async {
      expect(call.method, 'editorKeyboardEventsSupported');
      return true;
    });
    messenger.setMockMethodCallHandler(_events, (call) async {
      if (call.method == 'cancel') cancellations++;
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(_system, null);
    messenger.setMockMethodCallHandler(_events, null);
  });

  Future<void> emit(String phase, [double bottom = 0]) async {
    await messenger.handlePlatformMessage(
      _events.name,
      _codec.encodeSuccessEnvelope({'phase': phase, 'bottom': bottom}),
      (_) {},
    );
  }

  testWidgets(
    '原生键盘事件逐帧同步 liveInset，并在 settled 后提交 settledInset，支持超时防卡死',
    (tester) async {
      tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final controller = EditorKeyboardController(tester.view);
    var changes = 0;
    controller.addListener(() => changes++);
    await tester.pump();

    await emit('changing');
    expect(controller.animating, isTrue);
    expect(controller.liveInset, 0);
    expect(controller.settledInset, 0);
    expect(changes, 1);

    await emit('progress', 200);
    expect(controller.animating, isTrue);
    expect(controller.liveInset, 100);
    expect(controller.settledInset, 0, reason: '动画过程中不提前变更 settledInset');

    await emit('progress', 400);
    expect(controller.liveInset, 200);

    await emit('settled', 600);
    expect(controller.liveInset, 300);
    expect(controller.settledInset, 300);
    expect(controller.animating, isFalse);
    final settledChanges = changes;
    await emit('settled', 600);
    expect(changes, settledChanges, reason: '相同结束事件去重');

    // 模拟部分 ROM 漏发 onEnd：超时兜底自动退出 animating 状态
    await emit('changing');
    await emit('progress', 160);
    expect(controller.animating, isTrue);
    expect(controller.liveInset, 80);
    await tester.pump(const Duration(milliseconds: 950));
    expect(controller.animating, isFalse);
    expect(controller.settledInset, 80);

    controller.dispose();
    await tester.pump();
    expect(cancellations, 1);
    final afterDisposeChanges = changes;
    await emit('settled', 600);
    expect(changes, afterDisposeChanges, reason: '离开页面取消原生订阅');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    '工具栏全程跟手贴合键盘过渡，无空白裁剪遮罩，支持收起键盘、标题回车跳正文与预览自动收起',
    (tester) async {
      tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);
    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: DocumentEditorPage()),
      ),
    );
    await tester.pump();
    final title = find.byType(TextField).first;
    final body = find.byType(TextField).last;
    final surface = find.byKey(const ValueKey('editor-writing-surface'));
    final dock = find.byKey(const ValueKey('keyboard-format-dock'));
    final formatBar = find.byKey(const ValueKey('editor-glass-format-bar'));
    final originalBounds = tester.getRect(surface);

    // 标题框回车（next）直接跳到正文聚焦
    await tester.tap(title);
    await tester.pump();
    expect(dock, findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    expect(tester.widget<TextField>(body).focusNode!.hasFocus, isTrue);

    final fieldBeforeAnimation = tester.widget<TextField>(body);
    await emit('changing');
    // 键盘弹出逐帧 progress：工具栏 1:1 跟手贴在键盘上方 10dp，且不重建正文 TextField
    for (final step in [60.0, 150.0, 240.0]) {
      await emit('progress', step);
      await tester.pump();
      expect(tester.widget<TextField>(body), same(fieldBeforeAnimation));
      expect(tester.getRect(surface), originalBounds);
      expect(dock, findsOneWidget);
      expect(tester.getBottomLeft(dock).dy, closeTo(932 - (step + 10), 0.5));
      expect(
        tester.getBottomLeft(formatBar).dy,
        closeTo(932 - (step + 10), 0.5),
      );
    }

    await emit('settled', 300);
    await tester.pump();
    expect(dock, findsOneWidget);
    expect(tester.getBottomLeft(dock).dy, closeTo(622, 0.5));
    expect(tester.getBottomLeft(formatBar).dy, closeTo(622, 0.5));
    expect(tester.getRect(surface), originalBounds);
    // TextField 自身不再叠加键盘高度的 contentPadding 裁剪遮罩
    expect(
      (tester.widget<TextField>(body).decoration!.contentPadding! as EdgeInsets)
          .bottom,
      24,
    );

    // 点击“收起键盘”后失去焦点，键盘下滑期间工具栏继续跟手下滑并在归零后消失
    expect(find.byIcon(Icons.keyboard_hide_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.keyboard_hide_rounded));
    await tester.pump();
    expect(tester.widget<TextField>(body).focusNode!.hasFocus, isFalse);
    await emit('changing');
    await emit('progress', 120);
    await tester.pump();
    expect(dock, findsOneWidget);
    expect(tester.getBottomLeft(dock).dy, closeTo(932 - 130, 0.5));
    expect(tester.getBottomLeft(formatBar).dy, closeTo(932 - 130, 0.5));
    await emit('settled', 0);
    await tester.pump();
    expect(dock, findsNothing);

    // 重新聚焦并切换到预览模式时自动释放焦点收起键盘
    await tester.tap(body);
    await tester.pump();
    await emit('settled', 260);
    await tester.pump();
    expect(tester.widget<TextField>(body).focusNode!.hasFocus, isTrue);
    await tester.tap(find.byIcon(Icons.visibility_outlined));
    await tester.pump();
    expect(tester.widget<TextField>(body).focusNode!.hasFocus, isFalse);
    expect(dock, findsNothing);

    // 切回编辑模式并验证旋转适配与正常销毁
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();
    await tester.tap(body);
    await tester.pump();
    tester.view.physicalSize = const Size(932, 430);
    await emit('settled', 160);
    await tester.pump();
    expect(tester.getRect(surface).width, 932);
    expect(tester.getRect(surface).bottom, 418);
    expect(tester.getBottomLeft(dock).dy, closeTo(260, 0.5));

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(cancellations, 1);
    expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    '桌面端（无软键盘）与墨水屏模式下工具栏仍正常显示且不渲染玻璃组件',
    (tester) async {
      tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final display = MoyueDisplayPreferences();
    addTearDown(display.dispose);

    await tester.pumpWidget(
      DisplayPreferencesScope(
        controller: display,
        child: const MaterialApp(home: DocumentEditorPage()),
      ),
    );
    await tester.pump();
    // 桌面端无软键盘时依然在底部停靠工具栏（可格式化与插图），且不显示“收起键盘”按钮
    expect(find.byKey(const ValueKey('keyboard-format-dock')), findsOneWidget);
    expect(find.byIcon(Icons.image_outlined), findsOneWidget);
    expect(find.byIcon(Icons.keyboard_hide_rounded), findsNothing);

    // 墨水屏模式使用扁平工具栏，不使用 GlassButtonGroup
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
          home: const DocumentEditorPage(),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('ink-editor-format-bar')), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('兼容模式忽略无关 metrics 变化，仅在键盘高度变化时实时更新并在静止后落位', (
    tester,
  ) async {
    messenger.setMockMethodCallHandler(_system, (call) async => false);
    addTearDown(tester.view.resetViewInsets);
    tester.view.devicePixelRatio = 1;
    final controller = EditorKeyboardController(tester.view);
    await tester.pump();
    var changes = 0;
    controller.addListener(() => changes++);

    // 无关 metrics 通知不应触发刷新或闪烁
    controller.didChangeMetrics();
    expect(changes, 0);
    expect(controller.animating, isFalse);

    tester.view.viewInsets = const FakeViewPadding(bottom: 120);
    await tester.pump(const Duration(milliseconds: 16));
    expect(controller.liveInset, 120);
    expect(controller.animating, isTrue);

    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump(const Duration(milliseconds: 16));
    expect(controller.liveInset, 300);
    await tester.pump(const Duration(milliseconds: 80));
    expect(controller.animating, isFalse);
    expect(controller.settledInset, 300);

    final afterSettledChanges = changes;
    await tester.pump(const Duration(seconds: 2));
    expect(changes, afterSettledChanges);

    tester.view.viewInsets = const FakeViewPadding();
    expect(controller.animating, isTrue);
    expect(controller.liveInset, 0);
    controller.dispose();
    await tester.pump(const Duration(seconds: 1));
    expect(changes, afterSettledChanges + 1, reason: '销毁取消未完成的兼容计时器');
  });
}
