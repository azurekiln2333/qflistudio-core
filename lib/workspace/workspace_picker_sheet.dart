import 'package:flutter/material.dart';

import '../models/project.dart';
import 'saved_workspace.dart';

/// What the picker sheet returns: the chosen local projects and the workspace
/// name. The caller owns the store save.
class WorkspacePickerResult {
  const WorkspacePickerResult({required this.name, required this.projects});

  final String name;
  final List<Project> projects;
}

/// Bottom-sheet (phone) / dialog-friendly project picker for 「合成工作区」
/// (screens.md 1.1 新建路 2). Cloud projects are excluded by the caller; the
/// sheet only renders local projects.
Future<WorkspacePickerResult?> showWorkspacePickerSheet(
  BuildContext context, {
  required List<Project> projects,
  Set<String> preselectedPaths = const {},
}) {
  return showModalBottomSheet<WorkspacePickerResult>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: WorkspacePickerSheet(
        projects: projects,
        preselectedPaths: preselectedPaths,
      ),
    ),
  );
}

/// The picker's stateful body. Tests pump this directly.
class WorkspacePickerSheet extends StatefulWidget {
  const WorkspacePickerSheet({
    super.key,
    required this.projects,
    this.preselectedPaths = const {},
  });

  final List<Project> projects;
  final Set<String> preselectedPaths;

  @override
  State<WorkspacePickerSheet> createState() => _WorkspacePickerSheetState();
}

class _WorkspacePickerSheetState extends State<WorkspacePickerSheet> {
  late final TextEditingController _name = TextEditingController();
  late final Set<String> _selected = {
    for (final project in widget.projects)
      if (widget.preselectedPaths.any(
        (path) => workspacePathKey(path) == workspacePathKey(project.path),
      ))
        workspacePathKey(project.path),
  };

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _canConfirm => _selected.isNotEmpty && _name.text.trim().isNotEmpty;

  void _confirm() {
    if (!_canConfirm) return;
    // Return the picks in the order the user checked them (the selection set
    // preserves insertion order), so the first-checked project leads the list
    // and becomes the workspace's primary member.
    final byKey = {
      for (final project in widget.projects)
        workspacePathKey(project.path): project,
    };
    final chosen = <Project>[
      for (final key in _selected)
        if (byKey.containsKey(key)) byKey[key]!,
    ];
    Navigator.pop(
      context,
      WorkspacePickerResult(name: _name.text.trim(), projects: chosen),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('合成工作区', style: theme.textTheme.titleLarge),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              autofocus: true,
              maxLength: 60,
              decoration: const InputDecoration(
                labelText: '工作区名称',
                hintText: '例如：桌面工具集',
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _confirm(),
            ),
            const SizedBox(height: 4),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final project in widget.projects)
                    CheckboxListTile(
                      key: ValueKey('workspace-picker-${project.path}'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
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
                      value: _selected.contains(workspacePathKey(project.path)),
                      onChanged: (value) => setState(() {
                        final key = workspacePathKey(project.path);
                        if (value == true) {
                          _selected.add(key);
                        } else {
                          _selected.remove(key);
                        }
                      }),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _canConfirm ? _confirm : null,
                  child: const Text('合成工作区'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
