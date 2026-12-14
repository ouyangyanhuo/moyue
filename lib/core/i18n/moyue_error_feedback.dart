import 'package:flutter/widgets.dart';
import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/core/moyue_error_log.dart';
import 'package:moyue_application/widgets/moyue_transient_message.dart';
import 'package:url_launcher/url_launcher.dart';

export 'package:moyue_application/core/moyue_error_log.dart';

String documentFailureMessage(BuildContext context, Object? error) {
  final l10n = context.l10n;
  if (error is! DocumentFailure) return l10n.operationRetryHint;
  return switch (error.reason) {
    DocumentFailureReason.unsupportedType => l10n.chooseSupportedDocument,
    DocumentFailureReason.unreadableFile => l10n.importFileUnreadable,
    DocumentFailureReason.textTooLarge => l10n.documentTextLimit(error.limitMb!),
    DocumentFailureReason.packageTooLarge => l10n.packageTooLarge,
    DocumentFailureReason.invalidArchive => l10n.invalidDocumentPackage,
    DocumentFailureReason.encryptedArchive => l10n.encryptedDocumentPackage,
    DocumentFailureReason.tooFewFiles => l10n.packageNeedsTwoFiles,
    DocumentFailureReason.noDocuments => l10n.packageNeedsDocument,
    DocumentFailureReason.unsupportedArchiveEntry =>
      l10n.unsupportedPackageEntry,
    DocumentFailureReason.duplicateFolder => l10n.duplicateFolderName,
    DocumentFailureReason.destinationMissing => l10n.documentDestinationMissing,
    DocumentFailureReason.invalidMove => l10n.invalidFolderMove,
    DocumentFailureReason.emptyExport => l10n.emptyFolderExport,
    DocumentFailureReason.exportTooLarge => l10n.exportPackageTooLarge,
  };
}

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
