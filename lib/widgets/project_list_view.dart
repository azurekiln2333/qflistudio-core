import 'package:flutter/material.dart';

import '../models/project.dart';
import '../pages/home_project_tabs.dart';
import '../theme/qfli_tokens.dart';
import '../workspace/workspace_store.dart';
import 'project_card.dart';

/// How a merge is completed. Receives the selected local projects in selection
/// order; returns an error message to show, or null on success. When it is not
/// supplied the list runs the default wiring: ask for a name, then save a real
/// workspace through the injected [ProjectListView.workspaceStore].
typedef OnMergeSelected = Future<String?> Function(List<Project> projects);

/// Drives multi-select from outside the list.
///
/// Home's menu 「选择」 entry, keyboard ctrl-click and escape, and the list's own
/// rows all act on one [ProjectSelection] through this controller, so a gesture
/// on the phone and a key press on the desktop always agree. The controller
/// wraps the immutable [ProjectSelection] value and notifies on every change;
/// the list rebuilds from it. It is optional: when Home does not supply one the
/// list keeps its own internal selection (long-press driven) and behaves
/// exactly as before.
class ProjectSelectionController extends ChangeNotifier {
  ProjectSelection _selection = const ProjectSelection.idle();

  /// The current selection value.
  ProjectSelection get selection => _selection;

  void _apply(ProjectSelection next) {
    if (identical(next, _selection)) return;
    _selection = next;
    notifyListeners();
  }

  /// Enters selection mode (the menu 「选择」 entry), selecting [project] when
  /// given. Cloud projects never activate a selection.
  void enter([Project? project]) =>
      _apply(project == null ? _selection : _selection.enter(project));

  /// Toggles [project]'s membership (a ctrl-click or a row tap in selection
  /// mode). Cloud projects are never added.
  void toggle(Project project) => _apply(_selection.toggle(project));

  /// Leaves selection mode and clears it (escape / 「取消」).
  void cancel() => _apply(_selection.cancel());

  /// The selected local projects, in tap order, resolved against [candidates].
  List<Project> mergeableProjects(Iterable<Project> candidates) =>
      _selection.mergeableProjects(candidates);
}

/// Builds one project row. When it is not supplied the list defaults to the
/// shared [ProjectCard], wiring only the callbacks a workspace merge needs
/// (open + remove are no-ops in that default, because Home owns the real ones).
typedef ProjectRowBuilder = Widget Function(
  BuildContext context,
  Project project, {
  required bool selectionMode,
  required bool selected,
  required VoidCallback? onToggleSelect,
  required VoidCallback onLongPress,
});

/// A single rounded block of project rows with long-press multi-select.
///
/// Per `design.md` a list of projects is one solid block: the outer four
/// corners use the app's single radius ([QfliTokens.radius]) and the rows
/// inside are separated by a two-pixel gap, not by per-row cards. The block
/// fills with `surfaceContainerLow` so the gaps read as thin lines of the page
/// background showing through.
///
/// Long-press (or the supplied [selectionController]) enters multi-select:
/// tapping rows toggles them, a top bar shows 「已选 N 个」 with 「合成工作区」
/// and 「取消」. Merging writes a real workspace through [WorkspaceStore];
/// cloud projects cannot be selected (a workspace is local-only). Cancelling
/// exits multi-select and clears the selection without touching the store.
class ProjectListView extends StatefulWidget {
  const ProjectListView({
    super.key,
    required this.projects,
    this.itemBuilder,
    this.workspaceStore,
    this.onMergeSelected,
    this.onOpenProject,
    this.onRemoveProject,
    this.onToggleFavorite,
    this.selectionController,
    this.empty,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 96),
  });

  /// The projects to render, already filtered and ordered by the caller.
  final List<Project> projects;

  /// Builds one row. Null uses the default [ProjectCard] wiring.
  final ProjectRowBuilder? itemBuilder;

  /// Where a merged workspace is saved. Null uses [WorkspaceStore.instance].
  final WorkspaceStore? workspaceStore;

  /// Custom merge completion. Null runs the default name-and-save wiring.
  final OnMergeSelected? onMergeSelected;

  /// Opens a project. Null rows do nothing on tap outside selection mode.
  final ValueChanged<Project>? onOpenProject;

  /// Removes a project from the list. Null hides the remove action's effect.
  final ValueChanged<Project>? onRemoveProject;

  /// Toggles a project's favourite flag. Null hides the favourite menu entry.
  final ValueChanged<Project>? onToggleFavorite;

  /// Shares selection with Home's menu and keyboard actions. Null keeps the
  /// list's own internal long-press selection (the default).
  final ProjectSelectionController? selectionController;

  /// Shown when [projects] is empty. Defaults to nothing.
  final Widget? empty;

  /// Outer padding around the whole block.
  final EdgeInsets padding;

  @override
  State<ProjectListView> createState() => ProjectListViewState();
}

class ProjectListViewState extends State<ProjectListView> {
  /// The list's own selection when no [ProjectListView.selectionController] is
  /// supplied. Backed by the same [ProjectSelection] value as a controller so
  /// both paths behave identically.
  ProjectSelection _internal = const ProjectSelection.idle();

  WorkspaceStore get _store => widget.workspaceStore ?? WorkspaceStore.instance;

  ProjectSelectionController? get _controller => widget.selectionController;

  /// The selection that currently drives the rows: the supplied controller's,
  /// or the internal long-press one when there is no controller.
  ProjectSelection get selection => _controller?.selection ?? _internal;

  /// Whether the list is currently in multi-select mode.
  bool get selectionMode => selection.active;

  /// The selected local projects, in tap order, resolved against the rows.
  List<Project> get selectedProjects =>
      selection.mergeableProjects(widget.projects);

  @override
  void initState() {
    super.initState();
    _controller?.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant ProjectListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectionController != widget.selectionController) {
      oldWidget.selectionController?.removeListener(_onControllerChanged);
      _controller?.addListener(_onControllerChanged);
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() => setState(() {});

  void _applyInternal(ProjectSelection next) {
    if (!identical(next, _internal)) setState(() => _internal = next);
  }

  /// Enters multi-select mode (the menu 「选择」 entry calls this). [project],
  /// when given, is selected right away. Cloud projects never enter.
  void startSelection([Project? project]) {
    if (project != null && project.isCloud) return;
    final controller = _controller;
    if (controller != null) {
      controller.enter(project);
    } else if (project != null) {
      _applyInternal(_internal.enter(project));
    }
    // startSelection(null) with nothing to select is a no-op: the Home menu
    // enters selection through a real row (a long-press or the focused one).
  }

  /// Exits multi-select mode and clears the selection.
  void cancelSelection() {
    if (!selectionMode) return;
    final controller = _controller;
    if (controller != null) {
      controller.cancel();
    } else {
      _applyInternal(_internal.cancel());
    }
  }

  void _toggleSelect(Project project) {
    if (project.isCloud) return;
    final controller = _controller;
    if (controller != null) {
      controller.toggle(project);
    } else {
      _applyInternal(_internal.toggle(project));
    }
  }

  Future<void> _mergeSelected() async {
    final projects = selectedProjects;
    if (projects.isEmpty) return;
    final custom = widget.onMergeSelected;
    if (custom != null) {
      await custom(projects);
      if (mounted) cancelSelection();
      return;
    }
    final saved = await _nameAndSave(projects);
    if (saved && mounted) cancelSelection();
  }

  /// The default wiring: ask for a name, then save through [WorkspaceStore].
  Future<bool> _nameAndSave(List<Project> projects) async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('给这个工作区起个名字'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '工作区名称'),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    if (name == null) return false;
    final result = await _store.save(
      name: name,
      members: projects,
      primary: projects.first,
    );
    if (!mounted) return false;
    if (result.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.error!)),
      );
      return false;
    }
    return true;
  }

  Widget _defaultRow(
    BuildContext context,
    Project project, {
    required bool selectionMode,
    required bool selected,
    required VoidCallback? onToggleSelect,
    required VoidCallback onLongPress,
  }) {
    return ProjectCard(
      project: project,
      selectionMode: selectionMode,
      selected: selected,
      onToggleSelect: onToggleSelect,
      onLongPress: onLongPress,
      onOpen: () => widget.onOpenProject?.call(project),
      onRemove: () => widget.onRemoveProject?.call(project),
      onToggleFavorite: widget.onToggleFavorite == null
          ? null
          : (_) => widget.onToggleFavorite!.call(project),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.projects.isEmpty) {
      return CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Center(child: widget.empty ?? const SizedBox.shrink()),
            ),
          ),
        ],
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final builder = widget.itemBuilder ?? _defaultRow;
    final selectedProjects = this.selectedProjects;
    return Column(
      children: [
        if (selectionMode)
          Material(
            color: scheme.surfaceContainerLow,
            child: SizedBox(
              height: 48,
              child: Row(
                children: [
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      '已选 ${selectedProjects.length} 个',
                      key: const ValueKey('project-selection-count'),
                    ),
                  ),
                  TextButton(
                    onPressed: selectedProjects.isEmpty ? null : _mergeSelected,
                    child: const Text('合成工作区'),
                  ),
                  TextButton(
                    onPressed: cancelSelection,
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                ],
              ),
            ),
          ),
        Expanded(
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: widget.padding,
            itemCount: widget.projects.length,
            itemBuilder: (context, index) {
              final project = widget.projects[index];
              final selected = selection.selects(project);
              final row = builder(
                context,
                project,
                selectionMode: selectionMode,
                selected: selected,
                onToggleSelect: project.isCloud
                    ? null
                    : () => _toggleSelect(project),
                onLongPress: () => startSelection(project),
              );
              final first = index == 0;
              final last = index == widget.projects.length - 1;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (index > 0)
                    const SizedBox(key: ValueKey('project-list-gap'), height: 2),
                  ClipRRect(
                    key: first ? const ValueKey('project-list-block') : null,
                    borderRadius: BorderRadius.vertical(
                      top: first
                          ? const Radius.circular(QfliTokens.radius)
                          : Radius.zero,
                      bottom: last
                          ? const Radius.circular(QfliTokens.radius)
                          : Radius.zero,
                    ),
                    child: ColoredBox(
                      color: scheme.surfaceContainerLow,
                      child: row,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}
