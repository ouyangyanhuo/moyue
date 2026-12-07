import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:moyue_application/core/moyue_error_log.dart';
import 'package:moyue_application/services/app_version_service.dart';

enum AppUpdateStatus { unavailable, latest, available, required, failed }

class AppUpdateRelease {
  const AppUpdateRelease._({
    required this.version,
    required this.buildNumber,
    required this.codename,
    required this.downloadUrl,
    required this.requiredBelowBuildNumber,
  });

  factory AppUpdateRelease._fromJson(Map<String, dynamic> data) {
    final version = data['version'];
    final buildNumber = data['buildNumber'];
    final codename = data['codename'] ?? '';
    final downloadUrl = data['downloadUrl'];
    final forceUpdate = data['forceUpdate'] ?? false;
    final minimumBuildNumber = data['minSupportedBuildNumber'];
    if (version is! String ||
        version.trim().isEmpty ||
        buildNumber is! int ||
        buildNumber <= 0 ||
        codename is! String ||
        downloadUrl is! String ||
        forceUpdate is! bool) {
      throw const FormatException('Invalid Android release metadata');
    }
    final uri = Uri.tryParse(downloadUrl.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('Invalid release download URL');
    }
    if (forceUpdate &&
        (minimumBuildNumber is! int ||
            minimumBuildNumber <= 0 ||
            minimumBuildNumber > buildNumber)) {
      throw const FormatException('Invalid minimum supported build number');
    }

    return AppUpdateRelease._(
      version: version.trim(),
      buildNumber: buildNumber,
      codename: codename.trim(),
      downloadUrl: uri,
      requiredBelowBuildNumber: forceUpdate ? minimumBuildNumber as int : null,
    );
  }

  final String version;
  final int buildNumber;
  final String codename;
  final Uri downloadUrl;
  final int? requiredBelowBuildNumber;
}

class AppUpdateCheck {
  const AppUpdateCheck({this.current, this.release, required this.status});

  final AppBuildVersion? current;
  final AppUpdateRelease? release;
  final AppUpdateStatus status;
}

class AppUpdateService {
  const AppUpdateService({this._client});

  static final _endpoint = Uri.https(
    'api.fmcf.cc',
    '/api/v3/s/build/moyue_update.json',
  );

  final http.Client? _client;

  Future<AppUpdateCheck> check() async {
    AppBuildVersion? current;
    try {
      current = await AppVersionService.readBuildVersion();
      final buildNumber = current.buildNumber;
      if (buildNumber == null || buildNumber <= 0) {
        throw const FormatException('Invalid installed build number');
      }

      final release = await _fetchRelease();
      if (release == null) {
        return AppUpdateCheck(
          current: current,
          status: AppUpdateStatus.unavailable,
        );
      }

      final minimum = release.requiredBelowBuildNumber;
      final status = switch (buildNumber) {
        _ when buildNumber >= release.buildNumber => AppUpdateStatus.latest,
        _ when minimum != null && buildNumber < minimum =>
          AppUpdateStatus.required,
        _ => AppUpdateStatus.available,
      };
      return AppUpdateCheck(current: current, release: release, status: status);
    } on Object catch (error, stack) {
      logMoyueFailure('Check for app updates', error, stack);
      return AppUpdateCheck(current: current, status: AppUpdateStatus.failed);
    }
  }

  Future<AppUpdateRelease?> _fetchRelease() async {
    final client = _client ?? http.Client();
    try {
      final response = await client
          .get(
            _endpoint,
            headers: {
              'Accept': 'application/json',
              'Cache-Control': 'no-cache',
            },
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 204) return null;
      if (response.statusCode != 200) {
        throw http.ClientException(
          'Update API returned ${response.statusCode}',
        );
      }
      final body = utf8.decode(response.bodyBytes).trim();
      if (body.isEmpty) return null;

      final data = jsonDecode(body);
      if (data is! Map<String, dynamic> || !data.containsKey('android')) {
        throw const FormatException('Invalid update API response');
      }
      final release = data['android'];
      if (release == null) return null;
      if (release is! Map<String, dynamic>) {
        throw const FormatException('Invalid Android update metadata');
      }
      return AppUpdateRelease._fromJson(release);
    } finally {
      if (_client == null) client.close();
    }
  }
}
