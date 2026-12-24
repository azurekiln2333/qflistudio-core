/// A local harness view backed by a verified provider protocol session.
///
/// This adapter is deliberately owned by the local host layer. It translates
/// the protocol's typed conversation projection into the legacy harness
/// transcript without reading a provider transcript file.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../agent_ui/models/agent_conversation_event.dart';
import '../../agent_ui/models/agent_session_identity.dart';
import '../harness_host.dart';
import '../protocol/protocol_session_pool.dart';
import '../protocol/protocol_types.dart';

/// An independently leased protocol-backed local session view.
class ProtocolTranscriptSessionHandle
    implements
        HarnessSessionHandle,
        HarnessPagedTranscriptHandle,
        HarnessBoundSessionHandle,
        HarnessSessionActivityHandle {
  ProtocolTranscriptSessionHandle({
    required ProtocolSession session,
    required ProtocolSessionRef reference,
    required HarnessSessionInfo info,
    Future<void> Function(ProtocolTranscriptSessionHandle handle)? onRelease,
    this.historyLimit = 80,
    this.maxBufferedEvents = 512,
  }) : _session = session,
       _reference = reference,
       _baseInfo = info,
       _onRelease = onRelease,
       _status = ValueNotifier<HarnessSessionStatus>(info.status) {
    if (historyLimit < 1 || historyLimit > 200) {
      throw RangeError.range(historyLimit, 1, 200, 'historyLimit');
    }
    if (maxBufferedEvents < 1) {
      throw RangeError.value(maxBufferedEvents, 'maxBufferedEvents');
    }
    _replay = ProtocolHistoryReplay(
      session: session,
      onLiveEvent: _onLiveEvent,
      onError: _onReplayError,
      maxBufferedEvents: maxBufferedEvents,
    );
  }

  /// Opens and replays the protocol page before returning a usable handle.
  static Future<ProtocolTranscriptSessionHandle> open({
    required ProtocolSession session,
    required ProtocolSessionRef reference,
    required HarnessSessionInfo info,
    Future<void> Function(ProtocolTranscriptSessionHandle handle)? onRelease,
    int historyLimit = 80,
    int maxBufferedEvents = 512,
    bool allowHistoryUnavailable = false,
  }) async {
    final ProtocolSession replaySession = allowHistoryUnavailable
        ? _HistoryUnavailableSession(session)
        : session;
    late final ProtocolTranscriptSessionHandle handle;
    try {
      validateProtocolSessionIdentity(
        expected: reference.identity,
        session: session,
      );
      if (info.id != reference.identity.key ||
          info.hostId != reference.identity.hostId ||
          info.providerId != reference.providerId) {
        throw StateError(
          'Protocol transcript metadata changed its exact identity.',
        );
      }
      handle = ProtocolTranscriptSessionHandle(
        session: replaySession,
        reference: reference,
        info: info,
        onRelease: onRelease,
        historyLimit: historyLimit,
        maxBufferedEvents: maxBufferedEvents,
      );
    } on Object {
      await session.release();
      rethrow;
    }
    try {
      final page = await handle._replay.load(
        limit: historyLimit,
        allowHistoryUnavailable: allowHistoryUnavailable,
      );
      handle._applyPage(page, prepend: false, updatePagingState: true);
      // Apply the subscribed snapshot before releasing buffered live updates.
      handle._replay.activate();
      return handle;
    } on Object {
      await handle.detach();
      rethrow;
    }
  }

  final ProtocolSession _session;
  final ProtocolSessionRef _reference;
  final HarnessSessionInfo _baseInfo;
  final Future<void> Function(ProtocolTranscriptSessionHandle handle)?
  _onRelease;
  final int historyLimit;
  final int maxBufferedEvents;
  final ValueNotifier<HarnessSessionStatus> _status;
  late final ProtocolHistoryReplay _replay;
  final List<TranscriptEvent> _history = <TranscriptEvent>[];
  final Map<String, int> _indexes = <String, int>{};
  final Set<String> _liveIds = <String>{};
  final Set<String> _activeTurns = <String>{};
  final Set<MultiStreamController<TranscriptEvent>> _listeners =
      <MultiStreamController<TranscriptEvent>>{};

  final Map<String, List<String>> _pendingRequests = <String, List<String>>{};
  final Map<String, String> _requestByEvent = <String, String>{};
  final Set<String> _answeredRequests = <String>{};
  Object? _streamError;
  StackTrace? _streamErrorStack;
  String? _beforeCursor;
  bool _hasEarlier = false;
  bool _loaded = false;
  bool _active = true;
  bool _released = false;
  Future<void>? _releaseFuture;

  bool get historyUnavailable => _replay.historyUnavailable;
  Object? get historyError => _replay.historyError;

  /// Claude can resume live even when its protocol exposes no history method.
  Object? get historyUnsupportedError =>
      historyUnavailable ? historyError : null;

  @override
  HarnessSessionInfo get info => HarnessSessionInfo(
    id: _baseInfo.id,
    hostId: _baseInfo.hostId,
    providerId: _baseInfo.providerId,
    title: _baseInfo.title,
    status: _status.value,
    capabilities: _baseInfo.capabilities,
    cwd: _baseInfo.cwd,
    updatedAt: _baseInfo.updatedAt,
    sourceRef: _baseInfo.sourceRef,
    source: _baseInfo.source,
  );

  @override
  ValueListenable<HarnessSessionStatus> get status => _status;

  @override
  AgentSessionIdentity get sessionIdentity => _reference.identity;

  @override
  Stream<TranscriptEvent>? get transcript {
    if (_released) return const Stream<TranscriptEvent>.empty();
    return Stream<TranscriptEvent>.multi((controller) {
      if (_released) {
        controller.close();
        return;
      }
      for (final event in _history) {
        controller.add(event);
      }
      final error = _streamError;
      if (error != null) controller.addError(error, _streamErrorStack);
      _listeners.add(controller);
      controller.onCancel = () => _listeners.remove(controller);
    });
  }

  @override
  HarnessTerminalChannel? get terminal => null;

  @override
  bool get hasEarlier => _hasEarlier;

  @override
  String? get beforeCursor => _beforeCursor;

  @override
  Future<HarnessTranscriptPage> readTranscriptPage({
    int limit = 80,
    String? beforeCursor,
  }) async {
    _ensureAvailable();
    ProtocolHistoryPage.validateLimit(limit);
    if (!_loaded) throw StateError('Protocol transcript is not ready.');
    if (historyUnavailable) {
      throw historyError ??
          UnsupportedError('Protocol history is unavailable.');
    }
    // Page metadata belongs to the provider page that produced it. The cached
    // transcript may also contain older pages and live events, so it cannot
    // define the recent page's cursor or hasEarlier value.
    final page = await _session.readRecentHistory(
      limit: limit,
      beforeCursor: beforeCursor,
    );
    _ensureAvailable();
    validateProtocolHistoryPage(page, limit: limit, beforeCursor: beforeCursor);
    final advancesOldestBoundary =
        beforeCursor != null && beforeCursor == _beforeCursor;
    _applyPage(
      page,
      prepend: beforeCursor != null,
      updatePagingState: advancesOldestBoundary,
    );
    return _harnessPage(page);
  }

  @override
  Future<HarnessTranscriptPage> loadEarlier() async {
    _ensureAvailable();
    if (historyUnavailable) {
      throw historyError ??
          UnsupportedError('Protocol history is unavailable.');
    }
    final cursor = _beforeCursor;
    if (!_hasEarlier || cursor == null) {
      return const HarnessTranscriptPage(events: <TranscriptEvent>[]);
    }
    final page = await readTranscriptPage(
      limit: historyLimit,
      beforeCursor: cursor,
    );
    _beforeCursor = page.beforeCursor;
    _hasEarlier = page.hasEarlier;
    return page;
  }

  @override
  Future<void> sendPrompt(String text) async {
    if (_released) return;
    if (!_session.capabilities.supports(ProtocolCapability.sendPrompt)) {
      throw const ProtocolCapabilityException(ProtocolCapability.sendPrompt);
    }
    await _session.sendPrompt(text);
  }

  @override
  Future<void> reply(HarnessReply reply) async {
    if (_released) return;
    if (!_session.capabilities.supports(
      ProtocolCapability.respondToPermission,
    )) {
      throw const ProtocolCapabilityException(
        ProtocolCapability.respondToPermission,
      );
    }
    final decisions = _pendingRequests[reply.requestId];
    if (decisions == null || !decisions.contains(reply.choice)) {
      throw StateError('Unknown, stale, or unadvertised protocol decision.');
    }
    // Consume before awaiting: two clicks cannot send the same response twice.
    _pendingRequests.remove(reply.requestId);
    _answeredRequests.add(reply.requestId);
    await _session.respond(
      ProtocolPermissionDecision(
        requestId: reply.requestId,
        decision: reply.choice,
        text: reply.text,
      ),
    );
  }

  @override
  Future<void> stop() async {
    if (_released) return;
    if (!_session.capabilities.supports(ProtocolCapability.interrupt)) {
      throw const ProtocolCapabilityException(ProtocolCapability.interrupt);
    }
    await _session.interrupt();
  }

  @override
  void setViewActive(bool active) {
    if (_released) return;
    if (_active == active) return;
    _active = active;
    if (active) {
      // Keep source capture alive while hidden, but avoid hidden view work.
      for (final listener in _listeners.toList(growable: false)) {
        for (final event in _history) {
          listener.add(event);
        }
        final error = _streamError;
        if (error != null) listener.addError(error, _streamErrorStack);
      }
    }
  }

  @override
  Future<void> detach() {
    if (_releaseFuture != null) return _releaseFuture!;
    _released = true;
    _active = false;
    for (final listener in _listeners.toList(growable: false)) {
      listener.close();
    }
    _listeners.clear();
    _pendingRequests.clear();
    _requestByEvent.clear();
    _answeredRequests.clear();
    _activeTurns.clear();
    _status.dispose();
    return _releaseFuture = _release();
  }

  Future<void> _release() async {
    try {
      await _replay.dispose();
    } finally {
      try {
        await _session.release();
      } finally {
        await _onRelease?.call(this);
      }
    }
  }

  void _ensureAvailable() {
    if (_released) throw StateError('Protocol transcript view is released.');
  }

  void _onLiveEvent(ProtocolEvent event) {
    if (_released) return;
    _liveIds.add(event.conversationEvent.id);
    _rememberRequest(event);
    _setStatus(event.conversationEvent);
    if (event.questionRequest != null) {
      _status.value = HarnessSessionStatus.blocked;
    }
    final transcript = _toTranscript(event);
    final index = _indexes[transcript.id];
    if (index == null) {
      _indexes[transcript.id] = _history.length;
      _history.add(transcript);
    } else {
      _history[index] = transcript;
    }
    if (_active) {
      for (final listener in _listeners.toList(growable: false)) {
        listener.add(transcript);
      }
    }
  }

  void _onReplayError(Object error, StackTrace stack) {
    if (_released) return;
    _streamError = error;
    _streamErrorStack = stack;
    if (_active) {
      for (final listener in _listeners.toList(growable: false)) {
        listener.addError(error, stack);
      }
    }
  }

  void _rememberRequest(ProtocolEvent event) {
    final eventId = event.conversationEvent.id;
    final previous = _requestByEvent.remove(eventId);
    if (previous != null) _pendingRequests.remove(previous);
    final requestId =
        event.permissionRequest?.requestId ??
        event.questionRequest?.requestId ??
        event.transcriptEvent?.requestId;
    final decisions =
        event.permissionRequest?.decisions ??
        event.questionRequest?.options ??
        event.transcriptEvent?.options;
    if (requestId == null ||
        decisions == null ||
        decisions.isEmpty ||
        _answeredRequests.contains(requestId))
      return;
    _requestByEvent[eventId] = requestId;
    _pendingRequests[requestId] = List<String>.unmodifiable(decisions);
  }

  void _applyPage(
    ProtocolHistoryPage page, {
    required bool prepend,
    required bool updatePagingState,
  }) {
    final projected = <TranscriptEvent>[];
    for (final event in page.events) {
      if (!_liveIds.contains(event.conversationEvent.id) &&
          (!prepend || !_indexes.containsKey(event.conversationEvent.id))) {
        _rememberRequest(event);
        if (!prepend) _setStatus(event.conversationEvent);
      }
      projected.add(_toTranscript(event));
    }
    if (prepend) {
      final next = <TranscriptEvent>[];
      final seen = <String>{};
      for (final event in projected) {
        // Existing rows retain their position and live content, not the older
        // page's duplicate. Do not mark skipped IDs as already inserted.
        if (!_indexes.containsKey(event.id) && seen.add(event.id))
          next.add(event);
      }
      for (final event in _history) {
        if (seen.add(event.id)) next.add(event);
      }
      _replaceHistory(next);
    } else {
      for (final event in projected) {
        final index = _indexes[event.id];
        if (index == null) {
          _indexes[event.id] = _history.length;
          _history.add(event);
        } else if (!_liveIds.contains(event.id)) {
          _history[index] = event;
        }
      }
    }
    if (updatePagingState) {
      _beforeCursor = page.beforeCursor;
      _hasEarlier = page.hasEarlier;
    }
    _loaded = true;
  }

  void _replaceHistory(List<TranscriptEvent> events) {
    _history
      ..clear()
      ..addAll(events);
    _indexes
      ..clear()
      ..addEntries(
        events.indexed.map(
          (entry) => MapEntry<String, int>(entry.$2.id, entry.$1),
        ),
      );
  }

  HarnessTranscriptPage _harnessPage(ProtocolHistoryPage page) =>
      HarnessTranscriptPage(
        events: List<TranscriptEvent>.unmodifiable([
          for (final event in page.events)
            if (_indexes[event.conversationEvent.id] case final int index)
              _history[index]
            else
              _toTranscript(event),
        ]),
        beforeCursor: page.beforeCursor,
        hasEarlier: page.hasEarlier,
      );

  TranscriptEvent _toTranscript(ProtocolEvent event) {
    final existing = event.transcriptEvent;
    if (existing != null) return existing;
    final conversation = event.conversationEvent;
    return TranscriptEvent(
      id: conversation.id,
      role: _roleOf(conversation.kind),
      text: conversation.text.isNotEmpty
          ? conversation.text
          : event.permissionRequest?.displaySummary ??
                event.questionRequest?.prompt ??
                conversation.summary ??
                '',
      at: conversation.at,
      requestId:
          event.permissionRequest?.requestId ??
          event.questionRequest?.requestId,
      options:
          event.permissionRequest?.decisions ??
          event.questionRequest?.options ??
          const <String>[],
      conversationEvent: conversation,
    );
  }

  void _setStatus(AgentConversationEvent event) {
    final turnId = event.turnId;
    if (_reference.providerId == 'codex' &&
        turnId != null &&
        event.kind == AgentEventKind.system &&
        event.toolCallId == null) {
      if (event.status == AgentEventStatus.running) {
        _activeTurns.add(turnId);
      } else if (event.status == AgentEventStatus.completed ||
          event.status == AgentEventStatus.error ||
          event.status == AgentEventStatus.cancelled) {
        _activeTurns.remove(turnId);
      }
    }
    // Codex item completion or approval resolution does not complete its
    // turn. Only the provider's turn lifecycle releases that active state.
    final next = _activeTurns.isNotEmpty
        ? (_pendingRequests.isEmpty
              ? HarnessSessionStatus.working
              : HarnessSessionStatus.blocked)
        : switch (event.kind) {
            AgentEventKind.approval
                when _reference.providerId != 'codex' ||
                    event.status == AgentEventStatus.running =>
              HarnessSessionStatus.blocked,
            _ when event.status == AgentEventStatus.running =>
              HarnessSessionStatus.working,
            _ when event.status == AgentEventStatus.error =>
              HarnessSessionStatus.exited,
            _ when event.status == AgentEventStatus.cancelled =>
              HarnessSessionStatus.idle,
            _ when event.status == AgentEventStatus.completed =>
              HarnessSessionStatus.done,
            _ => _status.value,
          };
    if (next != _status.value) _status.value = next;
  }

  static TranscriptRole _roleOf(AgentEventKind kind) => switch (kind) {
    AgentEventKind.user => TranscriptRole.user,
    AgentEventKind.assistant ||
    AgentEventKind.reasoning => TranscriptRole.assistant,
    AgentEventKind.toolCall ||
    AgentEventKind.toolResult ||
    AgentEventKind.fileChange => TranscriptRole.tool,
    _ => TranscriptRole.system,
  };
}

/// The Claude history exception is narrowly scoped to the history method.
/// A live-stream UnsupportedError must still fail replay instead of being
/// mistaken for the documented absence of history support.
class _HistoryUnavailableSession implements ProtocolSession {
  _HistoryUnavailableSession(this._delegate);

  final ProtocolSession _delegate;

  @override
  AgentSessionIdentity get identity => _delegate.identity;
  @override
  ProtocolCapabilities get capabilities => _delegate.capabilities;
  @override
  Stream<ProtocolEvent> get events => _delegate.events.transform(
    StreamTransformer<ProtocolEvent, ProtocolEvent>.fromHandlers(
      handleError:
          (Object error, StackTrace stack, EventSink<ProtocolEvent> sink) {
            if (error is UnsupportedError) {
              sink.addError(
                StateError('Claude live protocol stream failed.'),
                stack,
              );
            } else {
              sink.addError(error, stack);
            }
          },
    ),
  );
  @override
  Future<ProtocolHistoryPage> readRecentHistory({
    int limit = 80,
    String? beforeCursor,
  }) => _delegate.readRecentHistory(limit: limit, beforeCursor: beforeCursor);
  @override
  Future<void> sendPrompt(String text) => _delegate.sendPrompt(text);
  @override
  Future<void> interrupt() => _delegate.interrupt();
  @override
  Future<void> respond(ProtocolPermissionDecision decision) =>
      _delegate.respond(decision);
  @override
  Future<void> release() => _delegate.release();
}
