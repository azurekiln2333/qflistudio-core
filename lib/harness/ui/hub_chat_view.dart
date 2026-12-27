// 会话的「对话」标签：结构化对话记录、审批/提问回复和输入卡片。
//
// Local harness messages use the shared lazy Agent timeline. ComposerState
// retains each session's draft; model and permission controls remain Studio's
// responsibility because external harness handles do not expose that contract.
//
// 停止 = `stop()` = 结束会话，必须由外层确认后再调用：本组件只负责把点击
// 冒泡成 [HubChatView.onStop]，不直接碰 handle。

import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';

import '../../agent_ui/models/agent_conversation_event.dart';
import '../../agent_ui/models/agent_session_identity.dart';
import '../../agent_ui/widgets/agent_conversation_timeline.dart';
import '../../chat/composer_state.dart';
import '../harness_host.dart';

/// Automatic live-growth budget; explicit older-page requests can extend it.
const int kHubTranscriptLimit = 400;

/// 契约的会话角色换成 ChatMessageTile 认的角色名。
String hubRoleName(TranscriptRole role) => switch (role) {
  TranscriptRole.user => 'user',
  TranscriptRole.assistant => 'assistant',
  TranscriptRole.tool => 'tool',
  // 系统提示按助手正文渲染：它同样是给用户看的正文，不是工具调用。
  TranscriptRole.system => 'assistant',
};

/// 一个 hub 会话的对话视图。
class HubChatView extends StatefulWidget {
  const HubChatView({
    super.key,
    required this.handle,
    this.onStop,
    this.emptyTitle = '还没有对话记录',
    this.emptyHint = '在下面的输入框里描述要它做什么。',
    this.composer,
    this.visible = true,
  });

  final HarnessSessionHandle handle;

  /// Caller-owned drafts outlive an evicted retained transcript view.
  final ComposerState? composer;

  /// Hidden retained views collect events without rebuilding their timeline.
  final bool visible;

  /// 用户点了输入卡片的停止按钮。为空时不显示该按钮。
  ///
  /// 结束会话需要用户确认（AC5），确认对话框与 `stop()` 都由外层完成。
  final VoidCallback? onStop;

  final String emptyTitle;
  final String emptyHint;

  @override
  State<HubChatView> createState() => _HubChatViewState();
}

class _HubChatViewState extends State<HubChatView> {
  final _events = LinkedHashMap<String, TranscriptEvent>();
  final _projected = LinkedHashMap<String, AgentConversationEvent>();
  final Map<String, int> _arrivals = {};
  final Set<String> _visitedCursors = {};
  int _arrivalSequence = 0;
  final Set<String> _answered = <String>{};
  final Map<String, ComposerState> _drafts = {};
  List<AgentConversationEvent> _visibleEvents = const [];
  StreamSubscription<TranscriptEvent>? _sub;
  int _binding = 0;
  bool _framePending = false;
  bool _sending = false;
  String? _error;
  String? _beforeCursor;
  bool _hasEarlier = false;
  bool _loadingTail = false;
  bool _loadingEarlier = false;
  bool _newerAvailable = false;
  int _skippedSequence = 0;
  int _pageRequest = 0;
  int _liveBudget = kHubTranscriptLimit;
  bool _retryRecent = true;

  HarnessPagedTranscriptHandle? get _paged => switch (widget.handle) {
    final HarnessPagedTranscriptHandle handle => handle,
    _ => null,
  };

  String get _sessionKey {
    final handle = widget.handle;
    if (handle case final HarnessBoundSessionHandle bound) {
      return bound.sessionIdentity.key;
    }
    return AgentSessionIdentity(
      hostId: handle.info.hostId,
      providerId: handle.info.providerId,
      sessionId: handle.info.id,
      sourceRef: handle.info.sourceRef,
    ).key;
  }

  ComposerState get _composer =>
      widget.composer ?? _drafts.putIfAbsent(_sessionKey, ComposerState.new);

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(HubChatView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.handle, widget.handle)) {
      _bind();
    } else if (!oldWidget.visible && widget.visible) {
      _visibleEvents = List.unmodifiable(_projected.values);
    }
  }

  AgentConversationEvent _project(TranscriptEvent event) =>
      event.conversationEvent ??
      AgentConversationEvent(
        id: event.id,
        kind: switch (event.role) {
          TranscriptRole.user => AgentEventKind.user,
          TranscriptRole.assistant => AgentEventKind.assistant,
          TranscriptRole.tool => AgentEventKind.toolResult,
          TranscriptRole.system => AgentEventKind.system,
        },
        text: event.text,
        at: event.at,
        detailsAvailable: event.role == TranscriptRole.tool,
      );

  void _bind() {
    final binding = ++_binding;
    unawaited(_sub?.cancel());
    _sub = null;
    _events.clear();
    _projected.clear();
    _arrivals.clear();
    _visitedCursors.clear();
    _arrivalSequence = 0;
    _visibleEvents = const [];
    _answered.clear();
    _sending = false;
    _error = null;
    _beforeCursor = null;
    _hasEarlier = false;
    _loadingEarlier = false;
    _newerAvailable = false;
    _skippedSequence = 0;
    _pageRequest++;
    _liveBudget = kHubTranscriptLimit;
    final paged = _paged;
    _loadingTail = paged != null;
    if (paged != null) unawaited(_readPage(recent: true));
    final stream = widget.handle.transcript;
    if (stream == null) return;
    _sub = stream.listen(
      (event) {
        if (!mounted || binding != _binding) return;
        final projected = _project(event);
        // Keep the reader's current page stable, including while it is hidden.
        // At the automatic budget expose an explicit newer-page action rather
        // than evicting a row the user may be reading or growing without bound.
        if (paged != null &&
            !_projected.containsKey(projected.id) &&
            _projected.length >= _liveBudget) {
          _newerAvailable = true;
          _skippedSequence++;
          _schedulePaint();
          return;
        }
        // Replayed/live replacements retain one stable row, not another copy.
        _events[projected.id] = event;
        _projected[projected.id] = projected;
        _arrivals[projected.id] = ++_arrivalSequence;
        if (paged == null) {
          // Preserve the legacy bounded backlog for hosts without paging.
          while (_projected.length > kHubTranscriptLimit) {
            final oldest = _projected.keys.first;
            _projected.remove(oldest);
            _events.remove(oldest);
            _arrivals.remove(oldest);
          }
        }
        _schedulePaint();
      },
      onError: (Object error) {
        if (!mounted || binding != _binding) return;
        _error = '对话记录中断：$error';
        _schedulePaint();
      },
    );
  }

  void _schedulePaint() {
    if (!widget.visible || _framePending) return;
    _framePending = true;
    // A tail replay can deliver hundreds of records in one event-loop turn.
    // Publish once per frame, not once per record, and never force scrolling.
    WidgetsBinding.instance.scheduleFrameCallback((_) {
      _framePending = false;
      if (!mounted || !widget.visible) return;
      setState(() => _visibleEvents = List.unmodifiable(_projected.values));
    });
  }

  Future<void> _readPage({required bool recent}) async {
    final paged = _paged;
    if (paged == null || (!recent && (_loadingEarlier || !_hasEarlier))) {
      return;
    }
    final binding = _binding;
    final request = ++_pageRequest;
    final arrivalBaseline = _arrivalSequence;
    final skippedBaseline = _skippedSequence;
    final requestedCursor = recent ? null : _beforeCursor;
    _retryRecent = recent;
    if (recent) {
      _loadingTail = true;
    } else {
      _loadingEarlier = true;
    }
    _schedulePaint();
    try {
      final page = await paged.readTranscriptPage(
        beforeCursor: requestedCursor,
        limit: 80,
      );
      if (!mounted || binding != _binding || request != _pageRequest) return;
      if (page.hasEarlier && page.beforeCursor == null) {
        throw StateError('主机没有提供更早消息的游标');
      }
      if (!recent &&
          page.beforeCursor != null &&
          (page.beforeCursor == requestedCursor ||
              _visitedCursors.contains(page.beforeCursor))) {
        throw StateError('更早消息的游标重复，请重试');
      }
      final live = Map<String, TranscriptEvent>.of(_events);
      final ordered = LinkedHashMap<String, TranscriptEvent>();
      for (final event in page.events) {
        ordered[_project(event).id] = event;
      }
      if (recent) {
        // Preserve replacements and new live events received after the read
        // began. Previously loaded history is replaced only by explicit action.
        for (final id in ordered.keys.toList()) {
          if (live[id] case final TranscriptEvent event) ordered[id] = event;
        }
        final arriving = live.entries
            .where((entry) => (_arrivals[entry.key] ?? 0) > arrivalBaseline)
            .toList();
        final order = ordered.keys.toList();
        final known = order.toSet();
        for (var i = 0; i < arriving.length; i++) {
          final entry = arriving[i];
          if (known.contains(entry.key)) continue;
          var insertAt = order.length;
          for (var next = i + 1; next < arriving.length; next++) {
            final anchor = arriving[next].key;
            if (known.contains(anchor)) {
              insertAt = order.indexOf(anchor);
              break;
            }
          }
          order.insert(insertAt, entry.key);
          known.add(entry.key);
          ordered[entry.key] = entry.value;
        }
        final values = Map<String, TranscriptEvent>.of(ordered);
        ordered
          ..clear()
          ..addEntries(order.map((id) => MapEntry(id, values[id]!)));
      } else {
        // Overlapping pages must not move an existing row ahead of its live
        // neighbors. Prepend only unseen IDs, then retain live order/content.
        final earlier = ordered.entries
            .where((entry) => !live.containsKey(entry.key))
            .toList();
        ordered
          ..clear()
          ..addEntries(earlier)
          ..addAll(live);
      }
      _events
        ..clear()
        ..addAll(ordered);
      _projected
        ..clear()
        ..addEntries(
          ordered.entries.map(
            (entry) => MapEntry(entry.key, _project(entry.value)),
          ),
        );
      _arrivals.removeWhere((id, _) => !ordered.containsKey(id));
      if (recent) _visitedCursors.clear();
      final cursor = page.beforeCursor;
      if (cursor != null) _visitedCursors.add(cursor);
      _beforeCursor = page.beforeCursor;
      _hasEarlier = page.hasEarlier;
      if (recent) {
        _newerAvailable = _skippedSequence != skippedBaseline;
      }
      _liveBudget = _projected.length + kHubTranscriptLimit;
      _error = null;
    } on Object catch (error) {
      if (!mounted || binding != _binding || request != _pageRequest) return;
      _error = '读取对话失败，可重试：$error';
    } finally {
      if (mounted && binding == _binding && request == _pageRequest) {
        _loadingTail = false;
        _loadingEarlier = false;
        _schedulePaint();
      }
    }
  }

  Future<bool> _send(String text, List<String> attachments) async {
    final body = text.trim();
    final handle = widget.handle;
    if (body.isEmpty ||
        _sending ||
        !handle.info.capabilities.contains(HarnessCapability.prompt)) {
      return false;
    }
    final binding = _binding;
    final composer = _composer;
    final draft = composer.text;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await handle.sendPrompt(body);
      if (!mounted || binding != _binding) return false;
      // Do not consume a new draft typed while the prompt was being sent.
      if (composer.text == draft && composer.attachments.isEmpty) {
        composer.clearInput();
      }
      return true;
    } on Object catch (error) {
      if (mounted && binding == _binding) {
        setState(() => _error = '这一条没有发出去：$error');
      }
      return false;
    } finally {
      if (mounted && binding == _binding) {
        setState(() => _sending = false);
      }
    }
  }

  Future<void> _reply(TranscriptEvent event, String choice) async {
    final requestId = event.requestId;
    final current = _events[event.id];
    if (requestId == null ||
        current == null ||
        current.requestId != requestId ||
        !current.options.contains(choice) ||
        _answered.contains(requestId)) {
      return;
    }
    final binding = _binding;
    final handle = widget.handle;
    setState(() => _answered.add(requestId));
    try {
      await handle.reply(HarnessReply(requestId: requestId, choice: choice));
    } on Object catch (error) {
      if (!mounted || binding != _binding) return;
      setState(() {
        _answered.remove(requestId);
        _error = '回复没有送出去：$error';
      });
    }
  }

  @override
  void dispose() {
    _binding++;
    _pageRequest++;
    unawaited(_sub?.cancel());
    for (final draft in _drafts.values) {
      draft.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (_error != null)
          MaterialBanner(
            content: Text(_error!),
            actions: [
              if (_paged != null)
                TextButton(
                  onPressed: _loadingTail || _loadingEarlier
                      ? null
                      : () => unawaited(_readPage(recent: _retryRecent)),
                  child: const Text('重试'),
                ),
              TextButton(
                onPressed: () => setState(() => _error = null),
                child: const Text('知道了'),
              ),
            ],
          ),
        if (_newerAvailable)
          MaterialBanner(
            content: const Text('有较新的输出。当前阅读位置和草稿保持不变。'),
            actions: [
              TextButton(
                onPressed: _loadingTail || _loadingEarlier
                    ? null
                    : () => unawaited(_readPage(recent: true)),
                child: const Text('读取最新消息'),
              ),
            ],
          ),
        Expanded(
          child: _visibleEvents.isEmpty && _loadingTail
              ? const Center(child: CircularProgressIndicator())
              : _visibleEvents.isEmpty && !_hasEarlier
              ? _empty(context)
              : AgentConversationTimeline(
                  key: const ValueKey('hub-chat-list'),
                  events: _visibleEvents,
                  sessionKey: _sessionKey,
                  hasEarlier: _hasEarlier,
                  loadingEarlier: _loadingEarlier,
                  onLoadEarlier: _hasEarlier && !_loadingTail
                      ? () => unawaited(_readPage(recent: false))
                      : null,
                  padding: const EdgeInsets.all(8),
                  trailingBuilder: (context, event) {
                    final request = _events[event.id];
                    if (request == null ||
                        request.requestId == null ||
                        _answered.contains(request.requestId)) {
                      return null;
                    }
                    return HubRequestCard(
                      event: request,
                      onReply: (choice) => _reply(request, choice),
                    );
                  },
                ),
        ),
        ValueListenableBuilder<HarnessSessionStatus>(
          valueListenable: widget.handle.status,
          builder: (context, status, _) => HubComposer(
            state: _composer,
            onSend: _send,
            sending: _sending,
            running:
                status == HarnessSessionStatus.working ||
                status == HarnessSessionStatus.blocked,
            onStop: widget.onStop,
            enabled: widget.handle.info.capabilities.contains(
              HarnessCapability.prompt,
            ),
            hintText:
                widget.handle.info.capabilities.contains(
                  HarnessCapability.prompt,
                )
                ? '给这个会话发一条消息…'
                : '此会话只读',
          ),
        ),
      ],
    );
  }

  Widget _empty(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.forum_outlined, size: 30, color: scheme.outline),
            const SizedBox(height: 8),
            Text(widget.emptyTitle, style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              widget.emptyHint,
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

/// 审批或提问卡片：每个选项一个按钮，点了就把 requestId 和选择回给主机。
class HubRequestCard extends StatelessWidget {
  const HubRequestCard({super.key, required this.event, required this.onReply});

  final TranscriptEvent event;
  final ValueChanged<String> onReply;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final options = event.options;
    return Container(
      key: ValueKey('hub-request-${event.requestId}'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.tertiaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.tertiary.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.shield_outlined, size: 16, color: scheme.tertiary),
              const SizedBox(width: 6),
              Text(
                '需要你确认或回答',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: scheme.onTertiaryContainer,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(event.text, style: theme.textTheme.bodySmall),
          if (options.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final option in options)
                  FilledButton.tonal(
                    key: ValueKey(
                      'hub-request-option-${event.requestId}-$option',
                    ),
                    onPressed: () => onReply(option),
                    child: Text(option),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// hub 会话的输入卡片。
///
/// 外观与 Studio 的输入卡片一致（同一套圆角、描边和间距），但不含权限与
/// 模型选择器：那两项描述的是内置 Agent 的模型，外部 harness 没有这些字段。
class HubComposer extends StatefulWidget {
  const HubComposer({
    super.key,
    required this.state,
    required this.onSend,
    this.onStop,
    this.sending = false,
    this.running = false,
    this.enabled = true,
    this.hintText = '给这个会话发一条消息…',
  });

  final ComposerState state;
  final Future<bool> Function(String text, List<String> attachments) onSend;
  final VoidCallback? onStop;
  final bool sending;
  final bool running;
  final bool enabled;
  final String hintText;

  @override
  State<HubComposer> createState() => _HubComposerState();
}

class _HubComposerState extends State<HubComposer> {
  final TextEditingController _input = TextEditingController();
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _input.text = widget.state.text;
    widget.state.addListener(_onStateChanged);
  }

  @override
  void didUpdateWidget(HubComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.state, widget.state)) {
      oldWidget.state.removeListener(_onStateChanged);
      widget.state.addListener(_onStateChanged);
      _input.text = widget.state.text;
    }
  }

  void _onStateChanged() {
    if (!mounted) return;
    if (_input.text != widget.state.text) _input.text = widget.state.text;
    setState(() {});
  }

  void _onChanged(String value) {
    widget.state.text = value;
  }

  Future<void> _submit() async {
    if (widget.sending) return;
    final text = _input.text.trim();
    if (text.isEmpty) return;
    final ok = await widget.onSend(text, const <String>[]);
    if (ok && mounted) _focus.requestFocus();
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateChanged);
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final canSend = _input.text.trim().isNotEmpty && widget.enabled;
    final canStop = (widget.sending || widget.running) && widget.onStop != null;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        child: Container(
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: scheme.outlineVariant),
          ),
          padding: const EdgeInsets.fromLTRB(10, 8, 8, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('hub-composer-input'),
                controller: _input,
                focusNode: _focus,
                enabled: widget.enabled,
                minLines: 1,
                maxLines: 5,
                textInputAction: TextInputAction.newline,
                decoration: InputDecoration(
                  hintText: widget.hintText,
                  border: InputBorder.none,
                  isCollapsed: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 6),
                ),
                onChanged: _onChanged,
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  const Spacer(),
                  SizedBox(
                    width: 36,
                    height: 36,
                    child: canStop
                        ? IconButton.filled(
                            key: const ValueKey('hub-composer-stop'),
                            tooltip: '结束会话',
                            onPressed: widget.onStop,
                            icon: const Icon(Icons.stop, size: 20),
                          )
                        : IconButton.filled(
                            key: const ValueKey('hub-composer-send'),
                            tooltip: '发送',
                            onPressed: canSend ? _submit : null,
                            icon: const Icon(Icons.arrow_upward, size: 20),
                          ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
