import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';

import '../core/api_client.dart';
import 'music_models.dart';

class PlaybackFeedback {
  const PlaybackFeedback(
    this.message, {
    this.details,
    this.song,
    this.skipped = false,
  });

  final String message;
  final String? details;
  final Song? song;
  final bool skipped;

  factory PlaybackFeedback.failure(Object error, {Song? song}) {
    final raw = error.toString();
    final reason = switch (error) {
      TimeoutException() => '连接超时，请稍后重试',
      HandshakeException() => '无法建立安全连接，请检查网络后重试',
      SocketException() || http.ClientException() => '网络连接失败，请检查网络后重试',
      FileSystemException() => '无法读取音频文件，请检查文件是否存在',
      PlayerException() => '音频加载失败，请重试或切换音质',
      ApiException(statusCode: 401) => '登录已失效，请重新登录',
      ApiException(statusCode: 403) => '暂时没有播放权限，请检查账号或切换音质',
      ApiException(statusCode: 404) => '未找到音频资源，请切换音质或音源',
      ApiException() => '音乐服务请求失败，请稍后重试',
      _ when raw.contains('音频焦点') => '音频被占用，请稍后重试',
      _ when raw.contains('没有可播放地址') => '没有可用的播放地址，请切换音质或音源',
      _ => '播放失败，请稍后重试',
    };
    return PlaybackFeedback(
      song == null ? reason : '《${song.title}》$reason',
      details: raw,
      song: song,
    );
  }

  factory PlaybackFeedback.sequence(
    List<PlaybackFeedback> failures, {
    required bool stopped,
  }) {
    final count = failures.length;
    return PlaybackFeedback(
      stopped
          ? (count == 1 ? '歌曲无法播放，已停止' : '连续 $count 首歌曲无法播放，已停止')
          : '已跳过 $count 首无法播放的歌曲',
      details: failures
          .map((item) => '${item.message}\n${item.details}')
          .join('\n\n'),
      song: stopped ? failures.last.song : null,
      skipped: !stopped,
    );
  }
}
