import 'dart:ui' show FrameTiming;

import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/app/moyue_app.dart';
import 'package:moyue_application/widgets/moyue_glass_action_group.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../tool/glass_benchmark.dart';

void main() {
  testWidgets('自动拖动实际命中 Dock、工具栏并执行往返滚动', (tester) async {
    final scenes = <String>[];
    await tester.pumpWidget(
      GlassBenchmark(onSample: (name, _, _) => scenes.add(name)),
    );
    for (var i = 0; i < 760 && scenes.length < 3; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    expect(scenes, ['dock', 'toolbar', 'scroll']);
  });

  test('按目标刷新率统计两条线程的耗时分位数，同帧超时只记一次', () {
    final frames = List.generate(
      100,
      (i) => FrameTiming(
        vsyncStart: 0,
        buildStart: 0,
        buildFinish: (i + 1) * 100,
        rasterStart: 10000,
        rasterFinish: 10000 + (i + 1) * 120,
        rasterFinishWallTime: 0,
      ),
    );
    expect(frameStats(frames, 60)['overBudget'], 0);
    final stats = frameStats(frames, 120);
    expect(stats['overBudget'], 31);
    expect(stats['buildP95Us'], 9500);
    expect(stats['rasterP99Us'], 11880);
    expect(() => frameStats([], 60), throwsArgumentError);
  });

  testWidgets('性能场景挂载实际 Ultra Dock 和工具栏', (tester) async {
    await tester.pumpWidget(const GlassBenchmark(automatic: false));
    await tester.pumpAndSettle();
    for (final type in [MoyueGlassBottomDock, MoyueGlassActionGroup]) {
      expect(
        prism.LiquidGlassScope.qualityOf(tester.element(find.byType(type))),
        prism.LiquidGlassQuality.ultra,
      );
    }
  });
}
