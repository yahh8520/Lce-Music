import 'dart:async';
import 'dart:convert';

import "package:audio_service/audio_service.dart";
import 'package:flutter/material.dart';
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import 'package:just_audio/just_audio.dart';
import "package:lce_music/controllers/player_controller.dart";
import "package:lce_music/core/api_client.dart";
import "package:lce_music/models/music_models.dart";
import 'package:lce_music/services/desktop_lyrics_service.dart';
import "package:lce_music/services/music_api.dart";
import "package:lce_music/services/music_audio_handler.dart";
import 'package:lce_music/ui/pages/desktop_lyrics_settings_page.dart';
import "package:shared_preferences/shared_preferences.dart";

class _PlaybackStatePlayer extends Fake implements AudioPlayer {
  final _states = StreamController<PlayerState>.broadcast(sync: true);
  bool _playing = false;

  void emitPlaying(bool value) {
    _playing = value;
    _states.add(PlayerState(value, ProcessingState.ready));
  }

  @override
  Stream<PlayerState> get playerStateStream => _states.stream;
  @override
  Stream<PlaybackEvent> get playbackEventStream => const Stream.empty();
  @override
  Stream<Duration> get positionStream => const Stream.empty();
  @override
  Stream<Duration?> get durationStream => const Stream.empty();
  @override
  Stream<ProcessingState> get processingStateStream => const Stream.empty();
  @override
  Stream<int?> get androidAudioSessionIdStream => const Stream.empty();
  @override
  int? get androidAudioSessionId => null;
  @override
  Duration get position => Duration.zero;
  @override
  bool get playing => _playing;
  @override
  Future<void> setSpeed(double speed) async {}
  @override
  Future<void> dispose() => _states.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late bool overlayPermissionGranted;
  final lyricCalls = <String>[];

  setUp(() {
    overlayPermissionGranted = true;
    lyricCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel("com.ryanheise.just_audio.methods"),
      (call) async {
        if (call.method == "init") return {"id": "test_id"};
        if (call.method == "dispose") return {};
        return {};
      },
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel("com.ryanheise.audio_service.client.methods"),
      (call) async => {},
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel("com.ryanheise.audio_service.handler.methods"),
      (call) async => {},
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel("kgka_music_hl/audio_effects"),
      (call) async => null,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel("kgka_music_hl/super_lyric"),
      (call) async => true,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel("kgka_music_hl/bluetooth_lyrics"),
      (call) async => null,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel("kgka_music_hl/desktop_lyrics"),
      (call) async {
        lyricCalls.add(call.method);
        if (call.method == "checkPermission") {
          return overlayPermissionGranted;
        }
        return null;
      },
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel("com.ryanheise.just_audio.methods"),
      null,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel("com.ryanheise.audio_service.client.methods"),
      null,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel("kgka_music_hl/desktop_lyrics"),
      null,
    );
  });

  test('桌面歌词行数兼容旧设置，限制在 1 至 5 行', () {
    expect(const DesktopLyricsSettings().displayLines, 1);
    expect(DesktopLyricsSettings.fromMap({'fontSize': 20}).displayLines, 1);
    expect(DesktopLyricsSettings.fromMap({'displayLines': 0}).displayLines, 1);
    expect(DesktopLyricsSettings.fromMap({'displayLines': 8}).displayLines, 5);

    final settings = const DesktopLyricsSettings().copyWith(displayLines: 3);
    expect(DesktopLyricsSettings.fromMap(settings.toMap()).displayLines, 3);
    expect(settings.copyWith(fontSize: 18).displayLines, 3);
  });

  testWidgets('桌面歌词暂停满五秒隐藏，恢复播放后自动显示', (tester) async {
    SharedPreferences.setMockInitialValues({
      'settings.desktop_lyrics_enabled': true,
    });
    final client = ApiClient();
    final audio = _PlaybackStatePlayer();
    final player = PlayerController(
      MusicApi(client),
      MusicAudioHandler(player: audio),
    );
    await player.settingsRestored;
    player.currentSong = const Song(
      id: 'paused-lyrics',
      hash: 'paused-lyrics',
      title: '测试歌曲',
      artist: '测试歌手',
    );
    audio.emitPlaying(true);
    player.setAppForeground(false);
    await tester.pump();
    expect(lyricCalls, contains('show'));
    lyricCalls.clear();

    audio.emitPlaying(false);
    await tester.pump(const Duration(seconds: 4));
    audio.emitPlaying(false);
    await tester.pump(const Duration(milliseconds: 999));
    expect(lyricCalls, isNot(contains('hide')));
    await tester.pump(const Duration(milliseconds: 1));
    expect(lyricCalls.where((call) => call == 'hide'), hasLength(1));
    expect(player.desktopLyricsEnabled, isTrue);

    player.setAppForeground(true);
    player.setAppForeground(false);
    await tester.pump();
    expect(lyricCalls, isNot(contains('show')));

    await player.setDesktopLyricsPreviewVisible(true);
    expect(lyricCalls, contains('show'));
    await player.setDesktopLyricsPreviewVisible(false);
    lyricCalls.clear();

    audio.emitPlaying(true);
    await tester.pump();
    expect(lyricCalls.where((call) => call == 'show'), hasLength(1));
    expect(lyricCalls, contains('updateLyrics'));

    audio.emitPlaying(false);
    await tester.pump(const Duration(seconds: 5));
    await player.setDesktopLyricsEnabled(false);
    lyricCalls.clear();
    audio.emitPlaying(true);
    await tester.pump();
    expect(lyricCalls, isNot(contains('show')));

    player.dispose();
    client.close();
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('短暂停顿不会隐藏，用户手动隐藏后续播不会弹出悬浮窗', (tester) async {
    SharedPreferences.setMockInitialValues({
      'settings.desktop_lyrics_enabled': true,
    });
    final client = ApiClient();
    final audio = _PlaybackStatePlayer();
    final player = PlayerController(
      MusicApi(client),
      MusicAudioHandler(player: audio),
    );
    await player.settingsRestored;
    player.currentSong = const Song(
      id: 'dismissed-lyrics',
      hash: 'dismissed-lyrics',
      title: '测试歌曲',
      artist: '测试歌手',
    );
    audio.emitPlaying(true);
    player.setAppForeground(false);
    await tester.pump();
    lyricCalls.clear();

    audio.emitPlaying(false);
    await tester.pump(const Duration(seconds: 4));
    audio.emitPlaying(true);
    await tester.pump(const Duration(seconds: 6));
    expect(lyricCalls, isNot(contains('hide')));
    expect(lyricCalls, isNot(contains('show')));

    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'kgka_music_hl/desktop_lyrics',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('onVisibilityChanged', {
              'visible': false,
              'userClosed': true,
            }),
          ),
          (_) {},
        );
    audio.emitPlaying(false);
    await tester.pump(const Duration(seconds: 5));
    audio.emitPlaying(true);
    await tester.pump();
    expect(lyricCalls, isNot(contains('show')));
    expect(player.isDesktopLyricsUserDismissed, isTrue);
    player.dispose();
    client.close();
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('桌面歌词设置支持五档并立即更新暂停中的悬浮窗', (tester) async {
    SharedPreferences.setMockInitialValues({
      'settings.desktop_lyrics_enabled': true,
    });
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('kgka_music_hl/desktop_lyrics'),
          (call) async {
            calls.add(call);
            if (call.method == 'checkPermission') return true;
            return null;
          },
        );
    MethodCall lastCall(String method) =>
        calls.lastWhere((call) => call.method == method);

    final client = ApiClient();
    final player = PlayerController(MusicApi(client), MusicAudioHandler());
    await player.settingsRestored;
    player.currentSong = const Song(
      id: 'lyrics-test',
      hash: 'lyrics-test',
      title: '测试歌曲',
      artist: '测试歌手',
    );
    player.lyrics = List.generate(
      6,
      (index) => LyricLine(
        time: Duration(seconds: index),
        text: '歌词 ${index + 1}',
      ),
    );

    await tester.pumpWidget(
      MaterialApp(home: DesktopLyricsSettingsPage(player: player)),
    );
    await tester.pumpAndSettle();
    expect(find.text('显示行数'), findsOneWidget);
    expect(find.text('1 行'), findsOneWidget);
    expect(lastCall('show').arguments['preview'], isTrue);
    expect(lastCall('updateLyrics').arguments, {
      'current': '歌词 1',
      'upcoming': ['歌词 2', '歌词 3', '歌词 4', '歌词 5'],
    });

    final slider = find.byWidgetPredicate(
      (widget) => widget is Slider && widget.divisions == 4,
    );
    await tester.tapAt(tester.getRect(slider).centerRight - const Offset(16, 0));
    await tester.pumpAndSettle();
    expect(find.text('5 行'), findsOneWidget);
    expect(lastCall('updateSettings').arguments['displayLines'], 5);
    expect(calls.where((call) => call.method == 'updateLyrics'), hasLength(1));
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('settings.desktop_lyrics_settings')!);
    expect(saved['displayLines'], 5);

    await tester.pumpWidget(const SizedBox.shrink());
    player.position = const Duration(seconds: 4);
    await player.setDesktopLyricsPreviewVisible(true);
    expect(lastCall('updateLyrics').arguments, {
      'current': '歌词 5',
      'upcoming': ['歌词 6'],
    });
    player.dispose();
    client.close();
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  test("用户临时关闭桌面歌词悬浮窗不会清空持久化设置，点开软件切回前台自动恢复自启动", () async {
    SharedPreferences.setMockInitialValues({
      "settings.desktop_lyrics_enabled": true,
    });

    final api = MusicApi(ApiClient());
    final handler = MusicAudioHandler();
    final player = PlayerController(api, handler);

    await player.settingsRestored;
    expect(player.desktopLyricsEnabled, isTrue);
    expect(player.isDesktopLyricsUserDismissed, isFalse);

    // 模拟原生桌面歌词悬浮窗被用户点击关闭按钮（userClosed: true）
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      "kgka_music_hl/desktop_lyrics",
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall("onVisibilityChanged", {
          "visible": false,
          "userClosed": true,
        }),
      ),
      (data) {},
    );

    // 持久化开关依然开启，但标记为本次临时关闭
    expect(player.desktopLyricsEnabled, isTrue);
    expect(player.isDesktopLyricsUserDismissed, isTrue);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool("settings.desktop_lyrics_enabled"), isTrue);

    // 用户“点开软件”（应用切回前台）
    player.setAppForeground(true);

    // 临时关闭状态被自动重置，自启动恢复
    expect(player.isDesktopLyricsUserDismissed, isFalse);
    expect(player.desktopLyricsEnabled, isTrue);

    // 用户在设置中主动关闭
    await player.setDesktopLyricsEnabled(false);
    expect(player.desktopLyricsEnabled, isFalse);
    expect(prefs.getBool("settings.desktop_lyrics_enabled"), isFalse);

    // 用户在设置中再次开启
    await player.setDesktopLyricsEnabled(true);
    expect(player.desktopLyricsEnabled, isTrue);
    expect(player.isDesktopLyricsUserDismissed, isFalse);
    expect(prefs.getBool("settings.desktop_lyrics_enabled"), isTrue);
  });

  test("在设置预览桌面歌词时会重置临时关闭状态", () async {
    SharedPreferences.setMockInitialValues({
      "settings.desktop_lyrics_enabled": true,
    });

    final api = MusicApi(ApiClient());
    final handler = MusicAudioHandler();
    final player = PlayerController(api, handler);

    await player.settingsRestored;

    // 触发临时关闭
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      "kgka_music_hl/desktop_lyrics",
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall("onVisibilityChanged", {
          "visible": false,
          "userClosed": true,
        }),
      ),
      (data) {},
    );
    expect(player.isDesktopLyricsUserDismissed, isTrue);

    // 进入桌面歌词设置页开启预览
    await player.setDesktopLyricsPreviewVisible(true);
    expect(player.isDesktopLyricsUserDismissed, isFalse);
  });

  test("媒体通知展示五个展开按钮并保存桌面歌词开关", () async {
    SharedPreferences.setMockInitialValues({});
    final client = ApiClient();
    final handler = MusicAudioHandler();
    final player = PlayerController(MusicApi(client), handler);
    addTearDown(() async {
      player.dispose();
      await handler.close();
      client.close();
    });
    await player.settingsRestored;
    var liked = false;
    handler.attachNotificationControls(
      favoriteState: (song) => song.source == SongSource.kugou ? liked : null,
      onToggleFavorite: (song) async {
        liked = !liked;
        handler.refreshMediaControls();
      },
      isDesktopLyricsEnabled: () => player.desktopLyricsEnabled,
      onToggleDesktopLyrics: () async {
        await player.setDesktopLyricsEnabled(
          !player.desktopLyricsEnabled,
          requestPermission: false,
        );
      },
    );
    player.addListener(handler.refreshMediaControls);

    const song = Song(id: "1", hash: "first", title: "歌曲", artist: "歌手");
    player.currentSong = song;
    player.setAppForeground(false);
    await handler.setSongQueue(
      queueSongs: [song],
      queueIndex: 0,
      currentSong: song,
    );
    var state = handler.playbackState.value;
    final favorite = state.controls.first.customAction!;
    final lyrics = state.controls.last.customAction!;
    expect(state.controls.map((control) => control.label), [
      "添加到我喜欢",
      MediaControl.skipToPrevious.label,
      MediaControl.play.label,
      MediaControl.skipToNext.label,
      "开启桌面歌词",
    ]);
    expect(state.androidCompactActionIndices, [1, 2, 3]);

    await handler.customAction(favorite.name, favorite.extras);
    expect(handler.playbackState.value.controls.first.label, "从我喜欢移除");
    await handler.customAction(favorite.name, favorite.extras);
    expect(handler.playbackState.value.controls.first.label, "添加到我喜欢");

    final prefs = await SharedPreferences.getInstance();
    overlayPermissionGranted = false;
    await handler.customAction(lyrics.name);
    expect(handler.playbackState.value.controls.last.label, "开启桌面歌词");
    expect(prefs.getBool("settings.desktop_lyrics_enabled"), isNot(true));
    expect(lyricCalls, isNot(contains("requestPermission")));

    overlayPermissionGranted = true;
    await handler.customAction(lyrics.name);
    expect(handler.playbackState.value.controls.last.label, "关闭桌面歌词");
    expect(prefs.getBool("settings.desktop_lyrics_enabled"), isTrue);
    expect(lyricCalls, contains("show"));
    await player.setDesktopLyricsEnabled(false);
    expect(handler.playbackState.value.controls.last.label, "开启桌面歌词");
    await player.setDesktopLyricsEnabled(true);
    await handler.customAction(lyrics.name);
    expect(handler.playbackState.value.controls.last.label, "开启桌面歌词");
    expect(prefs.getBool("settings.desktop_lyrics_enabled"), isFalse);
    expect(lyricCalls.last, "hide");

    const next = Song(
      id: "2",
      hash: "next",
      title: "下一首歌",
      artist: "歌手",
      source: SongSource.local,
    );
    await handler.setSongQueue(
      queueSongs: [next],
      queueIndex: 0,
      currentSong: next,
    );
    await handler.customAction(favorite.name, favorite.extras);
    expect(liked, isFalse);
    state = handler.playbackState.value;
    expect(state.controls.length, 4);
    expect(state.androidCompactActionIndices, [0, 1, 2]);
    handler.detachNotificationControls();
    expect(handler.playbackState.value.controls.length, 3);
  });
}
