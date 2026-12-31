import 'package:flutter/widgets.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/moyue_error_log.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens an external URL in the platform browser and displays a floating toast
/// if launching fails.
Future<bool> openMoyueExternalLink(BuildContext context, Uri? uri) async {
  try {
    if (uri != null &&
        uri.hasScheme &&
        await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      return true;
    }
  } on Object catch (error, stack) {
    logMoyueFailure('Open external link', error, stack);
  }
  if (context.mounted) showMoyueSnackBar(context, context.l10n.cannotOpenLink);
  return false;
}
