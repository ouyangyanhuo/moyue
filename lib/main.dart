import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/app/moyue_app.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/features/settings/app_update_prompt.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final display = MoyueDisplayPreferences();
  MoyueLibrarySnapshot? initialLibrary;
  // Kick off library index loading immediately in parallel with lightweight
  // local preferences (skipping WallpaperManager IPC before the first frame).
  final library = MoyueLibrarySnapshot.load(
    MoyueStorageService.instance,
  ).then<void>((snapshot) {
    initialLibrary = snapshot;
  });
  await display.load(includeSystemAppearance: false);

  // Keep splash screen hold time minimal: Ink Mode needs no glass shaders at
  // all, and Paper Mode pre-warms shaders in parallel with a short library
  // preload budget (falling back to the already in-flight future if slower).
  final libraryBudget = library.timeout(
    const Duration(milliseconds: 160),
    onTimeout: () {},
  );
  if (display.isInkMode) {
    await libraryBudget;
  } else {
    await Future.wait<void>([
      LiquidGlassWidgets.initialize(),
      libraryBudget,
    ]);
  }

  runApp(
    LiquidGlassWidgets.wrap(
      brightnessResolver: Theme.maybeBrightnessOf,
      child: MoyueApp(
        display: display,
        initialLibrary: initialLibrary,
        updatePrompt: !kIsWeb && defaultTargetPlatform == TargetPlatform.android
            ? AppUpdatePrompt()
            : null,
      ),
    ),
  );
}
