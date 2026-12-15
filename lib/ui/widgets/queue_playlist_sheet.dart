import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../core/api_client.dart';
import '../../models/music_models.dart';
import 'favorite_button.dart';
import 'song_artwork.dart';
import 'toast.dart';

Future<void> saveQueueToPlaylist(
  BuildContext context,
  AuthController auth,
  List<Song> queue, {
  required bool favorite,
}) async {
  if (!auth.isLoggedIn) {
    Toast.info('请先登录后再操作');
    return;
  }
  // 按显示顺序去重，混合音源队列在提交前明确告知可写入的数量。
  final hashes = <String>{};
  final songs = queue
      .where(
        (song) =>
            FavoriteAction.canToggle(song) &&
            hashes.add(song.hash.trim().toLowerCase()) &&
            (!favorite || !auth.isLiked(song)),
      )
      .toList();
  if (songs.isEmpty) {
    Toast.info(hashes.isEmpty ? '队列中没有可添加到酷狗歌单的歌曲' : '可收藏的歌曲已全部收藏');
    return;
  }
  final liked = auth.likedPlaylist;
  if (favorite && liked == null) {
    Toast.info('未找到「我喜欢」歌单，请刷新后重试');
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => _QueuePlaylistSheet(
      auth: auth,
      songs: songs,
      skipped: queue.length - songs.length,
      liked: favorite ? liked : null,
    ),
  );
}

class _QueuePlaylistSheet extends StatefulWidget {
  const _QueuePlaylistSheet({
    required this.auth,
    required this.songs,
    required this.skipped,
    this.liked,
  });
  final AuthController auth;
  final List<Song> songs;
  final int skipped;
  final PlaylistSummary? liked;

  @override
  State<_QueuePlaylistSheet> createState() => _QueuePlaylistSheetState();
}

class _QueuePlaylistSheetState extends State<_QueuePlaylistSheet> {
  final _name = TextEditingController();
  late final String? _userId;
  late PlaylistSummary? _target = widget.liked;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _userId = widget.auth.session?.userId;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_target == null && _name.text.trim().isEmpty) {
      setState(() => _error = '请输入歌单名称');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final auth = widget.auth;
    final songs = widget.songs;
    try {
      if (_userId != auth.session?.userId) throw ApiException('账号已切换，请重新打开');
      // 创建成功后只重试写入，避免因部分失败重复创建歌单。
      final target = _target ??= await auth.createPlaylistForQueue(_name.text);
      await auth.addSongsToPlaylist(target, songs);
      if (!mounted) return;
      if (_userId != auth.session?.userId) throw ApiException('账号已切换，请刷新歌单查看');
      Navigator.of(context).pop();
      Toast.success('已提交 ${songs.length} 首到「${target.title}」');
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error is ApiException ? error.message : '操作失败，请稍后重试';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final songs = widget.songs;
    final favorite = widget.liked != null;
    final created = !favorite && _target != null;
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_busy,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            22,
            0,
            22,
            MediaQuery.viewInsetsOf(context).bottom + 20,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                favorite ? '收藏全部' : '保存为新歌单',
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                favorite
                    ? '将 ${songs.length} 首歌曲添加到「我喜欢」'
                    : '按当前队列顺序保存 ${songs.length} 首歌曲',
              ),
              if (widget.skipped > 0)
                Text(
                  '跳过 ${widget.skipped} 首重复${favorite ? "、已收藏" : ""}或暂不支持的歌曲',
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              const SizedBox(height: 16),
              ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                tileColor: colors.surfaceContainerHigh,
                leading: SongArtwork(song: songs.first, size: 48),
                title: Text(
                  songs.take(3).map((s) => s.title).join('、'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text('共 ${songs.length} 首'),
              ),
              if (!favorite)
                TextField(
                  controller: _name,
                  enabled: !_busy && !created,
                  maxLength: 40,
                  decoration: const InputDecoration(
                    labelText: '歌单名称',
                    hintText: '请输入歌单名称',
                    counterText: '',
                  ),
                  onSubmitted: (_) => _submit(),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    '${created ? "歌单已创建，歌曲未保存。" : ""}$_error',
                    style: TextStyle(color: colors.error),
                  ),
                ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy
                          ? null
                          : () => Navigator.of(context).pop(),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: Text(
                        _busy
                            ? '提交中…'
                            : favorite
                            ? '确认收藏'
                            : created
                            ? '重试添加'
                            : '创建并保存',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
