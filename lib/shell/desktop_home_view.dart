// 电脑首页主区（无打开项目时）。规格：qflistudio-next 任务 12-26-workbench-ui
// design.md、screens.md §1/§1.1、dispatch-20261228 §12/§14，参考图
// reference/desktop-home.png。
//
// 只用真实数据：项目来自 ProjectStore，「这台电脑」列来自 LocalCopyResolver，
// 「在做的事」列来自 HarnessHub 会话，工作区来自 WorkspaceStore，大小来自
// 后台量的目录占用，备份或来源来自账号清单和本机 git。不知道的格子留空，
// 不编（feature-preservation-audit 禁编造）。

import 'package:flutter/material.dart';

import '../harness/harness_host.dart';
import '../harness/hub/harness_hub.dart';
import '../models/project.dart';
import '../services/path_key.dart';
import '../theme/qfli_motion.dart';
import '../theme/qfli_tokens.dart';
import '../widgets/material_symbols.dart';
import '../workbench/local_copy.dart';
import '../workspace/saved_workspace.dart';
import 'desktop_project_table.dart';
import 'desktop_waiting_row.dart';
import 'large_screen_controller.dart';

/// 电脑首页主区。
///
/// 这是一个纯展示组件：所有数据与回调由接线方（HomeTab 的 embedded 大屏
/// 分支）提供，项目菜单、打开、导出、分享、删除等都沿用 HomeTab 现有逻辑，
/// 不在此复制。
class DesktopHomeView extends StatelessWidget {
  const DesktopHomeView({
    super.key,
    required this.projectsMode,
    required this.onModeChanged,
    required this.projects,
    required this.statuses,
    required this.hub,
    required this.currentId,
    required this.openedIds,
    required this.onOpenProject,
    required this.projectMenuBuilder,
    required this.workspaces,
    required this.onOpenWorkspace,
    required this.workspaceMenuBuilder,
    required this.onSay,
    required this.onCreateProject,
    required this.onOpenFolder,
    this.onScanProjects,
    required this.onCloneRepository,
    required this.onCreateWorkspace,
    required this.onOpenSession,
    required this.onOpenSessionDetails,
    required this.onDownloadProject,
    required this.onPushProject,
    this.filterChips = const [],
    this.titleActions = const [],
    this.sizes = const {},
    this.backupLabels = const {},
    this.sortField = ProjectSortField.recent,
    this.sortAscending = false,
    this.onSort,
  });

  /// 当前是「项目」态还是「工作区」态。
  final bool projectsMode;
  final ValueChanged<bool> onModeChanged;

  /// 「项目」态的清单（接线方已按筛选条过滤并按当前字段排序）。
  final List<Project> projects;
  final Map<String, LocalCopyStatus> statuses;

  /// 「等你」卡片区和「在做的事」列的会话来源。
  final HarnessHub hub;

  final String? currentId;
  final Set<String> openedIds;
  final ValueChanged<Project> onOpenProject;
  final List<Widget> Function(Project project) projectMenuBuilder;

  /// 「工作区」态的清单。
  final List<SavedWorkspace> workspaces;
  final ValueChanged<SavedWorkspace> onOpenWorkspace;
  final List<Widget> Function(SavedWorkspace workspace) workspaceMenuBuilder;

  /// 主按钮「说件事」。
  final VoidCallback onSay;
  final VoidCallback onCreateProject;
  final VoidCallback onOpenFolder;
  final VoidCallback? onScanProjects;
  final VoidCallback? onCloneRepository;

  /// 「工作区」态标题行的新建工作区入口。
  final VoidCallback onCreateWorkspace;

  /// 「等你」卡片「去处理」：回到对应会话。
  final ValueChanged<HarnessSessionInfo> onOpenSession;

  /// 「等你」卡片「详情」。
  final ValueChanged<HarnessSessionInfo> onOpenSessionDetails;

  /// 悬停行下载 / 推送按钮。
  final ValueChanged<Project> onDownloadProject;
  final ValueChanged<Project> onPushProject;

  /// 标题行的筛选条（全部、收藏、没推送、没下载、按语言）。由接线方用
  /// HomeTab 筛选状态构建；只在「项目」态渲染。
  final List<Widget> filterChips;

  /// 标题行右侧、「新建或打开」左边的动作（筛选与排序菜单）。只在「项目」
  /// 态渲染。
  final List<Widget> titleActions;

  /// 「大小」列字节数，按项目 id。没量到的留空。
  final Map<String, int> sizes;

  /// 「备份或来源」列标签，按项目 id。不知道的留空。
  final Map<String, String> backupLabels;

  /// 项目表排序状态与表头回调。
  final ProjectSortField sortField;
  final bool sortAscending;
  final ValueChanged<ProjectSortField>? onSort;

  static const ValueKey<String> viewKey = ValueKey<String>('desktop-home');
  static const ValueKey<String> projectsTabKey = ValueKey<String>(
    'desktop-home-tab-projects',
  );
  static const ValueKey<String> workspacesTabKey = ValueKey<String>(
    'desktop-home-tab-workspaces',
  );
  static const ValueKey<String> sayButtonKey = ValueKey<String>(
    'desktop-home-say',
  );

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final insideSheet = LargeScreenScope.maybeOf(context) != null;
    final swapDuration = QfliMotion.duration(context, QfliMotion.swap);
    final swapCurve = QfliMotion.curve(context, QfliMotion.move);

    // 标题和「等你」卡离主区边 22；表格离边 4，它自己的行内容再缩 18，
    // 所以表格里的字跟标题左对齐，悬停底色往外多出 10（preview .sheet
    // 与 .tr）。
    const contentInset = EdgeInsets.symmetric(horizontal: 22);
    const tableInset = EdgeInsets.symmetric(
      horizontal: 22 - desktopProjectTableHeaderPadding,
    );
    final body = LayoutBuilder(
      builder: (context, viewport) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: contentInset, child: _titleRow(context, tokens)),
          const SizedBox(height: 16),
          // 「等你」卡片区：无等你会话不占位。只在「项目」态显示。等你的事
          // 很多时最多占一半高，区内自己滚，不把下面的表格挤没。
          if (projectsMode)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: viewport.maxHeight / 2),
              child: SingleChildScrollView(
                primary: false,
                padding: contentInset,
                child: DesktopWaitingRow(
                  hub: hub,
                  projects: projects,
                  onOpenSession: onOpenSession,
                  onOpenDetails: onOpenSessionDetails,
                ),
              ),
            ),
          // 表格：主区宽 < 760 时项目表只留四列，项目/工作区切换淡入淡出。
          Expanded(
            child: Padding(
              padding: tableInset,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // 按行内容的宽算，两边的内缩不算。
                  final compact =
                      constraints.maxWidth -
                          2 * desktopProjectTableHeaderPadding <
                      desktopProjectTableWideMinWidth;
                  return AnimatedSwitcher(
                    duration: swapDuration,
                    switchInCurve: swapCurve,
                    switchOutCurve: swapCurve,
                    child: projectsMode
                        ? DesktopProjectTable(
                            key: const ValueKey('desktop-home-projects-table'),
                            projects: projects,
                            currentId: currentId,
                            openedIds: openedIds,
                            onOpen: onOpenProject,
                            menuBuilder: projectMenuBuilder,
                            statuses: statuses,
                            sessions: _sessions(),
                            sizes: sizes,
                            backupLabels: backupLabels,
                            compact: compact,
                            onOpenSession: onOpenSession,
                            onDownload: onDownloadProject,
                            onPush: onPushProject,
                            sortField: sortField,
                            sortAscending: sortAscending,
                            onSort: onSort,
                          )
                        : DesktopWorkspaceTable(
                            key: const ValueKey(
                              'desktop-home-workspaces-table',
                            ),
                            workspaces: workspaces,
                            onOpen: onOpenWorkspace,
                            menuBuilder: workspaceMenuBuilder,
                            sessions: _sessionsByPath(),
                          ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );

    if (insideSheet) {
      return Container(
        key: viewKey,
        color: tokens.card,
        padding: const EdgeInsets.only(top: 20),
        child: body,
      );
    }
    return Container(
      key: viewKey,
      color: tokens.bgDesktop,
      padding: const EdgeInsets.fromLTRB(4, 2, 12, 0),
      child: Container(
        decoration: BoxDecoration(
          color: tokens.card,
          borderRadius: QfliTokens.radiusTop,
          border: Border.all(color: tokens.line, width: 0.75),
        ),
        padding: const EdgeInsets.only(top: 20),
        child: body,
      ),
    );
  }

  Widget _titleRow(BuildContext context, QfliTokens tokens) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _ModeSwitch(
          projectsMode: projectsMode,
          onChanged: onModeChanged,
          projectsTabKey: projectsTabKey,
          workspacesTabKey: workspacesTabKey,
        ),
        const SizedBox(width: 18),
        if (projectsMode && filterChips.isNotEmpty) ...[
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: filterChips),
            ),
          ),
        ] else
          const Spacer(),
        if (projectsMode) ...[
          for (final action in titleActions) ...[
            action,
            const SizedBox(width: 2),
          ],
          MenuAnchor(
            key: const ValueKey('desktop-home-add-menu'),
            menuChildren: [
              MenuItemButton(
                leadingIcon: const SymbolIcon(
                  MaterialSymbols.createNewFolder,
                  size: 16,
                ),
                onPressed: onCreateProject,
                child: const Text('新建项目'),
              ),
              MenuItemButton(
                leadingIcon: const SymbolIcon(
                  MaterialSymbols.folderOpen,
                  size: 16,
                ),
                onPressed: onOpenFolder,
                child: const Text('打开文件夹'),
              ),
              if (onScanProjects != null)
                MenuItemButton(
                  key: const ValueKey('desktop-home-scan-projects'),
                  leadingIcon: const SymbolIcon(
                    MaterialSymbols.manageSearch,
                    size: 16,
                  ),
                  onPressed: onScanProjects,
                  child: const Text('扫描项目'),
                ),
              if (onCloneRepository != null)
                MenuItemButton(
                  leadingIcon: const SymbolIcon(
                    MaterialSymbols.cloudDownload,
                    size: 16,
                  ),
                  onPressed: onCloneRepository,
                  child: const Text('克隆仓库'),
                ),
            ],
            builder: (context, controller, _) => Tooltip(
              message: '新建或打开',
              child: SizedBox(
                width: 32,
                height: 32,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    key: const ValueKey('desktop-home-add-button'),
                    borderRadius: QfliTokens.radiusAll,
                    hoverColor: tokens.sunk,
                    onTap: () => controller.isOpen
                        ? controller.close()
                        : controller.open(),
                    child: SymbolIcon(
                      MaterialSymbols.add,
                      size: 18,
                      color: tokens.ink,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ] else ...[
          _ghostButton(
            context,
            icon: MaterialSymbols.workspaces,
            label: '新建工作区',
            onPressed: onCreateWorkspace,
          ),
        ],
        const SizedBox(width: 8),
        SizedBox(
          height: 32,
          child: FilledButton.icon(
            key: sayButtonKey,
            onPressed: onSay,
            icon: const SymbolIcon(MaterialSymbols.addComment, size: 17),
            label: const Text('说件事'),
            style: FilledButton.styleFrom(
              backgroundColor: tokens.brand,
              foregroundColor: tokens.onBrand,
              // 图标往左探 4（preview .bt.pri svg{margin-left:-4px}）。
              padding: const EdgeInsets.fromLTRB(10, 0, 14, 0),
              textStyle: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w600,
                fontSize: 13.5,
              ),
              shape: const RoundedRectangleBorder(
                borderRadius: QfliTokens.radiusAll,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _ghostButton(
    BuildContext context, {
    required String icon,
    required String label,
    required VoidCallback onPressed,
  }) {
    final tokens = qfliTokens(context);
    return TextButton.icon(
      onPressed: onPressed,
      icon: SymbolIcon(icon, size: 17),
      label: Text(label),
      style: TextButton.styleFrom(
        foregroundColor: tokens.ink,
        textStyle: Theme.of(context).textTheme.labelLarge,
        shape: const RoundedRectangleBorder(borderRadius: QfliTokens.radiusAll),
      ),
    );
  }

  /// 「在做的事」列的会话清单。
  List<HarnessSessionInfo> _sessions() => [
    for (final host in hub.hosts)
      if (hub.isListening(host.id)) ...hub.sessionsOf(host.id),
  ];

  /// 「工作区」表的会话，按归一化后的 cwd 归到成员项目 path。
  Map<String, HarnessSessionInfo> _sessionsByPath() {
    final byPath = <String, HarnessSessionInfo>{};
    for (final session in _sessions()) {
      final cwd = session.cwd;
      if (cwd == null || cwd.isEmpty) continue;
      // Windows 斜杠与盘符大小写不一致也认作同一个项目（见 path_key.dart）。
      final key = canonicalPathKey(cwd);
      if (key.isEmpty) continue;
      final existing = byPath[key];
      final existingAt = existing?.updatedAt;
      final at = session.updatedAt;
      if (existing == null ||
          (at != null && (existingAt == null || at.isAfter(existingAt)))) {
        byPath[key] = session;
      }
    }
    return byPath;
  }
}

/// 「项目 / 工作区」切换：大字标题跟着当前态走，点另一词切换并平滑过渡。
class _ModeSwitch extends StatelessWidget {
  const _ModeSwitch({
    required this.projectsMode,
    required this.onChanged,
    required this.projectsTabKey,
    required this.workspacesTabKey,
  });

  final bool projectsMode;
  final ValueChanged<bool> onChanged;
  final Key projectsTabKey;
  final Key workspacesTabKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = qfliTokens(context);
    final duration = QfliMotion.duration(context, QfliMotion.swap);
    final curve = QfliMotion.curve(context, QfliMotion.move);

    Widget word(String label, bool selected, Key key, VoidCallback onTap) {
      final style = selected
          ? (theme.textTheme.headlineSmall ?? const TextStyle()).copyWith(
              color: tokens.ink,
              fontWeight: FontWeight.w700,
              fontSize: 23,
              height: 1.2,
            )
          : (theme.textTheme.titleMedium ?? const TextStyle()).copyWith(
              color: tokens.mute,
              fontWeight: FontWeight.w500,
              fontSize: 15,
              height: 1.2,
            );
      return InkWell(
        key: key,
        borderRadius: QfliTokens.radiusAll,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(0, 2, 4, 2),
          child: AnimatedDefaultTextStyle(
            duration: duration,
            curve: curve,
            style: style,
            child: Text(label),
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        word('项目', projectsMode, projectsTabKey, () => onChanged(true)),
        const SizedBox(width: 8),
        word('工作区', !projectsMode, workspacesTabKey, () => onChanged(false)),
      ],
    );
  }
}
