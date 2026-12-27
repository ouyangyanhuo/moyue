import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/widgets/moyue_action_menu.dart';
import 'package:moyue_application/widgets/moyue_create_menu.dart';

class Pops extends NavigatorObserver {
  int count = 0;
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    count++;
  }
}

void main() {
  for (final create in [true, false]) {
    testWidgets(
      '${create ? 'create' : 'action'} menu ignores old callbacks during exit',
      (tester) async {
        final navigator = GlobalKey<NavigatorState>();
        final observer = Pops();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigator,
            navigatorObservers: [observer],
            home: const Scaffold(),
          ),
        );
        late BuildContext host;
        final route = MaterialPageRoute<void>(
          builder: (context) {
            host = context;
            return const Scaffold(body: Text('host'));
          },
        );
        navigator.currentState!.push(route);
        await tester.pumpAndSettle();
        final Future<Object?> result = create
            ? showMoyueCreateMenu(context: host)
            : showMoyueActionMenu<String>(
                context: host,
                actions: const [
                  MoyueMenuAction(
                    value: 'delete',
                    label: 'delete',
                    icon: Icons.delete,
                  ),
                ],
              );
        await tester.pumpAndSettle();
        final callback = tester
            .widget<ListTile>(find.byType(ListTile).first)
            .onTap!;
        callback();
        callback();
        await tester.pump(const Duration(milliseconds: 50));
        callback();
        await tester.pumpAndSettle();
        expect(await result, create ? MoyueCreateAction.markdown : 'delete');
        expect(observer.count, 1);
        expect(route.isCurrent, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
