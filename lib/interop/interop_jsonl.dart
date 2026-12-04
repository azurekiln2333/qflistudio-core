/// Bounded Android JSONL decoding and a caller over an injected supervisor port.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'src/strict_json.dart';
import 'toolchain_protocol.dart';

/// A decoder owns one session only. It never buffers an unbounded line or log.
class ToolchainJsonlDecoder {
  ToolchainJsonlDecoder({
    required this.sessionId,
    required this.lease,
    required this.limits,
    this.action,
    Set<String>? artifactTypes,
    Set<String> programArtifactTypes = const {},
  }) : artifactTypes = artifactTypes == null
           ? null
           : Set.unmodifiable(artifactTypes),
       programArtifactTypes = Set.unmodifiable(programArtifactTypes),
       _line = Uint8List(limits.eventLineBytes) {
    if (!isToolchainSessionId(sessionId)) {
      throw ArgumentError.value(
        sessionId,
        'sessionId',
        'Expected 32 lowercase hex characters',
      );
    }
    if (programArtifactTypes.any(
      (type) =>
          !RegExp(r'^[a-z][a-z0-9-]{0,47}$').hasMatch(type) ||
          _nonProgramTypes.contains(type),
    )) {
      throw ArgumentError.value(
        programArtifactTypes,
        'programArtifactTypes',
        'Expected only program type tokens',
      );
    }
  }

  static const _nonProgramTypes = {
    'diagnostics',
    'query-result',
    'formatted-document',
    'html-document',
  };
  final String sessionId;
  final ToolchainLease lease;
  final ToolchainProtocolLimits limits;
  final ToolchainAction? action;
  final Set<String>? artifactTypes;

  /// Additional program output classifications from a trusted negotiated profile.
  /// This never authorizes using an artifact as a later run's input.
  final Set<String> programArtifactTypes;
  final Uint8List _line;
  int _lineLength = 0;
  int _transportBytes = 0;
  int _eventCount = 0;
  int _retainedBytes = 0;
  int _artifactBytes = 0;
  bool _previewSeen = false;
  bool _finished = false;
  bool _failed = false;
  bool _outputTruncated = false;
  ToolchainTerminalEvent? _terminal;
  final _stdout = StringBuffer();
  final _stderr = StringBuffer();
  final _diagnostics = StringBuffer();
  final _artifacts = <ToolchainArtifact>[];
  final _artifactIds = <String>{};
  final _artifactPaths = <String>{};

  int get transportBytes => _transportBytes;
  int get eventCount => _eventCount;
  int get retainedOutputBytes => _retainedBytes;
  bool get outputTruncated =>
      _outputTruncated || (_terminal?.outputTruncated ?? false);
  bool get accepted => _eventCount > 0;
  ToolchainTerminalEvent? get terminal => _terminal;
  String get stdout => _stdout.toString();
  String get stderr => _stderr.toString();
  String get diagnostics => _diagnostics.toString();
  List<ToolchainArtifact> get artifacts => List.unmodifiable(_artifacts);

  List<ToolchainEvent> add(List<int> bytes) {
    _ensureOpen();
    final events = <ToolchainEvent>[];
    try {
      for (final byte in bytes) {
        if (byte < 0 || byte > 255) _fail('Non-byte input');
        if (_terminal != null) _fail('Bytes after terminal');
        if (_transportBytes == ToolchainProtocolLimits.maxTransportBytes) {
          _fail(
            'Serialized transport limit exceeded',
            ToolchainErrorCode.outputLimit,
          );
        }
        _transportBytes++;
        if (_lineLength == limits.eventLineBytes - 1 && byte != 10) {
          _fail('Frame limit exceeded', ToolchainErrorCode.outputLimit);
        }
        if (byte == 10) {
          if (_lineLength == 0) _fail('Blank JSONL frame');
          final event = _decodeLine(
            Uint8List.sublistView(_line, 0, _lineLength),
          );
          _lineLength = 0;
          events.add(event);
        } else {
          _line[_lineLength++] = byte;
        }
      }
    } on FormatException {
      _fail('Invalid UTF-8 or JSON frame');
    } on ToolchainProtocolException {
      _failed = true;
      rethrow;
    }
    return events;
  }

  /// Raw driver diagnostics share the decoded-output budget, never JSONL state.
  /// Supply incrementally decoded text; invalid diagnostic bytes may be replaced.
  void addDiagnostics(String text) {
    _diagnostics.write(_retain(text));
  }

  ToolchainEvent _decodeLine(List<int> bytes) {
    if (_eventCount == ToolchainProtocolLimits.maxEvents) {
      _fail('Event count limit exceeded', ToolchainErrorCode.outputLimit);
    }
    final value = parseStrictJsonBytes(bytes);
    if (value is! StrictJsonObject) _fail('Frame is not an object');
    final object = value;
    if (toolchainJsonString(object['protocol']) != kToolchainProtocol ||
        toolchainJsonString(object['sessionId']) != sessionId ||
        toolchainJsonInteger(
              object['seq'],
              1,
              ToolchainProtocolLimits.maxEvents,
            ) !=
            _eventCount + 1) {
      _fail('Protocol, session or sequence mismatch');
    }
    final wire = toolchainJsonString(object['event']);
    final kind = ToolchainEventKind.values
        .where((kind) => kind.wire == wire)
        .firstOrNull;
    if (kind == null) _fail('Unknown event');
    if ((_eventCount == 0) != (kind == ToolchainEventKind.accepted)) {
      _fail('Accepted must be first and unique');
    }
    const common = {'protocol', 'sessionId', 'seq', 'event'};
    final seq = _eventCount + 1;
    late final ToolchainEvent event;
    switch (kind) {
      case ToolchainEventKind.accepted:
        {
          toolchainJsonObject(object, {...common, 'lease'});
          final received = ToolchainLease.fromJson(object['lease']);
          if (received != lease) _fail('Lease mismatch');
          event = ToolchainAcceptedEvent(sessionId, seq, received);
          break;
        }
      case ToolchainEventKind.stdout:
      case ToolchainEventKind.stderr:
        {
          toolchainJsonObject(object, {...common, 'text'});
          final text = _text(object['text']);
          final retained = _retain(text);
          (kind == ToolchainEventKind.stdout ? _stdout : _stderr).write(
            retained,
          );
          event = ToolchainTextEvent(sessionId, seq, kind, retained);
          break;
        }
      case ToolchainEventKind.artifact:
        {
          toolchainJsonObject(object, {...common, 'artifact'});
          final artifact = ToolchainArtifact.fromJson(object['artifact']);
          if (_artifacts.length == limits.artifactFiles ||
              artifact.size > limits.artifactBytes - _artifactBytes) {
            _fail('Artifact limits exceeded', ToolchainErrorCode.outputLimit);
          }
          if ((artifact.abi != 'none' && artifact.abi != lease.abi) ||
              (artifactTypes != null &&
                  !artifactTypes!.contains(artifact.type)) ||
              _artifactIds.contains(artifact.id) ||
              _artifactPaths.any(
                (path) =>
                    path == artifact.path ||
                    path.startsWith('${artifact.path}/') ||
                    artifact.path.startsWith('$path/'),
              )) {
            _fail('Artifact identity, path, ABI or type mismatch');
          }
          _artifactIds.add(artifact.id);
          _artifactPaths.add(artifact.path);
          _artifacts.add(artifact);
          _artifactBytes += artifact.size;
          event = ToolchainArtifactEvent(sessionId, seq, artifact);
          break;
        }
      case ToolchainEventKind.previewReady:
        {
          toolchainJsonObject(object, {...common, 'preview'});
          if (_previewSeen) _fail('Duplicate preview-ready');
          final preview = ToolchainPreviewDescriptor.fromJson(
            object['preview'],
          );
          _previewSeen = true;
          event = ToolchainPreviewEvent(sessionId, seq, preview);
          break;
        }
      case ToolchainEventKind.done:
      case ToolchainEventKind.error:
        {
          final isError = kind == ToolchainEventKind.error;
          toolchainJsonObject(object, {
            ...common,
            'exitCode',
            'outputTruncated',
            if (isError) 'code',
            if (isError) 'text',
          });
          final exitCode = toolchainJsonInteger(
            object['exitCode'],
            isError ? 1 : 0,
            255,
          );
          final truncated = toolchainJsonBoolean(object['outputTruncated']);
          final code = isError ? toolchainJsonString(object['code']) : null;
          if (isError && !ToolchainErrorCode.all.contains(code))
            _fail('Unknown error code');
          final text = isError ? _retain(_text(object['text'])) : null;
          if (text != null) _diagnostics.write(text);
          if (!isError &&
              exitCode == 0 &&
              action == ToolchainAction.compile &&
              !_artifacts.any(
                (artifact) =>
                    !_nonProgramTypes.contains(artifact.type) &&
                    (artifact.isProgram ||
                        programArtifactTypes.contains(artifact.type)),
              )) {
            _fail('Successful compile has no program artifact');
          }
          final terminal = ToolchainTerminalEvent(
            sessionId,
            seq,
            kind,
            exitCode: exitCode,
            outputTruncated: truncated,
            code: code,
            text: text,
          );
          _terminal = terminal;
          event = terminal;
          break;
        }
    }
    _eventCount++;
    return event;
  }

  String _text(StrictJsonValue? value) {
    final text = toolchainJsonString(value);
    if (utf8.encode(text).length > ToolchainProtocolLimits.maxTextChunkBytes) {
      _fail('Text chunk limit exceeded', ToolchainErrorCode.outputLimit);
    }
    return text;
  }

  String _retain(String text) {
    final retained = StringBuffer();
    var full = _outputTruncated;
    for (final rune in text.runes) {
      final length = rune <= 0x7f
          ? 1
          : rune <= 0x7ff
          ? 2
          : rune <= 0xffff
          ? 3
          : 4;
      if (full || length > limits.retainedOutputBytes - _retainedBytes) {
        full = true;
        _outputTruncated = true;
        continue;
      }
      retained.writeCharCode(rune);
      _retainedBytes += length;
    }
    return retained.toString();
  }

  /// Only natural completion uses this strict fence. Cancellation is accounted
  /// separately by the dispatcher after supervisor cleanup, never a fake frame.
  void finish({
    required int processExitCode,
    required bool supervisorConfirmedStop,
  }) {
    _ensureOpen();
    _finished = true;
    if (!supervisorConfirmedStop ||
        _lineLength != 0 ||
        _terminal == null ||
        processExitCode < 0 ||
        processExitCode > 255 ||
        processExitCode != _terminal!.exitCode) {
      _fail(
        'Missing terminal, partial frame, exit mismatch or unconfirmed cleanup',
      );
    }
  }

  void _ensureOpen() {
    if (_finished || _failed) {
      throw const ToolchainProtocolException(
        ToolchainErrorCode.protocolError,
        'Decoder is closed',
      );
    }
  }

  Never _fail(
    String message, [
    String code = ToolchainErrorCode.protocolError,
  ]) {
    _failed = true;
    throw ToolchainProtocolException(code, message);
  }
}

/// Stop requests never constitute confirmation of process-tree or stream exit.
enum ToolchainStopReason { cancelled, timedOut, protocolFailed }

enum ToolchainDispatchStatus {
  completed,
  failed,
  cancelled,
  timedOut,
  protocolFailed,
}

class ToolchainProcessExit {
  const ToolchainProcessExit({
    required this.exitCode,
    required this.supervisorConfirmedStop,
  });
  final int exitCode;

  /// True only after all owned execution, streams, descriptors and leases are
  /// cleaned by the injected Next supervisor; a driver terminal is insufficient.
  final bool supervisorConfirmedStop;
}

abstract interface class ToolchainProcess {
  /// Preserve all output from process creation until the dispatcher subscribes,
  /// including bytes emitted before the launcher Future returns this handle.
  /// An unbuffered broadcast stream does not satisfy this port contract.
  Stream<List<int>> get stdout;

  /// Uses the same early-output buffering contract as [stdout].
  Stream<List<int>> get stderr;
  Future<ToolchainProcessExit> get done;
  Future<void> requestStop(ToolchainStopReason reason);
}

class ToolchainLaunchContext {
  ToolchainLaunchContext._(
    this.sessionId,
    this.generation,
    this.deadline,
    this.lease,
  );
  final String sessionId;
  final int generation;

  /// Same monotonic-clock epoch as the dispatcher's clock. Includes start time.
  final Duration deadline;
  final ToolchainLease lease;
  ToolchainStopReason? _stopReason;
  bool _active = true;
  bool get cancelRequested => _stopReason != null;
  bool get active => _active;
  ToolchainStopReason? get stopReason => _stopReason;
}

typedef ToolchainLauncher =
    Future<ToolchainProcess> Function(ToolchainLaunchContext context);
typedef ToolchainTimerFactory =
    Timer Function(Duration delay, void Function() callback);

/// Describes only the injected owner's binding decision, not a network probe.
enum ToolchainPreviewReadiness { unavailable, bindingMismatch, ownerValidated }

typedef ToolchainPreviewBindingValidator =
    bool Function(
      ToolchainLaunchContext context,
      ToolchainPreviewDescriptor descriptor,
    );

class ToolchainDispatchResult {
  const ToolchainDispatchResult({
    required this.status,
    required this.confirmedStop,
    required this.cancelRequested,
    required this.outputTruncated,
    required this.stdout,
    required this.stderr,
    required this.diagnostics,
    required this.artifacts,
    this.exitCode,
    this.code,
    this.previewReadiness,
  });
  final ToolchainDispatchStatus status;
  final bool confirmedStop;
  final bool cancelRequested;
  final bool outputTruncated;
  final int? exitCode;
  final String? code;
  final String stdout;
  final String stderr;
  final String diagnostics;
  final List<ToolchainArtifact> artifacts;
  final ToolchainPreviewReadiness? previewReadiness;
}

class ToolchainOperation {
  ToolchainOperation._(this.context, this._cancel);
  final ToolchainLaunchContext context;
  final void Function() _cancel;
  final _result = Completer<ToolchainDispatchResult>();
  final _done = Completer<void>();
  Future<ToolchainDispatchResult> get result => _result.future;

  /// Cleanup fence, independent of the potentially earlier unconfirmed result.
  /// Pending forever is honest if a launcher never returns a cleanup receipt.
  Future<void> get done => _done.future;
  bool get cancelRequested => context.cancelRequested;
  void cancel() => _cancel();
}

/// One active generation per dispatcher. Next owns launch, process-tree stop,
/// installed/project leases and platform I/O. This class never kills a Future.
class ToolchainDispatcher {
  ToolchainDispatcher({
    Duration Function()? clock,
    ToolchainTimerFactory? timerFactory,
  }) {
    final stopwatch = Stopwatch()..start();
    _clock = clock ?? (() => stopwatch.elapsed);
    _timerFactory =
        timerFactory ?? ((delay, callback) => Timer(delay, callback));
  }
  late final Duration Function() _clock;
  late final ToolchainTimerFactory _timerFactory;
  _ToolchainRun? _active;
  int _generation = 0;

  ToolchainOperation start({
    required String sessionId,
    required ToolchainLease lease,
    required ToolchainProtocolLimits limits,
    required ToolchainLauncher launch,
    ToolchainAction? action,
    Set<String>? artifactTypes,
    Set<String> programArtifactTypes = const {},
    Duration? timeout,
    // Driver terminals delivered here remain provisional. Only operation.result
    // combines the terminal with real process exit and supervisor cleanup.
    void Function(ToolchainEvent event)? onEvent,
    ToolchainPreviewBindingValidator? validatePreviewBinding,
  }) {
    if (_active != null) {
      throw const ToolchainProtocolException(
        ToolchainErrorCode.busy,
        'Previous generation has not cleaned up',
      );
    }
    final budget = timeout ?? Duration(milliseconds: limits.timeoutMs);
    if (budget.inMilliseconds < 1000 ||
        budget > Duration(milliseconds: limits.timeoutMs)) {
      throw ArgumentError.value(
        timeout,
        'timeout',
        'Outside effective timeout budget',
      );
    }
    final decoder = ToolchainJsonlDecoder(
      sessionId: sessionId,
      lease: lease,
      limits: limits,
      action: action,
      artifactTypes: artifactTypes,
      programArtifactTypes: programArtifactTypes,
    );
    final context = ToolchainLaunchContext._(
      sessionId,
      ++_generation,
      _clock() + budget,
      lease,
    );
    late final _ToolchainRun run;
    final operation = ToolchainOperation._(
      context,
      () => run.requestStop(ToolchainStopReason.cancelled),
    );
    run = _ToolchainRun(
      this,
      context,
      operation,
      decoder,
      launch,
      onEvent,
      validatePreviewBinding,
    );
    // All correlation/deadline/cancellation state exists before any async launch.
    _active = run;
    run.timer = _timerFactory(
      budget,
      () => run.requestStop(ToolchainStopReason.timedOut),
    );
    scheduleMicrotask(run.start);
    return operation;
  }
}

class _ToolchainRun {
  _ToolchainRun(
    this.owner,
    this.context,
    this.operation,
    this.decoder,
    this.launch,
    this.onEvent,
    this.validatePreviewBinding,
  );
  final ToolchainDispatcher owner;
  final ToolchainLaunchContext context;
  final ToolchainOperation operation;
  final ToolchainJsonlDecoder decoder;
  final ToolchainLauncher launch;
  final void Function(ToolchainEvent event)? onEvent;
  final ToolchainPreviewBindingValidator? validatePreviewBinding;
  ToolchainPreviewReadiness? _previewReadiness;
  Timer? timer;
  Timer? _ackTimer;
  ToolchainProcess? _process;
  bool _stopSent = false;
  bool _settled = false;
  String? _failureCode;
  final _stdoutDone = Completer<void>();
  final _stderrDone = Completer<void>();

  bool get _current => identical(owner._active, this) && context._active;

  void requestStop(ToolchainStopReason reason, {String? code}) {
    if (!_current || _settled || context._stopReason != null) return;
    context._stopReason = reason;
    _failureCode = code;
    timer?.cancel();
    // 2 s TERM grace plus at most 3 s final acknowledgement. Expiry reports
    // unconfirmed state, but never frees this lane or the supervisor's leases.
    _ackTimer = owner._timerFactory(const Duration(seconds: 5), () {
      if (!_settled && !operation._result.isCompleted) {
        operation._result.complete(_result(confirmedStop: false));
      }
    });
    _sendStop();
  }

  void _sendStop() {
    final process = _process;
    if (process == null || _stopSent || context._stopReason == null) return;
    _stopSent = true;
    // Never let a synchronous stop close a single-subscription stream before
    // this turn has installed both drain listeners.
    scheduleMicrotask(() => unawaited(_stop(process, context._stopReason!)));
  }

  Future<void> _stop(
    ToolchainProcess process,
    ToolchainStopReason reason,
  ) async {
    try {
      await process.requestStop(reason);
    } catch (_) {
      // Only done's explicit cleanup receipt may confirm a stop.
    }
  }

  Future<void> start() async {
    if (context._stopReason == null && owner._clock() >= context.deadline) {
      requestStop(ToolchainStopReason.timedOut);
    }
    if (context._stopReason != null) {
      // No launch happened, so this caller owns no process or launch resources.
      _complete(
        const ToolchainProcessExit(exitCode: 0, supervisorConfirmedStop: true),
      );
      return;
    }
    ToolchainProcess process;
    try {
      process = await launch(context);
    } catch (_) {
      // The port must resolve to a process for every acquired execution resource,
      // including a late spawn. A thrown launch supplies no cleanup receipt.
      requestStop(ToolchainStopReason.protocolFailed);
      _complete(
        const ToolchainProcessExit(exitCode: 2, supervisorConfirmedStop: false),
      );
      return;
    }
    _process = process;
    if (context._stopReason == null && owner._clock() >= context.deadline) {
      requestStop(ToolchainStopReason.timedOut);
    }
    // Register the returned handle even after cancel, then terminate and drain it.
    final diagnostics = const Utf8Decoder(allowMalformed: true)
        .startChunkedConversion(
          StringConversionSink.fromStringSink(_DiagnosticSink(decoder)),
        );
    try {
      process.stdout.listen(
        (bytes) {
          if (_current &&
              context._stopReason == null &&
              owner._clock() >= context.deadline) {
            requestStop(ToolchainStopReason.timedOut);
          }
          if (!_current || context._stopReason != null)
            return; // late-frame fence
          try {
            var offset = 0;
            while (offset < bytes.length &&
                _current &&
                context._stopReason == null) {
              // Deliver one completed frame before decoding later frames in the
              // same OS read, so callback cancellation fences their text too.
              var end = offset;
              while (end < bytes.length && end - offset < 4096) {
                if (bytes[end++] == 10) break;
              }
              final events = decoder.add(bytes.sublist(offset, end));
              offset = end;
              for (final event in events) {
                if (!_current || context._stopReason != null) break;
                try {
                  if (event is ToolchainPreviewEvent) {
                    final validate = validatePreviewBinding;
                    if (validate == null) {
                      _previewReadiness = ToolchainPreviewReadiness.unavailable;
                      requestStop(
                        ToolchainStopReason.protocolFailed,
                        code: ToolchainErrorCode.toolchainUnavailable,
                      );
                      break;
                    }
                    if (!validate(context, event.preview)) {
                      _previewReadiness =
                          ToolchainPreviewReadiness.bindingMismatch;
                      requestStop(ToolchainStopReason.protocolFailed);
                      break;
                    }
                    _previewReadiness =
                        ToolchainPreviewReadiness.ownerValidated;
                  }
                  // A reentrant owner validator may itself request cancellation.
                  if (!_current || context._stopReason != null) break;
                  // Only owner-validated preview metadata reaches this callback.
                  // The owner, not this codec, proves listeners/URLs and opens UI.
                  onEvent?.call(event);
                } catch (_) {
                  requestStop(ToolchainStopReason.protocolFailed);
                }
              }
            }
          } on ToolchainProtocolException catch (error) {
            requestStop(ToolchainStopReason.protocolFailed, code: error.code);
          } catch (_) {
            requestStop(ToolchainStopReason.protocolFailed);
          }
        },
        onError: (Object error, StackTrace stack) {
          requestStop(ToolchainStopReason.protocolFailed);
        },
        onDone: () {
          if (!_stdoutDone.isCompleted) _stdoutDone.complete();
        },
      );
      process.stderr.listen(
        (bytes) {
          if (!_current) return;
          try {
            for (var offset = 0; offset < bytes.length; offset += 4096) {
              final end = offset + 4096 < bytes.length
                  ? offset + 4096
                  : bytes.length;
              diagnostics.add(bytes.sublist(offset, end));
            }
          } catch (_) {
            requestStop(ToolchainStopReason.protocolFailed);
          }
        },
        onError: (Object error, StackTrace stack) {
          requestStop(ToolchainStopReason.protocolFailed);
        },
        onDone: () {
          diagnostics.close();
          if (!_stderrDone.isCompleted) _stderrDone.complete();
        },
      );
      _sendStop();
      final exit = await process.done;
      await Future.wait([_stdoutDone.future, _stderrDone.future]);
      if (context._stopReason == null && owner._clock() >= context.deadline) {
        requestStop(ToolchainStopReason.timedOut);
      }
      if (context._stopReason == null) {
        try {
          decoder.finish(
            processExitCode: exit.exitCode,
            supervisorConfirmedStop: exit.supervisorConfirmedStop,
          );
        } on ToolchainProtocolException catch (error) {
          requestStop(ToolchainStopReason.protocolFailed, code: error.code);
        }
      }
      _complete(exit);
    } catch (_) {
      requestStop(ToolchainStopReason.protocolFailed);
      // Neither a thrown done nor failed stream registration confirms cleanup.
      _complete(
        const ToolchainProcessExit(exitCode: 2, supervisorConfirmedStop: false),
      );
    }
  }

  ToolchainDispatchResult _result({
    required bool confirmedStop,
    int? processExitCode,
  }) {
    final reason = context._stopReason;
    final terminal = decoder.terminal;
    final status = switch (reason) {
      ToolchainStopReason.cancelled => ToolchainDispatchStatus.cancelled,
      ToolchainStopReason.timedOut => ToolchainDispatchStatus.timedOut,
      ToolchainStopReason.protocolFailed =>
        ToolchainDispatchStatus.protocolFailed,
      null =>
        terminal?.code == ToolchainErrorCode.timeout
            ? ToolchainDispatchStatus.timedOut
            : terminal?.code == ToolchainErrorCode.cancelled
            ? ToolchainDispatchStatus.cancelled
            : terminal?.kind == ToolchainEventKind.done &&
                  terminal?.exitCode == 0
            ? ToolchainDispatchStatus.completed
            : ToolchainDispatchStatus.failed,
    };
    return ToolchainDispatchResult(
      status: status,
      confirmedStop: confirmedStop,
      cancelRequested: context.cancelRequested,
      // Local 130/124 are valid only after confirmed cleanup. Never a wire frame.
      exitCode: reason == ToolchainStopReason.cancelled
          ? (confirmedStop ? 130 : null)
          : reason == ToolchainStopReason.timedOut
          ? (confirmedStop ? 124 : null)
          : processExitCode,
      code: switch (reason) {
        ToolchainStopReason.cancelled => ToolchainErrorCode.cancelled,
        ToolchainStopReason.timedOut => ToolchainErrorCode.timeout,
        ToolchainStopReason.protocolFailed =>
          _failureCode ?? ToolchainErrorCode.protocolError,
        null => terminal?.code,
      },
      outputTruncated: decoder.outputTruncated,
      stdout: decoder.stdout,
      stderr: decoder.stderr,
      diagnostics: decoder.diagnostics,
      artifacts: decoder.artifacts,
      previewReadiness: _previewReadiness,
    );
  }

  void _complete(ToolchainProcessExit exit) {
    _settled = true;
    timer?.cancel();
    _ackTimer?.cancel();
    if (!operation._result.isCompleted) {
      operation._result.complete(
        _result(
          confirmedStop: exit.supervisorConfirmedStop,
          processExitCode: exit.exitCode,
        ),
      );
    }
    if (exit.supervisorConfirmedStop) {
      context._active = false;
      if (identical(owner._active, this)) owner._active = null;
      if (!operation._done.isCompleted) operation._done.complete();
    }
  }
}

class _DiagnosticSink implements StringSink {
  _DiagnosticSink(this.decoder);
  final ToolchainJsonlDecoder decoder;
  @override
  void write(Object? object) => decoder.addDiagnostics(object.toString());
  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) {
    var first = true;
    for (final object in objects) {
      if (!first) write(separator);
      first = false;
      write(object);
    }
  }

  @override
  void writeCharCode(int charCode) => write(String.fromCharCode(charCode));
  @override
  void writeln([Object? object = '']) {
    write(object);
    write('\n');
  }
}
