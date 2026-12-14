import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/playback_feedback.dart';
import 'toast.dart';

void showPlaybackFeedback(
  PlaybackFeedback feedback, {
  VoidCallback? openNetEase,
}) {
  final details = feedback.details;
  Toast.show(
    feedback.message,
    type: feedback.skipped ? ToastType.info : ToastType.error,
    duration: const Duration(seconds: 8),
    action: details == null
        ? null
        : (
            label: '查看详情',
            onPressed: () => _showDetails(feedback, details, openNetEase),
          ),
  );
}

void _showDetails(
  PlaybackFeedback feedback,
  String details,
  VoidCallback? openNetEase,
) {
  final context = Toast.navigatorKey.currentContext;
  if (context == null) return;
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(feedback.skipped ? '已跳过歌曲' : '播放失败'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(feedback.message),
          const SizedBox(height: 16),
          Text('错误详情', style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 8),
          SelectableText(details, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
      actions: [
        if (openNetEase != null)
          TextButton(onPressed: openNetEase, child: const Text('在网易云打开')),
        TextButton.icon(
          icon: const Icon(Icons.copy_rounded, size: 16),
          label: const Text('复制错误信息'),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: details));
            Toast.success('已复制错误信息');
          },
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}
