import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lce_music/config/app_config.dart';
import 'package:lce_music/models/app_version.dart';
import 'package:lce_music/services/app_update_service.dart';
import 'package:lce_music/ui/app_theme.dart';
import 'package:lce_music/ui/widgets/app_update_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  group('更新弹窗', () {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final launches = <MethodCall>[];
    final star = find.text('前往 GitHub Star');
    final download = find.text('立即更新');
    final later = find.text('以后再说');
    final apk = Uri.parse(
      '$_repository/releases/download/$_nextTag/lce-music-android-$_nextTag.apk',
    );

    setUp(() {
      debugDefaultTargetPlatformOverride = null;
      SharedPreferences.setMockInitialValues({});
      launches.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            launches.add(call);
            return true;
          });
    });

    Future<void> showUpdate(
      WidgetTester tester, {
      String notes = '- 优化歌词页底部操作按钮\n- 支持快捷调整歌词大小\n- 优化通知卡片按钮排列顺序',
      String? version,
      bool dark = true,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? AppTheme.dark() : AppTheme.light(),
          home: const Scaffold(),
        ),
      );
      unawaited(
        showAppUpdateDialog(
          context: tester.element(find.byType(Scaffold)),
          service: AppUpdateService(),
          version: AppVersionInfo(
            versionName: version ?? _nextTag.substring(1),
            updateContent: notes,
            downloadUri: apk,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('外部打开项目后仍可下载，后续版本不再展示引导', (tester) async {
      await showUpdate(tester);
      expect(find.text('发现新版本 ${_nextTag.substring(1)}'), findsOneWidget);
      expect(find.text('本次更新'), findsOneWidget);
      expect(find.text('优化歌词页底部操作按钮', findRichText: true), findsOneWidget);
      expect(find.text('喜欢 Lce Music？'), findsOneWidget);
      expect(launches, isEmpty);

      await tester.tap(star);
      await tester.pumpAndSettle();
      expect(launches.single.method, 'launch');
      expect(launches.single.arguments, containsPair('url', _repository));
      expect(launches.single.arguments, containsPair('useWebView', false));
      expect(download, findsOneWidget);

      await tester.tap(download);
      await tester.pumpAndSettle();
      expect(launches.last.arguments, containsPair('url', apk.toString()));
      expect(find.byType(AlertDialog), findsNothing);

      await showUpdate(tester, version: '9.9.9');
      expect(star, findsNothing);
      expect(download, findsOneWidget);
    });

    testWidgets('暂缓更新不跳转也不隐藏引导，可不点 Star 直接下载', (tester) async {
      await showUpdate(tester, notes: '  ', dark: false);
      expect(find.text('暂无更新说明', findRichText: true), findsOneWidget);
      await tester.tap(later);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(launches, isEmpty);

      await showUpdate(tester, notes: '1. 更新歌词\n2. 优化通知', dark: false);
      expect(find.text('2.'), findsOneWidget);
      expect(star, findsOneWidget);
      await tester.tap(download);
      await tester.pumpAndSettle();
      expect(launches.single.arguments, containsPair('url', apk.toString()));
      expect(await AppUpdateService().shouldShowStarPrompt(), isTrue);
    });

    testWidgets('仓库跳转失败允许重试，关于页单独打开仓库不影响弹窗', (tester) async {
      await openGitHubRepository(AppUpdateService.shared);
      expect(launches.single.arguments, containsPair('url', _repository));
      await showUpdate(tester);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => false);
      await tester.tap(star);
      await tester.pumpAndSettle();
      expect(download, findsOneWidget);
      expect(await AppUpdateService().shouldShowStarPrompt(), isTrue);
      await tester.tap(later);
      await tester.pumpAndSettle();
      await showUpdate(tester);
      expect(star, findsOneWidget);
    });

    testWidgets('小屏长日志可滚动至引导，底部更新按钮保持可用', (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 480));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await showUpdate(
        tester,
        notes: List.filled(30, '- 优化 **播放** 体验').join('\n'),
      );
      expect(download.hitTestable(), findsOneWidget);
      expect(star.hitTestable(), findsNothing);
      await tester.ensureVisible(star);
      await tester.pumpAndSettle();
      expect(star.hitTestable(), findsOneWidget);
      expect(download.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
