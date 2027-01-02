import 'dart:collection';
import 'dart:convert';

import 'package:qfli_studio_core/agent_ui/models/agent_conversation_event.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_session_identity.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_result.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';

/// Protocol operations an adapter can perform for a provider session.
enum ProtocolCapability {
  listSessions,
  createSession,
  resumeSession,
  sendPrompt,
  interrupt,
  respondToPermission,
}

bool _sameStrings(List<String> left, List<String> right) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

/// Methods and exact provider permission kinds negotiated for one adapter.
class ProtocolCapabilities {
  const ProtocolCapabilities({
    required this.values,
    this.permissionKinds = const <String>{},
  });

  final Set<ProtocolCapability> values;
  final Set<String> permissionKinds;

  bool supports(ProtocolCapability value) => values.contains(value);
}

/// Opaque identity and exact source binding for one provider session.
class ProtocolSessionRef {
  const ProtocolSessionRef({
    required this.providerId,
    required this.sessionId,
    required this.cwd,
    required this.title,
    required this.identity,
    this.updatedAt,
    this.sourceRef,
  });

  final String providerId;
  final String sessionId;
  final String cwd;
  final String title;
  final AgentSessionIdentity identity;
  final DateTime? updatedAt;

  /// Exact file path when this reference came from a file inventory.
  final String? sourceRef;
}

class ProtocolSessionPage {
  const ProtocolSessionPage({
    required this.sessions,
    this.nextCursor,
    this.hasMore = false,
  });

  final List<ProtocolSessionRef> sessions;
  final String? nextCursor;
  final bool hasMore;
}

/// Provider adapter. Implementations must decode into allowlisted typed data.
abstract interface class AgentProtocolAdapter {
  String get providerId;
  ProtocolCapabilities get capabilities;
  Future<ProtocolCapabilities> initialize();
  Future<ProtocolSessionPage> listSessions({
    required String cwd,
    String? cursor,
    int limit = 80,
  });
  Future<ProtocolSession> openSession(ProtocolSessionRef session);
  Future<ProtocolSession> resumeSession(ProtocolSessionRef session);
  Future<ProtocolSession> createSession({
    required String cwd,
    String? title,
    List<String> arguments = const <String>[],
  });
  Future<void> dispose();
}

/// Optional global listing; negotiated provider capabilities still apply.
abstract interface class GlobalProtocolSessionListingAdapter {
  /// Uses [workingDirectory] only for process launch, never as a cwd filter.
  /// Omits the provider filter when [cwd] is null. A supplied [cwd] is absolute.
  /// Empty or whitespace-only directory values are invalid.
  Future<ProtocolSessionPage> listGlobalSessions({
    required String workingDirectory,
    String? cwd,
    String? cursor,
    int limit = 80,
  });
}

/// One protocol-backed view of a provider session.
abstract interface class ProtocolSession {
  AgentSessionIdentity get identity;
  ProtocolCapabilities get capabilities;

  /// Reads one bounded page in source order, oldest to newest.
  Future<ProtocolHistoryPage> readRecentHistory({
    int limit = 80,
    String? beforeCursor,
  });

  /// Live typed projections in provider source order.
  Stream<ProtocolEvent> get events;
  Future<void> sendPrompt(String text);
  Future<void> interrupt();
  Future<void> respond(ProtocolPermissionDecision decision);

  /// Releases this lease. It must not stop another view of the same session.
  Future<void> release();
}

/// Optional readiness gate for providers whose session open starts a handshake.
/// It is not inferred from executable discovery or cached version status.
abstract interface class ProtocolSessionReadiness {
  Future<void> get ready;
}

/// A user decision refers to an opaque local request key, never a wire ID.
class ProtocolPermissionDecision {
  const ProtocolPermissionDecision({
    required this.requestId,
    required this.decision,
    this.text,
  });

  final String requestId;

  /// Exact choice advertised by the provider for this request.
  final String decision;
  final String? text;
}

class ProtocolPermissionRequest {
  ProtocolPermissionRequest({
    required this.requestId,
    required this.kind,
    required this.displaySummary,
    required List<String> decisions,
  }) : decisions = List<String>.unmodifiable(decisions);

  final String requestId;
  final String kind;
  final String displaySummary;
  final List<String> decisions;
}

class ProtocolQuestionRequest {
  ProtocolQuestionRequest({
    required this.requestId,
    required this.prompt,
    required List<String> options,
  }) : options = List<String>.unmodifiable(options);

  final String requestId;
  final String prompt;
  final List<String> options;
}

/// Typed event pair. No raw provider JSON map is retained here.
class ProtocolEvent {
  ProtocolEvent({
    required AgentConversationEvent conversationEvent,
    TranscriptEvent? transcriptEvent,
    this.command,
    this.permissionRequest,
    this.questionRequest,
  }) : conversationEvent = conversationEvent,
       transcriptEvent = transcriptEvent {
    if (conversationEvent.id.isEmpty) {
      throw ArgumentError.value(conversationEvent.id, 'conversationEvent.id');
    }
    if (conversationEvent.extra.isNotEmpty ||
        conversationEvent.plan.any((step) => step.extra.isNotEmpty) ||
        conversationEvent.files.any((file) => file.extra.isNotEmpty)) {
      throw ArgumentError(
        'Protocol projections cannot retain provider extension maps.',
      );
    }
    if (transcriptEvent != null &&
        (transcriptEvent.id != conversationEvent.id ||
            transcriptEvent.at != conversationEvent.at ||
            !identical(transcriptEvent.conversationEvent, conversationEvent))) {
      throw ArgumentError(
        'TranscriptEvent must project the same event ID, time, and content instance.',
      );
    }
    final permission = permissionRequest;
    final question = questionRequest;
    if (transcriptEvent != null &&
        permission != null &&
        (transcriptEvent.requestId != permission.requestId ||
            !_sameStrings(transcriptEvent.options, permission.decisions))) {
      throw ArgumentError(
        'Transcript approval identity and options must match the typed request.',
      );
    }
    if (transcriptEvent != null &&
        question != null &&
        (transcriptEvent.requestId != question.requestId ||
            !_sameStrings(transcriptEvent.options, question.options))) {
      throw ArgumentError(
        'Transcript question identity and options must match the typed request.',
      );
    }
    if (permissionRequest != null && questionRequest != null) {
      throw ArgumentError(
        'An event cannot contain an approval and question request together.',
      );
    }
  }

  final AgentConversationEvent conversationEvent;
  final TranscriptEvent? transcriptEvent;

  /// Provider-recorded command content. Never use it as process input.
  final String? command;
  final ProtocolPermissionRequest? permissionRequest;
  final ProtocolQuestionRequest? questionRequest;

  /// True when the legacy projection has the same stable event ID and time.
  bool get hasMatchingTranscriptProjection {
    final projection = transcriptEvent?.conversationEvent;
    return projection != null &&
        projection.id == conversationEvent.id &&
        projection.at == conversationEvent.at &&
        transcriptEvent!.id == conversationEvent.id &&
        transcriptEvent!.at == conversationEvent.at;
  }
}

class ProtocolHistoryPage {
  const ProtocolHistoryPage({
    required this.events,
    this.beforeCursor,
    this.hasEarlier = false,
  });

  /// Provider source order, oldest to newest.
  final List<ProtocolEvent> events;

  /// Provider-owned exclusive cursor.
  final String? beforeCursor;
  final bool hasEarlier;

  static void validateLimit(int limit) {
    if (limit < 1 || limit > 200) {
      throw RangeError.range(limit, 1, 200, 'limit');
    }
  }
}

enum RpcRequestIdKind { string, number }

/// JSON-RPC request ID retaining its original JSON string/number type.
class RpcRequestId {
  const RpcRequestId.string(String value)
    : kind = RpcRequestIdKind.string,
      value = value;
  const RpcRequestId.number(num value)
    : kind = RpcRequestIdKind.number,
      value = value;

  final RpcRequestIdKind kind;
  final Object value;

  Object toJsonValue() => value;

  /// Type-tagged JSON prevents numeric 1 and string "1" from colliding.
  String get correlationKey => jsonEncode(<Object?>[kind.name, value]);

  static RpcRequestId? tryParse(Object? value) => switch (value) {
    final String stringId => RpcRequestId.string(stringId),
    final num numberId when numberId.isFinite => RpcRequestId.number(numberId),
    _ => null,
  };
}

/// Keeps provider request IDs private while exposing collision-safe UI keys.
abstract interface class RpcRequestIdMap {
  String register(RpcRequestId wireId);
  RpcRequestId resolve(String uiRequestId);
  void remove(String uiRequestId);
  void clear();
}

/// In-memory, transport-generation-scoped request ID mapping.
class InMemoryRpcRequestIdMap implements RpcRequestIdMap {
  InMemoryRpcRequestIdMap({this.maxOutstanding = 1024}) {
    if (maxOutstanding < 1) {
      throw RangeError.value(maxOutstanding, 'maxOutstanding');
    }
    _generation = ++_nextGeneration;
  }

  static int _nextGeneration = 0;
  late final int _generation;
  final int maxOutstanding;
  int _nextSequence = 0;
  final Map<String, RpcRequestId> _byUiId = <String, RpcRequestId>{};
  final Map<String, String> _uiIdByWireKey = <String, String>{};

  int get length => _byUiId.length;

  @override
  String register(RpcRequestId wireId) {
    final wireValue = wireId.value;
    if (wireValue is num && !wireValue.isFinite) {
      throw ArgumentError.value(wireValue, 'wireId');
    }
    if (_byUiId.length >= maxOutstanding) {
      throw StateError('Too many outstanding protocol requests.');
    }
    final wireKey = wireId.correlationKey;
    if (_uiIdByWireKey.containsKey(wireKey)) {
      throw StateError('The provider reused an active request ID.');
    }
    final uiId = 'rpc-$_generation-${++_nextSequence}';
    _byUiId[uiId] = wireId;
    _uiIdByWireKey[wireKey] = uiId;
    return uiId;
  }

  @override
  RpcRequestId resolve(String uiRequestId) {
    final requestId = _byUiId[uiRequestId];
    if (requestId == null) {
      throw StateError('Unknown or stale protocol request ID.');
    }
    return requestId;
  }

  @override
  void remove(String uiRequestId) {
    final requestId = _byUiId.remove(uiRequestId);
    if (requestId != null) _uiIdByWireKey.remove(requestId.correlationKey);
  }

  /// Invalidates all UI keys when this transport generation closes.
  @override
  void clear() {
    _byUiId.clear();
    _uiIdByWireKey.clear();
  }
}

/// Shared validation for permission and question responses.
///
/// Cross-session, unknown, stale, and unadvertised decisions return null so an
/// adapter can send no response. A valid response consumes the one-shot ID.
class ProtocolRequestDecisionGate {
  ProtocolRequestDecisionGate({RpcRequestIdMap? requestIds})
    : requestIds = requestIds ?? InMemoryRpcRequestIdMap();

  final RpcRequestIdMap requestIds;
  final Map<String, _ProtocolRequestBinding> _bindings =
      <String, _ProtocolRequestBinding>{};

  String register({
    required RpcRequestId wireId,
    required AgentSessionIdentity session,
    required Iterable<String> advertisedDecisions,
  }) {
    final decisions = Set<String>.unmodifiable(advertisedDecisions);
    if (decisions.isEmpty) {
      throw ArgumentError.value(advertisedDecisions, 'advertisedDecisions');
    }
    final uiId = requestIds.register(wireId);
    _bindings[uiId] = _ProtocolRequestBinding(session, decisions);
    return uiId;
  }

  RpcRequestId? consume({
    required String uiRequestId,
    required AgentSessionIdentity activeSession,
    required String decision,
  }) {
    final binding = _bindings[uiRequestId];
    if (binding == null ||
        binding.session != activeSession ||
        !binding.decisions.contains(decision)) {
      return null;
    }
    final wireId = _tryResolve(uiRequestId);
    if (wireId == null) {
      _bindings.remove(uiRequestId);
      return null;
    }
    _bindings.remove(uiRequestId);
    requestIds.remove(uiRequestId);
    return wireId;
  }

  RpcRequestId? _tryResolve(String uiRequestId) {
    try {
      return requestIds.resolve(uiRequestId);
    } on StateError {
      return null;
    }
  }

  /// Invalidates every pending request on transport close or session reset.
  void clear() {
    for (final uiId in _bindings.keys.toList(growable: false)) {
      requestIds.remove(uiId);
    }
    _bindings.clear();
    requestIds.clear();
  }
}

class _ProtocolRequestBinding {
  const _ProtocolRequestBinding(this.session, this.decisions);

  final AgentSessionIdentity session;
  final Set<String> decisions;
}

/// A started provider process or remote JSON-RPC peer.
abstract interface class ProtocolTransport {
  Stream<Object?> get messages;
  Stream<String> get stderr;
  Future<int> get exitCode;
  Future<void> send(Object jsonValue);
  Future<Object?> request(String method, {Object? params});
  Future<void> close();
}

abstract interface class ProtocolTransportRequestIds {
  RpcRequestIdMap get requestIds;
}

abstract interface class ProtocolTransportFactory {
  Future<ProtocolTransport> start({required CliToolInvocation invocation});
}

/// Adapter lookup is keyed by provider and a verified launch definition.
abstract interface class AgentProtocolRegistry {
  AgentProtocolAdapter? adapterFor({
    required String providerId,
    required String executable,
  });
}

enum ProtocolOpenMode { open, resume }

/// Exact runtime-sharing key. Arguments are fixed launch arguments only.
class ProtocolSessionKey {
  const ProtocolSessionKey({
    required this.providerId,
    required this.executable,
    required this.arguments,
    required this.cwd,
    required this.sessionId,
  });

  final String providerId;
  final String executable;
  final List<String> arguments;
  final String cwd;
  final String sessionId;

  /// Snapshot suitable for a map key even if the caller later mutates [arguments].
  String get valueKey =>
      jsonEncode(<Object?>[providerId, executable, arguments, cwd, sessionId]);
}

abstract interface class ProtocolSessionPool {
  Future<ProtocolSession> acquire({
    required ProtocolSessionKey key,
    required AgentProtocolAdapter adapter,
    required ProtocolSessionRef session,
    required ProtocolOpenMode mode,
  });
  Future<void> dispose();
}

class ProtocolCapabilityException implements Exception {
  const ProtocolCapabilityException(this.capability, [this.message]);

  final ProtocolCapability capability;
  final String? message;

  @override
  String toString() =>
      message ?? 'Protocol capability ${capability.name} is unavailable.';
}

class ProtocolFrameTooLargeException implements Exception {
  const ProtocolFrameTooLargeException(this.maxBytes);

  final int maxBytes;

  @override
  String toString() => 'Protocol JSON line exceeded $maxBytes bytes.';
}

class ProtocolReplayOverflowException implements Exception {
  const ProtocolReplayOverflowException(this.maxBufferedEvents);

  final int maxBufferedEvents;

  @override
  String toString() =>
      'Protocol replay exceeded its $maxBufferedEvents-event buffer.';
}

class ProtocolRpcException implements Exception {
  const ProtocolRpcException({required this.code, required this.message});

  final num? code;
  final String message;

  @override
  String toString() =>
      'Protocol RPC error${code == null ? '' : ' $code'}: $message';
}

final RegExp _kAnsiEscapeSequence = RegExp(
  r'\x1B(?:\[[0-9;?]*[ -/]*[@-~]|\][^\x07\x1B]*(?:\x07|\x1B\\)|[@-Z\\-_])',
);

final RegExp _kControlChars = RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]');

String _sanitizeStderrLine(String raw) {
  final stripped = raw
      .replaceAll(_kAnsiEscapeSequence, '')
      .replaceAll(_kControlChars, '')
      .replaceAll('\r', '')
      .replaceAll('\t', ' ')
      .trim();
  return stripped;
}

String _truncateUtf8Prefix(String value, int maxBytes) {
  final encoded = utf8.encode(value);
  if (encoded.length <= maxBytes) return value;
  if (maxBytes <= 0) return '';
  if (maxBytes < 4) {
    final buffer = StringBuffer();
    var used = 0;
    for (final rune in value.runes) {
      final char = String.fromCharCode(rune);
      final bytes = utf8.encode(char).length;
      if (used + bytes > maxBytes) break;
      buffer.write(char);
      used += bytes;
    }
    return buffer.toString();
  }
  const ellipsis = '…';
  final budget = maxBytes - 3; // '…' is 3 UTF-8 bytes.
  final buffer = StringBuffer();
  var used = 0;
  for (final rune in value.runes) {
    final char = String.fromCharCode(rune);
    final bytes = utf8.encode(char).length;
    if (used + bytes > budget) break;
    buffer.write(char);
    used += bytes;
  }
  buffer.write(ellipsis);
  return buffer.toString();
}

/// Cleans ANSI/control characters and blank lines from a diagnostic string,
/// keeping the most recent tail within [maxChars].
String? sanitizeProtocolDiagnostic(String? raw, {int maxChars = 1024}) {
  if (raw == null || raw.isEmpty) return null;
  final lines = <String>[];
  for (final part in const LineSplitter().convert(raw)) {
    final cleaned = _sanitizeStderrLine(part);
    if (cleaned.isNotEmpty) lines.add(cleaned);
  }
  if (lines.isEmpty) return null;
  final joined = lines.join('\n');
  if (joined.length <= maxChars) return joined;
  if (maxChars <= 1) return joined.substring(joined.length - maxChars);
  return '…${joined.substring(joined.length - (maxChars - 1))}';
}

/// Bounded ring buffer retaining the most recent sanitized stderr lines.
class ProtocolStderrRingBuffer {
  ProtocolStderrRingBuffer({
    this.maxLines = defaultMaxLines,
    this.maxBytes = defaultMaxBytes,
  }) {
    if (maxLines < 1) throw RangeError.value(maxLines, 'maxLines');
    if (maxBytes < 1) throw RangeError.value(maxBytes, 'maxBytes');
  }

  static const int defaultMaxLines = 20;
  static const int defaultMaxBytes = 4 * 1024;

  final int maxLines;
  final int maxBytes;
  final Queue<_BufferedStderrLine> _lines = Queue<_BufferedStderrLine>();
  int _totalBytes = 0;

  void addLine(String rawLine) {
    for (final part in const LineSplitter().convert(rawLine)) {
      _addSingleLine(part);
    }
  }

  void _addSingleLine(String rawLine) {
    final cleaned = _sanitizeStderrLine(rawLine);
    if (cleaned.isEmpty) return;
    final bounded = _truncateUtf8Prefix(cleaned, maxBytes);
    if (bounded.isEmpty) return;
    final byteCount = utf8.encode(bounded).length;
    final separatorBytes = _lines.isEmpty ? 0 : 1;
    _lines.addLast(_BufferedStderrLine(bounded, byteCount));
    _totalBytes += byteCount + separatorBytes;
    while (_lines.length > maxLines || _totalBytes > maxBytes) {
      final removed = _lines.removeFirst();
      _totalBytes -= removed.byteCount;
      if (_lines.isNotEmpty) {
        _totalBytes -= 1; // Remove newline separator for the evicted line.
      }
      if (_totalBytes < 0) _totalBytes = 0;
    }
  }

  String? snapshot() {
    if (_lines.isEmpty) return null;
    return _lines.map((entry) => entry.text).join('\n');
  }

  void clear() {
    _lines.clear();
    _totalBytes = 0;
  }
}

class _BufferedStderrLine {
  const _BufferedStderrLine(this.text, this.byteCount);

  final String text;
  final int byteCount;
}

class ProtocolProcessExitException implements Exception {
  const ProtocolProcessExitException(this.exitCode, {this.stderrTail});

  final int exitCode;
  final String? stderrTail;

  @override
  String toString() {
    final base = 'Protocol process exited with code $exitCode.';
    final detail = sanitizeProtocolDiagnostic(stderrTail);
    if (detail == null) return base;
    return '$base stderr: $detail';
  }
}
