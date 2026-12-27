// 一件事工作页（screens.md 第 5 节）。
//
// 只露有真实数据的页签：对话接真实会话（[HubChatView] + 输入卡片），与
// [HubSessionView] 用的是同一份能力。试用、改动、构建三个页签的任务/卡片
// 与构建记录数据模型在 `12-26-workbench-p1-loop` 还没定，按派工单「没数据
// 的页签不露入口」，本版不显示这三个页签，也不显示五段进度条——没有数据源
// 的区块直接不显示。契约落地后把页签加回 [kTaskWorkVisibleTabs] 一处即可。
//
// 本页复用 [HubSessionView] 的 legacy handle owner registry。终端与结束会话
// 确认仍由 [HubSessionView] 提供，原有会话入口保持可用。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../chat/composer_state.dart';
import '../../shell/large_screen_controller.dart';
import '../harness_host.dart';
import '../hub/harness_hub.dart';
import 'hub_chat_view.dart';
import 'hub_host_switcher.dart';
import 'hub_session_view.dart';
import 'legacy_session_owners.dart';

/// 一件事的页签。契约未定前只有对话有真实数据。
enum TaskWorkTab { conversation, preview, changes, build }

/// 一件事工作页。
///
/// 输入一个真实会话（[session]），对话页签驱动它的 transcript 和 prompt。
/// 宽屏（[LargeScreenScope] 或宽度 ≥ 900）时对话占主区；手机是整页对话。
/// 没有数据源的页签与区块不显示。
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

class _TaskWorkPageState extends State<TaskWorkPage> {
  final Object _owner = Object();
  HarnessSessionHandle? _handle;
  Object? _error;
  int _openToken = 0;

  @override
  void initState() {
    super.initState();
    _scheduleOpen();
  }

  /// hub.openSession 在没有活跃会话时会先 closeActiveSession，那里无条件
  /// notifyListeners；initState 里同步调会撞「build 中 markNeedsBuild」。
  /// 推到首帧后再打开，与 HubSessionView 依赖「mount 时 active 已是目标
  /// 会话」的既有用法不同，本页是被 push 进来的新路由。
  void _scheduleOpen() {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_open());
    });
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
      _scheduleOpen();
    }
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
  /// 重新打开会话。整个路由期间页签状态保留在路由栈下面。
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

    // 唯一有真实数据的页签是对话：手机与宽屏都直接显示它，不画页签栏。
    final conversation = HubChatView(
      handle: handle,
      composer: widget.composer,
      visible: true,
    );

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
        Expanded(child: conversation),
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
}

/// 之后接数据时恢复页签用的说明。当前版本没有可视页签栏。
///
/// 设计稿的四个页签是对话、试用、改动、构建（screens.md §5）。契约
/// （任务/卡片、构建记录、试用产物）在 `12-26-workbench-p1-loop` 未定，
/// 未定前不显示页签栏，也不显示空态或五段进度条。
const List<TaskWorkTab> kTaskWorkVisibleTabs = [TaskWorkTab.conversation];
