import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lce_music/controllers/auth_controller.dart';
import 'package:lce_music/controllers/player_controller.dart';
import 'package:lce_music/models/music_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lce_music/services/widget_sync_service.dart';

class _Player extends Fake with ChangeNotifier implements PlayerController {
  @override
  Song? currentSong;
  @override
  bool isPlaying = false;
  @override
  Duration get duration => const Duration(minutes: 3);
  @override
  Duration get position => const Duration(seconds: 15);

  void update(Song? song) {
    currentSong = song;
    notifyListeners();
  }
}

class _Auth extends Fake with ChangeNotifier implements AuthController {
  @override
  bool isLoggedIn = true;
  @override
  bool isLiked(Song song) => isLoggedIn && song.hash == 'B';

  void simulateLogout() {
    isLoggedIn = false;
    notifyListeners();
  }
}

/// WidgetSyncService 通道契约测试。
///
/// 验证 Dart 侧通道名与原生 MainActivity 注册一致（kgka_music_hl/widget），
/// 避免 MissingPluginException 被静默吞掉导致小部件状态永远不更新。
void main() {
  testWidgets('小部件合并快速切歌，立即同步收藏、暂停和退出状态', (tester) async {
    const channel = MethodChannel(WidgetSyncService.channelName);
    final messages = <Map<dynamic, dynamic>>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'update') return false;
      messages.add(call.arguments as Map);
      return true;
    });
    final player = _Player();
    final auth = _Auth();
    final service = WidgetSyncService(
      player: player,
      auth: auth,
      canFavorite: (song) => song.source == SongSource.kugou,
    )..start();
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      service.dispose();
      player.dispose();
      auth.dispose();
    });
    const debounce = Duration(milliseconds: 125);
    player.isPlaying = true;
    player.update(const Song(id: '1', hash: 'A', title: '第一首', artist: '甲'));
    player.update(const Song(id: '2', hash: 'B', title: '第二首', artist: '乙'));
    await tester.pump(debounce);
    expect(messages.single['mediaId'], 'B');
    expect(messages.single['liked'], isTrue);
    expect(messages.single['playing'], isTrue);
    expect(messages.single['canFavorite'], isTrue);
    player.update(
      const Song(
        id: '3',
        hash: '',
        title: '第三首',
        artist: '丙',
        source: SongSource.netease,
      ),
    );
    await tester.pump(debounce);
    expect(messages.last['canFavorite'], isFalse);
    player.update(const Song(id: '2', hash: 'B', title: '第二首', artist: '乙'));
    player.isPlaying = false;
    auth.simulateLogout();
    await tester.pump(debounce);
    expect(messages.last['canFavorite'], isFalse);
    expect(messages.last['playing'], isFalse);
    expect(messages.last['liked'], isFalse);
    player.update(null);
    await tester.pump(debounce);
    expect(messages.last['mediaId'], isEmpty);
    expect(messages.last['hasSong'], isFalse);
    service.dispose();
    player.update(null);
    await tester.pump(debounce);
    expect(messages, hasLength(4));
  });

  group('WidgetSyncService 通道契约', () {
    test('Dart 通道名与原生 MainActivity 注册一致', () {
      final kotlin = File(
        'android/app/src/main/kotlin/com/hoilai/mm/music/MainActivity.kt',
      ).readAsStringSync();
      expect(WidgetSyncService.channelName, 'kgka_music_hl/widget');
      expect(kotlin, contains('"${WidgetSyncService.channelName}"'));
    });
  });
}
