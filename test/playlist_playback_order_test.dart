import 'dart:async';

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
import 'package:lce_music/ui/pages/playlist_detail_page.dart';
import 'package:lce_music/ui/widgets/toast.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _playlist = PlaylistSummary(
  id: 'G',
  listId: '12',
  title: '测试歌单',
  sourceGlobalId: 'G',
  type: 0,
);
const _a = Song(id: 'a', hash: 'a', title: 'Alpha', artist: '组合');
const _b = Song(id: 'b', hash: 'b', title: 'Bravo', artist: '其他');
const _c = Song(id: 'c', hash: 'c', title: 'Charlie', artist: '组合');

class _Api extends Fake implements MusicApi {
  final refresh = Completer<List<Song>>();
  int fetches = 0;

  @override
  Future<PlaylistSummary> playlistInfo(String id) async => _playlist;
  @override
  Future<List<Song>> playlistSongs(
    String id, {
    int page = 1,
    int pageSize = 80,
    bool fetchAll = false,
  }) {
    fetches++;
    return refresh.future;
  }

  @override
  Future<void> removeFromPlaylist(String listId, Song song) async {}
  @override
  Future<List<PlaylistSummary>> userPlaylistsAll({
    int pageSize = 100,
    int maxPages = 10,
  }) async => [_playlist];
  @override
  Future<List<PlaylistSummary>> similarPlaylists(String id) async => [];
}

// 观察页面交给播放器的列表和来源，不依赖真实账号、磁盘或音频引擎。
class _Player extends Fake with ChangeNotifier implements PlayerController {
  List<Song> requested = [];
  QueueOrigin? requestedOrigin;
  @override
  List<Song> get queue => requested;
  @override
  bool get isPlaying => false;
  @override
  Song? get currentSong => null;
  @override
  String? get errorMessage => null;
  @override
  DownloadController? get downloadController => null;
  @override
  Future<void> playSong(
    Song song, {
    List<Song>? queue,
    bool preservePersonalFmSession = false,
    QueueOrigin? origin,
    bool userInitiated = true,
  }) async {
    requested = queue!;
    requestedOrigin = origin;
  }

  @override
  Future<bool> replaceQueueIfMatches({
    required List<Song> expectedQueue,
    required List<Song> newQueue,
  }) async {
    if (!identical(requested, expectedQueue)) return false;
    requested = newQueue;
    return true;
  }
}

void main() {
  late _Api api;
  late _Player player;
  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(420, 940);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => null,
    );
    SharedPreferences.setMockInitialValues({});
    final cache = CacheService();
    await cache.write('cache_playlist_G', {
      'songs': [_b.toCache(), _a.toCache()],
    });
    final theme = ThemeController();
    api = _Api();
    final auth = AuthController(api, cache)..playlists = [_playlist];
    player = _Player();
    addTearDown(theme.dispose);
    addTearDown(auth.dispose);
    addTearDown(player.dispose);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: Toast.navigatorKey,
        home: PlaylistDetailPage(
          api: api,
          auth: auth,
          player: player,
          playlist: _playlist,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> removeBravo(WidgetTester tester) async {
    final row = find
        .ancestor(of: find.text('Bravo'), matching: find.byType(InkWell))
        .first;
    await tester.tap(find.descendant(of: row, matching: find.byTooltip('更多')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从歌单删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Bravo'), findsNothing);
  }

  for (final lateRefresh in [false, true]) {
    testWidgets('刷新在删除${lateRefresh ? '后' : '前'}完成，点歌不得复活已删曲目', (tester) async {
      await open(tester);
      if (!lateRefresh) {
        api.refresh.complete([_b, _a, _c]);
        await tester.pumpAndSettle();
      }
      await removeBravo(tester);
      await tester.tap(find.text('Alpha'));
      await tester.pumpAndSettle();
      if (lateRefresh) {
        api.refresh.complete([_b, _a, _c]);
        await tester.pumpAndSettle();
      }
      expect(player.requested.map((s) => s.id), ['a', 'c']);
      expect(find.text('Bravo'), findsNothing);
      expect(player.requestedOrigin?.id, 'G');
      expect(api.fetches, 1);
    });
  }
}
