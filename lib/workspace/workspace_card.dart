import 'package:flutter/material.dart';

import '../theme/qfli_tokens.dart';
import 'saved_workspace.dart';

/// Action keys surfaced by the workspace card's three-dot menu.
///
/// The card owns none of these flows: it reports the key and lets the host
/// (SavedWorkspacesTab) run the dialog/store call, so the same card works on
/// phone and desktop layouts.
abstract final class WorkspaceCardAction {
  static const String open = 'open';
  static const String rename = 'rename';
  static const String editMembers = 'edit_members';
  static const String setPrimary = 'set_primary';
  static const String delete = 'delete';
}

/// One row in the workspace list (screens.md 1.1).
///
/// Layout: workspace glyph, then name; second line "N 个项目 · 成员名…";
/// third line the member-cache counts when non-zero; trailing three-dot menu. The card is deliberately flat (no Card elevation)
/// so the list reads as one surface under the new workbench tokens.
class WorkspaceCard extends StatelessWidget {
  const WorkspaceCard({
    super.key,
    required this.workspace,
    required this.onOpen,
    required this.onAction,
    this.notDownloadedCount = 0,
    this.downloadingCount = 0,
  });

  final SavedWorkspace workspace;

  /// Tapping the row body or the menu's 打开 item.
  final VoidCallback onOpen;

  /// One of [WorkspaceCardAction] for every other menu item.
  final ValueChanged<String> onAction;

  /// Members whose local checkout genuinely does not exist (real filesystem
  /// resolve). Zero means either none or not yet resolved — the line hides.
  final int notDownloadedCount;

  /// Members the shared cache is currently downloading (live isBusy). Zero
  /// hides the segment. These are the only member-cache numbers the card
  /// shows; "未下完" is omitted because an un-inspected member's failed state
  /// never reaches memory, so counting it would infer.
  final int downloadingCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final memberNames = workspace.members
        .map((member) => member.name)
        .join('、');
    final cacheLine = _cacheStatusText();
    // screens.md §1 放不下时: at 200% text scale the trailing three-dot menu
    // drops below the name block instead of squeezing the row and clipping
    // the member line. Below that threshold the menu stays on the row end.
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final menuBelow = textScale >= 1.6;
    return Semantics(
      key: const ValueKey('workspace-card'),
      label: workspace.name,
      button: true,
      child: Material(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(QfliTokens.radius),
        child: InkWell(
          borderRadius: BorderRadius.circular(QfliTokens.radius),
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
            child: Row(
              children: [
                Icon(Icons.workspaces_outline, color: scheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: menuBelow
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _nameBlock(theme, scheme, memberNames, cacheLine),
                            Align(
                              alignment: Alignment.centerRight,
                              child: _menu(context),
                            ),
                          ],
                        )
                      : _nameBlock(theme, scheme, memberNames, cacheLine),
                ),
                if (!menuBelow) _menu(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The name / members / cache / updated column shared by both layouts.
  Widget _nameBlock(
    ThemeData theme,
    ColorScheme scheme,
    String memberNames,
    String? cacheLine,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          workspace.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall,
        ),
        const SizedBox(height: 2),
        Text(
          '${workspace.members.length} 个项目 · $memberNames',
          key: const ValueKey('workspace-card-members'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        if (cacheLine != null)
          Text(
            cacheLine,
            key: const ValueKey('workspace-card-cache'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: downloadingCount > 0
                  ? scheme.primary
                  : scheme.onSurfaceVariant,
            ),
          ),
        Text(
          '更新于 ${_formatTime(workspace.updatedAt)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  /// The three-dot menu, extracted so both layouts share the same items.
  Widget _menu(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: '工作区操作',
      icon: const Icon(Icons.more_vert),
      onSelected: (value) {
        if (value == WorkspaceCardAction.open) {
          onOpen();
        } else {
          onAction(value);
        }
      },
      itemBuilder: (context) => const [
        PopupMenuItem(
          value: WorkspaceCardAction.open,
          child: ListTile(
            leading: Icon(Icons.open_in_new, size: 20),
            title: Text('打开'),
            contentPadding: EdgeInsets.zero,
            dense: true,
          ),
        ),
        PopupMenuItem(
          value: WorkspaceCardAction.rename,
          child: ListTile(
            leading: Icon(Icons.drive_file_rename_outline, size: 20),
            title: Text('改名'),
            contentPadding: EdgeInsets.zero,
            dense: true,
          ),
        ),
        PopupMenuItem(
          value: WorkspaceCardAction.editMembers,
          child: ListTile(
            leading: Icon(Icons.playlist_add, size: 20),
            title: Text('加减成员'),
            contentPadding: EdgeInsets.zero,
            dense: true,
          ),
        ),
        PopupMenuItem(
          value: WorkspaceCardAction.setPrimary,
          child: ListTile(
            leading: Icon(Icons.star_outline, size: 20),
            title: Text('设为主项目'),
            contentPadding: EdgeInsets.zero,
            dense: true,
          ),
        ),
        PopupMenuItem(
          value: WorkspaceCardAction.delete,
          child: ListTile(
            leading: Icon(Icons.delete_outline, size: 20),
            title: Text('删除工作区'),
            contentPadding: EdgeInsets.zero,
            dense: true,
          ),
        ),
      ],
    );
  }

  /// Honest member-cache text: only provable counts. Returns null when both
  /// are zero so the line collapses and never reserves space.
  String? _cacheStatusText() {
    if (notDownloadedCount == 0 && downloadingCount == 0) return null;
    final parts = <String>[
      if (notDownloadedCount > 0) '$notDownloadedCount 个未下载',
      if (downloadingCount > 0) '$downloadingCount 个在下载',
    ];
    return parts.join(' · ');
  }
}

String _formatTime(DateTime value) {
  final local = value.toLocal();
  String two(int number) => number.toString().padLeft(2, '0');
  return '${local.year}/${local.month}/${local.day} '
      '${two(local.hour)}:${two(local.minute)}';
}
