import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lce_music/core/api_client.dart';
import 'package:lce_music/models/music_models.dart';
import 'package:lce_music/models/playback_feedback.dart';
import 'package:lce_music/ui/widgets/playback_feedback.dart';
import 'package:lce_music/ui/widgets/toast.dart';

void main() {
  test('常见播放错误转换成中文提示，保留原始异常', () {
    for (final (error, reason) in [
      (TimeoutException('timeout'), '超时'),
      (const SocketException('offline'), '网络连接失败'),
      (const FileSystemException('missing'), '读取音频文件'),
      (ApiException('Unauthorized', statusCode: 401), '登录'),
      (StateError('暂时无法取得音频焦点，请稍后重试'), '音频被占用'),
      (Exception('unknown'), '播放失败'),
    ]) {
      final feedback = PlaybackFeedback.failure(error);
      expect(feedback.message, contains(reason));
      expect(feedback.details, error.toString());
    }
  });

  testWidgets('提示显示中文，详情支持复制原始信息并保留网易云入口', (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? copied;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      MaterialApp(navigatorKey: Toast.navigatorKey, home: const Scaffold()),
    );
    const song = Song(
      id: '1',
      title: '歌曲',
      artist: '歌手',
      hash: 'A',
      source: SongSource.netease,
    );
    final error = TimeoutException('upstream timed out');
    final feedback = PlaybackFeedback.failure(error, song: song);
    var opened = false;
    showPlaybackFeedback(feedback, openNetEase: () => opened = true);
    await tester.pumpAndSettle();
    expect(find.text(feedback.message), findsOneWidget);
    expect(find.text(error.toString()), findsNothing);
    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    expect(find.text(error.toString()), findsOneWidget);
    await tester.tap(find.text('在网易云打开'));
    expect(opened, isTrue);
    await tester.tap(find.text('复制错误信息'));
    await tester.pumpAndSettle();
    expect(copied, error.toString());
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
}
