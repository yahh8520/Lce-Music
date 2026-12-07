import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kgka_music_hl/services/notification_permission_service.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  const deviceChannel = MethodChannel('kgka_music_hl/device');
  const permissionsChannel = MethodChannel(
    'flutter.baseflow.com/permissions/methods',
  );

  late NotificationPermissionService service;
  late int sdkInt;
  late int deviceChecks;
  late PermissionStatus permission;
  late bool requestFails;
  late List<String> events;

  Future<bool> explain() async {
    events.add('说明');
    return true;
  }

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    service = NotificationPermissionService();
    sdkInt = 33;
    deviceChecks = 0;
    permission = PermissionStatus.denied;
    requestFails = false;
    events = [];

    messenger.setMockMethodCallHandler(deviceChannel, (call) async {
      expect(call.method, 'getAndroidSdkInt');
      deviceChecks++;
      return sdkInt;
    });
    messenger.setMockMethodCallHandler(permissionsChannel, (call) async {
      final notification = Permission.notification.value;
      switch (call.method) {
        case 'checkPermissionStatus':
          expect(call.arguments, notification);
          events.add('检查');
          return permission.index;
        case 'requestPermissions':
          expect(call.arguments, [notification]);
          events.add('申请');
          if (requestFails) throw PlatformException(code: 'request_failed');
          return {notification: permission.index};
        default:
          fail('意外的平台调用：${call.method}');
      }
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(deviceChannel, null);
    messenger.setMockMethodCallHandler(permissionsChannel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('首次先说明再申请，系统拒绝后重新进入也只提示一次', () async {
    await service.maybeRequest(explain: explain);
    await (await SharedPreferences.getInstance()).reload();
    await NotificationPermissionService().maybeRequest(explain: explain);

    expect(events, ['检查', '说明', '申请']);
  });

  test('主动跳过会记住选择', () async {
    await service.maybeRequest(
      explain: () async {
        events.add('跳过');
        return false;
      },
    );
    await (await SharedPreferences.getInstance()).reload();
    await NotificationPermissionService().maybeRequest(explain: explain);

    expect(events, ['检查', '跳过']);
  });

  test('已有通知权限时跳过说明和申请', () async {
    permission = PermissionStatus.granted;
    await service.maybeRequest(explain: explain);

    expect(events, ['检查']);
  });

  test('Android 12L 不检查或申请通知权限', () async {
    sdkInt = 32;
    await service.maybeRequest(explain: explain);

    expect(deviceChecks, 1);
    expect(events, isEmpty);
  });

  test('非 Android 平台不调用原生通道', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await service.maybeRequest(explain: explain);

    expect(deviceChecks, 0);
    expect(events, isEmpty);
  });

  test('无法读取 Android 版本时跳过申请', () async {
    messenger.setMockMethodCallHandler(deviceChannel, (call) async {
      throw PlatformException(code: 'device_info_failed');
    });
    await service.maybeRequest(explain: explain);

    expect(events, isEmpty);
  });

  test('系统申请异常不影响调用方且不会反复提示', () async {
    requestFails = true;
    await service.maybeRequest(explain: explain);
    await service.maybeRequest(explain: explain);

    expect(events, ['检查', '说明', '申请']);
  });

  test('页面失效时可在下次进入后重新显示说明', () async {
    await service.maybeRequest(explain: () async => null);
    await service.maybeRequest(explain: explain);

    expect(events, ['检查', '检查', '说明', '申请']);
  });

  test('并发检查只显示一次权限说明', () async {
    final explaining = Completer<void>();
    final choice = Completer<bool>();
    final firstRequest = service.maybeRequest(
      explain: () {
        events.add('说明');
        explaining.complete();
        return choice.future;
      },
    );

    await explaining.future;
    await service.maybeRequest(explain: explain);
    choice.complete(true);
    await firstRequest;

    expect(events, ['检查', '说明', '申请']);
  });
}
