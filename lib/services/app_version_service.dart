import 'package:package_info_plus/package_info_plus.dart';

typedef AppBuildVersion = ({String version, String internalVersion});

class AppVersionService {
  const AppVersionService._();

  /// 内部版本号/代号由构建参数提供，例如：
  /// `--dart-define=MOYUE_INTERNAL_VERSION=Banana`。
  /// 未提供时，[displayVersion] 会使用安装包自身的构建号。
  static const internalVersion = String.fromEnvironment(
    'MOYUE_INTERNAL_VERSION',
    defaultValue: '',
  );

  static Future<AppBuildVersion> readBuildVersion() async {
    final package = await PackageInfo.fromPlatform();
    return (
      version: package.version.trim(),
      internalVersion: internalVersion.trim().isEmpty
          ? package.buildNumber.trim()
          : internalVersion.trim(),
    );
  }

  static Future<String> displayVersion() async {
    final build = await readBuildVersion();
    return formatVersion(
      version: build.version,
      internalVersion: build.internalVersion,
    );
  }

  static String formatVersion({
    required String version,
    required String internalVersion,
  }) {
    final publicVersion = version.trim();
    final internal = internalVersion.trim();
    if (publicVersion.isEmpty) return internal;
    if (internal.isEmpty) return publicVersion;
    return '$publicVersion($internal)';
  }
}
