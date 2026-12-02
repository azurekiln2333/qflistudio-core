// One open Herdr pane view.
//
// The handle is the only object the Agents UI holds. It owns the raw terminal
// (attach PTY or snapshot fallback) and translates the contract verbs onto herdr
// commands. It never approves anything: Herdr has no approval API, so an agent
// waiting on a dialog is answered in the pane itself and the session shows up as
// `blocked`.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../agent_ui/models/agent_session_identity.dart';
import '../harness_host.dart';
import 'herdr_cli.dart';
import 'herdr_models.dart';
import 'herdr_terminal.dart';

class HerdrSessionHandle
    implements
        HarnessSessionHandle,
        HarnessBoundSessionHandle,
        HarnessSessionActivityHandle,
        HarnessPagedTranscriptHandle {
  HerdrSessionHandle({
    required HerdrCli cli,
    required HerdrAgentInfo agent,
    required HerdrTerminal terminal,
    required Future<void> Function() onChanged,
    required Future<void> Function(HerdrSessionHandle handle) onDetached,
    this.hostId = 'herdr',
    this.exactTarget = false,
    this.validateBinding,
    LocalTranscriptSessionHandle? transcriptHandle,
  }) : _cli = cli,
       _transcriptHandle = transcriptHandle,
       _agent = agent,
       _terminal = terminal,
       _onChanged = onChanged,
       _onDetached = onDetached,
       _status = ValueNotifier<HarnessSessionStatus>(
         harnessStatusFor(agent.status),
       );

  final HerdrCli _cli;
  final HerdrTerminal _terminal;
  final LocalTranscriptSessionHandle? _transcriptHandle;
  bool _transcriptClosed = false;
  final Future<void> Function() _onChanged;
  final Future<void> Function(HerdrSessionHandle handle) _onDetached;
  final ValueNotifier<HarnessSessionStatus> _status;

  /// Host id stamped into [HarnessSessionInfo].
  final String hostId;
  final bool exactTarget;
  final Future<void> Function()? validateBinding;
  bool _bindingChanged = false;

  HerdrAgentInfo _agent;
  HarnessSessionInfo? _info;
  bool _detached = false;
  bool _stopped = false;
  bool _statusDisposed = false;

  HerdrAgentInfo get agent => _agent;

  /// Whether this handle is finished (stopped or released). [HerdrHost] drops
  /// such a handle instead of handing a dead terminal to the next caller.
  bool get isEnded => _stopped || _detached || _bindingChanged;

  @override
  HarnessSessionInfo get info => _info ??= _sessionInfo();

  HarnessSessionInfo _sessionInfo() {
    final base = _agent.toSessionInfo(hostId: hostId);
    if (_transcriptHandle == null) return base;
    return HarnessSessionInfo(
      id: base.id,
      hostId: base.hostId,
      providerId: base.providerId,
      title: base.title,
      status: base.status,
      capabilities: {...base.capabilities, HarnessCapability.transcript},
      cwd: base.cwd,
      updatedAt: base.updatedAt,
      sourceRef: base.sourceRef,
      source: base.source,
    );
  }

  @override
  AgentSessionIdentity get sessionIdentity {
    final readerIdentity = _transcriptHandle?.sessionIdentity;
    return AgentSessionIdentity(
      hostId: hostId,
      providerId: _agent.providerId,
      sessionId: readerIdentity == null
          ? _agent.bindingKey
          : '${_agent.bindingKey.length}:${_agent.bindingKey}${readerIdentity.sessionId.length}:${readerIdentity.sessionId}',
      sourceKind: readerIdentity?.sourceKind ?? _agent.agentSession?.kind,
      sourceRef:
          readerIdentity?.sourceRef ??
          _agent.agentSession?.value ??
          _agent.terminalId ??
          _agent.paneId,
    );
  }

  @override
  bool get hasEarlier => _transcriptHandle?.hasEarlier ?? false;
  @override
  String? get beforeCursor => _transcriptHandle?.beforeCursor;
  @override
  Future<HarnessTranscriptPage> readTranscriptPage({
    int limit = 80,
    String? beforeCursor,
  }) async {
    if (isEnded) throw StateError('Herdr view is no longer active');
    final reader = _transcriptHandle;
    if (reader == null) return const HarnessTranscriptPage(events: []);
    final page = await reader.readTranscriptPage(
      limit: limit,
      beforeCursor: beforeCursor,
    );
    if (isEnded) throw StateError('Herdr view changed while reading');
    return page;
  }

  @override
  Future<HarnessTranscriptPage> loadEarlier() async {
    if (isEnded) throw StateError('Herdr view is no longer active');
    final reader = _transcriptHandle;
    if (reader == null) return const HarnessTranscriptPage(events: []);
    final page = await reader.loadEarlier();
    if (isEnded) throw StateError('Herdr view changed while reading');
    return page;
  }

  @override
  ValueListenable<HarnessSessionStatus> get status => _status;

  /// Exact local recorded events only; never derive reasoning from ANSI output.
  @override
  Stream<TranscriptEvent>? get transcript => _transcriptHandle?.transcript;

  @override
  HarnessTerminalChannel? get terminal => isEnded ? null : _terminal;

  @override
  void setViewActive(bool active) {
    _transcriptHandle?.setViewActive(active && !isEnded);
    final terminal = _terminal;
    if (terminal is HerdrSnapshotTerminal) terminal.setActive(active);
  }

  /// Applies a fresher row from `herdr agent list`.
  void update(HerdrAgentInfo agent) {
    if (_agent.agentSession != agent.agentSession ||
        _agent.agentKind != agent.agentKind ||
        _agent.terminalId != agent.terminalId) {
      _bindingChanged = true;
      markExited();
      return;
    }
    _agent = agent;
    _info = _sessionInfo();
    if (!_statusDisposed) _status.value = harnessStatusFor(agent.status);
  }

  /// Marks the pane as gone (closed outside Studio).
  void markExited() {
    _bindingChanged = true;
    unawaited(_terminal.close());
    unawaited(_closeTranscript());
    if (!_statusDisposed) _status.value = HarnessSessionStatus.exited;
  }

  @override
  Future<void> sendPrompt(String text) async {
    if (text.trim().isEmpty) return;
    if (_detached || _stopped || _bindingChanged)
      throw StateError('Herdr view is no longer active');
    await validateBinding?.call();
    if (_detached || _stopped || _bindingChanged)
      throw StateError('Herdr view is no longer active');
    // A rejected submission (blocked agent) is reported, never retried: Herdr
    // may already have written part of the input.
    await _cli.prompt(exactTarget ? _agent.paneId : _agent.target, text);
    unawaited(_onChanged());
  }

  @override
  Future<void> reply(HarnessReply reply) async {
    // Approvals are not representable here. Answering with keys would guess
    // which dialog is on screen, which is exactly how a wrong choice gets
    // applied silently.
    throw UnsupportedError('Herdr 会话没有结构化审批，请在终端中直接回答。');
  }

  /// Releases the view only: the pane and its agent keep running.
  @override
  Future<void> detach() async {
    if (_detached) return;
    _detached = true;
    try {
      await _terminal.close();
    } finally {
      try {
        await _closeTranscript();
      } finally {
        await _onDetached(this);
      }
    }
  }

  /// Ends the session by closing its pane. Callers confirm first.
  @override
  Future<void> stop() async {
    if (_stopped) return;
    if (_detached || _bindingChanged)
      throw StateError('Herdr view is no longer active');
    await validateBinding?.call();
    if (_detached || _bindingChanged)
      throw StateError('Herdr view is no longer active');
    await _cli.closePane(_agent.paneId);
    _stopped = true;
    try {
      await _terminal.close();
    } finally {
      await _closeTranscript();
      if (!_statusDisposed) _status.value = HarnessSessionStatus.exited;
    }
    unawaited(_onChanged());
  }

  /// Releases the view without waiting: the pane keeps running.
  ///
  /// Callers that must know the attach client is gone (a host shutting down
  /// before the process exits) await the returned future.
  Future<void> dispose() async {
    if (_statusDisposed) return;
    _statusDisposed = true;
    try {
      if (!_detached) {
        _detached = true;
        await _terminal.close();
      }
    } finally {
      try {
        await _closeTranscript();
      } finally {
        _status.dispose();
      }
    }
  }

  Future<void> _closeTranscript() async {
    if (_transcriptClosed) return;
    _transcriptClosed = true;
    await _transcriptHandle?.detach();
  }
}
