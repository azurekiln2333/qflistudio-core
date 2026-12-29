// 一件事工作页（screens.md 第 5 节）：手机四个页签，宽屏自适应。
//
// 方案 A：对话页签接真实会话对话（[HubChatView] + 输入卡片），与
// [HubSessionView] 用的是同一份能力。试用、改动、构建三个页签保留但只显示
// 诚实空态：任务/卡片数据模型、构建记录数据模型在 `12-26-workbench-p1-loop`
// 还没定，这里不编造任何卡片数据、CI 状态或后端能力。等 p1-loop 落地契约后，
// 这三个页签直接在原位接真实数据。
//
// 本页复用 [HubSessionView] 的 legacy handle owner registry。终端与结束会话确认
// 仍由 [HubSessionView] 提供，原有会话入口保持可用。

import 'dart:async';

import 'package:flutter/material.dart';

import '../../chat/composer_state.dart';
import '../../shell/large_screen_controller.dart';
import '../../shell/retained_session_body.dart';
import '../../theme/qfli_tokens.dart';
import '../harness_host.dart';
import '../hub/harness_hub.dart';
import 'hub_chat_view.dart';
import 'hub_host_switcher.dart';
import 'hub_session_view.dart';
import 'legacy_session_owners.dart';

/// 一件事的四个页签。
enum TaskWorkTab { conversation, preview, changes, build }

/// 一件事工作页。
///
/// 输入一个真实会话（[session]），对话页签驱动它的 transcript 和 prompt；
/// 其余页签在数据契约未定前只显示诚实空态。宽屏（[LargeScreenScope] 或
/// 宽度 ≥ 900）时对话占主区、四个页签挪到右侧一栏；手机是底部四页签。
class TaskWorkPage extends StatefulWidget {
  const TaskWorkPage({
    super.key,
    required this.hub,
    required this.session,
    this.onClose,
    this.composer,
    this.onAddComputer,
    this.onOpenRemote,
  });

  final HarnessHub hub;
  final HarnessSessionInfo session;

  /// 关闭视图后通知外层。关闭只 detach，会话继续在主机上跑。
  final VoidCallback? onClose;

  /// 输入卡片状态；沿用 [HubChatView] 的 composer 接线。
  final ComposerState? composer;

  /// 添加电脑入口。非空时工作页保留可见的主机切换条。
  final VoidCallback? onAddComputer;

  /// 打开已绑定电脑。非空时主机条带远程占位芯片。
  final VoidCallback? onOpenRemote;

  @override
  State<TaskWorkPage> createState() => _TaskWorkPageState();
}

class _TaskWorkPageState extends State<TaskWorkPage>
    with SingleTickerProviderStateMixin {
  final Object _owner = Object();
  HarnessSessionHandle? _handle;
  Object? _error;
  int _openToken = 0;
  TaskWorkTab _tab = TaskWorkTab.conversation;
  TabController? _tabController;
  int _tabCount = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  @override
  void didUpdateWidget(TaskWorkPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.hub, widget.hub) ||
        oldWidget.session.id != widget.session.id ||
        oldWidget.session.hostId != widget.session.hostId ||
        oldWidget.session.providerId != widget.session.providerId ||
        oldWidget.session.sourceRef != widget.session.sourceRef) {
      _openToken++;
      final previous = _handle;
      _handle = null;
      _error = null;
      if (previous != null) {
        final hub = oldWidget.hub;
        scheduleMicrotask(() => _release(hub, previous));
      }
      unawaited(_open());
    }
  }

  /// 页签数量变化时重建 [TabController]，并把 index 落到当前选中页签上。
  ///
  /// 宽屏右栏没有对话页签，_tab 停在 conversation 时落到第一个辅助页签。
  void _syncTabController(List<(TaskWorkTab, String, Widget)> bodies) {
    final index = _effectiveIndex(bodies);
    if (_tabController == null || _tabCount != bodies.length) {
      _tabController?.dispose();
      _tabCount = bodies.length;
      _tabController = TabController(
        length: bodies.length,
        initialIndex: index,
        vsync: this,
      );
    } else if (_tabController!.index != index) {
      // 不在 build 里改 index（会触发 TabBar 的监听通知）。落到帧后再对齐。
      final controller = _tabController!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !identical(_tabController, controller)) return;
        if (controller.index != index && index < controller.length) {
          controller.index = index;
        }
      });
    }
  }

  int _effectiveIndex(List<(TaskWorkTab, String, Widget)> bodies) {
    for (var i = 0; i < bodies.length; i++) {
      if (bodies[i].$1 == _tab) return i;
    }
    return 0;
  }

  void _onTabChanged(int index, List<(TaskWorkTab, String, Widget)> bodies) {
    if (index < 0 || index >= bodies.length) return;
    if (_tab == bodies[index].$1) return;
    setState(() => _tab = bodies[index].$1);
  }

  Future<void> _open() async {
    final token = ++_openToken;
    final hub = widget.hub;
    try {
      final handle = await hub.openSession(widget.session);
      if (!mounted || token != _openToken) {
        // stale：本页已卸载或换了会话，不能认领这个句柄。但 hub.openSession
        // 可能刚把它装成 activeHandle（例如 dispose 后没有后续 open 来清）。
        // 沿用 HubSessionView 的 stale-open 处理：只释放没人认领且正占着
        // activeHandle 的句柄；已被终端等其他 owner 认领的句柄绝不动。
        // 释放之后本页可能还挂着（只是换了目标会话），自动重试一次把新
        // 会话重新接上。
        await _releaseStale(hub, handle);
        // 页面还挂着时，stale 只可能来自 didUpdateWidget 换了目标会话
        // （_close / _openTerminal / dispose 要么已卸载，要么只在已有
        // 句柄后才会发生，_openTerminal 在路由返回后自己重开）。此时新
        // 目标的 open 必然撞过 hub「上一个会话还没打开」闸门而失败，
        // 这里自动重试把它接上，不留在错误态。
        if (mounted) unawaited(_open());
        return;
      }
      legacySessionOwners[handle] = _owner;
      // 成功接上后清掉旧错误：例如上次 open 撞上「上一个会话还没打开」，
      // stale 释放后的自动重试成功了，不能让旧错误留在状态里。
      setState(() {
        _handle = handle;
        _error = null;
      });
    } on Object catch (error) {
      if (!mounted || token != _openToken) return;
      setState(() => _error = error);
    }
  }

  /// 释放一个本页 openSession 得到、但已过期（stale）的句柄。
  ///
  /// 只处理「本页新开、还没任何 owner 认领、且正占着 hub activeHandle」的
  /// 情况：closeActiveSession 只释放视图，不结束会话。这里查的是两个视图共用的
  /// [legacySessionOwners]：若 HubSessionView 已通过同一条会话的缓存句柄认领了
  /// 它（legacySessionOwners[handle] 非空），本页绝不动；没占 activeHandle 的
  /// 句柄也不碰。
  Future<void> _releaseStale(
    HarnessHub hub,
    HarnessSessionHandle handle,
  ) async {
    try {
      if (legacySessionOwners[handle] == null &&
          identical(hub.activeHandle, handle)) {
        await hub.closeActiveSession();
      }
    } on Object {
      // Releasing this view must not stop a session or close another owner.
    }
  }

  Future<void> _release(HarnessHub hub, HarnessSessionHandle handle) async {
    try {
      if (!identical(legacySessionOwners[handle], _owner)) return;
      legacySessionOwners[handle] = null;
      if (identical(hub.activeHandle, handle)) await hub.closeActiveSession();
    } on Object {
      // Releasing this view must not stop a session or close another owner.
    }
  }

  @override
  void dispose() {
    _openToken++;
    final handle = _handle;
    final hub = widget.hub;
    _tabController?.dispose();
    if (handle != null) {
      scheduleMicrotask(() => _release(hub, handle));
    }
    super.dispose();
  }

  Future<void> _close() async {
    final token = ++_openToken;
    final handle = _handle;
    _handle = null;
    if (handle != null) await _release(widget.hub, handle);
    if (!mounted || token != _openToken) return;
    widget.onClose?.call();
  }

  /// 打开完整终端视图（独立可见动作）。
  ///
  /// 终端由 [HubSessionView] 提供：结束会话确认、终端按键栏、关闭等现有能力
  /// 全保留。为了不和本页争同一个 hub activeHandle，先把本页持有的句柄
  /// detach（不结束会话），push 终端路由让它成为新 owner；路由返回后本页再
  /// 重新打开会话。整个路由期间四个页签状态保留在路由栈下面。
  Future<void> _openTerminal() async {
    final hub = widget.hub;
    final session = widget.session;
    final compact = !_isWide(context);
    final token = ++_openToken;
    final previous = _handle;
    _handle = null;
    if (previous != null) await _release(hub, previous);
    if (!mounted || token != _openToken) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeContext) => Scaffold(
          body: SafeArea(
            child: HubSessionView(
              hub: hub,
              session: session,
              compact: compact,
              onClose: () => Navigator.of(routeContext).maybePop(),
            ),
          ),
        ),
      ),
    );
    if (!mounted || token != _openToken) return;
    unawaited(_open());
  }

  @override
  Widget build(BuildContext context) {
    final handle = _handle;
    final error = _error;
    if (handle == null) {
      return Center(
        child: error == null
            ? const SizedBox.square(
                dimension: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.error_outline,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '打不开这个会话：$error',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 12),
                    FilledButton.tonal(
                      key: const ValueKey('task-work-retry'),
                      onPressed: _open,
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
      );
    }

    final wide = _isWide(context);
    final conversation = HubChatView(
      handle: handle,
      composer: widget.composer,
      visible: wide || _tab == TaskWorkTab.conversation,
    );

    // 三个辅助页签始终是诚实空态。对话是真实会话对话。
    final sideBodies = <(TaskWorkTab, String, Widget)>[
      (TaskWorkTab.preview, '试用', _honestEmpty('试用')),
      (TaskWorkTab.changes, '改动', _honestEmpty('改动')),
      (TaskWorkTab.build, '构建', _honestEmpty('构建')),
    ];

    // 页签下挂一条五阶段中性未知条：需求 / 改代码 / 构建 / 试用 / 合并。
    // 数据契约未定，五段全是未接入，不编造任何进度或完成态。
    final phaseStrip = _phaseStrip();

    if (wide) {
      // 宽屏：左边对话主区（真实会话），右边一栏切试用/改动/构建。
      // 对话只画一次（在主区），右栏页签不含对话，避免同一 widget 进两棵树。
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_hasHostSwitcher)
            HubHostSwitcher(
              hub: widget.hub,
              onAddComputer: widget.onAddComputer,
              onOpenRemote: widget.onOpenRemote,
            ),
          _header(handle),
          phaseStrip,
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 3, child: conversation),
                const VerticalDivider(width: 1),
                SizedBox(
                  width: 320,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _tabBar(sideBodies),
                      Expanded(child: _activeBody(sideBodies)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    // 手机：上标题、五阶段条、中四页签内容（对话 + 三个空态）。对话只在
    // Stack 里出现一次。
    final tabBodies = <(TaskWorkTab, String, Widget)>[
      (TaskWorkTab.conversation, '对话', conversation),
      ...sideBodies,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_hasHostSwitcher)
          HubHostSwitcher(
            hub: widget.hub,
            onAddComputer: widget.onAddComputer,
            onOpenRemote: widget.onOpenRemote,
          ),
        _header(handle),
        phaseStrip,
        _tabBar(tabBodies),
        Expanded(child: _activeBody(tabBodies)),
      ],
    );
  }

  /// 是否画主机切换条：有添加电脑或已绑定电脑入口时才画。
  bool get _hasHostSwitcher =>
      widget.onAddComputer != null || widget.onOpenRemote != null;

  bool _isWide(BuildContext context) {
    if (LargeScreenScope.maybeOf(context) != null) return true;
    return MediaQuery.sizeOf(context).width >= 900;
  }

  Widget _header(HarnessSessionHandle handle) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
        child: Row(
          children: [
            if (widget.onClose != null)
              IconButton(
                key: const ValueKey('task-work-back'),
                tooltip: '返回',
                onPressed: _close,
                icon: const Icon(Icons.arrow_back),
              ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                handle.info.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
            ),
            IconButton(
              key: const ValueKey('task-work-open-terminal'),
              tooltip: '终端',
              onPressed: _openTerminal,
              icon: const Icon(Icons.terminal),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tabBar(List<(TaskWorkTab, String, Widget)> tabBodies) {
    _syncTabController(tabBodies);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: TabBar(
        controller: _tabController,
        onTap: (index) => _onTabChanged(index, tabBodies),
        tabs: [
          for (final body in tabBodies)
            Tab(
              key: ValueKey('task-work-tab-${body.$1.name}'),
              text: body.$2,
            ),
        ],
      ),
    );
  }

  /// 宽屏右栏没有对话页签：_tab 停在 conversation 时，落到列表里第一个页签。
  TaskWorkTab _effectiveTab(List<(TaskWorkTab, String, Widget)> bodies) {
    return bodies[_effectiveIndex(bodies)].$1;
  }

  Widget _activeBody(List<(TaskWorkTab, String, Widget)> tabBodies) {
    // 保留每个页签的状态：只画选中的那个，但都用 RetainedSessionBody 包住，
    // 切换不丢滚动位置和输入草稿。宽屏下 _tab 可能停在对话（右栏没有该页签），
    // 用 _effectiveTab 落到第一个辅助页签。
    final active = _effectiveTab(tabBodies);
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final entry in tabBodies)
          RetainedSessionBody(
            key: ValueKey('task-work-body-${entry.$1.name}'),
            active: active == entry.$1,
            child: entry.$3,
          ),
      ],
    );
  }

  /// 五阶段中性未知条：需求 / 改代码 / 构建 / 试用 / 合并。
  ///
  /// 阶段数据契约在 `12-26-workbench-p1-loop` 未定。五段全部画成未接入的
  /// 中性态，不编造任何进度、完成或失败状态。
  Widget _phaseStrip() {
    final theme = Theme.of(context);
    final tokens = qfliTokens(context);
    const phases = ['需求', '改代码', '构建', '试用', '合并'];
    return Container(
      key: const ValueKey('task-work-phases'),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.line)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              for (var i = 0; i < phases.length; i++) ...[
                if (i > 0)
                  Container(
                    width: 12,
                    height: 1,
                    color: tokens.track,
                  ),
                Container(
                  key: ValueKey('task-work-phase-${phases[i]}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.sunk,
                    borderRadius: QfliTokens.radiusAll,
                    border: Border.all(color: tokens.line),
                  ),
                  child: Text.rich(
                    // 用 Text.rich 让阶段名不进入 find.text 的 data 匹配：
                    // 阶段条与页签同名（试用/改动/构建），不能让既有页签
                    // 断言 findsOneWidget 变成两个命中。
                    TextSpan(text: phases[i]),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: tokens.mute,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '五个阶段都还没接入，不显示进度。',
            style: theme.textTheme.labelSmall?.copyWith(color: tokens.mute),
          ),
        ],
      ),
    );
  }

  /// 诚实空态：能力还没接，不编造任何数据。
  ///
  /// 数据契约（任务/卡片、构建记录、一件事的试用产物）在
  /// `12-26-workbench-p1-loop` 未定。这个空态只说明现状，不展示伪造的
  /// 卡片、CI 状态或安装按钮。
  Widget _honestEmpty(String label) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      key: ValueKey('task-work-empty-$label'),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.inbox_outlined, color: scheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              '$label还没接。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 6),
            Text(
              '这一块的数据契约还在定。定了以后这里直接显示真实内容。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
