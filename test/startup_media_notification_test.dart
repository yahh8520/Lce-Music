import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:lce_music/models/music_models.dart';
import 'package:lce_music/services/music_audio_handler.dart';

class _Player extends Fake implements AudioPlayer {
  final _events = StreamController<PlaybackEvent>.broadcast(sync: true);
  var _event = PlaybackEvent();
  bool _playing = false;

  void emit({required ProcessingState state, bool playing = false}) {
    _event = PlaybackEvent(processingState: state);
    _playing = playing;
    _events.add(_event);
  }

  @override
  Stream<PlaybackEvent> get playbackEventStream => _events.stream;

  @override
  PlaybackEvent get playbackEvent => _event;

  @override
  ProcessingState get processingState => _event.processingState;

  @override
  bool get playing => _playing;

  @override
  Duration get position => Duration.zero;

  @override
  Duration get bufferedPosition => Duration.zero;

  @override
  double get speed => 1;

  @override
  Future<Duration?> setUrl(
    String url, {
    Map<String, String>? headers,
    Duration? initialPosition,
    bool preload = true,
    dynamic tag,
  }) async {
    emit(state: ProcessingState.ready);
    return null;
  }

  @override
  Future<void> stop() async => emit(state: ProcessingState.idle);

  @override
  Future<void> dispose() => _events.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('kgka_music_hl/media_controls');
  const song = Song(id: '1', hash: 'HASH', title: '歌名', artist: '歌手');
  late _Player player;
  late MusicAudioHandler handler;
  late List<MethodCall> calls;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    calls = [];
    player = _Player();
    handler = MusicAudioHandler(player: player);
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
  });

  tearDown(() async {
    await handler.close();
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('没有播放记录时不显示卡片，空队列不会启动音频', () async {
    var playRequests = 0;
    handler.attachTransportControls(
      onNext: () async {},
      onPrevious: () async {},
      onPlay: () async => playRequests++,
    );

    await handler.showStartupNotification();

    expect(calls, isEmpty);
    expect(handler.mediaItem.value, isNull);
    expect(
      handler.playbackState.value.processingState,
      AudioProcessingState.idle,
    );
    expect(handler.playbackState.value.playing, isFalse);
    expect(handler.playbackState.value.controls, isEmpty);
    expect(player.processingState, ProcessingState.idle);
    await handler.play();
    expect(playRequests, 0);
  });

  test('首次选歌仅加载音源时不发布启动卡片', () async {
    await handler.loadSong(
      song: song,
      url: 'https://example.test/song.mp3',
      queueSongs: [song],
      queueIndex: 0,
    );
    await handler.showStartupNotification();

    expect(calls, isEmpty);
    expect(handler.playbackState.value.playing, isFalse);
  });

  test('恢复歌曲后立即接收播放和切歌指令，音源就绪才允许拖动进度', () async {
    var playRequests = 0;
    final skips = <String>[];
    handler.attachTransportControls(
      onNext: () async => skips.add('next'),
      onPrevious: () async => skips.add('previous'),
      onPlay: () async => playRequests++,
    );
    await handler.showStartupNotification(restoredSong: song);

    expect(calls.single.method, 'showStartupPlayback');
    expect(calls.single.arguments, {
      'title': '歌名',
      'artist': '歌手',
      'canPlay': true,
      'customActions': [],
    });
    expect(handler.needsStartupSource, isTrue);
    expect(handler.playbackState.value.systemActions, isEmpty);
    await handler.skipToPrevious();
    await handler.skipToNext();
    expect(skips, ['previous', 'next']);
    await handler.play();
    expect(playRequests, 1);

    await handler.loadSong(
      song: song,
      url: 'https://example.test/song.mp3',
      queueSongs: [song],
      queueIndex: 0,
    );
    expect(calls.last.arguments, {
      'title': '歌名',
      'artist': '歌手',
      'canPlay': true,
      'customActions': [],
    });
    expect(handler.playbackState.value.controls, contains(MediaControl.play));
    expect(handler.needsStartupSource, isFalse);
    expect(
      handler.playbackState.value.systemActions,
      contains(MediaAction.seek),
    );
    expect(handler.playbackState.value.playing, isFalse);
    await handler.play();
    expect(playRequests, 2);

    player.emit(state: ProcessingState.ready, playing: true);
    player.emit(state: ProcessingState.ready);
    final count = calls.length;
    await handler.showStartupNotification();
    expect(calls.length, count);
  });

  test('恢复音源前可以操作收藏和桌面歌词，启动卡片随状态刷新', () async {
    var liked = false;
    var desktopLyrics = false;
    handler.attachNotificationControls(
      favoriteState: (_) => liked,
      onToggleFavorite: (song) async {
        liked = !liked;
        handler.refreshMediaControls();
      },
      isDesktopLyricsEnabled: () => desktopLyrics,
      onToggleDesktopLyrics: () async {
        desktopLyrics = !desktopLyrics;
        handler.refreshMediaControls();
      },
    );

    await handler.showStartupNotification(restoredSong: song);

    final initialActions =
        (calls.single.arguments as Map)['customActions'] as List;
    expect(initialActions, [
      {
        'name': 'toggleFavorite',
        'label': '添加到我喜欢',
        'icon': 'drawable/ic_media_favorite_off',
        'mediaId': song.hash,
      },
      {
        'name': 'toggleDesktopLyrics',
        'label': '开启桌面歌词',
        'icon': 'drawable/ic_media_desktop_lyrics_off',
      },
    ]);
    for (final state in [
      ProcessingState.idle,
      ProcessingState.loading,
      ProcessingState.buffering,
      ProcessingState.idle,
    ]) {
      player.emit(state: state);
      expect((calls.single.arguments as Map)['canPlay'], isTrue);
      final playback = handler.playbackState.value;
      expect(playback.processingState, AudioProcessingState.ready);
      expect(playback.playing, isFalse);
      expect(playback.controls.map((control) => control.label), [
        '添加到我喜欢',
        MediaControl.skipToPrevious.label,
        MediaControl.play.label,
        MediaControl.skipToNext.label,
        '开启桌面歌词',
      ]);
      expect(playback.androidCompactActionIndices, [1, 2, 3]);
    }

    await handler.customAction('toggleFavorite', {'mediaId': 'old-song'});
    expect(liked, isFalse);
    expect(calls, hasLength(1));

    await handler.customAction('toggleFavorite', {'mediaId': song.hash});
    await handler.customAction('toggleDesktopLyrics');
    expect(liked, isTrue);
    expect(desktopLyrics, isTrue);
    expect(calls, hasLength(3));
    final updatedActions =
        (calls.last.arguments as Map)['customActions'] as List;
    expect(updatedActions.map((action) => action['label']), [
      '从我喜欢移除',
      '关闭桌面歌词',
    ]);
    expect(updatedActions.map((action) => action['icon']), [
      'drawable/ic_media_favorite_on',
      'drawable/ic_media_desktop_lyrics_on',
    ]);
    handler.refreshMediaControls();
    expect(calls, hasLength(3));

    await handler.loadSong(
      song: song,
      url: 'https://example.test/song.mp3',
      queueSongs: [song],
      queueIndex: 0,
    );
    expect((calls.last.arguments as Map)['canPlay'], isTrue);
    expect((calls.last.arguments as Map)['customActions'], updatedActions);
    for (final playing in [false, true, false]) {
      player.emit(state: ProcessingState.ready, playing: playing);
      final state = handler.playbackState.value;
      expect(state.controls.map((control) => control.label), [
        '从我喜欢移除',
        MediaControl.skipToPrevious.label,
        playing ? MediaControl.pause.label : MediaControl.play.label,
        MediaControl.skipToNext.label,
        '关闭桌面歌词',
      ]);
      expect(state.androidCompactActionIndices, [1, 2, 3]);
    }
  });

  test('关闭启动卡片后停止发布，重新打开应用时可再次显示', () async {
    await handler.showStartupNotification(restoredSong: song);
    await handler.onNotificationDeleted();
    expect(
      handler.playbackState.value.processingState,
      AudioProcessingState.idle,
    );
    await handler.setSongQueue(
      queueSongs: [song],
      queueIndex: 0,
      currentSong: song,
    );
    expect(calls.length, 1);

    await handler.showStartupNotification();
    expect(calls.length, 2);
    expect(calls.last.arguments, {
      'title': '歌名',
      'artist': '歌手',
      'canPlay': true,
      'customActions': [],
    });
  });
}
