import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lce_music/controllers/auth_controller.dart';
import 'package:lce_music/controllers/download_controller.dart';
import 'package:lce_music/controllers/player_controller.dart';
import 'package:lce_music/controllers/theme_controller.dart';
import 'package:lce_music/core/api_client.dart';
import 'package:lce_music/models/music_models.dart';
import 'package:lce_music/services/cache_service.dart';
import 'package:lce_music/services/download_service.dart';
import 'package:lce_music/services/music_api.dart';
import 'package:lce_music/services/music_audio_handler.dart';
import 'package:lce_music/ui/pages/downloaded_songs_page.dart';
import 'package:lce_music/ui/pages/player_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _song = Song(id: '1', title: '测试歌曲', artist: '歌手', hash: 'test-hash');
const _playlist = PlaylistSummary(id: '10', title: '我的歌单', listId: '10');

class _TestAuth extends AuthController {
  _TestAuth(MusicApi api) : super(api, CacheService());

  final additions = <(PlaylistSummary, Song)>[];

  @override
  bool get isLoggedIn => true;

  @override
  List<PlaylistSummary> get createdPlaylists => const [_playlist];

  @override
  Future<void> addSongToPlaylist(PlaylistSummary playlist, Song song) async {
    additions.add((playlist, song));
  }
}

class _TestDownloads extends DownloadController {
  _TestDownloads(MusicApi api, this.downloadEntries)
    : super(DownloadService(), api);

  @override
  final List<DownloadEntry> downloadEntries;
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
  ];

  late MusicApi api;
  late _TestAuth auth;
  late PlayerController player;
  late ThemeController theme;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in channels) {
      final channel = MethodChannel(name);
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (name == 'com.ryanheise.just_audio.methods') {
          return call.method == 'init' ? {'id': 'player-controls-test'} : {};
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
    final client = ApiClient();
    api = MusicApi(client);
    auth = _TestAuth(api);
    player = PlayerController(api, MusicAudioHandler());
    theme = ThemeController();
    await player.settingsRestored;
    addTearDown(() {
      player.dispose();
      auth.dispose();
      theme.dispose();
      client.close();
    });
  });

  Future<void> pumpPage(
    WidgetTester tester,
    Widget home, {
    bool carMode = false,
  }) async {
    tester.view.physicalSize = carMode
        ? const Size(1280, 800)
        : const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await theme.setCarModeEnabled(carMode);
    await tester.pumpWidget(MaterialApp(home: home));
    await tester.pumpAndSettle();
  }

  for (final carMode in [false, true]) {
    testWidgets('${carMode ? '车机' : '手机'}歌词字号可持久化缩小到 50%', (tester) async {
      player.currentSong = _song;
      player.lyrics = const [
        LyricLine(time: Duration.zero, text: '第一句歌词'),
        LyricLine(time: Duration(seconds: 2), text: '第二句歌词'),
      ];
      await pumpPage(
        tester,
        PlayerPage(player: player, auth: auth),
        carMode: carMode,
      );

      if (!carMode) {
        await tester.tap(find.bySemanticsLabel('打开歌词页'));
        await tester.pumpAndSettle();
        final pages = tester.widget<PageView>(find.byType(PageView));
        expect(pages.controller?.page, 2.0);
      }

      for (var step = 0; step < 5; step++) {
        await tester.tap(find.byTooltip('缩小歌词'));
        await tester.pumpAndSettle();
      }
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getDouble('settings.lyric_scale'), 0.5);
      final decrease = find.byTooltip('缩小歌词');
      if (carMode) {
        expect(
          tester
              .widget<InkWell>(
                find.descendant(of: decrease, matching: find.byType(InkWell)),
              )
              .onTap,
          isNull,
        );
      } else {
        expect(
          tester
              .widget<IconButton>(
                find.descendant(
                  of: decrease,
                  matching: find.byType(IconButton),
                ),
              )
              .onPressed,
          isNull,
        );
      }
      await tester.tap(find.byTooltip('放大歌词'));
      await tester.pumpAndSettle();
      expect(prefs.getDouble('settings.lyric_scale'), 0.6);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('${carMode ? '车机' : '手机'}播放菜单可将当前歌曲加入自建歌单', (tester) async {
      player.currentSong = _song;
      await pumpPage(
        tester,
        PlayerPage(player: player, auth: auth),
        carMode: carMode,
      );

      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加到歌单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('我的歌单'));
      await tester.pumpAndSettle();

      expect(auth.additions, [(_playlist, _song)]);
      expect(find.byType(PlayerPage), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('下载默认最新在前，切换升序后旧记录和同时间歌曲保持顺序', (tester) async {
    DownloadEntry entry(String title, DateTime? time) {
      return DownloadEntry(
        song: Song(id: title, title: title, artist: '歌手', hash: title),
        quality: AudioQuality.values.first,
        status: DownloadStatus.downloaded,
        downloadedAt: time,
      );
    }

    final oldTime = DateTime.utc(2026, 10, 1);
    final downloads = _TestDownloads(api, [
      entry('无时间记录', null),
      entry('较早的歌曲', oldTime),
      entry('最新的歌曲', DateTime.utc(2026, 10, 3)),
      entry('同时间的歌曲', oldTime),
    ]);
    addTearDown(downloads.dispose);
    await pumpPage(
      tester,
      DownloadedSongsPage(
        api: api,
        auth: auth,
        player: player,
        downloads: downloads,
      ),
    );

    double rowY(String title) => tester.getTopLeft(find.text(title)).dy;

    expect(rowY('最新的歌曲'), lessThan(rowY('较早的歌曲')));
    expect(rowY('较早的歌曲'), lessThan(rowY('同时间的歌曲')));
    expect(rowY('同时间的歌曲'), lessThan(rowY('无时间记录')));

    await tester.tap(find.byTooltip('下载排序'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.ancestor(
        of: find.text('下载时间升序'),
        matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
      ),
    );
    await tester.pumpAndSettle();
    expect(rowY('较早的歌曲'), lessThan(rowY('同时间的歌曲')));
    expect(rowY('同时间的歌曲'), lessThan(rowY('最新的歌曲')));
    expect(rowY('最新的歌曲'), lessThan(rowY('无时间记录')));

    await tester.tap(find.text('播放缓存'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('下载排序'), findsNothing);
    await tester.tap(find.widgetWithText(Tab, '已下载'));
    await tester.pumpAndSettle();
    expect(rowY('较早的歌曲'), lessThan(rowY('最新的歌曲')));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
