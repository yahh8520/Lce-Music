import "package:audio_service/audio_service.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:lce_music/controllers/player_controller.dart";
import "package:lce_music/core/api_client.dart";
import "package:lce_music/models/music_models.dart";
import "package:lce_music/services/music_api.dart";
import "package:lce_music/services/music_audio_handler.dart";
import "package:shared_preferences/shared_preferences.dart";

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
