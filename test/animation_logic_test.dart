import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/core/navigation/moyue_page_route.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';
import 'package:moyue_application/widgets/scrolling_title.dart';

void main() {
  testWidgets('system reduced motion controls duration, sheets and routes', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Builder(
            builder: (context) {
              expect(
                moyueMotionDuration(context, const Duration(seconds: 1)),
                Duration.zero,
              );
              expect(moyueSheetAnimationStyle(context).duration, Duration.zero);
              expect(
                moyueSheetAnimationStyle(context).reverseDuration,
                Duration.zero,
              );
              final route = moyuePageRoute<void>(
                context: context,
                builder: (_) => const SizedBox(),
              );
              expect(route.transitionDuration, Duration.zero);
              route.dispose();
              return const SizedBox();
            },
          ),
        ),
      ),
    );
  });

  testWidgets('updating a visible message does not stack outgoing messages', (
    tester,
  ) async {
    final message = ValueNotifier<String?>('first');
    addTearDown(message.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<String?>(
          valueListenable: message,
          builder: (_, text, _) => MoyueTransientMessageOverlay(
            message: text,
            bottomInset: 20,
            onDismiss: () => message.value = null,
          ),
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      message.value = 'message $i';
      await tester.pump(const Duration(milliseconds: 10));
      expect(
        find.byKey(const ValueKey('moyue-message-content')),
        findsOneWidget,
      );
    }
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('moyue-message-content')), findsNothing);
  });

  testWidgets(
    'reduced motion stops automatic title scrolling but permits manual scroll',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Center(
              child: SizedBox(
                width: 90,
                child: ScrollingTitle('long title ' * 20, autoScroll: true),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 3));
      final scroll = tester.widget<SingleChildScrollView>(
        find.byType(SingleChildScrollView),
      );
      expect(scroll.controller!.offset, 0);
      expect(scroll.physics, isA<ClampingScrollPhysics>());
      expect(tester.binding.transientCallbackCount, 0);
    },
  );
}
