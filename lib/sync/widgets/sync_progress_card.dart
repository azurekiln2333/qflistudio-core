import 'package:flutter/material.dart';

import '../../theme/qfli_tokens.dart';
import '../three_way_sync_state.dart';

/// Displays active synchronization progress: direction, percentage, file count,
/// transferred bytes, and current file path.
class SyncProgressCard extends StatelessWidget {
  const SyncProgressCard({super.key, required this.progress, this.onCancel});

  final ThreeWaySyncProgress progress;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final theme = Theme.of(context);
    final determinate = progress.totalFiles > 0 || progress.totalBytes > 0;

    return Container(
      key: const ValueKey('sync-progress-card'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: QfliTokens.radiusAll,
        border: Border.all(color: tokens.line),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 4,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                _directionLabel(progress.direction),
                key: const ValueKey('sync-progress-direction'),
                style: theme.textTheme.titleSmall?.copyWith(
                  color: tokens.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                determinate ? '${progress.percentage}%' : '检查清单中',
                key: const ValueKey('sync-progress-percent'),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: tokens.runningText,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              key: const ValueKey('sync-progress-bar'),
              value: determinate ? progress.fraction : null,
              minHeight: 4,
              backgroundColor: tokens.track,
              valueColor: AlwaysStoppedAnimation<Color>(tokens.brand),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              if (progress.totalFiles > 0)
                Text(
                  '${progress.doneFiles} / ${progress.totalFiles} 个文件',
                  key: const ValueKey('sync-progress-files'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.mute,
                  ),
                ),
              if (progress.totalBytes > 0)
                Text(
                  '${formatSyncBytes(progress.doneBytes)} / '
                  '${formatSyncBytes(progress.totalBytes)}',
                  key: const ValueKey('sync-progress-bytes'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.mute,
                  ),
                ),
              if (onCancel != null)
                TextButton(
                  key: const ValueKey('sync-progress-cancel'),
                  onPressed: onCancel,
                  style: TextButton.styleFrom(
                    foregroundColor: tokens.errorText,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 32),
                  ),
                  child: const Text('取消'),
                ),
            ],
          ),
          if (progress.currentPath.isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              progress.currentPath,
              key: const ValueKey('sync-progress-path'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.mute,
                fontFamily: 'RobotoMono',
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _directionLabel(ThreeWaySyncDirection direction) {
    switch (direction) {
      case ThreeWaySyncDirection.pushToCloud:
        return '正在上传改动到云端';
      case ThreeWaySyncDirection.pullFromCloud:
        return '正在从云端同步文件';
      case ThreeWaySyncDirection.pullFromDesktop:
        return '正在从配对电脑同步文件';
      case ThreeWaySyncDirection.threeWayCheck:
        return '正在比对本机、电脑与云端清单';
    }
  }
}

/// Formats byte counts cleanly for sync progress and conflict summaries.
String formatSyncBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
  return '${(mb / 1024).toStringAsFixed(2)} GB';
}
