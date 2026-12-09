/// ACP v1 over a verified CLI launch vector. Optional methods are negotiated
/// independently on every child; executable discovery alone never enables ACP.
/// Schema pin: agentclientprotocol/agent-client-protocol commit
/// c2e6d27765cd1636d6ded46bf51197271621a915, schema/v1/schema.json.
library;

import 'dart:async';
import 'dart:convert';

import 'package:qfli_studio_core/agent_ui/models/agent_conversation_event.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_session_identity.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_catalog.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_resolver.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_spec.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/protocol/protocol_types.dart';

const String _acpProtocolSource = 'acp-v1';

/// Only identity/ownership metadata; never credentials or executable auth data.
class AcpAuthMethodInfo {
  const AcpAuthMethodInfo({
    required this.id,
    required this.name,
    this.type = 'agent',
  });
  final String id;
  final String name;
  final String type;
}

class AcpProtocolAdapter
    implements AgentProtocolAdapter, GlobalProtocolSessionListingAdapter {
  AcpProtocolAdapter({
    required CliToolResolver resolver,
    required ProtocolTransportFactory transportFactory,
    required this.providerId,
    required List<String> launchArguments,
    this.hostId = 'local',
    this.workingDirectory = '.',
    this.authenticationMethodId,
    String? Function()? overridePath,
    Duration initializeTimeout = const Duration(seconds: 20),
    this.maxHistoryEvents = 4000,
  }) : _resolver = resolver,
       _transportFactory = transportFactory,
       launchArguments = List<String>.unmodifiable(launchArguments),
       _overridePath = overridePath,
       _initializeTimeout = initializeTimeout {
    _cliIdForProvider(providerId);
    if (launchArguments.isEmpty || launchArguments.any((arg) => arg.isEmpty)) {
      throw ArgumentError.value(launchArguments, 'launchArguments');
    }
    if (maxHistoryEvents < 1)
      throw RangeError.value(maxHistoryEvents, 'maxHistoryEvents');
  }

  final CliToolResolver _resolver;
  final ProtocolTransportFactory _transportFactory;
  final String? Function()? _overridePath;
  final Duration _initializeTimeout;
  final String hostId;
  final String workingDirectory;
  final String? authenticationMethodId;
  final int maxHistoryEvents;
  final List<String> launchArguments;
  @override
  final String providerId;
  final Set<_AcpProtocolSession> _sessions = <_AcpProtocolSession>{};
  ProtocolCapabilities _capabilities = const ProtocolCapabilities(
    values: <ProtocolCapability>{},
  );
  List<AcpAuthMethodInfo> _authMethods = const <AcpAuthMethodInfo>[];
  bool _initialized = false;
  bool _disposed = false;
  int _nextPeer = 0;

  @override
  ProtocolCapabilities get capabilities => _capabilities;
  List<AcpAuthMethodInfo> get authMethods => _authMethods;

  @override
  Future<ProtocolCapabilities> initialize() async {
    _ensureUsable();
    final peer = await _startPeer(cwd: workingDirectory);
    try {
      _ensureUsable();
      _capabilities = peer.capabilities;
      _authMethods = peer.authMethods;
      _initialized = true;
      return _capabilities;
    } finally {
      await peer.release();
    }
  }

  Future<_AcpProtocolSession> _startPeer({
    required String cwd,
    AgentSessionIdentity? identity,
  }) async {
    _ensureUsable();
    final invocation = await _resolver.resolveInvocation(
      cliToolSpecFor(_cliIdForProvider(providerId))!,
      arguments: launchArguments,
      workingDirectory: cwd,
      overridePath: _overridePath?.call(),
    );
    _ensureUsable();
    if (!invocation.canLaunch)
      throw StateError('ACP protocol launch is unsupported.');
    final transport = await _transportFactory.start(invocation: invocation);
    if (_disposed) {
      await transport.close();
      _ensureUsable();
    }
    final peer = _AcpProtocolSession(
      transport: transport,
      identity: identity ?? _identity('acp-unbound-${++_nextPeer}'),
      cwd: cwd,
      timeout: _initializeTimeout,
      maxHistoryEvents: maxHistoryEvents,
      onRelease: _sessions.remove,
    );
    _sessions.add(peer);
    try {
      await peer.initializeAgent();
      _ensureUsable();
      final method = authenticationMethodId;
      if (method != null) await peer.authenticate(method);
      _ensureUsable();
      return peer;
    } catch (_) {
      await peer.release();
      rethrow;
    }
  }

  @override
  Future<ProtocolSessionPage> listSessions({
    required String cwd,
    String? cursor,
    int limit = 80,
  }) => listGlobalSessions(
    workingDirectory: cwd,
    cwd: cwd,
    cursor: cursor,
    limit: limit,
  );

  @override
  Future<ProtocolSessionPage> listGlobalSessions({
    required String workingDirectory,
    String? cwd,
    String? cursor,
    int limit = 80,
  }) async {
    _ensureInitialized();
    if (workingDirectory.trim().isEmpty) {
      throw ArgumentError.value(workingDirectory, 'workingDirectory');
    }
    if (cwd != null && cwd.trim().isEmpty) {
      throw ArgumentError.value(cwd, 'cwd');
    }
    ProtocolHistoryPage.validateLimit(limit);
    if (!_capabilities.supports(ProtocolCapability.listSessions)) {
      throw const ProtocolCapabilityException(ProtocolCapability.listSessions);
    }
    final peer = await _startPeer(cwd: workingDirectory);
    try {
      // A new child may advertise fewer methods than the bootstrap child.
      if (!peer.capabilities.supports(ProtocolCapability.listSessions)) {
        throw const ProtocolCapabilityException(
          ProtocolCapability.listSessions,
        );
      }
      // The pinned ACP v1 ListSessionsRequest makes cwd an optional absolute
      // directory filter, independent of the child process working directory.
      final response = _asMap(
        await peer.request('session/list', <String, Object?>{
          if (cwd != null) 'cwd': cwd,
          if (cursor != null) 'cursor': cursor,
        }),
      );
      final raw = response?['sessions'];
      if (raw is! List)
        throw const FormatException('ACP list has no sessions array.');
      // ACP v1 has no page-size request parameter. Never invent one or silently
      // discard a server page. Caller can retry with a larger bounded limit.
      if (raw.length > limit)
        throw AcpSessionPageLimitException(limit, raw.length);
      final sessions = <ProtocolSessionRef>[];
      for (final value in raw) {
        final item = _asMap(value);
        final id = _string(item?['sessionId']);
        final sessionCwd = _string(item?['cwd']);
        if (id == null || sessionCwd == null) {
          throw const FormatException('ACP list contains an invalid session.');
        }
        sessions.add(
          ProtocolSessionRef(
            providerId: providerId,
            sessionId: id,
            cwd: sessionCwd,
            title: _string(item?['title']) ?? id,
            identity: _identity(id),
            updatedAt: _timestamp(item?['updatedAt']),
          ),
        );
      }
      final next = _string(response?['nextCursor']);
      return ProtocolSessionPage(
        sessions: List<ProtocolSessionRef>.unmodifiable(sessions),
        nextCursor: next,
        hasMore: next != null,
      );
    } finally {
      await peer.release();
    }
  }

  @override
  Future<ProtocolSession> openSession(ProtocolSessionRef session) =>
      _openSession(session, preferLoad: true);
  @override
  Future<ProtocolSession> resumeSession(ProtocolSessionRef session) =>
      _openSession(session, preferLoad: false);

  Future<ProtocolSession> _openSession(
    ProtocolSessionRef session, {
    required bool preferLoad,
  }) async {
    _ensureInitialized();
    if (session.providerId != providerId ||
        session.identity.providerId != providerId ||
        session.identity.hostId != hostId ||
        session.identity.sessionId != session.sessionId ||
        session.identity.sourceKind != _acpProtocolSource ||
        session.identity.sourceRef != null ||
        session.sourceRef != null ||
        session.sessionId.isEmpty ||
        session.cwd.trim().isEmpty) {
      throw ArgumentError(
        'ACP session reference does not match this provider.',
      );
    }
    if (!_capabilities.supports(ProtocolCapability.resumeSession)) {
      throw const ProtocolCapabilityException(ProtocolCapability.resumeSession);
    }
    final peer = await _startPeer(cwd: session.cwd, identity: session.identity);
    try {
      if (peer.canLoad && (preferLoad || !peer.canResume)) {
        await peer.loadSession();
      } else if (peer.canResume) {
        await peer.resumeSession();
      } else {
        throw const ProtocolCapabilityException(
          ProtocolCapability.resumeSession,
        );
      }
      return peer;
    } catch (_) {
      await peer.release();
      rethrow;
    }
  }

  @override
  Future<ProtocolSession> createSession({
    required String cwd,
    String? title,
    List<String> arguments = const <String>[],
  }) async {
    _ensureInitialized();
    if (arguments.isNotEmpty)
      throw ArgumentError('ACP launch arguments are adapter-owned.');
    if (cwd.trim().isEmpty) throw ArgumentError.value(cwd, 'cwd');
    final peer = await _startPeer(cwd: cwd);
    try {
      await peer.createSession();
      return peer;
    } catch (_) {
      await peer.release();
      rethrow;
    }
  }

  AgentSessionIdentity _identity(String id) => AgentSessionIdentity(
    hostId: hostId,
    providerId: providerId,
    sessionId: id,
    sourceKind: _acpProtocolSource,
  );
  void _ensureUsable() {
    if (_disposed) throw StateError('ACP adapter is disposed.');
  }

  void _ensureInitialized() {
    _ensureUsable();
    if (!_initialized) throw StateError('ACP initialize must complete first.');
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final session in _sessions.toList(growable: false)) {
      await session.release();
    }
    _authMethods = const <AcpAuthMethodInfo>[];
    _capabilities = const ProtocolCapabilities(values: <ProtocolCapability>{});
  }
}

class _AcpProtocolSession implements ProtocolSession {
  _AcpProtocolSession({
    required ProtocolTransport transport,
    required AgentSessionIdentity identity,
    required this.cwd,
    required this.timeout,
    required this.maxHistoryEvents,
    required this.onRelease,
  }) : _transport = transport,
       _identity = identity,
       _gate = ProtocolRequestDecisionGate(
         requestIds: _requestIdsFor(transport),
       ) {
    _subscription = transport.messages.listen(
      _onMessage,
      onError: _onError,
      onDone: _onDone,
      cancelOnError: false,
    );
  }

  final ProtocolTransport _transport;
  AgentSessionIdentity _identity;
  @override
  AgentSessionIdentity get identity => _identity;
  final String cwd;
  final Duration timeout;
  final int maxHistoryEvents;
  final void Function(_AcpProtocolSession) onRelease;
  final ProtocolRequestDecisionGate _gate;
  final StreamController<ProtocolEvent> _events =
      StreamController<ProtocolEvent>.broadcast(sync: true);
  final List<ProtocolEvent> _history = <ProtocolEvent>[];
  final Map<String, int> _eventIndices = <String, int>{};
  final Map<String, AgentConversationEvent> _tools =
      <String, AgentConversationEvent>{};
  final Map<String, String> _commands = <String, String>{};
  final Map<String, StringBuffer> _texts = <String, StringBuffer>{};
  List<AcpAuthMethodInfo> authMethods = const <AcpAuthMethodInfo>[];
  StreamSubscription<Object?>? _subscription;
  bool canLoad = false;
  bool canResume = false;
  bool _canList = false;
  bool _initialized = false;
  bool _bound = false;
  bool _historyAvailable = false;
  bool _overflowed = false;
  bool _released = false;
  bool _ended = false;
  int _sequence = 0;
  String? _anonymousMessage;
  String? _anonymousKind;
  final Set<Completer<void>> _pendingOperations = <Completer<void>>{};
  Future<void>? _releaseFuture;

  bool get _active => !_released && !_ended;

  static RpcRequestIdMap? _requestIdsFor(ProtocolTransport transport) =>
      transport is ProtocolTransportRequestIds
      ? (transport as ProtocolTransportRequestIds).requestIds
      : null;

  @override
  ProtocolCapabilities get capabilities => ProtocolCapabilities(
    values: <ProtocolCapability>{
      if (_active && _initialized) ...<ProtocolCapability>{
        // These methods are mandatory ACP v1 baseline methods, not optional
        // booleans named cancel/requestPermission in agentCapabilities.
        ProtocolCapability.createSession, ProtocolCapability.sendPrompt,
        ProtocolCapability.interrupt, ProtocolCapability.respondToPermission,
        if (_canList) ProtocolCapability.listSessions,
        if (canLoad || canResume) ProtocolCapability.resumeSession,
      },
    },
    permissionKinds: _active && _initialized
        ? const <String>{'session/request_permission'}
        : const <String>{},
  );
  @override
  Stream<ProtocolEvent> get events => _events.stream;

  Future<Object?> request(String method, Map<String, Object?> params) =>
      _raceTermination(
        () => _transport.request(method, params: params).timeout(timeout),
      );

  /// A turn keeps the reply pending for exactly as long as the peer does. The
  /// outer termination race still ends it on close, failure or release.
  /// A transport without the explicit turn capability fails here; it never
  /// silently falls back to the short request bound for a live turn.
  Future<Object?> _turnRequest(String method, Map<String, Object?> params) {
    final transport = _transport;
    if (transport is! ProtocolTurnRequestTransport) {
      return Future<Object?>.error(
        UnsupportedError(
          'This transport cannot carry a long-lived protocol turn.',
        ),
      );
    }
    return _raceTermination(
      () => (transport as ProtocolTurnRequestTransport).requestTurn(
        method,
        params: params,
      ),
    );
  }

  Future<void> _send(Object value) =>
      _raceTermination(() => _transport.send(value));

  Future<T> _raceTermination<T>(Future<T> Function() start) {
    _ensureActive();
    final terminated = Completer<void>();
    _pendingOperations.add(terminated);
    final sessionEnd = terminated.future.then<T>((_) {
      throw StateError('ACP session is no longer active.');
    });
    final operation = Future<T>.sync(start);
    return Future.any<T>(<Future<T>>[
      operation,
      sessionEnd,
    ]).whenComplete(() => _pendingOperations.remove(terminated));
  }

  Future<void> initializeAgent() async {
    final result = _asMap(
      await request('initialize', <String, Object?>{
        'protocolVersion': 1,
        'clientCapabilities': const <String, Object?>{},
        'clientInfo': const <String, Object?>{
          'name': 'qfli-studio-core',
          'version': '1.0.0',
        },
      }),
    );
    if (result == null || result['protocolVersion'] != 1) {
      throw const FormatException(
        'ACP peer did not negotiate protocol version 1.',
      );
    }
    final agent = _asMap(result['agentCapabilities']);
    final sessions = _asMap(agent?['sessionCapabilities']);
    canLoad = agent?['loadSession'] == true;
    canResume = sessions?['resume'] is Map;
    _canList = sessions?['list'] is Map;
    final rawAuth = result['authMethods'];
    authMethods = List<AcpAuthMethodInfo>.unmodifiable(<AcpAuthMethodInfo>[
      if (rawAuth is List)
        for (final item in rawAuth)
          if (_asMap(item) case final Map<String, Object?> method)
            if (_string(method['id']) != null &&
                _string(method['name']) != null)
              AcpAuthMethodInfo(
                id: method['id']! as String,
                name: method['name']! as String,
                type: _string(method['type']) ?? 'agent',
              ),
    ]);
    _initialized = true;
  }

  Future<void> authenticate(String methodId) async {
    final matches = authMethods
        .where((method) => method.id == methodId)
        .toList();
    if (matches.length != 1 || matches.single.type != 'agent') {
      throw UnsupportedError('ACP authentication method is not agent-owned.');
    }
    await request('authenticate', <String, Object?>{'methodId': methodId});
  }

  Future<void> createSession() async {
    final result = _asMap(
      await request('session/new', <String, Object?>{
        'cwd': cwd,
        'mcpServers': const <Object?>[],
      }),
    );
    final id = _string(result?['sessionId']);
    if (id == null)
      throw const FormatException('ACP new session has no session ID.');
    _identity = AgentSessionIdentity(
      hostId: identity.hostId,
      providerId: identity.providerId,
      sessionId: id,
      sourceKind: _acpProtocolSource,
    );
    _bound = true;
    _historyAvailable = true; // A newly created session starts empty.
  }

  Future<void> loadSession() async {
    if (!canLoad)
      throw const ProtocolCapabilityException(ProtocolCapability.resumeSession);
    _bound = true;
    await request('session/load', <String, Object?>{
      'sessionId': identity.sessionId,
      'cwd': cwd,
      'mcpServers': const <Object?>[],
    });
    _historyAvailable = true;
  }

  Future<void> resumeSession() async {
    if (!canResume)
      throw const ProtocolCapabilityException(ProtocolCapability.resumeSession);
    _bound = true;
    await request('session/resume', <String, Object?>{
      'sessionId': identity.sessionId,
      'cwd': cwd,
      'mcpServers': const <Object?>[],
    });
    // ACP resume deliberately does not replay previous messages.
  }

  @override
  Future<ProtocolHistoryPage> readRecentHistory({
    int limit = 80,
    String? beforeCursor,
  }) async {
    _ensureActive();
    ProtocolHistoryPage.validateLimit(limit);
    if (!_historyAvailable)
      throw UnsupportedError('ACP history requires session/load replay.');
    if (_overflowed) throw ProtocolReplayOverflowException(maxHistoryEvents);
    var end = _history.length;
    if (beforeCursor != null) {
      final cursor = jsonDecode(beforeCursor);
      if (cursor is! Map ||
          cursor['identity'] != identity.key ||
          cursor['offset'] is! int ||
          (cursor['offset'] as int) < 0 ||
          (cursor['offset'] as int) > end) {
        throw const FormatException(
          'ACP history cursor does not match this session.',
        );
      }
      end = cursor['offset'] as int;
    }
    final start = (end - limit).clamp(0, end).toInt();
    return ProtocolHistoryPage(
      events: List<ProtocolEvent>.unmodifiable(_history.sublist(start, end)),
      beforeCursor: start == 0
          ? null
          : jsonEncode(<String, Object?>{
              'identity': identity.key,
              'offset': start,
            }),
      hasEarlier: start > 0,
    );
  }

  @override
  Future<void> sendPrompt(String text) async {
    _ensureBound();
    if (text.trim().isEmpty) throw ArgumentError.value(text, 'text');
    _anonymousMessage = null;
    await _turnRequest('session/prompt', <String, Object?>{
      'sessionId': identity.sessionId,
      'prompt': <Object?>[
        <String, Object?>{'type': 'text', 'text': text},
      ],
    });
  }

  @override
  Future<void> interrupt() async {
    _ensureBound();
    await _send(<String, Object?>{
      'jsonrpc': '2.0',
      'method': 'session/cancel',
      'params': <String, Object?>{'sessionId': identity.sessionId},
    });
  }

  @override
  Future<void> respond(ProtocolPermissionDecision decision) async {
    _ensureBound();
    final wireId = _gate.consume(
      uiRequestId: decision.requestId,
      activeSession: identity,
      decision: decision.decision,
    );
    if (wireId == null) return;
    await _send(<String, Object?>{
      'jsonrpc': '2.0',
      'id': wireId.toJsonValue(),
      'result': <String, Object?>{
        'outcome': <String, Object?>{
          'outcome': 'selected',
          'optionId': decision.decision,
        },
      },
    });
  }

  void _onMessage(Object? value) {
    if (!_active || !_bound) return;
    final frame = _asMap(value);
    final params = _asMap(frame?['params']);
    if (frame == null ||
        params == null ||
        frame['jsonrpc'] != '2.0' ||
        params['sessionId'] != identity.sessionId)
      return;
    try {
      if (frame['method'] == 'session/request_permission') {
        _permission(frame, params);
      } else if (frame['method'] == 'session/update') {
        final update = _asMap(params['update']);
        if (update == null) return;
        final event = _decodeUpdate(update);
        if (event != null) _publish(event);
      }
      // No elicitation, filesystem, terminal or other extension was advertised.
    } on Object catch (_, stack) {
      _onError(StateError('Invalid ACP protocol record.'), stack);
    }
  }

  void _permission(Map<String, Object?> frame, Map<String, Object?> params) {
    final id = RpcRequestId.tryParse(frame['id']);
    final tool = _asMap(params['toolCall']);
    final callId = _string(tool?['toolCallId']);
    final raw = params['options'];
    if (id == null || callId == null || raw is! List) return;
    final options = <String>[];
    for (final value in raw) {
      final option = _asMap(value);
      final optionId = _string(option?['optionId']);
      if (optionId != null &&
          option?['name'] is String &&
          const <String>{
            'allow_once',
            'allow_always',
            'reject_once',
            'reject_always',
          }.contains(option?['kind'])) {
        options.add(optionId);
      }
    }
    if (options.isEmpty) return;
    final uiId = _gate.register(
      wireId: id,
      session: identity,
      advertisedDecisions: options,
    );
    final event = AgentConversationEvent(
      id: 'acp-${identity.sessionId}-permission-$uiId',
      kind: AgentEventKind.approval,
      text: _string(tool?['title']) ?? callId,
      toolCallId: callId,
      toolName: _string(tool?['name']),
      detailsAvailable: true,
    );
    _publish(
      ProtocolEvent(
        conversationEvent: event,
        transcriptEvent: TranscriptEvent(
          id: event.id,
          role: TranscriptRole.system,
          text: event.text,
          requestId: uiId,
          options: options,
          conversationEvent: event,
        ),
        permissionRequest: ProtocolPermissionRequest(
          requestId: uiId,
          kind: 'session/request_permission',
          displaySummary: event.text,
          decisions: options,
        ),
      ),
    );
  }

  ProtocolEvent? _decodeUpdate(Map<String, Object?> update) {
    final type = update['sessionUpdate'];
    final at = _timestamp(update['timestamp']);
    if (type == 'user_message_chunk' || type == 'agent_message_chunk') {
      final content = _asMap(update['content']);
      final text = content?['text'];
      if (content?['type'] != 'text' || text is! String) return null;
      var messageId = _string(update['messageId']);
      if (messageId == null) {
        if (_anonymousMessage == null || _anonymousKind != type) {
          _anonymousMessage = 'message-${++_sequence}';
          _anonymousKind = type as String;
        }
        messageId = _anonymousMessage!;
      }
      final key = '$type:$messageId';
      final buffer = _texts.putIfAbsent(key, StringBuffer.new)..write(text);
      if (buffer.length > 1024 * 1024)
        throw const ProtocolFrameTooLargeException(1024 * 1024);
      return _project(
        AgentConversationEvent(
          id: 'acp-${identity.sessionId}-$key',
          kind: type == 'user_message_chunk'
              ? AgentEventKind.user
              : AgentEventKind.assistant,
          text: buffer.toString(),
          at: at,
          status: AgentEventStatus.running,
        ),
      );
    }
    if (type == 'tool_call' || type == 'tool_call_update') {
      _anonymousMessage = null;
      final callId = _string(update['toolCallId']);
      if (callId == null) return null;
      final prior = _tools[callId];
      final files = <AgentFileChange>[];
      final locations = update['locations'];
      if (locations is List) {
        for (final value in locations) {
          final path = _string(_asMap(value)?['path']);
          if (path != null) files.add(AgentFileChange(path: path));
        }
      }
      final content = update['content'];
      final text = <String>[];
      if (content is List) {
        for (final value in content) {
          final block = _asMap(value);
          if (block?['type'] == 'content') {
            final inner = _asMap(block?['content']);
            if (inner?['type'] == 'text' && inner?['text'] is String)
              text.add(inner!['text']! as String);
          } else if (block?['type'] == 'diff') {
            final path = _string(block?['path']);
            final newText = block?['newText'];
            final oldText = block?['oldText'];
            if (path != null &&
                newText is String &&
                (oldText == null || oldText is String)) {
              final diff = '--- $path\n${oldText ?? ''}\n+++ $path\n$newText';
              files.removeWhere((file) => file.path == path);
              files.add(AgentFileChange(path: path, diff: diff));
              // ACP old/new snapshots supply no line-addition/deletion counts.
            }
          }
        }
      }
      final command =
          _string(_asMap(update['rawInput'])?['command']) ?? _commands[callId];
      if (command != null) _commands[callId] = command;
      final status = update['status'] == null
          ? prior?.status ?? AgentEventStatus.unknown
          : _status(update['status']);
      final summary =
          _string(update['title']) ??
          prior?.summary ??
          _string(update['name']) ??
          'Tool call';
      final event = AgentConversationEvent(
        id: 'acp-${identity.sessionId}-tool-$callId',
        kind: text.isNotEmpty
            ? AgentEventKind.toolResult
            : prior?.kind ?? AgentEventKind.toolCall,
        text: text.isNotEmpty
            ? text.join('\n')
            : prior?.text ?? command ?? summary,
        summary: summary,
        at: at ?? prior?.at,
        status: status,
        toolCallId: callId,
        toolName: _string(update['name']) ?? prior?.toolName,
        files: files.isNotEmpty
            ? List<AgentFileChange>.unmodifiable(files)
            : prior?.files ?? const <AgentFileChange>[],
        detailsAvailable: true,
      );
      _tools[callId] = event;
      return _project(event, command: command);
    }
    if (type == 'plan') {
      final raw = update['entries'];
      if (raw is! List) return null;
      final steps = <AgentPlanStep>[];
      for (final value in raw) {
        final entry = _asMap(value);
        final text = _string(entry?['content']);
        if (text != null)
          steps.add(
            AgentPlanStep(
              text: text,
              status: _status(entry?['status']),
              rawStatus: _string(entry?['status']),
            ),
          );
      }
      return _project(
        AgentConversationEvent(
          id: 'acp-${identity.sessionId}-plan',
          kind: AgentEventKind.plan,
          plan: List<AgentPlanStep>.unmodifiable(steps),
          at: at,
          detailsAvailable: true,
        ),
      );
    }
    // Raw thought chunks/signatures and unknown private content are not summaries.
    return null;
  }

  ProtocolEvent _project(AgentConversationEvent event, {String? command}) =>
      ProtocolEvent(
        conversationEvent: event,
        command: command,
        transcriptEvent: TranscriptEvent(
          id: event.id,
          role: switch (event.kind) {
            AgentEventKind.user => TranscriptRole.user,
            AgentEventKind.assistant => TranscriptRole.assistant,
            _ => TranscriptRole.tool,
          },
          text: event.text,
          at: event.at,
          conversationEvent: event,
        ),
      );

  void _publish(ProtocolEvent event) {
    final index = _eventIndices[event.conversationEvent.id];
    if (index != null) {
      _history[index] = event;
    } else if (_history.length < maxHistoryEvents) {
      _eventIndices[event.conversationEvent.id] = _history.length;
      _history.add(event);
    } else {
      _overflowed = true;
    }
    if (!_events.isClosed) _events.add(event);
  }

  void _onError(Object error, StackTrace stack) {
    if (!_active) return;
    _terminate();
    if (!_events.isClosed) {
      _events.addError(StateError('ACP JSON-RPC transport failed.'), stack);
    }
  }

  void _onDone() => _terminate();

  void _terminate() {
    if (_ended) return;
    _ended = true;
    _gate.clear();
    for (final pending in _pendingOperations.toList(growable: false)) {
      if (!pending.isCompleted) pending.complete();
    }
    _pendingOperations.clear();
  }

  void _ensureActive() {
    if (_released || _ended)
      throw StateError('ACP session is no longer active.');
  }

  void _ensureBound() {
    _ensureActive();
    if (!_bound) throw StateError('ACP session has no provider binding.');
  }

  @override
  Future<void> release() {
    if (_releaseFuture != null) return _releaseFuture!;
    _released = true;
    _terminate();
    return _releaseFuture = _release();
  }

  Future<void> _release() async {
    _gate.clear();
    await _subscription?.cancel();
    try {
      await _transport.close();
    } finally {
      if (!_events.isClosed) await _events.close();
      _history.clear();
      _eventIndices.clear();
      _texts.clear();
      _tools.clear();
      _commands.clear();
      onRelease(this);
    }
  }
}

class AcpSessionPageLimitException implements Exception {
  const AcpSessionPageLimitException(this.limit, this.received);
  final int limit;
  final int received;
  @override
  String toString() =>
      'ACP session page contains $received records; requested bound is $limit.';
}

CliToolId _cliIdForProvider(String providerId) {
  final id = CliToolId.fromId(providerId);
  if (id == null) throw ArgumentError.value(providerId, 'providerId');
  return id;
}

Map<String, Object?>? _asMap(Object? value) {
  if (value is! Map) return null;
  return <String, Object?>{
    for (final entry in value.entries)
      if (entry.key is String) entry.key as String: entry.value,
  };
}

String? _string(Object? value) =>
    value is String && value.isNotEmpty ? value : null;
DateTime? _timestamp(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;
AgentEventStatus _status(Object? value) => switch (value) {
  'pending' => AgentEventStatus.queued,
  'in_progress' => AgentEventStatus.running,
  'completed' => AgentEventStatus.completed,
  'failed' => AgentEventStatus.error,
  _ => AgentEventStatus.unknown,
};
