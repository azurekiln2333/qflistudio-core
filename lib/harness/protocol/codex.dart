/// Codex app-server JSON-RPC adapter pinned to OpenAI's immutable schema source.
/// Source: openai/codex@fcff6f6317b59220fa4a928b10c8f75cc706960d
/// (rust-v0.173.0), verified through the official commits API, not expanded from
/// an abbreviated SHA. The official rust-v0.173.0 annotated tag object
/// 1920a2494b8717bb64337a9b49a3fac4af586109 resolves to that exact commit.
/// Schema: codex-rs/app-server-protocol/schema/typescript,
/// including ServerRequest.ts, InitializeCapabilities.ts and v2 thread/turn types.
/// https://github.com/openai/codex/commit/fcff6f6317b59220fa4a928b10c8f75cc706960d
///
/// Starts only an app-owned `codex app-server --stdio` child. Thread and item
/// IDs remain opaque strings, and user text travels only in JSON-RPC stdin.
library;

import 'dart:async';
import 'dart:convert';

import 'package:qfli_studio_core/agent_ui/models/agent_conversation_event.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_session_identity.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_catalog.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_resolver.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_spec.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/protocol/protocol_session_pool.dart'
    show ProtocolHistoryLimitException;
import 'package:qfli_studio_core/harness/protocol/protocol_types.dart';

const String _providerId = 'codex';
const String _identitySource = 'codex-app-server';
const List<String> _appServerArguments = <String>['app-server', '--stdio'];
const int _maxBufferedEvents = 512;
const int _maxRetainedChars = 4 * 1024 * 1024;

const Set<ProtocolCapability> _capabilities = <ProtocolCapability>{
  ProtocolCapability.listSessions,
  ProtocolCapability.createSession,
  ProtocolCapability.resumeSession,
  ProtocolCapability.sendPrompt,
  ProtocolCapability.interrupt,
  ProtocolCapability.respondToPermission,
};

const Set<String> _permissionKinds = <String>{
  'item/commandExecution/requestApproval',
  'item/fileChange/requestApproval',
  'item/tool/requestUserInput',
};

/// Runs the verified Codex app-server protocol over a supervised child.
class CodexAppServerAdapter
    implements AgentProtocolAdapter, GlobalProtocolSessionListingAdapter {
  CodexAppServerAdapter({
    required CliToolResolver resolver,
    required ProtocolTransportFactory transportFactory,
    this.hostId = 'local',
    String? Function()? overridePath,
    this.clientVersion = '1.0.0',
    this.maxOutputChars = 256 * 1024,
  }) : _resolver = resolver,
       _transportFactory = transportFactory,
       _overridePath = overridePath {
    if (hostId.trim().isEmpty) throw ArgumentError.value(hostId, 'hostId');
    if (clientVersion.trim().isEmpty) {
      throw ArgumentError.value(clientVersion, 'clientVersion');
    }
    if (maxOutputChars < 1 || maxOutputChars > _maxRetainedChars) {
      throw RangeError.value(maxOutputChars, 'maxOutputChars');
    }
  }

  final CliToolResolver _resolver;
  final ProtocolTransportFactory _transportFactory;
  final String? Function()? _overridePath;
  final Set<_CodexProtocolSession> _sessions = <_CodexProtocolSession>{};
  bool _disposed = false;
  bool _initialized = false;

  final String hostId;
  final String clientVersion;
  final int maxOutputChars;

  @override
  String get providerId => _providerId;

  @override
  ProtocolCapabilities get capabilities => const ProtocolCapabilities(
    values: _capabilities,
    permissionKinds: _permissionKinds,
  );

  /// Checks discovery without starting an app-server process.
  @override
  Future<ProtocolCapabilities> initialize() async {
    _ensureUsable();
    final result = await _resolver.resolve(
      cliToolSpecFor(CliToolId.codex)!,
      overridePath: _overridePath?.call(),
    );
    _ensureUsable();
    if (result.resolvedPath == null || !result.hasExecutable) {
      throw StateError('Codex CLI is not available (${result.status.name}).');
    }
    _initialized = true;
    return capabilities;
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

  /// Launches in [workingDirectory] without implicitly filtering thread cwd.
  /// A null [cwd] omits the official thread/list cwd filter entirely.
  @override
  Future<ProtocolSessionPage> listGlobalSessions({
    required String workingDirectory,
    String? cwd,
    String? cursor,
    int limit = 80,
  }) async {
    _ensureUsable();
    ProtocolHistoryPage.validateLimit(limit);
    if (workingDirectory.trim().isEmpty) {
      throw ArgumentError.value(workingDirectory, 'workingDirectory');
    }
    if (cwd != null && cwd.trim().isEmpty) {
      throw ArgumentError.value(cwd, 'cwd');
    }
    await _ensureInitialized();
    final transport = await _startTransport(workingDirectory);
    try {
      _ensureUsable();
      await _initializeTransport(transport);
      _ensureUsable();
      final result = _object(
        await _request(
          transport,
          'thread/list',
          params: <String, Object?>{
            if (cwd != null) 'cwd': cwd,
            'limit': limit,
            'sortDirection': 'desc',
            if (cursor != null) 'cursor': cursor,
          },
        ),
        'thread/list result',
      );
      _ensureUsable();
      final rows = result['data'];
      if (rows is! List) {
        throw const FormatException('Codex thread/list omitted its data list.');
      }
      if (rows.length > limit) {
        throw ProtocolHistoryLimitException(limit, rows.length);
      }
      final sessions = <ProtocolSessionRef>[];
      for (final value in rows) {
        final thread = _object(value, 'thread/list row');
        final ref = _sessionRef(thread);
        if (ref != null && (cwd == null || ref.cwd == cwd)) sessions.add(ref);
      }
      final nextCursor = _optionalString(result['nextCursor']);
      return ProtocolSessionPage(
        sessions: List<ProtocolSessionRef>.unmodifiable(sessions),
        nextCursor: nextCursor,
        hasMore: nextCursor != null,
      );
    } finally {
      await _closeTransport(transport);
    }
  }

  @override
  Future<ProtocolSession> openSession(ProtocolSessionRef session) =>
      _openExact(session);

  @override
  Future<ProtocolSession> resumeSession(ProtocolSessionRef session) =>
      _openExact(session);

  Future<_CodexProtocolSession> _openExact(ProtocolSessionRef ref) async {
    _ensureUsable();
    _validateReference(ref);
    await _ensureInitialized();
    final transport = await _startTransport(ref.cwd);
    if (_disposed) {
      await _closeTransport(transport);
      _ensureUsable();
    }
    final session = _newSession(transport, ref.identity, ref.cwd);
    try {
      await session.initialize();
      _ensureUsable();
      // A read validates cwd before loading the thread. Supplying a cwd override
      // on resume could silently rebind a history row. A read alone cannot send turns.
      final read = _object(
        await _request(
          transport,
          'thread/read',
          params: <String, Object?>{
            'threadId': ref.sessionId,
            'includeTurns': false,
          },
        ),
        'thread/read result',
      );
      _ensureUsable();
      _verifyThread(
        _object(read['thread'], 'Codex thread'),
        ref.sessionId,
        ref.cwd,
      );
      final resumed = _object(
        await _request(
          transport,
          'thread/resume',
          params: <String, Object?>{
            'threadId': ref.sessionId,
            'excludeTurns': true,
          },
        ),
        'thread/resume result',
      );
      _ensureUsable();
      _verifyThread(
        _object(resumed['thread'], 'Codex resumed thread'),
        ref.sessionId,
        ref.cwd,
      );
      if (resumed['cwd'] != null && resumed['cwd'] != ref.cwd) {
        throw StateError(
          'Codex resumed thread has a different effective directory.',
        );
      }
      session.activate();
      return session;
    } on Object {
      _sessions.remove(session);
      await session.release();
      rethrow;
    }
  }

  @override
  Future<ProtocolSession> createSession({
    required String cwd,
    String? title,
    List<String> arguments = const <String>[],
  }) async {
    _ensureUsable();
    if (cwd.trim().isEmpty) throw ArgumentError.value(cwd, 'cwd');
    if (arguments.isNotEmpty) {
      throw ArgumentError(
        'Codex app-server launch arguments are adapter-owned.',
      );
    }
    await _ensureInitialized();
    final transport = await _startTransport(cwd);
    if (_disposed) {
      await _closeTransport(transport);
      _ensureUsable();
    }
    final identity = AgentSessionIdentity(
      hostId: hostId,
      providerId: providerId,
      sessionId: 'pending',
      sourceKind: _identitySource,
    );
    // Subscribe before thread/start and retain only allowlisted public fields
    // until its opaque identity is bound. Activation alone does not drain events.
    final session = _CodexProtocolSession(
      adapter: this,
      transport: transport,
      identity: identity,
      cwd: cwd,
      maxOutputChars: maxOutputChars,
      identityMayBindOnce: true,
    );
    _sessions.add(session);
    try {
      await session.initialize();
      _ensureUsable();
      final response = _object(
        await _request(
          transport,
          'thread/start',
          params: <String, Object?>{'cwd': cwd},
        ),
        'thread/start result',
      );
      _ensureUsable();
      final thread = _object(response['thread'], 'Codex started thread');
      final ref = _sessionRef(thread);
      if (ref == null ||
          ref.cwd != cwd ||
          (response['cwd'] != null && response['cwd'] != cwd)) {
        throw const FormatException(
          'Codex thread/start did not preserve its exact session directory.',
        );
      }
      session.bindIdentity(ref.identity);
      if (title != null && title.trim().isNotEmpty) {
        await _request(
          transport,
          'thread/name/set',
          params: <String, Object?>{'threadId': ref.sessionId, 'name': title},
        );
        _ensureUsable();
      }
      session.activate();
      return session;
    } on Object {
      _sessions.remove(session);
      await session.release();
      rethrow;
    }
  }

  _CodexProtocolSession _newSession(
    ProtocolTransport transport,
    AgentSessionIdentity identity,
    String cwd,
  ) {
    final session = _CodexProtocolSession(
      adapter: this,
      transport: transport,
      identity: identity,
      cwd: cwd,
      maxOutputChars: maxOutputChars,
    );
    _sessions.add(session);
    return session;
  }

  Future<ProtocolTransport> _startTransport(String cwd) async {
    _ensureUsable();
    final invocation = await _resolver.resolveInvocation(
      cliToolSpecFor(CliToolId.codex)!,
      arguments: _appServerArguments,
      workingDirectory: cwd,
      overridePath: _overridePath?.call(),
    );
    _ensureUsable();
    if (invocation.id != CliToolId.codex ||
        invocation.workingDirectory != cwd ||
        invocation.executable.isEmpty ||
        !_sameStrings(invocation.arguments, _appServerArguments) ||
        invocation.runInShell ||
        invocation.support != CliInvocationSupport.supported) {
      throw StateError(
        'Fresh Codex invocation does not support the reviewed app-server launch.',
      );
    }
    final ProtocolTransport transport;
    try {
      transport = await _transportFactory.start(invocation: invocation);
    } on Object catch (error) {
      throw StateError(
        'Codex app-server startup failed (${error.runtimeType}).',
      );
    }
    // A child returned after dispose was never registered as a session. Its
    // starter owns this one close; callers receive an error, not the child.
    if (_disposed) {
      await _closeTransport(transport);
      _ensureUsable();
    }
    return transport;
  }

  Future<void> _initializeTransport(ProtocolTransport transport) async {
    _ensureUsable();
    final result = await _request(
      transport,
      'initialize',
      params: <String, Object?>{
        'clientInfo': <String, Object?>{
          'name': 'qfli_studio_core',
          'title': 'QFLI Studio Core',
          'version': clientVersion,
        },
        'capabilities': <String, Object?>{
          'experimentalApi': true,
          'requestAttestation': false,
          'requiredHumanApproval': true,
        },
      },
    );
    _ensureUsable();
    _object(result, 'Codex initialize result');
    await _send(transport, <String, Object?>{
      'jsonrpc': '2.0',
      'method': 'initialized',
    });
    _ensureUsable();
  }

  ProtocolSessionRef? _sessionRef(Map<String, Object?> thread) {
    final id = _nonEmptyString(thread['id']);
    final cwd = _nonEmptyString(thread['cwd']);
    if (id == null || cwd == null || id.length > 4096 || cwd.length > 32768) {
      return null;
    }
    final title =
        _nonEmptyString(thread['name']) ??
        _nonEmptyString(thread['preview']) ??
        id;
    if (title.length > 256 * 1024) {
      throw StateError('Codex session title exceeded its configured bound.');
    }
    final updatedAt = _epochSeconds(thread['updatedAt']);
    final identity = AgentSessionIdentity(
      hostId: hostId,
      providerId: providerId,
      sessionId: id,
      sourceKind: _identitySource,
    );
    return ProtocolSessionRef(
      providerId: providerId,
      sessionId: id,
      cwd: cwd,
      title: title,
      identity: identity,
      updatedAt: updatedAt,
    );
  }

  void _validateReference(ProtocolSessionRef ref) {
    if (ref.providerId != providerId ||
        ref.identity.providerId != providerId ||
        ref.identity.hostId != hostId ||
        ref.identity.sessionId != ref.sessionId ||
        ref.identity.sourceKind != _identitySource ||
        ref.sourceRef != null ||
        ref.identity.sourceRef != null ||
        ref.sessionId.trim().isEmpty ||
        ref.sessionId.length > 4096 ||
        ref.cwd.trim().isEmpty ||
        ref.cwd.length > 32768) {
      throw ArgumentError(
        'Codex session reference does not match this adapter.',
      );
    }
  }

  void _verifyThread(
    Map<String, Object?> thread,
    String expectedId,
    String expectedCwd,
  ) {
    if (thread['id'] != expectedId || thread['cwd'] != expectedCwd) {
      throw StateError('Codex returned a different thread than requested.');
    }
  }

  Future<void> _ensureInitialized() async {
    _ensureUsable();
    if (!_initialized) await initialize();
    _ensureUsable();
  }

  void _sessionReleased(_CodexProtocolSession session) =>
      _sessions.remove(session);

  void _ensureUsable() {
    if (_disposed) throw StateError('Codex protocol adapter is disposed.');
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _initialized = false;
    try {
      // Start every owned release and wait for all of them even if one fails.
      // Report the failure only after the remaining children were attempted.
      await Future.wait<void>(
        _sessions.toList(growable: false).map((session) => session.release()),
        eagerError: false,
      );
    } finally {
      _sessions.clear();
    }
  }
}

class _CodexProtocolSession implements ProtocolSession {
  _CodexProtocolSession({
    required CodexAppServerAdapter adapter,
    required ProtocolTransport transport,
    required this.identity,
    required this.cwd,
    required this.maxOutputChars,
    this.identityMayBindOnce = false,
  }) : _adapter = adapter,
       _transport = transport,
       _requestIds = transport is ProtocolTransportRequestIds
           ? (transport as ProtocolTransportRequestIds).requestIds
           : InMemoryRpcRequestIdMap() {
    _decisionGate = ProtocolRequestDecisionGate(requestIds: _requestIds);
    _events = StreamController<ProtocolEvent>.broadcast(
      sync: true,
      onListen: () => scheduleMicrotask(_flushLiveEvents),
    );
    _subscription = _transport.messages.listen(
      _onMessage,
      onError: _onTransportError,
      onDone: _onTransportDone,
      cancelOnError: false,
    );
  }

  final CodexAppServerAdapter _adapter;
  final ProtocolTransport _transport;
  final String cwd;
  final int maxOutputChars;
  final bool identityMayBindOnce;
  final RpcRequestIdMap _requestIds;
  late final StreamController<ProtocolEvent> _events;
  final List<ProtocolEvent> _pendingLiveEvents = <ProtocolEvent>[];
  final List<Map<String, Object?>> _pendingIdentityMessages =
      <Map<String, Object?>>[];
  Object? _pendingError;
  bool _closeWhenDrained = false;
  int _pendingIdentityChars = 0;
  int _pendingLiveChars = 0;
  int _retainedOutputChars = 0;
  final Map<String, StringBuffer> _assistantText = <String, StringBuffer>{};
  final Map<String, StringBuffer> _reasoningSummary = <String, StringBuffer>{};
  final Map<String, StringBuffer> _commandOutput = <String, StringBuffer>{};
  final Map<String, String> _commands = <String, String>{};
  final Map<String, _CodexApprovalBinding> _pendingApprovals =
      <String, _CodexApprovalBinding>{};
  final Map<String, _CodexQuestionBinding> _questions =
      <String, _CodexQuestionBinding>{};
  final Map<String, String> _uiRequestByWireKey = <String, String>{};
  late final ProtocolRequestDecisionGate _decisionGate;
  late final StreamSubscription<Object?> _subscription;
  Future<void>? _releaseFuture;
  String? _activeTurnId;
  bool _initialized = false;
  bool _identityBound = false;
  bool _activated = false;
  bool _released = false;
  bool _transportEnded = false;
  int _activeTurnGeneration = 0;
  AgentSessionIdentity identity;

  @override
  ProtocolCapabilities get capabilities => const ProtocolCapabilities(
    values: _capabilities,
    permissionKinds: _permissionKinds,
  );

  @override
  Stream<ProtocolEvent> get events => _events.stream;

  Future<void> initialize() async {
    _ensureActive();
    if (_initialized) return;
    await _adapter._initializeTransport(_transport);
    _ensureActive();
    _initialized = true;
    _flushLiveEvents();
  }

  void bindIdentity(AgentSessionIdentity value) {
    _ensureActive();
    if (!identityMayBindOnce || _identityBound) {
      throw StateError('Codex identity has already been bound.');
    }
    if (value.providerId != identity.providerId ||
        value.hostId != identity.hostId ||
        value.sessionId.trim().isEmpty ||
        value.sessionId.length > 4096 ||
        value.sourceKind != _identitySource ||
        value.sourceRef != null) {
      throw StateError('Codex returned an invalid session identity.');
    }
    identity = value;
    _identityBound = true;
    final pending = List<Map<String, Object?>>.of(_pendingIdentityMessages);
    _pendingIdentityMessages.clear();
    _pendingIdentityChars = 0;
    for (final message in pending) {
      _onMessage(message);
    }
  }

  void activate() {
    _ensureActive();
    if (!_initialized || (identityMayBindOnce && !_identityBound)) {
      throw StateError('Codex session is not ready.');
    }
    _activated = true;
    _flushLiveEvents();
  }

  @override
  Future<ProtocolHistoryPage> readRecentHistory({
    int limit = 80,
    String? beforeCursor,
  }) async {
    _ensureReady();
    ProtocolHistoryPage.validateLimit(limit);
    final response = _object(
      await _request(
        _transport,
        'thread/items/list',
        params: <String, Object?>{
          'threadId': identity.sessionId,
          'limit': limit,
          'sortDirection': 'desc',
          if (beforeCursor != null) 'cursor': beforeCursor,
        },
      ),
      'thread/items/list result',
    );
    final rawData = response['data'];
    if (rawData is! List) {
      throw const FormatException(
        'Codex thread/items/list omitted its data list.',
      );
    }
    if (rawData.length > limit) {
      throw ProtocolHistoryLimitException(limit, rawData.length);
    }
    final events = <ProtocolEvent>[];
    var pageChars = 0;
    // Codex returns descending item order. The public protocol contract is chronological.
    for (final rawEntry in rawData.reversed) {
      final entry = _object(rawEntry, 'Codex history entry');
      final turnId = _nonEmptyString(entry['turnId']);
      if (turnId == null) {
        throw const FormatException('Codex history entry omitted its turn ID.');
      }
      final item = _object(entry['item'], 'Codex history item');
      final event = _decodeItem(
        item,
        turnId: turnId,
        startedAtMs: entry['startedAtMs'],
        completedAtMs: entry['completedAtMs'],
      );
      if (event != null) {
        pageChars += jsonEncode(event.conversationEvent.toJson()).length;
        if (pageChars > _maxRetainedChars) {
          throw StateError('Codex history exceeded its configured bound.');
        }
        events.add(event);
      }
    }
    final nextCursor = _optionalString(response['nextCursor']);
    return ProtocolHistoryPage(
      events: List<ProtocolEvent>.unmodifiable(events),
      beforeCursor: nextCursor,
      hasEarlier: nextCursor != null,
    );
  }

  @override
  Future<void> sendPrompt(String text) async {
    _ensureReady();
    if (text.trim().isEmpty) throw ArgumentError.value(text, 'text');
    final generation = ++_activeTurnGeneration;
    final response = _object(
      await _request(
        _transport,
        'turn/start',
        params: <String, Object?>{
          'threadId': identity.sessionId,
          'input': <Map<String, Object?>>[
            <String, Object?>{
              'type': 'text',
              'text': text,
              'text_elements': const <Object?>[],
            },
          ],
        },
      ),
      'turn/start result',
    );
    // A held RPC can complete after release/dispose. Check lifetime before the
    // notification-generation fence so stale completion cannot report success.
    _ensureReady();
    final turn = _object(response['turn'], 'Codex started turn');
    final turnId = _nonEmptyString(turn['id']);
    if (turnId == null || turnId.length > 4096) {
      throw const FormatException('Codex turn/start omitted a valid turn ID.');
    }
    if (generation != _activeTurnGeneration) return;
    final status = _turnStatus(turn['status']);
    _activeTurnId = turnId;
    if (status != AgentEventStatus.unknown) {
      // The acknowledgment is already a recorded turn snapshot. Publish it
      // through the same stable row as lifecycle notifications, not as a
      // second indication that sending the RPC is still pending.
      final event = _decodeNotification(
        status == AgentEventStatus.running ? 'turn/started' : 'turn/completed',
        <String, Object?>{'threadId': identity.sessionId, 'turn': turn},
      );
      if (event != null) _publishOrBuffer(event);
    }
  }

  @override
  Future<void> interrupt() async {
    _ensureReady();
    final turnId = _activeTurnId;
    if (turnId == null) {
      throw StateError('Codex has no active turn to interrupt.');
    }
    final generation = _activeTurnGeneration;
    await _request(
      _transport,
      'turn/interrupt',
      params: <String, Object?>{
        'threadId': identity.sessionId,
        'turnId': turnId,
      },
    );
    _ensureReady();
    if (_activeTurnGeneration == generation && _activeTurnId == turnId) {
      _activeTurnId = null;
    }
  }

  @override
  Future<void> respond(ProtocolPermissionDecision decision) async {
    _ensureReady();
    final question = _questions[decision.requestId];
    if (question != null) {
      if (question.identity != identity) return;
      final answer = question.answerFor(decision);
      if (answer == null || answer.length > maxOutputChars) return;
      RpcRequestId wireId;
      try {
        wireId = _requestIds.resolve(decision.requestId);
      } on StateError {
        return;
      }
      if (wireId.correlationKey != question.wireId.correlationKey) return;
      // Consume and retire across all leases before awaiting I/O. A failed
      // write still leaves the request consumed, as before this projection.
      final resolved = _forgetRequest(decision.requestId);
      if (resolved != null) _publishOrBuffer(resolved);
      await _send(_transport, <String, Object?>{
        'jsonrpc': '2.0',
        'id': wireId.toJsonValue(),
        'result': <String, Object?>{
          'answers': <String, Object?>{
            for (final questionId in question.questionIds)
              questionId: <String, Object?>{
                'answers': <String>[answer],
              },
          },
        },
      });
      return;
    }
    final binding = _pendingApprovals[decision.requestId];
    if (binding == null) return;
    final result = binding.responseFor(decision.decision);
    if (result == null) return;
    final wireId = _decisionGate.consume(
      uiRequestId: decision.requestId,
      activeSession: identity,
      decision: decision.decision,
    );
    if (wireId == null) return;
    final resolved = _forgetRequest(decision.requestId);
    if (resolved != null) _publishOrBuffer(resolved);
    await _send(_transport, <String, Object?>{
      'jsonrpc': '2.0',
      'id': wireId.toJsonValue(),
      'result': result,
    });
  }

  void _onMessage(Object? value) {
    if (_released || _transportEnded || value is! Map) return;
    try {
      final rawParams = value['params'];
      if (identityMayBindOnce && !_identityBound) {
        final safe = _publicPendingMessage(value, maxOutputChars);
        if (safe == null) return;
        final chars = jsonEncode(safe).length;
        if (_pendingIdentityMessages.length >= _maxBufferedEvents ||
            _pendingIdentityChars + chars > _maxRetainedChars) {
          throw const ProtocolReplayOverflowException(_maxBufferedEvents);
        }
        _pendingIdentityMessages.add(safe);
        _pendingIdentityChars += chars;
        return;
      }
      final method = _optionalString(value['method']);
      if (method == null) return;
      final params = _stringMap(rawParams);
      if (value.containsKey('id')) {
        _handleServerRequest(method, value['id'], params);
        return;
      }
      final event = _decodeNotification(method, params);
      if (event != null) _publishOrBuffer(event);
    } on Object catch (error) {
      _emitError(
        error is ProtocolReplayOverflowException ||
                error is ProtocolCapabilityException
            ? error
            : StateError(
                'Codex event projection failed (${error.runtimeType}).',
              ),
      );
      unawaited(release());
    }
  }

  void _handleServerRequest(
    String method,
    Object? rawId,
    Map<String, Object?> params,
  ) {
    final wireId = RpcRequestId.tryParse(rawId);
    if (wireId == null) return;
    if (wireId.value is String && (wireId.value as String).length > 4096) {
      throw StateError('Codex request ID exceeded its configured bound.');
    }
    switch (method) {
      case 'item/commandExecution/requestApproval':
        _handleApproval(wireId, method, params, fileChange: false);
        return;
      case 'item/fileChange/requestApproval':
        _handleApproval(wireId, method, params, fileChange: true);
        return;
      case 'item/tool/requestUserInput':
        _handleQuestion(wireId, params);
        return;
      default:
        // Unknown provider requests are not answered with invented result shapes.
        return;
    }
  }

  void _handleApproval(
    RpcRequestId wireId,
    String method,
    Map<String, Object?> params, {
    required bool fileChange,
  }) {
    if (_string(params, 'threadId') != identity.sessionId) return;
    final kind = _optionalString(params['kind']) ?? 'command';
    // The pinned schema has no availableDecisions field. Advertise only its
    // scalar response variants; amendment objects need a separate typed UI.
    final decisions = fileChange || kind == 'command'
        ? const <String>['accept', 'acceptForSession', 'decline', 'cancel']
        : kind == 'humanCommand' || kind == 'writeStdin'
        ? const <String>['accept', 'decline', 'cancel']
        : const <String>[];
    if (decisions.isEmpty) {
      throw const ProtocolCapabilityException(
        ProtocolCapability.respondToPermission,
        'Codex approval kind is not supported by the pinned schema.',
      );
    }
    _checkPendingRequests();
    final turnId = _nonEmptyString(params['turnId']);
    final itemId = _nonEmptyString(params['itemId']);
    if (turnId == null || itemId == null) return;
    final at = _milliseconds(params['startedAtMs']);
    final summary = fileChange
        ? _boundedString(params['reason'], maxOutputChars) ??
              'File changes require approval.'
        : _boundedString(params['command'], maxOutputChars) ??
              _boundedString(params['reason'], maxOutputChars) ??
              'Command requires approval.';
    final idSuffix =
        _boundedString(params['approvalId']) ?? wireId.correlationKey;
    final eventId = _eventId(turnId, '$itemId:approval:$idSuffix');
    final effectiveDecisions = decisions;
    final event = AgentConversationEvent(
      id: eventId,
      kind: AgentEventKind.approval,
      text: summary,
      summary: fileChange ? 'File changes' : 'Command approval',
      at: at,
      status: AgentEventStatus.running,
      turnId: turnId,
      toolCallId: itemId,
      toolName: fileChange ? 'fileChange' : 'commandExecution',
      detailsAvailable: true,
    );
    final uiId = _decisionGate.register(
      wireId: wireId,
      session: identity,
      advertisedDecisions: effectiveDecisions,
    );
    _pendingApprovals[uiId] = _CodexApprovalBinding(
      event: event,
      turnId: turnId,
      wireKey: wireId.correlationKey,
      decisions: effectiveDecisions,
    );
    _uiRequestByWireKey[wireId.correlationKey] = uiId;
    _publishOrBuffer(
      ProtocolEvent(
        conversationEvent: event,
        transcriptEvent: TranscriptEvent(
          id: eventId,
          role: TranscriptRole.system,
          text: summary,
          at: at,
          requestId: uiId,
          options: effectiveDecisions,
          conversationEvent: event,
        ),
        command: fileChange ? null : _optionalString(params['command']),
        permissionRequest: ProtocolPermissionRequest(
          requestId: uiId,
          kind: method,
          displaySummary: summary,
          decisions: effectiveDecisions,
        ),
      ),
    );
  }

  void _handleQuestion(RpcRequestId wireId, Map<String, Object?> params) {
    if (_string(params, 'threadId') != identity.sessionId) return;
    final turnId = _nonEmptyString(params['turnId']);
    final itemId = _nonEmptyString(params['itemId']);
    final rawQuestions = params['questions'];
    if (turnId == null || itemId == null || rawQuestions is! List) return;
    // The shared response DTO represents one answer. Do not answer several
    // independent questions with the same value or skip secret questions.
    if (rawQuestions.length != 1) {
      throw const ProtocolCapabilityException(
        ProtocolCapability.respondToPermission,
        'Codex multi-question requests require independent answers.',
      );
    }
    _checkPendingRequests();
    final questions = <Map<String, Object?>>[];
    for (final raw in rawQuestions) {
      if (raw is! Map || raw['isSecret'] != false) continue;
      if (raw['id'] is! String || raw['question'] is! String) continue;
      if ((raw['id'] as String).isEmpty ||
          (raw['id'] as String).length > 4096) {
        throw StateError('Codex question ID exceeded its configured bound.');
      }
      questions.add(<String, Object?>{
        'id': raw['id'],
        'header': raw['header'],
        'question': raw['question'],
        'isOther': raw['isOther'],
        'options': raw['options'],
      });
    }
    if (questions.isEmpty) {
      throw const ProtocolCapabilityException(
        ProtocolCapability.respondToPermission,
        'Codex secret or malformed questions are not supported.',
      );
    }
    final questionIds = <String>[];
    final prompts = <String>[];
    final optionSets = <Set<String>>[];
    var allowOther = true;
    var hasOptions = true;
    for (final question in questions) {
      questionIds.add(question['id'] as String);
      final header = _optionalString(question['header']);
      final prompt = question['question'] as String;
      prompts.add(<String>[if (header != null) header, prompt].join('\n'));
      allowOther = allowOther && question['isOther'] == true;
      final rawOptions = question['options'];
      if (rawOptions is! List) {
        hasOptions = false;
        optionSets.add(<String>{});
        continue;
      }
      final options = <String>{};
      for (final value in rawOptions) {
        if (value is Map && value['label'] is String) {
          options.add(value['label'] as String);
        }
      }
      optionSets.add(options);
    }
    final choices = <String>{};
    if (hasOptions && optionSets.isNotEmpty) {
      choices.addAll(optionSets.first);
      for (final options in optionSets.skip(1)) {
        choices.retainAll(options);
      }
    }
    if (choices.isEmpty && !allowOther) {
      throw const ProtocolCapabilityException(
        ProtocolCapability.respondToPermission,
        'Codex question has no supported response options.',
      );
    }
    if (prompts.join('\n\n').length > maxOutputChars ||
        choices.length > _maxBufferedEvents ||
        choices.any((choice) => choice.length > maxOutputChars)) {
      throw StateError('Codex question exceeded its configured bound.');
    }
    final prompt = prompts.join('\n\n');
    final retainedChars =
        questionIds.fold<int>(0, (sum, id) => sum + id.length) +
        choices.fold<int>(0, (sum, choice) => sum + choice.length);
    if (prompt.length + retainedChars > _maxRetainedChars ||
        retainedChars +
                _questions.values.fold<int>(
                  0,
                  (sum, question) => sum + question.retainedChars,
                ) >
            _maxRetainedChars) {
      throw StateError('Codex question exceeded its aggregate bound.');
    }
    final uiId = _requestIds.register(wireId);
    final eventId = _eventId(turnId, itemId);
    final at = _milliseconds(params['startedAtMs']);
    final event = AgentConversationEvent(
      id: eventId,
      kind: AgentEventKind.approval,
      text: prompt,
      summary: 'Codex question',
      at: at,
      status: AgentEventStatus.running,
      turnId: turnId,
      toolCallId: itemId,
      toolName: 'requestUserInput',
      detailsAvailable: true,
    );
    final displayedChoices = List<String>.unmodifiable(choices);
    _questions[uiId] = _CodexQuestionBinding(
      event: event,
      turnId: turnId,
      wireId: wireId,
      identity: identity,
      questionIds: List<String>.unmodifiable(questionIds),
      choices: displayedChoices,
      allowOther: allowOther,
    );
    _uiRequestByWireKey[wireId.correlationKey] = uiId;
    _publishOrBuffer(
      ProtocolEvent(
        conversationEvent: event,
        transcriptEvent: TranscriptEvent(
          id: eventId,
          role: TranscriptRole.system,
          text: prompt,
          at: at,
          requestId: uiId,
          options: displayedChoices,
          conversationEvent: event,
        ),
        questionRequest: ProtocolQuestionRequest(
          requestId: uiId,
          prompt: prompt,
          options: displayedChoices,
        ),
      ),
    );
  }

  ProtocolEvent? _decodeNotification(
    String method,
    Map<String, Object?> params,
  ) {
    if (_string(params, 'threadId') != identity.sessionId) {
      return null;
    }
    switch (method) {
      case 'item/started':
      case 'item/completed':
        final turnId = _nonEmptyString(params['turnId']);
        final rawItem = params['item'];
        if (turnId == null || rawItem is! Map) return null;
        if (method == 'item/started') _activeTurnId = turnId;
        final event = _decodeItem(
          _stringMap(rawItem),
          turnId: turnId,
          startedAtMs: params['startedAtMs'],
          completedAtMs: params['completedAtMs'],
          forceStatus: method == 'item/started'
              ? AgentEventStatus.running
              : AgentEventStatus.completed,
        );
        final itemId = _nonEmptyString(rawItem['id']);
        if (method == 'item/completed' && itemId != null) {
          _forgetOutput(_eventId(turnId, itemId));
        }
        return event;
      case 'item/agentMessage/delta':
        final turnId = _nonEmptyString(params['turnId']);
        final itemId = _nonEmptyString(params['itemId']);
        final delta = params['delta'];
        if (turnId == null || itemId == null || delta is! String) return null;
        final id = _eventId(turnId, itemId);
        final buffer = _outputBuffer(_assistantText, id);
        if (!_appendBounded(buffer, delta)) return null;
        return _event(
          id: id,
          turnId: turnId,
          kind: AgentEventKind.assistant,
          text: buffer.toString(),
          status: AgentEventStatus.running,
        );
      case 'item/reasoning/summaryTextDelta':
        final turnId = _nonEmptyString(params['turnId']);
        final itemId = _nonEmptyString(params['itemId']);
        final delta = params['delta'];
        if (turnId == null || itemId == null || delta is! String) return null;
        final id = _eventId(turnId, itemId);
        final buffer = _outputBuffer(_reasoningSummary, id);
        if (!_appendBounded(buffer, delta)) return null;
        return _event(
          id: id,
          turnId: turnId,
          kind: AgentEventKind.reasoning,
          text: buffer.toString(),
          summary: buffer.toString(),
          status: AgentEventStatus.running,
          detailsAvailable: true,
        );
      case 'item/commandExecution/outputDelta':
        final turnId = _nonEmptyString(params['turnId']);
        final itemId = _nonEmptyString(params['itemId']);
        final delta = params['delta'];
        if (turnId == null || itemId == null || delta is! String) return null;
        final id = _eventId(turnId, itemId);
        final buffer = _outputBuffer(_commandOutput, id);
        if (!_appendBounded(buffer, delta)) return null;
        return _event(
          id: id,
          turnId: turnId,
          kind: AgentEventKind.toolCall,
          text: buffer.toString(),
          summary: _commands[id] ?? 'Command output',
          toolCallId: itemId,
          toolName: 'commandExecution',
          status: AgentEventStatus.running,
          command: _commands[id],
          detailsAvailable: true,
        );
      case 'item/fileChange/patchUpdated':
        final turnId = _nonEmptyString(params['turnId']);
        final itemId = _nonEmptyString(params['itemId']);
        final changes = params['changes'];
        if (turnId == null || itemId == null || changes is! List) return null;
        return _event(
          id: _eventId(turnId, itemId),
          turnId: turnId,
          kind: AgentEventKind.fileChange,
          text: '',
          summary: 'File changes',
          status: AgentEventStatus.running,
          at: _milliseconds(params['startedAtMs']),
          toolCallId: itemId,
          toolName: 'fileChange',
          files: _fileChanges(changes),
          detailsAvailable: true,
        );
      case 'serverRequest/resolved':
        final requestId = RpcRequestId.tryParse(params['requestId']);
        if (requestId == null) return null;
        final uiId = _uiRequestByWireKey[requestId.correlationKey];
        if (uiId == null) return null;
        return _forgetRequest(uiId);
      case 'turn/plan/updated':
        final turnId = _nonEmptyString(params['turnId']);
        final rawPlan = params['plan'];
        if (turnId == null || rawPlan is! List) return null;
        _activeTurnId = turnId;
        final plan = _planSteps(rawPlan);
        return _event(
          id: _eventId(turnId, 'plan'),
          turnId: turnId,
          kind: AgentEventKind.plan,
          text: plan.map((step) => step.text).join('\n'),
          summary: _boundedString(params['explanation']),
          status: AgentEventStatus.running,
          plan: plan,
          detailsAvailable: true,
        );
      case 'turn/started':
        _activeTurnGeneration++;
        final turn = _object(params['turn'], 'Codex started turn');
        final turnId = _nonEmptyString(turn['id']);
        if (turnId == null) return null;
        if (turnId.length > 4096) {
          throw StateError(
            'Codex turn identity exceeded its configured bound.',
          );
        }
        _activeTurnId = turnId;
        return _event(
          id: 'codex:${identity.sessionId}:turn:$turnId',
          turnId: turnId,
          kind: AgentEventKind.system,
          text: 'Codex turn started',
          status: AgentEventStatus.running,
          at: _seconds(turn['startedAt']),
          detailsAvailable: true,
        );
      case 'turn/completed':
        _activeTurnGeneration++;
        final turn = _object(params['turn'], 'Codex completed turn');
        final turnId = _nonEmptyString(turn['id']);
        if (turnId == null) return null;
        if (turnId.length > 4096) {
          throw StateError(
            'Codex turn identity exceeded its configured bound.',
          );
        }
        if (_activeTurnId == turnId) _activeTurnId = null;
        for (final uiId in <String>[
          for (final entry in _pendingApprovals.entries)
            if (entry.value.turnId == turnId) entry.key,
          for (final entry in _questions.entries)
            if (entry.value.turnId == turnId) entry.key,
        ]) {
          final resolved = _forgetRequest(uiId);
          if (resolved != null) _publishOrBuffer(resolved);
        }
        for (final id in <String>{
          ..._assistantText.keys,
          ..._reasoningSummary.keys,
          ..._commandOutput.keys,
          ..._commands.keys,
        }) {
          if (id.startsWith('codex:${identity.sessionId}:turn:$turnId:item:')) {
            _forgetOutput(id);
          }
        }
        return _event(
          id: 'codex:${identity.sessionId}:turn:$turnId',
          turnId: turnId,
          kind: AgentEventKind.system,
          text: switch (turn['status']) {
            'failed' => 'Codex turn failed',
            'interrupted' => 'Codex turn interrupted',
            'inProgress' => 'Codex turn in progress',
            _ => 'Codex turn completed',
          },
          status: _turnStatus(turn['status']),
          at: _seconds(turn['completedAt']),
          durationMs: _nonnegativeInt(turn['durationMs']),
          detailsAvailable: true,
        );
      default:
        return null;
    }
  }

  ProtocolEvent? _decodeItem(
    Map<String, Object?> item, {
    required String turnId,
    Object? startedAtMs,
    Object? completedAtMs,
    AgentEventStatus? forceStatus,
  }) {
    final type = _optionalString(item['type']);
    final itemId = _nonEmptyString(item['id']);
    if (type == null || itemId == null) return null;
    final id = _eventId(turnId, itemId);
    final at =
        _milliseconds(completedAtMs) ??
        _milliseconds(startedAtMs) ??
        _milliseconds(item['completedAtMs']) ??
        _milliseconds(item['startedAtMs']);
    switch (type) {
      case 'userMessage':
        final text = _boundedString(_userText(item['content']))!;
        if (text.isEmpty) return null;
        return _event(
          id: id,
          turnId: turnId,
          kind: AgentEventKind.user,
          text: text,
          at: at,
          status: forceStatus ?? AgentEventStatus.completed,
        );
      case 'agentMessage':
        final text = _boundedString(item['text']);
        if (text == null || text.isEmpty) return null;
        final phase = _optionalString(item['phase']);
        return _event(
          id: id,
          turnId: turnId,
          kind: AgentEventKind.assistant,
          text: text,
          at: at,
          status:
              forceStatus ??
              (phase == 'final_answer'
                  ? AgentEventStatus.completed
                  : AgentEventStatus.unknown),
        );
      case 'reasoning':
        final summary = _boundedString(
          _allowlistedStrings(item['summary']).join('\n'),
        )!;
        if (summary.isEmpty) return null;
        return _event(
          id: id,
          turnId: turnId,
          kind: AgentEventKind.reasoning,
          text: summary,
          summary: summary,
          at: at,
          status: forceStatus ?? AgentEventStatus.completed,
          detailsAvailable: true,
        );
      case 'plan':
        final text = _boundedString(item['text']);
        if (text == null || text.isEmpty) return null;
        final steps = <AgentPlanStep>[
          for (final line in text.split('\n'))
            if (line.trim().isNotEmpty)
              AgentPlanStep(
                text: line.trim(),
                status: AgentEventStatus.unknown,
              ),
        ];
        return _event(
          id: id,
          turnId: turnId,
          kind: AgentEventKind.plan,
          text: text,
          at: at,
          status: forceStatus ?? AgentEventStatus.completed,
          plan: steps,
          detailsAvailable: true,
        );
      case 'commandExecution':
        final command = _boundedString(item['command']) ?? '';
        final output =
            _boundedString(item['aggregatedOutput']) ??
            _commandOutput[id]?.toString() ??
            '';
        if (forceStatus == AgentEventStatus.running && command.isNotEmpty) {
          if (_commands.length >= _maxBufferedEvents &&
              !_commands.containsKey(id)) {
            throw StateError('Codex active commands exceeded their bound.');
          }
          _retainedOutputChars -= _commands[id]?.length ?? 0;
          if (_retainedOutputChars + command.length > _maxRetainedChars) {
            throw StateError(
              'Codex active commands exceeded their text bound.',
            );
          }
          _commands[id] = command;
          _retainedOutputChars += command.length;
        }
        final status = _codexStatus(item['status']) == AgentEventStatus.unknown
            ? forceStatus ?? AgentEventStatus.unknown
            : _codexStatus(item['status']);
        return _event(
          id: id,
          turnId: turnId,
          kind: status == AgentEventStatus.running
              ? AgentEventKind.toolCall
              : AgentEventKind.toolResult,
          text: output.isNotEmpty ? output : command,
          summary: command.isEmpty ? 'Command execution' : command,
          at: at,
          status: status,
          durationMs: _nonnegativeInt(item['durationMs']),
          toolCallId: itemId,
          toolName: 'commandExecution',
          command: command.isEmpty ? null : command,
          detailsAvailable: true,
        );
      case 'fileChange':
        final changes = item['changes'];
        if (changes is! List) return null;
        return _event(
          id: id,
          turnId: turnId,
          kind: AgentEventKind.fileChange,
          text: '',
          summary: 'File changes',
          at: at,
          status: _codexStatus(item['status']) == AgentEventStatus.unknown
              ? forceStatus ?? AgentEventStatus.unknown
              : _codexStatus(item['status']),
          toolCallId: itemId,
          toolName: 'fileChange',
          files: _fileChanges(changes),
          detailsAvailable: true,
        );
      case 'functionCallOutput':
        final text = _boundedString(_functionOutput(item['output']))!;
        if (text.isEmpty) return null;
        final name = _boundedString(item['name']);
        return _event(
          id: id,
          turnId: turnId,
          kind: AgentEventKind.toolResult,
          text: text,
          summary: name,
          at: at,
          status: forceStatus ?? AgentEventStatus.completed,
          toolCallId: itemId,
          toolName: name,
          detailsAvailable: true,
        );
      default:
        // Unknown provider items are intentionally not stringified or retained.
        return null;
    }
  }

  ProtocolEvent _event({
    required String id,
    required AgentEventKind kind,
    required String text,
    String? turnId,
    String? summary,
    DateTime? at,
    AgentEventStatus status = AgentEventStatus.unknown,
    int? durationMs,
    String? toolCallId,
    String? toolName,
    List<AgentPlanStep> plan = const <AgentPlanStep>[],
    List<AgentFileChange> files = const <AgentFileChange>[],
    String? command,
    bool detailsAvailable = false,
  }) {
    final conversation = AgentConversationEvent(
      id: id,
      kind: kind,
      text: text,
      summary: summary,
      at: at,
      status: status,
      durationMs: durationMs,
      turnId: turnId,
      toolCallId: toolCallId,
      toolName: toolName,
      plan: List<AgentPlanStep>.unmodifiable(plan),
      files: List<AgentFileChange>.unmodifiable(files),
      detailsAvailable: detailsAvailable,
    );
    if (jsonEncode(conversation.toJson()).length > _maxRetainedChars) {
      throw StateError('Codex event exceeded its aggregate bound.');
    }
    final role = switch (kind) {
      AgentEventKind.user => TranscriptRole.user,
      AgentEventKind.assistant ||
      AgentEventKind.reasoning => TranscriptRole.assistant,
      AgentEventKind.toolCall ||
      AgentEventKind.toolResult ||
      AgentEventKind.fileChange ||
      AgentEventKind.plan => TranscriptRole.tool,
      _ => TranscriptRole.system,
    };
    return ProtocolEvent(
      conversationEvent: conversation,
      transcriptEvent: TranscriptEvent(
        id: id,
        role: role,
        text: summary ?? text,
        at: at,
        conversationEvent: conversation,
      ),
      command: command,
    );
  }

  List<AgentFileChange> _fileChanges(List rawChanges) {
    if (rawChanges.length > _maxBufferedEvents) {
      throw StateError('Codex file changes exceeded their configured bound.');
    }
    final files = <AgentFileChange>[];
    var chars = 0;
    for (final raw in rawChanges) {
      if (raw is! Map) continue;
      final path = _boundedString(raw['path']);
      if (path == null || path.isEmpty) continue;
      final diff = _boundedString(raw['diff']);
      chars += path.length + (diff?.length ?? 0);
      if (chars > _maxRetainedChars) {
        throw StateError('Codex file changes exceeded their aggregate bound.');
      }
      files.add(AgentFileChange(path: path, diff: diff));
    }
    return List<AgentFileChange>.unmodifiable(files);
  }

  List<AgentPlanStep> _planSteps(List rawPlan) {
    if (rawPlan.length > _maxBufferedEvents) {
      throw StateError('Codex plan exceeded its configured bound.');
    }
    final steps = <AgentPlanStep>[];
    for (final raw in rawPlan) {
      if (raw is! Map) continue;
      final step = _boundedString(raw['step']);
      final status = switch (_optionalString(raw['status'])) {
        'pending' => AgentEventStatus.queued,
        'inProgress' => AgentEventStatus.running,
        'completed' => AgentEventStatus.completed,
        _ => AgentEventStatus.unknown,
      };
      if (step != null) steps.add(AgentPlanStep(text: step, status: status));
    }
    return List<AgentPlanStep>.unmodifiable(steps);
  }

  String? _boundedString(Object? value, [int? max]) {
    if (value is! String) return null;
    if (value.length > (max ?? maxOutputChars)) {
      throw StateError('Codex public text exceeded its configured bound.');
    }
    return value;
  }

  String _eventId(String turnId, String itemId) {
    if (turnId.length > 4096 || itemId.length > 8192) {
      throw StateError('Codex event identity exceeded its configured bound.');
    }
    return 'codex:${identity.sessionId}:turn:$turnId:item:$itemId';
  }

  void _publishOrBuffer(ProtocolEvent event) {
    if (_released || _events.isClosed) return;
    if (!_activated || !_events.hasListener || _pendingLiveEvents.isNotEmpty) {
      final chars = jsonEncode(event.conversationEvent.toJson()).length;
      if (_pendingLiveEvents.length >= _maxBufferedEvents ||
          _pendingLiveChars + chars > _maxRetainedChars) {
        _emitError(const ProtocolReplayOverflowException(_maxBufferedEvents));
        unawaited(release());
        return;
      }
      _pendingLiveEvents.add(event);
      _pendingLiveChars += chars;
      if (_activated && _events.hasListener)
        scheduleMicrotask(_flushLiveEvents);
      return;
    }
    _events.add(event);
  }

  void _flushLiveEvents() {
    if (_events.isClosed || !_events.hasListener) return;
    if (_initialized && _activated && !_released) {
      while (_pendingLiveEvents.isNotEmpty && _events.hasListener) {
        final event = _pendingLiveEvents.removeAt(0);
        _pendingLiveChars -= jsonEncode(
          event.conversationEvent.toJson(),
        ).length;
        _events.add(event);
      }
    }
    final error = _pendingError;
    if (error != null && _events.hasListener) {
      _pendingError = null;
      _events.addError(error, StackTrace.current);
    }
    if (_closeWhenDrained && !_events.isClosed && _pendingError == null) {
      unawaited(_events.close());
    }
  }

  void _checkPendingRequests() {
    if (_pendingApprovals.length + _questions.length >= _maxBufferedEvents) {
      throw StateError('Codex outstanding controls exceeded their bound.');
    }
  }

  ProtocolEvent? _forgetRequest(String uiId) {
    final approval = _pendingApprovals.remove(uiId);
    if (approval != null) {
      _decisionGate.consume(
        uiRequestId: uiId,
        activeSession: identity,
        decision: approval.decisions.first,
      );
      _uiRequestByWireKey.remove(approval.wireKey);
    }
    final question = _questions.remove(uiId);
    if (question != null) {
      _uiRequestByWireKey.remove(question.wireId.correlationKey);
    }
    _requestIds.remove(uiId);
    final original = approval?.event ?? question?.event;
    if (original == null) return null;
    // Resolution retires the control, not the recorded approval row. Preserve
    // its identity and public facts without inventing an approval decision.
    final resolved = original.copyWith(status: AgentEventStatus.completed);
    return ProtocolEvent(
      conversationEvent: resolved,
      transcriptEvent: TranscriptEvent(
        id: resolved.id,
        role: TranscriptRole.system,
        text: resolved.text,
        at: resolved.at,
        conversationEvent: resolved,
      ),
    );
  }

  StringBuffer _outputBuffer(Map<String, StringBuffer> buffers, String id) {
    if (!buffers.containsKey(id) &&
        _assistantText.length +
                _reasoningSummary.length +
                _commandOutput.length >=
            _maxBufferedEvents) {
      throw StateError('Codex active item buffers exceeded their bound.');
    }
    return buffers.putIfAbsent(id, StringBuffer.new);
  }

  void _forgetOutput(String id) {
    for (final buffers in <Map<String, StringBuffer>>[
      _assistantText,
      _reasoningSummary,
      _commandOutput,
    ]) {
      _retainedOutputChars -= buffers.remove(id)?.length ?? 0;
    }
    _retainedOutputChars -= _commands.remove(id)?.length ?? 0;
  }

  bool _appendBounded(StringBuffer buffer, String value) {
    if (buffer.length + value.length > maxOutputChars ||
        _retainedOutputChars + value.length > _maxRetainedChars) {
      _emitError(
        StateError('Codex item output exceeded its configured bound.'),
      );
      unawaited(release());
      return false;
    }
    buffer.write(value);
    _retainedOutputChars += value.length;
    return true;
  }

  void _onTransportError(Object error, StackTrace stack) {
    _emitError(
      StateError('Codex app-server transport failed (${error.runtimeType}).'),
    );
    unawaited(release());
  }

  void _onTransportDone() {
    if (_released || _transportEnded) return;
    _transportEnded = true;
    _decisionGate.clear();
    _questions.clear();
    _pendingApprovals.clear();
    _uiRequestByWireKey.clear();
    _emitError(StateError('Codex app-server transport closed.'));
    unawaited(release());
  }

  void _emitError(Object error) {
    if (_events.isClosed) return;
    if (_events.hasListener) {
      _events.addError(error, StackTrace.current);
    } else {
      _pendingError ??= error;
    }
  }

  void _closeEvents() {
    _closeWhenDrained = true;
    // Preserve an early failure until the caller can subscribe after open.
    if (_pendingError != null && !_events.hasListener) return;
    if (!_events.isClosed) unawaited(_events.close());
  }

  void _ensureReady() {
    _ensureActive();
    if (!_initialized || !_activated) {
      throw StateError('Codex protocol session is not initialized.');
    }
  }

  void _ensureActive() {
    _adapter._ensureUsable();
    if (_released || _transportEnded) {
      throw StateError('Codex protocol session has been released.');
    }
  }

  @override
  Future<void> release() {
    if (_releaseFuture != null) return _releaseFuture!;
    _released = true;
    _activeTurnGeneration++;
    _activeTurnId = null;
    _initialized = false;
    _activated = false;
    return _releaseFuture = _release();
  }

  Future<void> _release() async {
    _pendingLiveEvents.clear();
    _pendingIdentityMessages.clear();
    _pendingLiveChars = 0;
    _pendingIdentityChars = 0;
    _retainedOutputChars = 0;
    _decisionGate.clear();
    _questions.clear();
    _pendingApprovals.clear();
    _uiRequestByWireKey.clear();
    _assistantText.clear();
    _reasoningSummary.clear();
    _commandOutput.clear();
    _commands.clear();
    try {
      await _subscription.cancel();
      await _closeTransport(_transport);
    } finally {
      _closeEvents();
      _adapter._sessionReleased(this);
    }
  }
}

class _CodexApprovalBinding {
  const _CodexApprovalBinding({
    required this.event,
    required this.turnId,
    required this.wireKey,
    required this.decisions,
  });

  final AgentConversationEvent event;
  final String turnId;
  final String wireKey;
  final List<String> decisions;

  Map<String, Object?>? responseFor(String decision) {
    if (!decisions.contains(decision)) return null;
    if (decision != 'accept' &&
        decision != 'acceptForSession' &&
        decision != 'decline' &&
        decision != 'cancel') {
      return null;
    }
    return <String, Object?>{'decision': decision};
  }
}

class _CodexQuestionBinding {
  const _CodexQuestionBinding({
    required this.event,
    required this.turnId,
    required this.wireId,
    required this.identity,
    required this.questionIds,
    required this.choices,
    required this.allowOther,
  });

  final AgentConversationEvent event;
  final String turnId;
  final RpcRequestId wireId;
  final AgentSessionIdentity identity;
  final List<String> questionIds;
  final List<String> choices;
  final bool allowOther;

  int get retainedChars =>
      questionIds.fold<int>(0, (sum, id) => sum + id.length) +
      choices.fold<int>(0, (sum, choice) => sum + choice.length);

  String? answerFor(ProtocolPermissionDecision decision) {
    if (choices.contains(decision.decision)) return decision.decision;
    if (!allowOther) return null;
    final text = decision.text;
    if (text == null || text.trim().isEmpty) return null;
    return text;
  }
}

// Provider error payloads (including FormatException.source and RPC messages)
// are not safe diagnostics. Never rethrow them across this adapter boundary.
Future<Object?> _request(
  ProtocolTransport transport,
  String method, {
  Object? params,
}) async {
  try {
    return await transport.request(method, params: params);
  } on ProtocolRpcException catch (error) {
    throw ProtocolRpcException(
      code: error.code != null && error.code!.isFinite ? error.code : null,
      message: 'Codex rejected $method.',
    );
  } on Object catch (error) {
    throw StateError('Codex $method failed (${error.runtimeType}).');
  }
}

Future<void> _send(ProtocolTransport transport, Object message) async {
  try {
    await transport.send(message);
  } on Object catch (error) {
    throw StateError('Codex protocol write failed (${error.runtimeType}).');
  }
}

Future<void> _closeTransport(ProtocolTransport transport) async {
  try {
    await transport.close();
  } on Object catch (error) {
    throw StateError('Codex transport close failed (${error.runtimeType}).');
  }
}

/// Copies only public schema fields before an unbound thread can retain them.
/// In particular reasoning.content and encrypted_content never enter this cache.
Map<String, Object?>? _publicPendingMessage(Map value, int maxChars) {
  final method = value['method'];
  if (!const <String>{
    'item/started',
    'item/completed',
    'item/agentMessage/delta',
    'item/reasoning/summaryTextDelta',
    'item/commandExecution/outputDelta',
    'item/fileChange/patchUpdated',
    'turn/plan/updated',
    'turn/started',
    'turn/completed',
    'serverRequest/resolved',
    'item/commandExecution/requestApproval',
    'item/fileChange/requestApproval',
    'item/tool/requestUserInput',
  }.contains(method))
    return null;
  final raw = value['params'];
  if (raw is! Map || raw['threadId'] is! String) return null;
  final fieldsForMethod = switch (method) {
    'item/started' || 'item/completed' => const <String>{
      'turnId',
      'item',
      'startedAtMs',
      'completedAtMs',
    },
    'item/agentMessage/delta' ||
    'item/reasoning/summaryTextDelta' ||
    'item/commandExecution/outputDelta' => const <String>{
      'turnId',
      'itemId',
      'delta',
    },
    'item/fileChange/patchUpdated' => const <String>{
      'turnId',
      'itemId',
      'changes',
    },
    'turn/plan/updated' => const <String>{'turnId', 'explanation', 'plan'},
    'turn/started' || 'turn/completed' => const <String>{'turn'},
    'serverRequest/resolved' => const <String>{'requestId'},
    'item/commandExecution/requestApproval' => const <String>{
      'turnId',
      'itemId',
      'kind',
      'reason',
      'command',
      'approvalId',
      'startedAtMs',
    },
    'item/fileChange/requestApproval' => const <String>{
      'turnId',
      'itemId',
      'reason',
      'startedAtMs',
    },
    'item/tool/requestUserInput' => const <String>{
      'turnId',
      'itemId',
      'questions',
    },
    _ => const <String>{},
  };
  final keys = <String>{'threadId', ...fieldsForMethod};
  var copiedChars = 0;
  Object? copy(Object? input, String key, [int depth = 0]) {
    if (depth > 6)
      throw StateError('Codex public payload exceeded its depth bound.');
    if (input == null || input is bool || input is num) return input;
    if (input is String) {
      copiedChars += input.length;
      final fieldLimit = switch (key) {
        'threadId' || 'turnId' || 'itemId' || 'id' || 'requestId' => 4096,
        'type' || 'status' || 'kind' || 'phase' => 128,
        _ => maxChars,
      };
      if (input.length > fieldLimit || copiedChars > _maxRetainedChars) {
        throw StateError('Codex public payload exceeded its text bound.');
      }
      return input;
    }
    if (input is List) {
      if (input.length > _maxBufferedEvents) {
        throw StateError('Codex public payload exceeded its list bound.');
      }
      return <Object?>[for (final entry in input) copy(entry, key, depth + 1)];
    }
    if (input is! Map) return null;
    final Set<String> fields;
    switch (key) {
      case 'item':
        final type = input['type'];
        fields = <String>{
          'id',
          'type',
          'startedAtMs',
          'completedAtMs',
          ...(switch (type) {
            'userMessage' => const <String>{'content'},
            'agentMessage' => const <String>{'text', 'phase'},
            'reasoning' => const <String>{'summary'},
            'plan' => const <String>{'text'},
            'commandExecution' => const <String>{
              'command',
              'aggregatedOutput',
              'status',
              'durationMs',
            },
            'fileChange' => const <String>{'changes', 'status'},
            'functionCallOutput' => const <String>{'name', 'output'},
            _ => const <String>{},
          }),
        };
        break;
      case 'content':
        if (input['type'] != 'text') return null;
        fields = const <String>{'type', 'text'};
        break;
      case 'output':
        if (input['type'] != 'input_text') return null;
        fields = const <String>{'type', 'text'};
        break;
      case 'turn':
        fields = const <String>{
          'id',
          'status',
          'startedAt',
          'completedAt',
          'durationMs',
        };
        break;
      case 'changes':
        fields = const <String>{'path', 'diff'};
        break;
      case 'plan':
        fields = const <String>{'step', 'status'};
        break;
      case 'questions':
        if (input['isSecret'] != false) {
          return const <String, Object?>{'isSecret': true};
        }
        fields = const <String>{
          'id',
          'header',
          'question',
          'isOther',
          'isSecret',
          'options',
        };
        break;
      case 'options':
        fields = const <String>{'label'};
        break;
      default:
        return null;
    }
    return <String, Object?>{
      for (final field in fields)
        if (input.containsKey(field))
          field: copy(input[field], field, depth + 1),
    };
  }

  return <String, Object?>{
    'method': method,
    if (value.containsKey('id'))
      'id': RpcRequestId.tryParse(value['id'])?.toJsonValue(),
    'params': <String, Object?>{
      for (final key in keys)
        if (raw.containsKey(key)) key: copy(raw[key], key),
    },
  };
}

Map<String, Object?> _object(Object? value, String label) {
  if (value is! Map || value.entries.any((entry) => entry.key is! String)) {
    throw FormatException('$label must be a JSON object with string keys.');
  }
  return <String, Object?>{
    for (final entry in value.entries) entry.key as String: entry.value,
  };
}

Map<String, Object?> _stringMap(Object? value) => <String, Object?>{
  if (value is Map)
    for (final entry in value.entries)
      if (entry.key is String) entry.key as String: entry.value,
};

bool _sameStrings(List<String> left, List<String> right) {
  if (left.length != right.length) return false;
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) return false;
  }
  return true;
}

String? _string(Map<String, Object?> row, String key) =>
    row[key] is String ? row[key] as String : null;

String? _optionalString(Object? value) => value is String ? value : null;

String? _nonEmptyString(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

List<String> _allowlistedStrings(Object? value) {
  if (value is! List) return const <String>[];
  return <String>[
    for (final item in value)
      if (item is String) item,
  ];
}

DateTime? _epochSeconds(Object? value) {
  if (value is! num || !value.isFinite) return null;
  final milliseconds = value * 1000;
  if (milliseconds.abs() > 8640000000000000) return null;
  return DateTime.fromMillisecondsSinceEpoch(milliseconds.round(), isUtc: true);
}

DateTime? _milliseconds(Object? value) {
  if (value is! num || !value.isFinite || value.abs() > 8640000000000000) {
    return null;
  }
  return DateTime.fromMillisecondsSinceEpoch(value.round(), isUtc: true);
}

DateTime? _seconds(Object? value) => _epochSeconds(value);

int? _nonnegativeInt(Object? value) =>
    value is int && value >= 0 ? value : null;

String _userText(Object? value) {
  if (value is! List) return '';
  final parts = <String>[];
  for (final raw in value) {
    if (raw is! Map || raw['type'] != 'text') continue;
    final text = raw['text'];
    if (text is String) parts.add(text);
  }
  return parts.join('\n');
}

String _functionOutput(Object? value) {
  if (value is String) return value;
  if (value is! List) return '';
  final parts = <String>[];
  for (final raw in value) {
    if (raw is! Map || raw['type'] != 'input_text') continue;
    final text = raw['text'];
    if (text is String) parts.add(text);
  }
  return parts.join('\n');
}

AgentEventStatus _codexStatus(Object? value) =>
    switch (_optionalString(value)) {
      'inProgress' => AgentEventStatus.running,
      'completed' => AgentEventStatus.completed,
      'failed' => AgentEventStatus.error,
      'declined' => AgentEventStatus.cancelled,
      _ => AgentEventStatus.unknown,
    };

AgentEventStatus _turnStatus(Object? value) => switch (_optionalString(value)) {
  'inProgress' => AgentEventStatus.running,
  'completed' => AgentEventStatus.completed,
  'failed' => AgentEventStatus.error,
  'interrupted' => AgentEventStatus.cancelled,
  _ => AgentEventStatus.unknown,
};
