import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Reads the version of the app that is actually installed.
///
/// The version is whatever the build stamped into the platform bundle
/// (`pubspec.yaml`'s `version`, or the `--build-name` / `--build-number` a
/// release workflow passes), so About never drifts from the real build
/// (docs/VERSIONING.md). Kept behind this interface so the platform package can
/// be replaced, and so tests can supply a version.
abstract interface class AppVersionSource {
  /// The version as `name+build` (for example `0.1.0+42`), or null if the
  /// platform could not report it.
  Future<String?> loadVersion();
}

final appVersionSourceProvider = Provider<AppVersionSource>((ref) {
  return const PackageInfoAppVersionSource();
});

final appVersionProvider = FutureProvider<String?>((ref) {
  return ref.watch(appVersionSourceProvider).loadVersion();
});

/// `package_info_plus` reads the bundle's own metadata: Info.plist on iOS and
/// macOS, the package manager on Android, and the exe's version resource on
/// Windows. It makes no network request on these platforms.
class PackageInfoAppVersionSource implements AppVersionSource {
  const PackageInfoAppVersionSource();

  static final _log = appLogger('AppVersion');

  @override
  Future<String?> loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return formatAppVersion(
        version: info.version,
        buildNumber: info.buildNumber,
      );
    } on Object catch (error) {
      _log.warning('Could not read the app version: ${error.runtimeType}');
      return null;
    }
  }
}

/// Joins a version name and build number the way `pubspec.yaml` writes them.
/// Returns null when the platform reported no version name.
String? formatAppVersion({
  required String version,
  required String buildNumber,
}) {
  final name = version.trim();
  final build = buildNumber.trim();
  if (name.isEmpty) return null;
  return build.isEmpty ? name : '$name+$build';
}
