import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/app_config.dart';
import '../models/app_version.dart';

class AppUpdateService {
  AppUpdateService({http.Client? client}) : _client = client;

  static final shared = AppUpdateService();
  static final _repositoryUri = Uri.https(
    'github.com',
    '/${AppConfig.githubRepository}',
  );
  static const _starPromptOpenedKey = 'update_star_prompt_opened';
  static final _manifestUri = Uri.https(
    'github.com',
    '/${AppConfig.githubRepository}/releases/latest/download/lce-music-update.json',
  );
  static const _cacheDuration = Duration(minutes: 5);
  static const _requestTimeout = Duration(seconds: 8);

  final http.Client? _client;
  ({DateTime checkedAt, AppVersionInfo? update})? _latestCheck;
  Future<AppVersionInfo?>? _pendingCheck;

  static bool get isSupportedPlatform {
    return !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  }

  /// 首页复用近期结果，手动检查请求最新发布信息，并与正在进行的检查共享请求。
  Future<AppVersionInfo?> checkForUpdate({bool refresh = false}) async {
    if (!isSupportedPlatform) {
      return null;
    }

    final pending = _pendingCheck;
    if (pending != null) return pending;

    final lastCheck = _latestCheck;
    if (!refresh &&
        lastCheck != null &&
        DateTime.now().difference(lastCheck.checkedAt) < _cacheDuration) {
      return lastCheck.update;
    }

    final check = _fetchUpdateManifest();
    _pendingCheck = check;
    try {
      final update = await check;
      _latestCheck = (checkedAt: DateTime.now(), update: update);
      return update;
    } finally {
      _pendingCheck = null;
    }
  }

  Future<AppVersionInfo?> _fetchUpdateManifest() async {
    final client = _client ?? http.Client();
    try {
      final response = await client.get(_manifestUri).timeout(_requestTimeout);
      // 正式 APK 上传后才发布清单，旧 Release 或尚在构建时可能返回 404。
      if (response.statusCode == 404) return null;
      if (response.statusCode != 200) {
        throw StateError('GitHub 返回 HTTP ${response.statusCode}');
      }

      final manifest = jsonDecode(utf8.decode(response.bodyBytes));
      if (manifest is! Map<String, dynamic> || manifest['version'] is! String) {
        throw const FormatException('GitHub 更新清单格式无效');
      }
      return _findAndroidUpdate(manifest);
    } finally {
      if (_client == null) client.close();
    }
  }

  AppVersionInfo? _findAndroidUpdate(Map<String, dynamic> manifest) {
    final tag = (manifest['version'] as String).trim();
    if (!tag.startsWith('v') || !AppVersionInfo.isNewerThanCurrent(tag)) {
      return null;
    }

    // 固定下载仓库，只接受本版本的正式 APK 文件名。
    final apkName = 'lce-music-android-$tag.apk';
    if (manifest['apk'] != apkName) return null;
    final downloadUri = Uri.https(
      'github.com',
      '/${AppConfig.githubRepository}/releases/download/$tag/$apkName',
    );
    final notes = manifest['notes'];
    return AppVersionInfo(
      versionName: tag.substring(1),
      updateContent: notes is String ? notes : '',
      downloadUri: downloadUri,
    );
  }

  Future<bool> shouldShowStarPrompt() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_starPromptOpenedKey) != true;
    } catch (_) {
      // 读取偏好失败时跳过可选引导，仍展示更新说明和下载入口。
      return false;
    }
  }

  Future<bool> openRepository({bool fromStarPrompt = false}) async {
    try {
      final opened = await launchUrl(
        _repositoryUri,
        mode: LaunchMode.externalApplication,
      );
      if (!opened || !fromStarPrompt) return opened;
    } catch (_) {
      return false;
    }

    // 仅记录引导已成功跳转，跨版本生效，不代表用户已经点了 Star。
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_starPromptOpenedKey, true);
    } catch (_) {
      // 偏好保存失败不影响已完成的跳转。
    }
    return true;
  }

  Future<void> openDownloadInBrowser(AppVersionInfo version) async {
    final success = await launchUrl(
      version.downloadUri,
      mode: LaunchMode.externalApplication,
    );
    if (!success) {
      throw StateError('无法在浏览器中打开下载链接');
    }
  }
}
