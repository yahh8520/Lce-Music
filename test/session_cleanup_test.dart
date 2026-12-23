import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lce_music/controllers/auth_controller.dart';
import 'package:lce_music/core/api_client.dart';
import 'package:lce_music/models/music_models.dart';
import 'package:lce_music/services/cache_service.dart';
import 'package:lce_music/services/music_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('退出后不能用旧账号的最近收听或私人 FM 补充队列', () async {
    final pending = Completer<http.Response>();
    final client = ApiClient(client: MockClient((_) => pending.future));
    addTearDown(client.close);
    final api = MusicApi(client);
    final requests = [api.latestListenSongs(), api.personalFm()];
    final checks = requests
        .map((f) => expectLater(f, throwsA(isA<ApiException>())))
        .toList();
    api.setSession(null);
    pending.complete(http.Response('{}', 200));
    await Future.wait(checks);
  });

  test('直接切换账号时，旧请求的响应头不能替换新账号的会话', () async {
    final pending = Completer<http.Response>();
    final client = ApiClient(client: MockClient((_) => pending.future));
    addTearDown(client.close);
    final api = MusicApi(client)
      ..setSession(
        const LoginSession(userId: '1', token: 'first', sessionId: 'old'),
      );
    final check = expectLater(api.userDetail(), throwsA(isA<ApiException>()));
    api.setSession(
      const LoginSession(userId: '2', token: 'second', sessionId: 'new'),
    );
    pending.complete(
      http.Response('{}', 200, headers: {'x-kg-session-id': 'late'}),
    );
    await check;
    expect(client.sessionId, 'new');
    expect(client.token, 'second');
  });

  test('旧账号退出响应迟到时，保留新账号的登录凭据', () async {
    SharedPreferences.setMockInitialValues({});
    final pending = Completer<http.Response>();
    final client = ApiClient(
      client: MockClient((request) async {
        if (request.url.path == '/login/logout') return pending.future;
        return http.Response('{}', 200);
      }),
    );
    addTearDown(client.close);
    const first = LoginSession(userId: '1', token: 'first', sessionId: 'old');
    final api = MusicApi(client)..setSession(first);
    final auth = AuthController(api, CacheService())..session = first;
    addTearDown(auth.dispose);
    await auth.vipClaim.setAutoEnabled(false);
    final signingOut = auth.logout();
    await auth.loginWithSession(
      const LoginSession(
        userId: '2',
        token: 'second',
        t1: 'valid',
        sessionId: 'new',
      ),
    );
    pending.complete(http.Response('{}', 200));
    await signingOut;
    expect(auth.session?.userId, '2');
    expect(client.sessionId, 'new');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('ka_music_token'), 'second');
    expect(prefs.getString('ka_music_session_id'), 'new');
  });

  test('退出后旧刷新结果不能重新写入内存会话或凭据', () async {
    SharedPreferences.setMockInitialValues({
      'ka_music_session_id': 'old',
      'ka_music_user_id': '7',
      'ka_music_token': 'oldToken',
    });
    final pending = Completer<http.Response>();
    final started = Completer<void>();
    final client = ApiClient(
      client: MockClient((request) async {
        if (request.url.path == '/login/token') {
          started.complete();
          return pending.future;
        }
        return http.Response('{}', 200);
      }),
    );
    addTearDown(client.close);
    final auth = AuthController(MusicApi(client), CacheService());
    addTearDown(auth.dispose);
    final restoring = auth.restore();
    await started.future;
    await auth.logout();
    pending.complete(
      http.Response(
        '{"token":"late","userid":"7"}',
        200,
        headers: {'x-kg-session-id': 'late'},
      ),
    );
    await restoring;
    expect(client.sessionId, isNull);
    expect(auth.isLoggedIn, isFalse);
    expect(
      (await SharedPreferences.getInstance()).getString('ka_music_token'),
      isNull,
    );
  });

  test('刷新返回另一账号时清除旧会话和原账号镜像，冷启动不再复用', () async {
    SharedPreferences.setMockInitialValues({
      'ka_music_session_id': 'old',
      'ka_music_user_id': '7',
      'ka_music_token': 'oldToken',
      'ka_music_cached_playlists_7': '[]',
      'ka_music_playlist_empty_count_7': 1,
    });
    var requests = 0;
    final client = ApiClient(
      client: MockClient((request) async {
        requests++;
        return http.Response('{"token":"new","userid":"8"}', 200);
      }),
    );
    addTearDown(client.close);
    final auth = AuthController(MusicApi(client), CacheService());
    addTearDown(auth.dispose);
    await auth.restore();
    expect(auth.isLoggedIn, isFalse);
    expect(client.sessionId, isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), isEmpty);
    await auth.restore();
    expect(requests, 1);
  });
}
