import 'package:package_info_plus/package_info_plus.dart';

/// Read only local package metadata. Unavailable metadata disables protocol
/// requests while allowing the rest of application startup to complete.
Future<String?> readInstalledAppVersion({
  Future<PackageInfo> Function()? loadPackageInfo,
}) async {
  try {
    final info = await (loadPackageInfo ?? PackageInfo.fromPlatform)();
    if (info.version.isEmpty) return null;
    final version = info.buildNumber.isEmpty
        ? info.version
        : '${info.version}+${info.buildNumber}';
    if (version.trim() != version ||
        version.runes.length > 32 ||
        version.contains('|') ||
        version.runes.any(
          (value) => value < 32 || (value >= 127 && value <= 159),
        )) {
      return null;
    }
    return version;
  } catch (_) {
    return null;
  }
}
