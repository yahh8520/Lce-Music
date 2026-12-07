import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'device_info_service.dart';

/// 在 Android 13 及以上提供一次通知权限说明。
class NotificationPermissionService {
  static final instance = NotificationPermissionService();

  static const _handledKey = 'settings.notification_permission_explained';
  static const _android13ApiLevel = 33;

  bool _checking = false;
  bool _handledInSession = false;

  /// [explain] 返回 true 表示申请，false 表示跳过，null 表示页面已失效。
  Future<void> maybeRequest({required Future<bool?> Function() explain}) async {
    if (_checking || _handledInSession) return;

    _checking = true;
    try {
      final sdk = await const DeviceInfoService().getAndroidSdkInt();
      if (sdk == null || sdk < _android13ApiLevel) return;

      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_handledKey) == true ||
          await Permission.notification.isGranted) {
        return;
      }

      final shouldRequest = await explain();
      if (shouldRequest == null) return;

      // 先记住选择，系统弹窗被拒绝或中断后也无需再次说明。
      _handledInSession = true;
      await prefs.setBool(_handledKey, true);
      if (shouldRequest) await Permission.notification.request();
    } on Exception catch (error) {
      debugPrint('通知权限流程失败：$error');
    } finally {
      _checking = false;
    }
  }
}
