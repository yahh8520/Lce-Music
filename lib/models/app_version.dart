import '../config/app_config.dart';

class AppVersionInfo {
  const AppVersionInfo({
    required this.versionName,
    required this.updateContent,
    required this.downloadUri,
  });

  final String versionName;
  final String updateContent;
  final Uri downloadUri;

  /// 仅接受正式版标签，按主、次、补丁版本号逐段比较。
  static bool isNewerThanCurrent(String versionName) {
    final latest = _releaseVersionParts(versionName);
    final current = _releaseVersionParts(AppConfig.appVersion);
    if (latest == null || current == null) return false;
    for (var index = 0; index < current.length; index++) {
      final order = latest[index].compareTo(current[index]);
      if (order != 0) return order > 0;
    }
    return false;
  }
}

final _releaseVersionPattern = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)$');

List<int>? _releaseVersionParts(String name) {
  final match = _releaseVersionPattern.firstMatch(name.trim());
  if (match == null) return null;
  final major = int.tryParse(match.group(1)!);
  final minor = int.tryParse(match.group(2)!);
  final patch = int.tryParse(match.group(3)!);
  if (major == null || minor == null || patch == null) return null;
  return [major, minor, patch];
}
