import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lce_music/config/app_config.dart';
import 'package:lce_music/services/app_update_service.dart';

const _repository = 'https://github.com/yahh8520/Lce-Music';
const _manifestUrl =
    '$_repository/releases/latest/download/lce-music-update.json';
final _versionParts = AppConfig.appVersion.split('.');
final _nextTag =
    'v${_versionParts[0]}.${_versionParts[1]}.'
    '${int.parse(_versionParts[2]) + 1}';

http.Response _manifest(String tag, {String? apk}) => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'version': tag,
      'apk': apk ?? 'lce-music-android-$tag.apk',
      'notes': '- 修复播放问题',
    }),
  ),
  200,
);

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('直接读取公开附件并返回正式 APK 和中文更新说明', () async {
    final service = AppUpdateService(
      client: MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.toString(), _manifestUrl);
        expect(request.headers['authorization'], isNull);
        return _manifest(_nextTag);
      }),
    );

    final update = await service.checkForUpdate();

    expect(update?.versionName, _nextTag.substring(1));
    expect(update?.updateContent, '- 修复播放问题');
    expect(
      update?.downloadUri.toString(),
      '$_repository/releases/download/$_nextTag/lce-music-android-$_nextTag.apk',
    );
  });

  for (final tag in [
    'v${AppConfig.appVersion}',
    'v0.0.0',
    '$_nextTag-beta.1',
  ]) {
    test('$tag 不触发更新', () async {
      final service = AppUpdateService(
        client: MockClient((_) async => _manifest(tag)),
      );
      expect(await service.checkForUpdate(), isNull);
    });
  }

  test('只接受与标签匹配的正式 APK', () async {
    final service = AppUpdateService(
      client: MockClient((_) async {
        return _manifest(_nextTag, apk: 'lce-music-android-v0.0.0.apk');
      }),
    );
    expect(await service.checkForUpdate(), isNull);
  });

  test('清单尚未发布时没有可用更新，手动检查可以立即获取', () async {
    var requestCount = 0;
    final service = AppUpdateService(
      client: MockClient((_) async {
        requestCount++;
        return requestCount == 1 ? http.Response('', 404) : _manifest(_nextTag);
      }),
    );

    expect(await service.checkForUpdate(), isNull);
    expect(await service.checkForUpdate(), isNull);
    expect(requestCount, 1);
    expect(
      (await service.checkForUpdate(refresh: true))?.versionName,
      _nextTag.substring(1),
    );
    expect(requestCount, 2);
  });

  test('同时检查时只发起一次请求', () async {
    final response = Completer<http.Response>();
    var requestCount = 0;
    final service = AppUpdateService(
      client: MockClient((_) {
        requestCount++;
        return response.future;
      }),
    );

    final automatic = service.checkForUpdate();
    final manual = service.checkForUpdate(refresh: true);
    response.complete(_manifest(_nextTag));

    expect(await automatic, same(await manual));
    expect(requestCount, 1);
  });

  test('GitHub 暂时拒绝请求时报告错误，下次检查可以重试', () async {
    var requestCount = 0;
    final service = AppUpdateService(
      client: MockClient((_) async {
        requestCount++;
        return requestCount == 1 ? http.Response('', 429) : _manifest(_nextTag);
      }),
    );

    await expectLater(service.checkForUpdate(), throwsStateError);
    expect(await service.checkForUpdate(), isNotNull);
    expect(requestCount, 2);
  });

  test('格式错误的清单会报告检查失败', () async {
    final service = AppUpdateService(
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    await expectLater(service.checkForUpdate(), throwsFormatException);
  });

  test('其他平台不会请求 Android 更新清单', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final service = AppUpdateService(
      client: MockClient((_) async => fail('其他平台不应发起请求')),
    );
    expect(await service.checkForUpdate(), isNull);
  });
}
