import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:qfli_studio_core/harness/cli_tools/cli_tool_result.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_spec.dart';
import 'package:qfli_studio_core/services/process_supervisor.dart';

import 'protocol_types.dart';

export 'protocol_types.dart'
    show
        ProtocolTransport,
        ProtocolTransportFactory,
        ProtocolTransportRequestIds,
        ProtocolTurnRequestTransport,
        ProtocolFrameTooLargeException,
        ProtocolProcessExitException,
        ProtocolRpcException,
        RpcRequestId,
        RpcRequestIdKind,
        RpcRequestIdMap,
        InMemoryRpcRequestIdMap;

/// Starts only children owned by the supplied supervisor. A stale discovery
/// result cannot be passed here: the host supplies a freshly resolved invocation.
class SupervisedProtocolTransportFactory implements ProtocolTransportFactory {
  SupervisedProtocolTransportFactory({
    required ProcessSupervisor supervisor,
    this.maxFrameBytes = ProtocolJsonLineTransport.defaultMaxFrameBytes,
    this.maxStderrLineBytes =
        ProtocolJsonLineTransport.defaultMaxStderrLineBytes,
    this.maxBufferedMessages = 256,
    this.maxBufferedBytes = 2 * 1024 * 1024,
    this.maxPendingRequests = 256,
    this.startupTimeout = const Duration(seconds: 15),
    this.requestTimeout = const Duration(seconds: 30),
    this.writeTimeout = const Duration(seconds: 10),
  }) : _supervisor = supervisor {
    for (final value in <int>[
      maxFrameBytes,
      maxStderrLineBytes,
      maxBufferedMessages,
      maxBufferedBytes,
      maxPendingRequests,
    ]) {
      if (value < 1) throw RangeError.value(value, 'protocol bound');
    }
    for (final value in <Duration>[
      startupTimeout,
      requestTimeout,
      writeTimeout,
    ]) {
      if (value <= Duration.zero)
        throw ArgumentError('Timeout must be positive.');
    }
  }

  final ProcessSupervisor _supervisor;
  final int maxFrameBytes;
  final int maxStderrLineBytes;
  final int maxBufferedMessages;
  final int maxBufferedBytes;
  final int maxPendingRequests;
  final Duration startupTimeout;
  final Duration requestTimeout;
  final Duration writeTimeout;

  @override
  Future<ProtocolTransport> start({
    required CliToolInvocation invocation,
  }) async {
    if (invocation.support != CliInvocationSupport.supported) {
      throw StateError(
        'The command shim is not safe for this protocol invocation.',
      );
    }
    ProtocolJsonLineTransport? transport;
    final starting = _supervisor.start(
      invocation.executable,
      List<String>.of(invocation.arguments, growable: false),
      workingDirectory: invocation.workingDirectory,
      environment: Map<String, String>.of(invocation.environment),
      includeParentEnvironment: false,
      runInShell: invocation.runInShell,
      mode: ProcessStartMode.normal,
      onRegistered: (process) {
        // Subscriptions are installed before the starter can attach a child.
        transport = ProtocolJsonLineTransport._(
          process,
          maxFrameBytes: maxFrameBytes,
          maxStderrLineBytes: maxStderrLineBytes,
          maxBufferedMessages: maxBufferedMessages,
          maxBufferedBytes: maxBufferedBytes,
          maxPendingRequests: maxPendingRequests,
          requestTimeout: requestTimeout,
          writeTimeout: writeTimeout,
        );
      },
    );
    try {
      await starting.timeout(startupTimeout);
      return transport!;
    } on TimeoutException {
      transport?._abandonStartup();
      throw TimeoutException(
        'Protocol process startup timed out.',
        startupTimeout,
      );
    } catch (_) {
      // failToStart closes both registered streams and completes exitCode with
      // the same error. No transport is returned and the exact owned handle
      // still follows the supervisor's failed-start cleanup path.
      transport?._abandonStartup();
      rethrow;
    }
  }
}

/// Bounded source-ordered JSONL over one app-owned child. Raw records remain
/// inside this transport/adapter boundary and are never logged or persisted.
class ProtocolJsonLineTransport
    implements
        ProtocolTransport,
        ProtocolTransportRequestIds,
        ProtocolTurnRequestTransport {
  ProtocolJsonLineTransport._(
    this._process, {
    required this.maxFrameBytes,
    required this.maxStderrLineBytes,
    required this.maxBufferedMessages,
    required this.maxBufferedBytes,
    required this.maxPendingRequests,
    required this.requestTimeout,
    required this.writeTimeout,
  }) : _stdoutBuffer = Uint8List(maxFrameBytes),
       _stderrBuffer = Uint8List(maxStderrLineBytes) {
    _messages = StreamController<Object?>.broadcast(
      sync: true,
      onListen: () => scheduleMicrotask(_drainStartupMessages),
    );
    _stderr = StreamController<String>.broadcast(
      sync: true,
      onListen: () => scheduleMicrotask(_drainStartupStderr),
    );
    _stdoutSubscription = _process.stdout.listen(
      _onStdout,
      onError: (Object error, StackTrace stack) =>
          _fail(StateError('Protocol stdout stream failed.'), stack),
      onDone: _stdoutDone,
    );
    _stderrSubscription = _process.stderr.listen(
      _onStderr,
      onError: (Object error, StackTrace stack) {
        if (!_stderr.isClosed) {
          _stderr.addError(StateError('Protocol stderr stream failed.'), stack);
        }
      },
      onDone: _stderrDone,
    );
    unawaited(_watchExit());
  }

  static const int defaultMaxFrameBytes = 1024 * 1024;
  static const int defaultMaxStderrLineBytes = 16 * 1024;

  final ManagedProcess _process;
  final int maxFrameBytes;
  final int maxStderrLineBytes;
  final int maxBufferedMessages;
  final int maxBufferedBytes;
  final int maxPendingRequests;
  final Duration requestTimeout;
  final Duration writeTimeout;
  final Uint8List _stdoutBuffer;
  final Uint8List _stderrBuffer;
  late final StreamController<String> _stderr;
  final Queue<String> _startupStderr = Queue<String>();
  final Queue<_TransportNotice> _startupMessages = Queue<_TransportNotice>();
  final Map<String, _PendingRpc> _pending = <String, _PendingRpc>{};
  final InMemoryRpcRequestIdMap _requestIds = InMemoryRpcRequestIdMap();
  late final StreamController<Object?> _messages;
  StreamSubscription<List<int>>? _stdoutSubscription;
  StreamSubscription<List<int>>? _stderrSubscription;
  Future<void> _writeTail = Future<void>.value();
  Future<void>? _closeFuture;
  int _stdoutLength = 0;
  int _stderrLength = 0;
  int _startupBytes = 0;
  int _startupStderrBytes = 0;
  int _nextRequest = 0;
  bool _discardStderrLine = false;
  bool _startupDrained = false;
  bool _startupStderrDrained = false;
  bool _startupStderrOverflowed = false;
  bool _closeMessagesWhenDrained = false;
  bool _closeStderrWhenDrained = false;
  bool _startupAbandoned = false;
  bool _closing = false;
  bool _exited = false;
  Object? _failure;

  @override
  Stream<Object?> get messages => _messages.stream;
  @override
  Stream<String> get stderr => _stderr.stream;
  @override
  Future<int> get exitCode => _process.exitCode;
  @override
  RpcRequestIdMap get requestIds => _requestIds;

  @override
  Future<void> send(Object jsonValue) async {
    _ensureOpen();
    final encoded = utf8.encode('${jsonEncode(jsonValue)}\n');
    if (encoded.length - 1 > maxFrameBytes) {
      throw ProtocolFrameTooLargeException(maxFrameBytes);
    }
    final writing = _writeTail.then<void>((_) async {
      _ensureOpen();
      _process.stdin.add(encoded);
      await _process.stdin.flush().timeout(writeTimeout);
    });
    // Each caller observes its own error; the serialization lane remains usable
    // long enough to reject following writes without an unhandled Future error.
    _writeTail = writing.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    try {
      await writing;
    } catch (error, stack) {
      _fail(StateError('Protocol stdin write failed.'), stack);
      rethrow;
    }
  }

  @override
  Future<Object?> request(String method, {Object? params}) =>
      _request(method, params: params, timeout: requestTimeout);

  /// No local deadline: a turn settles only on its matching response/error,
  /// transport close or owned-child exit. Cancellation is a separate frame and
  /// never fabricates a successful turn result.
  @override
  Future<Object?> requestTurn(String method, {Object? params}) =>
      _request(method, params: params, timeout: null);

  Future<Object?> _request(
    String method, {
    Object? params,
    required Duration? timeout,
  }) {
    _ensureOpen();
    if (_pending.length >= maxPendingRequests) {
      return Future<Object?>.error(
        StateError('Too many outstanding protocol requests.'),
      );
    }
    final wireId = RpcRequestId.number(++_nextRequest);
    final key = wireId.correlationKey;
    final pending = _PendingRpc();
    _pending[key] = pending;
    if (timeout != null) {
      pending.timer = Timer(timeout, () {
        if (identical(_pending[key], pending)) {
          _pending.remove(key);
          pending.completeError(
            TimeoutException('Protocol request timed out.', timeout),
          );
        }
      });
    }
    unawaited(
      send(<String, Object?>{
        'jsonrpc': '2.0',
        'id': wireId.toJsonValue(),
        'method': method,
        if (params != null) 'params': params,
      }).then<void>(
        (_) {},
        onError: (Object error, StackTrace stack) {
          if (identical(_pending[key], pending)) {
            _pending.remove(key);
            pending.completeError(
              StateError('Protocol request write failed.'),
              stack,
            );
          }
        },
      ),
    );
    return pending.completer.future;
  }

  void _onStdout(List<int> bytes) {
    if (_failure != null || _exited) return;
    for (final byte in bytes) {
      if (byte == 0x0a) {
        _decodeLine();
        if (_failure != null) return;
      } else if (_stdoutLength >= maxFrameBytes) {
        _stdoutLength = 0;
        _fail(
          ProtocolFrameTooLargeException(maxFrameBytes),
          StackTrace.current,
        );
        return;
      } else {
        _stdoutBuffer[_stdoutLength++] = byte;
      }
    }
  }

  void _decodeLine() {
    var length = _stdoutLength;
    _stdoutLength = 0;
    if (length > 0 && _stdoutBuffer[length - 1] == 0x0d) --length;
    if (length == 0) return;
    Object? decoded;
    try {
      decoded = jsonDecode(
        utf8.decode(Uint8List.sublistView(_stdoutBuffer, 0, length)),
      );
    } on FormatException {
      // Decoder FormatException.source can contain encrypted/private fields.
      // Never forward that exception or its raw payload to a log/UI boundary.
      _fail(
        const FormatException('Malformed protocol JSON line.'),
        StackTrace.current,
      );
      return;
    }
    _correlate(decoded);
    _publish(_TransportNotice.value(decoded, length));
  }

  void _correlate(Object? decoded) {
    if (decoded is! Map<String, Object?> ||
        decoded.containsKey('method') ||
        (!decoded.containsKey('result') && !decoded.containsKey('error'))) {
      return;
    }
    final id = RpcRequestId.tryParse(decoded['id']);
    if (id == null) return;
    final pending = _pending.remove(id.correlationKey);
    if (pending == null) return; // Unknown/late/type-mismatched response.
    if (decoded.containsKey('error')) {
      final rawError = decoded['error'];
      final code = rawError is Map<String, Object?> ? rawError['code'] : null;
      // Provider error.data/message can contain private payload. Keep only the
      // bounded numeric code and a stable diagnostic at the common boundary.
      pending.completeError(
        ProtocolRpcException(
          code: code is num && code.isFinite ? code : null,
          message: 'Provider rejected the protocol request.',
        ),
      );
    } else {
      pending.complete(decoded['result']);
    }
  }

  void _publish(_TransportNotice notice) {
    if (_messages.isClosed || _startupAbandoned) return;
    if (_startupDrained) {
      _deliver(notice);
      return;
    }
    if (_startupMessages.length >= maxBufferedMessages ||
        _startupBytes + notice.byteCount > maxBufferedBytes) {
      _startupMessages.clear();
      _startupBytes = 0;
      final error = ProtocolTransportBufferOverflowException(
        maxBufferedMessages,
        maxBufferedBytes,
      );
      _failure = error;
      _startupMessages.add(_TransportNotice.error(error, StackTrace.current));
      _failPending(error);
      _requestIds.clear();
      _cancelAfterFailure();
      return;
    }
    _startupMessages.add(notice);
    _startupBytes += notice.byteCount;
  }

  void _drainStartupMessages() {
    if (_startupDrained || !_messages.hasListener || _messages.isClosed) return;
    while (_startupMessages.isNotEmpty && _messages.hasListener) {
      final notice = _startupMessages.removeFirst();
      _startupBytes -= notice.byteCount;
      _deliver(notice);
    }
    if (_startupMessages.isEmpty) {
      _startupDrained = true;
      _startupBytes = 0;
      if (_closeMessagesWhenDrained && !_messages.isClosed) {
        unawaited(_messages.close());
      }
    }
  }

  void _deliver(_TransportNotice notice) {
    if (notice.error != null) {
      _messages.addError(notice.error!, notice.stack);
    } else {
      _messages.add(notice.value);
    }
  }

  void _stdoutDone() {
    if (_stdoutLength > 0 && _failure == null) _decodeLine();
  }

  void _onStderr(List<int> bytes) {
    if (_stderr.isClosed) return;
    for (final byte in bytes) {
      if (_discardStderrLine) {
        if (byte == 0x0a) _discardStderrLine = false;
      } else if (byte == 0x0a) {
        _emitStderr();
      } else if (_stderrLength >= maxStderrLineBytes) {
        _stderrLength = 0;
        _discardStderrLine = true;
        _publishStderr('[stderr line exceeded its display bound]');
      } else {
        _stderrBuffer[_stderrLength++] = byte;
      }
    }
  }

  void _emitStderr() {
    var length = _stderrLength;
    _stderrLength = 0;
    if (length > 0 && _stderrBuffer[length - 1] == 0x0d) --length;
    if (length > 0 && !_stderr.isClosed) {
      _publishStderr(
        utf8.decode(
          Uint8List.sublistView(_stderrBuffer, 0, length),
          allowMalformed: true,
        ),
      );
    }
  }

  void _publishStderr(String line) {
    if (_stderr.isClosed || _startupAbandoned) return;
    if (_startupStderrDrained) {
      _stderr.add(line);
      return;
    }
    if (_startupStderrOverflowed) return;
    final bytes = utf8.encode(line).length;
    if (_startupStderr.length >= maxBufferedMessages ||
        _startupStderrBytes + bytes > maxBufferedBytes) {
      _startupStderr.clear();
      _startupStderrBytes = 0;
      _startupStderrOverflowed = true;
      _startupStderr.add('[stderr startup buffer exceeded its display bound]');
      return;
    }
    _startupStderr.add(line);
    _startupStderrBytes += bytes;
  }

  void _drainStartupStderr() {
    if (_startupStderrDrained || !_stderr.hasListener || _stderr.isClosed)
      return;
    while (_startupStderr.isNotEmpty && _stderr.hasListener) {
      _stderr.add(_startupStderr.removeFirst());
    }
    if (_startupStderr.isEmpty) {
      _startupStderrBytes = 0;
      _startupStderrDrained = true;
      if (_closeStderrWhenDrained && !_stderr.isClosed) {
        unawaited(_stderr.close());
      }
    }
  }

  void _stderrDone() {
    if (_stderrLength > 0) _emitStderr();
  }

  void _fail(Object error, StackTrace stack) {
    if (_failure != null) return;
    _failure = error;
    _publish(_TransportNotice.error(error, stack));
    _failPending(error, stack);
    _requestIds.clear();
    _cancelAfterFailure();
  }

  void _cancelAfterFailure() {
    unawaited(
      close().catchError((Object error, StackTrace stack) {
        // Failed cancellation is not successful cleanup. The supervisor retains
        // this exact process and its background observer continues draining it.
        if (!_messages.isClosed) {
          _publish(
            _TransportNotice.error(
              StateError('Owned protocol process cleanup did not complete.'),
              stack,
            ),
          );
        }
      }),
    );
  }

  Future<void> _watchExit() async {
    try {
      final code =
          await _process.exitCode; // Supervisor also drains both pipes.
      final unexpected = !_closing && (code != 0 || _pending.isNotEmpty);
      final error = ProtocolProcessExitException(code);
      _failPending(error);
      if (unexpected)
        _publish(_TransportNotice.error(error, StackTrace.current));
    } catch (error, stack) {
      final failure = StateError(
        'Owned protocol process exit could not be observed.',
      );
      _failPending(failure, stack);
      _publish(_TransportNotice.error(failure, stack));
    } finally {
      _exited = true;
      _requestIds.clear();
      _closeStderrWhenDrained = true;
      if (_startupStderrDrained || _startupStderr.isEmpty) {
        if (!_stderr.isClosed) unawaited(_stderr.close());
      }
      _closeMessagesWhenDrained = true;
      if (_startupDrained || _startupMessages.isEmpty) {
        if (!_messages.isClosed) unawaited(_messages.close());
      }
    }
  }

  void _failPending(Object error, [StackTrace? stack]) {
    final pending = _pending.values.toList(growable: false);
    _pending.clear();
    for (final request in pending) {
      request.completeError(error, stack);
    }
  }

  void _abandonStartup() {
    if (_startupAbandoned) return;
    _startupAbandoned = true;
    _startupMessages.clear();
    _startupStderr.clear();
    _startupBytes = 0;
    _startupStderrBytes = 0;
    _requestIds.clear();
    // Do not await a starter that has not completed. cancel() retains the
    // registered ownership and acts on only this child once attach completes.
    unawaited(close().catchError((Object error, StackTrace stack) {}));
  }

  void _ensureOpen() {
    if (_closing || _exited || _failure != null) {
      throw StateError('Protocol transport is closed.');
    }
  }

  @override
  Future<void> close() {
    if (_closeFuture != null) return _closeFuture!;
    _closing = true;
    _requestIds.clear();
    _failPending(StateError('Protocol transport closed.'));
    return _closeFuture = _closeOwnedChild();
  }

  Future<void> _closeOwnedChild() async {
    await _process.cancel();
    // Leave stdout/stderr subscribed until actual owned-child exit/drain. If
    // cancel throws, these observers remain active rather than claiming exit.
    await _stdoutSubscription?.cancel();
    await _stderrSubscription?.cancel();
    _stdoutSubscription = null;
    _stderrSubscription = null;
  }
}

class _PendingRpc {
  final Completer<Object?> completer = Completer<Object?>();
  Timer? timer;

  void complete(Object? value) {
    timer?.cancel();
    if (!completer.isCompleted) completer.complete(value);
  }

  void completeError(Object error, [StackTrace? stack]) {
    timer?.cancel();
    if (!completer.isCompleted)
      completer.completeError(error, stack ?? StackTrace.current);
  }
}

class _TransportNotice {
  const _TransportNotice.value(this.value, this.byteCount)
    : error = null,
      stack = null;
  const _TransportNotice.error(this.error, this.stack)
    : value = null,
      byteCount = 0;

  final Object? value;
  final Object? error;
  final StackTrace? stack;
  final int byteCount;
}

class ProtocolTransportBufferOverflowException implements Exception {
  const ProtocolTransportBufferOverflowException(
    this.maxMessages,
    this.maxBytes,
  );

  final int maxMessages;
  final int maxBytes;

  @override
  String toString() =>
      'Protocol startup buffer exceeded $maxMessages records or $maxBytes bytes.';
}
