import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:moyue_application/app/moyue_app.dart';
import 'package:moyue_application/core/display/display_preferences.dart';
import 'package:moyue_application/features/settings/app_update_prompt.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:moyue_application/widgets/moyue_guide_overlay.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    const dir = 'native/moyue_core/third_party/lexbor';
    final notice = await rootBundle.loadString('$dir/NOTICE');
    final license = await rootBundle.loadString('$dir/LICENSE');
    yield LicenseEntryWithLineBreaks(['Lexbor'], '$notice\n$license');
  });
  MoyueGuidePreferences.enabled = true;
  final display = MoyueDisplayPreferences();
  MoyueLibrarySnapshot? initialLibrary;
  // Kick off library index loading immediately in parallel with lightweight
  // local preferences (skipping WallpaperManager IPC before the first frame).
  final library = MoyueLibrarySnapshot.load(
    MoyueStorageService.instance,
  ).then<void>((snapshot) {
    initialLibrary = snapshot;
  });
  // One shared startup window. The library request continues after timeout.
  final libraryBudget = library.timeout(
    const Duration(milliseconds: 160),
    onTimeout: () {},
  );
  await Future.wait<void>([
    display.load(includeSystemAppearance: false),
    LiquidGlassWidgets.initialize(),
    libraryBudget,
  ]);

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
