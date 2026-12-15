import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import 'favorite_button.dart';
import 'marquee_text.dart';
import 'queue_playlist_sheet.dart';
import 'scroll_to_list_row.dart';
import 'song_action_sheets.dart';
import 'song_artwork.dart';
import 'toast.dart';

class PlayerQueueView extends StatefulWidget {
  const PlayerQueueView({
    super.key,
    required this.player,
    required this.auth,
    this.onSongSelected,
  });

  final PlayerController player;
  final AuthController auth;
  final VoidCallback? onSongSelected;

  @override
  State<PlayerQueueView> createState() => _PlayerQueueViewState();
}

class _PlayerQueueViewState extends State<PlayerQueueView> {
  final _scrollController = ScrollController();
  final _listKey = GlobalKey();
  final _search = TextEditingController();
  bool _editing = false;
  bool _searching = false;
  int? _revealed;
  String _query = '';
  List<Song>? _filteredQueue;
  List<int>? _matches;
  PlayerController get player => widget.player;

  @override
  void dispose() {
    _scrollController.dispose();
    _search.dispose();
    super.dispose();
  }

  void _locate() {
    if (!mounted) return;
    scrollToListRow(
      controller: _scrollController,
      listKey: _listKey,
      index: player.currentIndex,
    );
  }

  void _changeSearch(bool enabled) {
    _search.clear();
    _filter('');
    setState(() => _searching = enabled);
  }

  void _filter(String text) {
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    setState(() {
      _revealed = null;
      _query = text.trim().toLowerCase();
      _filteredQueue = null;
    });
  }

  Future<void> _clear() async {
    final queue = player.queue;
    final song = player.currentSong;
    if (song == null || queue.length <= 1) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        icon: Icon(
          Icons.delete_outline_rounded,
          color: Theme.of(context).colorScheme.error,
          size: 32,
        ),
        title: const Text('清空播放队列？', textAlign: TextAlign.center),
        content: Text(
          '将移除其他 ${queue.length - 1} 首歌曲，\n保留当前歌曲《${song.title}》。\n原歌单不受影响。',
          textAlign: TextAlign.center,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认清空'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    if (!identical(queue, player.queue) ||
        !identical(song, player.currentSong)) {
      Toast.info('播放队列已变化，请重新确认');
      return;
    }
    setState(() {
      _editing = false;
      _revealed = null;
    });
    await player.clearQueueKeepingCurrent();
    Toast.success('已保留当前歌曲');
  }

  void _remove(int index, Song song) {
    if (!mounted ||
        index >= player.queue.length ||
        !identical(player.queue[index], song)) {
      return;
    }
    setState(() => _revealed = null);
    unawaited(player.removeQueueSong(index));
  }

  void _actions(int index, Song song) {
    final queue = player.queue;
    final active = index == player.currentIndex;
    showSongActionSheet(
      context: context,
      song: song,
      actions: [
        if (!active)
          SongSheetAction(
            icon: Icons.skip_next_rounded,
            title: '下一首播放',
            subtitle: '随机播放时也会优先播放这首歌',
            onTap: () async {
              if (!mounted || !identical(queue, player.queue)) return;
              if (_searching) _changeSearch(false);
              await addSongToQueueWithFeedback(
                context: context,
                player: player,
                song: song,
              );
              if (mounted) {
                WidgetsBinding.instance.addPostFrameCallback((_) => _locate());
              }
            },
          ),
        SongSheetAction(
          icon: Icons.playlist_add_rounded,
          title: '添加到歌单',
          onTap: () async {
            if (!mounted) return;
            await showAddSongsToPlaylistSheet(
              context: context,
              auth: widget.auth,
              songs: [song],
            );
          },
        ),
        if (!active)
          SongSheetAction(
            icon: Icons.delete_outline_rounded,
            title: '从队列移除',
            danger: true,
            onTap: () => _remove(index, song),
          ),
      ],
    );
  }

  String get _source {
    if (player.isPersonalFmActive) return '来自私人 FM';
    final origin = player.queueOrigin;
    if (origin == null) return '临时队列';
    final type = origin.isRank
        ? '排行榜'
        : origin.isAlbum
        ? '专辑'
        : '歌单';
    final title = origin.title?.trim() ?? '';
    return title.isEmpty ? '来自$type' : '来自$type · $title';
  }

  Widget _header(BuildContext context, bool compact) {
    final colors = Theme.of(context).colorScheme;
    final clear = TextButton(
      onPressed: player.queue.length > 1 && player.currentSong != null
          ? _clear
          : null,
      style: TextButton.styleFrom(
        foregroundColor: _editing ? colors.error : colors.onSurface,
        minimumSize: const Size(44, 40),
        padding: const EdgeInsets.all(4),
      ),
      child: const Text('清空'),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text.rich(
                      TextSpan(
                        text: '播放队列  ',
                        children: [
                          TextSpan(
                            text: '${player.queue.length} 首',
                            style: TextStyle(
                              color: colors.onSurfaceVariant,
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                      style: TextStyle(
                        fontSize: compact ? 18 : 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
              if (_editing)
                TextButton(
                  onPressed: () => setState(() => _editing = false),
                  child: const Text('完成'),
                )
              else ...[
                IconButton(
                  tooltip: '搜索队列',
                  onPressed: () => _changeSearch(true),
                  icon: const Icon(Icons.search_rounded),
                ),
                IconButton(
                  tooltip: '定位到当前歌曲',
                  onPressed: player.currentIndex < 0 ? null : _locate,
                  icon: const Icon(Icons.my_location_rounded, size: 21),
                ),
                clear,
              ],
            ],
          ),
          if (!compact)
            Padding(
              padding: const EdgeInsets.only(left: 6, bottom: 6),
              child: Text(
                _source,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
              ),
            ),
          if (_editing)
            Row(
              children: [
                const SizedBox(width: 6),
                const Icon(Icons.drag_handle_rounded, size: 20),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text(
                    '长按歌曲可拖动排序',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                clear,
              ],
            )
          else
            LayoutBuilder(
              builder: (_, bounds) => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: bounds.maxWidth),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton.icon(
                        onPressed: player.isPersonalFmActive
                            ? null
                            : player.cyclePlaybackMode,
                        icon: Icon(
                          player.isPersonalFmActive
                              ? Icons.radio_rounded
                              : switch (player.playbackMode) {
                                  PlaybackMode.shuffle => Icons.shuffle_rounded,
                                  PlaybackMode.singleLoop =>
                                    Icons.repeat_one_rounded,
                                  PlaybackMode.playlistLoop =>
                                    Icons.repeat_rounded,
                                },
                          size: 19,
                        ),
                        label: Text(
                          player.isPersonalFmActive
                              ? '私人 FM'
                              : player.playbackModeLabel,
                        ),
                      ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: colors.onSurface,
                        ),
                        onPressed: () => saveQueueToPlaylist(
                          context,
                          widget.auth,
                          player.queue,
                          favorite: true,
                        ),
                        icon: const Icon(
                          Icons.favorite_border_rounded,
                          size: 18,
                        ),
                        label: const Text('收藏全部'),
                      ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: colors.onSurface,
                        ),
                        onPressed: () => setState(() {
                          _editing = true;
                          _revealed = null;
                        }),
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: const Text('编辑'),
                      ),
                      if (compact) _saveButton(),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _saveButton() => OutlinedButton.icon(
    onPressed: () => saveQueueToPlaylist(
      context,
      widget.auth,
      player.queue,
      favorite: false,
    ),
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(0, 46),
      backgroundColor: Theme.of(
        context,
      ).colorScheme.primary.withValues(alpha: .1),
    ),
    icon: const Icon(Icons.playlist_add_rounded),
    label: const Text('保存为新歌单'),
  );

  Widget _searchHeader(int count) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 8, 8, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                autofocus: true,
                controller: _search,
                textInputAction: TextInputAction.search,
                onChanged: _filter,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '搜索歌曲、歌手',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除搜索',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () {
                            _search.clear();
                            _filter('');
                          },
                        ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(28),
                  ),
                ),
              ),
            ),
            TextButton(
              onPressed: () => _changeSearch(false),
              child: const Text('取消'),
            ),
          ],
        ),
        if (_query.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              '在当前队列的 ${player.queue.length} 首歌中找到 $count 首',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    ),
  );

  Widget _highlight(String text) {
    if (_query.isEmpty) {
      return Text(text, maxLines: 1, overflow: TextOverflow.ellipsis);
    }
    final matches = RegExp(
      RegExp.escape(_query),
      caseSensitive: false,
    ).allMatches(text);
    var start = 0;
    final spans = <InlineSpan>[];
    for (final match in matches) {
      spans.add(TextSpan(text: text.substring(start, match.start)));
      spans.add(
        TextSpan(
          text: match[0],
          style: TextStyle(
            color: Theme.of(context).colorScheme.primary,
            fontWeight: FontWeight.bold,
          ),
        ),
      );
      start = match.end;
    }
    spans.add(TextSpan(text: text.substring(start)));
    return Text.rich(
      TextSpan(children: spans),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget _tile(int index, int current, List<Song> queue, bool narrow) {
    final song = queue[index];
    final active = index == current;
    final colors = Theme.of(context).colorScheme;
    final revealed = index == _revealed && !active;
    final tile = Material(
      color: active
          ? colors.primary.withValues(alpha: .14)
          : revealed
          ? colors.surfaceContainerHigh
          : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 10),
        horizontalTitleGap: 10,
        selected: active,
        leading: narrow && !_editing
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_editing)
                    const Padding(
                      padding: EdgeInsets.only(right: 10, top: 12, bottom: 12),
                      child: Icon(Icons.drag_handle_rounded, size: 20),
                    ),
                  if (!narrow)
                    SongArtwork(song: song, size: 44, borderRadius: 9),
                ],
              ),
        title: Row(
          children: [
            if (active) ...[
              Icon(
                player.isPlaying
                    ? Icons.equalizer_rounded
                    : Icons.pause_rounded,
                size: 18,
                color: colors.primary,
              ),
              const SizedBox(width: 5),
            ],
            Flexible(
              child: active && _query.isEmpty
                  ? MarqueeText(
                      text: song.title,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: colors.primary,
                      ),
                    )
                  : _highlight(song.title),
            ),
            if (!active && player.isQueuedNext(song))
              if (narrow)
                Icon(
                  Icons.skip_next_rounded,
                  size: 18,
                  color: colors.primary,
                  semanticLabel: '下一首',
                )
              else
                Container(
                  margin: const EdgeInsets.only(left: 5),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: colors.primary.withValues(alpha: .5),
                    ),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    '下一首',
                    style: TextStyle(fontSize: 11, color: colors.primary),
                  ),
                ),
          ],
        ),
        subtitle: _highlight(song.artist),
        trailing: _editing
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FavoriteIconButton(song: song, auth: widget.auth),
                  IconButton(
                    tooltip: '歌曲操作',
                    icon: const Icon(Icons.more_horiz_rounded),
                    onPressed: () => _actions(index, song),
                  ),
                ],
              ),
        onTap: _editing
            ? null
            : () {
                if (_revealed != null) {
                  setState(() => _revealed = null);
                  return;
                }
                // 搜索只过滤可见行。点歌始终沿用完整队列及当前 FM 会话。
                final controller = player;
                if (_searching) {
                  _changeSearch(false);
                  WidgetsBinding.instance.addPostFrameCallback(
                    (_) => _locate(),
                  );
                }
                widget.onSongSelected?.call();
                unawaited(
                  controller.playSong(
                    song,
                    queue: queue,
                    preservePersonalFmSession: controller.isPersonalFmActive,
                  ),
                );
              },
      ),
    );
    if (_editing) {
      // 透明底让行内留白也能接收长按，移除按钮独立于拖动区域。
      return Padding(
        key: ValueKey((index, song)),
        padding: const EdgeInsets.symmetric(horizontal: 9),
        child: Row(
          children: [
            Expanded(
              child: ReorderableDelayedDragStartListener(
                index: index,
                child: ColoredBox(color: Colors.transparent, child: tile),
              ),
            ),
            if (!active)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: IconButton(
                  tooltip: '从队列移除',
                  onPressed: () => _remove(index, song),
                  icon: const Icon(Icons.close_rounded, size: 19),
                ),
              ),
          ],
        ),
      );
    }
    return Padding(
      key: ValueKey((index, song)),
      padding: const EdgeInsets.symmetric(horizontal: 9),
      child: active
          ? tile
          : RawGestureDetector(
              gestures: {
                _QueueDrag: GestureRecognizerFactoryWithHandlers<_QueueDrag>(
                  _QueueDrag.new,
                  (drag) {
                    drag
                      ..open = revealed
                      ..onEnd = (details) {
                        setState(
                          () => _revealed = drag.globalDistanceMoved < 0
                              ? index
                              : null,
                        );
                      };
                  },
                ),
              },
              child: ClipRect(
                child: Stack(
                  children: [
                    if (revealed)
                      Positioned(
                        top: 3,
                        bottom: 3,
                        right: 0,
                        width: 62,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            padding: EdgeInsets.zero,
                            backgroundColor: const Color(0xffda4358),
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: () => _remove(index, song),
                          child: const Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.delete_outline_rounded, size: 20),
                              Text('移除'),
                            ],
                          ),
                        ),
                      ),
                    TweenAnimationBuilder<double>(
                      tween: Tween(end: revealed ? -70.0 : 0.0),
                      duration: const Duration(milliseconds: 160),
                      builder: (_, dx, child) => Transform.translate(
                        offset: Offset(dx, 0),
                        child: child,
                      ),
                      child: tile,
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _list(List<Song> queue, int count, bool narrow) {
    final current = player.currentIndex;
    if (count == 0) return const Center(child: Text('没有匹配的歌曲'));
    if (_editing) {
      return ReorderableListView.builder(
        buildDefaultDragHandles: false,
        scrollController: _scrollController,
        itemCount: count,
        itemBuilder: (_, index) => _tile(index, current, queue, narrow),
        onReorderStart: (_) => unawaited(HapticFeedback.selectionClick()),
        proxyDecorator: (child, index, animation) => Material(
          elevation: 8,
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
          child: child,
        ),
        onReorderItem: (from, to) {
          if (identical(queue, player.queue)) {
            unawaited(player.moveQueueSong(from, to));
          }
        },
      );
    }
    return CustomScrollView(
      controller: _scrollController,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPrototypeExtentList.builder(
          key: _listKey,
          itemCount: count,
          prototypeItem: const ListTile(
            leading: SizedBox.square(dimension: 44),
            title: Text('曲目', maxLines: 1),
            subtitle: Text('歌手', maxLines: 1),
            trailing: SizedBox.square(dimension: 48),
          ),
          itemBuilder: (_, index) =>
              _tile(_matches?[index] ?? index, current, queue, narrow),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final queue = player.queue;
        if (queue.isEmpty) return const Center(child: Text('播放队列为空'));
        // 播放进度也会刷新视图，只有列表或关键字变化才重新筛选。
        if (!identical(queue, _filteredQueue)) {
          _filteredQueue = queue;
          _revealed = null;
          _matches = _query.isEmpty
              ? null
              : [
                  for (var i = 0; i < queue.length; i++)
                    if (queue[i].title.toLowerCase().contains(_query) ||
                        queue[i].artist.toLowerCase().contains(_query))
                      i,
                ];
        }
        final count = _matches?.length ?? queue.length;
        return LayoutBuilder(
          builder: (context, box) {
            final compact = box.maxHeight < 370;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_searching)
                  _searchHeader(count)
                else
                  _header(context, compact),
                const Divider(height: 1, indent: 18, endIndent: 18),
                Expanded(child: _list(queue, count, box.maxWidth < 300)),
                if (!_searching && !compact)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
                    child: _saveButton(),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

// 队列处于最后一页，关闭状态只争抢左滑，右滑仍由外层 PageView 返回歌词。
class _QueueDrag extends HorizontalDragGestureRecognizer {
  bool open = false;

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind kind,
    double? slop,
  ) =>
      (open || globalDistanceMoved < 0) &&
      super.hasSufficientGlobalDistanceToAccept(kind, slop);
}
