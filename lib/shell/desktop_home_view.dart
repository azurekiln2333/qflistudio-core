// 电脑首页主区（无打开项目时）。规格：qflistudio-next 任务 12-26-workbench-ui
// design.md、screens.md §1/§1.1、dispatch-20261228 §12/§14，参考图
// reference/desktop-home.png。
//
// 主区是一块浅底上的白色圆角卡片（圆角 QfliTokens.radius）。标题行含
// 「项目 / 工作区」切换 + 筛选条 + 右侧实心薄荷主按钮（说件事）和
// 新建/打开/克隆入口（工作区态含新建工作区）。下方依次是「等你」卡片区
// （DesktopWaitingRow，无等你会话不占位）和项目表格 / 工作区表格。
//
// 只用真实数据：项目来自 ProjectStore，「这台电脑」列来自 LocalCopyResolver，
// 「在做的事」列来自 HarnessHub 会话，工作区来自 WorkspaceStore。大小、
// 备份或来源两列没有数据源，留空不编（feature-preservation-audit 禁编造）。

import 'package:flutter/material.dart';

import '../harness/harness_host.dart';
import '../harness/hub/harness_hub.dart';
import '../models/project.dart';
import '../theme/qfli_tokens.dart';
import '../workbench/local_copy.dart';
import '../workspace/saved_workspace.dart';
import 'desktop_project_table.dart';
import 'desktop_waiting_row.dart';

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
    required this.onCloneRepository,
    required this.onCreateWorkspace,
    required this.onOpenSession,
    required this.onOpenSessionDetails,
    required this.onDownloadProject,
    required this.onPushProject,
    this.filterChips = const [],
    this.sizes = const {},
    this.backupLabels = const {},
  });

  /// 当前是「项目」态还是「工作区」态。
  final bool projectsMode;
  final ValueChanged<bool> onModeChanged;

  /// 「项目」态的清单（接线方已按筛选条过滤、按最近排序）。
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

  /// 标题行的筛选条（全部、收藏、没推送、没备份、没下载、复刻来的）。由
  /// 接线方用现有 HomeTab 筛选状态构建成芯片；只在「项目」态渲染。
  final List<Widget> filterChips;

  /// 「大小」列字节数。当前无数据源，接线方传空表留空。
  final Map<String, int> sizes;

  /// 「备份或来源」列标签。当前无数据源，接线方传空表留空。
  final Map<String, String> backupLabels;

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
    // 浅底上一整块白色圆角卡片。
    return Container(
      key: viewKey,
      color: tokens.bgDesktop,
      padding: const EdgeInsets.fromLTRB(4, 2, 12, 12),
      child: Container(
        decoration: BoxDecoration(
          color: tokens.card,
          borderRadius: QfliTokens.radiusAll,
        ),
        padding: const EdgeInsets.fromLTRB(22, 16, 22, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _titleRow(context, tokens),
            const SizedBox(height: 12),
            // 「等你」卡片区：无等你会话不占位。只在「项目」态显示。
            if (projectsMode)
              DesktopWaitingRow(
                hub: hub,
                projects: projects,
                onOpenSession: onOpenSession,
                onOpenDetails: onOpenSessionDetails,
              ),
            // 表格：主区宽 < 760 时项目表只留四列。
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact =
                      constraints.maxWidth < desktopProjectTableWideMinWidth;
                  return projectsMode
                      ? DesktopProjectTable(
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
                        )
                      : DesktopWorkspaceTable(
                          workspaces: workspaces,
                          onOpen: onOpenWorkspace,
                          menuBuilder: workspaceMenuBuilder,
                          sessions: _sessionsByPath(),
                        );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _titleRow(BuildContext context, QfliTokens tokens) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // 大字标题 + 「项目 / 工作区」切换。
        _ModeSwitch(
          projectsMode: projectsMode,
          onChanged: onModeChanged,
          projectsTabKey: projectsTabKey,
          workspacesTabKey: workspacesTabKey,
        ),
        const SizedBox(width: 14),
        // 筛选条只在「项目」态显示。
        if (projectsMode && filterChips.isNotEmpty) ...[
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: filterChips),
            ),
          ),
        ] else
          const Spacer(),
        // 右侧入口：项目态折叠新建/打开/克隆到紧凑 + 菜单，工作区态保留
        // 新建工作区，最右实心薄荷主按钮「说件事」（照参考图）。
        if (projectsMode) ...[
          MenuAnchor(
            key: const ValueKey('desktop-home-add-menu'),
            menuChildren: [
              MenuItemButton(
                leadingIcon: const Icon(
                  Icons.create_new_folder_outlined,
                  size: 18,
                ),
                onPressed: onCreateProject,
                child: const Text('新建项目'),
              ),
              MenuItemButton(
                leadingIcon: const Icon(Icons.folder_open_outlined, size: 18),
                onPressed: onOpenFolder,
                child: const Text('打开文件夹'),
              ),
              if (onCloneRepository != null)
                MenuItemButton(
                  leadingIcon: const Icon(
                    Icons.cloud_download_outlined,
                    size: 18,
                  ),
                  onPressed: onCloneRepository,
                  child: const Text('克隆仓库'),
                ),
            ],
            builder: (context, controller, _) => Tooltip(
              message: '新建或打开',
              child: SizedBox(
                width: 34,
                height: 34,
                child: Material(
                  color: tokens.sunk,
                  borderRadius: QfliTokens.radiusAll,
                  child: InkWell(
                    key: const ValueKey('desktop-home-add-button'),
                    borderRadius: QfliTokens.radiusAll,
                    onTap: () => controller.isOpen
                        ? controller.close()
                        : controller.open(),
                    child: Icon(Icons.add, size: 18, color: tokens.ink),
                  ),
                ),
              ),
            ),
          ),
        ] else ...[
          _ghostButton(
            context,
            icon: Icons.workspaces_outline,
            label: '新建工作区',
            onPressed: onCreateWorkspace,
          ),
        ],
        const SizedBox(width: 8),
        SizedBox(
          height: 34,
          child: FilledButton.icon(
            key: sayButtonKey,
            onPressed: onSay,
            icon: const Icon(Icons.add_box_outlined, size: 17),
            label: const Text('说件事'),
            style: FilledButton.styleFrom(
              backgroundColor: tokens.brand,
              foregroundColor: tokens.onBrand,
              padding: const EdgeInsets.symmetric(horizontal: 14),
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
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
  }) {
    final tokens = qfliTokens(context);
    return TextButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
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

  /// 「工作区」表的会话，按 cwd 归到成员项目 path。
  Map<String, HarnessSessionInfo> _sessionsByPath() {
    final byPath = <String, HarnessSessionInfo>{};
    for (final session in _sessions()) {
      final cwd = session.cwd;
      if (cwd == null || cwd.isEmpty) continue;
      final existing = byPath[cwd];
      final existingAt = existing?.updatedAt;
      final at = session.updatedAt;
      if (existing == null ||
          (at != null && (existingAt == null || at.isAfter(existingAt)))) {
        byPath[cwd] = session;
      }
    }
    return byPath;
  }
}

/// 「项目 / 工作区」切换：大字标题跟着当前态走，点另一词切换。
///
/// 照参考图：选中项是大字（23/28 700），另一词是小字浅色，点击切换。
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
    Widget word(String label, bool selected, Key key, VoidCallback onTap) {
      return InkWell(
        key: key,
        borderRadius: QfliTokens.radiusAll,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Text(
            label,
            style: selected
                ? theme.textTheme.headlineSmall?.copyWith(
                    color: tokens.ink,
                    fontWeight: FontWeight.w700,
                    fontSize: 23,
                  )
                : theme.textTheme.titleMedium?.copyWith(color: tokens.mute),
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
        const SizedBox(width: 10),
        word('工作区', !projectsMode, workspacesTabKey, () => onChanged(false)),
      ],
    );
  }
}
