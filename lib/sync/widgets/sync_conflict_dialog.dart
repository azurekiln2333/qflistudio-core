import 'package:flutter/material.dart';

import '../../theme/qfli_tokens.dart';
import '../three_way_sync_state.dart';
import 'sync_progress_card.dart';

/// Inline warning banner shown when 3-way sync detects one or more conflicts.
class SyncConflictBanner extends StatelessWidget {
  const SyncConflictBanner({
    super.key,
    required this.conflicts,
    required this.onResolve,
  });

  final List<SyncConflictItem> conflicts;
  final VoidCallback onResolve;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final theme = Theme.of(context);
    final preview = conflicts.take(3).map((item) => item.path).join('、');

    return Container(
      key: const ValueKey('sync-conflict-banner'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tokens.sunk,
        borderRadius: QfliTokens.radiusAll,
        border: Border.all(color: tokens.wait),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: tokens.wait,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '检测到 ${conflicts.length} 个同步冲突，已暂停覆盖',
                      key: const ValueKey('sync-conflict-banner-title'),
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: tokens.waitText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              FilledButton(
                key: const ValueKey('sync-conflict-banner-action'),
                onPressed: onResolve,
                style: FilledButton.styleFrom(
                  backgroundColor: tokens.brand,
                  foregroundColor: tokens.onBrand,
                  shape: QfliTokens.shape,
                  elevation: 0,
                ),
                child: const Text('查看并处理'),
              ),
            ],
          ),
          if (preview.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              conflicts.length > 3
                  ? '$preview 等 ${conflicts.length} 个文件'
                  : preview,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: tokens.mute),
            ),
          ],
        ],
      ),
    );
  }
}

/// Presents [SyncConflictDialog] and returns per-path decisions, or `null` if
/// the user cancelled.
Future<Map<String, SyncConflictResolution>?> showSyncConflictDialog(
  BuildContext context, {
  required List<SyncConflictItem> conflicts,
}) {
  return showDialog<Map<String, SyncConflictResolution>>(
    context: context,
    builder: (context) => SyncConflictDialog(conflicts: conflicts),
  );
}

/// Dialog allowing users to inspect each conflicting file and choose per-file
/// or batch resolutions (`keepLocal`, `keepRemote`, `keepBoth`, `skip`).
class SyncConflictDialog extends StatefulWidget {
  const SyncConflictDialog({super.key, required this.conflicts});

  final List<SyncConflictItem> conflicts;

  @override
  State<SyncConflictDialog> createState() => _SyncConflictDialogState();
}

class _SyncConflictDialogState extends State<SyncConflictDialog> {
  late final Map<String, SyncConflictResolution> _choices;

  @override
  void initState() {
    super.initState();
    _choices = <String, SyncConflictResolution>{
      for (final item in widget.conflicts)
        item.path: SyncConflictResolution.keepBoth,
    };
  }

  void _applyAll(SyncConflictResolution resolution) {
    setState(() {
      for (final item in widget.conflicts) {
        _choices[item.path] = resolution;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final theme = Theme.of(context);

    return AlertDialog(
      key: const ValueKey('sync-conflict-dialog'),
      backgroundColor: tokens.card,
      surfaceTintColor: Colors.transparent,
      shape: QfliTokens.shape,
      title: Text(
        '处理 ${widget.conflicts.length} 个同步冲突',
        style: theme.textTheme.titleMedium?.copyWith(
          color: tokens.ink,
          fontWeight: FontWeight.w600,
        ),
      ),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              '以下文件在本机和远端都有改动。请选择每个文件的保留方式。',
              style: theme.textTheme.bodySmall?.copyWith(color: tokens.mute),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: <Widget>[
                OutlinedButton(
                  key: const ValueKey('sync-conflict-all-local'),
                  onPressed: () => _applyAll(SyncConflictResolution.keepLocal),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: tokens.ink,
                    side: BorderSide(color: tokens.outline),
                    shape: QfliTokens.shape,
                  ),
                  child: const Text('全部保留本机'),
                ),
                OutlinedButton(
                  key: const ValueKey('sync-conflict-all-remote'),
                  onPressed: () => _applyAll(SyncConflictResolution.keepRemote),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: tokens.ink,
                    side: BorderSide(color: tokens.outline),
                    shape: QfliTokens.shape,
                  ),
                  child: const Text('全部使用远端'),
                ),
                OutlinedButton(
                  key: const ValueKey('sync-conflict-all-both'),
                  onPressed: () => _applyAll(SyncConflictResolution.keepBoth),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: tokens.ink,
                    side: BorderSide(color: tokens.outline),
                    shape: QfliTokens.shape,
                  ),
                  child: const Text('全部两份都留'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: widget.conflicts.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final item = widget.conflicts[index];
                    final selected =
                        _choices[item.path] ?? SyncConflictResolution.keepBoth;
                    return _ConflictRow(
                      item: item,
                      selected: selected,
                      onChanged: (next) {
                        setState(() {
                          _choices[item.path] = next;
                        });
                      },
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey('sync-conflict-cancel'),
          onPressed: () => Navigator.of(context).pop(null),
          style: TextButton.styleFrom(foregroundColor: tokens.mute),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('sync-conflict-confirm'),
          onPressed: () => Navigator.of(
            context,
          ).pop(Map<String, SyncConflictResolution>.of(_choices)),
          style: FilledButton.styleFrom(
            backgroundColor: tokens.brand,
            foregroundColor: tokens.onBrand,
            shape: QfliTokens.shape,
            elevation: 0,
          ),
          child: const Text('应用并继续同步'),
        ),
      ],
    );
  }
}

class _ConflictRow extends StatelessWidget {
  const _ConflictRow({
    required this.item,
    required this.selected,
    required this.onChanged,
  });

  final SyncConflictItem item;
  final SyncConflictResolution selected;
  final ValueChanged<SyncConflictResolution> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final theme = Theme.of(context);

    return Container(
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
            item.path,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: tokens.ink,
              fontFamily: 'RobotoMono',
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${conflictKindLabel(item.kind)} · '
            '本机 ${item.localSide.exists ? formatSyncBytes(item.localSide.size) : '已删除'} / '
            '${_endpointName(item.remoteSide.endpoint)} '
            '${item.remoteSide.exists ? formatSyncBytes(item.remoteSide.size) : '已删除'}',
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.mute),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final option in SyncConflictResolution.values)
                _ResolutionChip(
                  label: resolutionLabel(option),
                  selected: selected == option,
                  onTap: () => onChanged(option),
                ),
            ],
          ),
        ],
      ),
    );
  }

  static String _endpointName(SyncEndpoint endpoint) {
    switch (endpoint) {
      case SyncEndpoint.phone:
        return '本机';
      case SyncEndpoint.desktop:
        return '电脑';
      case SyncEndpoint.cloud:
        return '云端';
    }
  }
}

class _ResolutionChip extends StatelessWidget {
  const _ResolutionChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    return Material(
      color: selected ? tokens.tonal : tokens.card,
      borderRadius: QfliTokens.radiusAll,
      child: InkWell(
        onTap: onTap,
        borderRadius: QfliTokens.radiusAll,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: QfliTokens.radiusAll,
            border: Border.all(color: selected ? tokens.brand : tokens.outline),
          ),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: selected ? tokens.onTonal : tokens.ink,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

/// Factual Chinese description of a [SyncConflictKind].
String conflictKindLabel(SyncConflictKind kind) {
  switch (kind) {
    case SyncConflictKind.bothModified:
      return '两端都修改了此文件';
    case SyncConflictKind.localModifiedRemoteDeleted:
      return '本机已修改，远端已删除';
    case SyncConflictKind.localDeletedRemoteModified:
      return '本机已删除，远端已修改';
    case SyncConflictKind.bothAddedDifferent:
      return '两端新建了同名但内容不同的文件';
  }
}

/// Factual Chinese label for a [SyncConflictResolution] choice.
String resolutionLabel(SyncConflictResolution resolution) {
  switch (resolution) {
    case SyncConflictResolution.keepLocal:
      return '保留本机';
    case SyncConflictResolution.keepRemote:
      return '使用远端';
    case SyncConflictResolution.keepBoth:
      return '两份都留';
    case SyncConflictResolution.skip:
      return '暂跳过';
  }
}
