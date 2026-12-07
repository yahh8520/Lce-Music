import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lce_music/models/app_version.dart';
import 'package:lce_music/services/app_update_service.dart';
import 'package:lce_music/services/music_api.dart';

class _VersionApi extends Fake implements MusicApi {
  _VersionApi(this.version);

  final AppVersionInfo version;

  @override
  Future<AppVersionInfo> latestAppVersion(AppUpdatePlatform platform) async {
    expect(platform, AppUpdatePlatform.android);
    return version;
  }
}

AppUpdateService _service(String versionName, int versionCode) {
  return AppUpdateService(
    _VersionApi(
      AppVersionInfo(
        platform: 'android',
        versionName: versionName,
        versionCode: versionCode,
        updateContent: '',
        downloadUrl: '',
        forceUpdate: true,
      ),
    ),
  );
}

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('4.0.0 同版本即使标记强制更新也不提示', () async {
    expect(await _service('v4.0.0+500', 500).checkForUpdate(), isNull);
  });

  test('更旧的版本不因编码较大而提示更新', () async {
    expect(await _service('3.10.0', 3100).checkForUpdate(), isNull);
  });

  test('比 4.0.0 更新的版本仍可提示', () async {
    final version = await _service('4.0.1', 3).checkForUpdate();
    expect(version?.versionName, '4.0.1');
  });

  test('旧记录缺少版本名时仍可使用版本编码', () async {
    expect(await _service('', 400).checkForUpdate(), isNull);
    final version = await _service('', 401).checkForUpdate();
    expect(version?.versionCode, 401);
  });
}
