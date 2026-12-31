import 'package:flutter/material.dart';

import '../models/project.dart';
import '../pages/home_project_tabs.dart';
import '../theme/qfli_tokens.dart';
import '../workspace/workspace_store.dart';
import 'home_project_index.dart';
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
typedef ProjectRowBuilder =
    Widget Function(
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
    this.header,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 96),
  });

  /// The projects to render, already filtered and ordered by the caller.
  final List<Project> projects;

  /// Scrolls with the list, placed before the first project row (Home passes
  /// the activity sections here). Null keeps the exact previous layout.
  final Widget? header;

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
    _scrollController.dispose();
    super.dispose();
  }

  void _onControllerChanged() => setState(() {});

  /// Owns the list's scroll position so the A-to-Z index can jump rows.
  final ScrollController _scrollController = ScrollController();

  /// Lazily-created GlobalKeys, one per project row. Rows are built on demand
  /// by `ListView.builder`; the key lets a far row be located once it exists.
  final List<GlobalKey?> _rowKeys = [];

  GlobalKey _rowKey(int index) {
    while (_rowKeys.length <= index) {
      _rowKeys.add(null);
    }
    return _rowKeys[index] ??= GlobalKey(debugLabel: 'project-row-$index');
  }

  /// Estimated row extent used to reach a far, not-yet-built row. The real
  /// height varies (200% text wraps actions onto a second line), so the jump
  /// is iterative: estimate, lay out, measure, correct. See [_jumpToProject].
  double get _estimatedRowExtent => 96;

  /// Jumps so the project at [index] becomes the first visible row.
  ///
  /// A far row is not laid out yet, so a direct `ensureVisible` finds no
  /// context and returns. Instead this walks in bounded steps: jump to an
  /// estimated offset so the row enters the cache extent and gets built, then
  /// re-measure through the row's GlobalKey and correct, and finally
  /// `ensureVisible(alignment: 0)` to put its top exactly at the list top.
  /// The estimate uses [index] project rows plus the optional header extent.
  /// Each step is guaranteed to advance (the offset grows by at least one
  /// viewport when the row is still unbuilt), so the walk always terminates.
  void _jumpToProject(int index) {
    if (!_scrollController.hasClients) return;
    const maxSteps = 64;
    var steps = 0;

    void step() {
      if (!mounted || !_scrollController.hasClients) return;
      if (steps++ >= maxSteps) return;
      final key = _rowKey(index);
      final rowContext = key.currentContext;
      if (rowContext != null) {
        // Laid out: snap the row top exactly to the list top.
        Scrollable.ensureVisible(
          rowContext,
          alignment: 0,
          duration: Duration.zero,
        );
        return;
      }
      // Not built yet: jump to the estimated offset, but never stall. If the
      // estimate did not move us past where we are (estimate too low or we
      // hit the scroll extent), advance by a full viewport so the row
      // eventually enters the cache extent and gets built.
      final position = _scrollController.position;
      final estimate = _estimatedOffsetFor(
        index,
      ).clamp(0.0, position.maxScrollExtent);
      final current = position.pixels;
      final target = estimate > current + position.viewportDimension * 0.5
          ? estimate
          : (current + position.viewportDimension).clamp(
              0.0,
              position.maxScrollExtent,
            );
      if ((target - current).abs() < 1) {
        // Cannot advance further (already at the extent) yet the row is not
        // built: give up without spinning. The extent clamp means the row is
        // at the very end and should be in the cache after this settle.
        _scrollController.jumpTo(position.maxScrollExtent);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final ctx = key.currentContext;
          if (mounted && ctx != null) {
            Scrollable.ensureVisible(
              ctx,
              alignment: 0,
              duration: Duration.zero,
            );
          }
        });
        return;
      }
      _scrollController.jumpTo(target);
      WidgetsBinding.instance.addPostFrameCallback((_) => step());
    }

    step();
  }

  /// Estimated scroll offset for the project at [index]: the header extent
  /// (measured when laid out, else a guess) plus [index] estimated rows.
  double _estimatedOffsetFor(int index) {
    final headerExtent = _headerExtent();
    return headerExtent + index * _estimatedRowExtent;
  }

  /// The header's measured extent when it is laid out, else an estimate.
  double _headerExtent() {
    if (widget.header == null) return 0;
    final headerContext = _headerKey.currentContext;
    final box = headerContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) return box.size.height;
    return _estimatedRowExtent; // reasonable guess before the header is laid out
  }

  /// Key on the header sliver so its real extent can be measured.
  final GlobalKey _headerKey = GlobalKey(debugLabel: 'project-list-header');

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
      final error = await custom(projects);
      if (!mounted) return;
      if (error == null) {
        cancelSelection();
      } else {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error)));
      }
      return;
    }
    final saved = await saveProjectSelection(context, _store, projects);
    if (saved && mounted) cancelSelection();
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
    if (widget.projects.isEmpty && widget.header == null) {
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
            // 48 is the normal-size height. At 200% text the labels grow, so
            // the bar is allowed to grow too rather than clip or overflow.
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    // The count takes the spare width but never pushes the
                    // actions off: it ellipsizes when space runs out.
                    Expanded(
                      child: Text(
                        '已选 ${selectedProjects.length} 个',
                        key: const ValueKey('project-selection-count'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    // Tighten the action padding and cap the label scale so
                    // 「合成工作区」+「取消」 fit next to the count at 200%
                    // text on a 320-wide screen instead of overflowing.
                    Flexible(
                      child: TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 48),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: selectedProjects.isEmpty
                            ? null
                            : _mergeSelected,
                        child: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('合成工作区', maxLines: 1),
                        ),
                      ),
                    ),
                    Flexible(
                      child: TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 48),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: cancelSelection,
                        child: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('取消', maxLines: 1),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        Expanded(
          child: Stack(
            children: [
              ListView.builder(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                // Reserve room on the right for the A-to-Z bar so it never
                // covers a row action. Only when the bar actually shows.
                // 有分段标题时上边距由标题自己留。
                padding:
                    (widget.header == null
                        ? widget.padding
                        : widget.padding.copyWith(top: 0)) +
                    EdgeInsets.only(
                      right: HomeProjectIndex.isNeeded(widget.projects.length)
                          ? HomeProjectIndex.barWidth + 8
                          : 0,
                    ),
                itemCount:
                    widget.projects.length + (widget.header == null ? 0 : 1),
                itemBuilder: (context, index) {
                  if (widget.header != null) {
                    if (index == 0) {
                      return KeyedSubtree(
                        key: _headerKey,
                        child: widget.header!,
                      );
                    }
                    index -= 1;
                  }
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
                    key: _rowKey(index),
                    children: [
                      if (index > 0)
                        const SizedBox(
                          key: ValueKey('project-list-gap'),
                          height: 2,
                        ),
                      ClipRRect(
                        key: first
                            ? const ValueKey('project-list-block')
                            : null,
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
              // 右侧首字母快速条：只手机超 50 项出现（HomeProjectIndex 内部
              // 判断），多选时让位，不挡行操作。
              if (HomeProjectIndex.isNeeded(widget.projects.length) &&
                  !selectionMode)
                Positioned(
                  right: 4,
                  top: 16,
                  bottom: 16,
                  child: Center(
                    child: HomeProjectIndex(
                      projects: widget.projects,
                      onJump: _jumpToProject,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Creates a workspace from the selected rows. Cancellation preserves selection.
Future<bool> saveProjectSelection(
  BuildContext context,
  WorkspaceStore store,
  List<Project> projects,
) async {
  if (projects.isEmpty) return false;
  var draft = '';
  final name = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('给这个工作区起个名字'),
      content: TextField(
        onChanged: (value) => draft = value,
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
          onPressed: () => Navigator.of(context).pop(draft),
          child: const Text('确认'),
        ),
      ],
    ),
  );
  if (name == null) return false;
  final result = await store.save(
    name: name,
    members: projects,
    primary: projects.first,
  );
  if (!context.mounted) return false;
  if (result.error != null) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(result.error!)));
    return false;
  }
  return true;
}
