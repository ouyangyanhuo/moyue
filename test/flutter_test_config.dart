import 'dart:async';

import 'package:moyue_application/app/moyue_routes.dart';

/// Ensures cross-feature page routes are registered for isolated widget tests
/// that pump feature pages directly without mounting [MoyueApp].
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  registerMoyueRoutes();
  await testMain();
}
