import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:lce_music/core/api_client.dart';
import 'package:lce_music/models/music_models.dart';
import 'package:lce_music/services/music_api.dart';

class _RecordingClient extends http.BaseClient {
  _RecordingClient({this.response});

  final Map<String, Object?>? response;
  Uri? lastUri;
  Map<String, String>? lastHeaders;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    lastUri = request.url;
    lastHeaders = request.headers;
    final body = jsonEncode(
      response ??
          {
            'url': ['https://example.com/song.mp3'],
            'hash': 'HASH_ALBUM',
          },
    );
    return http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      200,
      request: request,
      headers: {'content-type': 'application/json'},
    );
  }
}

void main() {
  group('MusicApi.songUrl', () {
    test('不把 hash 等非数字 albumAudioId 传给播放接口', () async {
      final httpClient = _RecordingClient();
      final api = MusicApi(ApiClient(client: httpClient));

      await api.songUrl(
        const Song(
          id: 'HASH_ALBUM',
          title: '专辑歌曲',
          artist: '测试歌手',
          hash: 'HASH_ALBUM',
          albumId: '163970508',
          albumAudioId: 'HASH_ALBUM',
        ),
      );

      final query = httpClient.lastUri!.queryParameters;
      expect(query['album_id'], '163970508');
      expect(query.containsKey('album_audio_id'), isFalse);
    });

    test('保留合法的数字 albumAudioId', () async {
      final httpClient = _RecordingClient();
      final api = MusicApi(ApiClient(client: httpClient));

      await api.songUrl(
        const Song(
          id: 'HASH_SEARCH',
          title: '搜索歌曲',
          artist: '测试歌手',
          hash: 'HASH_SEARCH',
          albumId: '12345',
          albumAudioId: '800050863',
        ),
      );

      final query = httpClient.lastUri!.queryParameters;
      expect(query['album_audio_id'], '800050863');
    });
  });

  group('MusicApi.netEaseSongUrl', () {
    const song = Song(
      id: 'old-cache-id',
      title: '测试网易云曲目',
      artist: '测试歌手',
      hash: 'ne_65766',
      source: SongSource.netease,
    );

    test('按音质请求网关并保留试听时长', () async {
      final client = _RecordingClient(
        response: {
          'code': 200,
          'data': [
            {
              'id': 65766,
              'code': 200,
              'url': 'http://m802.music.126.net/audio.mp3?key=value',
              'freeTrialInfo': {'start': 10, 'end': 40},
            },
          ],
        },
      );
      final api = MusicApi(ApiClient(client: client)..token = 'test-token');
      const levels = {
        AudioQuality.standard: 'standard',
        AudioQuality.high: 'exhigh',
        AudioQuality.lossless: 'lossless',
      };
      for (final quality in levels.keys) {
        final result = await api.netEaseSongUrl(song, quality: quality);

        expect(client.lastUri?.host, 'wyy.music.api.hoilai.cn');
        expect(client.lastUri?.path, '/song/url/v1');
        expect(client.lastUri?.queryParameters, {
          'id': '65766',
          'level': levels[quality],
        });
        expect(client.lastHeaders, isNot(contains('X-Kg-Session-Id')));
        expect(result.url, 'https://m802.music.126.net/audio.mp3?key=value');
        expect(result.trialDuration, const Duration(seconds: 30));
      }
    });

    test('支持整曲，空地址和无效地址按不可播放处理', () async {
      for (final url in ['https://m701.music.126.net/audio.mp3', null, 'bad']) {
        final client = _RecordingClient(
          response: {
            'code': 200,
            'data': [
              {'id': 65766, 'code': 200, 'url': url, 'freeTrialInfo': null},
            ],
          },
        );
        final playUrl = await MusicApi(
          ApiClient(client: client),
        ).netEaseSongUrl(song, quality: AudioQuality.standard);
        expect(playUrl.trialDuration, isNull);
        expect(playUrl.url, url?.startsWith('https:') == true ? url : '');
      }
    });

    test('HTTP 200 的风控业务错误不会被 data 字段掩盖', () async {
      final client = _RecordingClient(response: {'code': -460, 'data': []});
      final api = MusicApi(ApiClient(client: client));

      await expectLater(
        api.netEaseSongUrl(song, quality: AudioQuality.standard),
        throwsA(
          isA<ApiException>().having(
            (error) => error.message,
            'message',
            contains('-460'),
          ),
        ),
      );
    });
  });
}
