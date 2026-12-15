import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_lyric/flutter_lyric.dart' show LyricView;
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
import 'package:lce_music/services/super_lyric_service.dart';
import 'package:lce_music/ui/pages/downloaded_songs_page.dart';
import 'package:lce_music/ui/pages/player_page.dart';
import 'package:lce_music/ui/widgets/blurred_lyric_view.dart';
import 'package:lce_music/ui/widgets/mini_player.dart';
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

class _TestPlayer extends PlayerController {
  _TestPlayer(MusicApi api) : super(api, MusicAudioHandler());

  final transportActions = <String>[];
  Duration? requestedSeek;
  @override
  Future<void> seek(Duration position) async => requestedSeek = position;

  void changeTrack(Song song) {
    currentSong = song;
    notifyListeners();
  }

  Song? requestedSong;
  List<Song>? requestedQueue;

  @override
  Future<void> playSong(
    Song song, {
    List<Song>? queue,
    bool preservePersonalFmSession = false,
    QueueOrigin? origin,
    bool userInitiated = true,
  }) async {
    requestedSong = song;
    requestedQueue = queue;
  }

  @override
  Future<void> previous() async {
    transportActions.add('previous');
  }

  @override
  Future<void> togglePlay() async {
    transportActions.add(isPlaying ? 'pause' : 'play');
    isPlaying = !isPlaying;
    notifyListeners();
  }

  @override
  Future<void> next() async {
    transportActions.add('next');
  }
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
  late _TestPlayer player;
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
    player = _TestPlayer(api);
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
    Size? viewport,
  }) async {
    tester.view.physicalSize =
        viewport ?? (carMode ? const Size(1280, 800) : const Size(430, 900));
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await theme.setCarModeEnabled(carMode);
    await tester.pumpWidget(MaterialApp(home: home));
    await tester.pumpAndSettle();
  }

  const other = Song(
    id: '1',
    title: '测试歌曲',
    artist: '歌手',
    hash: 'test-hash',
    source: SongSource.netease,
  );
  const timedLyrics = [
    LyricLine(time: Duration.zero, text: '第一句歌词'),
    LyricLine(time: Duration(seconds: 2), text: '第二句歌词'),
  ];

  Future<void> openCalibration(WidgetTester tester) async {
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('歌词校准'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('歌词校准'));
    await tester.pumpAndSettle();
    expect(find.text('歌词时间校准'), findsOneWidget);
  }

  test('歌词校准按音源和曲目保存，重建播放器后恢复，点歌词反向换算', () async {
    player.currentSong = _song;
    player.previewLyricOffset(const Duration(milliseconds: -200));
    expect(await player.saveLyricOffset(), isTrue);
    await player.seekToLyric(const Duration(seconds: 2));
    expect(player.requestedSeek, const Duration(milliseconds: 1800));
    player.currentSong = other;
    expect(player.lyricOffset, Duration.zero);
    player.currentSong = const Song(
      id: '2',
      title: '测试歌曲',
      artist: '歌手',
      hash: 'live',
    );
    expect(player.lyricOffset, Duration.zero);
    final restored = _TestPlayer(api)..currentSong = _song;
    addTearDown(restored.dispose);
    await restored.settingsRestored;
    expect(restored.lyricOffset, const Duration(milliseconds: -200));
    expect(restored.lyricPosition, const Duration(milliseconds: 200));
    restored.previewLyricOffset(Duration.zero);
    expect(await restored.saveLyricOffset(), isTrue);
    player.currentSong = _song;
    expect(player.lyricOffset, Duration.zero);
  });

  testWidgets('歌词校准切歌自动退出，放弃未保存的预览', (tester) async {
    player.currentSong = _song;
    player.lyrics = timedLyrics;
    await pumpPage(tester, PlayerPage(player: player, auth: auth));
    await openCalibration(tester);
    await tester.tap(find.text('提前 0.2 秒'));
    await tester.pumpAndSettle();
    expect(find.text('−0.2 秒'), findsOneWidget);
    player.changeTrack(other);
    await tester.pumpAndSettle();
    expect(find.text('歌词时间校准'), findsNothing);
    expect(player.lyricOffset, Duration.zero);
    player.changeTrack(_song);
    expect(player.lyricOffset, Duration.zero);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('播放页歌词校准实时更新预览，返回时撤销', (tester) async {
    player.currentSong = _song;
    player.lyrics = timedLyrics;
    player.position = const Duration(milliseconds: 2100);
    await pumpPage(tester, PlayerPage(player: player, auth: auth));
    final first = find.text('第一句歌词', findRichText: true);
    expect(first, findsNothing);
    await openCalibration(tester);
    await tester.tap(find.text('延后 0.2 秒'));
    await tester.pumpAndSettle();
    expect(first, findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(first, findsNothing);
    expect(player.lyricOffset, Duration.zero);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('系统歌词校准同步行和逐字时间，提前不能产生负时间', (tester) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('kgka_music_hl/super_lyric'),
          (call) async {
            calls.add(call);
            return true;
          },
        );
    await SuperLyricService().sendLyric(
      song: _song,
      line: const LyricLine(
        time: Duration(milliseconds: 100),
        text: '歌',
        duration: Duration(milliseconds: 900),
        words: [
          LyricWord(
            text: '歌',
            time: Duration(milliseconds: 300),
            duration: Duration(milliseconds: 500),
          ),
        ],
      ),
      offset: const Duration(milliseconds: -200),
    );
    final payload = calls
        .lastWhere((call) => call.method == 'sendLyric')
        .arguments;
    expect(payload['lyricStartTime'], 0);
    expect(payload['lyricEndTime'], 800);
    expect(payload['words'].single['startTime'], 100);
    expect(payload['words'].single['endTime'], 600);
  });

  testWidgets('桌面歌词校准同步当前行和卡拉 OK 进度，不移动音频', (tester) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('kgka_music_hl/desktop_lyrics'),
          (call) async {
            calls.add(call);
            return null;
          },
        );
    player.currentSong = _song;
    player.lyrics = timedLyrics;
    player.position = const Duration(milliseconds: 2100);
    player.desktopLyricsEnabled = true;
    await player.setDesktopLyricsPreviewVisible(true);
    calls.clear();
    player.previewLyricOffset(const Duration(milliseconds: 400));
    await tester.pump();
    expect(
      calls.lastWhere((c) => c.method == 'updateLyrics').arguments['current'],
      '第一句歌词',
    );
    expect(
      calls
          .lastWhere((c) => c.method == 'updateKaraokeProgress')
          .arguments['progress'],
      closeTo(.85, .001),
    );
    expect(player.position, const Duration(milliseconds: 2100));
  });

  for (final carMode in [false, true]) {
    testWidgets('${carMode ? '车机' : '手机'}歌词校准暂停预览、连续微调、完成及取消', (tester) async {
      player.currentSong = _song;
      player.lyrics = timedLyrics;
      player.position = const Duration(milliseconds: 2100);
      await pumpPage(
        tester,
        PlayerPage(player: player, auth: auth),
        carMode: carMode,
      );
      if (!carMode) {
        await tester.tap(find.byTooltip('歌词'));
        await tester.pumpAndSettle();
      }
      final controller = carMode
          ? tester.widget<LyricView>(find.byType(LyricView)).controller
          : tester
                .widget<BlurredLyricView>(find.byType(BlurredLyricView))
                .controller;
      await openCalibration(tester);
      await tester.tap(find.text('延后 0.2 秒'));
      await tester.tap(find.text('延后 0.2 秒'));
      await tester.pumpAndSettle();
      expect(find.text('+0.4 秒'), findsOneWidget);
      expect(
        controller.progressNotifier.value,
        const Duration(milliseconds: 1700),
      );
      expect(player.activeLyricIndex, 0);
      expect(player.position, const Duration(milliseconds: 2100));
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      await openCalibration(tester);
      await tester.tap(find.text('恢复默认'));
      await tester.pumpAndSettle();
      expect(player.activeLyricIndex, 1);
      await tester.tap(find.byTooltip('取消校准'));
      await tester.pumpAndSettle();
      expect(player.lyricOffset, const Duration(milliseconds: 400));
      expect(
        controller.progressNotifier.value,
        const Duration(milliseconds: 1700),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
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
        expect(pages.controller?.page, 1.0);
        expect(find.byTooltip('缩小歌词'), findsNothing);
        await tester.tap(find.byTooltip('调整歌词字号'));
        await tester.pumpAndSettle();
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
                find.ancestor(of: decrease, matching: find.byType(IconButton)),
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

  testWidgets('依次滑动播放主页、歌词、播放队列，歌词页可直接控制播放', (tester) async {
    player.currentSong = _song;
    player.lyrics = const [LyricLine(time: Duration.zero, text: '第一句歌词')];
    await pumpPage(tester, PlayerPage(player: player, auth: auth));

    final pageView = find.byType(PageView);
    final controller = tester.widget<PageView>(pageView).controller!;
    final lyrics = find.byKey(const PageStorageKey('lyric-player-page'));
    Finder lyricButton(String label) =>
        find.descendant(of: lyrics, matching: find.byTooltip(label));

    expect(controller.page, 0);
    await tester.fling(pageView, const Offset(-310, 0), 900);
    await tester.pumpAndSettle();
    expect(controller.page, 1);
    final orderedButtons = [
      '调整歌词字号',
      '上一首',
      '播放',
      '下一首',
      '查看评论',
    ].map((label) => tester.getCenter(lyricButton(label))).toList();
    expect(orderedButtons.map((point) => point.dy).toSet(), hasLength(1));
    expect(orderedButtons[2].dx, tester.getCenter(lyrics).dx);
    expect(
      orderedButtons.map((point) => point.dx),
      orderedEquals(orderedButtons.map((point) => point.dx).toList()..sort()),
    );

    await tester.tap(lyricButton('上一首'));
    await tester.tap(lyricButton('播放'));
    await tester.pump();
    expect(lyricButton('暂停'), findsOneWidget);
    await tester.tap(lyricButton('暂停'));
    await tester.tap(lyricButton('下一首'));
    await tester.pumpAndSettle();
    expect(lyricButton('播放'), findsOneWidget);
    expect(player.transportActions, ['previous', 'play', 'pause', 'next']);
    expect(controller.page, 1);

    await tester.fling(pageView, const Offset(-310, 0), 900);
    await tester.pumpAndSettle();
    expect(controller.page, 2);
    expect(find.text('播放队列为空').hitTestable(), findsOneWidget);

    await tester.tap(find.byTooltip('播放封面'));
    await tester.pumpAndSettle();
    expect(controller.page, 0);
    await tester.tap(find.byTooltip('播放列表').hitTestable());
    await tester.pumpAndSettle();
    expect(controller.page, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final width in [430.0, 340.0, 192.0]) {
    testWidgets('歌词页 ${width}dp 字号浮层左右对称，开合不移动底栏', (tester) async {
      player.currentSong = _song;
      player.lyrics = const [LyricLine(time: Duration.zero, text: '第一句歌词')];
      await pumpPage(
        tester,
        PlayerPage(player: player, auth: auth),
        viewport: Size(width, width < 300 ? 320 : 900),
      );
      await tester.tap(find.byTooltip('歌词'));
      await tester.pumpAndSettle();

      final lyrics = find.byKey(const PageStorageKey('lyric-player-page'));
      Finder button(String label) =>
          find.descendant(of: lyrics, matching: find.byTooltip(label));
      final toggle = button('调整歌词字号');
      final anchor = tester.getCenter(toggle);
      final play = tester.getCenter(button('播放'));
      final comments = tester.getCenter(button('查看评论'));
      expect(play.dx, closeTo(width / 2, .01));
      expect(anchor.dx + comments.dx, closeTo(width, .01));
      expect(anchor.dy, play.dy);
      expect(comments.dy, play.dy);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      final minus = tester.getRect(button('缩小歌词'));
      final plus = tester.getRect(button('放大歌词'));
      expect(minus.size, plus.size);
      expect(minus.center.dy, plus.center.dy);
      expect((minus.center.dx + plus.center.dx) / 2, closeTo(anchor.dx, .01));
      expect(minus.left, greaterThanOrEqualTo(0));
      expect(minus.bottom, lessThan(tester.getTopLeft(toggle).dy));
      expect(tester.getCenter(toggle), anchor);
      expect(tester.getCenter(button('播放')), play);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(button('放大歌词'), findsNothing);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(lyrics));
      await tester.pumpAndSettle();
      expect(button('缩小歌词'), findsNothing);
      expect(toggle.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('本地歌曲隐藏评论后底栏仍居中，字号达到上限后可继续切换播放', (tester) async {
    player.currentSong = const Song(
      id: 'local',
      title: '本地歌曲',
      artist: '歌手',
      hash: '',
      source: SongSource.local,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('settings.lyric_scale', 1.5);
    await pumpPage(tester, PlayerPage(player: player, auth: auth));
    await tester.tap(find.byTooltip('歌词'));
    await tester.pumpAndSettle();

    final lyrics = find.byKey(const PageStorageKey('lyric-player-page'));
    Finder button(String label) =>
        find.descendant(of: lyrics, matching: find.byTooltip(label));
    expect(button('查看评论'), findsNothing);
    final first = tester.getCenter(button('调整歌词字号'));
    final last = tester.getCenter(button('下一首'));
    expect((first.dx + last.dx) / 2, tester.getCenter(lyrics).dx);
    await tester.tap(button('调整歌词字号'));
    await tester.pumpAndSettle();
    await tester.tap(button('放大歌词'));
    await tester.pumpAndSettle();
    expect(prefs.getDouble('settings.lyric_scale'), 1.6);
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.text_increase_rounded),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(button('播放'));
    await tester.pumpAndSettle();
    expect(button('放大歌词'), findsNothing);
    expect(button('暂停'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('窄屏歌词页五键同排，歌词模式移到右上角仍可点击', (tester) async {
    player.currentSong = _song;
    player.lyrics = const [
      LyricLine(time: Duration.zero, text: '歌词', translation: '翻译'),
    ];
    await pumpPage(
      tester,
      PlayerPage(player: player, auth: auth),
      viewport: const Size(240, 360),
    );
    await tester.tap(find.byTooltip('歌词'));
    await tester.pumpAndSettle();

    final lyrics = find.byKey(const PageStorageKey('lyric-player-page'));
    Finder button(String label) =>
        find.descendant(of: lyrics, matching: find.byTooltip(label));
    final comments = tester.getCenter(button('查看评论'));
    final previous = tester.getCenter(button('上一首'));
    expect(previous.dy, comments.dy);
    expect(tester.getCenter(button('播放')).dy, previous.dy);
    expect(tester.getCenter(button('下一首')).dy, previous.dy);
    final displayMode = button('切换歌词模式（当前：歌词 + 翻译）');
    expect(tester.getCenter(displayMode).dy, lessThan(previous.dy));
    expect(tester.getCenter(displayMode).dx, greaterThan(120));
    expect(displayMode.hitTestable(), findsOneWidget);
    await tester.tap(displayMode);
    await tester.pumpAndSettle();
    expect(button('切换歌词模式（当前：仅歌词）'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('已下载页面的悬浮播放器跟随收藏开关即时显隐', (tester) async {
    player.currentSong = _song;
    final downloads = _TestDownloads(api, []);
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

    final miniPlayer = find.byType(MiniPlayer);
    final favorite = find.descendant(
      of: miniPlayer,
      matching: find.byTooltip('收藏'),
    );
    expect(miniPlayer, findsOneWidget);
    expect(favorite, findsNothing);

    await theme.setMiniPlayerFavoriteVisible(true);
    await tester.pump();
    expect(favorite.hitTestable(), findsOneWidget);

    await theme.setMiniPlayerFavoriteVisible(false);
    await tester.pump();
    expect(favorite, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('下载列表点击歌曲或播放按钮只按当前排序播放已完成歌曲', (tester) async {
    DownloadEntry entry(String title, int day, DownloadStatus status) {
      return DownloadEntry(
        song: Song(id: title, title: title, artist: '歌手', hash: title),
        quality: AudioQuality.standard,
        status: status,
        downloadedAt: DateTime.utc(2026, 10, day),
        progress: 0.5,
      );
    }

    final older = entry('较早', 1, DownloadStatus.downloaded);
    final newer = entry('最新', 2, DownloadStatus.downloaded);
    final downloads = _TestDownloads(api, [
      older,
      entry('下载失败', 3, DownloadStatus.failed),
      entry('下载中', 4, DownloadStatus.downloading),
      newer,
    ]);
    addTearDown(downloads.dispose);
    player.queue = [_song];
    await pumpPage(
      tester,
      DownloadedSongsPage(
        api: api,
        auth: auth,
        player: player,
        downloads: downloads,
      ),
    );
    await tester.tap(find.text('最新'));
    expect(player.requestedSong, same(newer.song));
    expect(player.requestedQueue, [newer.song, older.song]);
    final previous = player.requestedQueue;

    await tester.tap(find.byTooltip('下载排序'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.ancestor(
        of: find.text('下载时间升序'),
        matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.play_circle_fill_rounded).first);
    expect(player.requestedSong, same(older.song));
    expect(player.requestedQueue, [older.song, newer.song]);
    expect(previous, [newer.song, older.song]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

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
