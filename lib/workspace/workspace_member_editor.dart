import 'package:flutter/material.dart';

import '../models/project.dart';
import '../theme/qfli_tokens.dart';
import 'saved_workspace.dart';

/// The add/remove delta the editor reports. The caller runs
/// `WorkspaceStore.addMembers` / `removeMembers` with these.
class MemberEditResult {
  const MemberEditResult({required this.added, required this.removed});

  /// Paths of projects to add (currently not members, now checked).
  final List<String> added;

  /// Paths of members to remove (currently members, now unchecked).
  final List<String> removed;

  bool get isEmpty => added.isEmpty && removed.isEmpty;
}

/// Full member editor (screens.md 1.1 三个点「加减成员」).
///
/// Lists every registered local project; a checked row means the project
/// belongs to the workspace. The primary member is always checked and
/// disabled (use 设为主项目 first to move the flag). Cloud projects are
/// excluded — workspace membership is local-only, matching
/// `WorkspaceStore.save`'s `isCloud` filter.
///
/// The editor owns no store call: it returns the delta and lets the host run
/// add/remove so the same widget works in any layout.
Future<MemberEditResult?> showWorkspaceMemberEditor(
  BuildContext context, {
  required SavedWorkspace workspace,
  required List<Project> projects,
}) {
  return showDialog<MemberEditResult>(
    context: context,
    builder: (context) => _MemberEditorDialog(
      workspace: workspace,
      projects: projects,
    ),
  );
}

class _MemberEditorDialog extends StatefulWidget {
  const _MemberEditorDialog({required this.workspace, required this.projects});

  final SavedWorkspace workspace;
  final List<Project> projects;

  @override
  State<_MemberEditorDialog> createState() => _MemberEditorDialogState();
}

class _MemberEditorDialogState extends State<_MemberEditorDialog> {
  late final Set<String> _selected = {
    for (final member in widget.workspace.members) workspacePathKey(member.path),
  };

  List<Project> get _localProjects => [
    for (final project in widget.projects)
      if (!project.isCloud) project,
  ];

  String get _primaryKey {
    final primary = widget.workspace.primaryMember;
    return primary == null ? '' : workspacePathKey(primary.path);
  }

  void _confirm() {
    final current = {
      for (final member in widget.workspace.members) workspacePathKey(member.path),
    };
    final added = <String>[];
    final removed = <String>[];
    for (final project in _localProjects) {
      final key = workspacePathKey(project.path);
      final wasMember = current.contains(key);
      final isSelected = _selected.contains(key);
      if (!wasMember && isSelected) added.add(project.path);
      if (wasMember && !isSelected) removed.add(project.path);
    }
    Navigator.pop(context, MemberEditResult(added: added, removed: removed));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('加减成员'),
      contentPadding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      content: WorkspaceMemberEditor(
        workspace: widget.workspace,
        projects: widget.projects,
        selected: _selected,
        primaryKey: _primaryKey,
        localProjects: _localProjects,
        onChanged: () => setState(() {}),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _confirm, child: const Text('应用')),
      ],
    );
  }
}

/// The editor's presentational body. Tests pump this directly with a
/// controlled [selected] set.
class WorkspaceMemberEditor extends StatelessWidget {
  const WorkspaceMemberEditor({
    super.key,
    required this.workspace,
    required this.projects,
    this.selected,
    this.primaryKey,
    this.localProjects,
    this.onChanged,
  });

  final SavedWorkspace workspace;

  /// Every registered project; cloud entries are filtered out here.
  final List<Project> projects;

  /// Controlled selection. Defaults to the current member set (test usage).
  final Set<String>? selected;

  final String? primaryKey;
  final List<Project>? localProjects;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected =
        this.selected ??
        {
          for (final member in workspace.members) workspacePathKey(member.path),
        };
    final primaryKey =
        this.primaryKey ??
        (workspace.primaryMember == null
            ? ''
            : workspacePathKey(workspace.primaryMember!.path));
    final localProjects =
        this.localProjects ??
        [for (final project in projects) if (!project.isCloud) project];
    return SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '勾选加入工作区，取消勾选移出。不会删除任何项目文件夹。',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          for (final project in localProjects)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Material(
                borderRadius: BorderRadius.circular(QfliTokens.radius),
                child: CheckboxListTile(
                  key: ValueKey('workspace-member-editor-${project.path}'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(
                    project.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    project.path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  value:
                      selected.contains(workspacePathKey(project.path)) ||
                      workspacePathKey(project.path) == primaryKey,
                  onChanged: workspacePathKey(project.path) == primaryKey
                      ? null
                      : (value) {
                          final key = workspacePathKey(project.path);
                          if (value == true) {
                            selected.add(key);
                          } else {
                            selected.remove(key);
                          }
                          onChanged?.call();
                        },
                ),
              ),
            ),
        ],
      ),
    );
  }
}
