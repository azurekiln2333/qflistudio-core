import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/agent_ui/models/agent_conversation_event.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_session_identity.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_result.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_spec.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/local/pi_log_reader.dart';
import 'package:qfli_studio_core/harness/local/transcript_log_reader.dart';

import 'protocol_types.dart';

/// Official RPC fixtures: earendil-works/pi at
/// 5162b010565ffc48f6dcefd06629907b36346645, packages/coding-agent/{
/// docs/rpc-commands.md,docs/json.md,docs/message-types.md,
/// src/modes/rpc/rpc-types.ts}. Pi uses JSONL commands, not JSON-RPC.
///
/// Pi has no session-list command and no reverse/limited get_messages command.
/// Inventory is metadata only. History uses get_messages, with the shared
/// transport's byte bound and an explicit snapshot bound; it never reads a
/// file transcript as a replacement for protocol history.
typedef PiInvocationResolver =
    Future<CliToolInvocation> Function({
      required List<String> arguments,
      required String workingDirectory,
    });

class PiRpcAdapter implements AgentProtocolAdapter {
  PiRpcAdapter({
    required this.hostId,
    required PiLogReader inventory,
    required PiInvocationResolver resolveInvocation,
    required ProtocolTransportFactory transports,
    this.commandTimeout = const Duration(seconds: 30),
    this.maxInventorySessions = 5000,
    this.maxHistoryEvents = 10000,
    this.maxBufferedEvents = 512,
  }) : _inventory = inventory,
       _resolveInvocation = resolveInvocation,
       _transports = transports {
    if (hostId.isEmpty) throw ArgumentError.value(hostId, 'hostId');
    if (commandTimeout <= Duration.zero) {
      throw ArgumentError.value(commandTimeout, 'commandTimeout');
    }
    for (final value in <int>[
      maxInventorySessions,
      maxHistoryEvents,
      maxBufferedEvents,
    ]) {
      if (value < 1) throw RangeError.value(value, 'Pi protocol bound');
    }
  }

  static const String provider = 'pi';
  static const List<String> rpcArguments = <String>['--mode', 'rpc'];
  static const ProtocolCapabilities _supported = ProtocolCapabilities(
    values: <ProtocolCapability>{
      ProtocolCapability.createSession,
      ProtocolCapability.resumeSession,
      ProtocolCapability.sendPrompt,
      ProtocolCapability.interrupt,
    },
  );

  final String hostId;
  final Duration commandTimeout;
  final int maxInventorySessions;
  final int maxHistoryEvents;
  final int maxBufferedEvents;
  final PiLogReader _inventory;
  final PiInvocationResolver _resolveInvocation;
  final ProtocolTransportFactory _transports;
  final Set<_PiWire> _wires = <_PiWire>{};
  bool _disposed = false;

  @override
  String get providerId => provider;

  /// listSessions is deliberately absent: enumeration is a file inventory,
  /// not a Pi wire capability. Extension UI dialogs are not permissions.
  @override
  ProtocolCapabilities get capabilities => _supported;

  @override
  Future<ProtocolCapabilities> initialize() async {
    _ensureActive();
    // RPC has no initialize command. A child is created only on open/create.
    return capabilities;
  }

  @override
  Future<ProtocolSessionPage> listSessions({
    required String cwd,
    String? cursor,
    int limit = 80,
  }) async {
    _ensureActive();
    ProtocolHistoryPage.validateLimit(limit);
    // Unfiltered first-page reads (e.g. periodic LocalHarnessHost refresh)
    // only need enough newest files to fill [limit], rather than opening and
    // JSON-decoding 5,000 log files on the UI isolate every 20 seconds.
    final cappedToPage =
        cwd.isEmpty && cursor == null && limit + 16 < maxInventorySessions;
    final fetchLimit = cappedToPage ? limit + 16 : maxInventorySessions;
    final refs = await _inventory.listSessions(maxSessions: fetchLimit);
    if (!cappedToPage && refs.length >= maxInventorySessions) {
      throw PiHistorySnapshotLimitException(maxInventorySessions);
    }
    final headers = await _headers([for (final ref in refs) ref.filePath]);
    final sessions = <ProtocolSessionRef>[];
    for (final (index, ref) in refs.indexed) {
      final metadata = headers[index];
      if (metadata == null ||
          (cwd.isNotEmpty && !_samePath(metadata.cwd, cwd))) {
        continue;
      }
      final identity = AgentSessionIdentity(
        hostId: hostId,
        providerId: provider,
        sessionId: metadata.id,
        sourceKind: 'pi-session-path',
        sourceRef: ref.filePath,
      );
      sessions.add(
        ProtocolSessionRef(
          providerId: provider,
          sessionId: metadata.id,
          cwd: metadata.cwd,
          title: ref.title,
          identity: identity,
          updatedAt: ref.updatedAt,
          sourceRef: ref.filePath,
        ),
      );
    }
    var start = 0;
    if (cursor != null) {
      final anchor = _decodeCursor(cursor, 'pi-inventory', cwd);
      final index = sessions.indexWhere((ref) => ref.identity.key == anchor);
      if (index < 0) {
        throw const FormatException(
          'Pi inventory cursor is no longer available.',
        );
      }
      start = index + 1;
    }
    final end = (start + limit).clamp(0, sessions.length).toInt();
    final page = sessions.sublist(start, end);
    final more = end < sessions.length;
    return ProtocolSessionPage(
      sessions: List<ProtocolSessionRef>.unmodifiable(page),
      nextCursor: more
          ? _encodeCursor('pi-inventory', cwd, page.last.identity.key)
          : null,
      hasMore: more,
    );
  }

  @override
  Future<ProtocolSession> openSession(ProtocolSessionRef session) =>
      _openExact(session);

  @override
  Future<ProtocolSession> resumeSession(ProtocolSessionRef session) =>
      _openExact(session);

  Future<PiRpcSession> _openExact(ProtocolSessionRef ref) async {
    _ensureActive();
    final path = ref.sourceRef ?? ref.identity.sourceRef;
    if (ref.providerId != provider ||
        ref.identity.providerId != provider ||
        ref.identity.hostId != hostId ||
        ref.identity.sourceKind != 'pi-session-path' ||
        ref.sessionId != ref.identity.sessionId ||
        path == null ||
        ref.identity.sourceRef != path ||
        !_absolutePath(path)) {
      throw ArgumentError('Pi requires the exact provider ID and sessionPath.');
    }
    // Pi can initialize a missing sessionPath. Reject missing/replaced headers
    // or a mismatched recorded cwd before starting the child.
    final header = await _header(path);
    if (header == null) {
      throw ArgumentError('The exact Pi session header is missing.');
    }
    if (header.id != ref.sessionId || !_samePath(header.cwd, ref.cwd)) {
      throw StateError(
        'The exact Pi session header or working directory changed.',
      );
    }
    final wire = await _start(ref.cwd);
    try {
      final response = await wire.command('switch_session', <String, Object?>{
        'sessionPath': path,
      });
      _requireSwitch(response, 'switch_session');
      final state = PiRpcState._decode(await wire.command('get_state'));
      _requireBinding(state, ref.identity, path);
      _ensureActive();
      return PiRpcSession._(
        wire: wire,
        identity: ref.identity,
        sessionFile: path,
        initialState: state,
        maxHistoryEvents: maxHistoryEvents,
        maxBufferedEvents: maxBufferedEvents,
        onRelease: () => _wires.remove(wire),
      );
    } catch (_) {
      _wires.remove(wire);
      await wire.close();
      rethrow;
    }
  }

  @override
  Future<ProtocolSession> createSession({
    required String cwd,
    String? title,
    List<String> arguments = const <String>[],
  }) async {
    _ensureActive();
    if (arguments.isNotEmpty) {
      throw ArgumentError('Pi protocol launch arguments are adapter-owned.');
    }
    final wire = await _start(cwd);
    try {
      _requireSwitch(await wire.command('new_session'), 'new_session');
      if (title != null && title.trim().isNotEmpty) {
        await wire.command('set_session_name', <String, Object?>{
          'name': title,
        });
      }
      final state = PiRpcState._decode(await wire.command('get_state'));
      _ensureActive();
      final identity = AgentSessionIdentity(
        hostId: hostId,
        providerId: provider,
        sessionId: state.sessionId,
        sourceKind: state.sessionFile == null
            ? 'pi-session-id'
            : 'pi-session-path',
        sourceRef: state.sessionFile,
      );
      return PiRpcSession._(
        wire: wire,
        identity: identity,
        sessionFile: state.sessionFile,
        initialState: state,
        maxHistoryEvents: maxHistoryEvents,
        maxBufferedEvents: maxBufferedEvents,
        onRelease: () => _wires.remove(wire),
      );
    } catch (_) {
      _wires.remove(wire);
      await wire.close();
      rethrow;
    }
  }

  Future<_PiWire> _start(String cwd) async {
    final invocation = await _resolveInvocation(
      arguments: rpcArguments,
      workingDirectory: cwd,
    );
    _ensureActive();
    if (invocation.id != CliToolId.pi ||
        invocation.workingDirectory != cwd ||
        invocation.support != CliInvocationSupport.supported) {
      throw StateError(
        'Resolved Pi invocation does not support this RPC launch.',
      );
    }
    // The resolver owns reviewed Windows shim quoting. Do not reinterpret its
    // executable/argument vector or add session/user text to that vector.
    final transport = await _transports.start(invocation: invocation);
    final wire = _PiWire(transport, commandTimeout, maxBufferedEvents);
    if (_disposed) {
      await wire.close();
      throw StateError('Pi adapter was disposed during process startup.');
    }
    _wires.add(wire);
    return wire;
  }

  void _ensureActive() {
    if (_disposed) throw StateError('Pi RPC adapter is disposed.');
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final wires = _wires.toList(growable: false);
    _wires.clear();
    await Future.wait<void>(wires.map((wire) => wire.close()));
  }
}

/// Allowlisted get_state data. Credentials, model configuration and raw
/// provider objects are not retained by the adapter.
class PiRpcState {
  const PiRpcState({
    required this.sessionId,
    required this.isStreaming,
    required this.isCompacting,
    this.sessionFile,
    this.sessionName,
    this.messageCount,
    this.pendingMessageCount,
  });

  final String sessionId;
  final String? sessionFile;
  final String? sessionName;
  final bool isStreaming;
  final bool isCompacting;
  final int? messageCount;
  final int? pendingMessageCount;

  factory PiRpcState._decode(Map data) {
    final id = _text(data['sessionId']);
    if (id == null || id.isEmpty || data['isStreaming'] is! bool) {
      throw const FormatException('Invalid Pi get_state response.');
    }
    return PiRpcState(
      sessionId: id,
      sessionFile: _text(data['sessionFile']),
      sessionName: _text(data['sessionName']),
      isStreaming: data['isStreaming'] == true,
      isCompacting: data['isCompacting'] == true,
      messageCount: _count(data['messageCount']),
      pendingMessageCount: _count(data['pendingMessageCount']),
    );
  }
}

/// One pool-owned Pi runtime. Use ProtocolSessionPool for independent views.
class PiRpcSession implements ProtocolSession {
  PiRpcSession._({
    required _PiWire wire,
    required this.identity,
    required this.sessionFile,
    required PiRpcState initialState,
    required this.maxHistoryEvents,
    required this.maxBufferedEvents,
    required void Function() onRelease,
  }) : _wire = wire,
       _state = initialState,
       _onRelease = onRelease {
    _wire.attach(_onRecord, _onError, _onDone);
  }

  @override
  final AgentSessionIdentity identity;
  final String? sessionFile;
  final int maxHistoryEvents;
  final int maxBufferedEvents;
  final _PiWire _wire;
  final void Function() _onRelease;
  final StreamController<ProtocolEvent> _events =
      StreamController<ProtocolEvent>.broadcast(sync: true);
  final Map<String, _PiTool> _tools = <String, _PiTool>{};
  final Map<String, _PiToolOutcome> _outcomes = <String, _PiToolOutcome>{};
  final Set<String> _liveMessageKeys = <String>{};
  PiRpcState _state;
  _PiMessage? _activeMessage;
  Future<void>? _releaseFuture;
  int _run = 0;
  int _compactionSequence = 0;
  int? _activeCompaction;

  @override
  ProtocolCapabilities get capabilities => PiRpcAdapter._supported;

  @override
  Stream<ProtocolEvent> get events => _events.stream;

  PiRpcState get state => _state;

  Future<PiRpcState> readState() async {
    _ensureActive();
    final state = PiRpcState._decode(await _wire.command('get_state'));
    _ensureActive();
    _requireBinding(state, identity, sessionFile);
    _state = state;
    return state;
  }

  @override
  Future<void> sendPrompt(String text) async {
    final state = await readState();
    await _wire.command('prompt', <String, Object?>{
      'message': text,
      // RPC requires an explicit queue policy while already streaming.
      if (state.isStreaming) 'streamingBehavior': 'followUp',
    });
    // Acceptance is not completion. message_end/agent_settled own completion.
  }

  @override
  Future<void> interrupt() async {
    await readState();
    await _wire.command('abort');
  }

  @override
  Future<void> respond(ProtocolPermissionDecision decision) async {
    _ensureActive();
    throw const ProtocolCapabilityException(
      ProtocolCapability.respondToPermission,
      'Pi RPC does not advertise a provider permission-response capability.',
    );
  }

  @override
  Future<ProtocolHistoryPage> readRecentHistory({
    int limit = 80,
    String? beforeCursor,
  }) async {
    _ensureActive();
    ProtocolHistoryPage.validateLimit(limit);
    final anchor = beforeCursor == null
        ? null
        : _decodeCursor(beforeCursor, 'pi-history', identity.key);
    await readState();
    final data = await _wire.command('get_messages');
    _ensureActive();
    final rawMessages = data['messages'];
    if (rawMessages is! List) {
      throw const FormatException('Pi get_messages omitted its messages list.');
    }
    if (rawMessages.length > maxHistoryEvents) {
      throw PiHistorySnapshotLimitException(maxHistoryEvents);
    }
    final decoderTools = <String, _PiTool>{};
    final seen = <String>{};
    final messages = <_PiMessage>[];
    final toolResults = <String, AgentEventStatus>{};
    for (final raw in rawMessages) {
      final message = _PiMessage.decode(raw);
      // get_messages has no message IDs. A timestamp/role pair is stable across
      // replay, but duplicates are ambiguous. Reject instead of collapsing
      // unrelated messages or inventing IDs from the visible page length.
      if (!seen.add(message.key)) {
        throw const PiMessageIdentityException();
      }
      messages.add(message);
      if (message.role == 'toolResult' && message.toolCallId != null) {
        toolResults[message.toolCallId!] = message.status;
      }
    }
    final projected = <ProtocolEvent>[];
    final eventIds = <String>{};
    for (final message in messages) {
      for (final event in _projectMessage(
        message,
        decoderTools,
        completedTools: toolResults,
      )) {
        if (!eventIds.add(event.conversationEvent.id)) {
          throw const FormatException(
            'Pi history contains a repeated event identity.',
          );
        }
        projected.add(event);
        if (projected.length > maxHistoryEvents) {
          throw PiHistorySnapshotLimitException(maxHistoryEvents);
        }
      }
    }
    var end = projected.length;
    if (anchor != null) {
      end = projected.indexWhere((event) => _eventAnchor(event) == anchor);
      if (end < 0) {
        throw const FormatException(
          'Pi history cursor is no longer in this session.',
        );
      }
    }
    await readState();
    final start = (end - limit).clamp(0, end).toInt();
    final page = projected.sublist(start, end);
    return ProtocolHistoryPage(
      events: List<ProtocolEvent>.unmodifiable(page),
      beforeCursor: page.isEmpty
          ? null
          : _encodeCursor('pi-history', identity.key, _eventAnchor(page.first)),
      hasEarlier: start > 0,
    );
  }

  Iterable<ProtocolEvent> _projectMessage(
    _PiMessage message,
    Map<String, _PiTool> tools, {
    bool running = false,
    Map<String, AgentEventStatus> completedTools =
        const <String, AgentEventStatus>{},
  }) sync* {
    final status = running && message.role == 'assistant'
        ? AgentEventStatus.running
        : message.status;
    final base = 'pi:${identity.key}:message:${message.key}';
    if (message.role == 'toolResult') {
      final callId = message.toolCallId;
      final tool = callId == null ? null : tools[callId];
      final outcome = callId == null ? null : _outcomes[callId];
      yield _event(
        id: callId == null ? '$base/result' : _toolId(callId, 'result'),
        kind: AgentEventKind.toolResult,
        text: message.text,
        at: message.at,
        status: status,
        toolCallId: callId,
        toolName: message.toolName ?? tool?.name,
        command: tool?.command,
        durationMs: outcome?.durationMs,
        files: message.files.isNotEmpty
            ? message.files
            : outcome?.files.isNotEmpty == true
            ? outcome!.files
            : _toolFiles(tool, message.diff),
        plan: message.plan.isNotEmpty
            ? message.plan
            : outcome?.plan ?? const <AgentPlanStep>[],
        details: true,
      );
      return;
    }
    if (message.role == 'bashExecution') {
      yield _event(
        id: '$base/bash',
        kind: AgentEventKind.toolResult,
        text: message.text,
        at: message.at,
        status: status,
        toolName: 'bash',
        command: message.command,
        details: true,
      );
      return;
    }
    for (var index = 0; index < message.blocks.length; index++) {
      final block = message.blocks[index];
      if (block.kind == null) continue;
      final tool = block.tool;
      if (tool != null && tool.id != null) {
        if (tools.length >= maxHistoryEvents && !tools.containsKey(tool.id)) {
          throw PiHistorySnapshotLimitException(maxHistoryEvents);
        }
        tools[tool.id!] = tool;
      }
      yield _event(
        id: tool?.id == null ? '$base/$index' : _toolId(tool!.id!, 'call'),
        kind: block.kind!,
        text: block.text,
        at: message.at,
        status: block.kind == AgentEventKind.toolCall && !running
            ? completedTools[tool?.id] ??
                  _outcomes[tool?.id]?.status ??
                  AgentEventStatus.unknown
            : status,
        toolCallId: tool?.id,
        toolName: tool?.name,
        command: tool?.command,
        files: _toolFiles(tool, null),
        details:
            block.kind != AgentEventKind.user &&
            block.kind != AgentEventKind.assistant,
      );
    }
    if (message.error != null && message.error!.isNotEmpty) {
      yield _event(
        id: '$base/error',
        kind: AgentEventKind.assistant,
        text: message.error!,
        at: message.at,
        status: message.status,
      );
    }
  }

  void _onRecord(_PiRecord record) {
    if (_releaseFuture != null || _events.isClosed) return;
    try {
      switch (record.type) {
        case 'message_start':
          final message = record.message;
          if (message == null) return;
          if (_activeMessage != null) {
            throw const PiMessageIdentityException();
          }
          if (_liveMessageKeys.length >= maxHistoryEvents) {
            throw PiHistorySnapshotLimitException(maxHistoryEvents);
          }
          if (!_liveMessageKeys.add(message.key)) {
            throw const PiMessageIdentityException();
          }
          _activeMessage = message;
          if (message.role == 'assistant') {
            for (final event in _projectMessage(
              message,
              _tools,
              running: true,
            )) {
              _events.add(event);
            }
          }
          return;
        case 'message_update':
          final message = _activeMessage;
          if (message == null || record.update == null) return;
          final index = message.apply(record.update!, maxHistoryEvents);
          if (index == null) return;
          final block = message.blocks[index];
          if (block.kind == null || (block.text.isEmpty && block.tool == null))
            return;
          final tool = block.tool;
          if (tool?.id != null) _rememberTool(tool!);
          _events.add(
            _event(
              id: tool?.id == null
                  ? 'pi:${identity.key}:message:${message.key}/$index'
                  : _toolId(tool!.id!, 'call'),
              kind: block.kind!,
              text: block.text,
              at: message.at,
              status: AgentEventStatus.running,
              toolCallId: tool?.id,
              toolName: tool?.name,
              command: tool?.command,
              files: _toolFiles(tool, null),
              details: block.kind == AgentEventKind.reasoning || tool != null,
            ),
          );
          return;
        case 'message_end':
          final message = record.message;
          if (message == null) return;
          final active = _activeMessage;
          if (active != null && active.key != message.key) {
            throw const PiMessageIdentityException();
          }
          if (active == null) {
            if (_liveMessageKeys.length >= maxHistoryEvents) {
              throw PiHistorySnapshotLimitException(maxHistoryEvents);
            }
            if (!_liveMessageKeys.add(message.key)) {
              throw const PiMessageIdentityException();
            }
          }
          for (final event in _projectMessage(message, _tools)) {
            _events.add(event);
          }
          _activeMessage = null;
          return;
        case 'tool_execution_start':
        case 'tool_execution_update':
        case 'tool_execution_end':
          _onTool(record);
          return;
        case 'agent_start':
          _run++;
          _emitStatus('run:$_run', 'Agent running', AgentEventStatus.running);
          return;
        case 'agent_settled':
          _emitStatus(
            'run:$_run',
            record.aborted ? 'Agent stopped' : 'Agent finished',
            record.aborted
                ? AgentEventStatus.cancelled
                : AgentEventStatus.completed,
          );
          return;
        case 'compaction_start':
          _activeCompaction = ++_compactionSequence;
          _emitStatus(
            'compaction:$_activeCompaction',
            'Context compaction running',
            AgentEventStatus.running,
          );
          return;
        case 'compaction_end':
          final compaction = _activeCompaction ?? ++_compactionSequence;
          _activeCompaction = null;
          _emitStatus(
            'compaction:$compaction',
            record.text ?? 'Context compaction finished',
            record.aborted
                ? AgentEventStatus.cancelled
                : record.isError
                ? AgentEventStatus.error
                : AgentEventStatus.completed,
          );
          return;
        case 'extension_ui_request':
          if (record.requiresInput) {
            _onError(
              const PiUnsupportedExtensionUiException(),
              StackTrace.current,
            );
          }
          return;
        default:
          return;
      }
    } catch (error, stack) {
      _onError(error, stack);
    }
  }

  void _onTool(_PiRecord record) {
    final incoming = record.tool;
    if (incoming?.id == null) return;
    final id = incoming!.id!;
    final previous = _tools[id];
    final tool = incoming.merge(previous);
    _rememberTool(tool);
    final ended = record.type == 'tool_execution_end';
    final status = ended
        ? record.isError
              ? AgentEventStatus.error
              : AgentEventStatus.completed
        : AgentEventStatus.running;
    if (ended) {
      _outcomes[id] = _PiToolOutcome(
        status: status,
        durationMs: record.durationMs,
        files: record.files.isNotEmpty
            ? record.files
            : _toolFiles(tool, record.diff),
        plan: record.plan,
      );
    }
    _events.add(
      _event(
        id: _toolId(id, 'call'),
        kind: AgentEventKind.toolCall,
        text: tool.command ?? '',
        at: record.at,
        status: status,
        toolCallId: id,
        toolName: tool.name,
        command: tool.command,
        files: _toolFiles(tool, null),
        details: true,
      ),
    );
    if (record.type != 'tool_execution_start') {
      _events.add(
        _event(
          id: _toolId(id, 'result'),
          kind: AgentEventKind.toolResult,
          text: record.text ?? '',
          at: record.at,
          status: status,
          toolCallId: id,
          toolName: tool.name,
          command: tool.command,
          durationMs: record.durationMs,
          files: record.files.isNotEmpty
              ? record.files
              : _toolFiles(tool, record.diff),
          plan: record.plan,
          details: true,
        ),
      );
    }
  }

  void _rememberTool(_PiTool tool) {
    if (_tools.length >= maxHistoryEvents && !_tools.containsKey(tool.id)) {
      throw PiHistorySnapshotLimitException(maxHistoryEvents);
    }
    _tools[tool.id!] = tool;
  }

  List<AgentFileChange> _toolFiles(_PiTool? tool, String? diff) {
    // Reading a path is not a recorded file mutation.
    if (tool?.path == null || (tool!.name != 'write' && tool.name != 'edit')) {
      return const <AgentFileChange>[];
    }
    return <AgentFileChange>[AgentFileChange(path: tool.path!, diff: diff)];
  }

  String _toolId(String callId, String stage) =>
      'pi:${identity.key}:tool:${jsonEncode(callId)}:$stage';

  void _emitStatus(String suffix, String text, AgentEventStatus status) {
    _events.add(
      _event(
        id: 'pi:${identity.key}:$suffix',
        kind: AgentEventKind.system,
        text: text,
        status: status,
        details: true,
      ),
    );
  }

  ProtocolEvent _event({
    required String id,
    required AgentEventKind kind,
    required String text,
    DateTime? at,
    AgentEventStatus status = AgentEventStatus.unknown,
    int? durationMs,
    String? toolCallId,
    String? toolName,
    String? command,
    List<AgentFileChange> files = const <AgentFileChange>[],
    List<AgentPlanStep> plan = const <AgentPlanStep>[],
    bool details = false,
  }) {
    final event = AgentConversationEvent(
      id: id,
      kind: kind,
      text: text,
      at: at,
      status: status,
      durationMs: durationMs,
      toolCallId: toolCallId,
      toolName: toolName,
      files: List<AgentFileChange>.unmodifiable(files),
      plan: List<AgentPlanStep>.unmodifiable(plan),
      detailsAvailable: details,
    );
    return ProtocolEvent(
      conversationEvent: event,
      transcriptEvent: TranscriptEvent(
        id: id,
        role: switch (kind) {
          AgentEventKind.user => TranscriptRole.user,
          AgentEventKind.assistant ||
          AgentEventKind.reasoning => TranscriptRole.assistant,
          AgentEventKind.toolCall ||
          AgentEventKind.toolResult ||
          AgentEventKind.fileChange ||
          AgentEventKind.plan => TranscriptRole.tool,
          _ => TranscriptRole.system,
        },
        text: text,
        at: at,
        conversationEvent: event,
      ),
      command: command,
    );
  }

  void _ensureActive() {
    if (_releaseFuture != null || _wire.closed) {
      throw StateError('Pi protocol session is closed.');
    }
  }

  void _onError(Object error, StackTrace stack) {
    if (_releaseFuture == null && !_events.isClosed) {
      _events.addError(error, stack);
    }
  }

  void _onDone() {
    if (!_events.isClosed) unawaited(_events.close());
  }

  @override
  Future<void> release() => _releaseFuture ??= _release();

  Future<void> _release() async {
    try {
      await _wire.close();
    } finally {
      _onRelease();
      if (!_events.isClosed) await _events.close();
    }
  }
}

/// Correlates Pi's string-id command/response records without sending a
/// fabricated JSON-RPC envelope or retaining arbitrary provider event maps.
class _PiWire {
  _PiWire(this.transport, this.timeout, this.maxBufferedEvents) {
    _subscription = transport.messages.listen(
      _onMessage,
      onError: _fail,
      onDone: () => _finish(),
    );
    _stderr = transport.stderr.listen(
      _stderrTail.addLine,
      onError: (Object _, StackTrace __) {},
    );
    unawaited(_watchExit());
  }

  static int _generationCounter = 0;
  final int generation = ++_generationCounter;
  final ProtocolTransport transport;
  final Duration timeout;
  final int maxBufferedEvents;
  final Map<String, _PiPending> _pending = <String, _PiPending>{};
  final List<_PiRecord> _buffer = <_PiRecord>[];
  final List<Object> _startupErrors = <Object>[];
  final ProtocolStderrRingBuffer _stderrTail = ProtocolStderrRingBuffer();
  StreamSubscription<Object?>? _subscription;
  StreamSubscription<String>? _stderr;
  void Function(_PiRecord)? _listener;
  void Function(Object, StackTrace)? _errorListener;
  void Function()? _doneListener;
  Future<void>? _closeFuture;
  int _sequence = 0;
  bool _doneNotified = false;
  bool _replaying = false;
  bool closed = false;

  void attach(
    void Function(_PiRecord) listener,
    void Function(Object, StackTrace) onError,
    void Function() onDone,
  ) {
    if (_listener != null)
      throw StateError('Pi runtime already has an event decoder.');
    _listener = listener;
    _errorListener = onError;
    _doneListener = onDone;
    // Keep new live records behind the bounded typed startup replay.
    if (_buffer.isEmpty && _startupErrors.isEmpty) {
      if (closed) Timer.run(_notifyDone);
      return;
    }
    _replaying = true;
    Timer.run(() {
      if (_closeFuture != null) return;
      for (final error in _startupErrors) {
        onError(error, StackTrace.current);
      }
      _startupErrors.clear();
      try {
        while (_buffer.isNotEmpty && _closeFuture == null) {
          final buffered = _buffer.toList(growable: false);
          _buffer.clear();
          for (final record in buffered) {
            if (_closeFuture != null) break;
            listener(record);
          }
        }
      } finally {
        _replaying = false;
      }
      if (closed) _notifyDone();
    });
  }

  Future<Map> command(
    String type, [
    Map<String, Object?> fields = const <String, Object?>{},
  ]) {
    if (closed)
      return Future<Map>.error(StateError('Pi RPC transport is closed.'));
    if (_pending.length >= 128) {
      return Future<Map>.error(StateError('Too many pending Pi RPC commands.'));
    }
    final id = 'qfli-pi-$generation-${++_sequence}';
    final pending = _PiPending(type);
    _pending[id] = pending;
    final result = pending.completer.future.timeout(
      timeout,
      onTimeout: () {
        _pending.remove(id);
        throw TimeoutException('Pi RPC command timed out: $type');
      },
    );
    unawaited(_send(id, type, fields, pending));
    return result;
  }

  Future<void> _send(
    String id,
    String type,
    Map<String, Object?> fields,
    _PiPending pending,
  ) async {
    try {
      await transport.send(<String, Object?>{
        ...fields,
        'id': id,
        'type': type,
      });
    } catch (error, stack) {
      if (identical(_pending[id], pending)) _pending.remove(id);
      if (!pending.completer.isCompleted)
        pending.completer.completeError(error, stack);
    }
  }

  void _onMessage(Object? raw) {
    if (closed) return;
    if (raw is! Map) {
      _fail(
        const FormatException('Pi RPC record must be an object.'),
        StackTrace.current,
      );
      return;
    }
    if (raw['type'] == 'response') {
      final id = raw['id'];
      final pending = id is String ? _pending.remove(id) : null;
      if (pending == null) return;
      if (raw['command'] != pending.command || raw['success'] is! bool) {
        pending.completer.completeError(
          const FormatException('Pi RPC response does not match its command.'),
        );
      } else if (raw['success'] == false) {
        // Do not retain or log provider error payloads. Errors can contain
        // credentials, prompt contents, or opaque private provider data.
        pending.completer.completeError(PiRpcCommandException(pending.command));
      } else {
        final data = raw['data'];
        if (data == null || data is Map) {
          pending.completer.complete(data as Map? ?? const <String, Object?>{});
        } else {
          pending.completer.completeError(
            const FormatException('Pi RPC data must be an object.'),
          );
        }
      }
      return;
    }
    try {
      final record = _PiRecord.decode(raw);
      if (record == null) return;
      final listener = _listener;
      if (listener != null && !_replaying) {
        listener(record);
      } else if (_buffer.length < maxBufferedEvents) {
        _buffer.add(record);
      } else {
        _fail(
          ProtocolReplayOverflowException(maxBufferedEvents),
          StackTrace.current,
        );
        unawaited(close());
      }
    } catch (error, stack) {
      _fail(error, stack);
    }
  }

  void _fail(Object error, StackTrace stack) {
    for (final pending in _pending.values) {
      if (!pending.completer.isCompleted)
        pending.completer.completeError(error, stack);
    }
    _pending.clear();
    final listener = _errorListener;
    if (listener != null) {
      listener(error, stack);
    } else if (_startupErrors.length < maxBufferedEvents) {
      _startupErrors.add(error);
    }
  }

  Future<void> _watchExit() async {
    try {
      final code = await transport.exitCode;
      if (closed) return;
      _finish(
        ProtocolProcessExitException(code, stderrTail: _stderrTail.snapshot()),
      );
    } catch (error) {
      if (closed) return;
      _finish(error);
    }
  }

  void _finish([Object? error]) {
    if (closed) return;
    closed = true;
    final terminalError = error ?? StateError('Pi RPC process output closed.');
    for (final pending in _pending.values) {
      if (!pending.completer.isCompleted) {
        pending.completer.completeError(terminalError, StackTrace.current);
      }
    }
    _pending.clear();
    final listener = _errorListener;
    if (listener != null) {
      listener(terminalError, StackTrace.current);
    } else if (_startupErrors.length < maxBufferedEvents) {
      _startupErrors.add(terminalError);
    }
    _notifyDone();
    unawaited(close().catchError((Object _, StackTrace __) {}));
  }

  void _notifyDone() {
    final listener = _doneListener;
    if (_doneNotified || listener == null) return;
    _doneNotified = true;
    listener();
  }

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    closed = true;
    final error = StateError('Pi RPC transport closed.');
    for (final pending in _pending.values) {
      if (!pending.completer.isCompleted)
        pending.completer.completeError(error);
    }
    _pending.clear();
    await _subscription?.cancel();
    await _stderr?.cancel();
    _stderrTail.clear();
    _buffer.clear();
    if (_listener != null) _startupErrors.clear();
    try {
      await transport.close();
    } finally {
      _notifyDone();
    }
  }
}

class _PiPending {
  _PiPending(this.command);
  final String command;
  final Completer<Map> completer = Completer<Map>();
}

/// Only decoded allowlisted data can be retained while startup is replaying.
class _PiRecord {
  const _PiRecord(
    this.type, {
    this.message,
    this.update,
    this.tool,
    this.text,
    this.at,
    this.diff,
    this.durationMs,
    this.files = const <AgentFileChange>[],
    this.plan = const <AgentPlanStep>[],
    this.isError = false,
    this.aborted = false,
    this.requiresInput = false,
  });

  final String type;
  final _PiMessage? message;
  final _PiUpdate? update;
  final _PiTool? tool;
  final String? text;
  final DateTime? at;
  final String? diff;
  final int? durationMs;
  final List<AgentFileChange> files;
  final List<AgentPlanStep> plan;
  final bool isError;
  final bool aborted;
  final bool requiresInput;

  static _PiRecord? decode(Map raw) {
    final type = _text(raw['type']);
    switch (type) {
      case 'message_start':
      case 'message_end':
        final message = _PiMessage.decode(raw['message']);
        return _PiRecord(type!, message: message);
      case 'message_update':
        return _PiRecord(
          type!,
          update: _PiUpdate.decode(raw['assistantMessageEvent']),
        );
      case 'tool_execution_start':
      case 'tool_execution_update':
      case 'tool_execution_end':
        final result = raw['result'] ?? raw['partialResult'];
        final safeResult = result is Map && _private(result) ? null : result;
        final details = safeResult is Map ? safeResult['details'] : null;
        return _PiRecord(
          type!,
          tool: _PiTool.decode(raw['toolCallId'], raw['toolName'], raw['args']),
          text: safeResult == null ? '' : _toolResultContent(result),
          at: _time(raw['timestamp']),
          diff: _diff(details),
          durationMs: _count(raw['durationMs']),
          files: _files(details),
          plan: _plan(details),
          isError: raw['isError'] == true,
        );
      case 'agent_start':
      case 'compaction_start':
        return _PiRecord(type!);
      case 'agent_settled':
        return _PiRecord(type!, aborted: raw['aborted'] == true);
      case 'compaction_end':
        final result = raw['result'];
        final safeResult = result is Map && _private(result) ? null : result;
        return _PiRecord(
          type!,
          text: result is Map
              ? safeResult is Map
                    ? _text(safeResult['summary'])
                    : null
              : _text(raw['errorMessage']),
          aborted: raw['aborted'] == true,
          isError: raw['errorMessage'] is String,
        );
      case 'extension_ui_request':
        return _PiRecord(
          type!,
          requiresInput: const <String>{
            'select',
            'confirm',
            'input',
            'editor',
          }.contains(raw['method']),
        );
      default:
        return null;
    }
  }
}

class _PiMessage {
  _PiMessage({
    required this.role,
    required this.at,
    required this.blocks,
    required this.status,
    this.toolCallId,
    this.toolName,
    this.text = '',
    this.command,
    this.error,
    this.diff,
    this.files = const <AgentFileChange>[],
    this.plan = const <AgentPlanStep>[],
  }) : _retainedChars = blocks.fold<int>(
         0,
         (sum, block) => sum + block.text.length,
       );

  final String role;
  final DateTime at;
  final List<_PiBlock> blocks;
  final AgentEventStatus status;
  final String? toolCallId;
  final String? toolName;
  final String text;
  final String? command;
  final String? error;
  final String? diff;
  final List<AgentFileChange> files;
  final List<AgentPlanStep> plan;
  int _retainedChars;

  String get key => jsonEncode(<Object?>[role, at.millisecondsSinceEpoch]);

  static _PiMessage decode(Object? raw) {
    if (raw is! Map)
      throw const FormatException('Pi message must be an object.');
    final role = _text(raw['role']);
    final at = _time(raw['timestamp']);
    if (role == null || at == null) {
      throw const FormatException('Pi message omitted its role or timestamp.');
    }
    final content = raw['content'];
    final rawBlocks = content is List ? content : <Object?>[content];
    if (rawBlocks.length > 10000) {
      throw const PiHistorySnapshotLimitException(10000);
    }
    final blocks = <_PiBlock>[];
    var chars = 0;
    final hiddenFromTimeline =
        role == 'system' || (role == 'custom' && raw['display'] != true);
    for (final block in rawBlocks) {
      final decoded = hiddenFromTimeline
          ? const _PiBlock()
          : _PiBlock.decode(block, role);
      chars += decoded.text.length;
      if (chars > 1024 * 1024) {
        throw const PiHistorySnapshotLimitException(1024 * 1024);
      }
      blocks.add(decoded);
    }
    final details = role == 'toolResult' && !_private(raw)
        ? raw['details']
        : null;
    final stop = _text(raw['stopReason']);
    final status = raw['isError'] == true || stop == 'error'
        ? AgentEventStatus.error
        : raw['cancelled'] == true || stop == 'aborted'
        ? AgentEventStatus.cancelled
        : switch (role) {
            'assistant' => switch (stop) {
              'pending' => AgentEventStatus.running,
              'stop' || 'length' || 'toolUse' => AgentEventStatus.completed,
              _ => AgentEventStatus.unknown,
            },
            'toolResult' =>
              raw['isError'] == false
                  ? AgentEventStatus.completed
                  : AgentEventStatus.unknown,
            'bashExecution' =>
              raw['exitCode'] is int
                  ? raw['exitCode'] == 0
                        ? AgentEventStatus.completed
                        : AgentEventStatus.error
                  : AgentEventStatus.unknown,
            'user' || 'system' || 'custom' => AgentEventStatus.completed,
            _ => AgentEventStatus.unknown,
          };
    return _PiMessage(
      role: role,
      at: at,
      blocks: blocks,
      status: status,
      toolCallId: _text(raw['toolCallId']),
      toolName: _text(raw['toolName']),
      text: _private(raw)
          ? ''
          : role == 'bashExecution'
          ? _text(raw['output']) ?? ''
          : _content(content),
      command: !_private(raw) && role == 'bashExecution'
          ? _text(raw['command'])
          : null,
      error: !_private(raw) && (stop == 'error' || stop == 'aborted')
          ? _text(raw['errorMessage'])
          : null,
      diff: _private(raw) ? null : _diff(details),
      files: _private(raw) ? const <AgentFileChange>[] : _files(details),
      plan: _private(raw) ? const <AgentPlanStep>[] : _plan(details),
    );
  }

  int? apply(_PiUpdate update, int bound) {
    final index = update.index;
    if (index == null) return null;
    if (index < 0 || index >= bound)
      throw PiHistorySnapshotLimitException(bound);
    while (blocks.length <= index) {
      blocks.add(const _PiBlock());
    }
    final previous = blocks[index];
    switch (update.type) {
      case 'text_start':
        blocks[index] = const _PiBlock(kind: AgentEventKind.assistant);
        break;
      case 'text_delta':
      case 'text_end':
        blocks[index] = _PiBlock(
          kind: AgentEventKind.assistant,
          text: update.type == 'text_delta'
              ? previous.text + update.text
              : update.text,
        );
        break;
      case 'thinking_start':
        blocks[index] = const _PiBlock(kind: AgentEventKind.reasoning);
        break;
      case 'thinking_delta':
      case 'thinking_end':
        blocks[index] = _PiBlock(
          kind: AgentEventKind.reasoning,
          text: update.type == 'thinking_delta'
              ? previous.text + update.text
              : update.text,
        );
        break;
      case 'toolcall_start':
      case 'toolcall_end':
        blocks[index] = _PiBlock(
          kind: AgentEventKind.toolCall,
          tool: update.tool,
          text: update.tool?.command ?? '',
        );
        break;
      default:
        return null;
    }
    final total =
        _retainedChars - previous.text.length + blocks[index].text.length;
    if (total > 1024 * 1024) {
      blocks[index] = previous;
      throw const PiHistorySnapshotLimitException(1024 * 1024);
    }
    _retainedChars = total;
    return index;
  }
}

class _PiBlock {
  const _PiBlock({this.kind, this.text = '', this.tool});
  final AgentEventKind? kind;
  final String text;
  final _PiTool? tool;

  static _PiBlock decode(Object? raw, String role) {
    if (raw is String) {
      return _PiBlock(kind: _roleKind(role), text: raw);
    }
    if (raw is! Map || _private(raw)) return const _PiBlock();
    switch (raw['type']) {
      case 'text':
        return _PiBlock(kind: _roleKind(role), text: _text(raw['text']) ?? '');
      case 'thinking':
        if (raw['redacted'] == true) return const _PiBlock();
        return _PiBlock(
          kind: AgentEventKind.reasoning,
          text: _text(raw['thinking']) ?? '',
        );
      case 'toolCall':
        final tool = _PiTool.decode(raw['id'], raw['name'], raw['arguments']);
        return _PiBlock(
          kind: AgentEventKind.toolCall,
          text: tool.command ?? '',
          tool: tool,
        );
      default:
        // Includes encrypted/redacted blocks and extension-specific payloads.
        return const _PiBlock();
    }
  }
}

class _PiUpdate {
  const _PiUpdate(this.type, {this.index, this.text = '', this.tool});
  final String type;
  final int? index;
  final String text;
  final _PiTool? tool;

  static _PiUpdate? decode(Object? raw) {
    if (raw is! Map || _private(raw)) return null;
    final type = _text(raw['type']);
    if (type == null || type == 'toolcall_delta') return null;
    final index = raw['contentIndex'];
    final call = raw['toolCall'];
    return _PiUpdate(
      type,
      index: index is int ? index : null,
      text: _text(raw['delta']) ?? _text(raw['content']) ?? '',
      tool: type == 'toolcall_start'
          ? _PiTool.decode(raw['id'], raw['toolName'], null)
          : type == 'toolcall_end' && call is Map && !_private(call)
          ? _PiTool.decode(call['id'], call['name'], call['arguments'])
          : null,
    );
  }
}

class _PiTool {
  const _PiTool({this.id, this.name, this.command, this.path});
  final String? id;
  final String? name;
  final String? command;
  final String? path;

  static _PiTool decode(Object? id, Object? name, Object? args) {
    final toolName = _text(name);
    final input = args is Map && !_private(args)
        ? args
        : const <String, Object?>{};
    return _PiTool(
      id: _text(id),
      name: toolName,
      command: toolName == 'bash' ? _text(input['command']) : null,
      path: const <String>{'write', 'edit'}.contains(toolName)
          ? _text(input['path'])
          : null,
    );
  }

  _PiTool merge(_PiTool? previous) => _PiTool(
    id: id,
    name: name ?? previous?.name,
    command: command ?? previous?.command,
    path: path ?? previous?.path,
  );
}

class _PiToolOutcome {
  const _PiToolOutcome({
    required this.status,
    required this.durationMs,
    required this.files,
    required this.plan,
  });

  final AgentEventStatus status;
  final int? durationMs;
  final List<AgentFileChange> files;
  final List<AgentPlanStep> plan;
}

class PiRpcCommandException implements Exception {
  const PiRpcCommandException(this.command);
  final String command;
  @override
  String toString() => 'Pi rejected RPC command $command.';
}

class PiHistorySnapshotLimitException implements Exception {
  const PiHistorySnapshotLimitException(this.limit);
  final int limit;
  @override
  String toString() => 'Pi protocol snapshot exceeds its $limit-item bound.';
}

class PiMessageIdentityException implements Exception {
  const PiMessageIdentityException();
  @override
  String toString() =>
      'Pi returned messages with an ambiguous timestamp/role identity.';
}

class PiUnsupportedExtensionUiException implements Exception {
  const PiUnsupportedExtensionUiException();
  @override
  String toString() =>
      'This Pi extension requested an unsupported interactive dialog.';
}

class _PiHeader {
  const _PiHeader(this.id, this.cwd);
  final String id;
  final String cwd;
}

/// 按 [paths] 的顺序读每个会话的头。读盘和解析都在后台 isolate。
Future<List<_PiHeader?>> _headers(List<String> paths) =>
    Isolate.run(() async => [for (final path in paths) await _header(path)]);

Future<_PiHeader?> _header(String path) async {
  try {
    final lines = await readJsonlHead(path);
    if (lines.isEmpty) return null;
    final raw = jsonDecode(lines.first);
    if (raw is! Map || raw['type'] != 'session') return null;
    final id = _text(raw['id']);
    final cwd = _text(raw['cwd']);
    if (id == null || id.isEmpty || cwd == null || cwd.isEmpty) return null;
    return _PiHeader(id, cwd);
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}

void _requireSwitch(Map data, String command) {
  if (data['cancelled'] is! bool) {
    throw FormatException('Pi $command omitted its cancellation result.');
  }
  if (data['cancelled'] == true) throw StateError('Pi canceled $command.');
}

void _requireBinding(
  PiRpcState state,
  AgentSessionIdentity identity,
  String? file,
) {
  if (state.sessionId != identity.sessionId ||
      (file != null && !_samePath(state.sessionFile ?? '', file))) {
    throw StateError('Pi RPC no longer refers to the exact requested session.');
  }
}

String _eventAnchor(ProtocolEvent event) =>
    sha256.convert(utf8.encode(event.conversationEvent.id)).toString();

String _encodeCursor(String kind, String scope, String anchor) =>
    jsonEncode(<String>[kind, scope, anchor]);

String _decodeCursor(String value, String kind, String scope) {
  try {
    if (value.length > 16384) throw const FormatException();
    final raw = jsonDecode(value);
    if (raw is! List ||
        raw.length != 3 ||
        raw[0] != kind ||
        raw[1] != scope ||
        raw[2] is! String) {
      throw const FormatException();
    }
    return raw[2] as String;
  } on FormatException {
    throw const FormatException('Invalid or cross-session Pi cursor.');
  }
}

String? _text(Object? value) => value is String ? value : null;
int? _count(Object? value) => value is int && value >= 0 ? value : null;

DateTime? _time(Object? value) {
  if (value is! int || value.abs() > 8640000000000000) return null;
  return DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);
}

bool _private(Map value) =>
    value.containsKey('encrypted_content') ||
    value.containsKey('encryptedContent');

String _toolResultContent(Object? result) {
  if (result is! Map || _private(result)) return '';
  // ToolResult.content is a sequence of content blocks. Do not recursively
  // expose an unknown extension block's own `content` field.
  return _content(result['content']);
}

String _content(Object? value) {
  if (value is String) return value;
  if (value is List)
    return value.map(_content).where((text) => text.isNotEmpty).join('\n');
  if (value is! Map || _private(value) || value['type'] != 'text') return '';
  return _text(value['text']) ?? '';
}

AgentEventKind _roleKind(String role) => switch (role) {
  'user' => AgentEventKind.user,
  'assistant' => AgentEventKind.assistant,
  'system' => AgentEventKind.system,
  _ => AgentEventKind.unknown,
};

String? _diff(Object? details) => details is Map && !_private(details)
    ? _text(details['patch']) ?? _text(details['diff'])
    : null;

List<AgentFileChange> _files(Object? details) {
  if (details is! Map || _private(details) || details['files'] is! List)
    return const <AgentFileChange>[];
  return List<AgentFileChange>.unmodifiable(<AgentFileChange>[
    for (final file in details['files'] as List)
      if (file is Map && !_private(file) && file['path'] is String)
        AgentFileChange(
          path: file['path'] as String,
          additions: _count(file['additions']),
          deletions: _count(file['deletions']),
          diff: _text(file['diff']),
        ),
  ]);
}

List<AgentPlanStep> _plan(Object? details) {
  if (details is! Map || _private(details) || details['plan'] is! List)
    return const <AgentPlanStep>[];
  return List<AgentPlanStep>.unmodifiable(<AgentPlanStep>[
    for (final step in details['plan'] as List)
      if (step is Map && !_private(step) && step['text'] is String)
        AgentPlanStep(
          text: step['text'] as String,
          status: switch (step['status']) {
            'queued' => AgentEventStatus.queued,
            'running' => AgentEventStatus.running,
            'completed' => AgentEventStatus.completed,
            'error' => AgentEventStatus.error,
            'cancelled' => AgentEventStatus.cancelled,
            _ => AgentEventStatus.unknown,
          },
        ),
  ]);
}

bool _absolutePath(String value) => p.isAbsolute(value);
bool _samePath(String left, String right) =>
    left.isNotEmpty &&
    right.isNotEmpty &&
    p.equals(p.normalize(left), p.normalize(right));
