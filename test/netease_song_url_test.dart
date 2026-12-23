import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lce_music/core/api_client.dart';
import 'package:lce_music/models/music_models.dart';
import 'package:lce_music/services/music_api.dart';

http.Response jsonResponse(Object body) {
  return http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

MusicApi apiWyy(Future<http.Response> Function(Uri) handler) {
  return MusicApi(
    ApiClient(client: MockClient((request) => handler(request.url))),
  );
}

void main() {
  group('NetEaseSong fee 与 VIP 标识', () {
    test('fee=1/4 标记 needsVip，fee=0/8 不标', () {
      NetEaseSong vipSong(Object? fee) => NetEaseSong.fromJson({
        'id': 1,
        'name': 'T',
        'ar': [{}],
        'al': {},
        'dt': 1000,
        'fee': fee,
      });
      expect(vipSong(1).needsVip, isTrue);
      expect(vipSong(4).needsVip, isTrue);
      expect(vipSong(0).needsVip, isFalse, reason: '免费曲不标');
      expect(vipSong(8).needsVip, isFalse, reason: '无版权曲解析不到地址，不发 VIP 标');
      expect(vipSong(null).needsVip, isFalse, reason: '未知费用不误标');
    });

    test('fee 也可来自 privilege.fee（部分代理形态）', () {
      final song = NetEaseSong.fromJson({
        'id': 2,
        'name': 'T2',
        'ar': [],
        'al': {},
        'dt': 1000,
        'privilege': {'fee': 1},
      });
      expect(song.fee, 1);
      expect(song.toSong().needsVip, isTrue);
    });

    test('toSong 携带 needsVip 到 Song', () {
      final song = NetEaseSong.fromJson({
        'id': 3,
        'name': 'T3',
        'ar': [],
        'al': {},
        'dt': 1000,
        'fee': 1,
      }).toSong();
      expect(song.needsVip, isTrue);
    });

    test('needsVip 在复制和缓存往返后保持', () {
      final song = NetEaseSong.fromJson({
        'id': 4,
        'name': 'T4',
        'ar': [],
        'al': {},
        'dt': 1000,
        'fee': 4,
      }).toSong();

      expect(song.copyWith().needsVip, isTrue);
      expect(Song.fromCache(song.toCache()).needsVip, isTrue);
    });
  });

  const song = Song(
    id: '7',
    title: '测试歌曲',
    artist: '歌手',
    hash: 'ne_7',
    source: SongSource.netease,
  );
  MusicApi withTrack(Map<String, Object?> values) => apiWyy((uri) async {
    expect(uri.path, '/song/url/v1');
    expect(uri.queryParameters['id'], '7');
    return jsonResponse({
      'code': 200,
      'data': [
        {
          'id': 7,
          'code': 200,
          'url': 'http://m801.music.126.net/full.mp3',
          'br': 128000,
          'type': 'mp3',
          ...values,
        },
      ],
    });
  });

  test('完整资源统一 HTTPS，保留实际码率与格式', () async {
    final result = await withTrack({}).neteaseSongUrlDetailed(song);
    expect(result.playUrl?.url, 'https://m801.music.126.net/full.mp3');
    expect(result.playUrl?.actualBr, 128000);
    expect(result.playUrl?.actualFormat, 'mp3');
    expect(result.playUrl?.actualQualityLabel, '128K');
  });

  test('试听可播放并保留时长，不能当作完整歌曲下载', () async {
    final api = withTrack({
      'freeTrialInfo': {'start': 5, 'end': 35},
    });
    final playback = await api.netEaseSongUrl(song, quality: AudioQuality.high);
    expect(playback.url, isNotEmpty);
    expect(playback.trialDuration, const Duration(seconds: 30));
    final download = await api.neteaseSongUrlDetailed(song);
    expect(download.failure, NeteaseUrlFailure.vipOrTrial);
    expect(download.playUrl, isNull);
  });

  test('拒绝错误歌曲、外部域名及非 HTTP 地址', () async {
    for (final bad in [
      {'id': 8},
      {'id': null},
      {'url': 'https://m.music.126.net.example.org/track.mp3'},
      {'url': 'file:///tmp/track.mp3'},
    ]) {
      final result = await withTrack(bad).neteaseSongUrlDetailed(song);
      expect(result.failure, NeteaseUrlFailure.invalidResponse);
      expect(result.playUrl, isNull);
    }
  });

  test('区分没有可用资源与代理异常', () async {
    final unavailable = await withTrack({
      'url': null,
    }).neteaseSongUrlDetailed(song);
    expect(unavailable.failure, NeteaseUrlFailure.unavailable);
    final api = apiWyy((uri) async => jsonResponse({'code': 502}));
    expect(
      (await api.neteaseSongUrlDetailed(song)).failure,
      NeteaseUrlFailure.network,
    );
  });
}
