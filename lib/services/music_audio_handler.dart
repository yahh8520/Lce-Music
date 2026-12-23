// ignore_for_file: use_null_aware_elements
import 'dart:async';
import 'dart:convert';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import 'local_playback_path.dart';
import '../models/music_models.dart';

class SourceSwapTimeoutException implements Exception {
  const SourceSwapTimeoutException();

  @override
  String toString() => '音源加载超时';
}

typedef _NotificationControlState = ({
  String? favoriteId,
  bool? liked,
  bool? desktopLyrics,
});

class MusicAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler {
  MusicAudioHandler({
    AudioPlayer? player,
    this.sourceLoadTimeout = defaultSourceLoadTimeout,
  }) : audioPlayer =
           player ??
           AudioPlayer(
             handleInterruptions: false,
             handleAudioSessionActivation: !_isAndroid,
           ) {
    // 注意：不能使用 .map(...).pipe(playbackState)。pipe 内部是常驻
    // addStream，期间任何外部 playbackState.add()（如 refreshMediaControls）
    // 都会抛 "Bad state: You cannot add items while items are being added
    // from addStream"，导致启动阶段白屏。改用 listen + add 的标准写法。
    audioPlayer.playbackEventStream.listen((event) {
      if (audioPlayer.playing) {
        _playbackHasStarted = true;
        _startupNotificationEnabled = false;
      }
      playbackState.add(_playbackStateForEvent(event));
      if (_startupNotificationEnabled) unawaited(_syncStartupNotification());
    });
  }

  // Interruption and disconnect policy belongs to PlayerController. Letting
  // just_audio resume independently can bypass a user pause or disconnect.
  final AudioPlayer audioPlayer;
  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> Function()? _onNext;
  Future<void> Function()? _onPrevious;
  void Function()? _onPause;
  Future<void> Function()? _onPlay;
  int _queueIndex = 0;
  Song? _currentSong;
  Song? _sourceSong;
  bool _bluetoothLyricsTitleSync = false;
  static const _mediaControls = MethodChannel('kgka_music_hl/media_controls');
  bool _startupNotificationEnabled = false;
  bool _hasRestoredSong = false;
  bool _playbackHasStarted = false;
  ({
    String title,
    String artist,
    bool canPlay,
    _NotificationControlState controls,
  })?
  _lastStartupNotification;

  bool get _hasPlaybackHistory =>
      _currentSong != null && (_hasRestoredSong || _playbackHasStarted);

  bool get needsStartupSource =>
      _startupNotificationEnabled && !_startupSourceReady;

  bool get _startupSourceReady {
    final loaded = _sourceSong;
    final current = _currentSong;
    return loaded != null &&
        current != null &&
        loaded.source == current.source &&
        _mediaIdFor(loaded) == _mediaIdFor(current) &&
        audioPlayer.processingState != ProcessingState.idle &&
        audioPlayer.processingState != ProcessingState.loading;
  }

  /// 有已恢复歌曲或本次播放记录时，打开应用即可显示待播放卡片。
  Future<void> showStartupNotification({Song? restoredSong}) async {
    if (!_isAndroid ||
        audioPlayer.playing ||
        (_playbackHasStarted &&
            audioPlayer.processingState != ProcessingState.idle)) {
      return;
    }
    if (restoredSong != null) {
      _hasRestoredSong = true;
      if (_currentSong == null) {
        _currentSong = restoredSong;
        mediaItem.add(_mediaItemFor(restoredSong));
      }
    }
    if (!_hasPlaybackHistory) return;
    if (!_startupNotificationEnabled) {
      _startupNotificationEnabled = true;
      playbackState.add(_playbackStateForEvent(audioPlayer.playbackEvent));
    }
    _lastStartupNotification = null;
    await _syncStartupNotification();
  }

  Future<void> _syncStartupNotification() async {
    final song = _currentSong;
    if (song == null || !_startupNotificationEnabled || audioPlayer.playing) {
      return;
    }
    final state = (
      title: song.title,
      artist: song.artist,
      // 原生卡片的 canPlay 决定三个播放键是否出现，不代表音频已经加载。
      canPlay: _hasPlaybackHistory,
      controls: _notificationControlState(),
    );
    if (state == _lastStartupNotification) return;
    _lastStartupNotification = state;
    try {
      await _mediaControls.invokeMethod<void>('showStartupPlayback', {
        'title': state.title,
        'artist': state.artist,
        'canPlay': state.canPlay,
        // 启动卡片独立发布，原生 MediaStyle 需要收到和媒体会话一致的自定义动作。
        'customActions': [
          for (final control in _notificationControls(
            state.controls,
            canControlPlayback: false,
          ))
            if (control.customAction case final action?)
              {
                'name': action.name,
                'label': control.label,
                'icon': control.androidIcon,
                if (action.extras?[_mediaIdKey] case final String mediaId)
                  _mediaIdKey: mediaId,
              },
        ],
      });
    } on MissingPluginException {
      // Flutter 引擎由媒体服务启动而界面尚未打开时，原生入口还未注册。
    } on PlatformException catch (error) {
      debugPrint(
        '[Lce Music][playback] startup notification failed: ${error.code}',
      );
    }
  }

  /// 当前已经加载到音频引擎上的歌曲。
  ///
  /// 与 [PlayerController.currentSong] 不同：切歌时控制器会先更新自身状态，
  /// 网络解析完成后才真正换音源。保存进度时必须用它判断播放器里的位置
  /// 属于哪首歌，否则网络慢时会把上一首的位置写到新歌 hash 上。
  Song? get loadedSong => _sourceSong;

  void setBluetoothLyricsTitleSync(bool enabled) {
    if (_bluetoothLyricsTitleSync == enabled) return;
    _bluetoothLyricsTitleSync = enabled;
    final song = _currentSong;
    final item = mediaItem.value;
    if (song == null || item == null) return;
    final lyric = item.extras?['currentLyric'] as String?;
    mediaItem.add(
      item.copyWith(
        title: enabled && lyric != null && lyric.isNotEmpty
            ? lyric
            : song.title,
      ),
    );
  }

  void attachTransportControls({
    required Future<void> Function() onNext,
    required Future<void> Function() onPrevious,
    void Function()? onPause,
    Future<void> Function()? onPlay,
  }) {
    _onNext = onNext;
    _onPrevious = onPrevious;
    _onPause = onPause;
    _onPlay = onPlay;
  }

  void detachTransportControls() {
    _onNext = null;
    _onPrevious = null;
    _onPause = null;
    _onPlay = null;
  }

  bool? Function(Song)? _favoriteState;
  Future<void> Function(Song)? _onFavorite;
  bool Function()? _isDesktopLyricsEnabled;
  Future<void> Function()? _onDesktopLyrics;
  static const _favoriteActionName = 'toggleFavorite';
  static const _desktopLyricsActionName = 'toggleDesktopLyrics';
  static const _mediaIdKey = 'mediaId';
  _NotificationControlState _lastControlState = (
    favoriteId: null,
    liked: null,
    desktopLyrics: null,
  );

  /// 将系统按钮接到应用内的收藏和桌面歌词设置。
  void attachNotificationControls({
    required bool? Function(Song) favoriteState,
    required Future<void> Function(Song) onToggleFavorite,
    bool Function()? isDesktopLyricsEnabled,
    Future<void> Function()? onToggleDesktopLyrics,
  }) {
    _favoriteState = favoriteState;
    _onFavorite = onToggleFavorite;
    _isDesktopLyricsEnabled = isDesktopLyricsEnabled;
    _onDesktopLyrics = onToggleDesktopLyrics;
    refreshMediaControls();
  }

  void detachNotificationControls() {
    _favoriteState = null;
    _onFavorite = null;
    _isDesktopLyricsEnabled = null;
    _onDesktopLyrics = null;
    refreshMediaControls();
  }

  /// 播放器会高频通知进度变化，只有按钮状态变更时才额外刷新媒体通知。
  void refreshMediaControls() {
    final state = _notificationControlState();
    if (state != _lastControlState) {
      playbackState.add(_playbackStateForEvent(audioPlayer.playbackEvent));
      unawaited(_syncStartupNotification());
    }
  }

  _NotificationControlState _notificationControlState() {
    final song = _currentSong;
    if (song == null) {
      return (favoriteId: null, liked: null, desktopLyrics: null);
    }
    final liked = _favoriteState?.call(song);
    return (
      favoriteId: liked == null ? null : _mediaIdFor(song),
      liked: liked,
      desktopLyrics: _isDesktopLyricsEnabled?.call(),
    );
  }

  /// 校验收藏动作绑定的歌曲，避免切歌时误操作新歌。
  @override
  Future<dynamic> customAction(
    String name, [
    Map<String, dynamic>? extras,
  ]) async {
    if (name == _favoriteActionName) {
      final song = _currentSong;
      if (song != null && extras?[_mediaIdKey] == _mediaIdFor(song)) {
        await _onFavorite?.call(song);
      }
    } else if (name == _desktopLyricsActionName && _currentSong != null) {
      await _onDesktopLyrics?.call();
    }
    return null;
  }

  static const Duration defaultSourceLoadTimeout = Duration(seconds: 10);

  /// 网络音源切换的兜底超时。
  ///
  /// `setUrl` 默认 `preload: true`，需要等播放器进入 ready；慢速网络下首次
  /// 缓冲超过 10s 很常见。卡死只发生在原生加载阶段，不能用本地文件的短超时
  /// 误杀仍在正常缓冲的网络流，因此单独给 30s。
  static const Duration defaultNetworkSourceLoadTimeout = Duration(seconds: 30);

  /// 单次音源切换实际使用的超时，测试可注入更短的值。
  final Duration sourceLoadTimeout;

  /// 按音源类型取本次生效的超时。
  ///
  /// 测试注入的非默认值原样生效（覆盖本地与网络两种路径）；生产环境下网络
  /// 音源用 [defaultNetworkSourceLoadTimeout]，本地音源用 [sourceLoadTimeout]。
  Duration _loadTimeoutFor(String url) {
    if (sourceLoadTimeout != defaultSourceLoadTimeout) return sourceLoadTimeout;
    final isNetwork = url.startsWith('http://') || url.startsWith('https://');
    return isNetwork ? defaultNetworkSourceLoadTimeout : sourceLoadTimeout;
  }

  /// 超时后重建原生播放器自身的兜底超时，避免「恢复动作也卡住」。
  static const Duration _platformResetTimeout = Duration(seconds: 5);

  Future<void> loadSong({
    required Song song,
    required String url,
    required List<Song> queueSongs,
    required int queueIndex,
  }) async {
    _currentSong = song;
    _queueIndex = queueIndex < 0 ? 0 : queueIndex;
    final currentItem = _mediaItemFor(song);
    final items = queueSongs.map(_mediaItemFor).toList(growable: false);

    if (items.isNotEmpty) {
      queue.add(items);
    }
    mediaItem.add(currentItem);
    refreshMediaControls();
    unawaited(_syncStartupNotification());
    await _swapAudioSource(url);
    // 音源真正切换成功后才更新「已加载歌曲」：在此之前 audioPlayer.position
    // 仍属于上一首，用它写进度会把旧位置错配到新歌上。
    _sourceSong = song;
    if (_startupNotificationEnabled) {
      playbackState.add(_playbackStateForEvent(audioPlayer.playbackEvent));
      unawaited(_syncStartupNotification());
    }
  }

  Future<void> _swapAudioSource(String url) async {
    await _pauseBeforeSourceSwap();
    final playableUrl = await LocalPlaybackPath.resolve(url);
    if (playableUrl != url) {
      debugPrint(
        '[Lce Music][playback] ascii alias for local file: $playableUrl',
      );
    }
    // 本次切换的代数。`Future.timeout` 不会取消底层的 setUrl()：超时后旧
    // load 仍可能继续操作原生 MediaPlayer，与随后的 stop()/retry 交错。
    // 这里给每次切换编号，loadSong 只接受「代数仍最新」的那次结果，
    // 迟到的旧请求即使返回也不再生效。
    final generation = ++_swapGeneration;
    final effectiveTimeout = _loadTimeoutFor(playableUrl);
    try {
      await _setSource(playableUrl).timeout(effectiveTimeout);
    } on TimeoutException {
      debugPrint(
        '[Lce Music][playback] source swap timed out after '
        '${effectiveTimeout.inSeconds}s, resetting native player',
      );
      throw SourceSwapTimeoutException();
    }
    if (generation != _swapGeneration) {
      // 期间已有更新的切换开始（或已超时重置）：本次结果作废，不更新
      // 「已加载歌曲」，否则会把旧音源的进度错配到新歌上。
      debugPrint(
        '[Lce Music][playback] source swap #$generation superseded by '
        '$_swapGeneration, discarding result',
      );
      throw SourceSwapTimeoutException();
    }
  }

  /// 音源切换代数：每次 [_swapAudioSource] 自增。
  int _swapGeneration = 0;

  /// 标记当前音源切换已作废（超时后调用），让迟到的旧 load 结果失效。
  void _invalidatePendingSwap() {
    _swapGeneration++;
  }

  Future<void> _setSource(String url) {
    if (url.startsWith('http://') || url.startsWith('https://')) {
      return audioPlayer.setUrl(url);
    }
    return audioPlayer.setAudioSource(AudioSource.file(url));
  }

  /// 替换音源前先收住上一首的播放。
  ///
  /// 仅 Windows 需要：其它平台的播放器实现自己会处理音源替换，额外暂停反而
  /// 会让移动端出现音频焦点抖动。
  Future<void> _pauseBeforeSourceSwap() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
    if (!audioPlayer.playing) return;
    try {
      await audioPlayer.pause().timeout(_platformResetTimeout);
    } catch (error) {
      // 收不住也继续：真正的保障是 [_swapAudioSource] 的超时。
      debugPrint('[Lce Music][playback] pre-swap pause failed: $error');
    }
  }

  /// 丢弃卡死的原生播放器。
  ///
  /// `stop()` 会让 just_audio 停用原生平台（释放 `MediaPlayer`），下一次加载
  /// 音源时重新创建，从而跳出 `Opening` 卡死状态。失败时保留
  /// [loadedSong]，不谎报状态。
  ///
  /// 调用前先作废在途的切换：超时后旧 `setUrl()` 仍在跑，它随后完成时
  /// 不应再被当作有效结果。
  ///
  /// [isStale] 由调用方提供：重置动作本身有超时上限，期间若已有新一轮切歌
  /// 开始并成功，本次重置必须**放弃清空 `_sourceSong`** —— 否则会把新一轮
  /// 的成功状态覆盖掉。重置开始前与完成后各判定一次。
  ///
  /// 返回是否成功重置。
  Future<bool> resetAudioPlatform({bool Function()? isStale}) async {
    _invalidatePendingSwap();
    try {
      await audioPlayer.stop().timeout(_platformResetTimeout);
      if (isStale != null && isStale()) {
        debugPrint(
          '[Lce Music][playback] reset superseded by a newer request; '
          'keeping loaded song',
        );
        return false;
      }
      _sourceSong = null;
      return true;
    } catch (error) {
      debugPrint('[Lce Music][playback] reset native player failed: $error');
      return false;
    }
  }

  @override
  Future<void> updateQueue(List<MediaItem> queue) async {
    this.queue.add(queue);
  }

  Future<void> setSongQueue({
    required List<Song> queueSongs,
    required int queueIndex,
    Song? currentSong,
  }) async {
    if (currentSong != null) _currentSong = currentSong;
    _queueIndex = queueIndex < 0 ? 0 : queueIndex;
    queue.add(queueSongs.map(_mediaItemFor).toList(growable: false));
    if (currentSong != null) {
      final previous = mediaItem.value;
      final sameSong = previous?.id == _mediaIdFor(currentSong);
      final extras = previous?.extras;
      if (sameSong && extras?.containsKey('currentLyric') == true) {
        updateLyricMetadata(
          lyricText: extras!['currentLyric'] as String?,
          translationText: extras['translationLyric'] as String?,
          romanizationText: extras['romanLyric'] as String?,
          fullLyricLrc: extras['full_lrc'] as String?,
        );
      } else {
        mediaItem.add(_mediaItemFor(currentSong));
      }
      refreshMediaControls();
      unawaited(_syncStartupNotification());
    }
  }

  /// 更新当前播放歌曲的 MediaSession Metadata，写入歌词字段。
  ///
  /// 大多数车机系统不会直接读 AVRCP 里的歌词，但通过 media_item extras
  /// 写入 `lyric / currentLyric` 字段后，SuperLyric 模块或第三方车载 App 可从
  /// MediaSession 元数据里取出歌词并展示。
  ///
  /// 当 [lyricText] 为 `null` 时表示清空歌词（暂停/切歌前）。
  void updateLyricMetadata({
    String? lyricText,
    String? translationText,
    String? romanizationText,
    String? fullLyricLrc,
  }) {
    final song = _currentSong;
    if (song == null) return;

    // 适配 LyricInfo 标准（ColorOS/OriginOS 锁屏岛与状态栏歌词）
    String? lyricInfoJson;
    if (lyricText != null && lyricText.isNotEmpty) {
      final lyricMap = <String, dynamic>{
        'songName': song.title,
        'artist': song.artist,
        if (song.albumName != null && song.albumName!.isNotEmpty)
          'album': song.albumName,
        'songId': song.id.isNotEmpty ? song.id : song.hash,
        'lyric': fullLyricLrc?.isNotEmpty == true ? fullLyricLrc : lyricText,
        if (translationText != null && translationText.isNotEmpty)
          'translation': translationText,
        if (romanizationText != null && romanizationText.isNotEmpty)
          'roma': romanizationText,
      };
      lyricInfoJson = jsonEncode(lyricMap);
    }

    final Map<String, dynamic> extras = {
      'hash': song.hash,
      'songId': song.id,
      if (lyricText != null) 'lyric': lyricText,
      if (lyricText != null) 'currentLyric': lyricText,
      if (translationText != null) 'translationLyric': translationText,
      if (romanizationText != null) 'romanLyric': romanizationText,
      if (fullLyricLrc != null) 'full_lrc': fullLyricLrc,
      if (fullLyricLrc != null)
        'org.akanework.lyricinfo.FULL_LYRICS': fullLyricLrc,
      if (lyricText != null) 'org.akanework.lyricinfo.CURRENT_LYRIC': lyricText,
      if (lyricInfoJson != null) 'lyricInfo': lyricInfoJson,
    };

    final title =
        (_bluetoothLyricsTitleSync && lyricText != null && lyricText.isNotEmpty)
        ? lyricText
        : song.title;

    final updated = MediaItem(
      id: _mediaIdFor(song),
      album: song.albumName,
      title: title,
      artist: song.artist,
      duration: song.duration,
      artUri: song.coverUrl == null ? null : Uri.tryParse(song.coverUrl!),
      extras: extras,
    );
    mediaItem.add(updated);
  }

  int _playSessionId = 0;

  @override
  Future<void> play({bool userInitiated = true}) async {
    if (userInitiated && _isAndroid && _currentSong == null) return;
    // 通知和锁屏的播放命令走与应用内相同的焦点检查及恢复逻辑。
    final onPlay = _onPlay;
    if (userInitiated && onPlay != null) {
      await onPlay();
      return;
    }
    if (userInitiated && needsStartupSource) return;
    final sessionId = ++_playSessionId;
    Object? lastError;

    final isApplePlatform =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS);

    // iOS 首次设置音源后，just_audio 可能短暂发出 playing=true，
    // 随后因音频会话激活还未稳定而回落为 false。只等到第一个 true
    // 会把这种情况误判为自动播放成功，而用户再点一次就能播放。
    // 在这里确认播放状态能短暂保持；若首次回落，重新激活会话并重试。
    for (var attempt = 0; attempt < 3; attempt++) {
      if (sessionId != _playSessionId) return;
      try {
        debugPrint(
          '[Lce Music][playback] start-attempt=${attempt + 1} '
          'state=${audioPlayer.processingState.name}',
        );
        if (isApplePlatform) {
          try {
            final session = await AudioSession.instance;
            await session.setActive(true);
          } catch (e) {
            debugPrint(
              '[Lce Music][playback] audio session setActive failed: $e',
            );
          }
        }
        if (sessionId != _playSessionId) return;

        final playback = audioPlayer.play();
        await Future.any<void>([
          audioPlayer.playerStateStream
              .firstWhere((state) => state.playing)
              .then<void>((_) {}),
          playback.then<void>((_) {
            if (!audioPlayer.playing && sessionId == _playSessionId) {
              throw StateError('播放器未保持播放状态');
            }
          }),
        ]).timeout(const Duration(seconds: 3));

        if (sessionId != _playSessionId) return;

        // playing 在 play() 后会立即变为 true，稍后再检查一次，
        // 避免把瞬时变化误当成已经真正启播。
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (sessionId != _playSessionId) return;

        if (audioPlayer.playing) {
          debugPrint(
            '[Lce Music][playback] start-attempt=${attempt + 1} stable',
          );
          return;
        }
        lastError = StateError('播放启动后立即停止');
      } catch (error) {
        if (sessionId != _playSessionId) return;
        lastError = error;
        debugPrint(
          '[Lce Music][playback] start-attempt=${attempt + 1} failed: $error',
        );
      }

      if (sessionId != _playSessionId) return;
      if (attempt < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }

    if (sessionId == _playSessionId) {
      if (lastError is PlayerException) throw lastError;
      throw StateError('无法自动开始播放：${lastError ?? '未知错误'}');
    }
  }

  @override
  Future<void> pause({bool userInitiated = true}) async {
    if (userInitiated) _onPause?.call();
    _playSessionId++;
    await audioPlayer.pause();
  }

  @override
  Future<void> seek(Duration position) async {
    await audioPlayer.seek(position);
  }

  @override
  Future<void> skipToNext() async {
    await _onNext?.call();
  }

  @override
  Future<void> skipToPrevious() async {
    await _onPrevious?.call();
  }

  @override
  Future<void> stop() async {
    final wasShowingStartupNotification = _startupNotificationEnabled;
    _startupNotificationEnabled = false;
    _onPause?.call();
    _playSessionId++;
    await audioPlayer.stop();
    if (wasShowingStartupNotification) {
      playbackState.add(_playbackStateForEvent(audioPlayer.playbackEvent));
    }
  }

  @override
  Future<void> onTaskRemoved() async {
    if (_startupNotificationEnabled) await stop();
  }

  Future<void> close() async {
    await audioPlayer.dispose();
  }

  String _mediaIdFor(Song song) => song.hash.isEmpty ? song.id : song.hash;

  MediaItem _mediaItemFor(Song song) {
    return MediaItem(
      id: _mediaIdFor(song),
      album: song.albumName,
      title: song.title,
      artist: song.artist,
      duration: song.duration,
      artUri: song.coverUrl == null ? null : Uri.tryParse(song.coverUrl!),
      extras: {'hash': song.hash, 'songId': song.id},
    );
  }

  /// 自定义动作只依赖当前歌曲和设置，恢复音源期间也可使用。
  List<MediaControl> _notificationControls(
    _NotificationControlState state, {
    required bool canControlPlayback,
  }) {
    final liked = state.liked;
    final desktopLyrics = state.desktopLyrics;
    return [
      if (liked != null)
        MediaControl.custom(
          androidIcon: liked
              ? 'drawable/ic_media_favorite_on'
              : 'drawable/ic_media_favorite_off',
          label: liked ? '从我喜欢移除' : '添加到我喜欢',
          name: _favoriteActionName,
          extras: {_mediaIdKey: state.favoriteId},
        ),
      if (canControlPlayback) ...[
        MediaControl.skipToPrevious,
        if (audioPlayer.playing) MediaControl.pause else MediaControl.play,
        MediaControl.skipToNext,
      ],
      if (desktopLyrics != null)
        MediaControl.custom(
          androidIcon: desktopLyrics
              ? 'drawable/ic_media_desktop_lyrics_on'
              : 'drawable/ic_media_desktop_lyrics_off',
          label: desktopLyrics ? '关闭桌面歌词' : '开启桌面歌词',
          name: _desktopLyricsActionName,
        ),
    ];
  }

  PlaybackState _playbackStateForEvent(PlaybackEvent event) {
    final state = _notificationControlState();
    _lastControlState = state;
    final controls = _notificationControls(
      state,
      canControlPlayback: !_startupNotificationEnabled || _hasPlaybackHistory,
    );
    return PlaybackState(
      controls: controls,
      systemActions: !needsStartupSource
          ? const {
              MediaAction.seek,
              MediaAction.seekBackward,
              MediaAction.seekForward,
            }
          : const {},
      // 原生通知也包含自定义动作，折叠时只取上一首、播放/暂停、下一首。
      androidCompactActionIndices: [
        for (var i = 0; i < controls.length; i++)
          if (controls[i].customAction == null) i,
      ],
      processingState: switch (audioPlayer.processingState) {
        // 启动预加载期间保持系统会话为暂停态，避免系统用加载指示器替换播放键。
        ProcessingState.idle ||
        ProcessingState.loading ||
        ProcessingState.buffering when _startupNotificationEnabled =>
          AudioProcessingState.ready,
        ProcessingState.idle => AudioProcessingState.idle,
        ProcessingState.loading => AudioProcessingState.loading,
        ProcessingState.buffering => AudioProcessingState.buffering,
        ProcessingState.ready => AudioProcessingState.ready,
        ProcessingState.completed => AudioProcessingState.completed,
      },
      playing: audioPlayer.playing,
      updatePosition: audioPlayer.position,
      bufferedPosition: audioPlayer.bufferedPosition,
      speed: audioPlayer.speed,
      queueIndex: _queueIndex,
    );
  }
}
