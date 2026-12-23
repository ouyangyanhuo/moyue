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
    this.releaseNotes = const [],
    this.localizedReleaseNotes = const {},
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
    int? requiredBelow;
    if (forceUpdate) {
      if (minimumBuildNumber == null) {
        // When forceUpdate is enabled without an explicit lower bound,
        // require updating to the published build.
        requiredBelow = buildNumber;
      } else if (minimumBuildNumber is! int ||
          minimumBuildNumber <= 0 ||
          minimumBuildNumber > buildNumber) {
        throw const FormatException('Invalid minimum supported build number');
      } else {
        requiredBelow = minimumBuildNumber;
      }
    }

    final rawNotes = data['releaseNotes'] ?? data['changelog'] ?? data['notes'];
    final parsedNotes = _parseReleaseNotes(rawNotes);

    return AppUpdateRelease._(
      version: version.trim(),
      buildNumber: buildNumber,
      codename: codename.trim(),
      downloadUrl: uri,
      requiredBelowBuildNumber: requiredBelow,
      releaseNotes: parsedNotes.fallback,
      localizedReleaseNotes: parsedNotes.localized,
    );
  }

  static ({List<String> fallback, Map<String, List<String>> localized})
  _parseReleaseNotes(Object? raw) {
    List<String> parseLines(Object? value) {
      if (value is String) {
        return value
            .split(RegExp(r'\r?\n'))
            .map((line) => line.trim())
            .where((line) => line.isNotEmpty)
            .toList(growable: false);
      }
      if (value is List) {
        final lines = <String>[];
        for (final item in value) {
          if (item is String) {
            final trimmed = item.trim();
            if (trimmed.isNotEmpty) lines.add(trimmed);
          }
        }
        return List.unmodifiable(lines);
      }
      return const [];
    }

    if (raw is Map) {
      final localized = <String, List<String>>{};
      for (final entry in raw.entries) {
        final key = entry.key.toString().trim().toLowerCase();
        if (key.isEmpty) continue;
        final lines = parseLines(entry.value);
        if (lines.isNotEmpty) {
          localized[key] = lines;
        }
      }
      final fallback =
          localized['zh'] ??
          localized['en'] ??
          (localized.isEmpty ? const <String>[] : localized.values.first);
      return (fallback: fallback, localized: Map.unmodifiable(localized));
    }

    return (fallback: parseLines(raw), localized: const {});
  }

  final String version;
  final int buildNumber;
  final String codename;
  final Uri downloadUrl;
  final int? requiredBelowBuildNumber;
  final List<String> releaseNotes;
  final Map<String, List<String>> localizedReleaseNotes;

  bool get hasReleaseNotes =>
      releaseNotes.isNotEmpty || localizedReleaseNotes.isNotEmpty;

  /// Returns release notes matching [languageCode] (for example `zh` or `en`),
  /// falling back to the default notes when a localized variant is absent.
  List<String> notesForLanguage(String languageCode) {
    final normalized = languageCode.trim().toLowerCase();
    if (normalized.isNotEmpty) {
      final exact = localizedReleaseNotes[normalized];
      if (exact != null && exact.isNotEmpty) return exact;
      final base = normalized.split(RegExp(r'[-_]')).first;
      final matchedBase = localizedReleaseNotes[base];
      if (matchedBase != null && matchedBase.isNotEmpty) return matchedBase;
    }
    return releaseNotes;
  }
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
