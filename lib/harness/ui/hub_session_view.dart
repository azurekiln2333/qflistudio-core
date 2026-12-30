// 一个 hub 会话的详情：标题、状态、对话与终端两个标签。
//
// 关闭视图只调用 detach()，会话继续在主机上跑；结束会话要在这里先让用户
// 确认（AC5）。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../chat/composer_state.dart';
import '../../shell/retained_session_body.dart';
import '../harness_host.dart';
import '../hub/harness_hub.dart';
import 'hub_chat_view.dart';
import 'hub_status.dart';
import 'hub_terminal_view.dart';
import 'legacy_session_owners.dart';

/// 会话详情视图。
class HubSessionView extends StatefulWidget {
  const HubSessionView({
    super.key,
    required this.hub,
    required this.session,
    this.compact = false,
    this.embedded = false,
    this.onClose,
    this.independent = false,
    this.active = true,
    this.composer,
  });

  final HarnessHub hub;
  final HarnessSessionInfo session;

  /// Independent local views require an owner-scoped openView lease.
  final bool independent;
  final bool active;
  final ComposerState? composer;

  /// 手机端：顶部显示返回、终端底部显示按键栏。
  final bool compact;

  /// 嵌进窄右栏：隐藏返回与关闭按钮、大标题与目录行，只保留紧凑的一行
  /// 状态与「对话 | 终端」切换 + 停止入口（外层提供项目标题与关闭）。
  /// 默认 false，不影响任何现有调用方。
  final bool embedded;

  /// 关闭视图后通知外层（例如把面板切回列表）。
  final VoidCallback? onClose;

  @override
  State<HubSessionView> createState() => _HubSessionViewState();
}

class _HubSessionViewState extends State<HubSessionView> {
  final Object _owner = Object();
  HarnessSessionHandle? _handle;
  Object? _error;
  int _openToken = 0;
  int _tab = 0;
  bool _busy = false;
  bool _opening = false;
  bool _terminalVisited = false;
  bool _parentActive = true;

  void _syncActivity() {
    final handle = _handle;
    if (handle case final HarnessSessionActivityHandle activity) {
      if (widget.independent ||
          identical(legacySessionOwners[activity], _owner)) {
        activity.setViewActive(widget.active && _parentActive);
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _parentActive = TickerMode.of(context);
    _syncActivity();
  }

  @override
  void initState() {
    super.initState();
    // hub 已经打开过这个会话时直接接上：第一帧就画出页头与内容，不再闪一次
    // 转圈，也不再跟异步打开抢帧。
    if (_adoptActiveHandle()) return;
    _scheduleOpen();
  }

  /// hub.openSession 在没有活跃会话时会先 closeActiveSession，那里无条件
  /// notifyListeners；initState 里同步调会撞「build 中 markNeedsBuild」。
  /// 与 TaskWorkPage 一致：推到首帧后再打开。
  void _scheduleOpen() {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_open());
    });
  }

  /// 这个会话已经是 hub 的当前视图时，同步拿它的句柄。
  bool _adoptActiveHandle() {
    if (widget.independent) return false;
    final active = widget.hub.activeHandle;
    if (active == null ||
        active.info.id != widget.session.id ||
        active.info.hostId != widget.session.hostId ||
        active.info.providerId != widget.session.providerId ||
        active.info.sourceRef != widget.session.sourceRef) {
      return false;
    }
    _handle = active;
    legacySessionOwners[active] = _owner;
    return true;
  }

  @override
  void didUpdateWidget(HubSessionView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.hub, widget.hub) ||
        oldWidget.independent != widget.independent ||
        oldWidget.session.id != widget.session.id ||
        oldWidget.session.hostId != widget.session.hostId ||
        oldWidget.session.providerId != widget.session.providerId ||
        oldWidget.session.sourceRef != widget.session.sourceRef) {
      _openToken++;
      _opening = false;
      final previous = _handle;
      _handle = null;
      _error = null;
      _busy = false;
      _tab = 0;
      _terminalVisited = false;
      if (previous != null) {
        final hub = oldWidget.hub;
        final independent = oldWidget.independent;
        scheduleMicrotask(() => _release(hub, previous, independent));
      }
      if (_adoptActiveHandle()) {
        _syncActivity();
        return;
      }
      _scheduleOpen();
    }
    _syncActivity();
  }

  Future<void> _open() async {
    if (_opening) return;
    _opening = true;
    final token = ++_openToken;
    final hub = widget.hub;
    final session = widget.session;
    final independent = widget.independent;
    // 第一帧不需要 setState：两个字段本来就是空的，重建也是同一棵树。
    // 重新打开（重试、换会话）时才要把旧状态清掉。
    if (_error != null || _handle != null) {
      setState(() {
        _error = null;
        _handle = null;
      });
    }
    try {
      final HarnessSessionHandle handle;
      if (independent) {
        final host = hub.hostById(session.hostId);
        if (host case final HarnessSessionViewHost viewHost) {
          handle = await viewHost.openView(session.id);
        } else {
          throw UnsupportedError('此主机不支持独立会话视图');
        }
      } else {
        handle = await hub.openSession(session);
      }
      if (independent &&
          (handle.info.hostId != session.hostId ||
              handle.info.id != session.id ||
              handle.info.providerId != session.providerId ||
              (session.sourceRef != null &&
                  handle.info.sourceRef != session.sourceRef))) {
        await _release(hub, handle, true);
        throw StateError('会话来源已改变，请重新选择');
      }
      if (!mounted || token != _openToken) {
        // An independent result is our lease. A legacy cached result may
        // already belong to a newer mounted view, so never claim it here.
        if (independent) {
          await _release(hub, handle, true);
        } else {
          await _releaseStale(hub, handle);
        }
        return;
      }
      if (!independent) legacySessionOwners[handle] = _owner;
      setState(() => _handle = handle);
      _syncActivity();
    } on Object catch (error) {
      if (!mounted || token != _openToken) return;
      setState(() => _error = error);
    } finally {
      if (token == _openToken) _opening = false;
    }
  }

  /// 释放一个本视图 openSession 得到、但已过期（stale）的 legacy 句柄。
  ///
  /// 与 TaskWorkPage._releaseStale 同语义：只处理「本视图新开、还没任何 owner
  /// 认领、且正占着 hub activeHandle」的句柄，closeActiveSession 只释放视图不
  /// 结束会话。查的是两个视图共用的 [legacySessionOwners]：若 TaskWorkPage 或
  /// 另一个 HubSessionView 已认领它（legacySessionOwners[handle] 非空），本视图
  /// 绝不动；没占 activeHandle 的句柄也不碰。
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

  Future<void> _release(
    HarnessHub hub,
    HarnessSessionHandle handle,
    bool independent,
  ) async {
    try {
      if (independent) {
        if (handle case final HarnessSessionActivityHandle activity) {
          activity.setViewActive(false);
        }
        await handle.detach();
      } else if (identical(legacySessionOwners[handle], _owner) &&
          identical(hub.activeHandle, handle)) {
        legacySessionOwners[handle] = null;
        await hub.closeActiveSession();
      }
    } on Object {
      // Releasing this view must not stop a session or close another owner.
    }
  }

  @override
  void dispose() {
    _openToken++;
    final handle = _handle;
    final hub = widget.hub;
    final independent = widget.independent;
    if (handle != null) {
      scheduleMicrotask(() => _release(hub, handle, independent));
    }
    super.dispose();
  }

  Future<void> _close() async {
    final token = ++_openToken;
    final handle = _handle;
    _handle = null;
    if (handle != null) {
      await _release(widget.hub, handle, widget.independent);
    }
    if (!mounted || token != _openToken) return;
    final onClose = widget.onClose;
    if (onClose != null) {
      onClose();
    } else {
      setState(() {
        _busy = false;
        _error = StateError('此视图已关闭，会话继续运行');
      });
    }
  }

  /// 结束会话前必须确认。按钮文案说明后果，默认动作是取消。
  Future<void> _confirmStop() async {
    final handle = _handle;
    if (handle == null || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const ValueKey('hub-stop-dialog'),
        title: const Text('结束会话'),
        content: Text('「${handle.info.title}」会在这台电脑上结束，正在运行的任务会被终止。'),
        actions: [
          TextButton(
            key: const ValueKey('hub-stop-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('hub-stop-confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('结束会话'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !identical(_handle, handle)) return;
    setState(() => _busy = true);
    try {
      await handle.stop();
      if (!mounted || !identical(_handle, handle)) return;
      await _close();
    } on Object catch (error) {
      if (!mounted || !identical(_handle, handle)) return;
      setState(() => _error = error);
    } finally {
      if (mounted && identical(_handle, handle)) {
        setState(() => _busy = false);
      }
    }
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
                      key: const ValueKey('hub-session-retry'),
                      onPressed: _open,
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
      );
    }
    final active = widget.active && TickerMode.of(context);
    final capabilities = handle.info.capabilities;
    final hasTranscript = capabilities.contains(HarnessCapability.transcript);
    final hasTerminal = capabilities.contains(HarnessCapability.terminal);
    final terminalVisited = _terminalVisited || !hasTranscript;
    final terminal = hasTerminal && terminalVisited ? handle.terminal : null;
    // 标签和内容是同一份列表，索引不会错位。
    final pages = <({String label, Widget body})>[
      if (hasTranscript)
        (
          label: '对话',
          // 结束会话的确认在 _confirmStop 里做，输入卡片只把点击转过来。
          body: HubChatView(
            handle: handle,
            composer: widget.composer,
            visible: active && _tab == 0,
            onStop:
                _busy ||
                    !handle.info.capabilities.contains(HarnessCapability.stop)
                ? null
                : () => unawaited(_confirmStop()),
          ),
        ),
      if (hasTerminal)
        (
          label: '终端',
          body: !terminalVisited
              ? const SizedBox.shrink()
              : terminal == null
              ? const Center(child: Text('终端视图已关闭，会话记录仍可查看。'))
              : HubTerminalView(
                  channel: terminal,
                  compact: widget.compact,
                  active: active && (!hasTranscript || _tab > 0),
                ),
        ),
    ];
    final index = pages.isEmpty ? 0 : _tab.clamp(0, pages.length - 1);
    final tabs = [
      for (var i = 0; i < pages.length; i++) _tabButton(pages[i].label, i),
    ];
    return TickerMode(
      enabled: active,
      child: ValueListenableBuilder<HarnessSessionStatus>(
        valueListenable: handle.status,
        builder: (context, status, _) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(context, handle, status, tabs),
              if (!widget.embedded && pages.length > 1) _tabBar(tabs),
              Expanded(
                child: pages.isEmpty
                    ? Center(
                        child: Text(
                          '这个会话没有可显示的对话或终端。',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      )
                    : Stack(
                        fit: StackFit.expand,
                        children: [
                          for (var i = 0; i < pages.length; i++)
                            RetainedSessionBody(
                              key: ValueKey(pages[i].label),
                              active: active && i == index,
                              child: pages[i].body,
                            ),
                        ],
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 紧凑头部的一行：embedded 时是「状态 | 对话 | 终端 + 停止」；普通模式
  /// 在窄于 360px 时收紧内边距与按钮，标题安全省略，绝不溢出。
  Widget _header(
    BuildContext context,
    HarnessSessionHandle handle,
    HarnessSessionStatus status,
    List<Widget> tabs,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final canStop = handle.info.capabilities.contains(HarnessCapability.stop);
    if (widget.embedded) {
      return Material(
        color: scheme.surfaceContainerLow,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              HarnessStatusChip(status: status, dense: true),
              const SizedBox(width: 4),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: tabs),
                  ),
                ),
              ),
              if (canStop)
                _compactIcon(
                  key: const ValueKey('hub-session-stop'),
                  tooltip: '结束会话',
                  icon: Icons.stop_circle_outlined,
                  onPressed: _busy ? null : _confirmStop,
                ),
            ],
          ),
        ),
      );
    }
    final cwd = handle.info.cwd?.trim();
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 360;
        final horizontal = narrow ? 8.0 : 4.0;
        return Material(
          color: scheme.surfaceContainerLow,
          child: Padding(
            padding: EdgeInsets.fromLTRB(horizontal, 4, horizontal, 4),
            child: Row(
              children: [
                if (widget.compact)
                  narrow
                      ? _compactIcon(
                          key: const ValueKey('hub-session-back'),
                          tooltip: '返回会话列表',
                          icon: Icons.arrow_back,
                          onPressed: _close,
                        )
                      : IconButton(
                          key: const ValueKey('hub-session-back'),
                          tooltip: '返回会话列表',
                          onPressed: _close,
                          icon: const Icon(Icons.arrow_back),
                        ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              handle.info.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall,
                            ),
                          ),
                          const SizedBox(width: 8),
                          HarnessStatusChip(status: status, dense: narrow),
                        ],
                      ),
                      if (!narrow && cwd != null && cwd.isNotEmpty)
                        Text(
                          cwd,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                if (canStop)
                  narrow
                      ? _compactIcon(
                          key: const ValueKey('hub-session-stop'),
                          tooltip: '结束会话',
                          icon: Icons.stop_circle_outlined,
                          onPressed: _busy ? null : _confirmStop,
                        )
                      : IconButton(
                          key: const ValueKey('hub-session-stop'),
                          tooltip: '结束会话',
                          onPressed: _busy ? null : _confirmStop,
                          icon: const Icon(Icons.stop_circle_outlined),
                        ),
                narrow
                    ? _compactIcon(
                        key: const ValueKey('hub-session-close'),
                        tooltip: '关闭视图（会话继续运行）',
                        icon: Icons.close,
                        onPressed: _close,
                      )
                    : IconButton(
                        key: const ValueKey('hub-session-close'),
                        tooltip: '关闭视图（会话继续运行）',
                        onPressed: _close,
                        icon: const Icon(Icons.close),
                      ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 窄栏用的 32px 紧凑图标按钮。
  Widget _compactIcon({
    required Key key,
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
  }) {
    return IconButton(
      key: key,
      tooltip: tooltip,
      onPressed: onPressed,
      constraints: BoxConstraints.tightFor(width: 32, height: 32),
      padding: EdgeInsets.zero,
      iconSize: 18,
      icon: Icon(icon),
    );
  }

  Widget _tabButton(String label, int index) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: TextButton(
        key: ValueKey('hub-tab-$index'),
        onPressed: () => setState(() {
          _tab = index;
          if (index > 0) _terminalVisited = true;
        }),
        style: TextButton.styleFrom(
          foregroundColor: _tab == index
              ? Theme.of(context).colorScheme.primary
              : Theme.of(context).colorScheme.onSurfaceVariant,
          minimumSize: const Size(64, 36),
        ),
        child: Text(label),
      ),
    );
  }

  Widget _tabBar(List<Widget> tabs) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(children: tabs),
    );
  }
}
