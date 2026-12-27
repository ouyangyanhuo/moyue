import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/services/document_media.dart';
import 'package:moyue_application/services/media3_player.dart';
import 'package:moyue_application/widgets/document_media_player.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.moyue.application/media3');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<void> event(String name, int id, Map<String, Object> data) async {
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(name, {'id': id, ...data})),
      (_) {},
    );
  }

  const state = {
    'playing': true,
    'completed': false,
    'buffering': false,
    'rate': 1.5,
    'duration': 90000,
    'position': 30000,
    'buffer': 48000,
  };

  test('Media3 forwards controls, updates the video texture and ignores stale events', () async {
    final backend = Media3Player();
    final player = Player(platformPlayer: backend);
    final video = backend.attachVideo(player);
    await backend.openDocument(uri: Uri.parse('https://example.org/film.mp4'));
    final id = calls.single.arguments['id'] as int;
    expect(calls.single.arguments['video'], true);
    await event('state', id - 1, state);
    expect(player.state.position, Duration.zero);
    await event('state', id, state);
    expect(player.state.rate, 1.5);
    expect(player.state.playing, isTrue);
    expect(player.state.position, const Duration(seconds: 30));
    expect(player.state.duration, const Duration(seconds: 90));
    expect(player.state.buffer, const Duration(seconds: 48));
    await event('progress', id, {'position': 30250, 'buffer': 50000});
    await event('progress', id - 1, {'position': 0, 'buffer': 0});
    expect(player.state.position, const Duration(milliseconds: 30250));
    expect(player.state.buffer, const Duration(seconds: 50));
    expect(player.state.rate, 1.5);
    expect(player.state.playing, isTrue);
    expect(player.state.duration, const Duration(seconds: 90));
    await event('video', id, {'texture': 12, 'width': 1280, 'height': 720});
    await event('frame', id, {});
    await video.waitUntilFirstFrameRendered;
    expect(video.id.value, 12);
    expect(video.rect.value?.size, const Size(1280, 720));
    await player.pause();
    await player.play();
    await player.playOrPause();
    await player.seek(const Duration(milliseconds: 2305));
    expect(calls.last.arguments['value'], 2305);
    await player.setRate(.75);
    expect(calls.last.arguments['value'], .75);
    await event('state', id, {...state, 'completed': true, 'playing': false});
    expect(player.state.completed, isTrue);
    final error = player.stream.error.first;
    await event('error', id, {'code': 'decoder'});
    expect(await error, 'decoder');
    await player.dispose();
    expect(calls.map((c) => c.method), [
      'open',
      'pause',
      'play',
      'toggle',
      'seek',
      'rate',
      'dispose',
    ]);
  });

  Widget screen(DocumentMediaPlayer child) => MaterialApp(
    localizationsDelegates: const [
      DefaultMaterialLocalizations.delegate,
      DefaultWidgetsLocalizations.delegate,
      moyuePrismUiLocalizationsDelegate,
    ],
    builder: (_, body) => MoyuePrismHost(inkMode: false, child: body!),
    home: Scaffold(
      body: Center(child: SizedBox(width: 340, child: child)),
    ),
  );

  testWidgets(
    'Android audio keeps inline controls, continues in background and can retry',
    (tester) async {
      await tester.pumpWidget(
        screen(
          DocumentMediaPlayer(
            kind: DocumentMediaKind.audio,
            sources: const ['音乐.mp3'],
            loadMedia: (_) async =>
                DocumentMediaSource.memory(Uint8List.fromList([1, 2, 3])),
          ),
        ),
      );
      expect(calls, isEmpty);
      final idleHeight = tester
          .getSize(find.byType(DocumentMediaPlayer))
          .height;
      await tester.tap(find.byType(DocumentMediaPlayer));
      await tester.pump();
      expect(calls.single.arguments['bytes'], [1, 2, 3]);
      expect(calls.single.arguments['title'], '音乐');
      final id = calls.single.arguments['id'] as int;
      await event('state', id, state);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(DocumentMediaPlayer)).height,
        idleHeight,
      );
      expect(find.text('0:30'), findsOneWidget);
      expect(find.text('1:30'), findsOneWidget);
      expect(find.text('1.5×'), findsOneWidget);
      // 音频倍速恢复使用 prism_ui 原生液滴 PopupMenu（静态文档背景不卡顿）。
      await tester.tap(find.text('1.5×'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('playback-speed-menu')), findsOneWidget);
      expect(find.byType(prism.PopupMenu), findsOneWidget);
      await tester.tap(find.text('2.0×'));
      await tester.pumpAndSettle();
      expect(calls.last.method, 'rate');
      expect(calls.last.arguments['value'], 2.0);
      await tester.tap(find.byIcon(Icons.pause_rounded));
      expect(calls.last.method, 'toggle');
      final callCountBeforeBackground = calls.length;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(calls.length, callCountBeforeBackground);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await event('error', id, {'code': 'decoder'});
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
      await tester.tap(find.byIcon(Icons.refresh_rounded));
      await tester.pump();
      expect(calls.last.method, 'open');
      expect(calls.last.arguments['id'], isNot(id));
      await tester.pumpWidget(const SizedBox());
      expect(calls.last.method, 'dispose');
    },
  );

  testWidgets(
    'Android video uses iOS Liquid Glass controls and a single texture',
    (tester) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            localizationsDelegates: const [
              DefaultMaterialLocalizations.delegate,
              DefaultWidgetsLocalizations.delegate,
              moyuePrismUiLocalizationsDelegate,
            ],
            builder: (_, child) =>
                MoyuePrismHost(inkMode: false, child: child!),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 340,
                  child: DocumentMediaPlayer(
                    kind: DocumentMediaKind.video,
                    sources: const ['片段.mp4'],
                    loadMedia: (_) async =>
                        const DocumentMediaSource.file('/library/片段 1.mp4'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(DocumentMediaPlayer));
      await tester.pump();
      final openCall = calls.firstWhere((call) => call.method == 'open');
      final id = openCall.arguments['id'] as int;
      expect(
        Uri.parse(openCall.arguments['uri'] as String)
            .toFilePath(windows: false),
        '/library/片段 1.mp4',
      );
      await event('video', id, {'texture': 42, 'width': 640, 'height': 360});
      await event('state', id, {...state, 'playing': false});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.widget<Texture>(find.byType(Texture)).textureId, 42);
      expect(find.byType(Video), findsOneWidget);
      final fullscreenBtn = find.byKey(
        const ValueKey('moyue-video-fullscreen'),
      );
      expect(fullscreenBtn, findsOneWidget);
      final pair = find.byKey(const ValueKey('video-speed-volume'));

      void expectHorizontalTimeRow() {
        final elapsedFinder = find.byKey(
          const ValueKey('moyue-video-elapsed-time'),
        );
        final scrubberFinder = find.byKey(
          const ValueKey('moyue-video-scrubber'),
        );
        final totalFinder = find.byKey(
          const ValueKey('moyue-video-total-time'),
        );
        final elapsed = tester.getRect(elapsedFinder);
        final scrubber = tester.getRect(scrubberFinder);
        final total = tester.getRect(totalFinder);
        expect(elapsed.right, lessThanOrEqualTo(scrubber.left));
        expect(total.left, greaterThanOrEqualTo(scrubber.right));
        expect((elapsed.center.dy - scrubber.center.dy).abs(), lessThan(4));
        expect((total.center.dy - scrubber.center.dy).abs(), lessThan(4));
        // 方案 1：日间模式下视频控件文字也保持纯白清晰显示。
        expect(tester.widget<Text>(elapsedFinder).style?.color, Colors.white);
      }

      // Live video controls must use compositor BackdropFilter (not prism
      // LiquidGlass layer replay) so live TextureLayer frames show through.
      expect(
        find.descendant(
          of: find.byType(Video),
          matching: find.byType(BackdropFilter),
        ),
        findsWidgets,
      );
      expectHorizontalTimeRow();
      display.setGlassFusion(true);
      await tester.pump();
      await tester.tap(find.byIcon(Icons.volume_up_rounded));
      await tester.pump();
      expect(calls.last.method, 'volume');
      expect(calls.last.arguments['value'], 0);
      await tester.tap(fullscreenBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(calls.where((call) => call.method == 'open'), hasLength(1));
      expect(
        tester
            .widgetList<Texture>(find.byType(Texture))
            .map((t) => t.textureId)
            .toSet(),
        {42},
      );
      expect(find.byIcon(Icons.replay_10_rounded), findsOneWidget);
      expect(find.byIcon(Icons.forward_10_rounded), findsOneWidget);
      expectHorizontalTimeRow();
      final capturesBeforeMenu = prism.LiquidGlassDebug.atlasRecorders;
      await tester.tap(find.descendant(of: pair, matching: find.text('1.5×')));
      // Step through the open morph in 16ms increments to ensure 0 atlas captures.
      for (var i = 0; i < 32; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final videoMenu = find.byKey(const ValueKey('playback-speed-menu'));
      expect(videoMenu, findsOneWidget);
      expect(find.byType(prism.PopupMenu), findsOneWidget);
      // 视频菜单复用共享 prism.PopupMenu，但局部关闭玻璃且不叠加 BackdropFilter。
      expect(
        find.descendant(of: videoMenu, matching: find.byType(BackdropFilter)),
        findsNothing,
      );
      expect(
        find.descendant(
          of: videoMenu,
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.checked == true,
          ),
        ),
        findsOneWidget,
      );
      expect(prism.LiquidGlassDebug.atlasRecorders, capturesBeforeMenu);

      final rateCallsBeforePick = calls
          .where((c) => c.method == 'rate')
          .length;
      await tester.tap(
        find.descendant(of: videoMenu, matching: find.text('2.0×')),
      );
      for (var i = 0; i < 36; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(videoMenu, findsNothing);
      final rateCallsAfterPick = calls
          .where((c) => c.method == 'rate')
          .toList();
      expect(rateCallsAfterPick, hasLength(rateCallsBeforePick + 1));
      expect(rateCallsAfterPick.last.arguments['value'], 2.0);
      expect(prism.LiquidGlassDebug.atlasRecorders, capturesBeforeMenu);

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 4));
      expect(calls.last.method, 'dispose');
    },
  );

  testWidgets(
    'Playing video speed menu suppresses auto-hide, handles cancel and reduced motion with zero atlas captures',
    (tester) async {
      final display = MoyueDisplayPreferences();
      addTearDown(display.dispose);
      await tester.pumpWidget(
        DisplayPreferencesScope(
          controller: display,
          child: MaterialApp(
            localizationsDelegates: const [
              DefaultMaterialLocalizations.delegate,
              DefaultWidgetsLocalizations.delegate,
              moyuePrismUiLocalizationsDelegate,
            ],
            builder: (_, child) =>
                MoyuePrismHost(inkMode: false, child: child!),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 360,
                  child: DocumentMediaPlayer(
                    kind: DocumentMediaKind.video,
                    sources: const ['运动画面.mp4'],
                    loadMedia: (_) async =>
                        const DocumentMediaSource.file('/library/运动画面.mp4'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(DocumentMediaPlayer));
      await tester.pump();
      final openCall = calls.firstWhere((call) => call.method == 'open');
      final id = openCall.arguments['id'] as int;
      await event('video', id, {'texture': 77, 'width': 1920, 'height': 1080});
      await event('state', id, {...state, 'playing': true});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final pair = find.byKey(const ValueKey('video-speed-volume'));
      final speedButton = find.descendant(
        of: pair,
        matching: find.text('1.5×'),
      );
      final menuFinder = find.byKey(const ValueKey('playback-speed-menu'));
      final initialCaptures = prism.LiquidGlassDebug.atlasRecorders;

      // 1. 播放中打开菜单，停留超过 3.2s 自动隐藏阈值，菜单与控制栏不自动消失；点空白取消不触发 setRate。
      await tester.tap(speedButton);
      await tester.pump(const Duration(milliseconds: 500));
      expect(menuFinder, findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      expect(menuFinder, findsOneWidget);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(menuFinder, findsNothing);
      expect(calls.where((c) => c.method == 'rate'), isEmpty);
      expect(prism.LiquidGlassDebug.atlasRecorders, initialCaptures);
      expect(tester.widget<Texture>(find.byType(Texture)).textureId, 77);

      // 2. 展开 80ms 后立即系统返回取消，不误选也不新增图集录制。
      await tester.tap(speedButton);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(menuFinder, findsNothing);
      expect(calls.where((c) => c.method == 'rate'), isEmpty);
      expect(prism.LiquidGlassDebug.atlasRecorders, initialCaptures);

      // 3. 菜单展开后在行间滑动选择 0.75×，松手仅触发一次 setRate(0.75)。
      await tester.tap(speedButton);
      await tester.pumpAndSettle();
      expect(menuFinder, findsOneWidget);
      final row150 = tester.getCenter(
        find.descendant(of: menuFinder, matching: find.text('1.5×')),
      );
      final row075 = tester.getCenter(
        find.descendant(of: menuFinder, matching: find.text('0.75×')),
      );
      final slide = await tester.startGesture(row150);
      await tester.pump(const Duration(milliseconds: 32));
      await slide.moveTo(row075);
      await tester.pump(const Duration(milliseconds: 32));
      await slide.up();
      await tester.pumpAndSettle();
      expect(menuFinder, findsNothing);
      final rateCalls = calls.where((c) => c.method == 'rate').toList();
      expect(rateCalls, hasLength(1));
      expect(rateCalls.single.arguments['value'], 0.75);
      expect(prism.LiquidGlassDebug.atlasRecorders, initialCaptures);

      // 4. 减少动态效果下零时长直接打开与关闭，不触发图集录制。
      display.setReduceMotion(true);
      await tester.pump();
      await tester.tap(speedButton);
      await tester.pump();
      expect(menuFinder, findsOneWidget);
      await tester.tap(
        find.descendant(of: menuFinder, matching: find.text('1.0×')),
      );
      await tester.pump();
      expect(menuFinder, findsNothing);
      expect(calls.where((c) => c.method == 'rate').last.arguments['value'], 1.0);
      expect(prism.LiquidGlassDebug.atlasRecorders, initialCaptures);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 4));
    },
  );
}
