// 手机首页「等你 / 在跑 / 其他」三段清单的渲染。
//
// 规格：qflistudio-next 任务 12-26-workbench-ui screens.md §1 第 4、5、6
// 项与「放不下时」。本文件只画外层传进来的真实数据，不发请求，不编占位
// 数据：
// - 等你：blocked 会话，每件一张 WaitingCard（kind: options）；
// - 在跑：working 会话，一行一个 RunningRow；
// - 其他：其余项目，一行一个 ProjectRow，第二行「本机状态 · 分支」。
//
// 会话标题、所属项目名与目录标签复用 project_activity_sections.dart 的
// 规则，不在这里复制一份。

import 'package:flutter/material.dart';

import '../harness/harness_host.dart';
import '../models/project.dart';
import '../theme/qfli_tokens.dart';
import '../workbench/local_copy.dart';
import '../widgets/home_project_index.dart';
import '../widgets/project_activity_sections.dart';
import '../widgets/project_row.dart';
import '../widgets/running_row.dart';
import '../widgets/waiting_card.dart';

/// 手机首页的三段清单：等你、在跑、其他。
///
/// 非空时是 [SingleChildScrollView]（外层直接包 [RefreshIndicator] 可下拉
/// 刷新）；「其他」超过 50 项且不在多选时，右侧浮出 [HomeProjectIndex]
/// 字母快速条，点字母滚到对应项目行。三段全空时用 [SliverFillRemaining]
/// 显示 [empty]。空段不渲染。
class HomePhoneSections extends StatefulWidget {
  const HomePhoneSections({
    super.key,
    required this.allProjects,
    required this.waitingSessions,
    required this.runningSessions,
    required this.otherProjects,
    required this.statusOf,
    required this.hostLabelOf,
    required this.onOpenSession,
    required this.onOpenDetails,
    required this.onOpenProject,
    required this.onShowDetails,
    required this.onLongPressProject,
    required this.selectionMode,
    required this.selectedOf,
    required this.onToggleSelect,
    this.onPushProject,
    this.onDownloadProject,
    this.empty,
    this.padding = const EdgeInsets.fromLTRB(12, 4, 12, 96),
  });

  /// 项目全集：等你在卡片 body 上把会话目录对回项目名。
  final List<Project> allProjects;

  /// 等你（blocked）的会话。
  final List<HarnessSessionInfo> waitingSessions;

  /// 在跑（working）的会话。
  final List<HarnessSessionInfo> runningSessions;

  /// 其他项目的行。
  final List<Project> otherProjects;

  /// 项目在本机的真实状态；null 表示未知。
  final LocalCopyStatus? Function(Project) statusOf;

  /// 会话所在主机的显示名。
  final String Function(HarnessSessionInfo) hostLabelOf;

  /// 点「去处理」或点一行：打开对应会话。
  final ValueChanged<HarnessSessionInfo> onOpenSession;

  /// 点「详情」：只看会话详情，不回话。
  final ValueChanged<HarnessSessionInfo> onOpenDetails;

  /// 非多选时点项目行：打开项目。
  final ValueChanged<Project> onOpenProject;

  /// 点行尾三个点：打开项目详情弹层。
  final ValueChanged<Project> onShowDetails;

  /// 长按项目行：进入多选。
  final ValueChanged<Project> onLongPressProject;

  /// 是否处于多选态。
  final bool selectionMode;

  /// 多选态下该项目是否已选中。
  final bool Function(Project) selectedOf;

  /// 多选态下点项目行：切换选中。
  final ValueChanged<Project> onToggleSelect;

  /// 没推送时的「推送 N」按钮；null 时不提供该按钮。
  final ValueChanged<Project>? onPushProject;

  /// 没下载时的下载按钮；null 时不提供该按钮。
  final ValueChanged<Project>? onDownloadProject;

  /// 三段全空时显示的占位。
  final Widget? empty;

  /// 三段清单外侧留白。
  final EdgeInsets padding;

  @override
  State<HomePhoneSections> createState() => _HomePhoneSectionsState();
}

class _HomePhoneSectionsState extends State<HomePhoneSections> {
  final ScrollController _scrollController = ScrollController();

  /// 「其他」每一行的 GlobalKey，按项目 id 索引，供 50+ 字母快速条跳转。
  final Map<String, GlobalKey> _rowKeys = <String, GlobalKey>{};

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _jumpToOtherProject(int index) {
    final projects = widget.otherProjects;
    if (index < 0 || index >= projects.length) return;
    final context = _rowKeys[projects[index].id]?.currentContext;
    if (context == null) return;
    Scrollable.ensureVisible(context, alignment: 0);
  }

  @override
  Widget build(BuildContext context) {
    final waitingSessions = widget.waitingSessions;
    final runningSessions = widget.runningSessions;
    final otherProjects = widget.otherProjects;
    final hasAny =
        waitingSessions.isNotEmpty ||
        runningSessions.isNotEmpty ||
        otherProjects.isNotEmpty;
    if (!hasAny) {
      return CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: widget.padding,
              child: Center(child: widget.empty ?? const SizedBox.shrink()),
            ),
          ),
        ],
      );
    }
    final showIndex =
        !widget.selectionMode &&
        HomeProjectIndex.isNeeded(otherProjects.length);
    final rowKeys = <String, GlobalKey>{};
    if (showIndex) {
      for (final project in otherProjects) {
        rowKeys[project.id] = _rowKeys.putIfAbsent(
          project.id,
          () => GlobalKey(debugLabel: 'home-phone-other-row-${project.id}'),
        );
      }
    }
    final padding = showIndex
        ? EdgeInsets.fromLTRB(
            widget.padding.left,
            widget.padding.top,
            widget.padding.right + HomeProjectIndex.barWidth + 8,
            widget.padding.bottom,
          )
        : widget.padding;
    final content = Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (waitingSessions.isNotEmpty)
            HomePhoneWaitingSection(
              sessions: waitingSessions,
              projects: widget.allProjects,
              onOpenSession: widget.onOpenSession,
              onOpenDetails: widget.onOpenDetails,
            ),
          if (runningSessions.isNotEmpty)
            HomePhoneRunningSection(
              sessions: runningSessions,
              hostLabelOf: widget.hostLabelOf,
              onOpenSession: widget.onOpenSession,
            ),
          if (otherProjects.isNotEmpty)
            HomePhoneOtherSection(
              projects: otherProjects,
              statusOf: widget.statusOf,
              onOpenProject: widget.onOpenProject,
              onShowDetails: widget.onShowDetails,
              onLongPress: widget.onLongPressProject,
              selectionMode: widget.selectionMode,
              selectedOf: widget.selectedOf,
              onToggleSelect: widget.onToggleSelect,
              onPush: widget.onPushProject,
              onDownload: widget.onDownloadProject,
            ),
        ],
      ),
    );
    return _OtherRowKeyScope(
      keys: rowKeys,
      child: Stack(
        children: [
          SingleChildScrollView(
            controller: _scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            child: content,
          ),
          if (showIndex)
            Positioned(
              right: 4,
              top: 16,
              bottom: 16,
              child: Center(
                child: HomeProjectIndex(
                  projects: otherProjects,
                  onJump: _jumpToOtherProject,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 「等你」段：每件一张 [WaitingCard]（kind: options）。
class HomePhoneWaitingSection extends StatelessWidget {
  const HomePhoneWaitingSection({
    super.key,
    required this.sessions,
    required this.projects,
    required this.onOpenSession,
    required this.onOpenDetails,
  });

  final List<HarnessSessionInfo> sessions;
  final List<Project> projects;
  final ValueChanged<HarnessSessionInfo> onOpenSession;
  final ValueChanged<HarnessSessionInfo> onOpenDetails;

  @override
  Widget build(BuildContext context) {
    if (sessions.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const ValueKey('home-phone-waiting-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(title: '等你', count: sessions.length),
        for (final session in sessions)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: KeyedSubtree(
              key: ValueKey('home-phone-waiting-${session.id}'),
              child: WaitingCard(
                title: _sessionTitle(session),
                kind: WaitingCardContentKind.options,
                body: activityProjectLabel(session, projects),
                options: [
                  WaitingCardOption(
                    label: kActivityWaitingPrimaryLabel,
                    onTap: () => onOpenSession(session),
                  ),
                  WaitingCardOption(
                    label: kActivityWaitingDetailsLabel,
                    onTap: () => onOpenDetails(session),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// 「在跑」段：一行一个 [RunningRow]。
class HomePhoneRunningSection extends StatelessWidget {
  const HomePhoneRunningSection({
    super.key,
    required this.sessions,
    required this.hostLabelOf,
    required this.onOpenSession,
  });

  final List<HarnessSessionInfo> sessions;
  final String Function(HarnessSessionInfo) hostLabelOf;
  final ValueChanged<HarnessSessionInfo> onOpenSession;

  @override
  Widget build(BuildContext context) {
    if (sessions.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const ValueKey('home-phone-running-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(title: '在跑', count: sessions.length),
        ClipRRect(
          borderRadius: QfliTokens.radiusAll,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < sessions.length; i++) ...[
                if (i > 0) const SizedBox(height: 2),
                RunningRow(
                  rowKey: sessions[i].id,
                  title: _sessionTitle(sessions[i]),
                  status: sessions[i].status,
                  hostLabel: hostLabelOf(sessions[i]),
                  directoryLabel: activityDirectoryLabel(sessions[i]),
                  updatedAt: sessions[i].updatedAt,
                  onTap: () => onOpenSession(sessions[i]),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// 「其他」段：一行一个 [ProjectRow]。
class HomePhoneOtherSection extends StatelessWidget {
  const HomePhoneOtherSection({
    super.key,
    required this.projects,
    required this.statusOf,
    required this.onOpenProject,
    required this.onShowDetails,
    required this.onLongPress,
    required this.selectionMode,
    required this.selectedOf,
    required this.onToggleSelect,
    this.onPush,
    this.onDownload,
  });

  final List<Project> projects;
  final LocalCopyStatus? Function(Project) statusOf;
  final ValueChanged<Project> onOpenProject;
  final ValueChanged<Project> onShowDetails;
  final ValueChanged<Project> onLongPress;
  final bool selectionMode;
  final bool Function(Project) selectedOf;
  final ValueChanged<Project> onToggleSelect;
  final ValueChanged<Project>? onPush;
  final ValueChanged<Project>? onDownload;

  @override
  Widget build(BuildContext context) {
    if (projects.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final rowKeys = _OtherRowKeyScope.maybeOf(context)?.keys;
    return Column(
      key: const ValueKey('home-phone-other-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(title: '其他', count: projects.length),
        ClipRRect(
          borderRadius: QfliTokens.radiusAll,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < projects.length; i++) ...[
                if (i > 0) const SizedBox(height: 2),
                ColoredBox(
                  key: rowKeys?[projects[i].id],
                  color: scheme.surfaceContainerLow,
                  child: _OtherRow(
                    project: projects[i],
                    status: statusOf(projects[i]),
                    onOpenProject: onOpenProject,
                    onShowDetails: onShowDetails,
                    onLongPress: onLongPress,
                    selectionMode: selectionMode,
                    selected: selectionMode && selectedOf(projects[i]),
                    onToggleSelect: onToggleSelect,
                    onPush: onPush,
                    onDownload: onDownload,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// 「其他」段的一行：名称、本机状态 · 分支、行尾按钮与三个点。
class _OtherRow extends StatelessWidget {
  const _OtherRow({
    required this.project,
    required this.status,
    required this.onOpenProject,
    required this.onShowDetails,
    required this.onLongPress,
    required this.selectionMode,
    required this.selected,
    required this.onToggleSelect,
    required this.onPush,
    required this.onDownload,
  });

  final Project project;
  final LocalCopyStatus? status;
  final ValueChanged<Project> onOpenProject;
  final ValueChanged<Project> onShowDetails;
  final ValueChanged<Project> onLongPress;
  final bool selectionMode;
  final bool selected;
  final ValueChanged<Project> onToggleSelect;
  final ValueChanged<Project>? onPush;
  final ValueChanged<Project>? onDownload;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pushCount = status?.unpushed ?? 0;
    final showPush = pushCount > 0 && onPush != null;
    final showDownload =
        status?.phase == LocalCopyPhase.notDownloaded && onDownload != null;
    return ProjectRow(
      projectId: project.id,
      name: project.name,
      statusLabel: _statusLine(status),
      selected: selectionMode && selected,
      leading: selectionMode ? _SelectionBox(selected: selected) : null,
      onTap: () {
        if (selectionMode) {
          onToggleSelect(project);
        } else {
          onOpenProject(project);
        }
      },
      onLongPress: () => onLongPress(project),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showPush)
            TextButton(
              key: ValueKey('home-phone-project-push-${project.id}'),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () => onPush!(project),
              child: Text('推送 $pushCount'),
            ),
          if (showDownload)
            IconButton(
              key: ValueKey('home-phone-project-download-${project.id}'),
              tooltip: '下载',
              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
              padding: EdgeInsets.zero,
              icon: Icon(
                Icons.download_outlined,
                size: 20,
                color: scheme.primary,
              ),
              onPressed: () => onDownload!(project),
            ),
          IconButton(
            key: ValueKey('home-phone-project-more-${project.id}'),
            tooltip: '更多操作',
            icon: const Icon(Icons.more_vert, size: 20),
            color: scheme.onSurfaceVariant,
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            onPressed: () => onShowDetails(project),
          ),
        ],
      ),
    );
  }
}

/// 把「其他」每行的 GlobalKey 传给 [HomePhoneOtherSection] 的私有作用域，
/// 不改公开构造入参。
class _OtherRowKeyScope extends InheritedWidget {
  const _OtherRowKeyScope({required this.keys, required super.child});

  final Map<String, GlobalKey> keys;

  static _OtherRowKeyScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_OtherRowKeyScope>();

  @override
  bool updateShouldNotify(_OtherRowKeyScope oldWidget) =>
      !identical(keys, oldWidget.keys);
}

/// 多选态的行首勾选框：40×40、圆角 8，与 ProjectCard 的选择框同款。
class _SelectionBox extends StatelessWidget {
  const _SelectionBox({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('project-avatar'),
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: selected ? scheme.primary : null,
        borderRadius: QfliTokens.radiusAll,
        border: selected ? null : Border.all(color: scheme.outline, width: 1.5),
      ),
      child: Icon(
        selected ? Icons.check : null,
        size: 22,
        color: selected ? scheme.onPrimary : scheme.onSurfaceVariant,
      ),
    );
  }
}

/// 段标题：「等你」「在跑」「其他」，右侧带数量。
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.count});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
      child: Row(
        children: [
          Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// 会话标题取真实值；空标题不编名字，写「(未命名会话)」。
String _sessionTitle(HarnessSessionInfo session) {
  final title = session.title.trim();
  return title.isEmpty ? '(未命名会话)' : title;
}

/// 本机状态词（design.md 用词表与 screens.md §1 一行项目的状态）。
String? _localStatusText(LocalCopyStatus? status) {
  if (status == null) return null;
  return switch (status.phase) {
    LocalCopyPhase.notDownloaded => '没下载',
    LocalCopyPhase.downloading => switch (status.progress) {
      final progress? => '下载中 ${(progress.clamp(0.0, 1.0) * 100).round()}%',
      null => '下载中',
    },
    LocalCopyPhase.partial => '只有近期历史',
    LocalCopyPhase.complete => '已下载',
    LocalCopyPhase.failed => '没下完',
  };
}

/// 项目行第二行：「本机状态 · 分支」。缺一样就只写有的；都未知写空串。
String _statusLine(LocalCopyStatus? status) {
  final label = _localStatusText(status);
  final branch = status?.branch?.trim() ?? '';
  if (label == null) return branch;
  if (branch.isEmpty) return label;
  return '$label · $branch';
}
