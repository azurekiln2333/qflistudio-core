import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../harness/agent_status_order.dart';
import '../harness/harness_host.dart';
import '../harness/hub/harness_hub.dart';
import '../i18n/studio_localizations.dart';
import '../models/project.dart';
import '../theme/qfli_motion.dart';
import '../theme/qfli_tokens.dart';
import '../widgets/material_symbols.dart';
import '../workbench/cloud_sync_snapshot.dart';
import '../workbench/local_copy.dart';
import '../workbench/remote_sync_status.dart';
import 'desktop_project_table.dart' show formatDesktopDoingElapsed;
import 'side_project_agents.dart';
import 'side_project_cards.dart';
import 'side_stack_section_card.dart';

/// 电脑右栏：主页态是进度卡、在哪跑；项目态是分支 / Git、远端与同步、
/// 项目文件。
///
/// 1280+ 常驻 292 宽；1100–1280 收成顶部右上角一个按钮，点开是浮层。
/// 右栏底色与桌面同色（bgDesktop）；每个区块是 panel 底的独立
/// [SideStackSectionCard]（圆角只有 8 一个数），卡间留白，不叠玻璃、
/// 不画硬分隔线。每张卡固定一个区域、可折叠；高度按右栏可用高度分
/// （min/max/权重），内容短就收缩、到上限卡内滚动，不被列表撑满；
/// 无界高度宿主退回自然高度。
///
/// 数据只来自 [HarnessHub] 与当前项目：进度卡是正在看的那件事（工作
/// 中/待处理在最前），「在哪跑」列这些会话所在的主机；项目态给当前项
/// 目的分支状态、远端与同步、文件树，不放 Agents（不和会话页重复）。
/// 项目数据按项目 id 缓存共享，git 探测只在生命周期回调里异步跑、带
/// 超时与取消，折叠「远端与同步」卡时停止它的查询。没有数据的段直接
/// 不显示，不写假数据；主页态两段都没有数据时只留一张空进度卡。
/// 「线上」这期没做，不渲染。
class SideStack extends StatefulWidget {
  const SideStack({
    super.key,
    required this.visible,
    required this.onToggle,
    this.hub,
    this.onOpenSession,
    this.project,
    this.onOpenProjectFile,
    this.gitInspector,
    this.remotesInspector,
    this.cloudSyncStatusOf,
    this.cloudSyncListenable,
    this.selectedProjectSession,
    this.onSelectProjectSession,
    this.onNewProjectSession,
  });

  final bool visible;
  final VoidCallback onToggle;

  /// 会话数据来源。null 时没有真实数据，主页态两段都不显示。
  final HarnessHub? hub;

  /// 点进度卡：回到该会话。null 时卡只展示不可点。
  final ValueChanged<HarnessSessionInfo>? onOpenSession;

  /// 当前打开的项目；非空即项目态（右栏换成分支 / Git 与项目文件两卡）。
  final Project? project;

  /// 「项目文件」卡点文件：接到 LargeScreenController.openProjectFile。
  final ValueChanged<String>? onOpenProjectFile;

  /// 「分支 / Git」卡的检查器（测试注入）；默认真实检查器，本地读取，
  /// 不新增网络请求。结果按项目 id 缓存，两张项目卡共享同一次查询。
  final LocalCopyInspector? gitInspector;

  /// 「远端与同步」卡的 remotes 查询器（测试注入）；默认最小实现，带
  /// 超时与取消，只跑本地 git 查询、不触网。
  final RemoteSyncInspector? remotesInspector;

  /// 云项目同步状态的只读数据源：外层（工作台壳）从 CloudCacheService
  /// 等本地缓存拼好快照传进来；右栏不拿 CloudProjectActions 本身，也不
  /// 发任何网络请求。null 时云项目只写「云项目」。
  final CloudSyncSnapshot? Function(Project project)? cloudSyncStatusOf;

  /// 云同步缓存的变更通知（可选）：变了就重建右栏重取快照。
  final Listenable? cloudSyncListenable;

  /// 项目态右栏选中的会话：非空时右栏切成对话态（t1h）。
  final HarnessSessionInfo? selectedProjectSession;

  /// 「本项目 Agent」卡点行 / 对话态胶囊切换：把选中会话交给外层
  /// （LargeScreenController.selectProjectSession，按项目各自记住）。
  final ValueChanged<HarnessSessionInfo?>? onSelectProjectSession;

  /// 「本项目 Agent」卡的新建入口；没有现成入口时为 null，不渲染按钮。
  final VoidCallback? onNewProjectSession;

  /// 一个会话在进度卡排序里排第几。转发统一的
  /// [agentStatusRank]：工作中最前，待处理其次，空闲再后，已完成、未知与
  /// 已结束垫底。
  static int statusSortRank(HarnessSessionStatus status) =>
      agentStatusRank(status);

  /// 「活跃」会话：工作中或待处理。
  static bool isActiveStatus(HarnessSessionStatus status) =>
      status == HarnessSessionStatus.working ||
      status == HarnessSessionStatus.blocked;

  /// 进度卡候选：全部在线会话按统一规则排序，第一个就是「正在看的那件事」。
  static List<HarnessSessionInfo> visibleSessions(
    Iterable<HarnessSessionInfo> sessions,
  ) => orderSessionsByStatus(sessions);

  /// 右栏常驻宽度。数值由 design.md 定死（292）；断点集中管理后由接线方
  /// 从 Breakpoints 传入同名值覆盖。
  static const double width = 292;

  static const ValueKey<String> stackKey = ValueKey<String>('side-stack');
  static const ValueKey<String> toggleKey = ValueKey<String>(
    'side-stack-toggle',
  );

  @override
  State<SideStack> createState() => _SideStackState();
}

class _SideStackState extends State<SideStack> {
  /// 折叠状态按卡 id 记；默认全部展开。
  final Set<String> _collapsed = {};

  /// 折叠卡估算的固定高度（上下 padding 28 + 标题行 24），分高度时先扣掉。
  static const double _collapsedCardHeight = 52;

  /// 卡与卡之间的缝（.right{gap:12px}）。
  static const double _cardGap = 12;

  /// 「远端与同步」卡的 id（折叠时停止刷新它的 remotes 查询）。
  static const String _remotesCardId = 'remotes-sync';

  /// 项目数据缓存：按项目 id 记，两张项目卡共享同一次 git 探测。
  final Map<String, LocalCopyStatus> _statusCache = {};
  final Map<String, RemoteSyncReport> _remotesCache = {};

  /// 已经查过状态的项目 id（云项目查不了本地 git 状态，记为查过即可，
  /// 避免每次切回都重跑一遍空流程）。
  final Set<String> _statusProbed = {};
  Object? _statusToken;
  RemoteSyncInspector? _activeRemotesInspect;
  String? _activeRemotesProject;

  @override
  void initState() {
    super.initState();
    _ensureProjectData();
  }

  @override
  void didUpdateWidget(covariant SideStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.project?.id != widget.project?.id) {
      // 切项目：取消上一个项目的 remotes 查询（状态查询用 token 丢弃过期
      // 结果），再按新项目查。
      _cancelRemotesInspect();
      _statusToken = null;
      _ensureProjectData();
    }
  }

  @override
  void dispose() {
    _cancelRemotesInspect();
    super.dispose();
  }

  void _cancelRemotesInspect() {
    _activeRemotesInspect?.cancel();
    _activeRemotesInspect = null;
    _activeRemotesProject = null;
  }

  /// 按当前项目与卡片折叠状态补齐数据（只在生命周期里调，不在 build 里
  /// 跑 git）：状态没查过先查状态；状态落地后再查 remotes（领先/落后要
  /// 用状态里的当前分支）。
  void _ensureProjectData() {
    final project = widget.project;
    if (project == null) return;
    if (!_statusProbed.contains(project.id) && _statusToken == null) {
      final token = Object();
      _statusToken = token;
      final inspector = widget.gitInspector ?? const LocalCopyInspector();
      unawaited(() async {
        LocalCopyStatus? status;
        try {
          // 云项目：目录在本机（已下载）就照常读本地 git；没下载记
          // notDownloaded，分支卡显示明确文案，不会一直空等。
          status = project.isCloud
              ? await inspectCloudLocalCopy(project, inspector)
              : await inspector.inspect(project);
        } on Object {
          status = null;
        }
        if (!mounted || !identical(_statusToken, token)) return;
        _statusToken = null;
        setState(() {
          _statusProbed.add(project.id);
          if (status != null) _statusCache[project.id] = status;
        });
        _ensureRemotesData();
      }());
      return;
    }
    _ensureRemotesData();
  }

  /// 「远端与同步」卡展开且缓存缺时查 remotes；折叠时不启动新查询。
  void _ensureRemotesData() {
    final project = widget.project;
    if (project == null) return;
    // 状态没落地不查：领先/落后要用状态里的当前分支。
    if (!_statusProbed.contains(project.id)) return;
    if (_collapsed.contains(_remotesCardId)) return;
    if (_remotesCache.containsKey(project.id)) return;
    if (_activeRemotesProject == project.id) return;
    _cancelRemotesInspect();
    final inspector = widget.remotesInspector ?? RemoteSyncInspector();
    _activeRemotesInspect = inspector;
    _activeRemotesProject = project.id;
    unawaited(() async {
      try {
        final report = await inspector.inspect(
          project.path,
          branch: _statusCache[project.id]?.branch,
        );
        if (!mounted || _activeRemotesProject != project.id) return;
        setState(() => _remotesCache[project.id] = report);
      } on RemoteSyncCancelled {
        // 切项目/折叠取消的，吞掉。
      } on Object {
        // 查询失败（没装 git、仓库异常等）：不缓存，卡上只留同步状态行。
      } finally {
        // 只清自己这次查询的登记：过期查询（已被新项目顶掉）不能清掉
        // 新项目的登记，否则新项目的结果会被丢弃。
        if (_activeRemotesProject == project.id) {
          _activeRemotesInspect = null;
          _activeRemotesProject = null;
        }
      }
    }());
  }

  void _toggleCard(String id) {
    setState(() {
      if (_collapsed.contains(id)) {
        _collapsed.remove(id);
      } else {
        _collapsed.add(id);
      }
    });
    // 「远端与同步」卡折叠时停止刷新（取消在飞查询）；重新展开时按缓存
    // 缺失情况补查。
    if (id == _remotesCardId) {
      if (_collapsed.contains(id)) {
        _cancelRemotesInspect();
      } else {
        _ensureProjectData();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = Theme.of(context).extension<QfliTokens>();
    final l = StudioLocalizations.of(context);
    if (!widget.visible) {
      return Align(
        alignment: Alignment.topRight,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: IconButton(
            key: SideStack.toggleKey,
            tooltip: l.isEnglish ? 'Show side panel' : '显示右栏',
            onPressed: widget.onToggle,
            icon: const SymbolIcon(MaterialSymbols.viewSidebar),
          ),
        ),
      );
    }
    final hub = widget.hub;
    final syncListenable = widget.cloudSyncListenable;
    // 卡片与按钮都是 InkWell：右栏根上先给一块透明 Material 作墨水画布
    // （父级只是 ColoredBox，没有 Material 祖先时 InkWell 会断言）。
    return Material(
      type: MaterialType.transparency,
      child: Container(
        key: SideStack.stackKey,
        width: SideStack.width,
        color: tokens?.bgDesktop ?? scheme.surface,
        child: syncListenable == null
            ? _hubBoundBody(l, hub)
            : ListenableBuilder(
                listenable: syncListenable,
                builder: (context, _) => _hubBoundBody(l, hub),
              ),
      ),
    );
  }

  Widget _hubBoundBody(StudioLocalizations l, HarnessHub? hub) {
    return hub == null
        ? LayoutBuilder(
            builder: (context, constraints) =>
                _body(context, l, null, constraints),
          )
        : ListenableBuilder(
            listenable: hub,
            builder: (context, _) => LayoutBuilder(
              builder: (context, constraints) =>
                  _body(context, l, hub, constraints),
            ),
          );
  }

  Widget _collapseButton(StudioLocalizations l, BuildContext context) {
    final tokens = Theme.of(context).extension<QfliTokens>();
    return SizedBox(
      width: 24,
      height: 20,
      child: IconButton(
        tooltip: l.isEnglish ? 'Hide side panel' : '收起右栏',
        onPressed: widget.onToggle,
        padding: EdgeInsets.zero,
        iconSize: 16,
        color: tokens?.mute ?? Theme.of(context).colorScheme.onSurfaceVariant,
        icon: const SymbolIcon(MaterialSymbols.viewSidebar),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    StudioLocalizations l,
    HarnessHub? hub,
    BoxConstraints constraints,
  ) {
    final bounded = constraints.hasBoundedHeight;
    final project = widget.project;
    // 对话态（t1h）：项目态下选中了会话，右栏原地换成会话视图。
    final selected = widget.selectedProjectSession;
    if (project != null && selected != null && hub != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: SideProjectSessionPane(
          project: project,
          hub: hub,
          session: selected,
          onSelectSession: (session) =>
              widget.onSelectProjectSession?.call(session),
          onBack: () => widget.onSelectProjectSession?.call(null),
          onExpand: widget.onOpenSession == null
              ? null
              : (session) => widget.onOpenSession!(session),
        ),
      );
    }
    final cards = <_SideCard>[];
    if (project != null) {
      _projectCards(l, project, bounded, cards);
    } else {
      _homeCards(l, hub, bounded, cards);
    }
    if (cards.isEmpty) return _emptyBody(context, l);

    // 高度分配（用户 2026-12-30）：展开的卡按权重分剩余高度，每卡钳在
    // min/max，内容短就收缩、到上限卡内滚动；折叠卡只剩标题行。父级高度
    // 无界时（可滚动/不限高宿主）退回自然高度，Flexible/Expanded 不进树。
    // 卡与侧栏边缘的外边距：左右下 12，顶上 0，第一张卡跟主区卡片的上
    // 沿平齐（preview .right{padding:0 12px 12px}）。
    const outerPadding = EdgeInsets.fromLTRB(12, 0, 12, 12);
    if (!bounded) {
      return Padding(
        padding: outerPadding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) const SizedBox(height: _cardGap),
              cards[i].build(this, expand: false),
            ],
          ],
        ),
      );
    }
    final expanded = [
      for (final card in cards)
        if (!_collapsed.contains(card.spec.id)) card,
    ];
    final collapsedCount = cards.length - expanded.length;
    final totalGaps = _cardGap * (cards.length - 1);
    final available =
        constraints.maxHeight -
        outerPadding.vertical -
        totalGaps -
        collapsedCount * _collapsedCardHeight;
    final heights = allocateSideCardHeights(
      math.max(0.0, available),
      [for (final card in expanded) card.spec],
      // 文字放大时抬高每卡 min，保证至少放得下放大后的标题行。
      textScaler: MediaQuery.textScalerOf(context).scale(1.0),
    );
    var expandedIndex = 0;
    // 外层 Column 不含任何 Flexible，每张卡都有显式 maxHeight，可以安全
    // 包一层滚动：卡放得下就不滚，放不下（min 之和超 available、文字
    // 放大抬高 min、栏被压矮）整栏滚动，绝不溢出（t1h 2026-12-30）。
    return Padding(
      padding: outerPadding,
      child: SingleChildScrollView(
        physics: const ClampingScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) const SizedBox(height: _cardGap),
              if (_collapsed.contains(cards[i].spec.id))
                cards[i].build(this, expand: true)
              else
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: heights[expandedIndex++],
                  ),
                  child: cards[i].build(this, expand: true),
                ),
            ],
          ],
        ),
      ),
    );
  }

  /// 主页态：进度卡（正在看的那件事）+「在哪跑」（只列设备）。
  void _homeCards(
    StudioLocalizations l,
    HarnessHub? hub,
    bool bounded,
    List<_SideCard> cards,
  ) {
    final sessions = SideStack.visibleSessions(hub?.allSessions ?? const []);
    final hosts = <HarnessHost>[
      for (final host in hub?.hosts ?? const <HarnessHost>[])
        // 有会话的，加上绑定过的远程电脑：它不在线也要看得见。
        if (sessions.any((session) => session.hostId == host.id) ||
            (sessions.isNotEmpty && host.kind == HarnessHostKind.remote))
          host,
    ];
    if (sessions.isEmpty && hosts.isEmpty) return;
    if (sessions.isNotEmpty) {
      cards.add(
        _SideCard(
          spec: const SideStackCardSpec(
            id: 'progress',
            minHeight: 120,
            maxHeight: 320,
            weight: 3,
          ),
          title: sessions.first.title,
          bodyGap: 0,
          trailing: cards.isEmpty ? _collapseButton(l, context) : null,
          childBuilder: (expand) => _ProgressCardBody(
            session: sessions.first,
            bounded: expand,
            onOpen: widget.onOpenSession == null
                ? null
                : () => widget.onOpenSession!(sessions.first),
          ),
        ),
      );
    }
    if (hosts.isNotEmpty) {
      cards.add(
        _SideCard(
          spec: const SideStackCardSpec(
            id: 'hosts',
            minHeight: 100,
            maxHeight: 300,
            weight: 2,
          ),
          title: l.isEnglish ? 'Where it runs' : '在哪跑',
          bodyGap: 3,
          trailing: cards.isEmpty ? _collapseButton(l, context) : null,
          childBuilder: (expand) => ListView(
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            physics: expand ? null : const NeverScrollableScrollPhysics(),
            children: [
              for (var i = 0; i < hosts.length; i++) ...[
                if (i > 0) const SizedBox(height: 3),
                _HostRow(host: hosts[i], hub: hub!),
              ],
            ],
          ),
        ),
      );
    }
  }

  /// 项目态：分支 / Git、远端与同步、项目文件、本项目 Agent 四张卡。
  /// 状态与 remotes 结果按项目 id 缓存共享。
  void _projectCards(
    StudioLocalizations l,
    Project project,
    bool bounded,
    List<_SideCard> cards,
  ) {
    cards.add(
      _SideCard(
        // min 要装下标题 + 三行正文（分支 22、未提交 20、领先落后 20）
        // 再加一行错误：28 内边距 + 24 标题 + 8 间距 + 4×20 + 3×6 = 158。
        spec: const SideStackCardSpec(
          id: 'git',
          minHeight: 158,
          maxHeight: 240,
          weight: 1,
        ),
        title: l.isEnglish ? 'Branch / Git' : '分支 / Git',
        trailing: _collapseButton(l, context),
        childBuilder: (expand) => SideProjectGitFacts(
          project: project,
          bounded: expand,
          status: _statusCache[project.id],
          inspector: widget.gitInspector,
        ),
      ),
    );
    cards.add(
      _SideCard(
        spec: const SideStackCardSpec(
          id: _remotesCardId,
          minHeight: 120,
          maxHeight: 300,
          weight: 2,
        ),
        title: l.isEnglish ? 'Remotes & sync' : '远端与同步',
        childBuilder: (expand) => SideRemotesSyncCard(
          project: project,
          bounded: expand,
          status: _statusCache[project.id],
          report: _remotesCache[project.id],
          cloudSync: widget.cloudSyncStatusOf?.call(project),
        ),
      ),
    );
    cards.add(
      _SideCard(
        // min 装下标题 + 三行树节点：28 内边距 + 24 标题 + 8 间距 + 3×30。
        spec: const SideStackCardSpec(
          id: 'files',
          minHeight: 160,
          maxHeight: 460,
          weight: 3,
        ),
        title: l.isEnglish ? 'Project files' : '项目文件',
        childBuilder: (expand) => SideProjectFileTree(
          rootPath: project.path,
          rootName: project.name,
          bounded: expand,
          onOpenFile: widget.onOpenProjectFile,
        ),
      ),
    );
    // 第三张：本项目 Agent（t1h，用户原话：点哪个 agent 就把它的会话
    // 展示在右边）。只列当前项目的会话，点行进对话态。
    final onSelect = widget.onSelectProjectSession;
    if (onSelect != null) {
      cards.add(
        _SideCard(
          spec: const SideStackCardSpec(
            id: 'project-agents',
            minHeight: 96,
            maxHeight: 320,
            weight: 2,
          ),
          title: l.isEnglish ? 'Project agents' : '本项目 Agent',
          childBuilder: (expand) => SideProjectAgentsCard(
            project: project,
            hub: widget.hub,
            bounded: expand,
            onOpenSession: (session) => onSelect(session),
            onNewSession: widget.onNewProjectSession,
          ),
        ),
      );
    }
  }

  Widget _emptyBody(BuildContext context, StudioLocalizations l) {
    final tokens = Theme.of(context).extension<QfliTokens>();
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      children: [
        SideStackSectionCard(
          cardId: 'progress',
          title: l.isEnglish ? 'Progress' : '进度',
          titleKey: const ValueKey('side-stack-title'),
          collapsed: false,
          onToggleCollapsed: null,
          collapsible: false,
          trailing: _collapseButton(l, context),
          // ListView 高度无界，卡按内容收缩。
          expand: false,
          child: Text(
            l.isEnglish ? 'No active task' : '没有正在做的事',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color:
                  tokens?.mute ??
                  Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

/// 一张右栏卡的完整描述：分配参数 + 标题 + 可选尾件 + 主体构造。
class _SideCard {
  const _SideCard({
    required this.spec,
    required this.title,
    required this.childBuilder,
    this.trailing,
    this.bodyGap = 8,
  });

  final SideStackCardSpec spec;
  final double bodyGap;
  final String title;
  final Widget? trailing;

  /// [expand] 与外层是否有界一致：有界时主体内部列表可滚动，无界时自然高。
  final Widget Function(bool expand) childBuilder;

  Widget build(_SideStackState state, {required bool expand}) {
    final collapsed = state._collapsed.contains(spec.id);
    return SideStackSectionCard(
      cardId: spec.id,
      title: title,
      collapsed: collapsed,
      onToggleCollapsed: () => state._toggleCard(spec.id),
      expand: expand,
      trailing: trailing,
      bodyGap: bodyGap,
      child: childBuilder(expand),
    );
  }
}

/// 进度卡主体（screens.md §5）：项目行 + 当前步骤行。
///
/// 数据模型还没有步骤数（4/6 这类），按「没给步骤的工具只显示到了哪一段，
/// 不替它编」只渲染当前所在段：状态行 + 用时（工作中才有）。
class _ProgressCardBody extends StatelessWidget {
  const _ProgressCardBody({
    required this.session,
    required this.bounded,
    this.onOpen,
  });

  final HarnessSessionInfo session;
  final bool bounded;

  /// 点整卡：跳会话页对应会话。null 时只展示。
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = Theme.of(context).extension<QfliTokens>();
    final scheme = theme.colorScheme;
    final l = StudioLocalizations.of(context);
    final mute = tokens?.mute ?? scheme.onSurfaceVariant;
    final active = SideStack.isActiveStatus(session.status);
    final exited = session.status == HarnessSessionStatus.exited;

    // 第二行（.prog p）：会话所在的项目目录名（真实数据）；cwd 拿不到
    // 就不显示第二行，不拿主机名凑数（「在哪跑」卡已经列了主机）。
    final cwd = session.cwd;
    final contextLine = cwd != null && cwd.isNotEmpty ? p.basename(cwd) : '';

    // 当前段：状态字（正在改 / 等你 / 空闲 / 做完 / 已退出），工作中加用时。
    final statusLabel = switch (session.status) {
      HarnessSessionStatus.working => l.isEnglish ? 'Working' : '正在改',
      HarnessSessionStatus.blocked => l.isEnglish ? 'Waiting on you' : '等你',
      HarnessSessionStatus.idle => l.isEnglish ? 'Idle' : '空闲',
      HarnessSessionStatus.done => l.isEnglish ? 'Done' : '做完',
      HarnessSessionStatus.unknown => '',
      HarnessSessionStatus.exited => l.isEnglish ? 'Exited' : '已退出',
    };
    Duration? elapsed;
    if (session.status == HarnessSessionStatus.working) {
      final updated = session.updatedAt;
      if (updated != null) {
        final diff = DateTime.now().difference(updated);
        if (!diff.isNegative) elapsed = diff;
      }
    }

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (contextLine.isNotEmpty)
          Text(
            contextLine,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: mute,
              fontSize: 12.5,
            ),
          ),
        if (statusLabel.isNotEmpty) ...[
          const SizedBox(height: 9),
          Row(
            children: [
              const SizedBox(height: 30),
              _ProgressDot(
                active: active,
                done: session.status == HarnessSessionStatus.done,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  statusLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: exited ? mute : tokens?.ink,
                    fontSize: 13.5,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              if (elapsed != null)
                Text(
                  formatDesktopDoingElapsed(elapsed),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens?.runningText,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
        ],
      ],
    );
    final open = onOpen;
    final list = ListView(
      padding: EdgeInsets.zero,
      shrinkWrap: true,
      physics: bounded ? null : const NeverScrollableScrollPhysics(),
      children: [body],
    );
    if (open == null) return list;
    return InkWell(
      borderRadius: QfliTokens.radiusAll,
      onTap: open,
      child: list,
    );
  }
}

/// 进度卡当前段的状态点（.prog li span）：活跃是呼吸环，做完是薄荷勾，
/// 其他是描边圈。
class _ProgressDot extends StatefulWidget {
  const _ProgressDot({required this.active, required this.done});

  final bool active;
  final bool done;

  @override
  State<_ProgressDot> createState() => _ProgressDotState();
}

class _ProgressDotState extends State<_ProgressDot>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shouldPulse = QfliMotion.pulses(context) && widget.active;
    if (shouldPulse) {
      _controller ??= AnimationController(
        vsync: this,
        duration: QfliMotion.pulse,
      )..repeat();
    } else {
      _controller?.dispose();
      _controller = null;
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = Theme.of(context).extension<QfliTokens>();
    final track = tokens?.track ?? scheme.outlineVariant;
    final running = tokens?.running ?? scheme.primary;
    if (widget.done) {
      return Container(
        width: 18,
        height: 18,
        decoration: BoxDecoration(
          color: tokens?.brand ?? scheme.secondaryContainer,
          shape: BoxShape.circle,
        ),
        child: SymbolIcon(
          MaterialSymbols.check,
          size: 12,
          color: tokens?.onBrand ?? scheme.onSecondaryContainer,
        ),
      );
    }
    if (!widget.active) {
      return Container(
        width: 18,
        height: 18,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: track, width: 1.5),
        ),
      );
    }
    Widget ring(double opacity) => Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: running, width: 2),
      ),
      child: Center(
        child: Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: running.withValues(alpha: opacity),
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
    final controller = _controller;
    if (controller == null) return ring(1);
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final alpha = 0.625 + 0.375 * math.cos(controller.value * math.pi * 2);
        return ring(alpha);
      },
    );
  }
}

/// 「在哪跑」里的一行：设备图标、主机名，第二行在线时是 agent 数、
/// 不在线时写「不在线」。离线整行变灰（照参考图）。
class _HostRow extends StatelessWidget {
  const _HostRow({required this.host, required this.hub});

  final HarnessHost host;
  final HarnessHub hub;

  String get _icon => switch (host.kind) {
    HarnessHostKind.local => MaterialSymbols.computer,
    HarnessHostKind.remote => MaterialSymbols.dns,
    HarnessHostKind.studio => MaterialSymbols.cloudDone,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = Theme.of(context).extension<QfliTokens>();
    final l = StudioLocalizations.of(context);
    final state = hub.stateOf(host.id);
    final online = state == HarnessHostState.online;
    final String subtitle;
    if (online) {
      final agents = hub.allSessions
          .where(
            (session) =>
                session.hostId == host.id &&
                session.status == HarnessSessionStatus.working,
          )
          .length;
      subtitle = l.isEnglish
          ? '$agents agent${agents == 1 ? '' : 's'}'
          : '$agents 个 agent';
    } else {
      subtitle = switch (state) {
        HarnessHostState.connecting => l.isEnglish ? 'Connecting' : '正在连',
        HarnessHostState.offline => l.isEnglish ? 'Offline' : '不在线',
        HarnessHostState.unsupported => l.isEnglish ? 'Unavailable' : '不可用',
        HarnessHostState.online => '',
      };
    }
    return Opacity(
      opacity: online ? 1 : 0.55,
      child: Row(
        children: [
          // 一行至少 44 高；文字放大时跟着长高。
          const SizedBox(height: 44),
          SymbolIcon(_icon, size: 19, color: tokens?.ink ?? scheme.onSurface),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  host.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: tokens?.ink,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (subtitle.isNotEmpty)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: tokens?.mute ?? scheme.onSurfaceVariant,
                      fontSize: 12.5,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 右栏浮层的触发按钮：显示在跑的会话数，可放到顶部标题栏或浮层右上角。
class SideStackOverlayButton extends StatelessWidget {
  const SideStackOverlayButton({
    super.key,
    required this.hub,
    required this.onPressed,
    this.active = false,
  });

  final HarnessHub? hub;
  final VoidCallback onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final l = StudioLocalizations.of(context);
    final hub = this.hub;
    if (hub == null) return _buildButton(context, l, running: 0);
    return ListenableBuilder(
      listenable: hub,
      builder: (context, _) => _buildButton(
        context,
        l,
        running: hub.allSessions
            .where((session) => SideStack.isActiveStatus(session.status))
            .length,
      ),
    );
  }

  Widget _buildButton(
    BuildContext context,
    StudioLocalizations l, {
    required int running,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = Theme.of(context).extension<QfliTokens>();
    return Tooltip(
      message: l.isEnglish ? 'Side panel' : '右栏',
      child: AnimatedContainer(
        duration: QfliMotion.duration(context, QfliMotion.tap),
        decoration: BoxDecoration(
          color: active
              ? (tokens?.tonal ?? scheme.secondaryContainer)
              : (tokens?.panel ?? scheme.surfaceContainer),
          borderRadius: QfliTokens.radiusAll,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: SideStackOverlay.buttonKey,
            borderRadius: QfliTokens.radiusAll,
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SymbolIcon(
                    MaterialSymbols.viewSidebar,
                    size: 17,
                    color: active
                        ? (tokens?.onTonal ?? scheme.onSecondaryContainer)
                        : (tokens?.ink ?? scheme.onSurface),
                  ),
                  if (running > 0) ...[
                    const SizedBox(width: 4),
                    Text(
                      '$running',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: active
                            ? (tokens?.onTonal ?? scheme.onSecondaryContainer)
                            : (tokens?.ink ?? scheme.onSurface),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 1100–1280 宽度下的右栏：收成右上角一个按钮，点开是浮层。
class SideStackOverlay extends StatefulWidget {
  const SideStackOverlay({
    super.key,
    required this.hub,
    this.onOpenSession,
    this.project,
    this.onOpenProjectFile,
    this.cloudSyncStatusOf,
    this.cloudSyncListenable,
    this.selectedProjectSession,
    this.onSelectProjectSession,
  });

  /// 会话数据来源。null 时按钮只显示图标，浮层只留一张空进度卡。
  final HarnessHub? hub;

  /// 点浮层里进度卡：回到该会话并收起浮层。null 时卡只展示不可点。
  final ValueChanged<HarnessSessionInfo>? onOpenSession;

  /// 当前打开的项目；非空时浮层与常驻栏一样切项目态卡。
  final Project? project;

  /// 「项目文件」卡点文件（收到后浮层由外层决定是否收起）。
  final ValueChanged<String>? onOpenProjectFile;

  /// 云项目同步状态只读数据源（同 [SideStack.cloudSyncStatusOf]）。
  final CloudSyncSnapshot? Function(Project project)? cloudSyncStatusOf;

  /// 云同步缓存的变更通知（同 [SideStack.cloudSyncListenable]）。
  final Listenable? cloudSyncListenable;

  /// 项目态选中的会话与切换回调，与常驻栏同一套（转发给内部 SideStack）。
  final HarnessSessionInfo? selectedProjectSession;
  final ValueChanged<HarnessSessionInfo?>? onSelectProjectSession;

  /// Width the corner button needs, with its margin and a gap beside it.
  static const double buttonRoom = 68;

  static const ValueKey<String> buttonKey = ValueKey<String>(
    'side-stack-overlay-button',
  );
  static const ValueKey<String> panelKey = ValueKey<String>(
    'side-stack-overlay-panel',
  );

  @override
  State<SideStackOverlay> createState() => _SideStackOverlayState();
}

class _SideStackOverlayState extends State<SideStackOverlay> {
  bool _open = false;

  void _toggle() => setState(() => _open = !_open);
  void _close() {
    if (_open) setState(() => _open = false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      children: [
        Positioned(
          top: 4,
          right: 8,
          child: SideStackOverlayButton(
            hub: widget.hub,
            active: _open,
            onPressed: _toggle,
          ),
        ),
        if (_open) ...[
          Positioned.fill(
            child: GestureDetector(
              onTap: _close,
              child: ColoredBox(color: scheme.scrim.withValues(alpha: 0.12)),
            ),
          ),
          Positioned(
            key: SideStackOverlay.panelKey,
            top: 40,
            right: 0,
            bottom: 0,
            width: SideStack.width,
            child: SideStack(
              visible: true,
              onToggle: _close,
              hub: widget.hub,
              onOpenSession: widget.onOpenSession == null
                  ? null
                  : (session) {
                      _close();
                      widget.onOpenSession!(session);
                    },
              project: widget.project,
              onOpenProjectFile: widget.onOpenProjectFile == null
                  ? null
                  : (path) {
                      _close();
                      widget.onOpenProjectFile!(path);
                    },
              cloudSyncStatusOf: widget.cloudSyncStatusOf,
              cloudSyncListenable: widget.cloudSyncListenable,
              selectedProjectSession: widget.selectedProjectSession,
              onSelectProjectSession: widget.onSelectProjectSession,
            ),
          ),
        ],
      ],
    );
  }
}
