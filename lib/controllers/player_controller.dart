import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/shuffle_cycle.dart';
import '../core/lyric_timeline.dart';
import '../models/playback_state.dart';
import '../services/playback_state_store.dart';
import '../models/music_models.dart';
import '../models/playback_feedback.dart';
import '../services/audio_effects_service.dart';
import '../services/cache_service.dart';
import '../services/cover_service.dart';
import '../services/desktop_lyrics_service.dart';
import '../services/quality_policy.dart';
import '../services/url_warm_cache.dart';
import '../services/music_api.dart';
import '../services/local_lyrics_service.dart';
import '../services/music_audio_handler.dart';
import '../services/bluetooth_lyrics_service.dart';
import '../services/playback_history_service.dart';
import '../services/playback_stats_service.dart';
import '../services/super_lyric_service.dart';
import '../services/netease_image_provider.dart';
import 'download_controller.dart';
import 'local_music_controller.dart';

export '../models/playback_state.dart';

class AudioEffectPreset {
  const AudioEffectPreset({required this.name, required this.levels});

  final String name;
  final List<int> levels;
}

class PlayerController extends ChangeNotifier {
  static const _listenTimeSettingKey = 'settings.add_listening_time_enabled';
  static const _audioQualitySettingKey = 'settings.audio_quality';
  static const _equalizerEnabledSettingKey = 'settings.equalizer_enabled';
  static const _equalizerLevelsSettingKey = 'settings.equalizer_levels';
  static const _equalizerPresetSettingKey = 'settings.equalizer_preset';
  static const _bassBoostEnabledSettingKey = 'settings.bass_boost_enabled';
  static const _bassBoostStrengthSettingKey = 'settings.bass_boost_strength';
  static const _audioInterruptionEnabledSettingKey =
      'settings.audio_interruption_enabled';
  static const _autoResumeAfterInterruptionSettingKey =
      'settings.auto_resume_after_interruption';
  static const _playbackSpeedSettingKey = 'settings.playback_speed';
  static const _desktopLyricsEnabledSettingKey =
      'settings.desktop_lyrics_enabled';
  static const _desktopLyricsSettingsKey = 'settings.desktop_lyrics_settings';
  static const _smartQualitySettingKey = 'settings.smart_quality_enabled';
  static const _adaptiveKey = 'settings.adaptive_quality_enabled';
  static const _bluetoothQualityKey = 'settings.allow_lossless_on_bluetooth';
  static const _downloadKey = 'settings.download_quality';
  static const _autoPlayOnStartupSettingKey = 'settings.auto_play_on_startup';
  static const _resumeLastPlaylistOnStartupSettingKey =
      'settings.resume_last_playlist_on_startup';
  static const _autoPlayOnDeviceConnectedSettingKey =
      'settings.auto_play_on_device_connected';
  static const _autoPauseOnDeviceDisconnectSettingKey =
      'settings.auto_pause_on_device_disconnect';
  static const _volumeNormalizationEnabledSettingKey =
      'settings.volume_normalization_enabled';
  static const _bluetoothLyricsEnabledSettingKey =
      'settings.bluetooth_lyrics_enabled';
  static const _keepScreenOnSettingKey = 'settings.keep_screen_on';
  static const _lyricBlurSettingKey = 'settings.lyric_blur_enabled';
  static const _playerGameEnabledSettingKey = 'settings.player_game_enabled';
  static const _queueSaveDebounceMs = 500;
  static const _positionSaveInterval = Duration(seconds: 5);
  static const _listenTimeReportInterval = Duration(minutes: 5);
  static const _listenTimeCheckInterval = Duration(seconds: 15);
  static const _pendingListenTimeKey = 'settings.pending_listen_time_ms';
  static const _bluetoothLyricsTitleSyncSettingKey =
      'settings.bluetooth_lyrics_title_sync_enabled';
  static const _defaultEqualizerLevels = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
  static const equalizerPresets = [
    AudioEffectPreset(name: '平直', levels: _defaultEqualizerLevels),
    AudioEffectPreset(
      name: '流行',
      levels: [0, 250, 450, 350, 100, -100, 50, 300, 450, 500],
    ),
    AudioEffectPreset(
      name: '摇滚',
      levels: [500, 350, 150, -100, -250, -150, 150, 350, 550, 650],
    ),
    AudioEffectPreset(
      name: '人声',
      levels: [-250, -150, 0, 250, 500, 550, 350, 100, -100, -200],
    ),
    AudioEffectPreset(
      name: '低音',
      levels: [750, 650, 500, 250, 0, -100, -150, -200, -250, -300],
    ),
    AudioEffectPreset(
      name: '古典',
      levels: [350, 250, 100, 0, 150, 250, 300, 350, 250, 100],
    ),
    AudioEffectPreset(
      name: '电子',
      levels: [650, 450, 120, -120, -180, 100, 350, 550, 650, 700],
    ),
  ];

  /// 下载控制器（由 main.dart 在创建后注入，供 UI 访问下载功能）。
  DownloadController? downloadController;

  /// 缓存服务（由 main.dart 在创建后注入，用于歌词等缓存）。
  CacheService? cacheService;

  /// 本地音乐控制器（由 main.dart 在创建后注入，用于读取内嵌歌词等）。
  LocalMusicController? localMusic;

  PlayerController(
    this._api,
    this._audioHandler, {
    Future<AudioSession> Function()? audioSessionProvider,
    this.sourceChangeCeilingOverride,
  }) : _audioSessionProvider =
           audioSessionProvider ?? (() => AudioSession.instance) {
    final settingsRestore = _restoreSettings();
    unawaited(settingsRestore);
    unawaited(_superLyric.registerPublisher());
    _audioHandler.attachTransportControls(
      onNext: () => _skip(forward: true, fromSystemControls: true),
      onPrevious: () => _skip(forward: false, fromSystemControls: true),
      onPause: _cancelAutomaticResume,
      onPlay: _playFromSystemControls,
    );
    _desktopLyrics.setVisibilityChangedHandler(_handleDesktopLyricsVisibility);
    _positionSub = audioPlayer.positionStream.listen((value) {
      if (!_isSeeking) {
        _setPositionBase(value, playing: isPlaying);
      }
      _maybeCompleteFromPosition(value);
      // 直链只缓存 90 秒，临近曲尾再预取。高频进度回调只检查时间和请求序号。
      if (_prefetchSerial != _playRequestSerial &&
          !_isChangingSource &&
          isPlaying &&
          value >= const Duration(seconds: 15) &&
          duration > value &&
          duration - value <= const Duration(seconds: 35)) {
        _prefetchSerial = _playRequestSerial;
        unawaited(_prefetchNext());
      }
      _maybeStopClimaxPreview(value);
      _maybeSyncDesktopLyricFromPosition();
      _syncSuperLyricFromPosition();
      _syncBluetoothLyricsFromPosition();
      // position 高频变化仅推送到 positionNotifier，避免全量广播触发整页 rebuild
    });
    // Send timing anchors; Android animates karaoke progress at display refresh.
    SchedulerBinding.instance.addPersistentFrameCallback((_) {
      if (_shouldShowDesktopLyrics &&
          isPlaying &&
          lyrics.isNotEmpty &&
          !_isScrubbing) {
        _syncDesktopKaraokeProgress();
      }
    });
    _durationSub = audioPlayer.durationStream.listen((value) {
      duration = value ?? Duration.zero;
      notifyListeners();
    });
    _stateSub = audioPlayer.playerStateStream.listen((value) {
      final playbackChanged = isPlaying != value.playing;
      isPlaying = value.playing;
      isBuffering =
          value.processingState == ProcessingState.loading ||
          value.processingState == ProcessingState.buffering;
      if (!_isSeeking) {
        _setPositionBase(audioPlayer.position, playing: isPlaying);
      }
      _syncListeningTimeTracker();
      if (playbackChanged && isDesktopLyricsSupported) {
        _handleDesktopLyricsPlaybackChanged();
      } else {
        _syncDesktopPlayState();
      }
      _syncBluetoothLyricsFromPosition();
      notifyListeners();
    });
    _processingStateSub = audioPlayer.processingStateStream.distinct().listen((
      state,
    ) {
      if (state == ProcessingState.completed) {
        _maybeHandleNativeCompletion();
      } else {
        _completionConsumed = false;
      }
    });
    _androidAudioSessionSub = audioPlayer.androidAudioSessionIdStream.listen((
      sessionId,
    ) {
      _androidAudioSessionId = sessionId;
      unawaited(_refreshEqualizerConfig());
      unawaited(_applyEqualizer());
      unawaited(_applyBassBoost());
      unawaited(_applyVolumeNormalization());
    });
    // 先恢复用户的打断设置，再配置 AudioSession，避免首次播放与
    // 异步会话配置竞态，导致点歌后停在暂停状态。
    _audioSessionReady = settingsRestore.then(
      (_) => _setupAudioSessionListeners(),
    );
    unawaited(_audioSessionReady);
  }

  final MusicApi _api;
  final MusicAudioHandler _audioHandler;
  final Future<AudioSession> Function() _audioSessionProvider;
  late final Future<void> _audioSessionReady;
  Future<void> _androidFocusTail = Future<void>.value();

  /// 持久化设置恢复完成信号。
  ///
  /// 用于“开机自启播放”等依赖持久化开关值的流程等待设置加载完成，
  /// 避免在 [_restoreSettings] 完成前把开关误读为默认值。
  final Completer<void> _settingsRestored = Completer<void>();

  /// 设置（含开机自启开关）从本地恢复完成的 Future。
  Future<void> get settingsRestored => _settingsRestored.future;
  final AudioEffectsService _audioEffects = AudioEffectsService();
  final DesktopLyricsService _desktopLyrics = DesktopLyricsService();
  final PlaybackHistoryService _historyService = PlaybackHistoryService();
  final PlaybackStatsService _statsService = PlaybackStatsService();
  final SuperLyricService _superLyric = SuperLyricService();
  final BluetoothLyricsService _bluetoothLyrics = BluetoothLyricsService();

  AudioPlayer get audioPlayer => _audioHandler.audioPlayer;

  MusicApi get api => _api;

  late final StreamSubscription<Duration> _positionSub;
  late final StreamSubscription<Duration?> _durationSub;
  late final StreamSubscription<PlayerState> _stateSub;
  late final StreamSubscription<ProcessingState> _processingStateSub;
  late final StreamSubscription<int?> _androidAudioSessionSub;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSub;
  StreamSubscription<void>? _becomingNoisySub;
  StreamSubscription<Set<AudioDevice>>? _devicesSub;
  Set<AudioDevice>? _previousDevices;
  final Stopwatch _positionClock = Stopwatch();
  // 平滑位置的上一次取值：用于过滤位置流的小幅倒退（音频缓冲/时钟抖动），
  // 避免歌词高亮和卡拉OK进度出现回跳。seek/换歌的大跨度回退会重建基线。
  Duration _lastSmoothPosition = Duration.zero;
  var _shuffleCycle = ShuffleCycle<String>();
  Song? _queuedNext;
  (List<Song>, Song?, ShuffleCycle<String>)? _beforeQueueNext;

  bool isQueuedNext(Song song) => identical(song, _queuedNext);

  /// 高潮试听结束时间（播放到该时间自动暂停）。
  Duration? _climaxEndTime;

  /// 当前歌曲的高潮片段时间（用于进度条标记），可能为 null。
  SongClimax? climax;
  Timer? _completionFallbackTimer;
  Timer? _listenTimeTimer;
  Timer? _queueSaveTimer;
  Timer? _positionSaveTimer;
  Timer? _playCacheTimer;
  Timer? _bluetoothAnnounceTimer;
  DateTime? _listenTimeStartedAt;
  Duration _pendingListenTime = Duration.zero;

  /// 上一次写入本地听歌统计的累计时长（用于增量落盘）。
  Duration _lastStatsFlush = Duration.zero;
  bool _isReportingListenTime = false;
  int _gradeLedgerSeconds = 0;
  String? _gradeLedgerSession;
  int _seekSerial = 0;
  bool _isSeeking = false;
  bool _isScrubbing = false;
  int? _handlingCompletionRequest;
  int _playRequestSerial = 0;
  int get playRequestSerial => _playRequestSerial;

  /// 队列重建代次。
  ///
  /// 队列重建是「后台补全」，与播放请求（[prepareRestoredSong]、用户点歌）
  /// 是两条独立的链路，不能共用 [_playRequestSerial]：恢复预加载会自增
  /// 播放序号，若共用同一个序号，网络稍慢的重建就会被误判为过期而直接
  /// 放弃，导致 `QueueOrigin` 补全永远不生效。这里单独计数，只用于让
  /// 新的重建/用户换队列使旧重建失效。
  int _queueRebuildSerial = 0;
  Future<void> _sourceChangeTail = Future<void>.value();
  bool _isPersonalFmActive = false;
  bool _isLoadingPersonalFm = false;
  int _personalFmRequestSerial = 0;
  int? _completedPlayRequest;
  // 原生引擎在换曲后可能仍返回上一轮 completed，离开此状态才允许再次消费。
  bool _completionConsumed = false;
  bool _isAppForeground = true;
  bool _desktopLyricsPreviewVisible = false;
  Timer? _desktopLyricsPauseTimer;
  bool _desktopLyricsHiddenWhilePaused = false;

  /// 用户是否在本次后台运行中手动隐藏了桌面歌词。
  /// 当用户再次“点开软件”（应用回到前台）时，会自动重置为 false，
  /// 使得桌面歌词重新“自启动”，而不会因为临时关闭悬浮窗而永久关闭设置开关。
  bool _desktopLyricsUserDismissed = false;

  Song? _currentSong;
  Song? get currentSong => _currentSong;
  set currentSong(Song? song) {
    if (identical(_currentSong, song)) return;
    _currentSong = song;
    _restoreLyricOffset();
  }

  List<Song> queue = const [];

  /// 当前队列来自哪个歌单/专辑（用于重启后重建完整队列）。
  QueueOrigin? _queueOrigin;

  QueueOrigin? get queueOrigin => _queueOrigin;

  /// 从磁盘恢复出来、尚未在音频引擎上生效的播放进度。
  ///
  /// 恢复队列时音频源还没加载，此时 seek 无效；由 [prepareRestoredSong]
  /// 在音源加载完成后取走并真正跳转，跳完即置空。
  Duration? _resumePosition;

  /// 是否还有待应用的恢复进度（UI 可据此显示「已恢复」提示）。
  bool get hasPendingResumePosition => _resumePosition != null;

  List<LyricLine> lyrics = const [];
  SharedPreferences? _lyricPreferences;
  Duration _lyricOffset = Duration.zero;
  Duration get lyricOffset => _lyricOffset;
  bool get canCalibrateLyrics =>
      _lyricPreferences != null && _lyricOffsetKey != null && lyrics.isNotEmpty;

  /// 正值让歌词延后显示。只换算歌词时间，不改变音频或原始歌词。
  Duration get lyricPosition {
    final time = smoothPosition - _lyricOffset;
    return time.isNegative ? Duration.zero : time;
  }

  Duration lyricSeekTarget(Duration time) {
    final target = time + _lyricOffset;
    return target.isNegative ? Duration.zero : target;
  }

  Future<void> seekToLyric(Duration time) => seek(lyricSeekTarget(time));

  String? get _lyricOffsetKey {
    final song = currentSong;
    if (song == null) return null;
    final identity = switch (song.source) {
      SongSource.kugou when song.hash.isNotEmpty =>
        'hash:${song.hash.toLowerCase()}',
      SongSource.netease when song.netEaseId != null => 'id:${song.netEaseId}',
      _ => _songIdentity(song),
    };
    if (identity.isEmpty) return null;
    return 'settings.lyric_offset_ms.${song.source.name}.$identity';
  }

  void _restoreLyricOffset() {
    final key = _lyricOffsetKey;
    final value = key == null ? null : _lyricPreferences?.getInt(key);
    _lyricOffset = Duration(milliseconds: value ?? 0);
  }

  void previewLyricOffset(Duration offset) {
    if (_lyricOffset == offset) return;
    _lyricOffset = offset;
    // 暂停时没有进度事件，也要立即刷新桌面歌词及逐字进度。
    _lastDesktopLyricIndex = activeLyricIndex;
    _lastSuperLyricIndex = -1;
    _syncDesktopLyrics();
    _syncDesktopKaraokeProgress();
    notifyListeners();
  }

  Future<bool> saveLyricOffset() async {
    final key = _lyricOffsetKey;
    final prefs = _lyricPreferences;
    if (key == null || prefs == null) return false;
    return _lyricOffset == Duration.zero
        ? prefs.remove(key)
        : prefs.setInt(key, _lyricOffset.inMilliseconds);
  }

  PlaybackMode playbackMode = PlaybackMode.playlistLoop;
  Duration position = Duration.zero;

  /// 播放进度的高频通道。position 每 ~200ms 随音频 tick 变化，
  /// 若走 notifyListeners 会让所有订阅者全量 rebuild；改为独立
  /// ValueNotifier 后，只有进度条/时间等真正需要 position 的 UI 订阅它。
  final ValueNotifier<Duration> positionNotifier = ValueNotifier(Duration.zero);
  Duration duration = Duration.zero;
  bool isPlaying = false;
  bool isBuffering = false;
  bool isPreparing = false;
  bool _isChangingSource = false;
  Future<void>? _restoringSource;
  bool addListeningTimeEnabled = true;
  bool keepScreenOnEnabled = false;
  bool lyricBlurEnabled = false;
  bool playerGameEnabled = true;
  AudioQuality audioQuality = AudioQuality.standard;
  AudioQuality? _downloadQuality;
  AudioQuality get downloadQuality => _downloadQuality ?? audioQuality;
  bool adaptiveQualityEnabled = false;
  bool allowLosslessOnBluetooth = false;
  String currentActualQualityLabel = '';
  String? qualityAdjustmentNote;
  final _warmCache = UrlWarmCache();
  int _prefetchSerial = -1;
  final _qualityMemory = <String, AudioQuality>{};
  int _accountEpoch = 0;

  void invalidateAccountRequests() {
    _accountEpoch++;
    _personalFmRequestSerial++;
    _isLoadingPersonalFm = false;
    _isPersonalFmActive = false;
    _warmCache.clear();
    _qualityMemory.clear();
    _resetListeningTimeTracker();
  }

  bool get isPersonalFmActive => _isPersonalFmActive;

  bool get isLoadingPersonalFm => _isLoadingPersonalFm;

  /// 是否开启音质智能切换（播放失败时自动降级重试）。
  bool smartQualityEnabled = false;
  bool autoPlayOnStartupEnabled = false;
  bool get canAutoPlayOnStartup =>
      autoPlayOnStartupEnabled &&
      !_resumeBlockedByDisconnect &&
      _playbackIntentSerial == 0 &&
      !isPlaying;
  bool resumeLastPlaylistOnStartupEnabled = false;
  double playbackSpeed = 1.0;
  bool equalizerEnabled = false;
  List<int> equalizerLevels = List<int>.of(_defaultEqualizerLevels);
  String equalizerPresetName = '平直';
  EqualizerConfig equalizerConfig = EqualizerConfig.fallback(
    _defaultEqualizerLevels,
  );
  bool bassBoostEnabled = false;
  double bassBoostStrength = 0.45;
  bool audioInterruptionEnabled = true;
  bool get supportsConcurrentAudio =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get _mixesAndroidAudio =>
      supportsConcurrentAudio && !audioInterruptionEnabled;
  bool _androidFocusNeedsRenewal = false;
  static const _mediaControls = MethodChannel('kgka_music_hl/media_controls');

  bool autoResumeAfterInterruption = true;
  bool autoPlayOnDeviceConnected = false;

  /// 蓝牙/耳机断开（becomingNoisy）时是否立即停止播放，防止误外放。
  ///
  /// 默认 true（断开即停止，不再自动恢复）。关闭后回到旧行为：
  /// 断开时依据 [autoResumeAfterInterruption] 决定是否恢复。
  bool autoPauseOnDeviceDisconnect = true;
  bool volumeNormalizationEnabled = false;
  bool bluetoothLyricsEnabled = false;
  // 普通蓝牙车机只读取 AVRCP 标题，不会读取手机上的歌词广播或 extras。
  bool bluetoothLyricsTitleSyncEnabled = true;
  bool desktopLyricsEnabled = false;
  bool _desktopLyricsSettingInProgress = false;
  DesktopLyricsSettings desktopLyricsSettings = const DesktopLyricsSettings();
  Timer? _autoResumeTimer;

  /// 进入打断/断连事件时播放器是否正在播放。
  ///
  /// 用于打断结束后只恢复「打断前本来就在播」的场景，避免把用户主动暂停
  /// 误判成被打断、从而在电话等操作结束后自动恢复播放。
  bool _wasPlayingAtInterruption = false;
  bool _isAudioInterrupted = false;
  bool _interruptionRequiresPause = false;
  bool _resumeBlockedByDisconnect = false;
  int _autoResumeSerial = 0;
  int _playbackIntentSerial = 0;
  int _stationRequestSerial = 0;
  int? _pendingPlaybackIntent;
  bool _isSwitchMuted = false;
  bool _isDucking = false;
  double? _volumeBeforeAttenuation;
  double? _appliedAttenuation;
  Duration? sleepTimerRemaining;
  Timer? _sleepTimer;
  DateTime? _sleepTimerEnd;
  bool _sleepFinishCurrentSong = false;
  bool _sleepFinishCurrentSongOption = false;
  PlaybackFeedback? _playbackFeedback;
  PlaybackFeedback? get playbackFeedback => _playbackFeedback;
  String? get errorMessage =>
      _playbackFeedback?.skipped == true ? null : _playbackFeedback?.message;
  Duration? _netEaseTrialDuration;
  bool _sourceLoadFailed = false;
  bool _netEasePlaybackFailed = false;
  Duration? get netEaseTrialDuration => _netEaseTrialDuration;
  bool get netEasePlaybackFailed => _netEasePlaybackFailed;
  int seekRevision = 0;
  int? _androidAudioSessionId;
  bool get isScrubbing => _isScrubbing;
  bool get isAudioEffectsSupported => _audioEffects.isAudioEffectsSupported;
  bool get isBassBoostSupported => _audioEffects.isBassBoostSupported;
  String get audioEffectsLabel {
    if (!isAudioEffectsSupported) {
      return '当前平台暂不支持';
    }
    if (equalizerEnabled) {
      return '均衡器：$equalizerPresetName';
    }
    if (bassBoostEnabled) {
      return 'Bass ${(bassBoostStrength * 100).round()}%';
    }
    return '关闭';
  }

  String get playbackSpeedLabel {
    if (playbackSpeed == playbackSpeed.roundToDouble()) {
      return '${playbackSpeed.round()}x';
    }
    return '${playbackSpeed}x';
  }

  Duration get smoothPosition {
    final raw = _isScrubbing
        ? position
        : (!isPlaying ? position : position + _positionClock.elapsed);
    var value = raw;
    if (value < Duration.zero) {
      value = Duration.zero;
    } else if (duration > Duration.zero && value > duration) {
      value = duration;
    }
    if (_isScrubbing) {
      // 拖动进度条时位置必须严格跟随手指。
      _lastSmoothPosition = value;
      return value;
    }
    if (value < _lastSmoothPosition) {
      if (_lastSmoothPosition - value > const Duration(milliseconds: 250)) {
        // 明显回退：视为 seek 或切歌，直接重建基线。
        _lastSmoothPosition = value;
      }
    } else {
      _lastSmoothPosition = value;
    }
    return _lastSmoothPosition;
  }

  int get currentIndex => _currentIndexIn(queue);

  int _currentIndexIn(List<Song> queue) {
    final song = currentSong;
    if (song == null) {
      return -1;
    }
    final identicalIndex = queue.indexWhere((item) => identical(item, song));
    if (identicalIndex >= 0) {
      return identicalIndex;
    }
    final identity = _songIdentity(song);
    if (identity.isNotEmpty) {
      final idIndex = queue.indexWhere(
        (item) => _songIdentity(item) == identity,
      );
      if (idIndex >= 0) {
        return idIndex;
      }
    }
    if (song.hash.isNotEmpty) {
      final hashIndex = queue.indexWhere((item) => item.hash == song.hash);
      if (hashIndex >= 0) {
        return hashIndex;
      }
    }
    if (song.id.isNotEmpty) {
      final idIndex = queue.indexWhere((item) => item.id == song.id);
      if (idIndex >= 0) {
        return idIndex;
      }
    }
    return -1;
  }

  int get activeLyricIndex => lyricIndexAt(lyrics, lyricPosition);

  String get playbackModeLabel {
    return switch (playbackMode) {
      PlaybackMode.playlistLoop => '歌单循环',
      PlaybackMode.shuffle => '随机播放',
      PlaybackMode.singleLoop => '单曲循环',
    };
  }

  PlaybackMode cyclePlaybackMode() {
    playbackMode = switch (playbackMode) {
      PlaybackMode.playlistLoop => PlaybackMode.shuffle,
      PlaybackMode.shuffle => PlaybackMode.singleLoop,
      PlaybackMode.singleLoop => PlaybackMode.playlistLoop,
    };
    if (_queuedNext != null &&
        queue.indexWhere(isQueuedNext) != currentIndex + 1) {
      // 从随机切回顺序播放后，以用户拖动后的实际顺序为准。
      _queuedNext = null;
    }
    _resetQueueOrder();
    _saveQueueState();
    notifyListeners();
    return playbackMode;
  }

  Future<void> setAddListeningTimeEnabled(bool enabled) async {
    if (addListeningTimeEnabled == enabled) {
      return;
    }
    addListeningTimeEnabled = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_listenTimeSettingKey, enabled);
    if (!enabled) {
      _resetListeningTimeTracker();
    } else {
      _syncListeningTimeTracker();
    }
    notifyListeners();
  }

  Future<void> setKeepScreenOnEnabled(bool enabled) async {
    if (keepScreenOnEnabled == enabled) {
      return;
    }
    keepScreenOnEnabled = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keepScreenOnSettingKey, enabled);
    notifyListeners();
  }

  Future<void> setLyricBlurEnabled(bool enabled) async {
    if (lyricBlurEnabled == enabled) {
      return;
    }
    lyricBlurEnabled = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_lyricBlurSettingKey, enabled);
    notifyListeners();
  }

  Future<void> setPlayerGameEnabled(bool enabled) async {
    if (playerGameEnabled == enabled) {
      return;
    }
    playerGameEnabled = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_playerGameEnabledSettingKey, enabled);
    notifyListeners();
  }

  Future<void> playSong(
    Song song, {
    List<Song>? queue,
    bool preservePersonalFmSession = false,
    QueueOrigin? origin,
    bool userInitiated = true,
  }) => _playSong(
    song,
    queue: queue,
    preservePersonalFmSession: preservePersonalFmSession,
    origin: origin,
    userInitiated: userInitiated,
    fromSystemControls: false,
  );

  Future<void> _playSong(
    Song song, {
    List<Song>? queue,
    required bool preservePersonalFmSession,
    QueueOrigin? origin,
    required bool userInitiated,
    required bool fromSystemControls,
    bool autoAdvance = false,
  }) async {
    if (userInitiated) _handleManualPlay();
    _beforeQueueNext = null;
    _queuedNext = null;
    final intentSerial = _playbackIntentSerial;
    final requestSerial = _beginSourceChange(playbackIntent: intentSerial);
    debugPrint(
      '[Lce Music][playback] request=$requestSerial begin '
      'incomingQueue=${queue?.length ?? 0}',
    );
    final isPlayingWithinCurrentQueue =
        _isPersonalFmActive &&
        (queue == null ||
            identical(queue, this.queue) ||
            _isSameQueue(queue, this.queue));
    final shouldPreserveFm =
        preservePersonalFmSession || isPlayingWithinCurrentQueue;
    if (!shouldPreserveFm) {
      _isPersonalFmActive = false;
      _isLoadingPersonalFm = false;
      _personalFmRequestSerial++;
    }
    _climaxEndTime = null;
    climax = null;
    _playCacheTimer?.cancel();
    unawaited(downloadController?.cancelActivePlayCache());
    _playbackFeedback = null;
    final replacesQueue =
        queue != null && queue.isNotEmpty && !_isSameQueue(queue, this.queue);
    final previousSong = currentSong;
    if (previousSong != null &&
        previousSong != song &&
        audioPlayer.playing &&
        audioPlayer.processingState != ProcessingState.completed &&
        _handlingCompletionRequest == null) {
      // 切歌时暂时静音，保留后台播放的音频焦点和 WakeLock。
      unawaited(_setSwitchMuted(true));
    }
    currentSong = song;
    _netEaseTrialDuration = null;
    // 用户主动点歌/切歌后，磁盘上待恢复的进度不再适用
    _resumePosition = null;
    if (queue != null && queue.isNotEmpty) {
      this.queue = queue;
      // 只有换了一整套队列时才更新来源；在队列内部切歌不能把来源丢掉
      if (replacesQueue) {
        _queueOrigin = origin;
      } else if (origin != null) {
        _queueOrigin = origin;
      }
    } else if (this.queue.isEmpty) {
      this.queue = [song];
      _queueOrigin = origin;
    }
    final songIdentity = _songIdentity(song);
    if (playbackMode == PlaybackMode.shuffle && replacesQueue) {
      _shuffleCycle.reset(
        this.queue.map(_songIdentity).where((identity) => identity.isNotEmpty),
        current: songIdentity,
      );
    } else if (playbackMode == PlaybackMode.shuffle &&
        songIdentity.isNotEmpty) {
      _shuffleCycle.markPlayed(songIdentity);
    }
    lyrics = const [];
    _lastDesktopLyricIndex = -1;
    _lastSuperLyricIndex = -1;
    _lastSuperLyricPlaying = true;
    _lastBluetoothLyricIndex = -1;
    // 新歌曲尚未起播，首个位置 tick 应能重新发布真实播放状态。
    _lastBluetoothPlaying = false;
    _saveQueueState();
    _startPositionSaving();
    notifyListeners();
    // 预缓存封面图，避免打开播放页时出现纯色背景闪烁
    _precacheCover(song);
    unawaited(_syncDesktopLyricsVisibility());
    unawaited(_loadClimax(song));

    var loadingSource = true;
    try {
      String url;
      ({String url, AudioQuality quality})? network;
      Duration? trialDuration;
      String actualLabel = '';
      debugPrint(
        '[Lce Music][playback] request=$requestSerial local-lookup begin',
      );
      final local = await downloadController?.localPathFor(song, audioQuality);
      if (requestSerial != _playRequestSerial) return;
      debugPrint(
        '[Lce Music][playback] request=$requestSerial local-lookup complete '
        'found=${local != null}',
      );
      if (local != null) {
        url = local;
      } else if (song.source == SongSource.local) {
        url = song.id;
      } else {
        debugPrint(
          '[Lce Music][playback] request=$requestSerial url-resolve begin',
        );
        final (playUrl, quality) = await _resolvePlayUrl(song);
        if (requestSerial != _playRequestSerial) return;
        debugPrint(
          '[Lce Music][playback] request=$requestSerial url-resolve complete '
          'empty=${playUrl.url.isEmpty}',
        );
        if (playUrl.url.isEmpty) {
          throw Exception(
            song.isCloudDrive
                ? '云盘歌曲暂时没有可播放地址'
                : song.source == SongSource.netease
                ? '网易云歌曲暂时没有可播放地址'
                : '这首歌暂时没有可播放地址',
          );
        }
        url = playUrl.url;
        network = (url: playUrl.url, quality: quality);
        trialDuration = playUrl.trialDuration;
        actualLabel = playUrl.actualQualityLabel;
        if (actualLabel.isEmpty) {
          actualLabel = playUrl.actualFormat?.toUpperCase() ?? '';
        }
      }
      if (requestSerial != _playRequestSerial) return;

      // setUrl/setAudioSource 不能并发执行。快速点击“下一曲”时，让已经开始的
      // 音源切换先安全结束，再由最后一次请求接管，避免旧请求反向覆盖新歌曲。
      debugPrint(
        '[Lce Music][playback] request=$requestSerial source-queue enter',
      );
      await _serializeSourceChange(() async {
        if (requestSerial != _playRequestSerial) return;
        debugPrint(
          '[Lce Music][playback] request=$requestSerial source-load begin',
        );
        await _loadSongIntoHandler(
          song: song,
          url: url,
          queueSongs: this.queue,
          queueIndex: currentIndex,
        );
        if (requestSerial != _playRequestSerial) return;
        loadingSource = false;
        currentActualQualityLabel = actualLabel;
        if (local != null || song.source == SongSource.local) {
          qualityAdjustmentNote = null;
        }
        _netEaseTrialDuration = trialDuration;
        debugPrint(
          '[Lce Music][playback] request=$requestSerial source-loaded '
          'local=${network == null}',
        );

        // 由当前请求解除静音，包括接管旧切歌请求时留下的静音。
        await _setSwitchMuted(false);
        if (requestSerial != _playRequestSerial) return;
        isPreparing = false;
        notifyListeners();
        unawaited(loadLyrics(song));
        await _startPlayback(
          expectedIntent: intentSerial,
          expectedRequest: requestSerial,
          fromSystemControls: fromSystemControls,
        );
        if (requestSerial != _playRequestSerial) return;
        unawaited(_applyVolumeNormalization());
        unawaited(_applyEqualizer());
        unawaited(_applyBassBoost());
        debugPrint(
          '[Lce Music][playback] request=$requestSerial started '
          'playing=${audioPlayer.playing} '
          'state=${audioPlayer.processingState.name}',
        );

        // 记录播放历史与本地播放统计（后台执行，不阻塞播放）
        unawaited(_historyService.record(song));
        unawaited(_statsService.recordPlay(song));
        // 稳定播放 15 秒后再后台缓存（避免快速切歌重复消耗大量流量）
        // 试听文件不能作为整曲缓存，避免之后切回时误播片段。
        if (network != null && trialDuration == null) {
          _schedulePlayCache(song, network.quality, network.url);
        }
      });
    } catch (error) {
      if (requestSerial != _playRequestSerial) return;
      debugPrint('[Lce Music][playback] request=$requestSerial failed: $error');
      // 只有自动续播的音源失败可以换歌。焦点、暂停和被新请求打断都不能跳歌。
      _sourceLoadFailed = loadingSource || error is PlayerException;
      if (autoAdvance &&
          _sourceLoadFailed &&
          error is! PlayerInterruptedException) {
        // 引擎可能仍停留在上一首的 completed，不能再启动一条自动切歌链路。
        _completedPlayRequest = requestSerial;
        rethrow;
      }
      _playbackFeedback = PlaybackFeedback.failure(error, song: song);
      _netEasePlaybackFailed =
          _sourceLoadFailed && song.source == SongSource.netease;
      unawaited(_audioHandler.pause());
      notifyListeners();
    } finally {
      _finishSourceChange(requestSerial);
    }
  }

  int _beginSourceChange({required int? playbackIntent}) {
    _restoringSource = null;
    _pendingPlaybackIntent = playbackIntent;
    _completionFallbackTimer?.cancel();
    isPreparing = true;
    _isChangingSource = true;
    _sourceLoadFailed = false;
    _netEasePlaybackFailed = false;
    return ++_playRequestSerial;
  }

  void _finishSourceChange(int requestSerial) {
    if (requestSerial != _playRequestSerial) return;
    _restoringSource = null;
    _pendingPlaybackIntent = null;
    _isChangingSource = false;
    unawaited(_setSwitchMuted(false));
    if (isPreparing) {
      isPreparing = false;
      notifyListeners();
    }
    _maybeHandleNativeCompletion();
  }

  final Duration? sourceChangeCeilingOverride;
  static const Duration defaultSourceChangeCeiling = Duration(seconds: 90);

  /// 实际生效的上限，测试可注入更短的值。
  late final Duration _sourceChangeCeiling =
      sourceChangeCeilingOverride ?? defaultSourceChangeCeiling;

  Future<void> _serializeSourceChange(Future<void> Function() operation) async {
    final previous = _sourceChangeTail;
    final turnCompleted = Completer<void>();
    _sourceChangeTail = turnCompleted.future;
    // 本轮开始执行时的代数：重置完成后若代数已变，说明已有新一轮切歌开始，
    // 不得再动播放器状态（否则会把新一轮的成功状态清掉）。
    //
    // 必须在 await previous **之后**自增：排在后面的轮次已经创建了 future，
    // 但还没拿到执行权。若在进入时就自增，排队中的下一轮会让本轮的重置
    // 永远判定为过期，重置就彻底不会发生了。
    int? generationAtStart;
    try {
      await previous;
      generationAtStart = ++_sourceChangeGeneration;
      await operation().timeout(_sourceChangeCeiling);
    } on TimeoutException catch (_) {
      // 链条必须放行：否则后续每一次切歌都只会排在这一轮后面，永远轮不到。
      debugPrint(
        '[Lce Music][playback] source change exceeded '
        '${_sourceChangeCeiling.inSeconds}s ceiling, releasing queue',
      );
      // 必须等重置完成再放行队列：unawaited 的话下一轮切歌会与这里的重置
      // 交错，旧重置随后完成时还会把 _sourceSong 清空，覆盖新一轮的成功状态。
      await _resetWedgedAudioPlatform(expectedGeneration: generationAtStart);
      rethrow;
    } finally {
      turnCompleted.complete();
    }
  }

  /// 音源切换的代数：每进入一轮串行操作自增。
  ///
  /// 用于判断「超时后的重置」是否还应该生效 —— 如果期间已经开始了新一轮
  /// 切歌，旧重置必须放弃，否则会覆盖新请求的状态。
  int _sourceChangeGeneration = 0;

  bool _isResettingPlatform = false;

  /// 重建卡死的原生播放器。
  ///
  /// 只在音源切换超时后调用：此时原生播放器多半停在 WinRT 的 `Opening` 状态，
  /// 不重建的话后续请求会继续卡在同一个死状态上。
  ///
  /// [expectedGeneration] 是发起重置时的代数。恢复动作本身有超时上限，
  /// 期间若新一轮切歌已经开始（代数已变），本次重置直接放弃，不触碰播放器。
  Future<void> _resetWedgedAudioPlatform({int? expectedGeneration}) async {
    if (_isResettingPlatform) return;
    _isResettingPlatform = true;
    try {
      // 判定「本次重置是否已过期」：代数变了说明期间已开启新一轮切歌。
      bool isStale() =>
          expectedGeneration != null &&
          _sourceChangeGeneration != expectedGeneration;

      if (isStale()) {
        debugPrint(
          '[Lce Music][playback] skip stale reset '
          '(generation $expectedGeneration -> $_sourceChangeGeneration)',
        );
        return;
      }
      // handler 侧在 stop() 完成后还会再判一次：重置期间新一轮可能已经
      // 加载成功，此时不得清空 _sourceSong。
      final reset = await _audioHandler.resetAudioPlatform(isStale: isStale);
      debugPrint('[Lce Music][playback] native player reset ok=$reset');
    } finally {
      _isResettingPlatform = false;
    }
  }

  /// 加载音源；遇到原生播放器卡死时重建播放器并重试一次。
  ///
  /// 用户看到的应当是「重新加载了一下就好了」，而不是「必须重启软件」。
  Future<void> _loadSongIntoHandler({
    required Song song,
    required String url,
    required List<Song> queueSongs,
    required int queueIndex,
  }) async {
    final request = _playRequestSerial;
    try {
      await _audioHandler.loadSong(
        song: song,
        url: url,
        queueSongs: queueSongs,
        queueIndex: queueIndex,
      );
    } on SourceSwapTimeoutException {
      debugPrint(
        '[Lce Music][playback] source swap timed out for ${song.hash.isEmpty ? song.id : song.hash}, '
        'rebuilding native player and retrying',
      );
      if (request != _playRequestSerial) return;
      if (!await _audioHandler.resetAudioPlatform()) rethrow;
      if (request != _playRequestSerial) return;
      await _audioHandler.loadSong(
        song: song,
        url: url,
        queueSongs: queueSongs,
        queueIndex: queueIndex,
      );
    }
  }

  Future<void> _startPlayback({
    required int expectedIntent,
    int? expectedRequest,
    bool allowDuringInterruption = false,
    bool fromSystemControls = false,
  }) async {
    await _audioSessionReady;
    // A disconnect may arrive while a song URL or source is still loading.
    // Only a later explicit play request may release this block.
    bool canStart() =>
        (expectedRequest == null || expectedRequest == _playRequestSerial) &&
        expectedIntent == _playbackIntentSerial &&
        !_resumeBlockedByDisconnect &&
        !(_interruptionRequiresPause &&
            audioInterruptionEnabled &&
            !allowDuringInterruption);
    if (!canStart()) return;
    if (supportsConcurrentAudio) {
      final granted = await _serializeAndroidFocusChange(() async {
        if (!canStart()) return false;
        if (await _requestAndroidAudioFocus()) return true;
        // Android 15 起，后台申请焦点需要前台服务。仅为主动的系统播放命令
        // 尝试恢复播放服务，等待期间收到暂停或切歌时撤销这次请求。
        if (!fromSystemControls || _isAppForeground || !canStart()) {
          return false;
        }
        final restored = await _restorePlaybackForeground();
        return restored && canStart() && await _requestAndroidAudioFocus();
      });
      if (!canStart()) return;
      if (!granted) throw StateError('暂时无法取得音频焦点，请稍后重试');
    }
    // User intent is recorded at the public entry point, before any network or
    // source loading. Completing that work must never grant fresh permission.
    await _audioHandler.play(userInitiated: false);
    // 每次（重新）起播都刷新一次当前歌词元数据。车机重新连接、
    // 应用重启恢复播放时，旧的 MediaSession/广播状态可能已失效。
    _announceBluetoothLyrics();
  }

  /// 启动固定为“红心 Radio + 根据口味”的私人 FM 会话。
  Future<bool> startPersonalFm({List<Song>? initialSongs}) async {
    if (_isLoadingPersonalFm) {
      return false;
    }
    _handleManualPlay();
    final intentSerial = _playbackIntentSerial;
    _pendingPlaybackIntent = intentSerial;

    _isLoadingPersonalFm = true;
    final requestSerial = ++_personalFmRequestSerial;
    _playbackFeedback = null;
    notifyListeners();
    try {
      final songs = initialSongs?.isNotEmpty == true
          ? List<Song>.of(initialSongs!)
          : await _api.personalFm();
      if (requestSerial != _personalFmRequestSerial ||
          intentSerial != _playbackIntentSerial) {
        return false;
      }
      if (songs.isEmpty) {
        _playbackFeedback = const PlaybackFeedback('暂时没有新的私人 FM 推荐');
        return false;
      }

      _isPersonalFmActive = true;
      await playSong(
        songs.first,
        queue: songs,
        preservePersonalFmSession: true,
        userInitiated: false,
      );
      return errorMessage == null;
    } catch (error) {
      if (requestSerial == _personalFmRequestSerial) {
        _playbackFeedback = PlaybackFeedback.failure(error);
      }
      return false;
    } finally {
      if (requestSerial == _personalFmRequestSerial) {
        if (_pendingPlaybackIntent == intentSerial) {
          _pendingPlaybackIntent = null;
        }
        _isLoadingPersonalFm = false;
        notifyListeners();
      }
    }
  }

  /// 预缓存歌曲封面到 Flutter ImageCache，打开播放页时可立即显示。
  ///
  /// 地址按显示尺寸规格化：网易云封面原图 1~2MB，取 `?param=480y480` 只有
  /// 300KB 左右（见 [CoverService.sized]）。歌曲完全没有封面时再按来源补取。
  void _precacheCover(Song song) {
    final coverUrl = CoverService.sized(song.coverUrl, 240);
    if (coverUrl != null && coverUrl.isNotEmpty) {
      _resolveCoverProvider(coverUrl);
      return;
    }
    unawaited(
      CoverService.instance.resolve(song).then((url) {
        if (url == null || url.isEmpty) return;
        _resolveCoverProvider(CoverService.sized(url, 240) ?? url);
      }),
    );
  }

  /// 按来源选择合适的 ImageProvider 预热。
  ///
  /// 网易云必须走 [NeteaseImageProvider]：它在 HttpClient 层用 `set` 覆盖
  /// User-Agent；用 `NetworkImage(headers:)` 会变成两个 User-Agent 而被 403。
  void _resolveCoverProvider(String url) {
    if (url.startsWith('content://')) return; // 本地封面走原生加载，不预缓存
    final ImageProvider provider = CoverService.isNeteaseImage(url)
        ? NeteaseImageProvider(url)
        : NetworkImage(url);
    provider.resolve(ImageConfiguration.empty);
  }

  /// 解析播放地址。
  ///
  /// - 云盘歌曲走 [MusicApi.cloudSongUrl]
  /// - 网易云歌曲走 [MusicApi.netEaseSongUrl]
  /// - 其它歌曲走 [MusicApi.songUrl]，开启智能音质时在网络请求失败
  ///   或返回空地址时自动降级重试（lossless -> high -> standard）。
  // 只对网络播放降档。已下载文件、手动切换和下载任务不受影响。
  Future<QualityDecision> _qualityDecision(AudioQuality requested) async {
    var network = QualityNetworkKind.unknown;
    if (adaptiveQualityEnabled &&
        requested == AudioQuality.lossless &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android) {
      try {
        final mobile = await const MethodChannel('lce_music/network')
            .invokeMethod<bool>('mobile')
            .timeout(const Duration(milliseconds: 400));
        if (mobile == true) network = QualityNetworkKind.mobile;
      } catch (_) {
        // 无法确认网络类型时保留用户的档位。
      }
    }
    final bluetooth =
        _previousDevices?.any(
          (d) =>
              d.isOutput &&
              // ignore: experimental_member_use
              (d.type == AudioDeviceType.bluetoothA2dp ||
                  // ignore: experimental_member_use
                  d.type == AudioDeviceType.bluetoothLe),
        ) ??
        false;
    return decideQuality(
      requested: requested,
      network: network,
      bluetoothOutput: bluetooth,
      adaptiveEnabled: adaptiveQualityEnabled,
      allowLosslessOnBluetooth: allowLosslessOnBluetooth,
    );
  }

  // 预取只解析可预测的下一首地址，不提前消费随机轮次或下载音频。
  Future<void> _prefetchNext() async {
    Song? candidate() {
      if (playbackMode != PlaybackMode.playlistLoop ||
          _isPersonalFmActive ||
          queue.length < 2) {
        return null;
      }
      final index = currentIndex;
      return index < 0 ? null : queue[(index + 1) % queue.length];
    }

    final next = candidate();
    if (next == null ||
        next.source != SongSource.kugou ||
        next.isCloudDrive ||
        next.hash.isEmpty) {
      return;
    }
    final epoch = _accountEpoch;
    final request = _playRequestSerial;
    final preferred = audioQuality;
    bool valid() =>
        epoch == _accountEpoch &&
        request == _playRequestSerial &&
        preferred == audioQuality &&
        identical(next, candidate());
    try {
      final quality = (await _qualityDecision(preferred)).effective;
      if (!valid() ||
          await downloadController?.localPathFor(next, quality) != null ||
          !valid()) {
        return;
      }
      final resolved = await _api.songUrl(next, quality: quality);
      if (valid() && resolved.trialDuration == null) {
        _warmCache.store(_songIdentity(next), quality, resolved);
      }
    } catch (_) {
      // 预取失败时，实际点歌仍按正常流程重新解析。
    }
  }

  Future<(PlayUrl, AudioQuality)> _resolvePlayUrl(
    Song song, {
    AudioQuality? requestedQuality,
  }) async {
    final serial = _playRequestSerial;
    final decision = requestedQuality == null
        ? await _qualityDecision(audioQuality)
        : QualityDecision(
            requested: requestedQuality,
            effective: requestedQuality,
          );
    if (serial != _playRequestSerial) {
      return (PlayUrl(url: '', hash: song.hash), decision.effective);
    }
    qualityAdjustmentNote = decision.note;
    var quality = decision.effective;
    if (song.source == SongSource.local) {
      return (PlayUrl(url: song.id, hash: song.hash), quality);
    }
    if (song.isCloudDrive) {
      return (await _api.cloudSongUrl(song), quality);
    }
    if (song.source == SongSource.netease) {
      return (await _api.netEaseSongUrl(song, quality: quality), quality);
    }

    // 手动切换音质只请求指定档位。自动降级时将成功档位和地址一起交给缓存。
    final canFallback = requestedQuality == null && smartQualityEnabled;
    final key = '${_songIdentity(song)}:${quality.apiValue}';
    if (canFallback) quality = _qualityMemory[key] ?? quality;
    final requestSerial = _playRequestSerial;
    while (true) {
      final fallback = canFallback ? _nextLowerQuality(quality) : null;
      try {
        final warm = requestedQuality == null && !_isPersonalFmActive
            ? _warmCache.take(_songIdentity(song), quality)
            : null;
        final playUrl =
            warm ??
            await _api.songUrl(
              song,
              quality: quality,
              hashOnly: _isPersonalFmActive,
            );
        if (playUrl.url.isNotEmpty ||
            fallback == null ||
            requestSerial != _playRequestSerial) {
          if (requestSerial == _playRequestSerial &&
              canFallback &&
              playUrl.url.isNotEmpty &&
              quality != decision.effective) {
            if (_qualityMemory.length >= 64) {
              _qualityMemory.remove(_qualityMemory.keys.first);
            }
            _qualityMemory[key] = quality;
            qualityAdjustmentNote = '原音质不可用，已切换到${quality.badge}';
          }
          return (playUrl, quality);
        }
      } catch (_) {
        if (fallback == null || requestSerial != _playRequestSerial) rethrow;
      }
      quality = fallback;
    }
  }

  /// 返回更低一档的音质；已是最低档时返回 null。
  AudioQuality? _nextLowerQuality(AudioQuality quality) {
    switch (quality) {
      case AudioQuality.lossless:
        return AudioQuality.high;
      case AudioQuality.high:
        return AudioQuality.standard;
      case AudioQuality.standard:
        return null;
    }
  }

  Future<bool> addToQueue(Song song) async {
    final songKey = song.hash.isNotEmpty ? song.hash : song.id;
    final currentSongKey = currentSong == null
        ? ''
        : (currentSong!.hash.isNotEmpty ? currentSong!.hash : currentSong!.id);
    if (songKey.isNotEmpty && songKey == currentSongKey) {
      return false;
    }

    final nextQueue = List<Song>.of(queue);
    final existingIndex = nextQueue.indexWhere((item) {
      final itemKey = item.hash.isNotEmpty ? item.hash : item.id;
      return itemKey.isNotEmpty && itemKey == songKey;
    });
    if (existingIndex >= 0) {
      nextQueue.removeAt(existingIndex);
    }

    // 移走当前曲之前的歌曲会改变索引，必须按去重后的队列定位。
    nextQueue.insert(_currentIndexIn(nextQueue) + 1, song);
    _beforeQueueNext = (queue, _queuedNext, _shuffleCycle.copy());
    _queuedNext = song;
    queue = nextQueue;
    if (playbackMode == PlaybackMode.shuffle && currentSong != null) {
      _shuffleCycle.queueNext(
        queue.map(_songIdentity).where((identity) => identity.isNotEmpty),
        current: _songIdentity(currentSong!),
        next: _songIdentity(song),
      );
    }
    await _publishQueue();
    return true;
  }

  void _resetQueueOrder() {
    _beforeQueueNext = null;
    _shuffleCycle.clear();
    final current = currentSong;
    final next = _queuedNext;
    // 后台补齐可能换成同一首歌的新对象，按歌曲标识重新对齐优先播放项。
    if (next != null && current != null) {
      final id = _songIdentity(next);
      final index = queue.indexWhere((item) => _songIdentity(item) == id);
      if (index < 0 || index == currentIndex) {
        _queuedNext = null;
      } else {
        _queuedNext = queue[index];
        if (index != currentIndex + 1) {
          final reordered = List<Song>.of(queue)..removeAt(index);
          reordered.insert(_currentIndexIn(reordered) + 1, queue[index]);
          queue = reordered;
        }
      }
    }
    if (playbackMode != PlaybackMode.shuffle) return;
    final ids = queue.map(_songIdentity).where((id) => id.isNotEmpty);
    if (current != null && _queuedNext != null) {
      _shuffleCycle.queueNext(
        ids,
        current: _songIdentity(current),
        next: _songIdentity(_queuedNext!),
      );
    } else {
      _shuffleCycle.reset(
        ids,
        current: current == null ? null : _songIdentity(current),
      );
    }
  }

  Future<bool> undoQueueNext(List<Song> expectedQueue) async {
    final before = _beforeQueueNext;
    // 提示可能还在屏幕上，不能用旧快照覆盖后续切歌、编辑或换队列。
    if (before == null || !identical(queue, expectedQueue)) return false;
    queue = before.$1;
    _queuedNext = before.$2;
    _shuffleCycle = before.$3;
    _beforeQueueNext = null;
    await _publishQueue();
    return true;
  }

  Future<void> removeQueueSong(int index) async {
    if (index < 0 || index >= queue.length || index == currentIndex) return;
    await _editQueue(List<Song>.of(queue)..removeAt(index));
  }

  Future<void> moveQueueSong(int from, int to) async {
    if (from == to ||
        from < 0 ||
        to < 0 ||
        from >= queue.length ||
        to >= queue.length) {
      return;
    }
    final songs = List<Song>.of(queue);
    songs.insert(to, songs.removeAt(from));
    await _editQueue(songs);
  }

  Future<void> clearQueueKeepingCurrent() async {
    final song = currentSong;
    if (song == null || queue.length <= 1) return;
    _isPersonalFmActive = false;
    _isLoadingPersonalFm = false;
    _personalFmRequestSerial++;
    await _editQueue([song]);
  }

  Future<void> _editQueue(List<Song> songs) async {
    _queueRebuildSerial++;
    _beforeQueueNext = null;
    queue = songs;
    // 用户主动删到一首时，重启不能按照“队列残缺”恢复原歌单。
    if (songs.length <= 1) _queueOrigin = null;
    if (playbackMode == PlaybackMode.shuffle && currentSong != null) {
      _shuffleCycle.retainQueue(
        songs.map(_songIdentity).where((id) => id.isNotEmpty),
        current: _songIdentity(currentSong!),
      );
    }
    final next = songs.indexWhere(isQueuedNext);
    if (next < 0 ||
        ((playbackMode != PlaybackMode.shuffle || _isPersonalFmActive) &&
            next != currentIndex + 1)) {
      _queuedNext = null;
    }
    await _publishQueue();
  }

  Future<void> _publishQueue() async {
    // 只同步队列和索引，保持音源、播放进度与暂停状态。
    _saveQueueState();
    notifyListeners();
    await _audioHandler.setSongQueue(
      queueSongs: queue,
      queueIndex: currentIndex,
      currentSong: currentSong,
    );
  }

  /// 当当前队列仍是 [expectedQueue] 时，用 [newQueue] 补齐播放队列。
  ///
  /// 歌单页会先用已经展示的歌曲立即开始播放，再在后台拉取完整歌单。
  /// 只有用户期间没有切换到其他队列时才应用刷新结果，避免后台请求覆盖
  /// 用户随后主动选择的新歌单。
  Future<bool> replaceQueueIfMatches({
    required List<Song> expectedQueue,
    required List<Song> newQueue,
  }) async {
    final song = currentSong;
    if (song == null ||
        newQueue.isEmpty ||
        !_isSameQueue(queue, expectedQueue)) {
      return false;
    }

    final currentIdentity = _songIdentity(song);
    if (!newQueue.any((item) => _songIdentity(item) == currentIdentity)) {
      return false;
    }

    queue = List<Song>.of(newQueue);
    _resetQueueOrder();
    await _publishQueue();
    return true;
  }

  Future<void> setAudioQuality(
    AudioQuality quality, {
    bool reloadCurrent = false,
  }) async {
    final sameQuality = audioQuality == quality;
    if (sameQuality && !reloadCurrent) {
      return;
    }

    final requestSerial = _playRequestSerial;
    audioQuality = quality;
    _qualityMemory.clear();
    _warmCache.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_audioQualitySettingKey, quality.apiValue);
    notifyListeners();

    if (reloadCurrent &&
        !sameQuality &&
        audioQuality == quality &&
        _playRequestSerial == requestSerial) {
      await _reloadCurrentSongForQuality(quality);
    }
  }

  /// 开关音质智能切换（播放失败时自动降级重试）。
  Future<void> setDownloadQuality(AudioQuality value) async {
    _downloadQuality = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setString(
      _downloadKey,
      value.apiValue,
    );
  }

  Future<void> setAdaptiveQualityEnabled(bool enabled) async {
    adaptiveQualityEnabled = enabled;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _adaptiveKey,
      enabled,
    );
  }

  Future<void> setAllowLosslessOnBluetooth(bool enabled) async {
    allowLosslessOnBluetooth = enabled;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _bluetoothQualityKey,
      enabled,
    );
  }

  Future<void> setSmartQualityEnabled(bool enabled) async {
    if (smartQualityEnabled == enabled) return;
    smartQualityEnabled = enabled;
    _qualityMemory.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_smartQualitySettingKey, enabled);
    notifyListeners();
  }

  /// 开机自启播放开关当前是否已开启（从持久化存储读取）。
  ///
  /// 供启动流程判断是否需要预加载上次播放：开启时由首页自动播放逻辑
  /// 接管，避免两套加载流程竞争覆盖同一播放源。
  static Future<bool> isAutoPlayOnStartup() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_autoPlayOnStartupSettingKey) ?? false;
  }

  /// “恢复上次播放列表”开关当前是否已开启（从持久化存储读取）。
  static Future<bool> isResumeLastPlaylistOnStartup() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_resumeLastPlaylistOnStartupSettingKey) ?? false;
  }

  /// 开关开机自启播放（推荐歌单）。
  ///
  /// 与“恢复上次播放列表”互斥：开启时自动关闭另一项，两项只能启用其一。
  Future<void> setAutoPlayOnStartupEnabled(bool enabled) async {
    if (autoPlayOnStartupEnabled == enabled) return;
    autoPlayOnStartupEnabled = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoPlayOnStartupSettingKey, enabled);
    if (enabled && resumeLastPlaylistOnStartupEnabled) {
      resumeLastPlaylistOnStartupEnabled = false;
      await prefs.setBool(_resumeLastPlaylistOnStartupSettingKey, false);
    }
    notifyListeners();
  }

  /// 开关“打开应用时自动加载并播放上一次播放的列表”。
  ///
  /// 与“开机自启播放（推荐歌单）”互斥：开启时自动关闭另一项，保持只启用其一。
  Future<void> setResumeLastPlaylistOnStartupEnabled(bool enabled) async {
    if (resumeLastPlaylistOnStartupEnabled == enabled) return;
    resumeLastPlaylistOnStartupEnabled = enabled;
    if (enabled && autoPlayOnStartupEnabled) {
      autoPlayOnStartupEnabled = false;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_autoPlayOnStartupSettingKey, false);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_resumeLastPlaylistOnStartupSettingKey, enabled);
    notifyListeners();
  }

  /// 开关连接新音频设备自动播放功能。
  Future<void> setAutoPlayOnDeviceConnected(bool enabled) async {
    if (autoPlayOnDeviceConnected == enabled) return;
    autoPlayOnDeviceConnected = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoPlayOnDeviceConnectedSettingKey, enabled);
    notifyListeners();
  }

  /// 开关蓝牙/耳机断开时是否立即停止播放（防误外放）。
  Future<void> setAutoPauseOnDeviceDisconnect(bool enabled) async {
    if (autoPauseOnDeviceDisconnect == enabled) return;
    autoPauseOnDeviceDisconnect = enabled;
    if (!enabled) _setDisconnectHold(false);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoPauseOnDeviceDisconnectSettingKey, enabled);
    notifyListeners();
  }

  /// 开关音量均衡功能。
  Future<void> setVolumeNormalizationEnabled(bool enabled) async {
    if (volumeNormalizationEnabled == enabled) return;
    volumeNormalizationEnabled = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_volumeNormalizationEnabledSettingKey, enabled);
    await _applyVolumeNormalization();
    notifyListeners();
  }

  /// 车载蓝牙歌词功能是否受支持（仅 Android）。
  bool get isBluetoothLyricsSupported =>
      BluetoothLyricsService.isSupportedPlatform;

  /// 开关向普通蓝牙车机同步歌词标题。
  Future<void> setBluetoothLyricsTitleSyncEnabled(bool enabled) async {
    if (bluetoothLyricsTitleSyncEnabled == enabled) return;
    bluetoothLyricsTitleSyncEnabled = enabled;
    _audioHandler.setBluetoothLyricsTitleSync(
      bluetoothLyricsEnabled && enabled,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_bluetoothLyricsTitleSyncSettingKey, enabled);
    _announceBluetoothLyrics();
    notifyListeners();
  }

  Future<void> setBluetoothLyricsEnabled(bool enabled) async {
    if (bluetoothLyricsEnabled == enabled) return;
    bluetoothLyricsEnabled = enabled;
    _audioHandler.setBluetoothLyricsTitleSync(
      enabled && bluetoothLyricsTitleSyncEnabled,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_bluetoothLyricsEnabledSettingKey, enabled);
    // 关闭时，清理残留广播
    if (!enabled && currentSong != null) {
      unawaited(
        _bluetoothLyrics.broadcastMetaChanged(
          title: currentSong!.title,
          artist: currentSong!.artist,
          album: currentSong!.albumName,
          lyric: '',
          position: position,
          duration: currentSong!.duration ?? Duration.zero,
          playing: isPlaying,
          trackIndex: currentIndex,
          listSize: queue.length,
        ),
      );
      _audioHandler.updateLyricMetadata(lyricText: null);
    } else if (enabled) {
      // 打开时立即推送一次当前状态
      _announceBluetoothLyrics();
    }
    notifyListeners();
  }

  /// 读取本地播放统计。
  Future<PlaybackStats> getPlaybackStats() => _statsService.getStats();

  /// 清空本地播放统计。
  Future<void> clearPlaybackStats() => _statsService.clear();

  /// 读取播放历史。
  Future<List<Song>> getPlaybackHistory({int limit = 100}) =>
      _historyService.getHistory(limit: limit);

  /// 读取播放历史总数（轻量计数，不反序列化 Song 对象）。
  Future<int> getPlaybackHistoryCount() => _historyService.count();

  /// 清空播放历史。
  Future<void> clearPlaybackHistory() => _historyService.clear();

  Future<void> setPlaybackSpeed(double speed) async {
    final clamped = speed.clamp(0.5, 3.0);
    if ((playbackSpeed - clamped).abs() < 0.001) {
      return;
    }
    playbackSpeed = clamped;
    await audioPlayer.setSpeed(clamped);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_playbackSpeedSettingKey, clamped);
    notifyListeners();
  }

  Future<void> setBassBoostEnabled(bool enabled) async {
    if (bassBoostEnabled == enabled) {
      return;
    }
    bassBoostEnabled = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_bassBoostEnabledSettingKey, enabled);
    await _applyBassBoost();
    notifyListeners();
  }

  Future<void> setBassBoostStrength(
    double strength, {
    bool persist = true,
  }) async {
    final nextStrength = strength.clamp(0.0, 1.0);
    if ((bassBoostStrength - nextStrength).abs() < 0.001) {
      return;
    }
    bassBoostStrength = nextStrength;
    if (bassBoostEnabled) {
      unawaited(_applyBassBoost());
    }
    notifyListeners();

    if (persist) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_bassBoostStrengthSettingKey, nextStrength);
    }
  }

  Future<void> setEqualizerEnabled(bool enabled) async {
    if (equalizerEnabled == enabled) {
      return;
    }
    equalizerEnabled = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_equalizerEnabledSettingKey, enabled);
    await _applyEqualizer();
    notifyListeners();
  }

  Future<void> setEqualizerBandLevel(
    int index,
    int levelMillibels, {
    bool persist = true,
  }) async {
    if (index < 0 || index >= equalizerLevels.length) {
      return;
    }
    final clamped = levelMillibels.clamp(
      equalizerConfig.minMillibels,
      equalizerConfig.maxMillibels,
    );
    if (equalizerLevels[index] == clamped) {
      return;
    }
    equalizerLevels = List<int>.of(equalizerLevels)..[index] = clamped;
    equalizerPresetName = '自定义';
    if (equalizerEnabled) {
      unawaited(_applyEqualizer());
    }
    notifyListeners();

    if (persist) {
      await _persistEqualizer();
    }
  }

  Future<void> applyEqualizerPreset(AudioEffectPreset preset) async {
    equalizerPresetName = preset.name;
    equalizerLevels = _levelsForBandCount(
      preset.levels,
      equalizerLevels.length,
    );
    await _persistEqualizer();
    if (equalizerEnabled) {
      await _applyEqualizer();
    }
    notifyListeners();
  }

  Future<void> resetEqualizer() async {
    await applyEqualizerPreset(equalizerPresets.first);
  }

  Future<void> loadLyrics(Song song) async {
    final cache = cacheService;
    final cacheKey = 'cache_lyric_${song.hash}';

    if (song.source == SongSource.local) {
      final lines = await LocalLyricsService(
        api: _api,
        cache: cache,
        embeddedLyricsReader: localMusic?.getEmbeddedLyrics,
      ).load(song);
      if (currentSong?.hash == song.hash) {
        lyrics = lines;
        notifyListeners();
        _syncDesktopLyrics();
        _announceBluetoothLyrics();
      }
      return;
    }

    // 1. 先读缓存，命中则立即显示（无感）
    if (cache != null) {
      try {
        final cached = await cache.read<List<LyricLine>>(
          cacheKey,
          decode: (json) => (json['lines'] as List? ?? const [])
              .whereType<Map<String, dynamic>>()
              .map(LyricLine.fromCache)
              .toList(),
          ttl: const Duration(days: 30),
        );
        if (cached != null &&
            !listEquals(lyrics, cached.data) &&
            currentSong?.hash == song.hash) {
          lyrics = cached.data;
          notifyListeners();
          _syncDesktopLyrics();
          _announceBluetoothLyrics();
        }
      } catch (_) {}
    }

    // 2. 后台静默刷新
    try {
      final fresh = await _api.lyrics(song);
      if (currentSong?.hash != song.hash) return; // 已切歌，丢弃
      if (!listEquals(lyrics, fresh)) {
        lyrics = fresh;
        notifyListeners();
      }
      // 写缓存（空歌词也缓存，避免重复请求）
      if (cache != null) {
        unawaited(
          cache.write(cacheKey, {
            'lines': fresh.map((l) => l.toCache()).toList(),
          }),
        );
      }
    } catch (_) {
      if (currentSong?.hash == song.hash && lyrics.isEmpty) {
        lyrics = const [];
        notifyListeners();
      }
    }
    if (currentSong?.hash == song.hash) {
      _syncDesktopLyrics();
      _announceBluetoothLyrics();
    }
  }

  bool Function() beginStationRequest() {
    // 取歌期间不打断当前播放。新电台请求、手动切歌或暂停都会使旧结果失效。
    final request = ++_stationRequestSerial;
    final intent = _playbackIntentSerial;
    return () =>
        request == _stationRequestSerial && intent == _playbackIntentSerial;
  }

  Future<void> togglePlay() => _togglePlay();

  Future<void> _playFromSystemControls() async {
    if (audioPlayer.playing || currentSong == null) return;
    // 普通切歌已有独立的起播请求，不能用启动卡片的旧音源抢占它。
    if (_isChangingSource && _restoringSource == null) return;
    await _togglePlay(fromSystemControls: true);
  }

  Future<bool> _awaitStartupSource(Song song, int intent) async {
    final restoring = _restoringSource;
    bool stillCurrent(int request) =>
        request == _playRequestSerial &&
        intent == _playbackIntentSerial &&
        identical(song, currentSong) &&
        !audioPlayer.playing;

    // 复用进行中的预加载，等恢复进度完成后再播放。失败或未预加载时仅补一次。
    if (restoring != null) {
      final request = _playRequestSerial;
      await restoring;
      if (!stillCurrent(request)) return false;
    }
    if (_audioHandler.needsStartupSource) {
      final retry = prepareRestoredSong(expectedSong: song);
      final request = _playRequestSerial;
      await retry;
      if (!stillCurrent(request)) return false;
      if (_audioHandler.needsStartupSource) {
        throw StateError('暂时无法加载歌曲，请重试');
      }
    }
    return true;
  }

  Future<void> _togglePlay({bool fromSystemControls = false}) async {
    final song = currentSong;
    final waitForRestore =
        fromSystemControls &&
        defaultTargetPlatform == TargetPlatform.android &&
        song != null &&
        (_restoringSource != null || _audioHandler.needsStartupSource);
    if (!waitForRestore &&
        song != null &&
        !audioPlayer.playing &&
        (_netEasePlaybackFailed || _sourceLoadFailed)) {
      // 取址失败后重试当前歌曲，避免继续播放引擎里残留的上一首。
      await _playSong(
        song,
        preservePersonalFmSession: _isPersonalFmActive,
        userInitiated: true,
        fromSystemControls: fromSystemControls,
      );
      return;
    }
    _cancelAutomaticResume();
    if (audioPlayer.playing) {
      await _audioHandler.pause();
      // 暂停瞬间落盘一次进度：用户经常暂停后直接退出，5 秒定时器
      // 可能还没触发，位置会停留在上一次保存点。
      _saveCurrentPosition();
    } else {
      _handleManualPlay();
      final intentSerial = _playbackIntentSerial;
      _playbackFeedback = null;
      if (audioPlayer.processingState == ProcessingState.completed) {
        await _audioHandler.seek(Duration.zero);
        _completedPlayRequest = null;
      }
      try {
        if (waitForRestore && !await _awaitStartupSource(song, intentSerial)) {
          return;
        }
        await _startPlayback(
          expectedIntent: intentSerial,
          expectedRequest: fromSystemControls ? _playRequestSerial : null,
          fromSystemControls: fromSystemControls,
        );
      } catch (error) {
        if (intentSerial != _playbackIntentSerial) return;
        _playbackFeedback = PlaybackFeedback.failure(error, song: song);
        _sourceLoadFailed = _sourceLoadFailed || error is PlayerException;
        _netEasePlaybackFailed =
            _sourceLoadFailed && song?.source == SongSource.netease;
        debugPrint('[Lce Music][playback] resume failed: $error');
        notifyListeners();
        if (fromSystemControls &&
            supportsConcurrentAudio &&
            (waitForRestore || !_isAppForeground)) {
          await _showBackgroundResumeFailure();
        }
      }
    }
  }

  /// 当前歌曲是否支持高潮片段。
  ///
  /// 只有酷狗提供 `/song/climax`；网易云的 hash 是 `ne_<id>`，接口只返回
  /// 空对象 `{}`，本地歌曲同理，所以直接判定不支持，避免点了才报错。
  bool get isClimaxSupported {
    final song = currentSong;
    if (song == null) return false;
    if (song.source != SongSource.kugou) return false;
    return song.hash.isNotEmpty && !song.hash.startsWith('ne_');
  }

  /// 试听当前歌曲的高潮片段：定位到高潮开始并播放，到高潮结束自动暂停。
  /// 返回是否成功（无高潮片段或失败时返回 false）。
  Future<bool> playClimaxPreview() async {
    final song = currentSong;
    if (song == null || !isClimaxSupported) return false;
    try {
      // 切歌时已经预取过就直接用，避免每次点击都多打一次接口
      final cached = climax;
      final data = cached != null && cached.isValid
          ? cached
          : await _api.songClimax(song.hash);
      if (data == null) return false;
      climax = data;
      _climaxEndTime = data.endTime;
      await seek(data.startTime);
      await play();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 高潮试听播放到结束时间时自动暂停。
  void _maybeStopClimaxPreview(Duration value) {
    final end = _climaxEndTime;
    if (end == null || value < end) return;
    _climaxEndTime = null;
    unawaited(pause());
  }

  /// 异步获取当前歌曲高潮时间，用于进度条标记（失败静默）。
  Future<void> _loadClimax(Song song) async {
    // 网易云 / 本地歌曲没有高潮数据，不发无效请求
    if (song.source != SongSource.kugou ||
        song.hash.isEmpty ||
        song.hash.startsWith('ne_')) {
      if (currentSong?.hash == song.hash && climax != null) {
        climax = null;
        notifyListeners();
      }
      return;
    }
    try {
      final result = await _api.songClimax(song.hash);
      if (currentSong?.hash != song.hash) return;
      climax = result;
      notifyListeners();
    } catch (_) {
      if (currentSong?.hash == song.hash) {
        climax = null;
      }
    }
  }

  Future<void> play() async {
    if (!audioPlayer.playing) {
      await togglePlay();
    }
  }

  Future<void> pause() async {
    _cancelAutomaticResume();
    if (audioPlayer.playing) {
      await togglePlay();
    }
  }

  void previewSeek(Duration position) {
    _isScrubbing = true;
    _isSeeking = true;
    _setPositionBase(position, playing: false);
    notifyListeners();
  }

  Future<void> seek(Duration position) async {
    final serial = ++_seekSerial;
    final target = _clampPosition(position);
    seekRevision++;
    _isScrubbing = false;
    _isSeeking = true;
    _setPositionBase(target, playing: isPlaying);
    notifyListeners();

    try {
      await _audioHandler.seek(target);
      if (serial != _seekSerial) {
        return;
      }
      _setPositionBase(target, playing: isPlaying);
      if (audioPlayer.processingState != ProcessingState.completed) {
        _completedPlayRequest = null;
      }
      notifyListeners();
    } finally {
      if (serial == _seekSerial) {
        _isSeeking = false;
        _isScrubbing = false;
      }
    }
  }

  Future<void> next() => _skip(forward: true);

  Future<void> previous() => _skip(forward: false);

  Future<void> _skip({
    required bool forward,
    bool fromSystemControls = false,
  }) async {
    _handleManualPlay();
    if (forward && _isPersonalFmActive && _isAtQueueEnd) {
      await _loadNextPersonalFmBatch(isOverplay: false);
      return;
    }
    final nextSong = forward ? _nextSong() : _previousSong();
    if (nextSong == null) {
      if (!forward) await seek(Duration.zero);
      return;
    }
    // 冷启动切歌也可能需要先恢复播放前台服务，复用通知播放的焦点处理。
    await _playSong(
      nextSong,
      queue: queue,
      preservePersonalFmSession: _isPersonalFmActive,
      userInitiated: false,
      fromSystemControls: fromSystemControls,
    );
  }

  void _maybeHandleNativeCompletion() {
    if (audioPlayer.processingState == ProcessingState.completed) {
      if (_completionConsumed) return;
      unawaited(_handleCompleted());
    }
  }

  bool get _canHandleCompletion =>
      !_isChangingSource &&
      _handlingCompletionRequest != _playRequestSerial &&
      _completedPlayRequest != _playRequestSerial &&
      audioPlayer.playing &&
      !_resumeBlockedByDisconnect &&
      !(_interruptionRequiresPause && audioInterruptionEnabled) &&
      currentSong != null &&
      identical(_audioHandler.loadedSong, currentSong);

  Future<void> _handleCompleted() async {
    if (!_canHandleCompletion) return;
    _completionConsumed = true;
    final requestSerial = _playRequestSerial;
    final completedSong = currentSong;
    _handlingCompletionRequest = requestSerial;
    _completionFallbackTimer?.cancel();
    _completedPlayRequest = requestSerial;
    final intentSerial = _playbackIntentSerial;

    try {
      if (_sleepFinishCurrentSong) {
        _sleepFinishCurrentSong = false;
        _sleepFinishCurrentSongOption = false;
        sleepTimerRemaining = null;
        notifyListeners();
        unawaited(_audioHandler.pause());
        return;
      }

      // Windows 上 just_audio_windows 的 WinRT MediaPlayer 在触发 completed
      // 事件时，native 回调仍在后台线程执行。若立即调用 setUrl() 加载新音源，
      // 会与 COM 平台线程产生竞态，导致 "Lost connection to device" 进程崩溃。
      // 延迟 100ms 让 native 层完成 completed 状态的清理，再切换到下一首。
      if (Platform.isWindows) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        // 延迟后重新检查状态，避免在延迟期间用户手动切歌
        if (requestSerial != _playRequestSerial ||
            !identical(completedSong, currentSong) ||
            _completedPlayRequest != requestSerial ||
            intentSerial != _playbackIntentSerial) {
          return;
        }
      }

      if (_isPersonalFmActive && _isAtQueueEnd) {
        await _loadNextPersonalFmBatch(isOverplay: true);
        return;
      }

      if (!_isPersonalFmActive && playbackMode == PlaybackMode.singleLoop) {
        await _audioHandler.seek(Duration.zero);
        if (requestSerial != _playRequestSerial ||
            intentSerial != _playbackIntentSerial) {
          return;
        }
        _completedPlayRequest = null;
        await _startPlayback(expectedIntent: intentSerial);
        return;
      }

      final nextSong = _nextSong();
      if (nextSong == null) {
        await _audioHandler.seek(Duration.zero);
        return;
      }
      await _playAfterCompletion(nextSong, completedSong);
    } catch (error) {
      if (requestSerial == _playRequestSerial &&
          intentSerial == _playbackIntentSerial) {
        _playbackFeedback = PlaybackFeedback.failure(
          error,
          song: completedSong,
        );
        notifyListeners();
      }
    } finally {
      if (_handlingCompletionRequest == requestSerial) {
        _handlingCompletionRequest = null;
        // 短音源可能在起播确认完成前已经播完，补查当前音源的状态。
        _maybeHandleNativeCompletion();
      }
    }
  }

  static const _maxAutoFailures = 3;

  Future<void> _playAfterCompletion(Song first, Song? completed) async {
    final intent = _playbackIntentSerial;
    final failures = <PlaybackFeedback>[];
    final visited = {if (completed != null) _songIdentity(completed)};
    var candidate = first;

    while (true) {
      visited.add(_songIdentity(candidate));
      final pending = _playSong(
        candidate,
        queue: queue,
        preservePersonalFmSession: _isPersonalFmActive,
        userInitiated: false,
        fromSystemControls: false,
        autoAdvance: true,
      );
      final request = _playRequestSerial;
      bool stillCurrent() =>
          request == _playRequestSerial &&
          intent == _playbackIntentSerial &&
          !_resumeBlockedByDisconnect &&
          !(_interruptionRequiresPause && audioInterruptionEnabled);
      try {
        await pending;
      } catch (error) {
        if (!stillCurrent()) return;
        failures.add(PlaybackFeedback.failure(error, song: candidate));
        // 短队列不绕回刚播完或刚失败的歌曲，随机播放仍沿用已有的抽取顺序。
        final next = failures.length < _maxAutoFailures ? _nextSong() : null;
        if (next != null && !visited.contains(_songIdentity(next))) {
          candidate = next;
          continue;
        }
        _playbackFeedback = PlaybackFeedback.sequence(failures, stopped: true);
        _netEasePlaybackFailed = candidate.source == SongSource.netease;
        unawaited(_audioHandler.pause(userInitiated: false));
        notifyListeners();
        return;
      }
      if (stillCurrent() && failures.isNotEmpty && audioPlayer.playing) {
        _playbackFeedback = PlaybackFeedback.sequence(failures, stopped: false);
        notifyListeners();
      }
      return;
    }
  }

  void _maybeCompleteFromPosition(Duration value) {
    if (_isSeeking ||
        _isScrubbing ||
        !_canHandleCompletion ||
        duration <= Duration.zero) {
      return;
    }
    if (audioPlayer.processingState == ProcessingState.completed) {
      return;
    }

    final remaining = duration - value;
    if (remaining.inMilliseconds <= 750 &&
        (_completionFallbackTimer?.isActive != true)) {
      final delay =
          (remaining > Duration.zero ? remaining : Duration.zero) +
          const Duration(milliseconds: 180);
      final requestSerial = _playRequestSerial;
      final intentSerial = _playbackIntentSerial;
      final seekSerial = _seekSerial;
      _completionFallbackTimer = Timer(delay, () {
        if (_isSeeking ||
            _isScrubbing ||
            requestSerial != _playRequestSerial ||
            intentSerial != _playbackIntentSerial ||
            seekSerial != _seekSerial ||
            audioPlayer.processingState != ProcessingState.ready) {
          return;
        }
        final currentPosition = audioPlayer.position;
        if (duration > Duration.zero &&
            duration - currentPosition <= const Duration(milliseconds: 220)) {
          unawaited(_handleCompleted());
        }
      });
    }
  }

  Future<void> _reloadCurrentSongForQuality(AudioQuality quality) async {
    final song = currentSong;
    if (song == null) {
      return;
    }

    final intentSerial = _playbackIntentSerial;
    final resumePlayback =
        audioPlayer.playing || _pendingPlaybackIntent == intentSerial;
    final targetPosition =
        _resumePosition ??
        (identical(_audioHandler.loadedSong, song)
            ? smoothPosition
            : Duration.zero);
    final requestSerial = _beginSourceChange(
      playbackIntent: resumePlayback ? intentSerial : null,
    );
    _playbackFeedback = null;
    if (song.source == SongSource.netease) {
      _playCacheTimer?.cancel();
      unawaited(downloadController?.cancelActivePlayCache());
    }
    notifyListeners();

    try {
      String url;
      String? networkUrl;
      Duration? trialDuration;
      String actualLabel = '';
      final local = await downloadController?.localPathFor(song, quality);
      if (requestSerial != _playRequestSerial) return;
      if (local != null) {
        url = local;
      } else if (song.source == SongSource.local) {
        url = song.id;
      } else {
        final (playUrl, _) = await _resolvePlayUrl(
          song,
          requestedQuality: quality,
        );
        if (requestSerial != _playRequestSerial) return;
        if (playUrl.url.isEmpty) {
          throw Exception('当前音质暂时没有可播放地址');
        }
        url = playUrl.url;
        networkUrl = playUrl.url;
        trialDuration = playUrl.trialDuration;
        actualLabel = playUrl.actualQualityLabel;
        if (actualLabel.isEmpty) {
          actualLabel = playUrl.actualFormat?.toUpperCase() ?? '';
        }
      }
      await _serializeSourceChange(() async {
        if (requestSerial != _playRequestSerial) return;
        await _loadSongIntoHandler(
          song: song,
          url: url,
          queueSongs: queue,
          queueIndex: currentIndex,
        );
        if (requestSerial != _playRequestSerial) return;
        currentActualQualityLabel = actualLabel;
        if (local != null || song.source == SongSource.local) {
          qualityAdjustmentNote = null;
        }
        _netEaseTrialDuration = trialDuration;
        if (targetPosition > Duration.zero) {
          await _audioHandler.seek(_sourceResumePosition(targetPosition));
          if (requestSerial != _playRequestSerial) return;
        }
        _resumePosition = null;
        await _setSwitchMuted(false);
        if (requestSerial != _playRequestSerial) return;
        if (resumePlayback) {
          await _startPlayback(
            expectedIntent: intentSerial,
            expectedRequest: requestSerial,
          );
          if (requestSerial != _playRequestSerial) return;
        }
        // 切音质稳定播放后再后台缓存
        final cacheUrl = networkUrl;
        if (cacheUrl != null && trialDuration == null) {
          _schedulePlayCache(song, quality, cacheUrl);
        }
      });
    } catch (error) {
      if (requestSerial == _playRequestSerial) {
        _playbackFeedback = PlaybackFeedback.failure(error, song: song);
        _netEasePlaybackFailed = song.source == SongSource.netease;
        notifyListeners();
      }
    } finally {
      _finishSourceChange(requestSerial);
    }
  }

  Future<void> _setupAudioSessionListeners() async {
    try {
      final session = await _audioSessionProvider();
      await session.configure(_audioSessionConfiguration);
      _interruptionSub = session.interruptionEventStream.listen((event) {
        if (_mixesAndroidAudio) return;
        if (supportsConcurrentAudio &&
            event.begin &&
            event.type == AudioInterruptionType.unknown) {
          // Android 永久失焦不会收到恢复事件，取消自动续播并允许下一次主动播放。
          _cancelAutomaticResume();
          _clearAudioInterruption();
          unawaited(_audioHandler.pause(userInitiated: false));
          return;
        }
        if (event.begin) {
          _autoResumeTimer?.cancel();
          _autoResumeSerial++;
          if (!_isAudioInterrupted) {
            _wasPlayingAtInterruption =
                audioPlayer.playing ||
                _pendingPlaybackIntent == _playbackIntentSerial;
          }
          _isAudioInterrupted = true;
          // just_audio 的自动打断已关闭，duck 的音量恢复也由这里接管。
          if (event.type == AudioInterruptionType.duck) {
            if (audioInterruptionEnabled && !_isDucking) {
              _isDucking = true;
              unawaited(_updateAttenuatedVolume());
            }
            return;
          }
          // 音频焦点丢失可能没有单独的 duck 结束事件。
          _restoreDuckedVolume();
          _interruptionRequiresPause = true;
          if (supportsConcurrentAudio) _androidFocusNeedsRenewal = true;
          if (audioInterruptionEnabled) {
            unawaited(_audioHandler.pause(userInitiated: false));
          } else if (_wasPlayingAtInterruption) {
            _scheduleAutomaticResume(
              const Duration(milliseconds: 300),
              allowDuringInterruption: true,
            );
          }
        } else {
          if (!_isAudioInterrupted) return;
          final shouldResume = _wasPlayingAtInterruption;
          _androidFocusNeedsRenewal = false;
          _clearAudioInterruption();
          if (event.type != AudioInterruptionType.duck &&
              audioInterruptionEnabled &&
              (!autoResumeAfterInterruption ||
                  event.type != AudioInterruptionType.pause)) {
            // The source may still be loading. A denied resume also revokes
            // that pending request, so its eventual completion cannot play.
            _cancelAutomaticResume();
          }
          if (event.type == AudioInterruptionType.pause &&
              shouldResume &&
              (autoResumeAfterInterruption || (!audioInterruptionEnabled)) &&
              currentSong != null) {
            _scheduleAutomaticResume(const Duration(milliseconds: 500));
          }
        }
      });
      _becomingNoisySub = session.becomingNoisyEventStream.listen((_) {
        if (autoPauseOnDeviceDisconnect) {
          _pauseOnAudioDeviceDisconnect();
          return;
        }
        if (!audioInterruptionEnabled) {
          // 阻止打断模式下忽略耳机拔出
          return;
        }
        final wasPlaying = audioPlayer.playing;
        unawaited(_audioHandler.pause(userInitiated: false));
        if (wasPlaying && autoResumeAfterInterruption && currentSong != null) {
          _scheduleAutomaticResume(const Duration(milliseconds: 500));
        }
      });
      try {
        _previousDevices = await session.getDevices();
      } catch (_) {
        // 枚举不可用时仍监听 noisy 和设备流。
        _previousDevices = null;
      }
      if (_previousDevices?.any(_isHeadsetOrCarOutput) == true) {
        _setDisconnectHold(false);
      }
      _devicesSub = session.devicesStream.listen((devices) {
        final previous = _previousDevices;
        _previousDevices = devices;
        if (previous == null) return;
        final external = devices.any(_isHeadsetOrCarOutput);
        if (!external &&
            previous.any(_isHeadsetOrCarOutput) &&
            autoPauseOnDeviceDisconnect) {
          _pauseOnAudioDeviceDisconnect();
          return;
        }
        // 仅连接电话通道（SCO）并不意味着媒体已经离开扬声器。
        if (!devices.difference(previous).any(_isHeadsetOrCarOutput)) return;
        if (autoPlayOnDeviceConnected &&
            currentSong != null &&
            !audioPlayer.playing &&
            !_isAudioInterrupted) {
          _scheduleAutomaticResume(
            const Duration(milliseconds: 500),
            onDeviceConnect: true,
          );
        }
        _announceBluetoothLyrics();
        _scheduleBluetoothLyricsAnnouncement();
      });
    } catch (_) {
      // AudioSession not available on this platform
    }
  }

  bool _isHeadsetOrCarDevice(AudioDevice device) {
    final type = device.type;
    // ignore: experimental_member_use
    return type == AudioDeviceType.bluetoothA2dp ||
        // ignore: experimental_member_use
        type == AudioDeviceType.bluetoothLe ||
        // ignore: experimental_member_use
        type == AudioDeviceType.usbAudio ||
        // ignore: experimental_member_use
        type == AudioDeviceType.hearingAid ||
        // ignore: experimental_member_use
        type == AudioDeviceType.airPlay ||
        // ignore: experimental_member_use
        type == AudioDeviceType.wiredHeadset ||
        // ignore: experimental_member_use
        type == AudioDeviceType.wiredHeadphones ||
        // ignore: experimental_member_use
        type == AudioDeviceType.carAudio;
  }

  bool _isHeadsetOrCarOutput(AudioDevice device) =>
      device.isOutput && _isHeadsetOrCarDevice(device);

  static const _disconnectHoldKey = 'playback.disconnected';
  void _setDisconnectHold(bool hold) {
    if (_resumeBlockedByDisconnect == hold) return;
    _resumeBlockedByDisconnect = hold;
    unawaited(
      SharedPreferences.getInstance().then((prefs) async {
        await prefs.setBool(_disconnectHoldKey, _resumeBlockedByDisconnect);
      }),
    );
  }

  void _pauseOnAudioDeviceDisconnect() {
    if (_resumeBlockedByDisconnect && !audioPlayer.playing) return;
    _setDisconnectHold(true);
    _cancelAutomaticResume();
    _restoreDuckedVolume();
    // 即使来电已经暂停，也要撤销正在启动的播放请求。
    unawaited(_audioHandler.pause(userInitiated: false));
  }

  void _cancelAutomaticResume() {
    _autoResumeTimer?.cancel();
    _autoResumeTimer = null;
    _autoResumeSerial++;
    _playbackIntentSerial++;
    _wasPlayingAtInterruption = false;
  }

  void _handleManualPlay() {
    _cancelAutomaticResume();
    _setDisconnectHold(false);
    if (supportsConcurrentAudio && _interruptionRequiresPause) {
      _clearAudioInterruption();
    } else {
      _restoreDuckedVolume();
    }
  }

  void _clearAudioInterruption() {
    _wasPlayingAtInterruption = false;
    _isAudioInterrupted = false;
    _interruptionRequiresPause = false;
    _restoreDuckedVolume();
  }

  void _restoreDuckedVolume() {
    if (!_isDucking) return;
    _isDucking = false;
    unawaited(_updateAttenuatedVolume());
  }

  Future<void> _setSwitchMuted(bool muted) async {
    if (_isSwitchMuted == muted) return;
    _isSwitchMuted = muted;
    await _updateAttenuatedVolume();
  }

  Future<void> _updateAttenuatedVolume() async {
    final current = audioPlayer.volume;
    // 切歌静音和系统压低音量共用一个原值，避免把临时音量当作原值。
    // 若外部已经修改音量，则采用新值。
    final base = current == _appliedAttenuation
        ? _volumeBeforeAttenuation!
        : current;
    final attenuation = _isSwitchMuted || _isDucking;
    final target = _isSwitchMuted
        ? 0.0
        : _isDucking
        ? base / 2
        : base;
    _volumeBeforeAttenuation = attenuation ? base : null;
    _appliedAttenuation = attenuation ? target : null;
    if (target == current) return;
    try {
      await audioPlayer.setVolume(target);
    } catch (error) {
      debugPrint('[Lce Music][playback] set volume failed: $error');
    }
  }

  void _scheduleAutomaticResume(
    Duration delay, {
    bool onDeviceConnect = false,
    bool allowDuringInterruption = false,
  }) {
    _autoResumeTimer?.cancel();
    final serial = ++_autoResumeSerial;
    final intentSerial = _playbackIntentSerial;
    _autoResumeTimer = Timer(delay, () async {
      await _audioSessionReady;
      if (serial != _autoResumeSerial) return;
      if (onDeviceConnect) {
        if (!autoPlayOnDeviceConnected ||
            _previousDevices?.any(_isHeadsetOrCarOutput) != true) {
          return;
        }
        _setDisconnectHold(false);
      } else if (!allowDuringInterruption &&
          audioInterruptionEnabled &&
          !autoResumeAfterInterruption) {
        return;
      }
      if (_resumeBlockedByDisconnect ||
          (_isAudioInterrupted && !allowDuringInterruption) ||
          audioPlayer.playing ||
          isPreparing ||
          _isChangingSource ||
          currentSong == null) {
        return;
      }
      try {
        await _startPlayback(
          expectedIntent: intentSerial,
          allowDuringInterruption: allowDuringInterruption,
        );
      } catch (error) {
        debugPrint('[Lce Music][playback] auto-resume failed: $error');
      }
    });
  }

  /// Android 的混播由是否申请焦点决定，其他平台保留原有会话配置。
  AudioSessionConfiguration get _audioSessionConfiguration {
    if (supportsConcurrentAudio || audioInterruptionEnabled) {
      return const AudioSessionConfiguration.music();
    }
    return const AudioSessionConfiguration(
      androidAudioAttributes: AndroidAudioAttributes(
        contentType: AndroidAudioContentType.music,
        usage: AndroidAudioUsage.media,
      ),
      androidAudioFocusGainType: AndroidAudioFocusGainType.gain,
      androidWillPauseWhenDucked: false,
    );
  }

  Future<void> setAudioInterruptionEnabled(bool enabled) async {
    if (audioInterruptionEnabled == enabled) return;
    audioInterruptionEnabled = enabled;
    if (!enabled) {
      if (supportsConcurrentAudio) {
        _autoResumeTimer?.cancel();
        _autoResumeSerial++;
        _clearAudioInterruption();
      } else {
        _restoreDuckedVolume();
      }
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_audioInterruptionEnabledSettingKey, enabled);
    notifyListeners();
    if (supportsConcurrentAudio) {
      await _audioSessionReady;
      await _serializeAndroidFocusChange(_applyAndroidAudioFocusSetting);
    } else {
      unawaited(_reconfigureAudioSession());
    }
  }

  /// 串行处理开始播放和设置切换，避免弃用焦点与申请焦点互相覆盖。
  Future<T> _serializeAndroidFocusChange<T>(Future<T> Function() action) async {
    final previous = _androidFocusTail;
    final completed = Completer<void>();
    _androidFocusTail = completed.future;
    try {
      await previous;
      return await action();
    } finally {
      completed.complete();
    }
  }

  Future<bool> _requestAndroidAudioFocus() async {
    if (_mixesAndroidAudio) return true;
    final session = await _audioSessionProvider();
    if (_androidFocusNeedsRenewal) {
      await session.setActive(false);
      _androidFocusNeedsRenewal = false;
    }
    final granted = await session.setActive(true);
    // 插件会缓存未获批准的请求，清空后下次播放才会真正向系统重试。
    if (!granted) await session.setActive(false);
    return granted;
  }

  Future<void> _applyAndroidAudioFocusSetting() async {
    try {
      if (_mixesAndroidAudio) {
        final session = await _audioSessionProvider();
        await session.setActive(false);
        _androidFocusNeedsRenewal = false;
      } else if (audioPlayer.playing && !await _requestAndroidAudioFocus()) {
        await _audioHandler.pause(userInitiated: false);
      }
    } catch (error) {
      debugPrint('[Lce Music][playback] update audio focus failed: $error');
    }
  }

  Future<bool> _restorePlaybackForeground() async {
    try {
      return await _mediaControls.invokeMethod<bool>(
            'restorePlaybackForeground',
          ) ??
          false;
    } on PlatformException catch (error) {
      debugPrint(
        '[Lce Music][playback] restore foreground failed: ${error.code}',
      );
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> _showBackgroundResumeFailure() async {
    try {
      await _mediaControls.invokeMethod<void>(
        'showFeedback',
        '暂时无法从通知栏继续播放，请回到应用后重试',
      );
    } on PlatformException catch (error) {
      debugPrint('[Lce Music][playback] media feedback failed: ${error.code}');
    } on MissingPluginException {
      // 原生反馈不可用时保留应用内错误和日志。
    }
  }

  /// 重新配置 AudioSession 以应用最新的打断策略。
  Future<void> _reconfigureAudioSession() async {
    try {
      final session = await _audioSessionProvider();
      await session.configure(_audioSessionConfiguration);
    } catch (_) {
      // AudioSession not available on this platform
    }
  }

  Future<void> setAutoResumeAfterInterruption(bool enabled) async {
    if (autoResumeAfterInterruption == enabled) return;
    autoResumeAfterInterruption = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoResumeAfterInterruptionSettingKey, enabled);
    notifyListeners();
  }

  /// 缺少悬浮窗权限时返回 false，系统按钮据此提示用户在应用内授权。
  Future<bool> setDesktopLyricsEnabled(
    bool enabled, {
    bool requestPermission = true,
  }) async {
    if (_desktopLyricsSettingInProgress || desktopLyricsEnabled == enabled) {
      return true;
    }
    _desktopLyricsSettingInProgress = true;
    try {
      if (enabled && !await _desktopLyrics.checkPermission()) {
        if (requestPermission) await _desktopLyrics.requestPermission();
        return false;
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_desktopLyricsEnabledSettingKey, enabled);
      desktopLyricsEnabled = enabled;
      _desktopLyricsUserDismissed = false;
      notifyListeners();
      if (!enabled) {
        await _desktopLyrics.hide();
      } else if (currentSong != null) {
        await _syncDesktopLyricsVisibility();
      }
      return true;
    } finally {
      _desktopLyricsSettingInProgress = false;
    }
  }

  bool get _shouldShowDesktopLyrics {
    return desktopLyricsEnabled &&
        (_desktopLyricsPreviewVisible ||
            (!_desktopLyricsUserDismissed &&
                !_desktopLyricsHiddenWhilePaused &&
                currentSong != null &&
                !_isAppForeground));
  }

  void _handleDesktopLyricsPlaybackChanged() {
    if (isPlaying) {
      _desktopLyricsPauseTimer?.cancel();
      _desktopLyricsPauseTimer = null;
      final wasHidden = _desktopLyricsHiddenWhilePaused;
      _desktopLyricsHiddenWhilePaused = false;
      if (wasHidden &&
          _shouldShowDesktopLyrics &&
          !_desktopLyricsPreviewVisible) {
        unawaited(_syncDesktopLyricsVisibility());
        return;
      }
    } else {
      _scheduleDesktopLyricsPauseHide();
    }
    _syncDesktopPlayState();
  }

  /// 从暂停开始计时，避免缓冲状态、前后台切换等重复事件推迟隐藏。
  void _scheduleDesktopLyricsPauseHide() {
    if (_desktopLyricsPauseTimer != null || _desktopLyricsHiddenWhilePaused) {
      return;
    }
    _desktopLyricsPauseTimer = Timer(const Duration(seconds: 5), () {
      _desktopLyricsPauseTimer = null;
      final hideOverlay =
          !_desktopLyricsPreviewVisible && _shouldShowDesktopLyrics;
      _desktopLyricsHiddenWhilePaused = true;
      if (hideOverlay) unawaited(_syncDesktopLyricsVisibility());
    });
  }

  Future<void> _syncDesktopLyricsVisibility() async {
    if (!_shouldShowDesktopLyrics) {
      await _desktopLyrics.hide();
      return;
    }

    final song = currentSong;
    if (song == null) return;
    if (isDesktopLyricsSupported &&
        !isPlaying &&
        !_desktopLyricsPreviewVisible) {
      _scheduleDesktopLyricsPauseHide();
    }
    final shown = await _desktopLyrics.show(
      title: song.title,
      artist: song.artist,
      preview: _desktopLyricsPreviewVisible,
    );
    if (shown) {
      _syncDesktopLyrics();
      _syncDesktopPlayState();
      _syncDesktopKaraokeProgress();
    }
  }

  void _syncDesktopLyrics() {
    if (!_shouldShowDesktopLyrics) return;
    if (lyrics.isEmpty) {
      _desktopLyrics.updateLyrics(current: '', upcoming: const []);
      return;
    }
    final index = activeLyricIndex.clamp(0, lyrics.length - 1);
    // 预先发送最多四句，暂停时上调行数也能立即显示后续歌词。
    final upcoming = lyrics
        .skip(index + 1)
        .map((line) => line.text)
        .where((text) => text.trim().isNotEmpty)
        .take(DesktopLyricsSettings.maxDisplayLines - 1)
        .toList();
    _desktopLyrics.updateLyrics(
      current: lyrics[index].text,
      upcoming: upcoming,
    );
  }

  void _syncDesktopPlayState() {
    if (!_shouldShowDesktopLyrics) return;
    _desktopLyrics.updatePlayState(isPlaying: isPlaying);
  }

  int _lastDesktopLyricIndex = -1;
  int _lastSuperLyricIndex = -1;
  // 初始为 false：App 启动时通常处于暂停态，若初始为 true，
  // 首个 position tick 就会向系统发送一次无意义的 stop/playstate 广播。
  bool _lastSuperLyricPlaying = false;
  int _lastBluetoothLyricIndex = -1;
  bool _lastBluetoothPlaying = false;

  void _maybeSyncDesktopLyricFromPosition() {
    if (!_shouldShowDesktopLyrics || lyrics.isEmpty) return;
    final index = activeLyricIndex;
    if (index != _lastDesktopLyricIndex) {
      _lastDesktopLyricIndex = index;
      _syncDesktopLyrics();
    }
    // Karaoke progress for current line
    _syncDesktopKaraokeProgress();
  }

  void _syncSuperLyricFromPosition() {
    if (currentSong == null) return;
    if (lyrics.isEmpty) {
      // 无歌词时仅处理播放状态变化
      if (!isPlaying && _lastSuperLyricPlaying) {
        _lastSuperLyricPlaying = false;
        _lastSuperLyricIndex = -1;
        unawaited(_superLyric.sendStop());
      } else if (isPlaying && !_lastSuperLyricPlaying) {
        _lastSuperLyricPlaying = true;
      }
      return;
    }
    final index = activeLyricIndex;
    // 行变化且正在播放 → 发歌词
    final lineChanged = isPlaying && (index != _lastSuperLyricIndex);
    // 从暂停切到播放 → 重新发送当前行
    final resumed = isPlaying && !_lastSuperLyricPlaying;
    if (lineChanged || resumed) {
      _lastSuperLyricIndex = index;
      _lastSuperLyricPlaying = true;
      final clampedIndex = index.clamp(0, lyrics.length - 1);
      final line = lyrics[clampedIndex];
      final lineEndTime =
          line.time +
          (line.duration ??
              _estimatedLineDuration(clampedIndex) ??
              Duration.zero);
      unawaited(
        _superLyric.sendLyric(
          song: currentSong!,
          line: line,
          lineEndTime: lineEndTime,
          offset: _lyricOffset,
        ),
      );
    } else if (!isPlaying && _lastSuperLyricPlaying) {
      // 切到暂停：发送 stop
      _lastSuperLyricPlaying = false;
      unawaited(_superLyric.sendStop());
    }
  }

  /// 位置流中的车载蓝牙歌词同步入口。
  void _syncBluetoothLyricsFromPosition() {
    if (!bluetoothLyricsEnabled) return;
    if (currentSong == null) return;
    final index = lyrics.isEmpty ? -1 : activeLyricIndex;
    final lineChanged = index != _lastBluetoothLyricIndex;
    final playingChanged = isPlaying != _lastBluetoothPlaying;
    // 状态或行变化时推送
    if (lineChanged || playingChanged) {
      _pushBluetoothLyricForCurrentLine(
        index: index,
        forcePlayState: playingChanged,
      );
    }
  }

  /// 强制重新发布当前歌曲的 MediaSession 歌词与播放状态。
  ///
  /// 播放/暂停状态和歌词行缓存只能避免重复广播，无法覆盖以下场景：
  /// - 应用重启或恢复上次播放后，MediaSession 已被系统重建；
  /// - 车机断开后重新连接，接收端重新注册广播；
  /// - 用户重新打开「车载蓝牙歌词」开关。
  ///
  /// 这些场景必须忽略缓存，主动发送一次完整状态。
  void _announceBluetoothLyrics() {
    if (!bluetoothLyricsEnabled || currentSong == null) return;
    _lastBluetoothLyricIndex = -1;
    _pushBluetoothLyricForCurrentLine(force: true, forcePlayState: true);
  }

  /// 延迟补发歌词状态，等待车机端接收器完成注册。
  void _scheduleBluetoothLyricsAnnouncement({
    Duration delay = const Duration(milliseconds: 900),
  }) {
    if (!bluetoothLyricsEnabled || currentSong == null) return;
    _bluetoothAnnounceTimer?.cancel();
    _bluetoothAnnounceTimer = Timer(delay, _announceBluetoothLyrics);
  }

  /// 推送当前行歌词到车载蓝牙（MediaSession extras + 系统广播）。
  ///
  /// - [force]：忽略行/状态缓存直接发送一次（用于用户刚打开开关时）
  /// - [index]：当前歌词行索引，-1 表示无歌词；默认取 activeLyricIndex
  /// - [forcePlayState]：即使行未变也发送 playStateChanged 广播
  void _pushBluetoothLyricForCurrentLine({
    bool force = false,
    int? index,
    bool forcePlayState = false,
  }) {
    if (!bluetoothLyricsEnabled || currentSong == null) return;
    final song = currentSong!;
    final resolvedIndex = index ?? (lyrics.isEmpty ? -1 : activeLyricIndex);
    // 行变化判定基准快照（下方 if/else 会更新 _lastBluetoothLyricIndex）
    final prevIndex = _lastBluetoothLyricIndex;

    final String lyricText;
    final String? translationText;
    final String? romanizationText;
    if (lyrics.isEmpty || resolvedIndex < 0) {
      lyricText = '';
      translationText = null;
      romanizationText = null;
      _lastBluetoothLyricIndex = -1;
    } else {
      final clampedIndex = resolvedIndex.clamp(0, lyrics.length - 1);
      final line = lyrics[clampedIndex];
      lyricText = line.text;
      translationText = line.translation;
      romanizationText = line.romanization;
      _lastBluetoothLyricIndex = clampedIndex;
    }

    _lastBluetoothPlaying = isPlaying;

    // 1. MediaSession extras 歌词字段（部分 App/Xposed 读取 MediaSession）
    _audioHandler.updateLyricMetadata(
      lyricText: lyricText.isEmpty ? null : lyricText,
      translationText: translationText,
      romanizationText: romanizationText,
    );

    // 2. 系统广播 + 各 App 自定义广播
    // 行变化判定必须用快照对比：不能用恒真的 lyricText.isNotEmpty，
    // 否则 lineChanged 恒真、forcePlayState 分支永远无法执行，
    // 播放/暂停状态广播会被静默吞掉。
    final lineChanged = force || prevIndex != _lastBluetoothLyricIndex;
    if (lineChanged) {
      unawaited(
        _bluetoothLyrics.broadcastMetaChanged(
          title: song.title,
          artist: song.artist,
          album: song.albumName,
          lyric: lyricText,
          position: position,
          duration: song.duration ?? Duration.zero,
          playing: isPlaying,
          trackIndex: currentIndex,
          listSize: queue.length,
        ),
      );
    }
    // 播放/暂停状态变化独立发送，不依赖行是否变化。
    if (forcePlayState) {
      unawaited(
        _bluetoothLyrics.broadcastPlayStateChanged(
          title: song.title,
          artist: song.artist,
          album: song.albumName,
          position: position,
          duration: song.duration ?? Duration.zero,
          playing: isPlaying,
        ),
      );
    }
  }

  void _syncDesktopKaraokeProgress() {
    if (!_shouldShowDesktopLyrics || lyrics.isEmpty) return;
    final index = activeLyricIndex;
    final line = lyrics[index.clamp(0, lyrics.length - 1)];
    final position = lyricPosition;
    final lineDuration = line.duration ?? _estimatedLineDuration(index);

    if (line.words.isEmpty) {
      // No word-level data: estimate progress from line duration
      final lineStart = line.time.inMilliseconds;
      final lineDurationMs = lineDuration?.inMilliseconds ?? 0;
      if (lineDurationMs > 0) {
        final elapsed = position.inMilliseconds - lineStart;
        final progress = (elapsed / lineDurationMs).clamp(0.0, 1.0);
        _desktopLyrics.updateKaraokeProgress(
          progress: progress,
          lineDuration: lineDuration,
          isPlaying: isPlaying,
        );
      } else {
        _desktopLyrics.updateKaraokeProgress(
          progress: 1.0,
          lineDuration: null,
          isPlaying: isPlaying,
        );
      }
    } else {
      // Word-level: find active word and compute progress
      final lineStart = line.time.inMilliseconds;
      final lineDurationMs = lineDuration?.inMilliseconds ?? 0;
      if (lineDurationMs > 0) {
        final elapsed = position.inMilliseconds - lineStart;
        final progress = (elapsed / lineDurationMs).clamp(0.0, 1.0);
        _desktopLyrics.updateKaraokeProgress(
          progress: progress,
          lineDuration: lineDuration,
          isPlaying: isPlaying,
        );
      }
    }
  }

  Duration? _estimatedLineDuration(int index) =>
      lyricDurationAt(lyrics, index, duration);

  Future<void> updateDesktopLyricsSettings(
    DesktopLyricsSettings settings,
  ) async {
    desktopLyricsSettings = settings;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _desktopLyricsSettingsKey,
      jsonEncode(settings.toMap()),
    );
    if (!identical(desktopLyricsSettings, settings)) return;
    notifyListeners();
    await _desktopLyrics.updateSettings(settings);
  }

  bool get isDesktopLyricsSupported => DesktopLyricsService.isSupportedPlatform;

  void setAppForeground(bool isForeground) {
    if (isForeground) {
      // 点开软件或切回前台时，重置用户本次临时关闭悬浮窗的标记，恢复自启动
      _desktopLyricsUserDismissed = false;
    } else {
      // 退到后台时立刻落盘一次完整队列。系统可能在任意时刻回收进程，
      // 只依赖 500ms 防抖 + dispose 会导致「歌曲存了、队列丢了」，
      // 重启后队列退化成单曲，无法在歌单内切歌。
      _queueSaveTimer?.cancel();
      unawaited(_persistQueueState());
    }
    if (_isAppForeground == isForeground) return;
    _isAppForeground = isForeground;
    if (isForeground) {
      // 用户重新打开应用时，车机可能早已连接，不会再有 devicesStream 事件。
      _scheduleBluetoothLyricsAnnouncement(
        delay: const Duration(milliseconds: 300),
      );
    }
    if (desktopLyricsEnabled) {
      _desktopLyrics.setAppForeground(isForeground: isForeground);
      unawaited(_syncDesktopLyricsVisibility());
    }
  }

  Future<void> setDesktopLyricsPreviewVisible(bool visible) async {
    if (_desktopLyricsPreviewVisible == visible) return;
    _desktopLyricsPreviewVisible = visible;
    if (visible) {
      _desktopLyricsUserDismissed = false;
    }
    await _syncDesktopLyricsVisibility();
  }

  Future<void> _handleDesktopLyricsVisibility({
    required bool visible,
    required bool userClosed,
  }) async {
    if (!userClosed) {
      return;
    }
    // 用户长按桌面歌词临时隐藏本次后台悬浮窗，
    // 不修改持久化设置开关 desktopLyricsEnabled，保证下次“点开软件自启动”。
    _desktopLyricsUserDismissed = true;
    _desktopLyricsPreviewVisible = false;
    notifyListeners();
  }

  /// 获取用户是否在当前后台会话中临时关闭了桌面歌词
  bool get isDesktopLyricsUserDismissed => _desktopLyricsUserDismissed;

  Future<bool> checkDesktopLyricsPermission() =>
      _desktopLyrics.checkPermission();

  Future<void> requestDesktopLyricsPermission() =>
      _desktopLyrics.requestPermission();

  bool get isSleepTimerActive =>
      sleepTimerRemaining != null && sleepTimerRemaining! > Duration.zero;

  bool get isSleepFinishCurrentSong => _sleepFinishCurrentSong;
  bool get sleepFinishCurrentSongOption => _sleepFinishCurrentSongOption;

  /// Set a sleep timer that pauses playback immediately or after current song finishes when it expires.
  void setSleepTimer(Duration duration, {bool finishCurrentSong = false}) {
    _sleepFinishCurrentSongOption = finishCurrentSong;
    _sleepFinishCurrentSong = false;
    _sleepTimer?.cancel();
    _sleepTimerEnd = DateTime.now().add(duration);
    sleepTimerRemaining = duration;
    notifyListeners();

    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final end = _sleepTimerEnd;
      if (end == null) return;
      final remaining = end.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        if (_sleepFinishCurrentSongOption) {
          _sleepTimer?.cancel();
          _sleepTimer = null;
          _sleepTimerEnd = null;
          _sleepFinishCurrentSong = true;
          notifyListeners();
        } else {
          _executeSleepTimer();
        }
      } else {
        sleepTimerRemaining = remaining;
        notifyListeners();
      }
    });
  }

  /// Set a sleep timer that finishes the current song, then stops.
  void setSleepTimerFinishSong(Duration duration) {
    setSleepTimer(duration, finishCurrentSong: true);
  }

  /// Update the sleep timer finish song option dynamically.
  void updateSleepTimerOption(bool finishCurrentSong) {
    if (_sleepTimer != null || _sleepFinishCurrentSong) {
      _sleepFinishCurrentSongOption = finishCurrentSong;
      // If the timer has already expired and is waiting for song to finish,
      // and they turn it OFF, we should stop immediately.
      if (!finishCurrentSong && _sleepFinishCurrentSong) {
        _executeSleepTimer();
      } else {
        notifyListeners();
      }
    }
  }

  void cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepTimerEnd = null;
    _sleepFinishCurrentSong = false;
    _sleepFinishCurrentSongOption = false;
    sleepTimerRemaining = null;
    notifyListeners();
  }

  void _executeSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepTimerEnd = null;
    _sleepFinishCurrentSong = false;
    _sleepFinishCurrentSongOption = false;
    sleepTimerRemaining = null;
    notifyListeners();
    unawaited(_audioHandler.pause());
  }

  Future<void> _restoreSettings() async {
    final prefs = await SharedPreferences.getInstance();
    _lyricPreferences = prefs;
    _restoreLyricOffset();
    addListeningTimeEnabled =
        prefs.getBool(_listenTimeSettingKey) ?? addListeningTimeEnabled;
    keepScreenOnEnabled =
        prefs.getBool(_keepScreenOnSettingKey) ?? keepScreenOnEnabled;
    lyricBlurEnabled = prefs.getBool(_lyricBlurSettingKey) ?? lyricBlurEnabled;
    playerGameEnabled =
        prefs.getBool(_playerGameEnabledSettingKey) ?? playerGameEnabled;
    audioQuality = AudioQuality.fromApiValue(
      prefs.getString(_audioQualitySettingKey),
    );
    smartQualityEnabled =
        prefs.getBool(_smartQualitySettingKey) ?? smartQualityEnabled;
    adaptiveQualityEnabled = prefs.getBool(_adaptiveKey) ?? false;
    allowLosslessOnBluetooth = prefs.getBool(_bluetoothQualityKey) ?? false;
    final downloadValue = prefs.getString(_downloadKey);
    if (downloadValue != null) {
      _downloadQuality = AudioQuality.fromApiValue(downloadValue);
    }
    autoPlayOnStartupEnabled =
        prefs.getBool(_autoPlayOnStartupSettingKey) ?? autoPlayOnStartupEnabled;
    resumeLastPlaylistOnStartupEnabled =
        prefs.getBool(_resumeLastPlaylistOnStartupSettingKey) ??
        resumeLastPlaylistOnStartupEnabled;
    equalizerEnabled =
        prefs.getBool(_equalizerEnabledSettingKey) ?? equalizerEnabled;
    equalizerPresetName =
        prefs.getString(_equalizerPresetSettingKey) ?? equalizerPresetName;
    equalizerLevels = _restoreEqualizerLevels(
      prefs.getString(_equalizerLevelsSettingKey),
    );
    equalizerConfig = EqualizerConfig.fallback(equalizerLevels);
    bassBoostEnabled =
        prefs.getBool(_bassBoostEnabledSettingKey) ?? bassBoostEnabled;
    bassBoostStrength =
        prefs.getDouble(_bassBoostStrengthSettingKey) ?? bassBoostStrength;
    audioInterruptionEnabled =
        prefs.getBool(_audioInterruptionEnabledSettingKey) ??
        audioInterruptionEnabled;
    autoResumeAfterInterruption =
        prefs.getBool(_autoResumeAfterInterruptionSettingKey) ??
        autoResumeAfterInterruption;
    autoPlayOnDeviceConnected =
        prefs.getBool(_autoPlayOnDeviceConnectedSettingKey) ??
        autoPlayOnDeviceConnected;
    autoPauseOnDeviceDisconnect =
        prefs.getBool(_autoPauseOnDeviceDisconnectSettingKey) ??
        autoPauseOnDeviceDisconnect;
    if (_playbackIntentSerial == 0 && autoPauseOnDeviceDisconnect) {
      _resumeBlockedByDisconnect = prefs.getBool(_disconnectHoldKey) ?? false;
    }
    volumeNormalizationEnabled =
        prefs.getBool(_volumeNormalizationEnabledSettingKey) ??
        volumeNormalizationEnabled;
    bluetoothLyricsEnabled =
        prefs.getBool(_bluetoothLyricsEnabledSettingKey) ??
        bluetoothLyricsEnabled;
    final savedPendingMs = prefs.getInt(_pendingListenTimeKey) ?? 0;
    if (savedPendingMs > 0) {
      _pendingListenTime = Duration(milliseconds: savedPendingMs);
      // 这部分时长在上次运行中已经计入本地统计，水位对齐避免重复累加。
      _lastStatsFlush = _pendingListenTime;
    }
    bluetoothLyricsTitleSyncEnabled =
        prefs.getBool(_bluetoothLyricsTitleSyncSettingKey) ?? true;
    _audioHandler.setBluetoothLyricsTitleSync(
      bluetoothLyricsEnabled && bluetoothLyricsTitleSyncEnabled,
    );
    playbackSpeed = prefs.getDouble(_playbackSpeedSettingKey) ?? playbackSpeed;
    desktopLyricsEnabled =
        prefs.getBool(_desktopLyricsEnabledSettingKey) ?? desktopLyricsEnabled;
    final dlSettingsRaw = prefs.getString(_desktopLyricsSettingsKey);
    if (dlSettingsRaw != null && dlSettingsRaw.isNotEmpty) {
      try {
        final map = jsonDecode(dlSettingsRaw);
        if (map is Map<String, dynamic>) {
          desktopLyricsSettings = DesktopLyricsSettings.fromMap(map);
        }
      } catch (_) {}
    }
    unawaited(audioPlayer.setSpeed(playbackSpeed));
    if (desktopLyricsEnabled) {
      unawaited(_desktopLyrics.updateSettings(desktopLyricsSettings));
      unawaited(_syncDesktopLyricsVisibility());
    }
    _syncListeningTimeTracker();
    unawaited(_refreshEqualizerConfig());
    unawaited(_applyEqualizer());
    unawaited(_applyBassBoost());
    unawaited(_applyVolumeNormalization());
    notifyListeners();
    if (!_settingsRestored.isCompleted) {
      _settingsRestored.complete();
    }
  }

  List<int> _restoreEqualizerLevels(String? raw) {
    if (raw == null || raw.isEmpty) {
      return List<int>.of(_defaultEqualizerLevels);
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final levels = decoded
            .whereType<num>()
            .map((value) => value.round())
            .toList();
        if (levels.isNotEmpty) {
          return _levelsForBandCount(levels, _defaultEqualizerLevels.length);
        }
      }
    } catch (_) {}
    return List<int>.of(_defaultEqualizerLevels);
  }

  Future<void> _persistEqualizer() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_equalizerEnabledSettingKey, equalizerEnabled);
    await prefs.setString(_equalizerPresetSettingKey, equalizerPresetName);
    await prefs.setString(
      _equalizerLevelsSettingKey,
      jsonEncode(equalizerLevels),
    );
  }

  Future<void> _refreshEqualizerConfig() async {
    if (!isAudioEffectsSupported) {
      return;
    }
    final config = await _audioEffects.equalizerConfig(
      audioSessionId:
          _androidAudioSessionId ?? audioPlayer.androidAudioSessionId,
    );
    if (config == null || config.bands.isEmpty) {
      return;
    }
    equalizerConfig = config;
    if (equalizerLevels.length != config.bands.length) {
      equalizerLevels = _levelsForBandCount(
        equalizerLevels,
        config.bands.length,
      );
      unawaited(_persistEqualizer());
    }
    notifyListeners();
  }

  Future<void> _applyEqualizer() async {
    if (!isAudioEffectsSupported) {
      return;
    }
    await _audioEffects.configureEqualizer(
      audioSessionId:
          _androidAudioSessionId ?? audioPlayer.androidAudioSessionId,
      enabled: equalizerEnabled,
      levels: equalizerLevels,
    );
  }

  Future<void> _applyBassBoost() async {
    if (!isBassBoostSupported) {
      return;
    }

    await _audioEffects.configureBassBoost(
      audioSessionId:
          _androidAudioSessionId ?? audioPlayer.androidAudioSessionId,
      enabled: bassBoostEnabled,
      strength: bassBoostStrength,
    );
  }

  Future<void> _applyVolumeNormalization() async {
    if (!isAudioEffectsSupported) {
      return;
    }

    await _audioEffects.configureVolumeNormalization(
      audioSessionId:
          _androidAudioSessionId ?? audioPlayer.androidAudioSessionId,
      enabled: volumeNormalizationEnabled,
    );
  }

  void _syncListeningTimeTracker() {
    final shouldTrack =
        addListeningTimeEnabled && isPlaying && currentSong != null;
    if (shouldTrack) {
      _listenTimeStartedAt ??= DateTime.now();
      _listenTimeTimer ??= Timer.periodic(
        _listenTimeCheckInterval,
        (_) => unawaited(_onListenTimeTick()),
      );
      return;
    }

    _pauseListeningTimeTracker();
  }

  /// 每 15 秒一次：独立累计本地统计，并按 5 分钟周期向服务端上报。
  Future<void> _onListenTimeTick() async {
    // 本地统计与本地上报互不影响：先落盘，再尝试上报。
    await _flushListenStats();
    await _maybeReportListeningTime();
  }

  void _pauseListeningTimeTracker() {
    final startedAt = _listenTimeStartedAt;
    if (startedAt != null) {
      _pendingListenTime += DateTime.now().difference(startedAt);
      _listenTimeStartedAt = null;
      SharedPreferences.getInstance()
          .then((prefs) {
            prefs.setInt(
              _pendingListenTimeKey,
              _pendingListenTime.inMilliseconds,
            );
          })
          .catchError((_) {});
      // 暂停/切歌时立刻把已听时长结进本地统计，避免只听了十几秒就退出
      // 导致这段时间完全没有被记录。
      unawaited(_flushListenStats());
    }
    _listenTimeTimer?.cancel();
    _listenTimeTimer = null;
  }

  /// 把尚未计入本地统计的听歌时长增量写入统计。
  ///
  /// 与服务端上报完全解耦：接口失败、未登录、离线播放都不影响本地统计。
  Future<void> _flushListenStats() async {
    final tracked = _trackedListeningTime();
    final delta = tracked - _lastStatsFlush;
    if (delta < const Duration(seconds: 1)) return;
    _lastStatsFlush = tracked;
    try {
      await _statsService.addListenTime(delta);
    } catch (_) {
      // 写盘失败时回退基准，下次继续尝试
      _lastStatsFlush -= delta;
    }
  }

  void _resetListeningTimeTracker() {
    _gradeLedgerSeconds = 0;
    _gradeLedgerSession = null;
    _listenTimeStartedAt = null;
    _pendingListenTime = Duration.zero;
    _lastStatsFlush = Duration.zero;
    _listenTimeTimer?.cancel();
    _listenTimeTimer = null;
    SharedPreferences.getInstance()
        .then((prefs) {
          prefs.remove(_pendingListenTimeKey);
        })
        .catchError((_) {});
  }

  Duration _trackedListeningTime() {
    final startedAt = _listenTimeStartedAt;
    if (startedAt == null) {
      return _pendingListenTime;
    }
    return _pendingListenTime + DateTime.now().difference(startedAt);
  }

  Future<void> _maybeReportListeningTime() async {
    if (_isReportingListenTime || !addListeningTimeEnabled) {
      return;
    }
    if (_trackedListeningTime() < _listenTimeReportInterval) {
      return;
    }

    _isReportingListenTime = true;
    try {
      // 先把服务端上报前已累积的本地时长结清，避免上报成功后水位跳变
      // 让后续增量算成负数而丢失。
      await _flushListenStats();
      // 上报模式需要同时传 d_sec（服务端基线累计秒数）与 diff_sec（新增秒数），
      // 否则接口只会查询听歌等级而不会累加时长。先查询基线再上报。
      final deltaSeconds = _listenTimeReportInterval.inSeconds;
      final sessionKey = _api.clientSessionId;
      final epoch = _accountEpoch;
      if (_gradeLedgerSession != sessionKey) {
        _gradeLedgerSeconds = 0;
        _gradeLedgerSession = sessionKey;
      }
      final serverSeconds = await _api.listeningGradeSeconds();
      if (_accountEpoch != epoch || _api.clientSessionId != sessionKey) return;
      if (serverSeconds == null) {
        throw StateError('听歌等级基线无效');
      }
      final baseline = serverSeconds > _gradeLedgerSeconds
          ? serverSeconds
          : _gradeLedgerSeconds;
      final accepted = await _api.reportListeningTime(
        baselineSeconds: baseline,
        deltaSeconds: deltaSeconds,
      );
      if (_accountEpoch != epoch || _api.clientSessionId != sessionKey) return;
      if (!accepted) {
        throw StateError(
          '听歌等级时长上报被服务端拒绝 (d_sec=$baseline, diff_sec=$deltaSeconds)',
        );
      }
      _gradeLedgerSeconds = baseline + deltaSeconds;
      // 本地统计已由 _flushListenStats 独立累计，这里只清算上报水位。
      final stillPlaying = isPlaying && currentSong != null;
      final remainder = _trackedListeningTime() - _listenTimeReportInterval;
      _pendingListenTime = remainder > Duration.zero
          ? remainder
          : Duration.zero;
      _listenTimeStartedAt = stillPlaying ? DateTime.now() : null;
      // 上报水位与本地统计水位一起归零对齐
      _lastStatsFlush = _pendingListenTime;
      if (!stillPlaying) {
        _listenTimeTimer?.cancel();
        _listenTimeTimer = null;
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_pendingListenTimeKey);
    } catch (error) {
      // 服务端失败不影响本地统计，只记录日志
      debugPrint('[Lce Music][listen-time] report failed: $error');
    } finally {
      _isReportingListenTime = false;
    }
  }

  void _schedulePlayCache(Song song, AudioQuality quality, String networkUrl) {
    _playCacheTimer?.cancel();
    _playCacheTimer = Timer(const Duration(seconds: 15), () {
      if (currentSong?.hash != song.hash || !isPlaying) {
        return;
      }
      unawaited(
        downloadController?.cacheForPlayback(song, quality, networkUrl),
      );
    });
  }

  Song? _previousSong() {
    if (queue.isEmpty) {
      return null;
    }

    final index = currentIndex;
    if (_isPersonalFmActive) {
      if (index > 0) {
        return queue[index - 1];
      }
      return null;
    }
    if (playbackMode == PlaybackMode.shuffle) {
      final currentIdentity = currentSong == null
          ? null
          : _songIdentity(currentSong!);
      final prevIdentity = _shuffleCycle.previous(
        queue.map(_songIdentity).where((identity) => identity.isNotEmpty),
        current: currentIdentity,
      );
      if (prevIdentity == null) return null;
      return queue.firstWhere(
        (song) => _songIdentity(song) == prevIdentity,
        orElse: () => currentSong ?? queue.first,
      );
    }

    if (index > 0) {
      return queue[index - 1];
    }

    if (queue.length > 1) {
      return queue.last;
    }
    return null;
  }

  Song? _nextSong() {
    if (queue.isEmpty) {
      return currentSong;
    }

    final index = currentIndex;
    if (_isPersonalFmActive) {
      if (index >= 0 && index < queue.length - 1) {
        return queue[index + 1];
      }
      return null;
    }
    if (playbackMode == PlaybackMode.shuffle) {
      final currentIdentity = currentSong == null
          ? null
          : _songIdentity(currentSong!);
      final nextIdentity = _shuffleCycle.next(
        queue.map(_songIdentity).where((identity) => identity.isNotEmpty),
        current: currentIdentity,
      );
      if (nextIdentity == null) return currentSong;
      return queue.firstWhere(
        (song) => _songIdentity(song) == nextIdentity,
        orElse: () => currentSong ?? queue.first,
      );
    }

    if (index >= 0 && index < queue.length - 1) {
      return queue[index + 1];
    }

    // index == -1 说明当前歌曲不在队列里（重启后快照残缺、外部入口切歌等）。
    // 此时不能直接返回 queue.first：若它正好就是当前歌曲，「下一首」会永远
    // 原地重播同一首，表现为完全无法切歌。改为挑一首不同的歌。
    if (index < 0 && queue.length > 1) {
      final currentIdentity = currentSong == null
          ? ''
          : _songIdentity(currentSong!);
      final different = queue.firstWhere(
        (song) => _songIdentity(song) != currentIdentity,
        orElse: () => queue.first,
      );
      return different;
    }

    return queue.first;
  }

  bool get _isAtQueueEnd {
    final index = currentIndex;
    return index >= 0 && index == queue.length - 1;
  }

  Future<void> _loadNextPersonalFmBatch({required bool isOverplay}) async {
    final song = currentSong;
    if (!_isPersonalFmActive || song == null || !_isAtQueueEnd) {
      return;
    }
    if (_isLoadingPersonalFm) {
      return;
    }

    _isLoadingPersonalFm = true;
    final requestSerial = ++_personalFmRequestSerial;
    final intentSerial = _playbackIntentSerial;
    _playbackFeedback = null;
    notifyListeners();
    try {
      var incoming = await _api.personalFm(
        hash: song.hash.isEmpty ? null : song.hash,
        songId: song.id.isEmpty ? null : song.id,
        playtime: smoothPosition.inSeconds,
        isOverplay: isOverplay,
      );
      if (requestSerial != _personalFmRequestSerial ||
          intentSerial != _playbackIntentSerial) {
        return;
      }
      if (!_isPersonalFmActive || currentSong != song || !_isAtQueueEnd) {
        return;
      }

      var additions = _personalFmAdditions(incoming, song);
      if (additions.isEmpty) {
        incoming = await _api.personalFm();
        if (requestSerial != _personalFmRequestSerial ||
            intentSerial != _playbackIntentSerial ||
            !_isPersonalFmActive ||
            currentSong != song ||
            !_isAtQueueEnd) {
          return;
        }
        additions = _personalFmAdditions(incoming, song);
      }
      if (additions.isEmpty) {
        _playbackFeedback = const PlaybackFeedback('私人 FM 暂时没有新的推荐歌曲');
        return;
      }

      queue = [...queue, ...additions];
      if (isOverplay) {
        await _playAfterCompletion(additions.first, song);
      } else {
        await playSong(
          additions.first,
          queue: queue,
          preservePersonalFmSession: true,
          userInitiated: false,
        );
      }
    } catch (error) {
      if (requestSerial == _personalFmRequestSerial) {
        _playbackFeedback = PlaybackFeedback.failure(error);
      }
    } finally {
      if (requestSerial == _personalFmRequestSerial) {
        _isLoadingPersonalFm = false;
        notifyListeners();
      }
    }
  }

  String _songIdentity(Song song) {
    if (song.hash.isNotEmpty) {
      return 'hash:${song.hash}';
    }
    if (song.albumAudioId?.isNotEmpty == true) {
      return 'audio:${song.albumAudioId}';
    }
    return song.id.isEmpty ? '' : 'id:${song.id}';
  }

  bool _isSameQueue(List<Song> a, List<Song> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (_songIdentity(a[i]) != _songIdentity(b[i])) return false;
    }
    return true;
  }

  List<Song> _personalFmAdditions(List<Song> incoming, Song current) {
    final currentIdentity = _songIdentity(current);
    return incoming
        .where((song) {
          final identity = _songIdentity(song);
          return identity.isNotEmpty && identity != currentIdentity;
        })
        .take(5)
        .toList();
  }

  @override
  void dispose() {
    // 让仍在解析播放地址或等待切换音源的请求立即失效，避免销毁后继续更新状态。
    _playRequestSerial++;
    _cancelAutomaticResume();
    _pauseListeningTimeTracker();
    _stopPositionSaving();
    _queueSaveTimer?.cancel();
    _playCacheTimer?.cancel();
    _bluetoothAnnounceTimer?.cancel();
    _desktopLyricsPauseTimer?.cancel();
    _autoResumeTimer?.cancel();
    _sleepTimer?.cancel();
    _positionSub.cancel();
    _durationSub.cancel();
    _stateSub.cancel();
    _processingStateSub.cancel();
    _androidAudioSessionSub.cancel();
    _interruptionSub?.cancel();
    _becomingNoisySub?.cancel();
    _devicesSub?.cancel();
    _completionFallbackTimer?.cancel();
    unawaited(
      _audioEffects.configureEqualizer(
        audioSessionId:
            _androidAudioSessionId ?? audioPlayer.androidAudioSessionId,
        enabled: false,
        levels: equalizerLevels,
      ),
    );
    unawaited(
      _audioEffects.configureBassBoost(
        audioSessionId:
            _androidAudioSessionId ?? audioPlayer.androidAudioSessionId,
        enabled: false,
        strength: bassBoostStrength,
      ),
    );
    unawaited(
      _audioEffects.configureVolumeNormalization(
        audioSessionId:
            _androidAudioSessionId ?? audioPlayer.androidAudioSessionId,
        enabled: false,
      ),
    );
    _audioHandler.detachTransportControls();
    _desktopLyrics.setVisibilityChangedHandler(null);
    unawaited(_audioHandler.close());
    unawaited(_desktopLyrics.hide());
    positionNotifier.dispose();
    super.dispose();
  }

  void _setPositionBase(Duration value, {required bool playing}) {
    final clamped = _clampPosition(value);
    position = clamped;
    positionNotifier.value = clamped;
    _positionClock
      ..stop()
      ..reset();
    if (playing) {
      _positionClock.start();
    }
  }

  Duration _clampPosition(Duration value) {
    if (value < Duration.zero) {
      return Duration.zero;
    }
    final trial = _netEaseTrialDuration;
    if (trial != null && trial > Duration.zero && value > trial) {
      value = trial;
    }
    if (duration > Duration.zero && value > duration) {
      return duration;
    }
    return value;
  }

  Duration _sourceResumePosition(Duration position) {
    final trial = _netEaseTrialDuration;
    // 整曲原进度若已超出试听范围，从头播放试听，避免切源后直接播完。
    if (trial != null && trial > Duration.zero && position >= trial) {
      return Duration.zero;
    }
    return _clampPosition(position);
  }

  List<int> _levelsForBandCount(List<int> source, int count) {
    if (count <= 0) {
      return const [];
    }
    if (source.length == count) {
      return List<int>.of(source);
    }
    if (source.length == 1) {
      return List<int>.filled(count, source.first);
    }

    return [
      for (var index = 0; index < count; index++)
        source[((index / math.max(1, count - 1)) * (source.length - 1))
            .round()],
    ];
  }

  // ===== 播放队列持久化 =====

  /// 保存播放队列状态到本地存储（防抖 500ms）。
  void _saveQueueState() {
    _queueSaveTimer?.cancel();
    _queueSaveTimer = Timer(
      const Duration(milliseconds: _queueSaveDebounceMs),
      () => _persistQueueState(),
    );
  }

  final _stateStore = PlaybackStateStore();

  Future<void> _persistQueueState() async {
    final song = currentSong;
    final savedToFile = await _stateStore.writeQueue(
      mode: playbackMode,
      song: song,
      queue: queue,
      origin: _queueOrigin,
      navigation: {'fm': _isPersonalFmActive},
    );
    if (!savedToFile) return;

    // 快照写完后再读取引擎进度，未加载的恢复歌曲不能被 0 覆盖。
    final record = _buildPositionRecord();
    if (record != null) {
      await _stateStore.writePosition(record);
    } else if (song == null && _audioHandler.loadedSong == null) {
      await _stateStore.clearPosition();
    }
    await _stateStore.finishQueueMigration();
  }

  /// 启动定时保存播放进度（每 5 秒）。
  void _startPositionSaving() {
    _positionSaveTimer?.cancel();
    _positionSaveTimer = Timer.periodic(_positionSaveInterval, (_) {
      _saveCurrentPosition();
    });
  }

  /// 保存当前播放进度。
  ///
  /// 进度必须与歌曲绑定（hash + 毫秒）一起存：只存毫秒的话，切歌与写盘
  /// 交错时会把这个位置错配到下一首歌上，重进软件就跳到错误位置。
  void _saveCurrentPosition() {
    final payload = _buildPositionRecord();
    if (payload != null) unawaited(_stateStore.writePosition(payload));
  }

  /// 生成要落盘的进度记录；null 表示保持磁盘原值不改写。
  String? _buildPositionRecord() {
    final loaded = _audioHandler.loadedSong;
    final loadedHash = loaded?.hash.isNotEmpty == true ? loaded!.hash : null;
    return resolvePositionRecord(
      currentSongHash: currentSong?.hash,
      loadedSongHash: loadedHash,
      playerPosition: audioPlayer.position,
      pendingResume: _resumePosition,
    );
  }

  /// 停止定时保存播放进度。
  void _stopPositionSaving() {
    _positionSaveTimer?.cancel();
    _positionSaveTimer = null;
  }

  /// 同步保存当前播放状态（用于 dispose 时紧急保存）。
  void persistCurrentStateSync() {
    _persistQueueState();
    _saveCurrentPosition();
  }

  /// 用服务端「继续播放」列表填充队列并定位到第一首（不自动播放）。
  void restoreFromServerQueue(List<Song> songs) {
    if (songs.isEmpty || currentSong != null) return;
    queue = List<Song>.of(songs);
    currentSong = songs.first;
    position = Duration.zero;
    positionNotifier.value = Duration.zero;
    // 服务端「继续播放」不提供精确到毫秒的进度，清掉本地待恢复值，
    // 避免把上一次本地记录的进度套到这首歌上。
    _resumePosition = null;
    notifyListeners();
  }

  /// 从本地存储恢复播放队列、当前歌曲和播放进度。
  Future<bool> restoreQueueState() async {
    bool superseded() =>
        _queueRebuildSerial != 0 ||
        _playRequestSerial != 0 ||
        _isLoadingPersonalFm;
    if (superseded()) return false;
    final snapshot = await _stateStore.readQueue();
    var restoredQueue = snapshot.queue;
    final restoredSong = snapshot.song;
    final restoredOrigin = snapshot.origin;

    // 快照和进度读完再一起应用，避免旧队列覆盖读取期间用户点选的新歌。
    if (superseded()) return false;
    final target = restoredSong != null && restoredSong.hash.isNotEmpty
        ? restoredSong
        : restoredQueue.firstOrNull ?? currentSong;
    final savedPosition = await _stateStore.readPosition(target?.hash);
    if (superseded()) return false;

    playbackMode = snapshot.mode ?? playbackMode;

    _isPersonalFmActive = snapshot.navigation['fm'] == true;
    // 恢复当前歌曲：队列里找不到时补进去，否则 currentIndex 为 -1，
    // 「下一首」会一直返回同一首，看起来就是无法切歌。
    if (restoredSong != null && restoredSong.hash.isNotEmpty) {
      final identity = _songIdentity(restoredSong);
      if (restoredQueue.isNotEmpty &&
          !restoredQueue.any((item) => _songIdentity(item) == identity)) {
        restoredQueue = List<Song>.of(restoredQueue)..add(restoredSong);
      }
      queue = restoredQueue.isEmpty
          ? [restoredSong]
          : List<Song>.of(restoredQueue);
      currentSong = restoredSong;
    } else if (restoredQueue.isNotEmpty) {
      queue = List<Song>.of(restoredQueue);
      currentSong = restoredQueue.first;
    }

    if (savedPosition != null && savedPosition > Duration.zero) {
      position = savedPosition;
      positionNotifier.value = position;
      _resumePosition = savedPosition;
    } else {
      position = Duration.zero;
      positionNotifier.value = Duration.zero;
      _resumePosition = null;
    }

    _queueOrigin = restoredOrigin;
    notifyListeners();
    if (snapshot.fromFile) await _stateStore.finishQueueMigration();
    if (superseded()) return false;

    // 队列残缺（只剩一首或为空）时按来源补全，保证能继续切歌。
    // 放在 notifyListeners 之后：界面先用已恢复内容渲染，补全后台完成。
    if (restoredOrigin != null && queue.length <= 1) {
      unawaited(_rebuildQueueFromOrigin());
    }
    return true;
  }

  /// 按记忆的队列来源重新拉取完整歌单/专辑，并用它替换当前队列。
  ///
  /// 只在队列明显残缺时触发；当前歌曲不在新队列里就补到队尾，
  /// 避免 currentIndex 变成 -1 导致「下一首」原地不动。
  Future<void> _rebuildQueueFromOrigin() async {
    final origin = _queueOrigin;
    final song = currentSong;
    if (origin == null || song == null) return;
    final rebuildSerial = ++_queueRebuildSerial;
    // 记录发起重建时的队列快照：网络返回期间用户可能用「下一首播放」
    // 插入了新歌，不能直接用来源歌单把它们覆盖掉。
    final originalQueue = List<Song>.of(queue);
    try {
      final songs = await _fetchOriginSongs(origin);
      // 重建只跟「队列来源/当前歌曲」有关，与播放请求序号无关：
      // 恢复预加载会自增 _playRequestSerial，不能因此丢弃补全结果。
      if (rebuildSerial != _queueRebuildSerial ||
          _queueOrigin != origin ||
          currentSong != song ||
          songs.isEmpty) {
        return;
      }
      final identity = _songIdentity(song);
      final rebuilt = List<Song>.of(songs);
      if (!rebuilt.any((item) => _songIdentity(item) == identity)) {
        rebuilt.add(song);
      }
      queue = mergeRebuiltQueue(
        originalQueue: originalQueue,
        currentQueue: queue,
        rebuilt: rebuilt,
        currentSong: song,
      );
      _resetQueueOrder();
      await _publishQueue();
    } catch (_) {
      // 重建失败保持已恢复的队列，用户重新点歌单也能恢复
    }
  }

  /// 按队列来源拉取完整歌曲列表（歌单 / 专辑 / 排行榜）。
  Future<List<Song>> _fetchOriginSongs(QueueOrigin origin) async {
    if (origin.isRank) {
      final page = await _api.rankSongs(origin.id, pageSize: 500);
      return page.songs;
    }
    return origin.isAlbum
        ? _api.albumSongs(origin.id, pageSize: 5000)
        : _api.playlistSongs(origin.id, fetchAll: true);
  }

  /// 在恢复队列后加载并准备播放当前歌曲（默认不自动播放，仅预加载）。
  ///
  /// [autoPlay] 为 true 时（“恢复上次播放列表”开机模式）加载完成后立即播放。
  Future<void> prepareRestoredSong({
    bool autoPlay = false,
    Song? expectedSong,
  }) {
    final song = expectedSong ?? currentSong;
    if (song == null ||
        (expectedSong != null && !identical(currentSong, expectedSong))) {
      return Future.value();
    }
    return _restoringSource ??= _prepareRestoredSong(song, autoPlay);
  }

  Future<void> _prepareRestoredSong(Song song, bool autoPlay) async {
    final intentSerial = _playbackIntentSerial;
    final requestSerial = _beginSourceChange(
      playbackIntent: autoPlay ? intentSerial : null,
    );
    debugPrint(
      '[Lce Music][playback] restore-request=$requestSerial begin '
      'autoPlay=$autoPlay',
    );
    climax = null;
    _netEaseTrialDuration = null;
    unawaited(_loadClimax(song));

    // 在加载前保存恢复的进度（loadSong 会重置 position 为 0）。
    // 优先用磁盘上待应用的进度，其次才是内存中的 position。
    final restoredPosition = _resumePosition ?? position;
    notifyListeners();

    try {
      String url;
      Duration? trialDuration;
      String actualLabel = '';
      final local = await downloadController?.localPathFor(song, audioQuality);
      if (requestSerial != _playRequestSerial) return;
      if (local != null) {
        url = local;
      } else if (song.source == SongSource.local) {
        url = song.id;
      } else {
        final (playUrl, _) = await _resolvePlayUrl(song);
        if (requestSerial != _playRequestSerial) return;
        if (playUrl.url.isEmpty) {
          if (song.source != SongSource.netease) return;
          throw StateError('网易云歌曲暂时没有可播放地址');
        }
        url = playUrl.url;
        trialDuration = playUrl.trialDuration;
        actualLabel = playUrl.actualQualityLabel;
        if (actualLabel.isEmpty) {
          actualLabel = playUrl.actualFormat?.toUpperCase() ?? '';
        }
      }

      // 恢复音源与用户主动点歌共用同一串行队列。覆盖安装后，
      // 此预加载可能与“播放全部”同时发生；旧恢复请求一旦失效，
      // 不得再覆盖用户新选择的音源或播放状态。
      await _serializeSourceChange(() async {
        if (requestSerial != _playRequestSerial) return;
        await _loadSongIntoHandler(
          song: song,
          url: url,
          queueSongs: queue,
          queueIndex: currentIndex,
        );
        if (requestSerial != _playRequestSerial) return;
        currentActualQualityLabel = actualLabel;
        if (local != null || song.source == SongSource.local) {
          qualityAdjustmentNote = null;
        }
        _netEaseTrialDuration = trialDuration;

        // 跳转到保存的进度
        if (restoredPosition > Duration.zero) {
          final resumePosition = _sourceResumePosition(restoredPosition);
          await _audioHandler.seek(resumePosition);
          if (requestSerial != _playRequestSerial) return;
          _setPositionBase(resumePosition, playing: false);
        }
        // 进度已应用到音频引擎，清掉待恢复标记，避免后续再次跳转
        _resumePosition = null;

        unawaited(loadLyrics(song));
        _startPositionSaving();
        await _setSwitchMuted(false);
        if (requestSerial != _playRequestSerial) return;
        if (autoPlay) {
          await _startPlayback(
            expectedIntent: intentSerial,
            expectedRequest: requestSerial,
          );
          if (requestSerial != _playRequestSerial) return;
          // 记录播放历史与本地播放统计（后台执行，不阻塞播放）
          unawaited(_historyService.record(song));
          unawaited(_statsService.recordPlay(song));
        }
      });
    } catch (e) {
      if (requestSerial == _playRequestSerial) {
        debugPrint('[Lce Music] Failed to prepare restored song: $e');
        _netEasePlaybackFailed = song.source == SongSource.netease;
      }
    } finally {
      _finishSourceChange(requestSerial);
    }
  }
}
