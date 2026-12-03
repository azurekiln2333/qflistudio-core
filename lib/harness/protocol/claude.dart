/// Claude Code stream-json protocol adapter.
///
/// This adapter uses the documented non-interactive stream-json CLI and the
/// Agent SDK's version-pinned stdio control envelope. It never reads transcript
/// content from the file inventory; files supply session references only.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/agent_ui/models/agent_conversation_event.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_session_identity.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_catalog.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_resolver.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_result.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_spec.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/local/claude_code_log_reader.dart';
import 'package:qfli_studio_core/harness/local/transcript_log_reader.dart';
import 'package:qfli_studio_core/harness/protocol/protocol_types.dart';

const String _claudeProviderId = 'claude';
const String _claudeProtocolSource = 'claude-stream-json';
// Official Agent SDK Python v0.2.189, commit
// 6c1b03f920981a5e93efae884a31fadbfabb9418: _cli_version.py,
// _internal/query.py and tests/test_streaming_client.py. Only this exact
// bundled CLI release is enabled; a larger version is not schema evidence.
const String _verifiedControlVersion = '2.1.332';

/// Reads only session inventory metadata from Claude's local project tree.
typedef ClaudeSessionInventory =
    Future<List<LogSessionRef>> Function({
      required String cwd,
      required int limit,
    });

/// Claude's stream-json interface is paired with the version-pinned stdio
/// control fixture exercised by this adapter's fake-transport tests. Permission
/// controls remain disabled until a fresh probe verifies the exact launch
/// executable/environment and the CLI accepts the SDK initialize shape. File
/// inventory supplies references only, never transcript history.
class ClaudeCodeProtocolAdapter implements AgentProtocolAdapter {
  ClaudeCodeProtocolAdapter({
    required CliToolResolver resolver,
    required ProtocolTransportFactory transportFactory,
    CliVersionProbe? launchVersionProbe,
    String hostId = 'local',
    String? sessionRootPath,
    String? Function()? overridePath,
    ClaudeSessionInventory? inventory,
    Random? random,
    Duration initializeTimeout = const Duration(seconds: 20),
  }) : _resolver = resolver,
       _transportFactory = transportFactory,
       _launchVersionProbe = launchVersionProbe,
       hostId = hostId,
       _sessionRootPath = sessionRootPath,
       _overridePath = overridePath,
       _inventory = inventory,
       _random = random ?? Random.secure(),
       _initializeTimeout = initializeTimeout;

  final CliToolResolver _resolver;
  final ProtocolTransportFactory _transportFactory;
  final CliVersionProbe? _launchVersionProbe;
  final String hostId;
  final String? _sessionRootPath;
  final String? Function()? _overridePath;
  final ClaudeSessionInventory? _inventory;
  final Random _random;
  final Duration _initializeTimeout;
  final Set<_ClaudeProtocolSession> _sessions = <_ClaudeProtocolSession>{};
  ProtocolCapabilities _capabilities = const ProtocolCapabilities(
    values: <ProtocolCapability>{
      ProtocolCapability.createSession,
      ProtocolCapability.resumeSession,
      ProtocolCapability.sendPrompt,
    },
  );
  String? _version;
  bool _initialized = false;
  bool _disposed = false;
  Future<void>? _disposeFuture;

  @override
  String get providerId => _claudeProviderId;

  @override
  ProtocolCapabilities get capabilities => _capabilities;

  /// Installed Claude Code version, when the injected resolver identified it.
  String? get version => _version;

  /// Returns false until the exact CLI version and initialize fixture match.
  bool get permissionControlsVerified =>
      _sessions.any((session) => session.permissionControlsVerified);

  @override
  Future<ProtocolCapabilities> initialize() async {
    _ensureUsable();
    final available = await _resolveAvailableVersion(
      overridePath: _overridePath?.call(),
    );
    _ensureUsable();
    _version = available.version;
    _initialized = true;
    _refreshCapabilities();
    return _capabilities;
  }

  @override
  Future<ProtocolSessionPage> listSessions({
    required String cwd,
    String? cursor,
    int limit = 80,
  }) async {
    _ensureUsable();
    ProtocolHistoryPage.validateLimit(limit);
    if (!capabilities.supports(ProtocolCapability.listSessions)) {
      throw const ProtocolCapabilityException(ProtocolCapability.listSessions);
    }
    final inventory = _inventory ?? _defaultInventory;
    final offset = _decodeInventoryCursor(cursor);
    if (offset > 4000) {
      throw const FormatException(
        'Claude inventory cursor exceeds the bounded inventory.',
      );
    }
    final refs = await inventory(cwd: cwd, limit: offset + limit + 1);
    if (offset > refs.length) {
      throw const FormatException('Claude inventory cursor is out of range.');
    }
    final end = (offset + limit).clamp(0, refs.length).toInt();
    final page = <ProtocolSessionRef>[];
    for (final ref in refs.skip(offset).take(end - offset)) {
      final path = ref.filePath;
      final sessionId = p.basenameWithoutExtension(path);
      if (!_isClaudeSessionId(sessionId)) continue;
      final sessionCwd = ref.workingDirectory ?? '';
      final identity = AgentSessionIdentity(
        hostId: hostId,
        providerId: providerId,
        sessionId: sessionId,
        sourceKind: _claudeProtocolSource,
        sourceRef: path,
      );
      page.add(
        ProtocolSessionRef(
          providerId: providerId,
          sessionId: sessionId,
          cwd: sessionCwd,
          title: ref.displayTitle,
          identity: identity,
          updatedAt: ref.updatedAt,
          sourceRef: path,
        ),
      );
    }
    final hasMore = end < refs.length;
    return ProtocolSessionPage(
      sessions: List<ProtocolSessionRef>.unmodifiable(page),
      nextCursor: hasMore ? _encodeInventoryCursor(end) : null,
      hasMore: hasMore,
    );
  }

  Future<List<LogSessionRef>> _defaultInventory({
    required String cwd,
    required int limit,
  }) async {
    final root = _sessionRootPath;
    if (root == null || root.trim().isEmpty) return const <LogSessionRef>[];
    final reader = ClaudeCodeLogReader(providerId: providerId, rootPath: root);
    final refs = await reader.listSessions(maxSessions: limit);
    if (cwd.isEmpty) return refs;
    return refs
        .where((ref) => ref.workingDirectory == cwd)
        .toList(growable: false);
  }

  @override
  Future<ProtocolSession> openSession(ProtocolSessionRef session) =>
      _openExisting(session);

  @override
  Future<ProtocolSession> resumeSession(ProtocolSessionRef session) =>
      _openExisting(session);

  Future<_ClaudeProtocolSession> _openExisting(
    ProtocolSessionRef session,
  ) async {
    _ensureSessionRef(session);
    await _ensureInitialized();
    final launched = await _start(
      sessionId: session.sessionId,
      cwd: session.cwd,
      resume: true,
      existingIdentity: session.identity,
    );
    return launched;
  }

  @override
  Future<ProtocolSession> createSession({
    required String cwd,
    String? title,
    List<String> arguments = const <String>[],
  }) async {
    _ensureUsable();
    if (arguments.isNotEmpty) {
      throw ArgumentError(
        'Claude protocol launch arguments are adapter-owned.',
      );
    }
    if (cwd.trim().isEmpty) throw ArgumentError.value(cwd, 'cwd');
    await _ensureInitialized();
    final sessionId = _newSessionId();
    return _start(
      sessionId: sessionId,
      cwd: cwd,
      extraArguments: arguments,
      resume: false,
    );
  }

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    await initialize();
  }

  Future<_ClaudeProtocolSession> _start({
    required String sessionId,
    required String cwd,
    required bool resume,
    List<String> extraArguments = const <String>[],
    AgentSessionIdentity? existingIdentity,
  }) async {
    _ensureUsable();
    if (cwd.trim().isEmpty) throw ArgumentError.value(cwd, 'cwd');
    final overridePath = _overridePath?.call();
    final available = await _resolveAvailableVersion(
      overridePath: overridePath,
    );
    _ensureUsable();
    final launchVersion = available.version!;
    _version = launchVersion;
    _initialized = true;
    _refreshCapabilities();
    final supportsControlProtocol = _supportsPinnedControlVersion(
      launchVersion,
    );
    final arguments = List<String>.unmodifiable(<String>[
      '--print',
      '--input-format',
      'stream-json',
      '--output-format',
      'stream-json',
      '--verbose',
      '--include-partial-messages',
      if (supportsControlProtocol) '--permission-prompt-tool=stdio',
      if (resume) '--resume=$sessionId' else '--session-id=$sessionId',
      ...extraArguments,
    ]);
    final resolved = await _resolver.resolveInvocation(
      cliToolSpecFor(CliToolId.claude)!,
      arguments: arguments,
      workingDirectory: cwd,
      overridePath: overridePath,
    );
    _ensureUsable();
    final invocation = CliToolInvocation(
      id: resolved.id,
      executable: resolved.executable,
      arguments: List<String>.unmodifiable(resolved.arguments),
      workingDirectory: resolved.workingDirectory,
      environment: Map<String, String>.unmodifiable(resolved.environment),
      runInShell: resolved.runInShell,
      support: resolved.support,
    );
    await _verifyLaunchInvocation(
      invocation: invocation,
      available: available,
      arguments: arguments,
      cwd: cwd,
    );
    _ensureUsable();
    final transport = await _transportFactory.start(invocation: invocation);
    if (_disposed) {
      await transport.close();
      throw StateError('Claude protocol adapter is disposed.');
    }
    final identity = AgentSessionIdentity(
      hostId: hostId,
      providerId: providerId,
      sessionId: sessionId,
      sourceKind: _claudeProtocolSource,
    );
    final session = _ClaudeProtocolSession(
      adapter: this,
      transport: transport,
      identity: existingIdentity ?? identity,
      cwd: cwd,
      launchVersion: launchVersion,
      initializeTimeout: _initializeTimeout,
    );
    _sessions.add(session);
    try {
      await session.initialize();
      _ensureUsable();
      _refreshCapabilities();
      return session;
    } on Object {
      _sessions.remove(session);
      await session.release();
      rethrow;
    }
  }

  Future<CliToolResult> _resolveAvailableVersion({String? overridePath}) async {
    final result = await _resolver.resolve(
      cliToolSpecFor(CliToolId.claude)!,
      overridePath: overridePath,
    );
    if (result.status != CliDiscoveryStatus.available ||
        result.resolvedPath == null ||
        result.version == null) {
      throw StateError('Claude Code CLI is not available for protocol use.');
    }
    return result;
  }

  Future<void> _verifyLaunchInvocation({
    required CliToolInvocation invocation,
    required CliToolResult available,
    required List<String> arguments,
    required String cwd,
  }) async {
    if (!invocation.canLaunch ||
        invocation.runInShell ||
        invocation.id != CliToolId.claude ||
        invocation.workingDirectory != cwd) {
      throw StateError('Claude Code protocol launch is unsupported.');
    }
    final path = available.resolvedPath!;
    final batch = isWindowsBatchFile(path);
    final expectedArguments = batch
        ? windowsShellShimInvocation(scriptPath: path, arguments: arguments)
        : arguments;
    final executableMatches = batch
        ? p.windows.isAbsolute(invocation.executable) &&
              p.windows.basename(invocation.executable).toLowerCase() ==
                  'cmd.exe'
        : invocation.executable == path;
    if (!executableMatches ||
        expectedArguments == null ||
        jsonEncode(invocation.arguments) != jsonEncode(expectedArguments)) {
      throw StateError(
        'Claude Code executable changed during launch resolution.',
      );
    }
    final versionArguments = cliToolSpecFor(CliToolId.claude)!.versionArguments;
    final probeArguments = batch
        ? windowsShellShimInvocation(
            scriptPath: path,
            arguments: versionArguments,
          )
        : versionArguments;
    if (probeArguments == null) {
      throw StateError('Claude Code version probe launch is unsupported.');
    }
    final probe = _launchVersionProbe ?? SupervisedCliVersionProbe();
    try {
      // Probe the actual executable/shim with the launch's frozen environment.
      // Do not resolve PATH or the user override again after this probe.
      final output = await probe.run(
        executable: invocation.executable,
        arguments: List<String>.unmodifiable(probeArguments),
        workingDirectory: invocation.workingDirectory,
        environment: invocation.environment,
        runInShell: invocation.runInShell,
      );
      _ensureUsable();
      final version = output.output.trim();
      if (output.exitCode != 0 ||
          output.startFailed ||
          output.timedOut ||
          output.outputLimitExceeded ||
          version != available.version!.trim()) {
        throw StateError(
          'Claude Code launch version does not match its probe.',
        );
      }
    } finally {
      if (_launchVersionProbe == null) {
        await (probe as SupervisedCliVersionProbe).dispose();
      }
    }
  }

  void _sessionReleased(_ClaudeProtocolSession session) {
    _sessions.remove(session);
    _refreshCapabilities();
  }

  void _refreshCapabilities() {
    if (_disposed) {
      _capabilities = const ProtocolCapabilities(
        values: <ProtocolCapability>{},
      );
      return;
    }
    final values = <ProtocolCapability>{
      ProtocolCapability.createSession,
      ProtocolCapability.resumeSession,
      ProtocolCapability.sendPrompt,
      if (_sessionRootPath != null || _inventory != null)
        ProtocolCapability.listSessions,
      if (_sessions.any(
        (session) =>
            session.capabilities.supports(ProtocolCapability.interrupt),
      ))
        ProtocolCapability.interrupt,
      if (_sessions.any(
        (session) => session.capabilities.supports(
          ProtocolCapability.respondToPermission,
        ),
      ))
        ProtocolCapability.respondToPermission,
    };
    final hasVerifiedPermissionSession = _sessions.any(
      (session) =>
          session.capabilities.supports(ProtocolCapability.respondToPermission),
    );
    _capabilities = ProtocolCapabilities(
      values: Set<ProtocolCapability>.unmodifiable(values),
      permissionKinds: hasVerifiedPermissionSession
          ? const <String>{'can_use_tool'}
          : const <String>{},
    );
  }

  void _ensureSessionRef(ProtocolSessionRef session) {
    final identitySource = session.identity.sourceRef;
    final sourceKind = session.identity.sourceKind;
    if (session.providerId != providerId ||
        session.identity.hostId != hostId ||
        session.identity.providerId != providerId ||
        session.identity.sessionId != session.sessionId ||
        !_isClaudeSessionId(session.sessionId) ||
        (sourceKind != _claudeProtocolSource && sourceKind != 'claude-log') ||
        (session.sourceRef != null && session.sourceRef != identitySource)) {
      throw ArgumentError(
        'Claude session reference does not match this provider.',
      );
    }
  }

  void _ensureUsable() {
    if (_disposed) throw StateError('Claude protocol adapter is disposed.');
  }

  String _newSessionId() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  @override
  Future<void> dispose() {
    if (_disposeFuture != null) return _disposeFuture!;
    _disposed = true;
    _refreshCapabilities();
    final sessions = _sessions.toList(growable: false);
    return _disposeFuture = Future<void>.microtask(() => _dispose(sessions));
  }

  Future<void> _dispose(List<_ClaudeProtocolSession> sessions) async {
    Object? firstError;
    StackTrace? firstStack;
    await Future.wait<void>(<Future<void>>[
      for (final session in sessions)
        Future<void>.sync(session.release).catchError((
          Object error,
          StackTrace stack,
        ) {
          if (firstError == null) {
            firstError = error;
            firstStack = stack;
          }
        }),
    ]);
    _sessions.clear();
    if (firstError != null) Error.throwWithStackTrace(firstError!, firstStack!);
  }
}

class _ClaudeProtocolSession implements ProtocolSession {
  _ClaudeProtocolSession({
    required ClaudeCodeProtocolAdapter adapter,
    required ProtocolTransport transport,
    required this.identity,
    required this.cwd,
    required this.launchVersion,
    required this.initializeTimeout,
  }) : _adapter = adapter,
       _transport = transport,
       _decisionGate = ProtocolRequestDecisionGate(
         requestIds: transport is ProtocolTransportRequestIds
             ? (transport as ProtocolTransportRequestIds).requestIds
             : null,
       ) {
    _events = StreamController<ProtocolEvent>.broadcast(
      sync: true,
      onListen: () {
        if (_startupEvents.isEmpty) {
          _hasEventListener = true;
        } else {
          // A synchronous stream must not deliver data before listen returns.
          scheduleMicrotask(_onFirstEventListener);
        }
      },
    );
    _messageSubscription = _transport.messages.listen(
      _onMessage,
      onError: _onTransportError,
      onDone: _onTransportDone,
      cancelOnError: false,
    );
  }

  final ClaudeCodeProtocolAdapter _adapter;
  final ProtocolTransport _transport;
  final String cwd;
  final String launchVersion;
  final Duration initializeTimeout;
  static const int _maxBufferedStartupFrames = 256;
  static const int _maxBufferedStartupEvents = 256;
  static const int _maxBufferedStartupBytes = 2 * 1024 * 1024;
  late final StreamController<ProtocolEvent> _events;
  final Queue<Object?> _startupFrames = Queue<Object?>();
  final Queue<_BufferedClaudeEvent> _startupEvents =
      Queue<_BufferedClaudeEvent>();
  final Map<String, Completer<Map<String, Object?>>> _controlReplies =
      <String, Completer<Map<String, Object?>>>{};
  final Map<String, _ClaudePermissionBinding> _pendingPermissions =
      <String, _ClaudePermissionBinding>{};
  final ProtocolRequestDecisionGate _decisionGate;
  StreamSubscription<Object?>? _messageSubscription;
  Future<void>? _releaseFuture;
  Future<void>? _transportCloseFuture;
  int _nextControlId = 0;
  int _nextEventId = 0;
  int _startupFrameBytes = 0;
  int _startupEventBytes = 0;
  String? _streamMessageId;
  String? _lastAssistantText;
  final Map<int, StringBuffer> _streamText = <int, StringBuffer>{};
  bool _permissionControlsVerified = false;
  bool _initialized = false;
  bool _released = false;
  bool _transportEnded = false;
  bool _startupBuffering = true;
  bool _hasEventListener = false;

  @override
  final AgentSessionIdentity identity;

  bool get _canUseControlProtocol =>
      _supportsPinnedControlVersion(launchVersion);

  bool get permissionControlsVerified =>
      !_adapter._disposed &&
      !_released &&
      !_transportEnded &&
      _canUseControlProtocol &&
      _permissionControlsVerified;

  @override
  ProtocolCapabilities get capabilities {
    if (_adapter._disposed || _released || _transportEnded) {
      return const ProtocolCapabilities(values: <ProtocolCapability>{});
    }
    final values = <ProtocolCapability>{
      ProtocolCapability.resumeSession,
      ProtocolCapability.sendPrompt,
      if (_canUseControlProtocol && _permissionControlsVerified)
        ProtocolCapability.interrupt,
      if (_canUseControlProtocol && _permissionControlsVerified)
        ProtocolCapability.respondToPermission,
    };
    return ProtocolCapabilities(
      values: Set<ProtocolCapability>.unmodifiable(values),
      permissionKinds: _canUseControlProtocol && _permissionControlsVerified
          ? const <String>{'can_use_tool'}
          : const <String>{},
    );
  }

  @override
  Stream<ProtocolEvent> get events => _events.stream;

  Future<void> initialize() async {
    if (!_canUseControlProtocol) {
      _ensureActive();
      _initialized = true;
      _finishStartupInitialization();
      _ensureActive();
      return;
    }
    final requestId = RpcRequestId.string('qfli-init-${++_nextControlId}');
    final response = await _sendControlRequest(
      requestId,
      const <String, Object?>{'subtype': 'initialize', 'hooks': null},
    ).timeout(initializeTimeout);
    _ensureActive();
    _permissionControlsVerified =
        response['commands'] is List && response['output_style'] is String;
    _initialized = true;
    _finishStartupInitialization();
    _ensureActive();
  }

  @override
  Future<ProtocolHistoryPage> readRecentHistory({
    int limit = 80,
    String? beforeCursor,
  }) async {
    _ensureActive();
    ProtocolHistoryPage.validateLimit(limit);
    throw UnsupportedError(
      'Claude Code stream-json has no protocol history-page method. '
      'The transcript inventory is not a protocol history source.',
    );
  }

  @override
  Future<void> sendPrompt(String text) async {
    _ensureActive();
    if (text.trim().isEmpty) throw ArgumentError.value(text, 'text');
    await _transport.send(<String, Object?>{
      'type': 'user',
      'session_id': identity.sessionId,
      'message': <String, Object?>{'role': 'user', 'content': text},
    });
  }

  @override
  Future<void> interrupt() async {
    _ensureActive();
    if (!_initialized || !_permissionControlsVerified) {
      throw const ProtocolCapabilityException(
        ProtocolCapability.interrupt,
        'Claude Code interrupt control is unavailable for this CLI version.',
      );
    }
    final requestId = RpcRequestId.string('qfli-interrupt-${++_nextControlId}');
    await _sendControlRequest(requestId, const <String, Object?>{
      'subtype': 'interrupt',
    }).timeout(initializeTimeout);
  }

  @override
  Future<void> respond(ProtocolPermissionDecision decision) async {
    _ensureActive();
    if (!_permissionControlsVerified) {
      throw const ProtocolCapabilityException(
        ProtocolCapability.respondToPermission,
        'Claude Code permission controls are unavailable for this CLI version or schema.',
      );
    }
    final request = _pendingPermissions[decision.requestId];
    if (request == null) return;
    if (decision.decision != 'allow' && decision.decision != 'deny') return;
    final wireId = _decisionGate.consume(
      uiRequestId: decision.requestId,
      activeSession: identity,
      decision: decision.decision,
    );
    if (wireId == null) return;
    _pendingPermissions.remove(decision.requestId);
    final result = decision.decision == 'allow'
        ? <String, Object?>{'behavior': 'allow', 'updatedInput': request.input}
        : <String, Object?>{
            'behavior': 'deny',
            'message': decision.text?.trim().isNotEmpty == true
                ? decision.text!.trim()
                : 'Denied by user.',
          };
    await _transport.send(<String, Object?>{
      'type': 'control_response',
      'response': <String, Object?>{
        'subtype': 'success',
        'request_id': wireId.toJsonValue(),
        'response': result,
      },
    });
  }

  Future<Map<String, Object?>> _sendControlRequest(
    RpcRequestId wireId,
    Map<String, Object?> request,
  ) async {
    _ensureActive();
    final key = wireId.correlationKey;
    if (_controlReplies.containsKey(key)) {
      throw StateError('Claude reused an active control request ID.');
    }
    final completer = Completer<Map<String, Object?>>();
    _controlReplies[key] = completer;
    // Attach an error handler before writing: a fast child can exit during send.
    final response = completer.future.timeout(initializeTimeout);
    unawaited(
      response.then<void>((_) {}, onError: (Object _, StackTrace __) {}),
    );
    try {
      await _transport.send(<String, Object?>{
        'type': 'control_request',
        'request_id': wireId.toJsonValue(),
        'request': request,
      });
      return await response;
    } finally {
      _controlReplies.remove(key);
    }
  }

  void _onFirstEventListener() {
    if (!_events.hasListener) return;
    _hasEventListener = true;
    while (_startupEvents.isNotEmpty &&
        !_adapter._disposed &&
        !_released &&
        !_transportEnded) {
      final buffered = _startupEvents.removeFirst();
      _startupEventBytes -= buffered.byteCount;
      _events.add(buffered.event);
    }
    if (_startupEvents.isEmpty) _startupEventBytes = 0;
    if (_adapter._disposed || _released || _transportEnded) {
      _startupEvents.clear();
      _startupEventBytes = 0;
    }
  }

  void _finishStartupInitialization() {
    if (_adapter._disposed || _released || _transportEnded) return;
    _startupBuffering = false;
    while (_startupFrames.isNotEmpty &&
        !_adapter._disposed &&
        !_released &&
        !_transportEnded) {
      final frame = _startupFrames.removeFirst();
      _startupFrameBytes -= _frameSize(frame);
      _onMessage(frame);
    }
    if (_startupFrames.isEmpty) _startupFrameBytes = 0;
    if (_adapter._disposed || _released || _transportEnded)
      _startupFrames.clear();
  }

  void _onMessage(Object? value) {
    if (_adapter._disposed ||
        _released ||
        _transportEnded ||
        value is! Map<String, Object?>)
      return;
    if (value['type'] == 'control_response') {
      _handleControlResponse(value);
      return;
    }
    if (_startupBuffering) {
      final frameBytes = _frameSize(value);
      if (_startupFrames.length >= _maxBufferedStartupFrames ||
          _startupFrameBytes + _startupEventBytes + frameBytes >
              _maxBufferedStartupBytes) {
        _onTransportError(
          StateError('Claude Code startup frame buffer is full.'),
          StackTrace.current,
        );
        return;
      }
      _startupFrames.addLast(value);
      _startupFrameBytes += frameBytes;
      return;
    }
    if (value['type'] == 'control_request') {
      try {
        _handleControlRequest(value);
      } on Object catch (_, stack) {
        _onTransportError(StateError('Invalid Claude control request.'), stack);
      }
      return;
    }
    if (value['type'] == 'control_cancel_request') {
      final id = RpcRequestId.tryParse(value['request_id']);
      if (id != null) {
        final matches = _pendingPermissions.entries
            .where(
              (entry) => entry.value.wireId.correlationKey == id.correlationKey,
            )
            .map((entry) => entry.key)
            .toList(growable: false);
        for (final uiId in matches) {
          _pendingPermissions.remove(uiId);
          _decisionGate.consume(
            uiRequestId: uiId,
            activeSession: identity,
            decision: 'deny',
          );
        }
      }
      return;
    }
    final sessionId = value['session_id'];
    if (sessionId is String && sessionId != identity.sessionId) return;
    try {
      final event = _decodeMessage(value);
      if (event != null) _publish(event);
    } on Object catch (_, stack) {
      _onTransportError(
        StateError('Invalid Claude stream-json record.'),
        stack,
      );
    }
  }

  void _handleControlResponse(Map<String, Object?> frame) {
    final response = frame['response'];
    if (response is! Map<String, Object?>) return;
    final requestId = RpcRequestId.tryParse(response['request_id']);
    if (requestId == null) return;
    final completer = _controlReplies.remove(requestId.correlationKey);
    if (completer == null || completer.isCompleted) return;
    if (response['subtype'] != 'success') {
      completer.completeError(
        StateError('Claude Code control request failed.'),
      );
      return;
    }
    final payload = response['response'];
    completer.complete(
      payload is Map<String, Object?> ? payload : const <String, Object?>{},
    );
  }

  void _handleControlRequest(Map<String, Object?> frame) {
    final wireId = RpcRequestId.tryParse(frame['request_id']);
    final request = frame['request'];
    if (wireId == null || request is! Map<String, Object?>) return;
    if (request['subtype'] == 'can_use_tool') _handlePermissionRequest(frame);
  }

  void _handlePermissionRequest(Map<String, Object?> frame) {
    if (_adapter._disposed ||
        _released ||
        _transportEnded ||
        !_permissionControlsVerified ||
        frame['type'] != 'control_request')
      return;
    final wireId = RpcRequestId.tryParse(frame['request_id']);
    final request = frame['request'];
    if (wireId == null || request is! Map<String, Object?>) return;
    if (request['subtype'] != 'can_use_tool') return;
    final toolName = _optionalString(request['tool_name']);
    final toolUseId = _optionalString(request['tool_use_id']);
    final inputValue = request['input'];
    if (toolName == null || toolUseId == null || inputValue is! Map) return;
    final input = <String, Object?>{
      for (final entry in inputValue.entries)
        if (entry.key is String && _isJsonValue(entry.value))
          entry.key as String: entry.value,
    };
    final uiId = _decisionGate.register(
      wireId: wireId,
      session: identity,
      advertisedDecisions: const <String>['allow', 'deny'],
    );
    final title = _firstString(request, const ['title', 'display_name']);
    final description = _firstString(request, const [
      'description',
      'decision_reason',
    ]);
    final blockedPath = _optionalString(request['blocked_path']);
    final summary = <String>[
      title ?? toolName,
      if (description != null) description,
      if (blockedPath != null) blockedPath,
    ].join('\n');
    final eventId = 'claude-${identity.sessionId}-permission-$uiId';
    final event = AgentConversationEvent(
      id: eventId,
      kind: AgentEventKind.approval,
      text: summary,
      summary: toolName,
      toolCallId: toolUseId,
      toolName: toolName,
      detailsAvailable: true,
    );
    final transcript = TranscriptEvent(
      id: eventId,
      role: TranscriptRole.system,
      text: summary,
      requestId: uiId,
      options: const <String>['allow', 'deny'],
      conversationEvent: event,
    );
    _pendingPermissions[uiId] = _ClaudePermissionBinding(
      input: Map<String, Object?>.unmodifiable(input),
      wireId: wireId,
    );
    _publish(
      ProtocolEvent(
        conversationEvent: event,
        transcriptEvent: transcript,
        command: toolName == 'Bash' ? _optionalString(input['command']) : null,
        permissionRequest: ProtocolPermissionRequest(
          requestId: uiId,
          kind: 'can_use_tool',
          displaySummary: summary,
          decisions: const <String>['allow', 'deny'],
        ),
      ),
    );
  }

  ProtocolEvent? _decodeMessage(Map<String, Object?> frame) {
    final type = frame['type'];
    if (type == 'result') {
      final errors = frame['errors'];
      final text =
          _optionalString(frame['result']) ??
          (errors is List ? errors.whereType<String>().join('\n') : null);
      if (text == null || text.isEmpty) return null;
      if (frame['is_error'] != true && text == _lastAssistantText) return null;
      final messageId =
          _optionalString(frame['uuid']) ?? 'result-${++_nextEventId}';
      return _textEvent(
        id: 'claude-${identity.sessionId}-$messageId',
        kind: AgentEventKind.assistant,
        role: TranscriptRole.assistant,
        text: text,
        at: _timestamp(frame['timestamp']),
        status: frame['is_error'] == true
            ? AgentEventStatus.error
            : AgentEventStatus.completed,
        summary: 'result',
      );
    }
    if (type != 'user' && type != 'assistant' && type != 'stream_event')
      return null;
    if (type == 'stream_event') return _decodeStreamEvent(frame);
    final message = frame['message'];
    final envelope = message is Map<String, Object?> ? message : frame;
    final content = envelope['content'] ?? frame['content'];
    final messageId =
        _optionalString(envelope['id']) ??
        _optionalString(frame['uuid']) ??
        'message-${++_nextEventId}';
    final at = _timestamp(frame['timestamp'] ?? envelope['timestamp']);
    if (type == 'assistant') _lastAssistantText = _safeContent(content);
    if (content is String) {
      return _textEvent(
        id: 'claude-${identity.sessionId}-$messageId',
        kind: type == 'user' ? AgentEventKind.user : AgentEventKind.assistant,
        role: type == 'user' ? TranscriptRole.user : TranscriptRole.assistant,
        text: content,
        at: at,
        status: AgentEventStatus.completed,
      );
    }
    if (content is! List) return null;
    final events = <ProtocolEvent>[];
    for (var index = 0; index < content.length; index++) {
      final block = content[index];
      if (block is! Map<String, Object?>) continue;
      final event = _decodeBlock(
        type: type as String,
        sessionMessageId: messageId,
        part: index,
        block: block,
        at: at,
      );
      if (event != null) events.add(event);
    }
    if (events.isEmpty) return null;
    for (final event in events.take(events.length - 1)) {
      _publish(event);
    }
    return events.last;
  }

  ProtocolEvent? _decodeStreamEvent(Map<String, Object?> frame) {
    if (frame['parent_tool_use_id'] != null) return null;
    final raw = frame['event'];
    if (raw is! Map<String, Object?>) return null;
    if (raw['type'] == 'message_start') {
      final message = raw['message'];
      _streamMessageId = message is Map<String, Object?>
          ? _optionalString(message['id'])
          : null;
      _streamText.clear();
      return null;
    }
    final id = _streamMessageId;
    final index = raw['index'];
    if (id == null || index is! int || index < 0) return null;
    if (raw['type'] == 'content_block_start') {
      final block = raw['content_block'];
      if (block is Map<String, Object?> && block['type'] == 'text') {
        final blockText = block['text'];
        _streamText[index] = StringBuffer(blockText is String ? blockText : '');
      }
      return null;
    }
    final delta = raw['delta'];
    if (raw['type'] != 'content_block_delta' ||
        delta is! Map<String, Object?> ||
        delta['type'] != 'text_delta' ||
        delta['text'] is! String)
      return null;
    final buffer = _streamText[index];
    if (buffer == null) return null;
    buffer.write(delta['text']);
    if (buffer.length > 1024 * 1024) {
      throw const ProtocolFrameTooLargeException(1024 * 1024);
    }
    return _textEvent(
      id: 'claude-${identity.sessionId}-$id-$index',
      kind: AgentEventKind.assistant,
      role: TranscriptRole.assistant,
      text: buffer.toString(),
      at: _timestamp(frame['timestamp']),
      status: AgentEventStatus.running,
    );
  }

  ProtocolEvent? _decodeBlock({
    required String type,
    required String sessionMessageId,
    required int part,
    required Map<String, Object?> block,
    required DateTime? at,
  }) {
    final blockType = block['type'];
    final id = 'claude-${identity.sessionId}-$sessionMessageId-$part';
    if (blockType == 'text') {
      final text = _displayString(block['text']);
      if (text == null) return null;
      return _textEvent(
        id: id,
        kind: type == 'user' ? AgentEventKind.user : AgentEventKind.assistant,
        role: type == 'user' ? TranscriptRole.user : TranscriptRole.assistant,
        text: text,
        at: at,
        status: AgentEventStatus.completed,
      );
    }
    if (blockType == 'tool_use') {
      final toolName = _optionalString(block['name']);
      final toolCallId = _optionalString(block['id']);
      final inputValue = block['input'];
      if (toolName == null || inputValue is! Map) return null;
      final input = _allowlistedMap(inputValue);
      final command = toolName == 'Bash'
          ? _optionalString(input['command'])
          : null;
      final summary = _toolSummary(toolName, input, command);
      final event = AgentConversationEvent(
        id: id,
        kind: AgentEventKind.toolCall,
        text: command ?? summary,
        summary: summary,
        at: at,
        toolCallId: toolCallId,
        toolName: toolName,
        files: _fileChanges(input),
        detailsAvailable: true,
      );
      return ProtocolEvent(
        conversationEvent: event,
        transcriptEvent: TranscriptEvent(
          id: id,
          role: TranscriptRole.tool,
          text: summary,
          at: at,
          conversationEvent: event,
        ),
        command: command,
      );
    }
    if (blockType == 'tool_result') {
      final resultText = _safeContent(block['content']);
      if (resultText == null) return null;
      final toolCallId = _optionalString(block['tool_use_id']);
      final event = AgentConversationEvent(
        id: id,
        kind: AgentEventKind.toolResult,
        text: resultText,
        at: at,
        status: block['is_error'] == true
            ? AgentEventStatus.error
            : AgentEventStatus.completed,
        toolCallId: toolCallId,
        detailsAvailable: true,
      );
      return ProtocolEvent(
        conversationEvent: event,
        transcriptEvent: TranscriptEvent(
          id: id,
          role: TranscriptRole.tool,
          text: resultText,
          at: at,
          conversationEvent: event,
        ),
      );
    }
    // Thinking signatures and redacted/encrypted blocks never enter projections.
    return null;
  }

  ProtocolEvent _textEvent({
    required String id,
    required AgentEventKind kind,
    required TranscriptRole role,
    required String text,
    required DateTime? at,
    AgentEventStatus status = AgentEventStatus.unknown,
    String? summary,
  }) {
    final event = AgentConversationEvent(
      id: id,
      kind: kind,
      text: text,
      summary: summary,
      at: at,
      status: status,
    );
    return ProtocolEvent(
      conversationEvent: event,
      transcriptEvent: TranscriptEvent(
        id: id,
        role: role,
        text: text,
        at: at,
        conversationEvent: event,
      ),
    );
  }

  void _publish(ProtocolEvent event) {
    if (_adapter._disposed || _released || _transportEnded || _events.isClosed)
      return;
    if (_hasEventListener) {
      _events.add(event);
      return;
    }
    final byteCount = _eventSize(event);
    if (_startupEvents.length >= _maxBufferedStartupEvents ||
        _startupFrameBytes + _startupEventBytes + byteCount >
            _maxBufferedStartupBytes) {
      _onTransportError(
        StateError('Claude Code startup event buffer is full.'),
        StackTrace.current,
      );
      return;
    }
    _startupEvents.addLast(_BufferedClaudeEvent(event, byteCount));
    _startupEventBytes += byteCount;
  }

  int _frameSize(Object? frame) => utf8.encode(jsonEncode(frame)).length;

  int _eventSize(ProtocolEvent event) {
    final request = event.permissionRequest;
    final permissionInput = request == null
        ? null
        : _pendingPermissions[request.requestId]?.input;
    final transcript = event.transcriptEvent;
    return utf8
        .encode(
          jsonEncode(<String, Object?>{
            'conversation': event.conversationEvent.toJson(),
            if (transcript != null)
              'transcript': <String, Object?>{
                'role': transcript.role.name,
                'text': transcript.text,
                if (transcript.requestId != null)
                  'requestId': transcript.requestId,
                'options': transcript.options,
              },
            if (event.command != null) 'command': event.command,
            if (request != null)
              'permission': <String, Object?>{
                'kind': request.kind,
                'summary': request.displaySummary,
                'decisions': request.decisions,
                if (permissionInput != null) 'input': permissionInput,
              },
            if (event.questionRequest case final question?)
              'question': <String, Object?>{
                'prompt': question.prompt,
                'options': question.options,
              },
          }),
        )
        .length;
  }

  void _onTransportError(Object error, StackTrace stack) {
    if (_released || _transportEnded) return;
    final failure = StateError('Claude Code stream-json transport failed.');
    _invalidateTransport(failure);
    if (!_events.isClosed) {
      _events.addError(failure, stack);
      unawaited(_events.close());
    }
    unawaited(_closeTransport().catchError((Object _, StackTrace __) {}));
  }

  void _onTransportDone() {
    if (_released || _transportEnded) return;
    _invalidateTransport(StateError('Claude Code process exited.'));
    if (!_events.isClosed) unawaited(_events.close());
    unawaited(_closeTransport().catchError((Object _, StackTrace __) {}));
  }

  Future<void> _closeTransport() =>
      // Terminal callbacks can run inside a synchronous transport delivery.
      _transportCloseFuture ??= Future<void>.microtask(_transport.close);

  void _invalidateTransport(Object reason) {
    _transportEnded = true;
    _startupBuffering = false;
    _startupFrames.clear();
    _startupEvents.clear();
    _startupFrameBytes = 0;
    _startupEventBytes = 0;
    _permissionControlsVerified = false;
    _decisionGate.clear();
    _pendingPermissions.clear();
    for (final completer in _controlReplies.values) {
      if (!completer.isCompleted) completer.completeError(reason);
    }
    _controlReplies.clear();
    _adapter._refreshCapabilities();
  }

  void _ensureActive() {
    if (_adapter._disposed || _released || _transportEnded) {
      throw StateError('Claude Code protocol session is no longer active.');
    }
  }

  @override
  Future<void> release() {
    if (_releaseFuture != null) return _releaseFuture!;
    _released = true;
    _invalidateTransport(StateError('Claude Code session was released.'));
    return _releaseFuture = _release();
  }

  Future<void> _release() async {
    _decisionGate.clear();
    _pendingPermissions.clear();
    for (final completer in _controlReplies.values) {
      if (!completer.isCompleted) {
        completer.completeError(
          StateError('Claude Code session was released.'),
        );
      }
    }
    _controlReplies.clear();
    await _messageSubscription?.cancel();
    try {
      await _closeTransport();
    } finally {
      if (!_events.isClosed) await _events.close();
      _streamText.clear();
      _adapter._sessionReleased(this);
    }
  }
}

class _BufferedClaudeEvent {
  const _BufferedClaudeEvent(this.event, this.byteCount);

  final ProtocolEvent event;
  final int byteCount;
}

class _ClaudePermissionBinding {
  const _ClaudePermissionBinding({required this.input, required this.wireId});

  final Map<String, Object?> input;
  final RpcRequestId wireId;
}

bool _supportsPinnedControlVersion(String? version) {
  if (version == null) return false;
  return version.trim() == _verifiedControlVersion ||
      version.trim() == '$_verifiedControlVersion (Claude Code)';
}

bool _isClaudeSessionId(String value) => RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
).hasMatch(value);

String _encodeInventoryCursor(int offset) => jsonEncode(<String, Object?>{
  'kind': 'claude-file-inventory',
  'offset': offset,
});

int _decodeInventoryCursor(String? cursor) {
  if (cursor == null) return 0;
  final decoded = jsonDecode(cursor);
  if (decoded is! Map<String, Object?> ||
      decoded['kind'] != 'claude-file-inventory' ||
      decoded['offset'] is! int ||
      (decoded['offset']! as int) < 0) {
    throw const FormatException('Claude inventory cursor is invalid.');
  }
  return decoded['offset']! as int;
}

String _toolSummary(
  String toolName,
  Map<String, Object?> input,
  String? command,
) {
  if (command != null) return command;
  final path = _firstString(input, const [
    'file_path',
    'path',
    'notebook_path',
  ]);
  return path == null ? toolName : '$toolName · $path';
}

List<AgentFileChange> _fileChanges(Map<String, Object?> input) {
  final path = _firstString(input, const ['file_path', 'path']);
  if (path == null) return const <AgentFileChange>[];
  return <AgentFileChange>[AgentFileChange(path: path)];
}

Map<String, Object?> _allowlistedMap(Map<dynamic, dynamic> value) =>
    <String, Object?>{
      for (final entry in value.entries)
        if (entry.key is String && _isJsonValue(entry.value))
          entry.key as String: entry.value,
    };

String? _safeContent(Object? value) {
  if (value is String) return value;
  if (value is List) {
    final parts = <String>[];
    for (final block in value) {
      if (block is String) {
        parts.add(block);
      } else if (block is Map<String, Object?> && block['type'] == 'text') {
        final text = _optionalString(block['text']);
        if (text != null) parts.add(text);
      }
    }
    return parts.isEmpty ? null : parts.join('\n');
  }
  if (value is Map<String, Object?> && value['type'] == 'text') {
    return _optionalString(value['text']);
  }
  return null;
}

bool _isJsonValue(Object? value) =>
    value == null ||
    value is String ||
    value is bool ||
    value is num ||
    value is List ||
    value is Map;

String? _firstString(Map<String, Object?> source, List<String> keys) {
  for (final key in keys) {
    final candidate = _optionalString(source[key]);
    if (candidate != null) return candidate;
  }
  return null;
}

String? _displayString(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

String? _optionalString(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

DateTime? _timestamp(Object? value) {
  if (value is! String) return null;
  return DateTime.tryParse(value);
}
