import 'package:flutter/material.dart';
import 'package:moyue_application/core/i18n/moyue_error_feedback.dart';
import 'package:moyue_application/core/i18n/moyue_i18n.dart';
import 'package:moyue_application/widgets/moyue_alert_dialog.dart';
import 'package:moyue_application/services/app_update_service.dart';
import 'package:moyue_application/services/app_version_service.dart';

class AppUpdatePrompt {
  AppUpdatePrompt({this._service = const AppUpdateService()});

  final AppUpdateService _service;
  Future<AppUpdateCheck>? _pending;
  bool _dialogOpen = false;

  Future<void> checkAtStartup(BuildContext context) async {
    final result = await _check();
    if (context.mounted && result.status == AppUpdateStatus.required) {
      await _show(context, initialResult: result);
    }
  }

  Future<void> showManualCheck(BuildContext context) => _show(context);

  Future<AppUpdateCheck> _check() =>
      _pending ??= _service.check().whenComplete(() {
        _pending = null;
      });

  Future<void> _show(
    BuildContext context, {
    AppUpdateCheck? initialResult,
  }) async {
    if (_dialogOpen) return;
    _dialogOpen = true;
    try {
      final pending = initialResult == null ? _check() : null;
      await showMoyueDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _UpdateDialog(
          initialResult: initialResult,
          pending: pending,
          check: _check,
        ),
      );
    } finally {
      _dialogOpen = false;
    }
  }
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({
    required this.initialResult,
    required this.pending,
    required this.check,
  });

  final AppUpdateCheck? initialResult;
  final Future<AppUpdateCheck>? pending;
  final Future<AppUpdateCheck> Function() check;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  late Future<AppUpdateCheck>? _result = widget.pending;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return FutureBuilder<AppUpdateCheck>(
      initialData: widget.initialResult,
      future: _result,
      builder: (context, snapshot) {
        final result = snapshot.data;
        final loading = snapshot.connectionState == ConnectionState.waiting;
        final status = loading ? null : result?.status;
        final requiredUpdate = status == AppUpdateStatus.required;
        final hasUpdate = requiredUpdate || status == AppUpdateStatus.available;
        final current = result?.current;
        final release = result?.release;
        return PopScope(
          canPop: !loading && !requiredUpdate,
          child: moyueAlertDialog(
            scrollable: true,
            title: Text(
              requiredUpdate ? l10n.updateRequiredTitle : l10n.checkForUpdates,
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (current != null) ...[
                  _VersionDetails(
                    label: l10n.updateCurrentVersion,
                    version: current.version,
                    codename:
                        current.internalVersion ==
                            current.buildNumber?.toString()
                        ? ''
                        : current.internalVersion,
                    buildNumber: current.buildNumber,
                  ),
                  const SizedBox(height: 12),
                ],
                if (release != null) ...[
                  _VersionDetails(
                    label: l10n.updateRemoteVersion,
                    version: release.version,
                    codename: release.codename,
                    buildNumber: release.buildNumber,
                  ),
                  const SizedBox(height: 12),
                ],
                Text(switch (status) {
                  null => l10n.updateChecking,
                  AppUpdateStatus.unavailable => l10n.updateReleaseUnavailable,
                  AppUpdateStatus.latest => l10n.updateAlreadyLatest,
                  AppUpdateStatus.available => l10n.updateAvailable,
                  AppUpdateStatus.required => l10n.updateMinimumBuild(
                    release!.requiredBelowBuildNumber!,
                  ),
                  AppUpdateStatus.failed => l10n.updateCheckFailed,
                }),
                if (loading) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                ],
              ],
            ),
            actions: [
              if (!loading && !requiredUpdate)
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(l10n.close),
                ),
              if (status == AppUpdateStatus.failed ||
                  status == AppUpdateStatus.unavailable)
                FilledButton(
                  onPressed: () => setState(() => _result = widget.check()),
                  child: Text(l10n.retryOperation),
                ),
              if (hasUpdate && release != null)
                FilledButton(
                  onPressed: () =>
                      openMoyueExternalLink(context, release.downloadUrl),
                  child: Text(l10n.updateDownload),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _VersionDetails extends StatelessWidget {
  const _VersionDetails({
    required this.label,
    required this.version,
    required this.codename,
    required this.buildNumber,
  });

  final String label;
  final String version;
  final String codename;
  final int? buildNumber;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelLarge),
        Text(
          AppVersionService.formatVersion(
            version: version,
            internalVersion: codename,
          ),
        ),
        if (buildNumber case final number?)
          Text(context.l10n.updateBuildNumber(number)),
      ],
    );
  }
}
