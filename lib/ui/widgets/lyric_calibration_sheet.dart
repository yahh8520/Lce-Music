import 'package:flutter/material.dart';

import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import '../app_theme.dart';
import 'toast.dart';

const _step = Duration(milliseconds: 200);

String _seconds(Duration offset) =>
    (offset.inMilliseconds.abs() / 1000).toStringAsFixed(1);

String _description(Duration offset) {
  if (offset == Duration.zero) return '原始时间';
  return '${offset.isNegative ? '提前' : '延后'} ${_seconds(offset)} 秒';
}

Future<void> showLyricCalibrationSheet(
  BuildContext context,
  PlayerController player,
  Song menuSong,
) async {
  final song = player.currentSong;
  if (!context.mounted ||
      song == null ||
      !menuSong.matchesPlaybackTrack(song)) {
    return;
  }
  if (!player.canCalibrateLyrics) {
    Toast.info('当前歌曲暂无可校准的歌词');
    return;
  }

  final original = player.lyricOffset;
  final theme = AppTheme.dark();
  final confirmed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    barrierColor: Colors.black12,
    backgroundColor: theme.colorScheme.surfaceContainer,
    builder: (context) => Theme(
      data: theme,
      child: ListenableBuilder(
        listenable: player,
        builder: (context, _) {
          // 自动切歌或外部切歌时退出，不能把上首的预览应用到新歌。
          if (!identical(player.currentSong, song)) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (context.mounted &&
                  ModalRoute.of(context)?.isCurrent == true) {
                Navigator.pop(context);
              }
            });
            return const SizedBox.shrink();
          }
          return _CalibrationControls(player: player);
        },
      ),
    ),
  );
  if (!identical(player.currentSong, song)) return;
  if (confirmed != true) {
    player.previewLyricOffset(original);
    return;
  }

  final offset = player.lyricOffset;
  try {
    if (await player.saveLyricOffset()) {
      Toast.success(
        offset == Duration.zero
            ? '已恢复默认歌词时间'
            : '已保存 · 歌词${_description(offset)}',
      );
      return;
    }
  } catch (_) {
    // 写入失败时和取消一样恢复本次打开前的时间。
  }
  if (identical(player.currentSong, song)) player.previewLyricOffset(original);
  Toast.error('歌词校准保存失败，请重试');
}

class _CalibrationControls extends StatelessWidget {
  const _CalibrationControls({required this.player});

  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final offset = player.lyricOffset;
    final sign = offset == Duration.zero ? '' : (offset.isNegative ? '−' : '+');
    final subtle = theme.textTheme.bodyMedium?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final narrow = MediaQuery.sizeOf(context).width < 300;

    Widget stepButton(Duration delta) => Expanded(
      child: FilledButton.tonal(
        style: FilledButton.styleFrom(
          backgroundColor: Color.alphaBlend(
            colors.primary.withValues(alpha: .13),
            colors.surfaceContainerHighest,
          ),
          foregroundColor: colors.onSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 4),
        ),
        onPressed: () => player.previewLyricOffset(player.lyricOffset + delta),
        child: Text(_description(delta), textAlign: TextAlign.center),
      ),
    );

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(narrow ? 8 : 20, 0, narrow ? 8 : 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 42),
                  child: Text(
                    '歌词时间校准',
                    style: theme.textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: IconButton(
                    tooltip: '取消校准',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Semantics(
              liveRegion: true,
              child: Text(
                '$sign${_seconds(offset)} 秒',
                style: theme.textTheme.headlineLarge?.copyWith(
                  fontSize: narrow ? 32 : 42,
                  color: colors.primary,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              offset == Duration.zero
                  ? '歌词按原始时间显示'
                  : '歌词将${_description(offset)}显示',
              style: subtle,
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                stepButton(-_step),
                const SizedBox(width: 12),
                stepButton(_step),
              ],
            ),
            const SizedBox(height: 16),
            Text('仅对当前歌曲生效', style: subtle),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: offset == Duration.zero
                        ? null
                        : () => player.previewLyricOffset(Duration.zero),
                    child: const Text('恢复默认'),
                  ),
                ),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('完成'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
