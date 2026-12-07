import 'package:flutter/material.dart';

import '../design_tokens.dart';
import 'liquid_glass_ui.dart';

/// 专辑和搜索结果共用的歌曲多选操作栏。
class SongSelectionBar extends StatelessWidget {
  const SongSelectionBar({
    super.key,
    required this.selectedCount,
    required this.allSelected,
    required this.busy,
    required this.onToggleAll,
    required this.onInvert,
    required this.onDownload,
    required this.onAddToPlaylist,
  });

  static const height = 100.0;

  final int selectedCount;
  final bool allSelected;
  final bool busy;
  final VoidCallback onToggleAll;
  final VoidCallback onInvert;
  final VoidCallback onDownload;
  final VoidCallback onAddToPlaylist;

  @override
  Widget build(BuildContext context) {
    final canAct = !busy && selectedCount > 0;
    final compactTextButton = TextButton.styleFrom(
      minimumSize: const Size(40, 36),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: SizedBox(
        height: height,
        child: LiquidGlassCard(
          borderRadius: AppRadius.xl,
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
          enableTouchFlex: false,
          child: Column(
            children: [
              Row(
                children: [
                  TextButton(
                    onPressed: busy ? null : onToggleAll,
                    style: compactTextButton,
                    child: Text(allSelected ? '取消全选' : '全选'),
                  ),
                  TextButton(
                    onPressed: busy ? null : onInvert,
                    style: compactTextButton,
                    child: const Text('反选'),
                  ),
                  Expanded(
                    child: Text(
                      '已选择 $selectedCount 首',
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
              SizedBox(
                height: 2,
                child: busy ? const LinearProgressIndicator() : null,
              ),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: canAct ? onAddToPlaylist : null,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      child: const Text('添加到歌单'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: canAct ? onDownload : null,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: const Text('批量下载'),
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
