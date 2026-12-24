// 一个 hub 会话的详情：标题、状态、对话与终端两个标签。
//
// 关闭视图只调用 detach()，会话继续在主机上跑；结束会话要在这里先让用户
// 确认（AC5）。

import 'dart:async';

import 'package:flutter/material.dart';

import '../../chat/composer_state.dart';
import '../../shell/retained_session_body.dart';
import '../harness_host.dart';
import '../hub/harness_hub.dart';
import 'hub_chat_view.dart';
import 'hub_status.dart';
import 'hub_terminal_view.dart';

/// 会话详情视图。
class HubSessionView extends StatefulWidget {
  const HubSessionView({
    super.key,
    required this.hub,
    required this.session,
    this.compact = false,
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

  /// 关闭视图后通知外层（例如把面板切回列表）。
  final VoidCallback? onClose;

  @override
  State<HubSessionView> createState() => _HubSessionViewState();
}

class _HubSessionViewState extends State<HubSessionView> {
  static final Expando<Object> _legacyOwners = Expando<Object>();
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
      if (widget.independent || identical(_legacyOwners[activity], _owner)) {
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
    unawaited(_open());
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
    _legacyOwners[active] = _owner;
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
      unawaited(_open());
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
        if (independent) await _release(hub, handle, true);
        return;
      }
      if (!independent) _legacyOwners[handle] = _owner;
      setState(() => _handle = handle);
      _syncActivity();
    } on Object catch (error) {
      if (!mounted || token != _openToken) return;
      setState(() => _error = error);
    } finally {
      if (token == _openToken) _opening = false;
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
      } else if (identical(_legacyOwners[handle], _owner) &&
          identical(hub.activeHandle, handle)) {
        _legacyOwners[handle] = null;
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

  bool _stopsCurrentTurn(HarnessSessionHandle handle) {
    if (handle is! HarnessBoundSessionHandle) return false;
    final identity = (handle as HarnessBoundSessionHandle).sessionIdentity;
    final info = handle.info;
    final source = info.source;
    if (source == null ||
        source.source != 'protocol' ||
        source.agent != identity.providerId ||
        source.kind != identity.sourceKind ||
        source.value != identity.sessionId ||
        info.id != identity.key ||
        info.hostId != identity.hostId ||
        info.providerId != identity.providerId ||
        info.sourceRef != (identity.sourceRef ?? identity.sessionId) ||
        info.id != widget.session.id ||
        info.hostId != widget.session.hostId ||
        info.providerId != widget.session.providerId ||
        !info.capabilities.contains(HarnessCapability.prompt) ||
        !info.capabilities.contains(HarnessCapability.stop)) {
      return false;
    }
    // Only the verified interrupt-backed bindings retain a resumable view.
    // Provider names alone cannot distinguish them from their PTY sessions.
    return switch ((identity.providerId, identity.sourceKind)) {
      ('codex', 'codex-app-server') ||
      ('claude', 'claude-stream-json') ||
      ('claude', 'claude-log') ||
      ('pi', 'pi-session-path') ||
      ('pi', 'pi-session-id') ||
      (_, 'acp-v1') => true,
      _ => false,
    };
  }

  /// Confirm the bound stop operation before interrupting or terminating.
  Future<void> _confirmStop() async {
    final handle = _handle;
    if (handle == null || _busy) return;
    final interruptOnly = _stopsCurrentTurn(handle);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const ValueKey('hub-stop-dialog'),
        title: Text(interruptOnly ? '中断当前轮次' : '结束会话'),
        content: Text(
          interruptOnly
              ? '将中断「${handle.info.title}」的当前轮次。对话会保留。'
              : '「${handle.info.title}」会在这台电脑上结束，正在运行的任务会被终止。',
        ),
        actions: [
          TextButton(
            key: const ValueKey('hub-stop-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('hub-stop-confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(interruptOnly ? '中断当前轮次' : '结束会话'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !identical(_handle, handle)) return;
    if (interruptOnly && !_stopsCurrentTurn(handle)) return;
    setState(() => _busy = true);
    try {
      await handle.stop();
      if (!mounted || !identical(_handle, handle)) return;
      if (!interruptOnly) await _close();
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
    return TickerMode(
      enabled: active,
      child: ValueListenableBuilder<HarnessSessionStatus>(
        valueListenable: handle.status,
        builder: (context, status, _) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(context, handle, status),
              if (pages.length > 1)
                _tabBar([
                  for (var i = 0; i < pages.length; i++)
                    _tabButton(pages[i].label, i),
                ]),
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

  Widget _header(
    BuildContext context,
    HarnessSessionHandle handle,
    HarnessSessionStatus status,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cwd = handle.info.cwd?.trim();
    final canStop = handle.info.capabilities.contains(HarnessCapability.stop);
    return Material(
      color: scheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
        child: Row(
          children: [
            if (widget.compact)
              IconButton(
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
                      HarnessStatusChip(status: status),
                    ],
                  ),
                  if (cwd != null && cwd.isNotEmpty)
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
              IconButton(
                key: const ValueKey('hub-session-stop'),
                tooltip: '结束会话',
                onPressed: _busy ? null : _confirmStop,
                icon: const Icon(Icons.stop_circle_outlined),
              ),
            IconButton(
              key: const ValueKey('hub-session-close'),
              tooltip: '关闭视图（会话继续运行）',
              onPressed: _close,
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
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
