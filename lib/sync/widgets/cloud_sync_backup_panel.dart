import 'package:flutter/material.dart';

import '../../theme/qfli_tokens.dart';
import '../cloud_sync_manifest.dart';
import '../three_way_sync_controller.dart';
import '../three_way_sync_state.dart';
import 'sync_conflict_dialog.dart';
import 'sync_progress_card.dart';
import 'sync_status_badge.dart';

/// Standalone sync and backup status panel designed to mount directly inside
/// the 「备份」 tab or a project detail view.
///
/// Follows the workspace design tokens (solid mint green, no gradients, no
/// colored shadows, radius 8) and cleanly renders at both 100% and 200% text
/// scale in light and dark themes.
class CloudSyncBackupPanel extends StatelessWidget {
  const CloudSyncBackupPanel({
    super.key,
    required this.snapshot,
    this.projectName,
    this.onSyncNow,
    this.onSyncFromDesktop,
    this.onCheckStatus,
    this.onResolveConflicts,
  });

  /// Convenience constructor that automatically listens to [controller].
  static Widget fromController({
    Key? key,
    required ThreeWaySyncController controller,
    String? projectName,
  }) {
    return _ControllerBoundBackupPanel(
      key: key,
      controller: controller,
      projectName: projectName,
    );
  }

  final ThreeWaySyncSnapshot snapshot;
  final String? projectName;
  final VoidCallback? onSyncNow;
  final VoidCallback? onSyncFromDesktop;
  final VoidCallback? onCheckStatus;
  final VoidCallback? onResolveConflicts;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final theme = Theme.of(context);
    final desktopConfigured =
        snapshot.endpoints[SyncEndpoint.desktop]?.connection !=
            SyncEndpointConnectionState.unconfigured &&
        snapshot.endpoints.containsKey(SyncEndpoint.desktop);

    return Container(
      key: const ValueKey('cloud-sync-backup-panel'),
      padding: const EdgeInsets.all(14),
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
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    projectName == null || projectName!.isEmpty
                        ? '三端同步状态'
                        : '$projectName · 同步与备份',
                    key: const ValueKey('sync-panel-title'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: tokens.ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (snapshot.lastSyncedAt != null)
                    Text(
                      '上次同步：${_formatTimestamp(snapshot.lastSyncedAt!)} · '
                      '版本 r${snapshot.revision}',
                      key: const ValueKey('sync-panel-last-synced'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.mute,
                      ),
                    ),
                ],
              ),
              SyncStatusBadge(snapshot: snapshot),
            ],
          ),
          if (snapshot.errorMessage != null &&
              snapshot.errorMessage!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              key: const ValueKey('sync-panel-error'),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: tokens.sunk,
                borderRadius: QfliTokens.radiusAll,
                border: Border.all(color: tokens.error),
              ),
              child: Text(
                snapshot.errorMessage!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.errorText,
                ),
              ),
            ),
          ],
          if (snapshot.isSyncing && snapshot.progress != null) ...<Widget>[
            const SizedBox(height: 10),
            SyncProgressCard(progress: snapshot.progress!),
          ],
          if (snapshot.hasConflicts) ...<Widget>[
            const SizedBox(height: 10),
            SyncConflictBanner(
              conflicts: snapshot.conflicts,
              onResolve: onResolveConflicts ?? () {},
            ),
          ],
          if (snapshot.endpoints.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            _EndpointSummaryList(endpoints: snapshot.endpoints),
          ],
          if (snapshot.hasUnsyncedLocalChanges) ...<Widget>[
            const SizedBox(height: 12),
            _LocalDiffSummary(diff: snapshot.localDiff),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              if (onSyncNow != null)
                FilledButton(
                  key: const ValueKey('sync-panel-sync-now'),
                  onPressed: snapshot.isSyncing ? null : onSyncNow,
                  style: FilledButton.styleFrom(
                    backgroundColor: tokens.brand,
                    foregroundColor: tokens.onBrand,
                    shape: QfliTokens.shape,
                    elevation: 0,
                  ),
                  child: Text(
                    snapshot.hasUnsyncedLocalChanges ? '同步改动' : '立即同步',
                  ),
                ),
              if (desktopConfigured && onSyncFromDesktop != null)
                FilledButton.tonal(
                  key: const ValueKey('sync-panel-sync-desktop'),
                  onPressed: snapshot.isSyncing ? null : onSyncFromDesktop,
                  style: FilledButton.styleFrom(
                    backgroundColor: tokens.tonal,
                    foregroundColor: tokens.onTonal,
                    shape: QfliTokens.shape,
                    elevation: 0,
                  ),
                  child: const Text('从电脑拉取'),
                ),
              if (onCheckStatus != null)
                OutlinedButton(
                  key: const ValueKey('sync-panel-check-status'),
                  onPressed: snapshot.isSyncing ? null : onCheckStatus,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: tokens.ink,
                    side: BorderSide(color: tokens.outline),
                    shape: QfliTokens.shape,
                  ),
                  child: const Text('检查状态'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  static String _formatTimestamp(DateTime utc) {
    final local = utc.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$month-$day $hour:$minute';
  }
}

class _ControllerBoundBackupPanel extends StatelessWidget {
  const _ControllerBoundBackupPanel({
    super.key,
    required this.controller,
    this.projectName,
  });

  final ThreeWaySyncController controller;
  final String? projectName;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final snapshot = controller.state;
        return CloudSyncBackupPanel(
          snapshot: snapshot,
          projectName: projectName,
          onSyncNow: () async {
            await controller.syncWithCloud();
          },
          onSyncFromDesktop: controller.desktopPort == null
              ? null
              : () async {
                  await controller.syncWithDesktop();
                },
          onCheckStatus: () async {
            await controller.checkStatus();
          },
          onResolveConflicts: snapshot.hasConflicts
              ? () async {
                  final decisions = await showSyncConflictDialog(
                    context,
                    conflicts: snapshot.conflicts,
                  );
                  if (decisions != null && decisions.isNotEmpty) {
                    await controller.syncWithCloud(resolutions: decisions);
                  }
                }
              : null,
        );
      },
    );
  }
}

class _EndpointSummaryList extends StatelessWidget {
  const _EndpointSummaryList({required this.endpoints});

  final Map<SyncEndpoint, SyncEndpointStatus> endpoints;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final theme = Theme.of(context);
    final ordered = <SyncEndpoint>[
      SyncEndpoint.phone,
      SyncEndpoint.desktop,
      SyncEndpoint.cloud,
    ].where(endpoints.containsKey).toList();

    return Container(
      key: const ValueKey('sync-panel-endpoints'),
      decoration: BoxDecoration(
        color: tokens.sunk,
        borderRadius: QfliTokens.radiusAll,
        border: Border.all(color: tokens.line),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (var i = 0; i < ordered.length; i++) ...<Widget>[
            if (i > 0) Divider(height: 1, thickness: 1, color: tokens.line),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: _dotColor(
                        endpoints[ordered[i]]!.connection,
                        tokens,
                      ),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      endpoints[ordered[i]]!.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: tokens.ink,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      endpoints[ordered[i]]!.detail ??
                          _connectionLabel(endpoints[ordered[i]]!.connection),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.mute,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  static Color _dotColor(SyncEndpointConnectionState state, QfliTokens tokens) {
    switch (state) {
      case SyncEndpointConnectionState.online:
        return tokens.brand;
      case SyncEndpointConnectionState.offline:
        return tokens.wait;
      case SyncEndpointConnectionState.unknown:
      case SyncEndpointConnectionState.unconfigured:
        return tokens.mute;
    }
  }

  static String _connectionLabel(SyncEndpointConnectionState state) {
    switch (state) {
      case SyncEndpointConnectionState.online:
        return '在线';
      case SyncEndpointConnectionState.offline:
        return '离线';
      case SyncEndpointConnectionState.unknown:
        return '未检查';
      case SyncEndpointConnectionState.unconfigured:
        return '未绑定';
    }
  }
}

class _LocalDiffSummary extends StatelessWidget {
  const _LocalDiffSummary({required this.diff});

  final CloudSyncDiff diff;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final theme = Theme.of(context);
    final preview = diff.changes.take(5).toList();

    return Container(
      key: const ValueKey('sync-panel-local-diff'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: tokens.sunk,
        borderRadius: QfliTokens.radiusAll,
        border: Border.all(color: tokens.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '未同步本地改动：新增 ${diff.added.length} · 修改 ${diff.modified.length} · 删除 ${diff.deleted.length}',
            style: theme.textTheme.labelMedium?.copyWith(
              color: tokens.ink,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          for (final change in preview)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: <Widget>[
                  Text(
                    _changePrefix(change.kind),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: _changeColor(change.kind, tokens),
                      fontFamily: 'RobotoMono',
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      change.path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.mute,
                        fontFamily: 'RobotoMono',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (diff.totalChangedCount > preview.length)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '另有 ${diff.totalChangedCount - preview.length} 个文件已变动',
                style: theme.textTheme.bodySmall?.copyWith(color: tokens.mute),
              ),
            ),
        ],
      ),
    );
  }

  static String _changePrefix(CloudSyncChangeKind kind) {
    switch (kind) {
      case CloudSyncChangeKind.added:
        return '+';
      case CloudSyncChangeKind.modified:
        return '~';
      case CloudSyncChangeKind.deleted:
        return '-';
    }
  }

  static Color _changeColor(CloudSyncChangeKind kind, QfliTokens tokens) {
    switch (kind) {
      case CloudSyncChangeKind.added:
        return tokens.runningText;
      case CloudSyncChangeKind.modified:
        return tokens.waitText;
      case CloudSyncChangeKind.deleted:
        return tokens.errorText;
    }
  }
}
