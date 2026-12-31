import 'package:flutter/material.dart';

import '../../theme/qfli_tokens.dart';
import '../three_way_sync_state.dart';

/// Compact status badge displaying the current [ThreeWaySyncSnapshot] state.
///
/// Uses [QfliTokens] exclusively (solid mint green, no gradients, no colored
/// shadows, radius 8) so it can be mounted directly in project rows, headers,
/// or the 「备份」 tab.
class SyncStatusBadge extends StatelessWidget {
  const SyncStatusBadge({
    super.key,
    required this.snapshot,
    this.compact = false,
    this.onTap,
  });

  final ThreeWaySyncSnapshot snapshot;
  final bool compact;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final style = _resolveStyle(snapshot, tokens);
    final label = statusLabelFor(snapshot);

    final content = Container(
      key: const ValueKey('sync-status-badge'),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: compact ? 4 : 6,
      ),
      decoration: BoxDecoration(
        color: style.background,
        borderRadius: QfliTokens.radiusAll,
        border: Border.all(color: style.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: style.dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              key: const ValueKey('sync-status-badge-label'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: style.foreground,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );

    if (onTap == null) return content;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: QfliTokens.radiusAll,
        child: content,
      ),
    );
  }

  /// Human-readable Chinese status label for [snapshot].
  static String statusLabelFor(ThreeWaySyncSnapshot snapshot) {
    switch (snapshot.phase) {
      case ThreeWaySyncPhase.idle:
        return '待检查同步状态';
      case ThreeWaySyncPhase.synced:
        return '已同步';
      case ThreeWaySyncPhase.localChangesPending:
        final count = snapshot.localDiff.totalChangedCount;
        return count > 0 ? '$count 处本地改动未同步' : '有本地改动未同步';
      case ThreeWaySyncPhase.remoteChangesAvailable:
        final count = snapshot.remotePendingCount;
        return count > 0 ? '远端有 $count 处更新' : '远端有新改动';
      case ThreeWaySyncPhase.syncing:
        final progress = snapshot.progress;
        if (progress != null && progress.totalFiles > 0) {
          return '同步中 ${progress.percentage}%';
        }
        return '正在同步';
      case ThreeWaySyncPhase.conflict:
        return '${snapshot.conflicts.length} 个文件存在冲突';
      case ThreeWaySyncPhase.offline:
        return '离线 · 本地改动已保留';
      case ThreeWaySyncPhase.error:
        return '同步中断 · 需要处理';
    }
  }

  static _BadgeColors _resolveStyle(
    ThreeWaySyncSnapshot snapshot,
    QfliTokens tokens,
  ) {
    switch (snapshot.phase) {
      case ThreeWaySyncPhase.synced:
      case ThreeWaySyncPhase.syncing:
        return _BadgeColors(
          background: tokens.tonal,
          foreground: tokens.onTonal,
          dot: tokens.brand,
          border: tokens.line,
        );
      case ThreeWaySyncPhase.localChangesPending:
      case ThreeWaySyncPhase.remoteChangesAvailable:
      case ThreeWaySyncPhase.conflict:
        return _BadgeColors(
          background: tokens.sunk,
          foreground: tokens.waitText,
          dot: tokens.wait,
          border: tokens.line,
        );
      case ThreeWaySyncPhase.error:
        return _BadgeColors(
          background: tokens.sunk,
          foreground: tokens.errorText,
          dot: tokens.error,
          border: tokens.line,
        );
      case ThreeWaySyncPhase.idle:
      case ThreeWaySyncPhase.offline:
        return _BadgeColors(
          background: tokens.sunk,
          foreground: tokens.mute,
          dot: tokens.mute,
          border: tokens.line,
        );
    }
  }
}

class _BadgeColors {
  const _BadgeColors({
    required this.background,
    required this.foreground,
    required this.dot,
    required this.border,
  });

  final Color background;
  final Color foreground;
  final Color dot;
  final Color border;
}
