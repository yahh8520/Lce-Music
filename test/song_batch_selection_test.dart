import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lce_music/controllers/auth_controller.dart';
import 'package:lce_music/controllers/download_controller.dart';
import 'package:lce_music/controllers/player_controller.dart';
import 'package:lce_music/controllers/theme_controller.dart';
import 'package:lce_music/models/music_models.dart';
import 'package:lce_music/services/cache_service.dart';
import 'package:lce_music/services/music_api.dart';
import 'package:lce_music/services/search_ui_settings.dart';
import 'package:lce_music/ui/pages/playlist_detail_page.dart';
import 'package:lce_music/ui/pages/search_page.dart';
import 'package:lce_music/ui/widgets/song_selection_bar.dart';
import 'package:lce_music/ui/widgets/song_action_sheets.dart';
import 'package:lce_music/ui/widgets/toast.dart';
import 'package:lce_music/ui/widgets/queue_playlist_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _first = Song(id: '1', hash: 'a', title: '第一首', artist: '歌手');
const _second = Song(id: '2', hash: 'b', title: '第二首', artist: '歌手');
const _songs = [_first, _second];
const _playlist = PlaylistSummary(
  id: 'target',
  title: '我的歌单',
  sourceGlobalId: 'target-global',
  listId: '123',
  type: 0,
);

class _Api extends Fake implements MusicApi {
  int creates = 0;
  final extra = <PlaylistSummary>[];

  @override
  Future<void> createPlaylist(String name, {bool private = false}) async {
    creates++;
    extra.add(
      PlaylistSummary(
        id: 'new',
        title: name,
        sourceGlobalId: 'new-global',
        listId: '456',
        type: 0,
      ),
    );
  }

  final writes = <(String, List<Song>)>[];
  var failWrite = false;

  @override
  Future<List<String>> searchSuggest(String keywords) async => [];

  @override
  Future<List<Song>> searchSongs(
    String keywords, {
    int page = 1,
    int pageSize = 30,
  }) async => _songs;

  @override
  Future<List<Song>> albumSongs(
    String id, {
    int page = 1,
    int pageSize = 30,
  }) async => _songs;

  @override
  Future<AlbumDetail> albumDetail(String id) async =>
      AlbumDetail(id: id, name: '测试专辑');

  @override
  Future<List<PlaylistSummary>> userPlaylistsAll({
    int pageSize = 100,
    int maxPages = 10,
  }) async => [_playlist, ...extra];

  @override
  Future<void> addSongsToPlaylist(String listId, List<Song> songs) async {
    writes.add((listId, List.of(songs)));
    if (failWrite) throw StateError('模拟写入失败');
  }
}

class _Downloads extends ChangeNotifier implements DownloadController {
  final batches = <(List<Song>, AudioQuality)>[];
  BatchDownloadResult? result;

  @override
  bool isDownloaded(Song song) => false;

  @override
  Future<BatchDownloadResult> enqueueBatch(
    List<Song> songs,
    AudioQuality quality,
  ) async {
    batches.add((List.of(songs), quality));
    return result ??
        BatchDownloadResult(enqueued: songs.length, skipped: 0, failed: 0);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Player extends ChangeNotifier implements PlayerController {
  @override
  final _Downloads downloadController = _Downloads();

  @override
  bool get isPlaying => false;

  @override
  Song? get currentSong => null;

  @override
  AudioQuality get audioQuality => AudioQuality.standard;

  @override
  AudioQuality get downloadQuality => AudioQuality.lossless;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Api api;
  late AuthController auth;
  late _Player player;

  setUp(() {
    // 组件测试使用内存缓存，避免平台目录查询挂起歌单刷新。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => null,
        );
    SharedPreferences.setMockInitialValues({});
    SearchUiSettings.instance.showHotSearch.value = false;
    ThemeController();
    api = _Api();
    auth = AuthController(api, CacheService())
      ..session = const LoginSession(userId: 'user', token: 'test-token')
      ..playlists = [_playlist];
    player = _Player();
  });

  tearDown(() {
    auth.dispose();
    player.downloadController.dispose();
    player.dispose();
    SearchUiSettings.instance.showHotSearch.value = true;
  });

  testWidgets('批量下载全失败或部分取消时不报全成功，保留选择并按下载音质入队', (tester) async {
    await tester.pumpWidget(
      MaterialApp(navigatorKey: Toast.navigatorKey, home: const Scaffold()),
    );
    for (final result in [
      const BatchDownloadResult(enqueued: 0, skipped: 0, failed: 2),
      const BatchDownloadResult(
        enqueued: 1,
        skipped: 0,
        failed: 0,
        cancelled: 1,
      ),
    ]) {
      player.downloadController.result = result;
      expect(
        await queueSongDownloadsWithFeedback(player: player, songs: _songs),
        isFalse,
      );
      await tester.pumpAndSettle();
      expect(player.downloadController.batches.last.$2, AudioQuality.lossless);
      expect(find.textContaining('已加入下载队列 0 首'), findsNothing);
      expect(
        find.textContaining(result.failed > 0 ? '入队失败 2 首' : '已取消 1 首'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    }
  });

  Future<void> showQueueSheet(
    WidgetTester tester, {
    required bool favorite,
  }) async {
    const unsupported = Song(
      id: 'ne',
      title: '其他',
      artist: '歌手',
      hash: 'c',
      source: SongSource.netease,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => saveQueueToPlaylist(context, auth, [
                _second,
                unsupported,
                _first,
                _second,
              ], favorite: favorite),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.textContaining('跳过 2 首'), findsOneWidget);
  }

  testWidgets('队列保存只写入新歌单，过滤混合音源和重复项，重试时不重复创建', (tester) async {
    await showQueueSheet(tester, favorite: false);
    await tester.enterText(find.byType(TextField), _playlist.title);
    await tester.tap(find.text('创建并保存'));
    await tester.pumpAndSettle();
    expect(api.creates, 0);
    expect(api.writes, isEmpty);
    await tester.enterText(find.byType(TextField), '新歌单');
    api.failWrite = true;
    await tester.tap(find.text('创建并保存'));
    await tester.pumpAndSettle();
    expect(api.creates, 1);
    expect(api.writes.single.$1, '456');
    api.failWrite = false;
    await tester.tap(find.text('重试添加'));
    await tester.pumpAndSettle();
    expect(api.creates, 1);
    expect(api.writes.last.$2, [_second, _first]);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('收藏全部需确认，仅写入我喜欢', (tester) async {
    const liked = PlaylistSummary(
      id: 'liked',
      title: '我喜欢',
      type: 0,
      listId: '789',
      isDefault: 2,
    );
    auth.playlists = [_playlist, liked];
    api.extra.add(liked);
    await showQueueSheet(tester, favorite: true);
    expect(api.writes, isEmpty);
    await tester.tap(find.text('确认收藏'));
    await tester.pumpAndSettle();
    expect(api.writes.single.$1, '789');
    expect(api.writes.single.$2, [_second, _first]);
    expect(api.creates, 0);
  });

  testWidgets('单曲搜索复用全选和反选，只将选中的歌曲下载', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: SearchPage(api: api, auth: auth, player: player),
      ),
    );
    await tester.enterText(find.byType(TextField), '歌手');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    await tester.tap(find.text('选择'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    expect(find.text('已选择 2 首'), findsOneWidget);
    await tester.tap(find.text(_second.title));
    await tester.pumpAndSettle();
    await tester.tap(find.text('反选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('批量下载'));
    await tester.pumpAndSettle();

    final download = player.downloadController.batches.single;
    expect(download.$1, [_second]);
    expect(download.$2, AudioQuality.lossless);
    expect(find.byType(SongSelectionBar), findsNothing);

    await tester.tap(find.text('选择'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_first.title));
    await tester.pumpAndSettle();
    expect(find.text('已选择 1 首'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '新关键词');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.byType(SongSelectionBar), findsNothing);

    await tester.tap(find.text('选择'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加到歌单'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text(_playlist.title));
    await tester.pumpAndSettle();
    expect(api.writes.single.$1, '123');
    expect(api.writes.single.$2, _songs);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('专辑全选后一次加入目标歌单，写入失败可保留所选歌曲', (tester) async {
    final cache = CacheService();
    await cache.write('cache_playlist_target', {'songs': []});
    await tester.pumpWidget(
      MaterialApp(
        home: PlaylistDetailPage(
          api: api,
          auth: auth,
          player: player,
          playlist: const PlaylistSummary(id: 'album', title: '测试专辑'),
          readOnly: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('选择'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();

    api.failWrite = true;
    await tester.tap(find.text('添加到歌单'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text(_playlist.title));
    await tester.pumpAndSettle();
    expect(api.writes.single.$1, '123');
    expect(api.writes.single.$2, _songs);
    expect(find.byType(SongSelectionBar), findsOneWidget);

    api.failWrite = false;
    await tester.tap(find.text('添加到歌单'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text(_playlist.title));
    await tester.pumpAndSettle();
    expect(api.writes.map((write) => write.$1), ['123', '123']);
    expect(api.writes.last.$2, _songs);
    expect(find.byType(SongSelectionBar), findsNothing);
    expect(
      (await SharedPreferences.getInstance()).containsKey(
        'cache_playlist_target',
      ),
      isFalse,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
