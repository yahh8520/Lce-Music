import '../config/app_config.dart';
import 'music_models.dart';

enum AppUpdatePlatform {
  android('android'),
  ios('ios'),
  hm('hm');

  const AppUpdatePlatform(this.apiValue);

  final String apiValue;
}

class AppVersionInfo {
  const AppVersionInfo({
    required this.platform,
    required this.versionName,
    required this.versionCode,
    required this.updateContent,
    required this.downloadUrl,
    required this.forceUpdate,
    this.releaseDate,
  });

  final String platform;
  final String versionName;
  final int versionCode;
  final String updateContent;
  final String downloadUrl;
  final bool forceUpdate;
  final DateTime? releaseDate;

  bool get hasDownloadUrl => downloadUrl.trim().isNotEmpty;

  /// 优先按版本名逐段比较，避免构建编号较大的同版或旧版触发更新。
  bool get isNewerThanCurrent {
    final latest = _releaseVersionParts(versionName);
    final current = _releaseVersionParts(AppConfig.appVersion);
    if (latest != null && current != null) {
      for (var index = 0; index < current.length; index++) {
        final order = latest[index].compareTo(current[index]);
        if (order != 0) return order > 0;
      }
      return false;
    }
    final currentCode = normalizedVersionCode(AppConfig.appVersionCode);
    return versionCode > currentCode;
  }

  factory AppVersionInfo.fromJson(Map<String, dynamic> json) {
    return AppVersionInfo(
      platform: asString(json['platform']) ?? '',
      versionName: asString(json['versionName']) ?? '',
      versionCode: normalizedVersionCode(json['versionCode']),
      updateContent: asString(json['updateContent']) ?? '',
      downloadUrl: asString(json['downloadUrl']) ?? '',
      forceUpdate: _asBool(json['forceUpdate']),
      releaseDate: DateTime.tryParse(asString(json['releaseDate']) ?? ''),
    );
  }
}

final _releaseVersionPattern = RegExp(
  r'^v?(\d+)\.(\d+)\.(\d+)(?:-[0-9a-z.-]+)?(?:\+[0-9a-z.-]+)?$',
  caseSensitive: false,
);

List<int>? _releaseVersionParts(String name) {
  final match = _releaseVersionPattern.firstMatch(name.trim());
  if (match == null) return null;
  final major = int.tryParse(match.group(1)!);
  final minor = int.tryParse(match.group(2)!);
  final patch = int.tryParse(match.group(3)!);
  if (major == null || minor == null || patch == null) return null;
  return [major, minor, patch];
}

int normalizedVersionCode(Object? value) {
  if (value == null) {
    return 0;
  }
  if (value is int) {
    return value < 0 ? 0 : value;
  }

  final digits = value.toString().replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.isEmpty) {
    return 0;
  }
  return int.tryParse(digits) ?? 0;
}

bool _asBool(Object? value) {
  if (value is bool) {
    return value;
  }
  if (value is num) {
    return value == 1;
  }

  final text = value?.toString().trim().toLowerCase();
  return text == 'true' || text == '1';
}
