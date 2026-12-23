import 'dart:async';
import 'dart:convert';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:lce_music/controllers/auth_controller.dart';
import 'package:lce_music/controllers/download_controller.dart';
import 'package:lce_music/controllers/local_music_controller.dart';
import 'package:lce_music/controllers/player_controller.dart';
import 'package:lce_music/controllers/theme_controller.dart';
import 'package:lce_music/models/music_models.dart';
import 'package:lce_music/services/cache_service.dart';
import 'package:lce_music/services/music_api.dart';
import 'package:lce_music/services/music_audio_handler.dart';
import 'package:lce_music/ui/pages/home_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Session extends Fake implements AudioSession {
  final interruptions = StreamController<AudioInterruptionEvent>.broadcast();
  final noisy = StreamController<void>.broadcast();
  final devices = StreamController<Set<AudioDevice>>.broadcast();
  final focusChanges = <bool>[];
  bool focusGranted = true;

  @override
  Future<bool> setActive(
    bool active, {
    AVAudioSessionSetActiveOptions? avAudioSessionSetActiveOptions,
    AndroidAudioFocusGainType? androidAudioFocusGainType,
    AndroidAudioAttributes? androidAudioAttributes,
    bool? androidWillPauseWhenDucked,
    AudioSessionConfiguration fallbackConfiguration =
        const AudioSessionConfiguration.music(),
  }) async {
    focusChanges.add(active);
    return !active || focusGranted;
  }

  @override
  Stream<AudioInterruptionEvent> get interruptionEventStream =>
      interruptions.stream;
  @override
  Stream<void> get becomingNoisyEventStream => noisy.stream;
  @override
  Stream<Set<AudioDevice>> get devicesStream => devices.stream;
  @override
  Future<void> configure(AudioSessionConfiguration configuration) async {}
  @override
  Future<Set<AudioDevice>> getDevices({
    bool includeInputs = true,
    bool includeOutputs = true,
  }) async => {};

  void interrupt(
    bool begin, [
    AudioInterruptionType type = AudioInterruptionType.pause,
  ]) {
    interruptions.add(AudioInterruptionEvent(begin, type));
  }

  Future<void> close() async {
    await interruptions.close();
    await noisy.close();
    await devices.close();
  }
}

class _Player extends Fake implements AudioPlayer {
  final states = StreamController<PlayerState>.broadcast(sync: true);
  final processing = StreamController<ProcessingState>.broadcast(sync: true);
  bool _playing = false;
  double _volume = 1;
  ProcessingState _processingState = ProcessingState.ready;

  void complete() {
    setProcessingState(ProcessingState.completed);
  }

  void setProcessingState(ProcessingState state) {
    _processingState = state;
    processing.add(state);
  }

  @override
  double get volume => _volume;
  @override
  Future<void> setVolume(double value) async {
    _volume = value;
  }

  @override
  bool get playing => _playing;
  void setPlaying(bool value) {
    _playing = value;
    states.add(PlayerState(value, ProcessingState.ready));
  }

  @override
  Stream<PlayerState> get playerStateStream => states.stream;
  @override
  Stream<Duration> get positionStream => const Stream.empty();
  @override
  Stream<Duration?> get durationStream => const Stream.empty();
  @override
  Stream<ProcessingState> get processingStateStream => processing.stream;
  @override
  Stream<int?> get androidAudioSessionIdStream => const Stream.empty();
  @override
  Duration get position => Duration.zero;
  @override
  int? get androidAudioSessionId => null;
  @override
  ProcessingState get processingState => _processingState;
  @override
  Future<void> setSpeed(double speed) async {}
}

class _Handler extends Fake implements MusicAudioHandler {
  List<Song>? publishedQueue;
  int? publishedIndex;
  @override
  Future<void> setSongQueue({
    required List<Song> queueSongs,
    required int queueIndex,
    Song? currentSong,
  }) async {
    publishedQueue = queueSongs;
    publishedIndex = queueIndex;
  }

  @override
  final _Player audioPlayer = _Player();
  void Function()? _onPause;
  Future<void> Function()? _onPlay;
  late Future<void> Function() _onNext;
  late Future<void> Function() _onPrevious;
  int automaticPlays = 0;
  @override
  bool needsStartupSource = false;
  String? loadedUrl;
  Duration? lastSeek;
  Completer<void>? sourceLoad;
  Object? Function(Song)? loadError;
  Completer<void>? pendingSeek;
  Completer<void>? pendingPlay;
  @override
  Song? loadedSong;

  @override
  Future<void> loadSong({
    required Song song,
    required String url,
    required List<Song> queueSongs,
    required int queueIndex,
  }) async {
    await sourceLoad?.future;
    if (loadError?.call(song) case final error?) throw error;
    needsStartupSource = false;
    loadedSong = song;
    loadedUrl = url;
    audioPlayer.setProcessingState(ProcessingState.ready);
  }

  @override
  Future<void> seek(Duration position) async {
    await pendingSeek?.future;
    lastSeek = position;
    audioPlayer.setProcessingState(ProcessingState.ready);
  }

  @override
  void attachTransportControls({
    required Future<void> Function() onNext,
    required Future<void> Function() onPrevious,
    void Function()? onPause,
    Future<void> Function()? onPlay,
  }) {
    _onPause = onPause;
    _onPlay = onPlay;
    _onNext = onNext;
    _onPrevious = onPrevious;
  }

  @override
  Future<void> skipToNext() => _onNext();
  @override
  Future<void> skipToPrevious() => _onPrevious();

  @override
  void detachTransportControls() {}
  @override
  void setBluetoothLyricsTitleSync(bool enabled) {}
  @override
  void updateLyricMetadata({
    String? lyricText,
    String? translationText,
    String? romanizationText,
    String? fullLyricLrc,
  }) {}
  @override
  Future<void> pause({bool userInitiated = true}) async {
    if (userInitiated) _onPause?.call();
    audioPlayer.setPlaying(false);
  }

  @override
  Future<void> play({bool userInitiated = true}) async {
    if (userInitiated) {
      await _onPlay?.call();
      return;
    }
    automaticPlays++;
    audioPlayer.setPlaying(true);
    await pendingPlay?.future;
  }

  @override
  Future<void> close() async {
    await audioPlayer.states.close();
    await audioPlayer.processing.close();
  }
}

class _Downloads extends Fake implements DownloadController {
  final cached = <(AudioQuality, String)>[];

  @override
  Future<String?> localPathFor(Song song, AudioQuality quality) async => null;

  @override
  Future<void> cancelActivePlayCache() async {}

  @override
  Future<void> cacheForPlayback(
    Song song,
    AudioQuality quality,
    String url,
  ) async {
    cached.add((quality, url));
  }
}

class _LocalMusic extends Fake implements LocalMusicController {}

class _HomePlayer extends ChangeNotifier implements PlayerController {
  _HomePlayer({required this.autoPlayOnStartupEnabled});

  Song? requestedSong;
  List<Song>? requestedQueue;
  bool? requestedByUser;
  int playCount = 0;

  @override
  bool Function() beginStationRequest() {
    final previous = playCount;
    return () => previous == playCount;
  }

  @override
  Future<void> get settingsRestored async {}
  @override
  final bool autoPlayOnStartupEnabled;
  @override
  bool get canAutoPlayOnStartup => autoPlayOnStartupEnabled && playCount == 0;
  @override
  bool get isPlaying => false;
  @override
  bool get isPersonalFmActive => false;
  @override
  bool get isLoadingPersonalFm => false;
  @override
  Song? get currentSong => null;
  @override
  DownloadController? get downloadController => null;
  @override
  Future<int> getPlaybackHistoryCount() async => 0;

  @override
  Future<void> playSong(
    Song song, {
    List<Song>? queue,
    bool preservePersonalFmSession = false,
    QueueOrigin? origin,
    bool userInitiated = true,
  }) async {
    playCount++;
    requestedSong = song;
    requestedQueue = queue;
    requestedByUser = userInitiated;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Api extends Fake implements MusicApi {
  PlayUrl? netEaseUrl;
  final netEaseQualities = <AudioQuality>[];

  @override
  Future<PlayUrl> netEaseSongUrl(
    Song song, {
    required AudioQuality quality,
  }) async {
    netEaseQualities.add(quality);
    return netEaseUrl ??
        PlayUrl(url: 'https://example.test/audio.mp3', hash: song.hash);
  }

  Completer<List<Song>>? recommendations;
  Completer<PlayUrl>? url;
  Future<PlayUrl> Function(AudioQuality)? onSongUrl;
  Completer<DailyRecommend>? daily;
  Future<List<Song>> Function(FmStation)? onFmSongs;

  @override
  Future<DailyRecommend> dailyRecommend() => daily!.future;
  @override
  Future<List<PlaylistSummary>> recommendedPlaylists({
    int categoryId = 0,
    int page = 1,
  }) async => [];
  @override
  Future<List<AlbumShopItem>> albumShop({
    int page = 1,
    int pageSize = 30,
  }) async => [];
  @override
  Future<List<Song>> topSongs({int type = 21608, int page = 1}) async => [];
  @override
  Future<List<TopAlbumItem>> topAlbums({
    int page = 1,
    int pageSize = 30,
  }) async => [];
  @override
  Future<List<RecommendedSongCard>> recommendedSongCards() async => [];
  @override
  Future<List<Song>> fmSongs(
    FmStation station, {
    int offset = -1,
    int size = 20,
  }) async => onFmSongs?.call(station) ?? const <Song>[];
  @override
  Future<List<FmStation>> fmRecommendedStations() async => [];
  @override
  Future<List<FmClassGroup>> fmClassGroups() async => [];
  @override
  Future<Map<String, FmImage>> fmImages(List<String> fmids) async => {};

  @override
  Future<List<Song>> personalFm({
    String? hash,
    String? songId,
    int? playtime,
    bool isOverplay = false,
  }) => recommendations!.future;

  @override
  Future<PlayUrl> songUrl(
    Song song, {
    AudioQuality quality = AudioQuality.standard,
    bool hashOnly = false,
  }) => onSongUrl?.call(quality) ?? url!.future;

  @override
  Future<SongClimax?> songClimax(String hash) async => null;
  @override
  Future<List<LyricLine>> lyrics(Song song) async => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const mediaControls = MethodChannel('kgka_music_hl/media_controls');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _Session session;
  late _Handler handler;
  late PlayerController player;
  late _Api api;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    SharedPreferences.setMockInitialValues({});
    session = _Session();
    handler = _Handler();
    api = _Api();
    player = PlayerController(
      api,
      handler,
      audioSessionProvider: () async => session,
    );
    player.currentSong = const Song(
      id: '1',
      title: 'Test',
      artist: 'Artist',
      hash: 'HASH',
    );
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(mediaControls, null);
    await Future<void>.delayed(Duration.zero);
    player.dispose();
    await session.close();
    debugDefaultTargetPlatformOverride = null;
  });

  test('a call does not start a song that was already paused', () async {
    await Future<void>.delayed(Duration.zero);
    session.interrupt(true);
    await Future<void>.delayed(Duration.zero);
    session.interrupt(false);
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(handler.audioPlayer.playing, isFalse);
    expect(handler.automaticPlays, 0);
  });

  test('a playing song pauses for a call and resumes once', () async {
    await Future<void>.delayed(Duration.zero);
    handler.audioPlayer.setPlaying(true);
    session.interrupt(true);
    await Future<void>.delayed(Duration.zero);
    expect(handler.audioPlayer.playing, isFalse);
    session.interrupt(false);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(handler.audioPlayer.playing, isTrue);
    expect(handler.automaticPlays, 1);
    session.interrupt(false);
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(handler.automaticPlays, 1);
  });

  test('auto-resume disabled keeps interrupted playback paused', () async {
    await Future<void>.delayed(Duration.zero);
    player.autoResumeAfterInterruption = false;
    handler.audioPlayer.setPlaying(true);
    session.interrupt(true);
    await Future<void>.delayed(Duration.zero);
    session.interrupt(false);
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(handler.audioPlayer.playing, isFalse);
    expect(handler.automaticPlays, 0);
  });

  test(
    'Android playback can restart after permanent focus loss without a gain event',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await Future<void>.delayed(Duration.zero);
      handler.audioPlayer.setPlaying(true);
      session.interrupt(true, AudioInterruptionType.unknown);
      await Future<void>.delayed(Duration.zero);
      expect(handler.audioPlayer.playing, isFalse);

      await player.play();
      expect(handler.audioPlayer.playing, isTrue);
      expect(handler.automaticPlays, 1);
      expect(session.focusChanges, [true]);
    },
  );

  test('Android notification Play renews temporarily lost focus', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await Future<void>.delayed(Duration.zero);
    handler.audioPlayer.setPlaying(true);
    session.interrupt(true);
    await Future<void>.delayed(Duration.zero);
    expect(handler.audioPlayer.playing, isFalse);

    await handler.play();
    expect(handler.audioPlayer.playing, isTrue);
    expect(session.focusChanges, [false, true]);
  });

  test('Android playback retries a refused focus request', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    session.focusGranted = false;
    await player.play();
    expect(handler.audioPlayer.playing, isFalse);
    expect(session.focusChanges, [true, false]);

    session.focusGranted = true;
    await player.play();
    expect(handler.audioPlayer.playing, isTrue);
    expect(session.focusChanges, [true, false, true]);
  });

  test('后台媒体播放在恢复前台服务后重新申请音频焦点', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    player.setAppForeground(false);
    final methods = <String>[];
    messenger.setMockMethodCallHandler(mediaControls, (call) async {
      methods.add(call.method);
      expect(session.focusChanges, [true, false]);
      expect(handler.audioPlayer.playing, isFalse);
      session.focusGranted = true;
      return true;
    });
    handler.audioPlayer.setPlaying(true);
    await handler.pause();
    session.focusGranted = false;

    await handler.play();

    expect(methods, ['restorePlaybackForeground']);
    expect(session.focusChanges, [true, false, true]);
    expect(handler.automaticPlays, 1);
    expect(handler.audioPlayer.playing, isTrue);
  });

  test('后台媒体播放重试仍被拒绝时保留暂停并提示用户', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    player.setAppForeground(false);
    session.focusGranted = false;
    final methods = <String>[];
    messenger.setMockMethodCallHandler(mediaControls, (call) async {
      methods.add(call.method);
      return call.method == 'restorePlaybackForeground' ? true : null;
    });

    await handler.play();

    expect(methods, ['restorePlaybackForeground', 'showFeedback']);
    expect(session.focusChanges, [true, false, true, false]);
    expect(handler.audioPlayer.playing, isFalse);
    expect(handler.automaticPlays, 0);
  });

  test('恢复前台服务时点暂停会撤销本次后台播放请求', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    player.setAppForeground(false);
    session.focusGranted = false;
    final restoreStarted = Completer<void>();
    final restoreResult = Completer<bool>();
    messenger.setMockMethodCallHandler(mediaControls, (call) async {
      expect(call.method, 'restorePlaybackForeground');
      restoreStarted.complete();
      return restoreResult.future;
    });

    final play = handler.play();
    await restoreStarted.future.timeout(const Duration(seconds: 1));
    await handler.pause();
    session.focusGranted = true;
    restoreResult.complete(true);
    await play;

    expect(session.focusChanges, [true, false]);
    expect(handler.audioPlayer.playing, isFalse);
    expect(handler.automaticPlays, 0);
  });

  test('蓝牙通话通道切换不触发媒体设备断开暂停', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await player.play();
    final phone = AudioDevice(
      id: 'phone',
      name: 'Phone',
      isInput: true,
      isOutput: true,
      // ignore: experimental_member_use
      type: AudioDeviceType.bluetoothSco,
    );
    session.devices.add({phone});
    await Future<void>.delayed(Duration.zero);
    session.devices.add({});
    await Future<void>.delayed(Duration.zero);
    expect(handler.audioPlayer.playing, isTrue);
  });

  test(
    'Android mixing releases focus and still pauses when headphones disconnect',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await player.play();
      await player.setAudioInterruptionEnabled(false);
      expect(session.focusChanges, [true, false]);
      await handler.pause();
      await handler.play();
      expect(session.focusChanges, [true, false]);

      session.interrupt(true, AudioInterruptionType.unknown);
      await Future<void>.delayed(Duration.zero);
      expect(handler.audioPlayer.playing, isTrue);

      final headphones = AudioDevice(
        id: 'headphones',
        name: 'Headphones',
        isInput: false,
        isOutput: true,
        // ignore: experimental_member_use
        type: AudioDeviceType.wiredHeadphones,
      );
      session.devices.add({headphones});
      await Future<void>.delayed(Duration.zero);
      session.devices.add({});
      await Future<void>.delayed(Duration.zero);
      expect(handler.audioPlayer.playing, isFalse);

      await player.play();
      await player.setAudioInterruptionEnabled(true);
      expect(handler.audioPlayer.playing, isTrue);
      expect(session.focusChanges, [true, false, true]);
    },
  );

  test(
    'disconnect during a call prevents resuming through the speaker',
    () async {
      await Future<void>.delayed(Duration.zero);
      handler.audioPlayer.setPlaying(true);
      session.interrupt(true);
      await Future<void>.delayed(Duration.zero);
      session.noisy.add(null);
      await Future<void>.delayed(Duration.zero);
      session.interrupt(false);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(handler.audioPlayer.playing, isFalse);
      expect(handler.automaticPlays, 0);
    },
  );

  test('disconnect during ducking stays paused after focus returns', () async {
    await Future<void>.delayed(Duration.zero);
    handler.audioPlayer.setPlaying(true);
    session.interrupt(true, AudioInterruptionType.duck);
    await Future<void>.delayed(Duration.zero);
    expect(handler.audioPlayer.playing, isTrue);
    session.noisy.add(null);
    await Future<void>.delayed(Duration.zero);
    session.interrupt(false, AudioInterruptionType.duck);
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(handler.audioPlayer.playing, isFalse);
    expect(handler.automaticPlays, 0);
  });

  test('notification pause cancels an already scheduled resume', () async {
    await Future<void>.delayed(Duration.zero);
    handler.audioPlayer.setPlaying(true);
    session.interrupt(true);
    await Future<void>.delayed(Duration.zero);
    session.interrupt(false);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await handler.pause();
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(handler.audioPlayer.playing, isFalse);
    expect(handler.automaticPlays, 0);
  });

  test('notification pause during a call clears resume intent', () async {
    await Future<void>.delayed(Duration.zero);
    handler.audioPlayer.setPlaying(true);
    session.interrupt(true);
    await Future<void>.delayed(Duration.zero);
    await handler.pause();
    session.interrupt(false);
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(handler.audioPlayer.playing, isFalse);
    expect(handler.automaticPlays, 0);
  });

  test(
    'explicit playback after disconnect permits later call recovery',
    () async {
      await Future<void>.delayed(Duration.zero);
      handler.audioPlayer.setPlaying(true);
      session.noisy.add(null);
      await Future<void>.delayed(Duration.zero);
      await handler.play();
      session.interrupt(true);
      await Future<void>.delayed(Duration.zero);
      session.interrupt(false);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(handler.audioPlayer.playing, isTrue);
      expect(handler.automaticPlays, 2);
    },
  );

  test('legacy disconnect behavior also preserves an existing pause', () async {
    await Future<void>.delayed(Duration.zero);
    player.autoPauseOnDeviceDisconnect = false;
    session.noisy.add(null);
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(handler.audioPlayer.playing, isFalse);
    expect(handler.automaticPlays, 0);
  });

  test(
    'legacy disconnect pauses and resumes an actively playing song',
    () async {
      await Future<void>.delayed(Duration.zero);
      player.autoPauseOnDeviceDisconnect = false;
      handler.audioPlayer.setPlaying(true);
      session.noisy.add(null);
      await Future<void>.delayed(Duration.zero);
      expect(handler.audioPlayer.playing, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(handler.audioPlayer.playing, isTrue);
      expect(handler.automaticPlays, 1);
    },
  );

  test(
    'block interruption keeps audio playing but disconnect still stops it',
    () async {
      await Future<void>.delayed(Duration.zero);
      player.audioInterruptionEnabled = false;
      handler.audioPlayer.setPlaying(true);
      session.interrupt(true);
      await Future<void>.delayed(Duration.zero);
      expect(handler.audioPlayer.playing, isTrue);
      session.noisy.add(null);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      session.interrupt(false);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(handler.audioPlayer.playing, isFalse);
      expect(handler.automaticPlays, 0);
    },
  );

  test(
    'controller pause while a call has already paused cancels recovery',
    () async {
      await Future<void>.delayed(Duration.zero);
      handler.audioPlayer.setPlaying(true);
      session.interrupt(true);
      await Future<void>.delayed(Duration.zero);
      await player.pause();
      session.interrupt(false);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(handler.audioPlayer.playing, isFalse);
      expect(handler.automaticPlays, 0);
    },
  );

  test('duck lowers volume and restores the exact previous level', () async {
    await Future<void>.delayed(Duration.zero);
    await handler.audioPlayer.setVolume(.8);
    handler.audioPlayer.setPlaying(true);
    session.interrupt(true, AudioInterruptionType.duck);
    await Future<void>.delayed(Duration.zero);
    expect(handler.audioPlayer.volume, .4);
    session.interrupt(false, AudioInterruptionType.duck);
    await Future<void>.delayed(Duration.zero);
    expect(handler.audioPlayer.volume, .8);
    expect(handler.automaticPlays, 0);
  });

  test('duck end does not overwrite a volume changed by the user', () async {
    await Future<void>.delayed(Duration.zero);
    session.interrupt(true, AudioInterruptionType.duck);
    await Future<void>.delayed(Duration.zero);
    await handler.audioPlayer.setVolume(.3);
    session.interrupt(false, AudioInterruptionType.duck);
    await Future<void>.delayed(Duration.zero);
    expect(handler.audioPlayer.volume, .3);
  });

  test(
    'unknown interruption end does not grant permission to resume',
    () async {
      await Future<void>.delayed(Duration.zero);
      handler.audioPlayer.setPlaying(true);
      session.interrupt(true, AudioInterruptionType.unknown);
      await Future<void>.delayed(Duration.zero);
      session.interrupt(false, AudioInterruptionType.unknown);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(handler.audioPlayer.playing, isFalse);
      expect(handler.automaticPlays, 0);
    },
  );

  const localA = Song(
    id: 'a',
    title: 'A',
    artist: 'Artist',
    hash: 'LOCAL_A',
    source: SongSource.netease,
  );
  const localB = Song(
    id: 'b',
    title: 'B',
    artist: 'Artist',
    hash: 'LOCAL_B',
    source: SongSource.netease,
  );

  const localC = Song(
    id: 'c',
    title: 'C',
    artist: 'Artist',
    hash: 'LOCAL_C',
    source: SongSource.netease,
  );

  group('自动切歌容错', () {
    const bad1 = Song(id: '1', title: '失效一', artist: '歌手', hash: 'K1');
    const bad2 = Song(id: '2', title: '失效二', artist: '歌手', hash: 'K2');
    const bad3 = Song(id: '3', title: '失效三', artist: '歌手', hash: 'K3');
    var attempts = 0;

    setUp(() async {
      await player.settingsRestored;
      attempts = 0;
      api.onSongUrl = (_) async {
        attempts++;
        return const PlayUrl(url: '', hash: 'unavailable');
      };
    });

    Future<void> finishTrack() async {
      handler.audioPlayer.complete();
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }

    test('空地址和解码失败连续跳过，恢复成功后下一次计数归零', () async {
      final queue = [localA, bad1, localB, localC, bad2, bad3];
      handler.loadError = (song) =>
          song == localB ? PlayerException(7, 'decode error', null) : null;
      await player.playSong(localA, queue: queue);
      await finishTrack();
      expect(player.queue, same(queue));
      expect(player.currentSong, same(localC));
      expect(handler.loadedSong, same(localC));
      expect(handler.audioPlayer.playing, isTrue);
      expect(player.errorMessage, isNull);
      expect(player.playbackFeedback?.message, contains('跳过 2 首'));
      expect(player.playbackFeedback?.details, contains('没有可播放地址'));
      expect(player.playbackFeedback?.details, contains('(7) decode error'));
      await finishTrack();
      expect(player.currentSong, same(localA));
      expect(handler.automaticPlays, 3);
      expect(attempts, 3);
    });

    test('连续三首失败后暂停，不再自动请求，再点播放重试失败歌曲', () async {
      await player.playSong(localA, queue: [localA, bad1, bad2, bad3, localC]);
      await finishTrack();
      expect(attempts, 3);
      expect(player.currentSong, same(bad3));
      expect(handler.audioPlayer.playing, isFalse);
      expect(player.errorMessage, contains('连续 3 首'));
      expect(player.playbackFeedback?.details, contains('失效三'));
      api.onSongUrl = (_) async =>
          const PlayUrl(url: 'https://example.test/retry', hash: 'K3');
      await player.togglePlay();
      expect(handler.loadedSong, same(bad3));
      expect(player.playbackFeedback, isNull);
    });

    test('短队列不绕回刚播放的歌曲，单曲循环不尝试下一首', () async {
      await player.playSong(localA, queue: [localA, bad1]);
      player.playbackMode = PlaybackMode.singleLoop;
      await finishTrack();
      expect(attempts, 0);
      expect(player.currentSong, same(localA));
      player.playbackMode = PlaybackMode.playlistLoop;
      await finishTrack();
      expect(attempts, 1);
      expect(handler.audioPlayer.playing, isFalse);
      expect(player.errorMessage, contains('停止'));
    });

    test('随机播放全部不可用时有限停止', () async {
      await player.playSong(localA, queue: [localA, bad1, bad2, bad3]);
      player.cyclePlaybackMode();
      await finishTrack();
      expect(attempts, 3);
      expect(handler.audioPlayer.playing, isFalse);
    });

    test('手动点歌和手动切歌失败保留原曲、中文提示和异常', () async {
      api.onSongUrl = (_) async => throw TimeoutException('request failed');
      await player.playSong(localA, queue: [localA, bad1, localB]);
      await player.next();
      expect(player.currentSong, same(bad1));
      expect(player.errorMessage, contains('连接超时'));
      expect(player.playbackFeedback?.details, contains('request failed'));
      await player.playSong(bad1);
      expect(player.currentSong, same(bad1));
      expect(handler.automaticPlays, 1);
    });

    test('无法获得音频焦点时停在当前曲，不消耗后续队列', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await player.playSong(localA, queue: [localA, localB, localC]);
      session.focusGranted = false;
      await finishTrack();
      expect(handler.audioPlayer.playing, isFalse);
      expect(player.currentSong, same(localB));
      expect(player.errorMessage, contains('音频被占用'));
      expect(player.playbackFeedback?.details, contains('音频焦点'));
      final lookups = api.netEaseQualities.length;
      session.focusGranted = true;
      await player.play();
      expect(handler.audioPlayer.playing, isTrue);
      expect(api.netEaseQualities, hasLength(lookups));
    });

    test('自动取址期间用户暂停，不得再换歌或起播', () async {
      final pending = Completer<PlayUrl>();
      api.onSongUrl = (_) => pending.future;
      await player.playSong(localA, queue: [localA, bad1, localB]);
      await finishTrack();
      await player.pause();
      pending.completeError(StateError('迟到的错误'));
      await Future<void>.delayed(Duration.zero);
      expect(player.currentSong, same(bad1));
      expect(handler.audioPlayer.playing, isFalse);
      expect(player.playbackFeedback, isNull);
    });

    test('自动取址期间手动点歌，旧请求失败不能覆盖新队列', () async {
      final pending = Completer<PlayUrl>();
      api.onSongUrl = (_) => pending.future;
      await player.playSong(localA, queue: [localA, bad1, localB]);
      await finishTrack();
      await player.playSong(localC, queue: [localC]);
      pending.completeError(StateError('旧请求失效'));
      await Future<void>.delayed(Duration.zero);
      expect(player.currentSong, same(localC));
      expect(player.playbackFeedback, isNull);
      expect(handler.automaticPlays, 2);
    });

    test('私人 FM 新批次首歌不可用，跳到同批次下一首', () async {
      await player.startPersonalFm(initialSongs: [localA]);
      api.recommendations = Completer<List<Song>>()..complete([bad1, localC]);
      await finishTrack();
      expect(player.currentSong, same(localC));
      expect(player.isPersonalFmActive, isTrue);
      expect(handler.automaticPlays, 2);
    });
  });

  test('下一首播放将前面的歌曲移到当前歌曲之后，不重复插入', () async {
    await player.settingsRestored;
    player.queue = [localA, localB, localC];
    player.currentSong = localB;
    expect(await player.addToQueue(localA), isTrue);
    expect(player.queue, [localB, localA, localC]);
    expect(await player.addToQueue(localB), isFalse);
    await player.next();
    expect(player.currentSong, same(localA));
  });

  test('移动和删除仅同步媒体队列，清空不重播且重启后不再补回来源歌单', () async {
    await player.settingsRestored;
    await player.playSong(
      localB,
      queue: [localA, localB, localC],
      origin: const QueueOrigin.playlist(id: 'P', title: '测试歌单'),
    );
    await player.pause();
    final lookups = api.netEaseQualities.length;
    await player.moveQueueSong(0, 2);
    expect(player.queue, [localB, localC, localA]);
    expect(handler.publishedIndex, 0);
    await player.removeQueueSong(0);
    expect(player.queue, hasLength(3));
    await player.removeQueueSong(2);
    expect(player.queueOrigin?.title, '测试歌单');
    expect(handler.publishedQueue, [localB, localC]);
    await player.clearQueueKeepingCurrent();
    expect(handler.publishedQueue, [localB]);
    expect(handler.publishedIndex, 0);
    expect(player.currentSong, same(localB));
    expect(player.queueOrigin, isNull);
    expect(handler.audioPlayer.playing, isFalse);
    expect(api.netEaseQualities, hasLength(lookups));
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final prefs = await SharedPreferences.getInstance();
    final saved =
        jsonDecode(prefs.getString('playback.state_snapshot')!) as Map;
    expect(saved['origin'], isNull);
    expect(saved['queue'], hasLength(1));
  });

  test('随机插队可撤销，编辑后不能用旧提示还原，删除后不会再抽到已移除的歌', () async {
    await player.settingsRestored;
    player.queue = [localA, localB, localC];
    player.currentSong = localB;
    player.cyclePlaybackMode();
    await player.addToQueue(localA);
    expect(player.isQueuedNext(localA), isTrue);
    expect(await player.undoQueueNext(player.queue), isTrue);
    expect(player.queue, [localA, localB, localC]);
    expect(player.isQueuedNext(localA), isFalse);
    await player.addToQueue(localA);
    final expected = player.queue;
    await player.moveQueueSong(2, 0);
    expect(await player.undoQueueNext(expected), isFalse);
    await player.next();
    expect(player.currentSong, same(localA));
    expect(player.isQueuedNext(localA), isFalse);
    await player.removeQueueSong(0);
    await player.previous();
    expect(player.currentSong, same(localB));
    await player.next();
    expect(player.currentSong, same(localA));
  });

  test('插队后切换随机模式并后台补齐，仍优先播放指定歌曲', () async {
    await player.settingsRestored;
    player.queue = [localA, localB];
    player.currentSong = localA;
    await player.addToQueue(localB);
    player.cyclePlaybackMode();
    final refreshedB = Song(
      id: localB.id,
      hash: localB.hash,
      title: localB.title,
      artist: localB.artist,
      source: localB.source,
    );
    expect(
      await player.replaceQueueIfMatches(
        expectedQueue: [localA, localB],
        newQueue: [localA, localC, refreshedB],
      ),
      isTrue,
    );
    expect(player.queue, [localA, refreshedB, localC]);
    expect(player.isQueuedNext(refreshedB), isTrue);
    await player.next();
    expect(player.currentSong, same(refreshedB));
  });

  test('随机播放优先播放指定的下一首，并能返回原曲', () async {
    await player.settingsRestored;
    player.queue = [localA, localB, localC];
    player.currentSong = localB;
    player.cyclePlaybackMode();
    expect(player.playbackMode, PlaybackMode.shuffle);
    await player.addToQueue(localA);
    await player.next();
    expect(player.currentSong, same(localA));
    await player.previous();
    expect(player.currentSong, same(localB));
    await player.next();
    await player.next();
    expect(player.currentSong, same(localC));
  });

  testWidgets('智能音质降级按成功档位缓存，不修改用户偏好', (tester) async {
    final downloads = _Downloads();
    final audio = _Handler();
    final controller = PlayerController(
      api,
      audio,
      audioSessionProvider: () async => session,
    );
    try {
      await controller.settingsRestored;
      controller.downloadController = downloads;
      controller.audioQuality = AudioQuality.lossless;
      controller.smartQualityEnabled = true;
      final qualities = <AudioQuality>[];
      api.onSongUrl = (quality) async {
        qualities.add(quality);
        return PlayUrl(
          url: quality == AudioQuality.lossless
              ? ''
              : 'https://example.test/high',
          hash: 'HASH',
        );
      };
      await controller.playSong(player.currentSong!);
      await tester.pump(const Duration(seconds: 16));
      expect(qualities, [AudioQuality.lossless, AudioQuality.high]);
      expect(downloads.cached, [
        (AudioQuality.high, 'https://example.test/high'),
      ]);
      expect(controller.audioQuality, AudioQuality.lossless);
    } finally {
      controller.dispose();
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test('智能音质逐级降级，每个档位最多请求一次', () async {
    await player.settingsRestored;
    player.audioQuality = AudioQuality.lossless;
    player.smartQualityEnabled = true;
    final qualities = <AudioQuality>[];
    api.onSongUrl = (quality) async {
      qualities.add(quality);
      if (quality == AudioQuality.lossless) throw StateError('无损暂不可用');
      return PlayUrl(
        url: quality == AudioQuality.high
            ? ''
            : 'https://example.test/standard',
        hash: 'HASH',
      );
    };
    await player.playSong(player.currentSong!);
    expect(qualities, [
      AudioQuality.lossless,
      AudioQuality.high,
      AudioQuality.standard,
    ]);
    expect(handler.loadedUrl, 'https://example.test/standard');
  });

  test('关闭智能音质或手动切换时不自动降低档位', () async {
    await player.settingsRestored;
    player.audioQuality = AudioQuality.lossless;
    final qualities = <AudioQuality>[];
    api.onSongUrl = (quality) async {
      qualities.add(quality);
      return const PlayUrl(url: '', hash: 'HASH');
    };
    await player.playSong(player.currentSong!);
    expect(qualities, [AudioQuality.lossless]);
    player.smartQualityEnabled = true;
    await player.setAudioQuality(AudioQuality.high, reloadCurrent: true);
    expect(qualities, [AudioQuality.lossless, AudioQuality.high]);
    expect(handler.loadedUrl, isNull);
  });

  test('网易云播放和切换音质共用网关并刷新试听时长', () async {
    api.netEaseUrl = const PlayUrl(
      url: 'https://example.test/trial.mp3',
      hash: 'LOCAL_A',
      trialDuration: Duration(seconds: 30),
    );
    await player.playSong(localA);
    expect(handler.loadedUrl, 'https://example.test/trial.mp3');
    expect(player.netEaseTrialDuration, const Duration(seconds: 30));

    api.netEaseUrl = const PlayUrl(
      url: 'https://example.test/full.flac',
      hash: 'LOCAL_A',
    );
    await player.setAudioQuality(AudioQuality.lossless, reloadCurrent: true);
    expect(api.netEaseQualities, [AudioQuality.standard, AudioQuality.lossless]);
    expect(handler.loadedUrl, 'https://example.test/full.flac');
    expect(player.netEaseTrialDuration, isNull);
    expect(player.netEasePlaybackFailed, isFalse);

    await player.seek(const Duration(seconds: 90));
    api.netEaseUrl = const PlayUrl(
      url: 'https://example.test/trial.mp3',
      hash: 'LOCAL_A',
      trialDuration: Duration(seconds: 30),
    );
    await player.setAudioQuality(AudioQuality.high, reloadCurrent: true);
    expect(handler.lastSeek, Duration.zero);
  });

  test('网易云取址失败后重新播放不使用上一首音源', () async {
    await player.playSong(localB);
    api.netEaseUrl = const PlayUrl(url: '', hash: 'LOCAL_A');
    await player.playSong(localA);
    expect(player.netEasePlaybackFailed, isTrue);
    expect(handler.loadedSong, same(localB));

    api.netEaseUrl = const PlayUrl(
      url: 'https://example.test/retry.mp3',
      hash: 'LOCAL_A',
    );
    await player.togglePlay();
    expect(handler.loadedSong, same(localA));
    expect(handler.loadedUrl, 'https://example.test/retry.mp3');
    expect(player.netEasePlaybackFailed, isFalse);
  });

  test(
    'a newer cutover restores the volume muted by an older request',
    () async {
      await player.playSong(localA, queue: [localA, localB, localC]);
      await handler.audioPlayer.setVolume(.8);
      handler.sourceLoad = Completer<void>();
      final first = player.next();
      await Future<void>.delayed(Duration.zero);
      expect(handler.audioPlayer.volume, 0);

      // The outgoing song ends before the latest selection takes over.
      handler.audioPlayer.complete();
      final second = player.next();
      handler.sourceLoad!.complete();
      await Future.wait([first, second]);
      expect(handler.loadedSong, same(localC));
      expect(handler.audioPlayer.volume, .8);
    },
  );

  test(
    'switch mute and interruption ducking restore the base volume',
    () async {
      await player.playSong(localA, queue: [localA, localB]);
      await handler.audioPlayer.setVolume(.8);
      handler.sourceLoad = Completer<void>();
      final switching = player.next();
      await Future<void>.delayed(Duration.zero);
      expect(handler.audioPlayer.volume, 0);

      session.interrupt(true, AudioInterruptionType.duck);
      await Future<void>.delayed(Duration.zero);
      handler.sourceLoad!.complete();
      await switching;
      expect(handler.audioPlayer.volume, .4);

      session.interrupt(false, AudioInterruptionType.duck);
      await Future<void>.delayed(Duration.zero);
      expect(handler.audioPlayer.volume, .8);
    },
  );

  test(
    'permanent interruption restores ducked volume without a gain event',
    () async {
      await player.playSong(localA);
      await handler.audioPlayer.setVolume(.8);
      session.interrupt(true, AudioInterruptionType.duck);
      await Future<void>.delayed(Duration.zero);
      expect(handler.audioPlayer.volume, .4);

      session.interrupt(true, AudioInterruptionType.unknown);
      await Future<void>.delayed(Duration.zero);
      expect(handler.audioPlayer.playing, isFalse);
      expect(handler.audioPlayer.volume, .8);
    },
  );

  test(
    'consecutive completions advance after the previous start finishes',
    () async {
      await player.playSong(localA, queue: [localA, localB, localC]);
      final starting = Completer<void>();
      handler.pendingPlay = starting;
      handler.audioPlayer.complete();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(handler.loadedSong, same(localB));
      handler.audioPlayer.complete();

      handler.pendingPlay = null;
      starting.complete();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(handler.loadedSong, same(localC));
      expect(handler.automaticPlays, 3);
    },
  );

  Future<_HomePlayer> showHome(
    WidgetTester tester, {
    bool autoPlay = false,
  }) async {
    debugDefaultTargetPlatformOverride = null;
    final homePlayer = _HomePlayer(autoPlayOnStartupEnabled: autoPlay);
    api.daily = Completer<DailyRecommend>();
    // 虚拟时钟下不等待真实磁盘，使用内存偏好读取首页缓存。
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => null,
    );
    final cache = CacheService();
    final auth = AuthController(api, cache)..isRestoring = false;
    final theme = ThemeController();
    addTearDown(auth.dispose);
    addTearDown(theme.dispose);
    addTearDown(homePlayer.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomePage(
            api: api,
            auth: auth,
            player: homePlayer,
            cache: cache,
            theme: theme,
            downloads: _Downloads(),
            localMusic: _LocalMusic(),
          ),
        ),
      ),
    );

    api.daily!.complete(const DailyRecommend(title: '每日推荐', songs: [localA]));
    await tester.pump();
    return homePlayer;
  }

  testWidgets('home startup recommendation is marked as automatic', (
    tester,
  ) async {
    final startupPlayer = await showHome(tester, autoPlay: true);
    // Run the real homepage's post-frame callback and Windows startup delay.
    await tester.pump(const Duration(milliseconds: 350));
    expect(startupPlayer.requestedSong, same(localA));
    expect(startupPlayer.requestedQueue, [localA]);
    expect(startupPlayer.requestedByUser, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  });

  test('电台请求仅最新一次有效，后续点歌和通知暂停会取消待播请求', () async {
    final first = player.beginStationRequest();
    final second = player.beginStationRequest();
    expect(first(), isFalse);
    expect(second(), isTrue);
    await player.playSong(localC, queue: [localC]);
    expect(second(), isFalse);
    final third = player.beginStationRequest();
    expect(third(), isTrue);
    await handler.pause();
    expect(third(), isFalse);
  });

  group('首页短视频热歌', () {
    final card = find.text('短视频热歌');
    late List<Completer<List<Song>>> requests;

    setUp(() {
      requests = [];
      api.onFmSongs = (station) {
        expect(station.id, '1048');
        final request = Completer<List<Song>>();
        requests.add(request);
        return request.future;
      };
    });

    Future<_HomePlayer> showPreview(WidgetTester tester) async {
      final homePlayer = await showHome(tester);
      requests.single.complete([localA]);
      await tester.pumpAndSettle();
      // 单独运行时，首页首次恢复播放设置会启动两秒超时计时器。
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Artist · A'), findsOneWidget);
      expect(homePlayer.playCount, 0);
      return homePlayer;
    }

    testWidgets('下拉刷新只换预览，不主动播放', (tester) async {
      final homePlayer = await showPreview(tester);
      final refresh = tester.widget<RefreshIndicator>(
        find.byType(RefreshIndicator),
      );
      final refreshing = refresh.onRefresh();
      expect(requests, hasLength(2));
      requests.last.complete([localB, localC]);
      await tester.pumpAndSettle();
      await refreshing;
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Artist · B'), findsOneWidget);
      expect(homePlayer.playCount, 0);
    });

    testWidgets('每次点击重新取歌并播放新队列，加载中连点只请求一次', (tester) async {
      final homePlayer = await showPreview(tester);
      await tester.tap(card);
      await tester.pump();
      await tester.tap(card);
      expect(requests, hasLength(2));
      expect(homePlayer.playCount, 0);

      requests.last.complete([localB, localC]);
      await tester.pumpAndSettle();
      expect(find.text('Artist · B'), findsOneWidget);
      expect(homePlayer.requestedSong, same(localB));
      expect(homePlayer.requestedQueue, [localB, localC]);
      expect(homePlayer.requestedByUser, isTrue);

      await tester.tap(card);
      expect(requests, hasLength(3));
      requests.last.complete([localC, localA]);
      await tester.pumpAndSettle();
      expect(find.text('Artist · C'), findsOneWidget);
      expect(homePlayer.requestedSong, same(localC));
      expect(homePlayer.requestedQueue, [localC, localA]);
      expect(homePlayer.playCount, 2);
    });

    testWidgets('等待短视频热歌时手动点歌，迟到的电台结果不抢播', (tester) async {
      final homePlayer = await showPreview(tester);
      await tester.tap(card);
      await tester.pump();
      await homePlayer.playSong(localC, queue: [localC]);
      requests.last.complete([localB, localA]);
      await tester.pumpAndSettle();
      expect(homePlayer.playCount, 1);
      expect(homePlayer.requestedSong, same(localC));
      expect(homePlayer.requestedQueue, [localC]);

      await tester.tap(card);
      requests.last.complete([localA, localB]);
      await tester.pumpAndSettle();
      expect(homePlayer.requestedSong, same(localA));
      expect(homePlayer.requestedQueue, [localA, localB]);
    });

    testWidgets('空列表和请求失败保留预览及播放队列，允许再次点击', (tester) async {
      final homePlayer = await showPreview(tester);
      await tester.tap(card);
      requests.last.complete([localB, localC]);
      await tester.pumpAndSettle();

      await tester.tap(card);
      requests.last.complete([]);
      await tester.pumpAndSettle();
      await tester.tap(card);
      requests.last.completeError(StateError('电台请求失败'));
      await tester.pumpAndSettle();
      expect(find.text('Artist · B'), findsOneWidget);
      expect(homePlayer.requestedQueue, [localB, localC]);
      expect(homePlayer.playCount, 1);

      await tester.tap(card);
      requests.last.complete([localC]);
      await tester.pumpAndSettle();
      expect(homePlayer.requestedSong, same(localC));
      expect(homePlayer.playCount, 2);
    });
  });

  test('automatic song request after disconnect stays paused', () async {
    await Future<void>.delayed(Duration.zero);
    session.noisy.add(null);
    await Future<void>.delayed(Duration.zero);
    await player.playSong(localA, userInitiated: false);
    expect(player.currentSong, same(localA));
    expect(player.errorMessage, isNull);
    expect(handler.audioPlayer.playing, isFalse);
    expect(handler.automaticPlays, 0);

    await player.playSong(localA);
    expect(handler.audioPlayer.playing, isTrue);
  });

  test('natural completion delay cannot unlock a later disconnect', () async {
    await Future<void>.delayed(Duration.zero);
    await player.playSong(localA, queue: [localA, localB]);
    final baselinePlays = handler.automaticPlays;
    handler.audioPlayer.complete();
    session.noisy.add(null);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(handler.audioPlayer.playing, isFalse);
    expect(handler.automaticPlays, baselinePlays);
    await player.playSong(localB);
    expect(
      handler.audioPlayer.playing,
      isTrue,
      reason: 'a later explicit request may unlock playback',
    );
  });

  test(
    'FM recommendation response cannot unlock a disconnect during the request',
    () async {
      await Future<void>.delayed(Duration.zero);
      await player.startPersonalFm(initialSongs: [localA]);
      final baselinePlays = handler.automaticPlays;
      api.recommendations = Completer<List<Song>>();
      handler.audioPlayer.complete();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      session.noisy.add(null);
      await Future<void>.delayed(Duration.zero);
      api.recommendations!.complete([localB]);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(handler.audioPlayer.playing, isFalse);
      expect(handler.automaticPlays, baselinePlays);
    },
  );

  test(
    'single-loop seek cannot unlock a disconnect while it is pending',
    () async {
      await Future<void>.delayed(Duration.zero);
      await player.playSong(localA);
      final baselinePlays = handler.automaticPlays;
      player.playbackMode = PlaybackMode.singleLoop;
      handler.pendingSeek = Completer<void>();
      handler.audioPlayer.complete();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      session.noisy.add(null);
      await Future<void>.delayed(Duration.zero);
      handler.pendingSeek!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(handler.audioPlayer.playing, isFalse);
      expect(handler.automaticPlays, baselinePlays);
    },
  );

  test(
    'source load completion does not grant a new manual play intent',
    () async {
      await Future<void>.delayed(Duration.zero);
      handler.sourceLoad = Completer<void>();
      final pending = player.playSong(localA);
      await Future<void>.delayed(Duration.zero);
      session.noisy.add(null);
      await Future<void>.delayed(Duration.zero);
      handler.sourceLoad!.complete();
      await pending;
      expect(handler.audioPlayer.playing, isFalse);
      expect(handler.automaticPlays, 0);
    },
  );

  group('启动通知卡片', () {
    setUp(() async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await player.settingsRestored;
      player.queue = [player.currentSong!, localB];
      handler.needsStartupSource = true;
    });

    test('预加载时连续点击播放只取址一次，恢复进度后只播放一次', () async {
      var requests = 0;
      api.onSongUrl = (_) async {
        requests++;
        return const PlayUrl(url: 'https://example.test/song', hash: 'HASH');
      };
      player.position = const Duration(seconds: 12);
      handler.pendingSeek = Completer<void>();
      final restore = player.prepareRestoredSong();
      final play = handler.play();
      await Future<void>.delayed(Duration.zero);
      expect(handler.needsStartupSource, isFalse);
      final again = handler.play();
      expect(handler.automaticPlays, 0);
      handler.pendingSeek!.complete();
      await Future.wait([restore, play, again]);
      expect(requests, 1);
      expect(handler.lastSeek, const Duration(seconds: 12));
      expect(handler.automaticPlays, 1);
    });

    test('预加载失败后重试当前曲，保留原队列', () async {
      final queue = player.queue;
      var requests = 0;
      api.onSongUrl = (_) async {
        requests++;
        return PlayUrl(
          url: requests == 1 ? '' : 'https://example.test/retry',
          hash: 'HASH',
        );
      };
      final restore = player.prepareRestoredSong();
      await handler.play();
      await restore;
      expect(requests, 2);
      expect(handler.loadedUrl, 'https://example.test/retry');
      expect(player.queue, same(queue));
      expect(handler.automaticPlays, 1);
    });

    test('重试失败后停止并给出提示，下次点击仍可重试', () async {
      final messages = <String>[];
      messenger.setMockMethodCallHandler(mediaControls, (call) async {
        messages.add(call.method);
        return null;
      });
      var attempts = 0;
      api.onSongUrl = (_) async {
        attempts++;
        if (attempts <= 2) throw StateError('网络不可用');
        return const PlayUrl(url: 'https://example.test/retry', hash: 'HASH');
      };
      await player.prepareRestoredSong();
      await handler.play();
      expect(attempts, 2);
      expect(handler.automaticPlays, 0);
      expect(messages, ['showFeedback']);
      await handler.play();
      expect(attempts, 3);
      expect(handler.automaticPlays, 1);
      expect(player.errorMessage, isNull);
    });

    test('未预加载也能主动取址，晚到的开机推荐不能抢播', () async {
      player.autoPlayOnStartupEnabled = true;
      expect(player.canAutoPlayOnStartup, isTrue);
      api.url = Completer<PlayUrl>();
      final play = handler.play();
      expect(player.canAutoPlayOnStartup, isFalse);
      api.url!.complete(
        const PlayUrl(url: 'https://example.test/song', hash: 'HASH'),
      );
      await play;
      expect(handler.loadedSong, same(player.currentSong));
      expect(handler.automaticPlays, 1);
    });

    test('加载期间暂停会取消待播，稍后仍能手动播放', () async {
      api.url = Completer<PlayUrl>();
      final restore = player.prepareRestoredSong(autoPlay: true);
      final play = handler.play();
      await handler.pause();
      api.url!.complete(
        const PlayUrl(url: 'https://example.test/song', hash: 'HASH'),
      );
      await Future.wait([restore, play]);
      expect(handler.automaticPlays, 0);
      await handler.play();
      expect(handler.automaticPlays, 1);
    });

    test('后台从启动卡片切到上一首，恢复前台服务后重新申请焦点', () async {
      player.setAppForeground(false);
      session.focusGranted = false;
      final methods = <String>[];
      messenger.setMockMethodCallHandler(mediaControls, (call) async {
        methods.add(call.method);
        session.focusGranted = true;
        return true;
      });
      await handler.skipToPrevious();
      expect(methods, ['restorePlaybackForeground']);
      expect(handler.loadedSong, same(localB));
      expect(handler.automaticPlays, 1);
    });

    test('加载期间切歌，迟到的恢复请求不覆盖新歌', () async {
      api.url = Completer<PlayUrl>();
      final restore = player.prepareRestoredSong();
      final play = handler.play();
      await Future<void>.delayed(Duration.zero);
      await handler.skipToNext();
      api.url!.complete(
        const PlayUrl(url: 'https://example.test/old', hash: 'HASH'),
      );
      await Future.wait([restore, play]);
      expect(handler.loadedSong, same(localB));
      expect(handler.automaticPlays, 1);
    });
  });

  test(
    'startup restore auto-play cannot bypass a disconnect during loading',
    () async {
      await Future<void>.delayed(Duration.zero);
      player.currentSong = localA;
      handler.sourceLoad = Completer<void>();
      final pending = player.prepareRestoredSong(autoPlay: true);
      await Future<void>.delayed(Duration.zero);
      session.noisy.add(null);
      await Future<void>.delayed(Duration.zero);
      handler.sourceLoad!.complete();
      await pending;
      expect(handler.audioPlayer.playing, isFalse);
      expect(handler.automaticPlays, 0);
    },
  );

  test('restoring a song releases a superseded switch mute', () async {
    await player.playSong(localA, queue: [localA, localB, localC]);
    await handler.audioPlayer.setVolume(.8);
    final loading = Completer<void>();
    handler.sourceLoad = loading;
    final switching = player.next();
    await Future<void>.delayed(Duration.zero);
    expect(handler.audioPlayer.volume, 0);

    final restoring = player.prepareRestoredSong(
      autoPlay: true,
      expectedSong: localB,
    );
    loading.complete();
    await Future.wait([switching, restoring]);
    expect(handler.loadedSong, same(localB));
    expect(handler.audioPlayer.volume, .8);

    handler.audioPlayer.complete();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(handler.loadedSong, same(localC));
  });

  test('a delayed quality reload preserves a later song selection', () async {
    final networkSong = player.currentSong!;
    const initialUrl = PlayUrl(
      url: 'https://example.test/standard.mp3',
      hash: 'HASH',
    );
    api.url = Completer<PlayUrl>()..complete(initialUrl);
    await player.playSong(networkSong, queue: [networkSong, localB]);
    final qualityUrl = Completer<PlayUrl>();
    api.url = qualityUrl;
    final reloading = player.setAudioQuality(
      AudioQuality.high,
      reloadCurrent: true,
    );
    await Future<void>.delayed(Duration.zero);
    expect(player.isPreparing, isTrue);

    await player.next();
    qualityUrl.complete(
      const PlayUrl(url: 'https://example.test/high.mp3', hash: 'HASH'),
    );
    await reloading;
    expect(player.currentSong, same(localB));
    expect(handler.loadedSong, same(localB));
    expect(handler.automaticPlays, 2);
  });

  test(
    'quality reload does not resume after a disconnect during URL resolution',
    () async {
      await Future<void>.delayed(Duration.zero);
      handler.audioPlayer.setPlaying(true);
      api.url = Completer<PlayUrl>();
      final pending = player.setAudioQuality(
        AudioQuality.high,
        reloadCurrent: true,
      );
      await Future<void>.delayed(Duration.zero);
      session.noisy.add(null);
      await Future<void>.delayed(Duration.zero);
      api.url!.complete(
        PlayUrl(url: 'https://example.test/audio.mp3', hash: 'HASH'),
      );
      await pending;
      expect(handler.audioPlayer.playing, isFalse);
      expect(handler.automaticPlays, 0);
    },
  );

  test(
    'source load completion waits while a pause interruption is active',
    () async {
      await Future<void>.delayed(Duration.zero);
      handler.sourceLoad = Completer<void>();
      final pending = player.playSong(localA);
      await Future<void>.delayed(Duration.zero);
      session.interrupt(true);
      await Future<void>.delayed(Duration.zero);
      handler.sourceLoad!.complete();
      await pending;
      expect(handler.audioPlayer.playing, isFalse);
      expect(handler.automaticPlays, 0);
    },
  );

  test('duck allows an explicit song change to start playing', () async {
    await Future<void>.delayed(Duration.zero);
    handler.audioPlayer.setPlaying(true);
    session.interrupt(true, AudioInterruptionType.duck);
    await Future<void>.delayed(Duration.zero);
    await player.playSong(localB);
    expect(handler.audioPlayer.playing, isTrue);
    expect(player.currentSong, same(localB));
  });

  test(
    'a song loaded during a call resumes only after the call ends',
    () async {
      await Future<void>.delayed(Duration.zero);
      handler.sourceLoad = Completer<void>();
      final pending = player.playSong(localA);
      await Future<void>.delayed(Duration.zero);
      session.interrupt(true);
      await Future<void>.delayed(Duration.zero);
      handler.sourceLoad!.complete();
      await pending;
      expect(handler.audioPlayer.playing, isFalse);
      session.interrupt(false);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(handler.audioPlayer.playing, isTrue);
      expect(handler.automaticPlays, 1);
    },
  );

  test(
    'disabled auto-resume revokes a source that finishes after the call',
    () async {
      await Future<void>.delayed(Duration.zero);
      player.autoResumeAfterInterruption = false;
      handler.sourceLoad = Completer<void>();
      final pending = player.playSong(localA);
      await Future<void>.delayed(Duration.zero);
      session.interrupt(true);
      await Future<void>.delayed(Duration.zero);
      session.interrupt(false);
      await Future<void>.delayed(Duration.zero);
      handler.sourceLoad!.complete();
      await pending;
      expect(handler.audioPlayer.playing, isFalse);
      expect(handler.automaticPlays, 0);
    },
  );

  test('unknown end revokes a source that is still loading', () async {
    await Future<void>.delayed(Duration.zero);
    handler.sourceLoad = Completer<void>();
    final pending = player.playSong(localA);
    await Future<void>.delayed(Duration.zero);
    session.interrupt(true, AudioInterruptionType.unknown);
    await Future<void>.delayed(Duration.zero);
    session.interrupt(false, AudioInterruptionType.unknown);
    await Future<void>.delayed(Duration.zero);
    handler.sourceLoad!.complete();
    await pending;
    expect(handler.audioPlayer.playing, isFalse);
    expect(handler.automaticPlays, 0);
  });
}
