import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/app/moyue_app.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final display = MoyueDisplayPreferences();
  MoyueLibrarySnapshot? initialLibrary;
  final library = MoyueLibrarySnapshot.load(
    MoyueStorageService.instance,
  ).then<void>((snapshot) {
    initialLibrary = snapshot;
  });
  await Future.wait<void>([
    LiquidGlassWidgets.initialize(),
    display.load(),
    library.timeout(
      const Duration(milliseconds: 1200),
      onTimeout: () {},
    ),
  ]);

  runApp(
    LiquidGlassWidgets.wrap(
      brightnessResolver: Theme.maybeBrightnessOf,
      child: MoyueApp(display: display, initialLibrary: initialLibrary),
    ),
  );
}
