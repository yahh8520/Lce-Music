import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../controllers/auth_controller.dart';
import '../controllers/player_controller.dart';
import '../models/music_models.dart';
import 'cover_service.dart';

/// 桌面小部件状态同步。
///
/// 监听播放器与登录态变化，把「当前歌曲 / 播放态 / 进度 / 封面 / 收藏」
/// 经 `kgka_music_hl/widget` 通道推给原生，由原生写入 SharedPreferences 并刷新
/// 已添加的小部件。
///
/// 刷新节奏：状态变化即时推送（120ms 防抖），播放期间每 15 秒补一次进度，
/// 避免 RemoteViews 高频刷新耗电。
class WidgetSyncService {
  WidgetSyncService({
    required this.player,
    required this.auth,
    required this.canFavorite,
  });

  /// 与原生 MainActivity.kt 注册的通道名必须完全一致，测试会校验两者。
  static const channelName = 'kgka_music_hl/widget';
  static const _channel = MethodChannel(channelName);
  static const _progressInterval = Duration(seconds: 15);

  final PlayerController player;
  final AuthController auth;
  final bool Function(Song) canFavorite;

  Timer? _debounce;
  Timer? _progressTimer;
  bool _pushing = false;
  bool _pushQueued = false;
  bool _started = false;

  String? _loadingCover;
  String? _coverSongKey;
  String? _coverPath;

  void start() {
    if (_started) return;
    _started = true;
    player.addListener(_schedulePush);
    auth.addListener(_schedulePush);
    _progressTimer = Timer.periodic(_progressInterval, (_) {
      if (player.isPlaying) _schedulePush();
    });
    _schedulePush();
  }

  void dispose() {
    _started = false;
    player.removeListener(_schedulePush);
    auth.removeListener(_schedulePush);
    _debounce?.cancel();
    _progressTimer?.cancel();
  }

  void _schedulePush() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 120), _push);
  }

  Future<void> _push() async {
    // 切歌瞬间若上一首封面仍在下载，丢弃本次会造成小部件封面/标题停在上一首。
    // 排队标记保证当前完成后立即再推一次。
    if (_pushing) {
      _pushQueued = true;
      return;
    }
    _pushing = true;
    try {
      final song = player.currentSong;
      final key = song == null
          ? null
          : (song.hash.isEmpty ? song.id : song.hash);
      final coverPath = key == _coverSongKey ? _coverPath : null;
      if (!_started || !identical(song, player.currentSong)) return;
      final durationMs = player.duration.inMilliseconds;
      final positionMs = player.position.inMilliseconds;
      final allowFavorite =
          song != null && auth.isLoggedIn && canFavorite(song);
      final active = await _channel.invokeMethod<bool>('update', {
        'mediaId': key ?? '',
        'hasSong': song != null,
        'title': song?.title ?? '',
        'artist': song?.artist ?? '',
        'album': song?.albumName ?? '',
        'playing': player.isPlaying,
        'positionMs': positionMs.clamp(
          0,
          durationMs > 0 ? durationMs : positionMs,
        ),
        'durationMs': durationMs,
        'coverPath': coverPath ?? '',
        'liked': allowFavorite && auth.isLiked(song),
        'canFavorite': allowFavorite,
      });
      // 先同步控制状态，无小部件时省去封面请求。慢封面不阻塞后续暂停和切歌。
      if (active == true &&
          _started &&
          song != null &&
          key != null &&
          identical(song, player.currentSong) &&
          key != _coverSongKey &&
          key != _loadingCover) {
        _loadingCover = key;
        unawaited(_loadCover(song, key));
      }
    } catch (e) {
      debugPrint('[WidgetSync] push failed: $e');
    } finally {
      _pushing = false;
      if (_started && _pushQueued) {
        _pushQueued = false;
        _schedulePush();
      }
    }
  }

  Future<void> _loadCover(Song song, String key) async {
    String? path;
    try {
      final url = CoverService.sized(song.coverUrl, 512);
      if (url == null || url.isEmpty) return;
      final dir = await getTemporaryDirectory();
      final response = await http
          .get(
            Uri.parse(url),
            headers: {'User-Agent': CoverService.imageUserAgent},
          )
          .timeout(const Duration(seconds: 8));
      if (!_started ||
          !identical(song, player.currentSong) ||
          response.statusCode != 200 ||
          response.bodyBytes.isEmpty) {
        return;
      }
      final file = File(
        '${dir.path}/lce_music_widget_cover_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      await file.writeAsBytes(response.bodyBytes, flush: true);
      if (!_started || !identical(song, player.currentSong)) {
        await file.delete();
        return;
      }
      path = file.path;
    } catch (_) {
      // 下载失败仅影响封面，避免进度同步时反复重试。
    } finally {
      if (_loadingCover == key) _loadingCover = null;
      if (_started && identical(song, player.currentSong)) {
        _deleteOldCover(except: path ?? '');
        _coverSongKey = key;
        _coverPath = path;
        if (path != null) _schedulePush();
      }
    }
  }

  /// 清理上一首的封面文件，避免缓存目录无限增长。
  void _deleteOldCover({required String except}) {
    final old = _coverPath;
    if (old == null || old == except) return;
    try {
      final file = File(old);
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }
}
