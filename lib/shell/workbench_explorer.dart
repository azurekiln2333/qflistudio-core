import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../i18n/studio_localizations.dart';
import '../models/project.dart';
import '../theme/qfli_tokens.dart';
import '../widgets/material_symbols.dart';
import '../workbench/local_copy.dart';
import '../workspace/saved_workspace.dart';
import 'shortcut_label.dart';
import 'workbench_theme.dart';
import 'large_screen_controller.dart';

/// Which list the Explorer sidebar shows: real projects or saved workspaces.
///
/// The selection is owned by the caller (the retained HomeTab), so it survives
/// rebuilds and defaults to the project list, matching the previous behaviour.
enum WorkbenchExplorerSegment { projects, workspaces }

/// Two retained pages in the shell's single Explorer sidebar slot.
class WorkbenchExplorer extends StatefulWidget {
  const WorkbenchExplorer({
    super.key,
    required this.controller,
    required this.projects,
    required this.files,
    required this.projectName,
  });

  final LargeScreenController controller;
  final Widget projects;
  final Widget files;
  final String? projectName;

  static const backKey = ValueKey('workbench-explorer-projects');
  static const duration = Duration(milliseconds: 200);

  @override
  State<WorkbenchExplorer> createState() => _WorkbenchExplorerState();
}

class _WorkbenchExplorerState extends State<WorkbenchExplorer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion;
  late double _destination;

  double get _target =>
      widget.projectName != null &&
          widget.controller.explorerPage == ExplorerPage.files
      ? 1
      : 0;

  @override
  void initState() {
    super.initState();
    _destination = _target;
    _motion = AnimationController(
      vsync: this,
      duration: WorkbenchExplorer.duration,
      value: _destination,
    );
    widget.controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(covariant WorkbenchExplorer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
    _changed();
  }

  void _changed() {
    final target = _target;
    if (_destination == target) return;
    _destination = target;
    if (MediaQuery.maybeOf(context)?.disableAnimations ?? false) {
      _motion.value = target;
    } else {
      _motion.animateTo(
        target,
        duration: WorkbenchExplorer.duration,
        curve: Curves.easeInOut,
      );
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = StudioLocalizations.of(context);
    final projectsLabel = l.isEnglish
        ? 'Project list'
        : l.isTraditionalChinese
        ? '專案列表'
        : '项目列表';
    return ClipRect(
      child: LayoutBuilder(
        builder: (context, constraints) => AnimatedBuilder(
          animation: _motion,
          builder: (context, _) => Stack(
            fit: StackFit.expand,
            children: [
              _page(
                key: const ValueKey('workbench-explorer-project-page'),
                active: _target == 0,
                offset: -_motion.value * constraints.maxWidth,
                child: widget.projects,
              ),
              _page(
                key: const ValueKey('workbench-explorer-files-page'),
                active: _target == 1,
                offset: (1 - _motion.value) * constraints.maxWidth,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: LargeScreenScope.isDesktop(context) ? 40 : 48,
                      child: Row(
                        children: [
                          IconButton(
                            key: WorkbenchExplorer.backKey,
                            tooltip: projectsLabel,
                            onPressed: widget.controller.showProjects,
                            icon: const SymbolIcon(MaterialSymbols.arrowBack),
                          ),
                          Expanded(
                            child: Text(
                              widget.projectName ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(child: widget.files),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _page({
    required Key key,
    required bool active,
    required double offset,
    required Widget child,
  }) => Offstage(
    key: key,
    offstage: !active && !_motion.isAnimating,
    child: Transform.translate(
      offset: Offset(offset, 0),
      child: TickerMode(
        enabled: active,
        child: ExcludeFocus(
          excluding: !active,
          child: ExcludeSemantics(
            excluding: !active,
            child: IgnorePointer(ignoring: !active, child: child),
          ),
        ),
      ),
    ),
  );
}

/// Workbench-only project chrome. Phone Home continues to render its own UI.
class WorkbenchProjectsPanel extends StatelessWidget {
  const WorkbenchProjectsPanel({
    super.key,
    required this.searchController,
    required this.onSearchChanged,
    required this.onCreate,
    required this.body,
    required this.filterItems,
    required this.moreItems,
    required this.progress,
    this.onOpenFolder,
    this.onClone,
    this.segment = WorkbenchExplorerSegment.projects,
    this.onSegmentChanged,
    this.workspaceBody,
  });

  final TextEditingController searchController;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onCreate;
  final VoidCallback? onOpenFolder;
  final VoidCallback? onClone;
  final List<Widget> filterItems;
  final List<Widget> moreItems;
  final Widget body;
  final Widget progress;

  /// Currently shown list. Defaults to projects so existing callers and the
  /// retained desktop contract are unchanged.
  final WorkbenchExplorerSegment segment;

  /// Switch between the project table and the workspace table. When null the
  /// toggle is not rendered and [body] is always shown.
  final ValueChanged<WorkbenchExplorerSegment>? onSegmentChanged;

  /// The saved-workspace table. When null the toggle is not rendered.
  final Widget? workspaceBody;

  static const ValueKey<String> headerKey = ValueKey<String>(
    'workbench-project-header',
  );
  static const ValueKey<String> searchKey = ValueKey<String>(
    'workbench-project-search',
  );
  static const ValueKey<String> segmentKey = ValueKey<String>(
    'workbench-explorer-segment',
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = StudioLocalizations.of(context);
    final desktop = LargeScreenScope.isDesktop(context);
    final target = desktop ? 32.0 : 48.0;
    final showSegments = workspaceBody != null && onSegmentChanged != null;
    final showProjects =
        !showSegments || segment == WorkbenchExplorerSegment.projects;
    Widget button(
      String icon,
      String label,
      String keys,
      VoidCallback? action,
    ) => IconButton(
      tooltip: '$label (${shortcutLabel(keys)})',
      constraints: BoxConstraints.tightFor(width: target, height: target),
      padding: EdgeInsets.zero,
      iconSize: 18,
      onPressed: action,
      icon: SymbolIcon(icon),
    );
    Widget menu(String icon, String label, List<Widget> items) => MenuAnchor(
      menuChildren: items,
      builder: (context, controller, _) => IconButton(
        tooltip: label,
        constraints: BoxConstraints.tightFor(width: target, height: target),
        padding: EdgeInsets.zero,
        iconSize: 18,
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
        icon: SymbolIcon(icon),
      ),
    );
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            key: WorkbenchProjectsPanel.headerKey,
            height: desktop ? 40 : 48,
            child: Row(
              children: [
                const SizedBox(width: 12),
                if (showSegments)
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _SegmentToggle(
                        segment: segment,
                        onChanged: onSegmentChanged!,
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: Text(
                      l.isEnglish
                          ? 'Projects'
                          : l.isTraditionalChinese
                          ? '專案'
                          : '项目',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                button(
                  MaterialSymbols.createNewFolder,
                  l.createProject,
                  'Ctrl+Shift+N',
                  onCreate,
                ),
                if (onOpenFolder != null)
                  button(
                    MaterialSymbols.folderOpen,
                    l.addExistingProject,
                    'Ctrl+O',
                    onOpenFolder,
                  ),
                if (onClone != null)
                  button(
                    MaterialSymbols.cloudDownload,
                    l.isEnglish ? 'Clone repository' : '克隆仓库',
                    'Ctrl+Shift+G',
                    onClone,
                  ),
                menu(MaterialSymbols.moreVert, l.more, moreItems),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: desktop ? 36 : 48,
                    child: TextField(
                      key: WorkbenchProjectsPanel.searchKey,
                      controller: searchController,
                      onChanged: onSearchChanged,
                      style: theme.textTheme.bodySmall,
                      decoration: InputDecoration(
                        hintText: l.searchProjectHint,
                        isDense: true,
                        filled: true,
                        fillColor: theme.colorScheme.surfaceContainerHigh,
                        prefixIcon: const SymbolIcon(
                          MaterialSymbols.search,
                          size: 18,
                        ),
                        prefixIconConstraints: const BoxConstraints(
                          minWidth: 32,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 8,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: QfliTokens.radiusAll,
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: QfliTokens.radiusAll,
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: QfliTokens.radiusAll,
                          borderSide: BorderSide(
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                menu(
                  MaterialSymbols.filterList,
                  l.isEnglish ? 'Filter projects' : '筛选项目',
                  filterItems,
                ),
              ],
            ),
          ),
          progress,
          Expanded(child: showProjects ? body : workspaceBody!),
        ],
      ),
    );
  }
}

/// The 「项目 / 工作区」 switch in the Explorer header on desktop.
///
/// One radius (8), the selected side uses the tonal indicator, and the control
/// is a single segmented button rather than a TabBar, per screens.md §1.1.
class _SegmentToggle extends StatelessWidget {
  const _SegmentToggle({required this.segment, required this.onChanged});

  final WorkbenchExplorerSegment segment;
  final ValueChanged<WorkbenchExplorerSegment> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = StudioLocalizations.of(context);
    final projects = l.isEnglish
        ? 'Projects'
        : l.isTraditionalChinese
        ? '專案'
        : '项目';
    final workspaces = l.isEnglish
        ? 'Workspaces'
        : l.isTraditionalChinese
        ? '工作區'
        : '工作区';
    return SegmentedButton<WorkbenchExplorerSegment>(
      key: WorkbenchProjectsPanel.segmentKey,
      showSelectedIcon: false,
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        minimumSize: const WidgetStatePropertyAll(Size(0, 30)),
        textStyle: WidgetStatePropertyAll(theme.textTheme.labelMedium),
        shape: WidgetStatePropertyAll<OutlinedBorder>(
          RoundedRectangleBorder(borderRadius: QfliTokens.radiusAll),
        ),
      ),
      segments: [
        ButtonSegment(
          value: WorkbenchExplorerSegment.projects,
          label: Text(projects, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        ButtonSegment(
          value: WorkbenchExplorerSegment.workspaces,
          label: Text(workspaces, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
      selected: {segment},
      onSelectionChanged: (selection) => onChanged(selection.first),
    );
  }
}

/// Presence of a project on this computer, resolved from real registry fields.
///
/// This is deliberately not the five-segment 「等你 / 在跑」 model: that data
/// model is still unassigned (feature-preservation-audit §二). Until it lands
/// the row shows only facts the registry actually owns.
enum WorkbenchProjectPresence { local, cloud, external, device }

/// Resolves the on-this-computer presence of [project] from real fields.
WorkbenchProjectPresence projectPresenceOf(Project project) {
  if (project.isDevice) return WorkbenchProjectPresence.device;
  if (project.isCloud) return WorkbenchProjectPresence.cloud;
  if (project.isExternalFolder) return WorkbenchProjectPresence.external;
  return WorkbenchProjectPresence.local;
}

/// Formats the 「这台电脑」 column from a real [LocalCopyStatus].
///
/// Null means the inspector has not reported yet: the column stays blank
/// rather than guessing a state. Wording follows design.md 「用词」.
String workbenchPresenceLabel(
  Project project,
  LocalCopyStatus? status,
  StudioLocalizations l,
) {
  if (status == null) return '';
  String pick(String en, String zhHant, String zhHans) => l.isEnglish
      ? en
      : l.isTraditionalChinese
      ? zhHant
      : zhHans;
  if (project.isDevice) {
    return pick('From a paired computer', '來自配對電腦', '来自配对电脑');
  }
  final unpushed = status.unpushed;
  if (unpushed != null && unpushed > 0) {
    return pick(
      '$unpushed commit${unpushed == 1 ? '' : 's'} not pushed',
      '$unpushed 個提交沒推送',
      '$unpushed 个提交没推送',
    );
  }
  final behind = status.behind;
  if (behind != null && behind > 0) {
    return pick(
      'Behind $behind commit${behind == 1 ? '' : 's'}',
      '落後 $behind 個提交',
      '落后 $behind 个提交',
    );
  }
  switch (status.phase) {
    case LocalCopyPhase.downloading:
      final progress = status.progress;
      if (progress != null) {
        final percent = (progress * 100).round();
        return pick('Downloading $percent%', '下載中 $percent%', '下载中 $percent%');
      }
      return pick('Downloading', '下載中', '下载中');
    case LocalCopyPhase.notDownloaded:
      return pick('Not downloaded', '沒下載', '没下载');
    case LocalCopyPhase.failed:
      return pick('Download failed, resume it', '沒下完，接著下', '没下完，接着下');
    case LocalCopyPhase.partial:
      return pick('Recent history only', '只有近期歷史', '只有近期历史');
    case LocalCopyPhase.complete:
      if (status.isRepository) {
        return pick('Downloaded', '已下載', '已下载');
      }
      if (project.isExternalFolder) {
        return pick('External folder', '外部資料夾', '外部文件夹');
      }
      if (project.isCloud) {
        return pick('Downloaded', '已下載', '已下载');
      }
      return pick('Downloaded', '已下載', '已下载');
  }
}

/// Formats a registry timestamp for the 「最近」 column. No fake relative data:
/// only the stored timestamp, rendered locally with tabular figures.
String formatWorkbenchTime(DateTime value, StudioLocalizations l) {
  final local = value.toLocal();
  String two(int number) => number.toString().padLeft(2, '0');
  return '${local.year}/${two(local.month)}/${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

/// A flat, compact row with an independent menu for project operations.
///
/// Refreshed into a real desktop table row: the name column keeps the existing
/// icon and open affordance, and trailing columns carry real registry facts
/// (favourite, language, presence on this computer, last-opened time). All
/// operations stay in [menuItems], wired by the retained HomeTab. Height, key,
/// current/opened semantics and the project-path tooltip are unchanged.
class WorkbenchProjectRow extends StatelessWidget {
  const WorkbenchProjectRow({
    super.key,
    required this.project,
    required this.current,
    required this.opened,
    required this.onOpen,
    required this.menuItems,
    this.showStatus = false,
    this.status,
  });

  final Project project;
  final bool current;
  final bool opened;
  final VoidCallback onOpen;
  final List<Widget> menuItems;

  /// Render the trailing real-data columns (favourite, language, presence,
  /// last-opened time). Kept opt-in so the narrow 300px sidebar row never
  /// overflows; the wide project table turns it on.
  final bool showStatus;

  /// Real on-this-computer state for the 「这台电脑」 column. Null leaves the
  /// column blank rather than guessing; the inspector reports asynchronously.
  final LocalCopyStatus? status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l = StudioLocalizations.of(context);
    final desktop = LargeScreenScope.isDesktop(context);
    final foreground = current ? scheme.onSecondaryContainer : scheme.onSurface;
    final presenceLabel = workbenchPresenceLabel(project, status, l);
    final muted = current ? foreground : scheme.onSurfaceVariant;
    final showColumns = showStatus && desktop;
    return WorkbenchFocusOutline(
      child: Semantics(
        selected: current,
        child: SizedBox(
          key: ValueKey('workbench-project-${project.id}'),
          height: desktop ? 32 : 48,
          child: Material(
            color: current
                ? scheme.secondaryContainer
                : scheme.surfaceContainerLow,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Tooltip(
                    message: project.path,
                    child: InkWell(
                      onTap: onOpen,
                      mouseCursor: SystemMouseCursors.click,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Row(
                          children: [
                            SymbolIcon(
                              project.isCloud
                                  ? MaterialSymbols.cloud
                                  : MaterialSymbols.folder,
                              size: 18,
                              color: foreground,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                project.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: foreground,
                                ),
                              ),
                            ),
                            if (showColumns && project.favorite)
                              Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: SymbolIcon(
                                  MaterialSymbols.star,
                                  size: 14,
                                  color: scheme.tertiary,
                                ),
                              ),
                            // Language and presence shrink instead of pushing
                            // the row past a narrow explorer width. The name
                            // column above stays the dominant Expanded; these
                            // only take leftover space and ellipsize.
                            if (showColumns && project.language.isNotEmpty)
                              Flexible(
                                child: Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: Text(
                                    project.language,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: muted,
                                    ),
                                  ),
                                ),
                              ),
                            if (showColumns && presenceLabel.isNotEmpty)
                              Flexible(
                                child: Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: Text(
                                    presenceLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: muted,
                                    ),
                                  ),
                                ),
                              ),
                            if (showColumns)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: Text(
                                  formatWorkbenchTime(project.lastOpenedAt, l),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: muted,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            if (opened)
                              SymbolIcon(
                                current
                                    ? MaterialSymbols.radioButtonChecked
                                    : MaterialSymbols.radioButtonUnchecked,
                                size: 12,
                                color: foreground,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                MenuAnchor(
                  menuChildren: menuItems,
                  builder: (context, controller, _) => IconButton(
                    tooltip: StudioLocalizations.of(context).more,
                    constraints: BoxConstraints.tightFor(
                      width: desktop ? 28 : 48,
                      height: desktop ? 32 : 48,
                    ),
                    padding: EdgeInsets.zero,
                    icon: SymbolIcon(
                      MaterialSymbols.moreHoriz,
                      size: 16,
                      color: foreground,
                    ),
                    onPressed: () => controller.isOpen
                        ? controller.close()
                        : controller.open(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A keyboard-navigable table of real registered projects.
///
/// Wraps [WorkbenchProjectRow] so the list shares one focus traversal: up/down
/// moves a highlight, enter opens, space asks for details. This is the desktop
/// counterpart to the phone list and keeps every per-row operation in
/// [menuBuilder]. Narrow windows keep the desktop row (no phone cards), per the
/// width table in design.md; [narrow] documents that intent for callers.
class WorkbenchProjectTable extends StatefulWidget {
  const WorkbenchProjectTable({
    super.key,
    required this.projects,
    required this.currentId,
    required this.openedIds,
    required this.onOpen,
    required this.menuBuilder,
    this.onDetails,
    this.statuses = const {},
    this.narrow = false,
  });

  final List<Project> projects;
  final String? currentId;
  final Set<String> openedIds;
  final ValueChanged<Project> onOpen;
  final ValueChanged<Project>? onDetails;
  final List<Widget> Function(Project project) menuBuilder;

  /// Real on-this-computer state per project id for the 「这台电脑」 column.
  /// Missing entries leave the column blank until the inspector reports.
  final Map<String, LocalCopyStatus> statuses;

  /// Two-line rows under 720px, still desktop-styled (no phone cards).
  final bool narrow;

  static const ValueKey<String> tableKey = ValueKey<String>(
    'workbench-project-table',
  );

  @override
  State<WorkbenchProjectTable> createState() => _WorkbenchProjectTableState();
}

class _WorkbenchProjectTableState extends State<WorkbenchProjectTable> {
  final _focusNode = FocusNode();
  int _highlighted = 0;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final count = widget.projects.length;
    if (count == 0) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      setState(() => _highlighted = (_highlighted + 1) % count);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      setState(() => _highlighted = (_highlighted - 1 + count) % count);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter) {
      widget.onOpen(widget.projects[_highlighted]);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.space) {
      if (widget.onDetails == null) return KeyEventResult.ignored;
      widget.onDetails!(widget.projects[_highlighted]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    if (_highlighted >= widget.projects.length) {
      _highlighted = widget.projects.isEmpty ? 0 : widget.projects.length - 1;
    }
    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _onKey,
      child: ListView.builder(
        key: WorkbenchProjectTable.tableKey,
        padding: EdgeInsets.zero,
        itemCount: widget.projects.length,
        itemBuilder: (context, index) {
          final project = widget.projects[index];
          return WorkbenchProjectRow(
            project: project,
            current: project.id == widget.currentId,
            opened: widget.openedIds.contains(project.id),
            onOpen: () => widget.onOpen(project),
            menuItems: widget.menuBuilder(project),
            showStatus: !widget.narrow,
            status: widget.statuses[project.id],
          );
        },
      ),
    );
  }
}

/// The desktop saved-workspace table, per screens.md §1.1.
///
/// Columns: 名字、成员、这台电脑、最近. Rows carry only facts the workspace
/// record actually owns; opening validates and resolves members in the
/// retained workspace flow (the caller wires [onOpen] to it). The
/// 「在做的事」 column is omitted until the task data model is assigned, rather
/// than fabricated.
class WorkbenchWorkspaceTable extends StatefulWidget {
  const WorkbenchWorkspaceTable({
    super.key,
    required this.workspaces,
    this.onOpen,
    this.onMenu,
  });

  final List<SavedWorkspace> workspaces;
  final ValueChanged<SavedWorkspace>? onOpen;
  final ValueChanged<SavedWorkspace>? onMenu;

  static const ValueKey<String> tableKey = ValueKey<String>(
    'workbench-workspace-table',
  );

  @override
  State<WorkbenchWorkspaceTable> createState() =>
      _WorkbenchWorkspaceTableState();
}

class _WorkbenchWorkspaceTableState extends State<WorkbenchWorkspaceTable> {
  final _focusNode = FocusNode();
  int _highlighted = 0;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final count = widget.workspaces.length;
    if (count == 0) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      setState(() => _highlighted = (_highlighted + 1) % count);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      setState(() => _highlighted = (_highlighted - 1 + count) % count);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter) {
      if (widget.onOpen == null) return KeyEventResult.ignored;
      widget.onOpen!(widget.workspaces[_highlighted]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l = StudioLocalizations.of(context);
    if (widget.workspaces.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SymbolIcon(
                MaterialSymbols.workspaces,
                size: 48,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(height: 12),
              Text(
                l.isEnglish
                    ? 'Group projects you change together into one workspace.'
                    : l.isTraditionalChinese
                    ? '把幾個一起改的專案放成一個工作區。'
                    : '把几个一起改的项目放成一个工作区。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (_highlighted >= widget.workspaces.length) {
      _highlighted = widget.workspaces.length - 1;
    }
    final headerStyle = theme.textTheme.labelMedium?.copyWith(
      color: scheme.onSurfaceVariant,
      fontWeight: FontWeight.w600,
    );
    Widget headerCell(String label, {int flex = 1}) => Expanded(
      flex: flex,
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: headerStyle,
      ),
    );
    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            key: WorkbenchWorkspaceTable.tableKey,
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
            ),
            child: Row(
              children: [
                headerCell(
                  l.isEnglish
                      ? 'Name'
                      : l.isTraditionalChinese
                      ? '名字'
                      : '名字',
                  flex: 3,
                ),
                headerCell(
                  l.isEnglish
                      ? 'Members'
                      : l.isTraditionalChinese
                      ? '成員'
                      : '成员',
                  flex: 3,
                ),
                headerCell(
                  l.isEnglish
                      ? 'On this computer'
                      : l.isTraditionalChinese
                      ? '這台電腦'
                      : '这台电脑',
                  flex: 2,
                ),
                headerCell(
                  l.isEnglish
                      ? 'Recent'
                      : l.isTraditionalChinese
                      ? '最近'
                      : '最近',
                  flex: 2,
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: EdgeInsets.zero,
              itemCount: widget.workspaces.length,
              itemBuilder: (context, index) {
                final workspace = widget.workspaces[index];
                final selected = index == _highlighted;
                final members = workspace.members;
                final memberNames = members
                    .map((member) => member.name)
                    .join('、');
                final memberLabel = l.isEnglish
                    ? '${members.length} projects · $memberNames'
                    : l.isTraditionalChinese
                    ? '${members.length} 個專案 · $memberNames'
                    : '${members.length} 个项目 · $memberNames';
                return WorkbenchFocusOutline(
                  child: Material(
                    color: selected
                        ? scheme.surfaceContainerHigh
                        : scheme.surfaceContainerLow,
                    child: InkWell(
                      onTap: widget.onOpen == null
                          ? null
                          : () => widget.onOpen!(workspace),
                      mouseCursor: SystemMouseCursors.click,
                      child: Container(
                        height: 42,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: scheme.outlineVariant),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: Row(
                                children: [
                                  SymbolIcon(
                                    MaterialSymbols.workspaces,
                                    size: 16,
                                    color: scheme.primary,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      workspace.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Expanded(
                              flex: 3,
                              child: Text(
                                memberLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                l.isEnglish
                                    ? 'This computer'
                                    : l.isTraditionalChinese
                                    ? '這台電腦'
                                    : '这台电脑',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                formatWorkbenchTime(workspace.updatedAt, l),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                            if (widget.onMenu != null)
                              SizedBox(
                                width: 28,
                                height: 32,
                                child: IconButton(
                                  tooltip: l.more,
                                  padding: EdgeInsets.zero,
                                  iconSize: 16,
                                  icon: SymbolIcon(
                                    MaterialSymbols.moreHoriz,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                  onPressed: () => widget.onMenu!(workspace),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
