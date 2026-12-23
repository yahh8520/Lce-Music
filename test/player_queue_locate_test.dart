import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lce_music/controllers/auth_controller.dart';
import 'package:lce_music/controllers/download_controller.dart';
import 'package:lce_music/controllers/local_music_controller.dart';
import 'package:lce_music/controllers/player_controller.dart';
import 'package:lce_music/controllers/theme_controller.dart';
import 'package:lce_music/core/api_client.dart';
import 'package:lce_music/models/music_models.dart';
import 'package:lce_music/services/cache_service.dart';
import 'package:lce_music/services/music_api.dart';
import 'package:lce_music/services/music_audio_handler.dart';
import 'package:lce_music/ui/app_theme.dart';
import 'package:lce_music/ui/pages/app_shell.dart';
import 'package:lce_music/ui/pages/player_page.dart';
import 'package:lce_music/ui/pages/playlist_detail_page.dart';
import 'package:lce_music/ui/widgets/artwork.dart';
import 'package:lce_music/ui/widgets/player_queue_view.dart';
import 'package:lce_music/ui/widgets/song_artwork.dart';
import 'package:lce_music/ui/widgets/toast.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Downloads extends Fake implements DownloadController {}

class _LocalMusic extends Fake implements LocalMusicController {}

class _TestPlayer extends PlayerController {
  _TestPlayer(MusicApi api) : super(api, MusicAudioHandler());

  void changeTrack(Song song) {
    currentSong = song;
    notifyListeners();
  }

  @override
  Future<void> playSong(
    Song song, {
    List<Song>? queue,
    bool preservePersonalFmSession = false,
    QueueOrigin? origin,
    bool userInitiated = true,
  }) async {
    if (queue != null) this.queue = queue;
    changeTrack(song);
  }
}

class _DelayedPlaylistApi extends Fake implements MusicApi {
  static const playlist = PlaylistSummary(
    id: 'remote',
    title: '测试歌单',
    sourceGlobalId: 'remote-global',
  );
  final fullPlaylist = Completer<List<Song>>();

  @override
  Future<PlaylistSummary> playlistInfo(String id) async => playlist;

  @override
  Future<List<Song>> playlistSongs(
    String id, {
    int page = 1,
    int pageSize = 80,
    bool fetchAll = false,
  }) => fullPlaylist.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channels = [
    'com.ryanheise.just_audio.methods',
    'com.ryanheise.audio_service.client.methods',
    'com.ryanheise.audio_service.handler.methods',
    'kgka_music_hl/audio_effects',
    'kgka_music_hl/super_lyric',
    'kgka_music_hl/bluetooth_lyrics',
    'kgka_music_hl/desktop_lyrics',
    'plugins.flutter.io/path_provider',
  ];
  final songs = List.generate(550, (index) {
    final label = index.toString().padLeft(3, '0');
    return Song(
      id: 'song-$index',
      hash: 'hash-$index',
      title: 'Track $label',
      artist: 'Artist',
    );
  });

  late MusicApi api;
  late AuthController auth;
  late _TestPlayer player;

  Future<void> initializePlayer() async {
    SharedPreferences.setMockInitialValues({});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in channels) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        if (name == 'com.ryanheise.just_audio.methods') {
          return call.method == 'init' ? {'id': 'locate-test'} : {};
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(MethodChannel(name), null),
      );
    }
    final theme = ThemeController();
    final client = ApiClient(
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    api = MusicApi(client);
    auth = AuthController(api, CacheService());
    player = _TestPlayer(api);
    addTearDown(() {
      player.dispose();
      auth.dispose();
      client.close();
      theme.dispose();
    });
    await player.settingsRestored;
  }

  void setScreen(WidgetTester tester) {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> showQueue(WidgetTester tester, {double scale = 1}) async {
    setScreen(tester);
    await initializePlayer();
    player.queue = songs.take(5).toList();
    player.changeTrack(songs[1]);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: Toast.navigatorKey,
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: PlayerQueueView(player: player, auth: auth),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('队列搜索歌手与歌名，选中结果保留全部歌曲并可定位', (tester) async {
    await showQueue(tester);
    final original = player.queue;
    await tester.tap(find.byTooltip('搜索队列'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'artist');
    await tester.pump();
    expect(find.textContaining('找到 5 首'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '004');
    await tester.pump();
    expect(find.textContaining('找到 1 首'), findsOneWidget);
    await tester.tap(find.text('Track 004', findRichText: true));
    await tester.pumpAndSettle();
    expect(player.queue, same(original));
    expect(player.currentSong, same(songs[4]));
    expect(find.byTooltip('定位到当前歌曲'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('左滑只展开操作，编辑移除和清空保留当前曲', (tester) async {
    await showQueue(tester);
    await tester.drag(find.text('Track 001'), const Offset(-125, 0));
    await tester.pumpAndSettle();
    expect(find.text('移除'), findsNothing);
    await tester.drag(find.text('Track 000'), const Offset(-125, 0));
    await tester.pumpAndSettle();
    expect(player.queue, hasLength(5));
    await tester.tap(find.text('移除'));
    await tester.pumpAndSettle();
    expect(player.queue.first, same(songs[1]));
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('从队列移除'), findsNWidgets(3));
    await tester.tap(find.byTooltip('从队列移除').first);
    await tester.pumpAndSettle();
    expect(player.queue, hasLength(3));
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(player.queue, hasLength(3));
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认清空'));
    await tester.pumpAndSettle();
    expect(player.queue, [songs[1]]);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  Future<void> dragSong(WidgetTester tester, Offset start) async {
    final gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 650));
    for (var i = 0; i < 14; i++) {
      await gesture.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pumpAndSettle();
    await gesture.up();
    await tester.pumpAndSettle();
    // 等待重排后的队列延迟保存完成。
    await tester.pump(const Duration(milliseconds: 600));
  }

  testWidgets('从首页打开队列，左侧手柄可长按排序也可右滑关闭播放页', (tester) async {
    setScreen(tester);
    await initializePlayer();
    player.queue = songs.take(5).toList();
    player.changeTrack(songs[1]);
    // 从首页底栏打开，保留 AppShell 的左缘手势层。
    await tester.pumpWidget(
      MaterialApp(
        home: AppShell(
          api: api,
          auth: auth,
          player: player,
          cache: CacheService(),
          downloads: _Downloads(),
          theme: ThemeController.instance,
          localMusic: _LocalMusic(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final disc = find.descendant(
      of: find.byType(RotationTransition),
      matching: find.byType(Artwork),
    );
    await tester.tapAt(tester.getCenter(disc));
    await tester.pumpAndSettle();
    final pages = find.descendant(
      of: find.byType(PlayerPage),
      matching: find.byType(PageView),
    );
    for (var i = 0; i < 2; i++) {
      await tester.drag(pages, const Offset(-365, 0));
      await tester.pumpAndSettle();
    }
    await tester.tap(
      find.descendant(
        of: find.byType(PlayerQueueView),
        matching: find.text('编辑'),
      ),
    );
    await tester.pumpAndSettle();
    final handle = find.descendant(
      of: find
          .descendant(
            of: find.byType(PlayerQueueView),
            matching: find.byType(ListTile),
          )
          .first,
      matching: find.byIcon(Icons.drag_handle_rounded),
    );
    final start = tester.getCenter(handle);
    await dragSong(tester, start);
    expect(player.queue.indexOf(songs.first), 2);
    expect(player.currentSong, same(songs[1]));
    await tester.dragFrom(start, const Offset(220, 0));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerPage), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final target in ['歌名', '封面', '拖动图标', '图标上方留白', '移除按钮']) {
    testWidgets('队列编辑长按拖动$target，保持当前曲并隔离删除操作', (tester) async {
      await showQueue(tester);
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      final tile = find.byType(ListTile).first;
      final handle = tester.getCenter(
        find.descendant(
          of: tile,
          matching: find.byIcon(Icons.drag_handle_rounded),
        ),
      );
      final start = switch (target) {
        '歌名' => tester.getCenter(find.text('Track 000')),
        '封面' => tester.getCenter(find.byType(SongArtwork).first),
        '拖动图标' => handle,
        '图标上方留白' => handle - const Offset(0, 15),
        '移除按钮' => tester.getCenter(find.byTooltip('从队列移除').first),
        _ => throw StateError(target),
      };
      await dragSong(tester, start);
      expect(player.queue.indexOf(songs.first), target == '移除按钮' ? 0 : 2);
      expect(player.queue, hasLength(5));
      expect(player.currentSong, same(songs[1]));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('窄屏仍能定位并查看歌曲操作', (tester) async {
    await showQueue(tester);
    tester.view.physicalSize = const Size(240, 260);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('定位到当前歌曲'));
    await tester.pumpAndSettle();
    expect(find.text(songs[1].title).hitTestable(), findsOneWidget);
    expect(find.byTooltip('歌曲操作').hitTestable(), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('小屏大字号通过更多指定下一首，可撤销恢复原序', (tester) async {
    await showQueue(tester, scale: 1.45);
    tester.view.physicalSize = const Size(320, 680);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('歌曲操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('下一首播放'));
    await tester.pumpAndSettle();
    expect(player.queue, [songs[1], songs[0], ...songs.skip(2).take(3)]);
    expect(find.text('下一首'), findsOneWidget);
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(player.queue, songs.take(5).toList());
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the queue follows lyrics and locate jumps to a distant track', (
    tester,
  ) async {
    setScreen(tester);
    await initializePlayer();
    player.queue = List<Song>.of(songs);
    // An earlier copy of the track must not hide the actual queue position.
    player.queue[0] = Song(
      id: songs[480].id,
      hash: songs[480].hash,
      title: 'Earlier copy',
      artist: songs[480].artist,
    );
    player.changeTrack(songs[480]);
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(player: player, auth: auth),
      ),
    );
    await tester.pumpAndSettle();

    final pages = find.byType(PageView);
    await tester.drag(pages, const Offset(-365, 0));
    await tester.pumpAndSettle();
    expect(find.text('暂无歌词').hitTestable(), findsOneWidget);
    await tester.drag(pages, const Offset(-365, 0));
    await tester.pumpAndSettle();
    final queue = find.byType(PlayerQueueView);
    final locateButton = find.descendant(
      of: queue,
      matching: find.byTooltip('定位到当前歌曲'),
    );
    final activeTitle = find.descendant(
      of: queue,
      matching: find.text(songs[480].title),
    );
    expect(locateButton.hitTestable(), findsOneWidget);
    expect(activeTitle, findsNothing);
    await tester.tap(locateButton);
    await tester.pumpAndSettle();
    expect(activeTitle.hitTestable(), findsOneWidget);
    expect(
      tester
          .widget<ListTile>(
            find.ancestor(of: activeTitle, matching: find.byType(ListTile)),
          )
          .selected,
      isTrue,
    );

    await tester.drag(
      find.byTooltip('歌曲操作').hitTestable().first,
      const Offset(365, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('暂无歌词').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('播放封面'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('播放列表').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'playlist locate uses the sorted list and clears a hiding search',
    (tester) async {
      setScreen(tester);
      await initializePlayer();
      player.changeTrack(songs.last);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: 1.45,
            child: child!,
          ),
          home: PlaylistDetailPage(
            api: api,
            auth: auth,
            player: player,
            playlist: const PlaylistSummary(id: 'static', title: '测试歌单'),
            initialSongs: songs.reversed.toList(),
            readOnly: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('默认排序').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('按歌名').last);
      await tester.pumpAndSettle();

      player.changeTrack(songs[480]);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), songs.first.title);
      await tester.pumpAndSettle();
      expect(find.text(songs[480].title), findsNothing);

      await tester.tap(find.byTooltip('定位到当前歌曲'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(find.text(songs[480].title).hitTestable(), findsOneWidget);
      expect(find.text('481').hitTestable(), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('歌单搜索播放保留未匹配的歌曲，离开详情仍补齐队列', (tester) async {
    setScreen(tester);
    await initializePlayer();
    final playlistApi = _DelayedPlaylistApi();
    final playlist = songs.take(3).toList();
    final cachedSongs = playlist.take(2).toList();
    await CacheService().write('cache_playlist_remote', {
      'songs': cachedSongs.reversed.map((song) => song.toCache()).toList(),
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: PlaylistDetailPage(
          api: playlistApi,
          auth: auth,
          player: player,
          playlist: _DelayedPlaylistApi.playlist,
          readOnly: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('默认排序').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('按歌名').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('搜索'));
    await tester.pump();
    final selectedSong = playlist[1];
    await tester.enterText(find.byType(TextField), '001');
    await tester.pump();
    expect(find.text(playlist.first.title), findsNothing);
    expect(find.text(playlist.last.title), findsNothing);

    await tester.tap(find.text(selectedSong.title));
    await tester.pump();
    expect(player.currentSong?.hash, selectedSong.hash);
    expect(
      player.queue.map((song) => song.hash),
      cachedSongs.map((s) => s.hash),
    );
    expect(player.currentIndex, 1);

    await tester.pumpWidget(const SizedBox.shrink());
    playlistApi.fullPlaylist.complete(playlist.reversed.toList());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(player.queue, playlist);
    expect(player.currentIndex, 1);
  });
}
