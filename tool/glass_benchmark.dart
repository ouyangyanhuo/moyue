// Run on a physical phone with flutter run --profile -t tool/glass_benchmark.dart.
import 'dart:convert';
import 'dart:developer' show TimelineTask;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moyue_application/app/moyue_app.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/display/moyue_glass_style.dart';
import 'package:moyue_application/l10n/app_localizations.dart';
import 'package:moyue_application/widgets/moyue_backdrop.dart';
import 'package:moyue_application/widgets/moyue_glass_action_group.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const GlassBenchmark());
}

class _Display extends MoyueDisplayPreferences {
  @override
  bool get glassFusion => const bool.fromEnvironment('FUSION');
}

Map<String, num> frameStats(List<FrameTiming> samples, double hz) {
  if (samples.isEmpty || hz <= 0 || !hz.isFinite) {
    throw ArgumentError(
      'Expected frame samples and a valid display refresh rate',
    );
  }
  final build = samples.map((f) => f.buildDuration.inMicroseconds).toList()
    ..sort();
  final raster = samples.map((f) => f.rasterDuration.inMicroseconds).toList()
    ..sort();
  final budget = 1e6 / hz;
  final slow = samples
      .where(
        (f) =>
            f.buildDuration.inMicroseconds > budget ||
            f.rasterDuration.inMicroseconds > budget,
      )
      .length;
  return {
    'hz': hz,
    'frames': samples.length,
    'overBudget': slow,
    'overBudgetPct': 100 * slow / samples.length,
    for (final p in [50, 95, 99]) ...{
      'buildP${p}Us': build[(samples.length * p / 100).ceil() - 1],
      'rasterP${p}Us': raster[(samples.length * p / 100).ceil() - 1],
    },
  };
}

class GlassBenchmark extends StatefulWidget {
  const GlassBenchmark({super.key, this.automatic = true, this.onSample});
  final bool automatic;
  final void Function(String, List<FrameTiming>, double)? onSample;
  @override
  State<GlassBenchmark> createState() => _GlassBenchmarkState();
}

class _GlassBenchmarkState extends State<GlassBenchmark> {
  final display = _Display();
  final dock = GlobalKey();
  final toolbar = GlobalKey();
  final scroll = ScrollController();
  final tab = ValueNotifier(0);
  int action = -1;
  int pointer = 100;
  @override
  void initState() {
    super.initState();
    if (widget.automatic) {
      WidgetsBinding.instance.addPostFrameCallback((_) => run());
    }
  }

  @override
  void dispose() {
    scroll.dispose();
    tab.dispose();
    display.dispose();
    super.dispose();
  }

  Future<void> measure(String scene, Future<void> Function() perform) async {
    // FrameTiming callbacks arrive in batches in profile builds.
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    final binding = SchedulerBinding.instance;
    final hz = View.of(dock.currentContext!).display.refreshRate;
    final frames = <FrameTiming>[];
    void collect(List<FrameTiming> batch) => frames.addAll(batch);
    binding.addTimingsCallback(collect);
    try {
      final trace = TimelineTask()..start('Moyue Ultra $scene');
      try {
        await perform();
      } finally {
        trace.finish();
      }
      await Future<void>.delayed(const Duration(milliseconds: 1500));
    } finally {
      binding.removeTimingsCallback(collect);
    }
    if (widget.onSample case final report?) {
      report(scene, frames, hz);
      return;
    }
    if (frames.length < 20) throw StateError('Insufficient samples for $scene');
    // ignore: avoid_print
    print(
      'MOYUE_GLASS ${jsonEncode({'scene': scene, 'fusion': display.glassFusion, 'quality': 'ultra', ...frameStats(frames, hz)})}',
    );
  }

  Future<void> drag(GlobalKey key) async {
    final box = key.currentContext!.findRenderObject()! as RenderBox;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final isDock = key == dock;
    final pill = isDock
        ? Rect.fromLTWH(rect.left + 16, rect.top, rect.width - 104, 64)
        : rect;
    final inset = pill.width / (isDock ? 6 : 8);
    final start = pill.centerLeft + Offset(inset, 0);
    final end = pill.centerRight - Offset(inset, 0);
    final gesture = GestureBinding.instance;
    final id = pointer++;
    final clock = Stopwatch()..start();
    gesture.handlePointerEvent(PointerDownEvent(pointer: id, position: start));
    var last = start;
    for (var pass = 0; pass < 5; pass++) {
      for (var i = 1; i <= 48; i++) {
        await SchedulerBinding.instance.endOfFrame;
        final at = Offset.lerp(start, end, pass.isEven ? i / 48 : 1 - i / 48)!;
        gesture.handlePointerEvent(
          PointerMoveEvent(
            pointer: id,
            position: at,
            delta: at - last,
            timeStamp: clock.elapsed,
          ),
        );
        last = at;
      }
    }
    gesture.handlePointerEvent(
      PointerUpEvent(pointer: id, position: last, timeStamp: clock.elapsed),
    );
  }

  Future<void> run() async {
    if (prism.LiquidGlassScope.qualityOf(dock.currentContext!) !=
        prism.LiquidGlassQuality.ultra) {
      throw StateError('Expected Ultra');
    }
    await measure('dock', () => drag(dock));
    if (tab.value != 2) throw StateError('Dock missed gesture');
    await measure('toolbar', () => drag(toolbar));
    if (action != 3) throw StateError('Toolbar missed gesture');
    await measure('scroll', () async {
      for (final y in [3400.0, 0.0]) {
        await scroll.animateTo(
          y,
          duration: const Duration(seconds: 2),
          curve: Curves.linear,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) => DisplayPreferencesScope(
    controller: display,
    child: MaterialApp(
      localizationsDelegates: const [
        ...AppLocalizations.localizationsDelegates,
        moyuePrismUiLocalizationsDelegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (_, child) => MoyuePrismHost(inkMode: false, child: child!),
      home: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            const MoyueBackdrop(),
            ListView.builder(
              controller: scroll,
              itemCount: 200,
              itemExtent: 76,
              itemBuilder: (_, i) => ListTile(
                leading: const Icon(Icons.article_outlined),
                title: Text('第 ${i + 1} 章'),
                subtitle: const Text('Moyue · Markdown'),
              ),
            ),
            SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: 340,
                  child: MoyueGlassActionGroup(
                    key: toolbar,
                    height: 54,
                    expandSlots: true,
                    actions: [
                      for (var i = 0; i < 4; i++)
                        MoyueGlassGroupAction(
                          icon: const Icon(Icons.book),
                          semanticLabel: 'Action $i',
                          label: '$i',
                          onPressed: () => action = i,
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: ValueListenableBuilder<int>(
                valueListenable: tab,
                builder: (_, selected, _) => MoyueGlassBottomDock(
                  key: dock,
                  selectedIndex: selected,
                  onTabSelected: (i) => tab.value = i,
                  onPrimaryAction: () {},
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
