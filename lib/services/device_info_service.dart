import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 查询 Android 设备类型和系统版本。
class DeviceInfoService {
  const DeviceInfoService();

  static const MethodChannel _channel = MethodChannel('kgka_music_hl/device');

  static bool get isSupportedPlatform {
    return !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  }

  /// 是否为 Android Automotive 车机。
  Future<bool> isAutomotive() async {
    if (!isSupportedPlatform) return false;
    try {
      return await _channel.invokeMethod<bool>('isAutomotive') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 返回 Android API 级别，设备不支持或桥接不可用时返回 null。
  Future<int?> getAndroidSdkInt() async {
    if (!isSupportedPlatform) return null;
    try {
      return await _channel.invokeMethod<int>('getAndroidSdkInt');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
