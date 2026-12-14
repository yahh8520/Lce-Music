import 'package:flutter/material.dart';
import '../design_tokens.dart';

import '../../config/app_config.dart';
import '../../models/app_version.dart';
import '../../services/app_update_service.dart';
import 'toast.dart';

class AppUpdateBanner extends StatelessWidget {
  const AppUpdateBanner({
    super.key,
    required this.version,
    required this.onTap,
    required this.onClose,
  });

  final AppVersionInfo version;
  final VoidCallback onTap;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colorScheme.primary.withValues(alpha: .12),
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: Border.all(color: colorScheme.primary.withValues(alpha: .2)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 9, 6, 9),
          child: Row(
            children: [
              Icon(
                Icons.system_update_alt_rounded,
                color: colorScheme.primary,
                size: 20,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  '检测到新版本：${version.versionName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                tooltip: '关闭',
                visualDensity: VisualDensity.compact,
                onPressed: onClose,
                icon: Icon(
                  Icons.close_rounded,
                  color: colorScheme.primary,
                  size: 20,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> checkAppUpdateManually({required BuildContext context}) async {
  if (!AppUpdateService.isSupportedPlatform) {
    return;
  }

  Toast.info('正在检测更新...');

  try {
    final service = AppUpdateService.shared;
    final version = await service.checkForUpdate(refresh: true);
    if (!context.mounted) {
      return;
    }

    if (version == null) {
      Toast.success('暂无可用更新');
      return;
    }

    await showAppUpdateDialog(
      context: context,
      service: service,
      version: version,
    );
  } catch (error) {
    if (!context.mounted) {
      return;
    }
    Toast.error('检测更新失败：$error');
  }
}

Future<void> openGitHubRepository(
  AppUpdateService service, {
  bool fromStarPrompt = false,
}) async {
  if (!await service.openRepository(fromStarPrompt: fromStarPrompt)) {
    Toast.error('无法打开 GitHub 仓库链接');
  }
}

Future<void> showAppUpdateDialog({
  required BuildContext context,
  required AppUpdateService service,
  required AppVersionInfo version,
}) async {
  final showStarPrompt = await service.shouldShowStarPrompt();
  if (!context.mounted) return;

  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      Future<void> startUpdate() async {
        try {
          await service.openDownloadInBrowser(version);
          if (!dialogContext.mounted) {
            return;
          }
          Toast.info('正在跳转至浏览器下载更新包');
          Navigator.of(dialogContext).pop();
        } catch (error) {
          if (!dialogContext.mounted) {
            return;
          }
          Toast.error('开始更新失败：$error');
        }
      }

      final theme = Theme.of(dialogContext);
      final colors = theme.colorScheme;
      return AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.all(20),
        constraints: const BoxConstraints.tightFor(width: 420),
        iconPadding: const EdgeInsets.only(top: 18, bottom: 6),
        icon: Icon(
          Icons.file_download_outlined,
          size: 44,
          color: colors.primary,
        ),
        titlePadding: const EdgeInsets.symmetric(horizontal: 18),
        title: Text(
          '发现新版本 ${version.versionName}',
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineMedium,
        ),
        contentPadding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('本次更新', style: theme.textTheme.titleSmall),
            const SizedBox(height: AppSpacing.sm),
            _MarkdownContent(
              data: version.updateContent.trim().isEmpty
                  ? '暂无更新说明'
                  : version.updateContent,
            ),
            if (showStarPrompt) ...[
              const SizedBox(height: AppSpacing.sm),
              _GitHubStarCard(
                onTap: () =>
                    openGitHubRepository(service, fromStarPrompt: true),
              ),
            ],
          ],
        ),
        actionsPadding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
        actions: [
          Row(
            children: [
              Expanded(
                flex: 4,
                child: TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  style: TextButton.styleFrom(
                    foregroundColor: colors.onSurfaceVariant,
                    textStyle: theme.textTheme.titleSmall,
                  ),
                  child: const Text('以后再说'),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                flex: 5,
                child: FilledButton.icon(
                  onPressed: startUpdate,
                  style: FilledButton.styleFrom(
                    textStyle: theme.textTheme.titleSmall,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 10,
                    ),
                  ),
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('立即更新'),
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
}

class _GitHubStarCard extends StatelessWidget {
  const _GitHubStarCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final gold = dark ? const Color(0xFFFFD36A) : const Color(0xFF825200);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      decoration: BoxDecoration(
        color: const Color(0xFFFFB300).withValues(alpha: dark ? .08 : .09),
        border: Border.all(color: gold.withValues(alpha: .7)),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.star_rounded, size: 26, color: gold),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  '喜欢 ${AppConfig.appName}？',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: dark ? const Color(0xFFFFF1CE) : gold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            '如果这个项目对你有帮助，欢迎在 GitHub 点亮一颗星。你的支持是我持续更新的动力！',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton(
            onPressed: onTap,
            style: OutlinedButton.styleFrom(
              foregroundColor: gold,
              textStyle: theme.textTheme.titleSmall?.copyWith(fontSize: 15),
              side: BorderSide(color: gold),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CustomPaint(
                  size: const Size.square(18),
                  painter: _GitHubMark(gold),
                ),
                const SizedBox(width: AppSpacing.sm),
                const Flexible(
                  child: Text('前往 GitHub Star', textAlign: TextAlign.center),
                ),
                const SizedBox(width: AppSpacing.xs),
                const Icon(Icons.north_east_rounded, size: 18),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GitHubMark extends CustomPainter {
  const _GitHubMark(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final mark = Path()
      ..moveTo(9, 23.6)
      ..arcToPoint(
        const Offset(15, 23.6),
        radius: const Radius.circular(12),
        largeArc: true,
      )
      ..lineTo(15, 20)
      ..quadraticBezierTo(15, 18, 14, 17.4)
      ..cubicTo(20, 16.8, 21, 11, 18.4, 8.2)
      ..quadraticBezierTo(19, 6.4, 18.4, 5)
      ..quadraticBezierTo(17, 5, 15, 6.4)
      ..quadraticBezierTo(12, 5.6, 9, 6.4)
      ..quadraticBezierTo(7, 5, 5.6, 5)
      ..quadraticBezierTo(5, 6.4, 5.6, 8.2)
      ..cubicTo(3, 11, 4, 16.8, 10, 17.4)
      ..quadraticBezierTo(9.3, 18, 9.2, 19)
      ..cubicTo(6, 20, 7, 17, 4.3, 17)
      ..cubicTo(6.5, 18.2, 5, 21, 9, 20.4)
      ..close();
    canvas.drawPath(mark, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_GitHubMark oldDelegate) => oldDelegate.color != color;
}

class _MarkdownContent extends StatelessWidget {
  const _MarkdownContent({required this.data});

  final String data;

  @override
  Widget build(BuildContext context) {
    final lines = data.replaceAll('\r\n', '\n').split('\n');
    final children = <Widget>[];
    var inCodeBlock = false;
    final codeLines = <String>[];

    for (final rawLine in lines) {
      final line = rawLine.trimRight();
      if (line.trimLeft().startsWith('```')) {
        if (inCodeBlock) {
          children.add(_CodeBlock(text: codeLines.join('\n')));
          codeLines.clear();
        }
        inCodeBlock = !inCodeBlock;
        continue;
      }

      if (inCodeBlock) {
        codeLines.add(line);
        continue;
      }

      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        children.add(const SizedBox(height: 8));
      } else if (trimmed.startsWith('#')) {
        children.add(_Heading(line: trimmed));
      } else if (RegExp(r'^[-*+]\s+').hasMatch(trimmed)) {
        children.add(_BulletLine(text: trimmed.substring(2).trim()));
      } else if (RegExp(r'^(\d+\.)\s+').firstMatch(trimmed) case final item?) {
        children.add(
          _BulletLine(text: trimmed.substring(item.end), marker: item[1]),
        );
      } else {
        children.add(_Paragraph(text: trimmed));
      }
    }

    if (codeLines.isNotEmpty) {
      children.add(_CodeBlock(text: codeLines.join('\n')));
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({required this.line});

  final String line;

  @override
  Widget build(BuildContext context) {
    final level = RegExp(r'^#+').firstMatch(line)?.group(0)?.length ?? 1;
    final text = line.replaceFirst(RegExp(r'^#+\s*'), '');
    final fontSize = switch (level) {
      1 => 18.0,
      2 => 16.0,
      _ => 14.5,
    };

    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 5),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          fontSize: fontSize,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

class _Paragraph extends StatelessWidget {
  const _Paragraph({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: RichText(
        text: _inlineSpan(
          context,
          text,
          Theme.of(context).textTheme.bodyMedium,
        ),
      ),
    );
  }
}

class _BulletLine extends StatelessWidget {
  const _BulletLine({required this.text, this.marker});

  final String text;
  final String? marker;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (marker case final number?)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.sm),
              child: Text(
                number,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(7, 7, 8, 0),
              child: Icon(
                Icons.circle,
                size: 7,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          Expanded(
            child: RichText(
              text: _inlineSpan(
                context,
                text,
                Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CodeBlock extends StatelessWidget {
  const _CodeBlock({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          fontFamily: 'monospace',
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

TextSpan _inlineSpan(BuildContext context, String text, TextStyle? baseStyle) {
  final colorScheme = Theme.of(context).colorScheme;
  final spans = <TextSpan>[];
  final pattern = RegExp(r'(\*\*[^*]+\*\*|`[^`]+`)');
  var cursor = 0;

  for (final match in pattern.allMatches(text)) {
    if (match.start > cursor) {
      spans.add(TextSpan(text: text.substring(cursor, match.start)));
    }

    final token = match.group(0) ?? '';
    if (token.startsWith('**')) {
      spans.add(
        TextSpan(
          text: token.substring(2, token.length - 2),
          style: const TextStyle(fontWeight: FontWeight.w900),
        ),
      );
    } else {
      spans.add(
        TextSpan(
          text: token.substring(1, token.length - 1),
          style: TextStyle(
            color: colorScheme.primary,
            fontFamily: 'monospace',
            fontWeight: FontWeight.w700,
          ),
        ),
      );
    }
    cursor = match.end;
  }

  if (cursor < text.length) {
    spans.add(TextSpan(text: text.substring(cursor)));
  }

  return TextSpan(
    style: baseStyle?.copyWith(color: colorScheme.onSurface, height: 1.45),
    children: spans,
  );
}
