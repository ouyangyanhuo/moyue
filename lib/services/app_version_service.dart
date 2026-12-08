import 'package:package_info_plus/package_info_plus.dart';

typedef AppBuildVersion = ({
  String version,
  String internalVersion,
  int? buildNumber,
});

class AppVersionService {
  const AppVersionService._();

  /// 内部版本号/代号由构建参数提供，例如：
  /// `--dart-define=MOYUE_INTERNAL_VERSION=Banana`。
  /// 未提供时，[displayVersion] 会使用逻辑构建号。
  static const internalVersion = String.fromEnvironment(
    'MOYUE_INTERNAL_VERSION',
    defaultValue: '',
  );

  /// 逻辑构建号由构建参数提供，例如：
  /// `--dart-define=MOYUE_BUILD_NUMBER=13`。
  ///
  /// Android 使用 `--split-per-abi` 构建时会自动给 `versionCode` 加上
  /// `1000 * ABI_VERSION`（例如 arm64-v8a 为 `2013`），因此更新检测与展示
  /// 优先采用此逻辑构建号；未提供时回退到安装包自身构建号。
  static const definedBuildNumber = String.fromEnvironment(
    'MOYUE_BUILD_NUMBER',
    defaultValue: '',
  );

  static int? resolveBuildNumber({
    required String platformBuildNumber,
    String compileTimeBuildNumber = definedBuildNumber,
  }) {
    final defined = int.tryParse(compileTimeBuildNumber.trim());
    if (defined != null && defined > 0) return defined;
    return int.tryParse(platformBuildNumber.trim());
  }

  static Future<AppBuildVersion> readBuildVersion() async {
    final package = await PackageInfo.fromPlatform();
    final resolvedBuildNumber = resolveBuildNumber(
      platformBuildNumber: package.buildNumber,
    );
    final fallbackInternal =
        resolvedBuildNumber?.toString() ?? package.buildNumber.trim();
    return (
      version: package.version.trim(),
      internalVersion: internalVersion.trim().isEmpty
          ? fallbackInternal
          : internalVersion.trim(),
      buildNumber: resolvedBuildNumber,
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
