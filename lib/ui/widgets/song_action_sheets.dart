import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../design_tokens.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../controllers/theme_controller.dart';
import '../../core/api_client.dart';
import '../../models/music_models.dart';
import 'artwork.dart';
import 'song_artwork.dart';
import 'toast.dart';

class SongSheetAction {
  const SongSheetAction({
    required this.icon,
    required this.title,
    this.subtitle,
    this.danger = false,
    this.isGrid = false,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool danger;
  final bool isGrid;
  final FutureOr<void> Function() onTap;
}

Future<void> showSongActionSheet({
  required BuildContext context,
  required Song song,
  required List<SongSheetAction> actions,
}) {
  final isLandscape = MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height;
  // 左侧滑入弹窗是车机专属交互，普通横屏用标准底部弹窗。
  final isCarMode = isLandscape && ThemeController.instance.carModeEnabled;

  if (isCarMode) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerLeft,
          child: Container(
            margin: const EdgeInsets.only(left: 24, top: 24, bottom: 24),
            width: 320,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(AppRadius.lg),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.2),
                  blurRadius: 15,
                  offset: const Offset(5, 5),
                ),
              ],
            ),
            child: _buildCarActionDialogContent(context, song, actions),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(-1.0, 0.0),
            end: Offset.zero,
          ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
          child: child,
        );
      },
    );
  }

  final gridActions = actions.where((a) => a.isGrid).toList();
  final listActions = actions.where((a) => !a.isGrid).toList();

  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    builder: (sheetContext) {
      final colorScheme = Theme.of(sheetContext).colorScheme;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Song info
                Row(
                  children: [
                    SongArtwork(song: song, size: 52, borderRadius: 10),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(sheetContext).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            song.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(sheetContext).textTheme.bodyMedium
                                ?.copyWith(color: colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '分享歌曲',
                      icon: const Icon(Icons.share_outlined),
                      onPressed: () {
                        Navigator.of(sheetContext).pop();
                        final shareText = '🎵 推荐歌曲：《${song.title}》 - ${song.artist}'
                            '${song.albumName != null && song.albumName!.isNotEmpty ? '（专辑：${song.albumName}）' : ''}\n'
                            '来自 Lce Music';
                        Clipboard.setData(ClipboardData(text: shareText));
                        Toast.success('已复制歌曲分享信息到剪贴板');
                      },
                    ),
                  ],
                ),
                // Actions card (grid + list in one unified card)
                if (gridActions.isNotEmpty || listActions.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Material(
                    color: colorScheme.surfaceContainer,
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Grid actions (icon + text, 3-column grid)
                        if (gridActions.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 10,
                              horizontal: 12,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (var row = 0;
                                    row * 3 < gridActions.length;
                                    row++)
                                  Row(
                                    children: [
                                      for (var col = 0; col < 3; col++)
                                        Expanded(
                                          child: row * 3 + col < gridActions.length
                                              ? _GridItem(
                                                  action: gridActions[row * 3 + col],
                                                )
                                              : const SizedBox.shrink(),
                                        ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                        // Divider between grid and list
                        if (gridActions.isNotEmpty && listActions.isNotEmpty)
                          const Divider(height: 1, indent: 16, endIndent: 16),
                        // List actions
                        for (var index = 0;
                            index < listActions.length;
                            index++) ...[
                          _SongActionTile(action: listActions[index]),
                          if (index != listActions.length - 1)
                            const Divider(height: 1, indent: 58),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _GridItem extends StatelessWidget {
  const _GridItem({required this.action});

  final SongSheetAction action;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final color = action.danger ? colorScheme.error : colorScheme.onSurface;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        Navigator.of(context).pop();
        Future<void>.delayed(
          const Duration(milliseconds: 120),
          () => action.onTap(),
        );
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: .6),
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Icon(action.icon, color: color, size: 21),
          ),
          const SizedBox(height: 5),
          Text(
            action.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
                fontSize: 12,
              ),
            ),
            if (action.subtitle != null)
              Text(
                action.subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontSize: 10,
                ),
              ),
          ],
        ),
    );
  }
}

Future<void> showAddToPlaylistSheet({
  required BuildContext context,
  required AuthController auth,
  required Song song,
}) async {
  final picked = await _pickPlaylist(context, auth);
  if (picked == null || !context.mounted) return;

  try {
    await auth.addSongToPlaylist(picked, song);
    if (auth.errorMessage != null) {
      throw Exception(auth.errorMessage);
    }
    Toast.success('已添加到 ${picked.title}');
  } catch (error) {
    Toast.error('添加失败：$error');
  }
}

/// 用同一个歌单选择器提交多首歌曲，取消或失败时保留页面上的选择。
Future<bool> showAddSongsToPlaylistSheet({
  required BuildContext context,
  required AuthController auth,
  required List<Song> songs,
}) async {
  if (!auth.isLoggedIn) {
    Toast.info('请先登录后再添加歌曲');
    return false;
  }
  final eligible = songs
      .where(
        (song) => song.source == SongSource.kugou && song.hash.trim().isNotEmpty,
      )
      .toList();
  if (eligible.isEmpty) {
    Toast.info('所选歌曲暂不支持添加到歌单');
    return false;
  }

  final picked = await _pickPlaylist(context, auth);
  if (picked == null || !context.mounted) return false;
  try {
    await auth.addSongsToPlaylist(picked, eligible);
    final skipped = songs.length - eligible.length;
    final suffix = skipped == 0 ? '' : '，跳过 $skipped 首暂不支持的歌曲';
    Toast.success('已提交到 ${picked.title}$suffix');
    return true;
  } on ApiException catch (error) {
    Toast.error(error.message);
    return false;
  } catch (error) {
    Toast.error('添加失败：$error');
    return false;
  }
}

Future<PlaylistSummary?> _pickPlaylist(
  BuildContext context,
  AuthController auth,
) {
  final playlists = auth.createdPlaylists
      .where((playlist) => playlist.listId?.isNotEmpty == true)
      .toList();
  return showModalBottomSheet<PlaylistSummary>(
    context: context,
    showDragHandle: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    builder: (sheetContext) {
      final colorScheme = Theme.of(sheetContext).colorScheme;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '添加到歌单',
                style: Theme.of(
                  sheetContext,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 12),
              if (playlists.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    '还没有可添加的歌单',
                    style: Theme.of(sheetContext).textTheme.bodyMedium
                        ?.copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                )
              else
                Flexible(
                  child: Material(
                    color: Colors.transparent,
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: playlists.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 4),
                      itemBuilder: (context, index) {
                        final playlist = playlists[index];
                        return ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppRadius.lg),
                          ),
                          leading: Artwork(
                            url: playlist.coverUrl,
                            size: 46,
                            borderRadius: 9,
                          ),
                          title: Text(
                            playlist.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text('${playlist.songCount ?? 0} 首歌'),
                          onTap: () => Navigator.of(context).pop(playlist),
                        );
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// 按独立下载音质批量入队，分开反馈取消、跳过与失败数量。
Future<bool> queueSongDownloadsWithFeedback({
  required PlayerController player,
  required List<Song> songs,
}) async {
  final downloads = player.downloadController;
  if (downloads == null) {
    Toast.error('下载功能不可用');
    return false;
  }
  if (songs.isEmpty) return false;
  try {
    final result = await downloads.enqueueBatch(songs, player.downloadQuality);
    final message = [
      if (result.enqueued > 0) '已加入下载队列 ${result.enqueued} 首',
      if (result.skipped > 0) '跳过 ${result.skipped} 首（已下载或下载中）',
      if (result.cancelled > 0) '已取消 ${result.cancelled} 首',
      if (result.failed > 0) '入队失败 ${result.failed} 首',
    ].join('，');
    if (result.failed > 0 && result.enqueued == 0) {
      Toast.error(message);
    } else if (result.enqueued == result.total) {
      Toast.success(message);
    } else {
      Toast.info(message);
    }
    // 失败和取消的任务仍需保留选择，便于用户再次操作。
    return result.failed == 0 && result.cancelled == 0;
  } catch (_) {
    Toast.error('加入下载队列失败');
    return false;
  }
}

Future<void> addSongToQueueWithFeedback({
  required BuildContext context,
  required PlayerController player,
  required Song song,
}) async {
  try {
    final added = await player.addToQueue(song);
    if (!added) {
      Toast.info('当前歌曲已在播放中');
      return;
    }
    final expected = player.queue;
    Toast.show(
      '已设为下一首播放',
      duration: const Duration(seconds: 4),
      action: (
        label: '撤销',
        onPressed: () async {
          try {
            if (!await player.undoQueueNext(expected)) {
              Toast.info('播放队列已变化，无法撤销');
            }
          } catch (_) {
            Toast.error('撤销失败，请稍后重试');
          }
        },
      ),
    );
  } catch (error) {
    Toast.error('添加失败：$error');
  }
}

class _SongActionTile extends StatelessWidget {
  const _SongActionTile({required this.action});

  final SongSheetAction action;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final color = action.danger ? colorScheme.error : colorScheme.onSurface;
    return ListTile(
      leading: Icon(action.icon, color: color),
      title: Text(action.title, style: TextStyle(color: color)),
      subtitle: action.subtitle == null ? null : Text(action.subtitle!),
      onTap: () {
        Navigator.of(context).pop();
        Future<void>.delayed(
          const Duration(milliseconds: 120),
          () => action.onTap(),
        );
      },
    );
  }
}

Widget _buildCarActionDialogContent(
  BuildContext context,
  Song song,
  List<SongSheetAction> actions,
) {
  final colorScheme = Theme.of(context).colorScheme;
  return Material(
    color: Colors.transparent,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
                style: IconButton.styleFrom(
                  backgroundColor: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Flexible(
            child: GridView.builder(
              shrinkWrap: true,
              itemCount: actions.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.35,
              ),
              itemBuilder: (context, index) {
                final action = actions[index];
                return _CarGridActionItem(action: action);
              },
            ),
          ),
        ],
      ),
    ),
  );
}

class _CarGridActionItem extends StatelessWidget {
  const _CarGridActionItem({required this.action});

  final SongSheetAction action;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final color = action.danger ? colorScheme.error : colorScheme.onSurface;

    return Material(
      color: colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          Navigator.of(context).pop();
          Future<void>.delayed(
            const Duration(milliseconds: 120),
            () => action.onTap(),
          );
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(action.icon, color: color, size: 22),
              const SizedBox(height: 6),
              Text(
                action.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
              if (action.subtitle != null)
                Text(
                  action.subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontSize: 9,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
