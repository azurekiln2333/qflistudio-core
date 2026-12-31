// 电脑主区项目表格与工作区表格（dispatch-20261228 §14、owner 第 12、14 条）。
//
// 项目表七列：项目、在做的事、这台电脑、分支、大小（右对齐）、备份或来源、
// 最近。所有行共用同一套 Flex 比例列宽，跟着主区一起伸缩；主区可用宽度不足
// 760 时只留项目、在做的事、这台电脑、最近四列（owner 第 14 条）。
//
// 工作区表五列：名字、成员、在做的事、这台电脑、最近（screens.md §1.1）。
//
// 只用真实数据：LocalCopyStatus、HarnessSessionInfo、SavedWorkspace、外层给的
// 大小与备份标签。没数据的格子留空，不编（AGENTS.md 第 4 条）。打开、菜单、
// 下载、终端回调全部交给外层（p16 接 HomeTab 现有的打开、收藏、导出、分享、
// 删除菜单与命令面板）。

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../harness/harness_host.dart';
import '../models/project.dart';
import '../services/path_key.dart';
import '../theme/qfli_motion.dart';
import '../theme/qfli_tokens.dart';
import '../widgets/material_symbols.dart';
import '../widgets/project_activity_sections.dart';
import '../widgets/project_avatar.dart';
import '../workbench/local_copy.dart';
import '../workbench/local_copy_labels.dart';
import '../workspace/saved_workspace.dart';

/// 主区可用宽度低于此值时，项目表只留四列（owner 第 14 条：不到 760）。
const double desktopProjectTableWideMinWidth = 760;

/// 项目表行高（design.md 间距表：电脑列表行高 42）。
const double desktopProjectTableRowHeight = 42;

/// 项目列表可排序字段。
enum ProjectSortField { recent, name, path, size, branch }

/// 表头行高（preview .th{height:32px}）。
const double desktopProjectTableHeaderHeight = 32;

/// 列与列之间的缝（preview .tr{gap:14px}）。
const double desktopProjectTableColumnGap = 14;

/// 行内左右内边距（preview .tr{padding:0 10px}）。
const double desktopProjectTableRowPadding = 10;

/// 悬停/选中高亮带的左右留白（用户 2026-12-30 原话：hover/选中要有边距）。
/// 高亮带左右各内缩 8px、圆角 8。首页把表格放在离主区边 4 的位置，高亮带
/// 离边 12，行内容离边 22，正好跟标题对齐（preview .tr{margin:0 -10px}）。
const double desktopProjectTableRowHighlightInset = 8;

/// 表头左右内边距：行的高亮带内缩 [desktopProjectTableRowHighlightInset]，
/// 行内容再留 [desktopProjectTableRowPadding]，所以表头取两者之和，表头
/// 列名与行的比例列内容上下严格对齐。
const double desktopProjectTableHeaderPadding =
    desktopProjectTableRowHighlightInset + desktopProjectTableRowPadding;

/// 行间分隔线的左端：从项目名那里开始，头像下面不画（preview
/// .tr+.tr::before{left:46px}，再加高亮带的内缩）。
const double desktopProjectTableDividerIndent =
    desktopProjectTableRowHighlightInset + 46;

/// 比例列宽（preview .tr grid-template-columns: 1.25fr 1.55fr 1.05fr .6fr
/// .68fr 1.1fr .62fr）。表头与每一行都从这同一套比例取，上下严格对齐。
class DesktopProjectTableColumns {
  const DesktopProjectTableColumns._();

  static const int name = 125;
  static const int doing = 155;
  static const int device = 105;
  static const int branch = 60;
  static const int size = 68;
  static const int backup = 110;
  static const int recent = 62;
}

/// 工作区表比例列宽：名字、成员、在做的事、这台电脑、最近。
///
/// 工作区表少两列，沿用项目表同一套相对比例：名字 125、成员 155、在做的事
/// 155、这台电脑 105、最近 62。表头与每一行共用。
class DesktopWorkspaceTableColumns {
  const DesktopWorkspaceTableColumns._();

  static const int name = 125;
  static const int members = 155;
  static const int doing = 155;
  static const int device = 105;
  static const int recent = 62;
}

/// 一行的「在做的事」：标题加状态行。
///
/// 状态行是绿色字加用时（来自 HarnessHub 会话）；没有会话时只显示标题，
/// 没有标题时整列留空。
@immutable
class DesktopProjectDoing {
  const DesktopProjectDoing({required this.title, this.live, this.elapsed});

  /// 在做的事的标题（会话标题、最近一句进展）。
  final String title;

  /// 绿色状态行：例如「GitHub 正在构建」。null 表示这一行没有状态。
  final String? live;

  /// 已用时（来自会话的 updatedAt 差值）。null 时不显示用时。
  final Duration? elapsed;
}

/// 把 [HarnessSessionInfo] 折算成 [DesktopProjectDoing]。
///
/// 只有 working 状态的会话才显示绿色状态行；其他状态只保留标题。
DesktopProjectDoing desktopDoingFromSession(
  HarnessSessionInfo session, {
  DateTime? now,
}) {
  final status = session.status;
  final working = status == HarnessSessionStatus.working;
  Duration? elapsed;
  if (working) {
    final updated = session.updatedAt;
    if (updated != null) {
      final clock = now ?? DateTime.now();
      final diff = clock.difference(updated);
      if (!diff.isNegative) elapsed = diff;
    }
  }
  return DesktopProjectDoing(
    title: session.title,
    live: working ? _sessionLiveLabel(status) : null,
    elapsed: elapsed,
  );
}

String _sessionLiveLabel(HarnessSessionStatus status) => switch (status) {
  HarnessSessionStatus.working => '正在改',
  HarnessSessionStatus.idle => '空闲',
  HarnessSessionStatus.done => '做完',
  HarnessSessionStatus.blocked => '等你',
  HarnessSessionStatus.exited => '已退出',
  HarnessSessionStatus.unknown => '',
};

/// 格式化「已用时」为 `m:ss` 或 `h:mm`。
String formatDesktopDoingElapsed(Duration value) =>
    formatActivityElapsed(value);

/// 把字节数格式化成「19 MB」「不到 1 MB」这样的短标签。
String formatDesktopProjectSize(int bytes) {
  const mb = 1024 * 1024;
  if (bytes < mb) return '不到 1 MB';
  return '${(bytes + mb - 1) ~/ mb} MB';
}

/// 项目列表排序。大小与分支的未知项始终放末尾，不随升降序翻到最前。
List<Project> sortDesktopProjects(
  List<Project> projects, {
  required ProjectSortField field,
  required bool ascending,
  Map<String, LocalCopyStatus> statuses = const {},
  Map<String, int> sizes = const {},
}) {
  int compareValues<T extends Comparable<Object?>>(T? a, T? b) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    final value = a.compareTo(b);
    return ascending ? value : -value;
  }

  int compare(Project a, Project b) {
    return switch (field) {
      ProjectSortField.recent => compareValues(a.lastOpenedAt, b.lastOpenedAt),
      ProjectSortField.name => () {
        final value = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        if (value != 0) return ascending ? value : -value;
        return compareValues(a.name, b.name);
      }(),
      ProjectSortField.path => compareValues(
        canonicalPathKey(a.path),
        canonicalPathKey(b.path),
      ),
      ProjectSortField.size => compareValues(sizes[a.id], sizes[b.id]),
      ProjectSortField.branch => compareValues(
        statuses[a.id]?.branch?.toLowerCase(),
        statuses[b.id]?.branch?.toLowerCase(),
      ),
    };
  }

  return [...projects]..sort((a, b) {
    final value = compare(a, b);
    if (value != 0) return value;
    final recent = b.lastOpenedAt.compareTo(a.lastOpenedAt);
    if (recent != 0) return recent;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
}

/// 桌面主区项目表格。
///
/// 所有行共用同一套 [DesktopProjectTableColumns] 比例，随主区伸缩。
/// [compact] 为 true 时只画项目、在做的事、这台电脑、最近四列；调用方按主区
/// 宽度（不到 760）决定。
class DesktopProjectTable extends StatefulWidget {
  const DesktopProjectTable({
    super.key,
    required this.projects,
    required this.currentId,
    required this.openedIds,
    required this.onOpen,
    required this.menuBuilder,
    this.statuses = const {},
    this.sessions = const [],
    this.sizes = const {},
    this.backupLabels = const {},
    this.compact = false,
    this.onOpenSession,
    this.onDownload,
    this.onPush,
    this.hoverIndex,
    this.sortField = ProjectSortField.recent,
    this.sortAscending = false,
    this.onSort,
  });

  /// 当前清单里的项目，顺序即行序。
  final List<Project> projects;

  /// 正在编辑器里打开的项目 id；没有为 null。
  final String? currentId;

  /// 已开过会话的项目 id。
  final Set<String> openedIds;

  /// 行主体点击：打开项目。
  final ValueChanged<Project> onOpen;

  /// 行尾「更多」菜单内容。与 HomeTab 现有的打开、收藏、导出、分享、删除
  /// 菜单同一个 builder（p16 接）。
  final List<Widget> Function(Project project) menuBuilder;

  /// 「这台电脑」列的真实状态，来自 LocalCopyResolver。缺项留空。
  final Map<String, LocalCopyStatus> statuses;

  /// 「在做的事」列的会话，按归一化后的 `cwd == project.path` 匹配；
  /// 取最新一条。
  final List<HarnessSessionInfo> sessions;

  /// 「大小」列的字节数，按 project id。缺项留空。
  final Map<String, int> sizes;

  /// 「备份或来源」列的标签，按 project id（「已备份」「复刻自 xxx」「没
  /// 备份」）。由外层用 AccountProjectStore / buildProjectCatalog 算好传入；
  /// 缺项留空。
  final Map<String, String> backupLabels;

  /// 窄布局：只留四列。
  final bool compact;

  /// 悬停行「最近」列终端图标的回调：打开该项目的会话。
  final ValueChanged<HarnessSessionInfo>? onOpenSession;

  /// 悬停行「最近」列下载图标的回调：下载该项目（云项目 / 没下载）。
  final ValueChanged<Project>? onDownload;

  /// 「这台电脑」列「推送 N 个提交」按钮的回调。
  final ValueChanged<Project>? onPush;

  /// 测试用：强制哪一行显示悬停效果。生产中传 null（用指针悬停）。
  final int? hoverIndex;

  /// 当前排序字段与方向；表头点击经 [onSort] 回调给外层切换。
  final ProjectSortField sortField;
  final bool sortAscending;
  final ValueChanged<ProjectSortField>? onSort;

  static const ValueKey<String> tableKey = ValueKey<String>(
    'desktop-project-table',
  );
  static const ValueKey<String> headerKey = ValueKey<String>(
    'desktop-project-table-header',
  );

  @override
  State<DesktopProjectTable> createState() => _DesktopProjectTableState();
}

class _DesktopProjectTableState extends State<DesktopProjectTable>
    with SingleTickerProviderStateMixin {
  AnimationController? _pulse;
  int? _hoveredIndex;

  /// 呼吸圈只要列表里有「活跃」会话（工作中或待处理）就转。
  bool get _hasActiveSession => widget.sessions.any(
    (session) =>
        session.status == HarnessSessionStatus.working ||
        session.status == HarnessSessionStatus.blocked,
  );

  void _syncPulse() {
    final active = _hasActiveSession && QfliMotion.pulses(context);
    if (active) {
      _pulse ??= AnimationController(vsync: this, duration: QfliMotion.pulse)
        ..repeat();
    } else {
      _pulse?.dispose();
      _pulse = null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPulse();
  }

  @override
  void didUpdateWidget(covariant DesktopProjectTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncPulse();
  }

  @override
  void dispose() {
    _pulse?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sessionsByProject = <String, HarnessSessionInfo>{};
    for (final session in widget.sessions) {
      final cwd = session.cwd;
      if (cwd == null || cwd.isEmpty) continue;
      // Windows 斜杠与盘符大小写不一致也认作同一个项目（见 path_key.dart）。
      final key = canonicalPathKey(cwd);
      if (key.isEmpty) continue;
      final existing = sessionsByProject[key];
      final existingAt = existing?.updatedAt;
      final sessionAt = session.updatedAt;
      if (existing == null ||
          (sessionAt != null &&
              (existingAt == null || sessionAt.isAfter(existingAt)))) {
        sessionsByProject[key] = session;
      }
    }
    final activeHover = widget.hoverIndex ?? _hoveredIndex;
    return Column(
      key: DesktopProjectTable.tableKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _DesktopProjectHeader(
          compact: widget.compact,
          sortField: widget.sortField,
          ascending: widget.sortAscending,
          onSort: widget.onSort,
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 16),
            itemCount: widget.projects.length,
            itemBuilder: (context, index) {
              final project = widget.projects[index];
              final session = sessionsByProject[canonicalPathKey(project.path)];
              final hideTopDivider =
                  index == 0 ||
                  activeHover == index ||
                  activeHover == index - 1;
              return DesktopProjectTableRow(
                key: ValueKey('desktop-project-row-${project.id}'),
                project: project,
                current: project.id == widget.currentId,
                opened: widget.openedIds.contains(project.id),
                status: widget.statuses[project.id],
                session: session,
                sizeBytes: widget.sizes[project.id],
                backupLabel: widget.backupLabels[project.id],
                compact: widget.compact,
                onOpen: () => widget.onOpen(project),
                menuItems: widget.menuBuilder(project),
                onOpenSession: widget.onOpenSession,
                onDownload: widget.onDownload == null
                    ? null
                    : () => widget.onDownload!(project),
                onPush: widget.onPush == null
                    ? null
                    : () => widget.onPush!(project),
                forceHover: widget.hoverIndex == index,
                showTopDivider: !hideTopDivider,
                ringPulse: _pulse,
                onHoverChanged: (hover) {
                  if (hover) {
                    if (_hoveredIndex != index) {
                      setState(() => _hoveredIndex = index);
                    }
                  } else if (_hoveredIndex == index) {
                    setState(() => _hoveredIndex = null);
                  }
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

/// 项目表表头。与行共用同一套比例列宽。
class _DesktopProjectHeader extends StatelessWidget {
  const _DesktopProjectHeader({
    required this.compact,
    required this.sortField,
    required this.ascending,
    this.onSort,
  });

  final bool compact;
  final ProjectSortField sortField;
  final bool ascending;
  final ValueChanged<ProjectSortField>? onSort;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = qfliTokens(context);
    final style = theme.textTheme.labelSmall?.copyWith(
      color: tokens.mute,
      fontSize: 12,
    );
    Widget cell(
      String label,
      int flex, {
      bool end = false,
      ProjectSortField? field,
    }) {
      // 默认就是按最近从新到旧排，不标箭头；改过排序才标出来。
      final sorted = sortField != ProjectSortField.recent || ascending;
      final active = sorted && field != null && field == sortField;
      final child = Row(
        mainAxisAlignment: end
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: end ? TextAlign.end : TextAlign.start,
              style: style,
            ),
          ),
          if (active) ...[
            const SizedBox(width: 3),
            Transform.rotate(
              angle: ascending ? -math.pi / 2 : math.pi / 2,
              child: SymbolIcon(
                MaterialSymbols.arrowBack,
                size: 13,
                color: tokens.mute,
              ),
            ),
          ],
        ],
      );
      return Expanded(
        flex: flex,
        child: field == null || onSort == null
            ? child
            : InkWell(
                key: ValueKey('desktop-project-header-${field.name}'),
                borderRadius: QfliTokens.radiusAll,
                onTap: () => onSort!(field),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: child,
                ),
              ),
      );
    }

    // 表头下面那条线跟内容两端对齐，不通到表格边。
    return Container(
      key: DesktopProjectTable.headerKey,
      height: desktopProjectTableHeaderHeight,
      margin: const EdgeInsets.symmetric(
        horizontal: desktopProjectTableHeaderPadding,
      ),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.line)),
      ),
      child: Row(
        children: [
          cell(
            '项目',
            DesktopProjectTableColumns.name,
            field: ProjectSortField.name,
          ),
          const SizedBox(width: desktopProjectTableColumnGap),
          cell('在做的事', DesktopProjectTableColumns.doing),
          const SizedBox(width: desktopProjectTableColumnGap),
          cell('这台电脑', DesktopProjectTableColumns.device),
          if (!compact) ...[
            const SizedBox(width: desktopProjectTableColumnGap),
            cell(
              '分支',
              DesktopProjectTableColumns.branch,
              field: ProjectSortField.branch,
            ),
            const SizedBox(width: desktopProjectTableColumnGap),
            cell(
              '大小',
              DesktopProjectTableColumns.size,
              end: true,
              field: ProjectSortField.size,
            ),
            const SizedBox(width: desktopProjectTableColumnGap),
            cell('备份或来源', DesktopProjectTableColumns.backup),
          ],
          const SizedBox(width: desktopProjectTableColumnGap),
          cell(
            '最近',
            DesktopProjectTableColumns.recent,
            field: ProjectSortField.recent,
          ),
        ],
      ),
    );
  }
}

/// 项目表的一行。
class DesktopProjectTableRow extends StatefulWidget {
  const DesktopProjectTableRow({
    super.key,
    required this.project,
    required this.current,
    required this.opened,
    required this.status,
    required this.session,
    required this.sizeBytes,
    required this.backupLabel,
    required this.compact,
    required this.onOpen,
    required this.menuItems,
    this.onOpenSession,
    this.onDownload,
    this.onPush,
    this.forceHover = false,
    this.showTopDivider = true,
    this.ringPulse,
    this.onHoverChanged,
  });

  final Project project;
  final bool current;
  final bool opened;
  final LocalCopyStatus? status;
  final HarnessSessionInfo? session;
  final int? sizeBytes;
  final String? backupLabel;
  final bool compact;
  final VoidCallback onOpen;
  final List<Widget> menuItems;
  final ValueChanged<HarnessSessionInfo>? onOpenSession;
  final VoidCallback? onDownload;
  final VoidCallback? onPush;

  /// 测试注入：强制按悬停绘制。
  final bool forceHover;

  /// 是否在行顶画缩进分隔线（悬停行及下一行隐藏，照 preview .tr+.tr::before）。
  final bool showTopDivider;

  /// 表格共享的 1.6s 呼吸驱动，驱动在跑项目的五段环。
  final Animation<double>? ringPulse;

  final ValueChanged<bool>? onHoverChanged;

  @override
  State<DesktopProjectTableRow> createState() => _DesktopProjectTableRowState();
}

class _DesktopProjectTableRowState extends State<DesktopProjectTableRow> {
  bool _hover = false;
  bool _menuOpen = false;

  bool get _effectiveHover => widget.forceHover || _hover || _menuOpen;

  void _setMenuOpen(bool open) {
    if (!mounted || _menuOpen == open) return;
    setState(() => _menuOpen = open);
    if (open) {
      widget.onHoverChanged?.call(true);
    } else if (!_hover) {
      widget.onHoverChanged?.call(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = qfliTokens(context);
    final hover = _effectiveHover;
    final project = widget.project;
    final status = widget.status;
    final session = widget.session;
    final doing = session == null ? null : desktopDoingFromSession(session);

    // preview .nm b 是 550：中文系统字体没有这一档，取上一档，看着才一样重。
    final nameStyle = theme.textTheme.bodySmall?.copyWith(
      color: tokens.ink,
      fontSize: 13.5,
      fontWeight: FontWeight.w600,
    );
    final bodyStyle = theme.textTheme.bodySmall?.copyWith(
      color: tokens.ink,
      fontSize: 13.5,
      height: 1.3,
    );
    final mutedStyle = theme.textTheme.bodySmall?.copyWith(
      color: tokens.mute,
      fontSize: 13.5,
    );
    final liveStyle = theme.textTheme.bodySmall?.copyWith(
      color: tokens.runningText,
      fontSize: 12,
      height: 1.3,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final monoStyle = theme.textTheme.bodySmall?.copyWith(
      color: tokens.mute,
      fontSize: 12,
      fontFamily: 'packages/qfli_studio_core/RobotoMono',
      fontFamilyFallback: const ['monospace'],
    );
    final numericStyle = mutedStyle?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    final tapDuration = QfliMotion.duration(context, QfliMotion.tap);
    // hover 用柔和 sunk，选中用稍深的中性 sunkDeep（不铺薄荷大色块）。
    // 高亮带左右各内缩约 8px（用户要求 hover/选中要有边距），圆角 8。
    final highlightColor = widget.current
        ? tokens.sunkDeep
        : (hover ? tokens.sunk : Colors.transparent);
    return MouseRegion(
      onEnter: (_) {
        if (!_hover) setState(() => _hover = true);
        widget.onHoverChanged?.call(true);
      },
      onExit: (_) {
        if (_hover) setState(() => _hover = false);
        if (!_menuOpen) widget.onHoverChanged?.call(false);
      },
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: desktopProjectTableRowHighlightInset,
            ),
            child: AnimatedContainer(
              duration: tapDuration,
              height: desktopProjectTableRowHeight,
              decoration: BoxDecoration(
                color: highlightColor,
                borderRadius: QfliTokens.radiusAll,
              ),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: widget.onOpen,
                  mouseCursor: SystemMouseCursors.click,
                  borderRadius: QfliTokens.radiusAll,
                  hoverColor: Colors.transparent,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: desktopProjectTableRowPadding,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        // 项目：无环图标（带语言吉祥物贴纸）+ 名字 + 右对齐小圆环。
                        Expanded(
                          flex: DesktopProjectTableColumns.name,
                          child: Row(
                            children: [
                              ProjectAvatar(
                                projectId: project.id,
                                name: project.name,
                                size: 28,
                                iconPath: project.iconPath,
                                projectPath: project.path,
                                language: project.language,
                                badgeGapColor:
                                    highlightColor == Colors.transparent
                                    ? tokens.card
                                    : highlightColor,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  project.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: nameStyle,
                                ),
                              ),
                              if (ProjectAvatar.isRingActive(
                                steps: loopStepsForSession(session?.status),
                                downloadProgress:
                                    status?.phase == LocalCopyPhase.downloading
                                    ? status?.progress
                                    : null,
                              )) ...[
                                const SizedBox(width: 8),
                                MiniProgressRing(
                                  key: ValueKey(
                                    'desktop-project-ring-${project.id}',
                                  ),
                                  steps: loopStepsForSession(session?.status),
                                  downloadProgress:
                                      status?.phase ==
                                          LocalCopyPhase.downloading
                                      ? status?.progress
                                      : null,
                                  repaint: widget.ringPulse,
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: desktopProjectTableColumnGap),
                        // 在做的事：两行，第二行绿色状态加用时。
                        Expanded(
                          flex: DesktopProjectTableColumns.doing,
                          child: doing == null
                              ? const SizedBox.shrink()
                              : Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      doing.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: bodyStyle,
                                    ),
                                    if (doing.live != null &&
                                        doing.live!.isNotEmpty)
                                      Text(
                                        [
                                          doing.live!,
                                          if (doing.elapsed != null)
                                            formatDesktopDoingElapsed(
                                              doing.elapsed!,
                                            ),
                                        ].join(' '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: liveStyle,
                                      ),
                                  ],
                                ),
                        ),
                        const SizedBox(width: desktopProjectTableColumnGap),
                        // 这台电脑：已下载、没下载、推送 N 个提交、下载进度条加百分比、
                        // 只在这台设备、落后 N 个提交。
                        Expanded(
                          flex: DesktopProjectTableColumns.device,
                          child: _DesktopDeviceCell(
                            status: status,
                            mutedStyle: mutedStyle,
                            inkStyle: mutedStyle?.copyWith(color: tokens.ink),
                            tokens: tokens,
                            onPush: widget.onPush,
                          ),
                        ),
                        if (!widget.compact) ...[
                          const SizedBox(width: desktopProjectTableColumnGap),
                          // 分支：等宽字，没数据留空。
                          Expanded(
                            flex: DesktopProjectTableColumns.branch,
                            child: Text(
                              status?.branch ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: monoStyle,
                            ),
                          ),
                          const SizedBox(width: desktopProjectTableColumnGap),
                          // 大小：右对齐等宽数字，没数据留空。
                          Expanded(
                            flex: DesktopProjectTableColumns.size,
                            child: Text(
                              widget.sizeBytes == null
                                  ? ''
                                  : formatDesktopProjectSize(widget.sizeBytes!),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.end,
                              style: numericStyle,
                            ),
                          ),
                          const SizedBox(width: desktopProjectTableColumnGap),
                          // 备份或来源：没数据留空。
                          Expanded(
                            flex: DesktopProjectTableColumns.backup,
                            child: Text(
                              widget.backupLabel ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              // 「没备份」要人留意，用正文色。
                              style: widget.backupLabel == '没备份'
                                  ? mutedStyle?.copyWith(color: tokens.ink)
                                  : mutedStyle,
                            ),
                          ),
                        ],
                        const SizedBox(width: desktopProjectTableColumnGap),
                        // 最近：悬停时平滑切换为终端、下载、更多三个图标。
                        Expanded(
                          flex: DesktopProjectTableColumns.recent,
                          child: AnimatedSwitcher(
                            duration: tapDuration,
                            child: hover
                                ? _DesktopRowActions(
                                    key: const ValueKey('row-actions'),
                                    project: project,
                                    session: session,
                                    status: status,
                                    menuItems: widget.menuItems,
                                    onOpenSession: widget.onOpenSession,
                                    onDownload: widget.onDownload,
                                    onMenuOpenChanged: _setMenuOpen,
                                  )
                                : Align(
                                    key: const ValueKey('row-recent'),
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      _recentLabel(project.lastOpenedAt),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: numericStyle,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: desktopProjectTableDividerIndent,
            right: desktopProjectTableHeaderPadding,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: widget.showTopDivider ? 1 : 0,
                duration: tapDuration,
                child: Container(height: 1, color: tokens.line),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 「这台电脑」列。
class _DesktopDeviceCell extends StatelessWidget {
  const _DesktopDeviceCell({
    required this.status,
    required this.mutedStyle,
    required this.inkStyle,
    required this.tokens,
    this.onPush,
  });

  final LocalCopyStatus? status;
  final TextStyle? mutedStyle;

  /// 要人留意的状态（落后、只在这台设备）用正文色，其余用次要色
  /// （preview 里 .el 不带 .mu 的那几格）。
  final TextStyle? inkStyle;
  final QfliTokens tokens;
  final VoidCallback? onPush;

  @override
  Widget build(BuildContext context) {
    final status = this.status;
    if (status == null) return const SizedBox.shrink();
    final unpushed = status.unpushed;
    if (unpushed != null &&
        unpushed > 0 &&
        onPush != null &&
        !localCopyOnlyHere(status)) {
      return Align(
        alignment: Alignment.centerLeft,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: _DesktopPushChip(count: unpushed, onPressed: onPush!),
        ),
      );
    }
    if (status.phase == LocalCopyPhase.downloading) {
      final progress = status.progress;
      final percent = progress == null ? null : (progress * 100).round();
      return FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: SizedBox(
          height: 20,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 62,
                height: 4,
                child: ClipRRect(
                  borderRadius: QfliTokens.radiusAll,
                  child: LinearProgressIndicator(
                    value: progress,
                    backgroundColor: tokens.track,
                    valueColor: AlwaysStoppedAnimation<Color>(tokens.running),
                    minHeight: 4,
                  ),
                ),
              ),
              if (percent != null) ...[
                const SizedBox(width: 8),
                Text(
                  '$percent%',
                  maxLines: 1,
                  style: inkStyle?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
    final (label, attention) = localCopyLabel(status);
    return Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: attention ? inkStyle : mutedStyle,
    );
  }
}

/// 「推送 N 个提交」浅色按钮（preview .mini）。
class _DesktopPushChip extends StatelessWidget {
  const _DesktopPushChip({required this.count, required this.onPressed});

  final int count;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = qfliTokens(context);
    // 薄荷浅底小圆角标签（原型 .pc .mini：tonal 底 + onTonal 字、12.5px、
    // 高 28、左右内边距 10）。
    return SizedBox(
      height: 28,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          backgroundColor: tokens.tonal,
          foregroundColor: tokens.onTonal,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          textStyle: theme.textTheme.labelMedium?.copyWith(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
          shape: const RoundedRectangleBorder(
            borderRadius: QfliTokens.radiusAll,
          ),
          minimumSize: const Size(0, 28),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
        ),
        child: Text('推送 $count 个提交'),
      ),
    );
  }
}

/// 悬停时「最近」列的终端、下载、更多三个图标。
class _DesktopRowActions extends StatelessWidget {
  const _DesktopRowActions({
    super.key,
    required this.project,
    required this.session,
    required this.status,
    required this.menuItems,
    this.onOpenSession,
    this.onDownload,
    this.onMenuOpenChanged,
  });

  final Project project;
  final HarnessSessionInfo? session;
  final LocalCopyStatus? status;
  final List<Widget> menuItems;
  final ValueChanged<HarnessSessionInfo>? onOpenSession;
  final VoidCallback? onDownload;
  final ValueChanged<bool>? onMenuOpenChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final canTerminal = session != null && onOpenSession != null;
    final canDownload =
        onDownload != null &&
        (status?.phase == LocalCopyPhase.notDownloaded || project.isCloud);
    // 列宽按 preview 比例分配，在 1360 窗口时只有 60 多像素，三个 22 像素
    // 图标加间距略超；scaleDown 向内收，不报溢出。
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          _actionIcon(
            key: const ValueKey('desktop-row-action-terminal'),
            icon: MaterialSymbols.terminal,
            tooltip: '终端',
            color: tokens.ink,
            onPressed: canTerminal ? () => onOpenSession!(session!) : null,
          ),
          const SizedBox(width: 9),
          _actionIcon(
            key: const ValueKey('desktop-row-action-download'),
            icon: MaterialSymbols.download,
            tooltip: '下载',
            color: tokens.ink,
            onPressed: canDownload ? onDownload : null,
          ),
          const SizedBox(width: 9),
          MenuAnchor(
            key: const ValueKey('desktop-row-action-more'),
            onOpen: () => onMenuOpenChanged?.call(true),
            onClose: () => onMenuOpenChanged?.call(false),
            menuChildren: menuItems,
            builder: (context, controller, _) => _actionIcon(
              icon: MaterialSymbols.moreHoriz,
              tooltip: '更多',
              color: tokens.ink,
              onPressed: () =>
                  controller.isOpen ? controller.close() : controller.open(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _actionIcon({
    Key? key,
    required String icon,
    required String tooltip,
    required Color color,
    VoidCallback? onPressed,
  }) {
    return SizedBox(
      width: 22,
      height: 22,
      child: IconButton(
        key: key,
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        iconSize: 18,
        color: color,
        disabledColor: color.withValues(alpha: 0.35),
        onPressed: onPressed,
        icon: SymbolIcon(icon),
      ),
    );
  }
}

/// 「最近」列的短标签：今天显示时分，一周内显示「昨天」「N 天前」，更早显示
/// 「N 周前」「N 个月前」。只按真实 lastOpenedAt 折算。
String _recentLabel(DateTime value) {
  final now = DateTime.now();
  final local = value.toLocal();
  final diff = now.difference(local);
  if (diff.inMinutes < 1) return '刚刚';
  if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
  final todayStart = DateTime(now.year, now.month, now.day);
  final dayStart = DateTime(local.year, local.month, local.day);
  final days = todayStart.difference(dayStart).inDays;
  if (days <= 0) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(local.hour)}:${two(local.minute)}';
  }
  if (days == 1) return '昨天';
  if (days < 7) return '$days 天前';
  if (days < 30) return '${days ~/ 7} 周前';
  return '${days ~/ 30} 个月前';
}

/// 桌面主区工作区表格（screens.md §1.1：名字、成员、在做的事、这台电脑、
/// 最近）。
///
/// 「在做的事」列聚合成员项目的会话：有会话的成员显示「项目名 · 会话标题」，
/// 没有任何会话时整列留空，不编。
class DesktopWorkspaceTable extends StatelessWidget {
  const DesktopWorkspaceTable({
    super.key,
    required this.workspaces,
    required this.onOpen,
    required this.menuBuilder,
    this.memberStatuses = const {},
    this.sessions = const {},
    this.recentOf,
  });

  /// 保存过的工作区。
  final List<SavedWorkspace> workspaces;

  /// 打开工作区。
  final ValueChanged<SavedWorkspace> onOpen;

  /// 行尾「更多」菜单内容（打开、改名、加减成员、设主项目、删除）。
  final List<Widget> Function(SavedWorkspace workspace) menuBuilder;

  /// 成员项目 id → LocalCopyStatus，用来算「这台电脑」列（已下载 / 没下
  /// 载 N 个）。缺项按未知。
  final Map<String, LocalCopyStatus> memberStatuses;

  /// 成员项目 path → 最新会话，用来算「在做的事」列。缺项按没有。
  final Map<String, HarnessSessionInfo> sessions;

  /// 工作区的「最近」时间。默认用 workspace.updatedAt。
  final DateTime Function(SavedWorkspace workspace)? recentOf;

  static const ValueKey<String> tableKey = ValueKey<String>(
    'desktop-workspace-table',
  );
  static const ValueKey<String> headerKey = ValueKey<String>(
    'desktop-workspace-table-header',
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      key: tableKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _DesktopWorkspaceHeader(),
        Expanded(
          child: ListView.builder(
            padding: EdgeInsets.zero,
            itemCount: workspaces.length,
            itemBuilder: (context, index) {
              final workspace = workspaces[index];
              return DesktopWorkspaceTableRow(
                key: ValueKey('desktop-workspace-row-${workspace.name}'),
                workspace: workspace,
                memberStatuses: memberStatuses,
                sessions: sessions,
                recent: recentOf?.call(workspace) ?? workspace.updatedAt,
                onOpen: () => onOpen(workspace),
                menuItems: menuBuilder(workspace),
                showTopDivider: index > 0,
              );
            },
          ),
        ),
      ],
    );
  }
}

class _DesktopWorkspaceHeader extends StatelessWidget {
  const _DesktopWorkspaceHeader();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = qfliTokens(context);
    final style = theme.textTheme.labelSmall?.copyWith(
      color: tokens.mute,
      fontSize: 12,
    );
    Widget cell(String label, int flex) => Expanded(
      flex: flex,
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      ),
    );
    return Container(
      key: DesktopWorkspaceTable.headerKey,
      height: desktopProjectTableHeaderHeight,
      margin: const EdgeInsets.symmetric(
        horizontal: desktopProjectTableHeaderPadding,
      ),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.line)),
      ),
      child: Row(
        children: [
          cell('名字', DesktopWorkspaceTableColumns.name),
          const SizedBox(width: desktopProjectTableColumnGap),
          cell('成员', DesktopWorkspaceTableColumns.members),
          const SizedBox(width: desktopProjectTableColumnGap),
          cell('在做的事', DesktopWorkspaceTableColumns.doing),
          const SizedBox(width: desktopProjectTableColumnGap),
          cell('这台电脑', DesktopWorkspaceTableColumns.device),
          const SizedBox(width: desktopProjectTableColumnGap),
          cell('最近', DesktopWorkspaceTableColumns.recent),
        ],
      ),
    );
  }
}

/// 工作区表的一行。
class DesktopWorkspaceTableRow extends StatelessWidget {
  const DesktopWorkspaceTableRow({
    super.key,
    required this.workspace,
    required this.memberStatuses,
    required this.sessions,
    required this.recent,
    required this.onOpen,
    required this.menuItems,
    this.showTopDivider = false,
  });

  final SavedWorkspace workspace;
  final Map<String, LocalCopyStatus> memberStatuses;
  final Map<String, HarnessSessionInfo> sessions;
  final DateTime recent;
  final VoidCallback onOpen;
  final List<Widget> menuItems;

  /// 是否在行顶画分隔线（第一行不画，表头自己有线）。
  final bool showTopDivider;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = qfliTokens(context);
    final nameStyle = theme.textTheme.bodySmall?.copyWith(
      color: tokens.ink,
      fontSize: 13.5,
      fontWeight: FontWeight.w600,
    );
    final bodyStyle = theme.textTheme.bodySmall?.copyWith(
      color: tokens.ink,
      fontSize: 13.5,
    );
    final mutedStyle = theme.textTheme.bodySmall?.copyWith(
      color: tokens.mute,
      fontSize: 13.5,
    );
    final numericStyle = mutedStyle?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    final members = workspace.members;
    final memberNames = members.map((m) => m.name).join('、');

    HarnessSessionInfo? doing;
    for (final member in members) {
      final session = sessions[member.path];
      if (session == null) continue;
      final at = session.updatedAt;
      final doingAt = doing?.updatedAt;
      if (doing == null ||
          (at != null && (doingAt == null || at.isAfter(doingAt)))) {
        doing = session;
      }
    }

    var downloaded = 0;
    var missing = 0;
    var known = 0;
    for (final member in members) {
      final status = memberStatuses[member.projectId];
      if (status == null) continue;
      known++;
      if (status.phase == LocalCopyPhase.complete ||
          status.phase == LocalCopyPhase.partial) {
        downloaded++;
      } else if (status.phase == LocalCopyPhase.notDownloaded) {
        missing++;
      }
    }
    String deviceLabel;
    if (known == 0) {
      deviceLabel = '';
    } else if (missing > 0) {
      deviceLabel = '$missing 个没下载';
    } else if (downloaded == known && known == members.length) {
      deviceLabel = '已下载';
    } else {
      deviceLabel = '$downloaded/${members.length} 已下载';
    }

    final row = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onOpen,
        mouseCursor: SystemMouseCursors.click,
        borderRadius: QfliTokens.radiusAll,
        hoverColor: tokens.sunk,
        child: Container(
          height: desktopProjectTableRowHeight,
          padding: const EdgeInsets.symmetric(
            horizontal: desktopProjectTableRowPadding,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                flex: DesktopWorkspaceTableColumns.name,
                child: Text(
                  workspace.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: nameStyle,
                ),
              ),
              const SizedBox(width: desktopProjectTableColumnGap),
              Expanded(
                flex: DesktopWorkspaceTableColumns.members,
                child: Text(
                  members.isEmpty ? '' : '${members.length} 个项目 · $memberNames',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: mutedStyle,
                ),
              ),
              const SizedBox(width: desktopProjectTableColumnGap),
              Expanded(
                flex: DesktopWorkspaceTableColumns.doing,
                child: doing == null
                    ? const SizedBox.shrink()
                    : Text(
                        doing.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: bodyStyle,
                      ),
              ),
              const SizedBox(width: desktopProjectTableColumnGap),
              Expanded(
                flex: DesktopWorkspaceTableColumns.device,
                child: Text(
                  deviceLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: mutedStyle,
                ),
              ),
              const SizedBox(width: desktopProjectTableColumnGap),
              Expanded(
                flex: DesktopWorkspaceTableColumns.recent,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _recentLabel(recent),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: numericStyle,
                      ),
                    ),
                    MenuAnchor(
                      menuChildren: menuItems,
                      builder: (context, controller, _) => SizedBox(
                        width: 22,
                        height: 22,
                        child: IconButton(
                          tooltip: '更多',
                          padding: EdgeInsets.zero,
                          iconSize: 18,
                          color: tokens.mute,
                          onPressed: () => controller.isOpen
                              ? controller.close()
                              : controller.open(),
                          icon: const SymbolIcon(MaterialSymbols.moreHoriz),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: desktopProjectTableRowHighlightInset,
          ),
          child: row,
        ),
        if (showTopDivider)
          Positioned(
            top: 0,
            left: desktopProjectTableHeaderPadding,
            right: desktopProjectTableHeaderPadding,
            child: IgnorePointer(
              child: Container(height: 1, color: tokens.line),
            ),
          ),
      ],
    );
  }
}
