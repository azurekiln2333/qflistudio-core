import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/interop/interop_jsonl.dart';
import 'package:qfli_studio_core/interop/toolchain_protocol.dart';

const _session = '0123456789abcdef0123456789abcdef';
const _digest =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
ToolchainLease _lease() => ToolchainLease(
  packageName: 'com.azurekiln.qfli.dart.toolchain',
  longVersionCode: '1',
  abi: 'arm64-v8a',
  manifestSha256: _digest,
);
ToolchainJsonlDecoder _decoder({
  int frame = 65536,
  int retained = 131072,
  int files = 64,
  int artifactBytes = 33554432,
  ToolchainAction? action,
  Set<String> programArtifactTypes = const {},
}) => ToolchainJsonlDecoder(
  sessionId: _session,
  lease: _lease(),
  action: action,
  programArtifactTypes: programArtifactTypes,
  limits: ToolchainProtocolLimits(
    eventLineBytes: frame,
    retainedOutputBytes: retained,
    artifactFiles: files,
    artifactBytes: artifactBytes,
  ),
);
Map<String, Object> _frame(
  int seq,
  String event, [
  Map<String, Object> fields = const {},
]) => {
  'protocol': kToolchainProtocol,
  'sessionId': _session,
  'seq': seq,
  'event': event,
  ...fields,
};
List<int> _bytes(
  int seq,
  String event, [
  Map<String, Object> fields = const {},
]) => utf8.encode('${jsonEncode(_frame(seq, event, fields))}\n');
List<int> _accepted() => _bytes(1, 'accepted', {'lease': _lease().toJson()});
List<int> _done(int seq, {int exit = 0, bool truncated = false}) =>
    _bytes(seq, 'done', {'exitCode': exit, 'outputTruncated': truncated});
Map<String, Object> _artifact({
  String path = 'out/main.dill',
  String type = 'dart-kernel',
  String abi = 'none',
  String id = 'main',
  int size = 8,
  String mode = 'vm',
}) => {
  'id': id,
  'path': path,
  'type': type,
  'size': size,
  'sha256': _digest,
  'abi': abi,
  'runMode': mode,
};
Matcher _failure([String code = 'protocol_error']) => throwsA(
  isA<ToolchainProtocolException>().having((error) => error.code, 'code', code),
);

void main() {
  _dispatchTests();
  group('incremental strict UTF-8 JSONL', () {
    test(
      'decodes split multibyte characters, escaped newline and independent streams',
      () {
        final decoder = _decoder();
        final bytes = [
          ..._accepted(),
          ..._bytes(2, 'stdout', {'text': 'a😀中\n'}),
          ..._bytes(3, 'stderr', {'text': 'e\n'}),
          ..._done(4, exit: 7),
        ];
        final events = <ToolchainEvent>[];
        for (final byte in bytes) {
          events.addAll(decoder.add([byte]));
        }
        expect(events.map((event) => event.seq), [1, 2, 3, 4]);
        expect(events[1], isA<ToolchainTextEvent>());
        expect(decoder.stdout, 'a😀中\n');
        expect(decoder.stderr, 'e\n');
        decoder.finish(processExitCode: 7, supervisorConfirmedStop: true);
        expect(() => decoder.add([10]), _failure());
      },
    );

    test(
      'frame limit includes LF at max-1, max and max+1 without truncation',
      () {
        for (final target in [1023, 1024, 1025]) {
          final decoder = _decoder(frame: 1024)..add(_accepted());
          final line = _bytes(2, 'stdout', {'text': ''});
          final payload = _bytes(2, 'stdout', {
            'text': List.filled(target - line.length, 'x').join(),
          });
          expect(payload.length, target);
          if (target <= 1024) {
            decoder.add(payload);
            decoder.add(_done(3));
            decoder.finish(processExitCode: 0, supervisorConfirmedStop: true);
            expect(
              decoder.transportBytes,
              _accepted().length + target + _done(3).length,
            );
          } else {
            expect(() => decoder.add(payload), _failure('output_limit'));
          }
        }
      },
    );

    test(
      'at most 4096 UTF-8 bytes of text, not UTF-16 units or escaped bytes',
      () {
        final decoder = _decoder()..add(_accepted());
        final exact = List.filled(1024, '😀').join();
        decoder.add(_bytes(2, 'stdout', {'text': exact}));
        expect(decoder.retainedOutputBytes, 4096);
        expect(
          () => decoder.add(_bytes(3, 'stderr', {'text': '${exact}x'})),
          _failure('output_limit'),
        );
        final escaped = _decoder()..add(_accepted());
        escaped.add(
          _bytes(2, 'stdout', {'text': List.filled(4096, '\n').join()}),
        );
        expect(escaped.stdout.length, 4096);
      },
    );

    test(
      'rejects invalid UTF-8, JSON, duplicate decoded keys and blank lines',
      () {
        final valid = jsonEncode(_frame(2, 'stdout', {'text': 'x'}));
        final invalid = <List<int>>[
          [0xc0, 0xaf, 10],
          [0xed, 0xa0, 0x80, 10],
          [10],
          utf8.encode('$valid garbage\n'),
          utf8.encode(
            valid.replaceFirst('"text":"x"', '"text":"\\ud800"') + '\n',
          ),
          utf8.encode(
            valid.replaceFirst('"text":"x"', '"text":"x","\\u0074ext":"y"') +
                '\n',
          ),
          utf8.encode(valid.replaceFirst('"text":"x"', '"text":"x\ny"') + '\n'),
          utf8.encode(valid.replaceFirst('"seq":2', '"seq":2.0') + '\n'),
          utf8.encode('\u00a0$valid\n'),
        ];
        for (final bytes in invalid) {
          final decoder = _decoder()..add(_accepted());
          expect(() => decoder.add(bytes), _failure(), reason: '$bytes');
        }
      },
    );

    test('missing LF is partial input, never accepted by finish', () {
      final decoder = _decoder()..add(_accepted());
      final bytes = _done(2);
      decoder.add(bytes.sublist(0, bytes.length - 1));
      expect(decoder.terminal, isNull);
      expect(
        () => decoder.finish(processExitCode: 0, supervisorConfirmedStop: true),
        _failure(),
      );
    });
  });

  group('closed events and correlation', () {
    test(
      'accepted is first, unique, and matches every installed lease member',
      () {
        expect(() => _decoder().add(_done(1)), _failure());
        for (final key in [
          'packageName',
          'longVersionCode',
          'abi',
          'manifestSha256',
        ]) {
          final lease = _lease().toJson();
          lease[key] = switch (key) {
            'packageName' => 'com.azurekiln.other',
            'longVersionCode' => '2',
            'abi' => 'x86_64',
            _ => List.filled(64, '0').join(),
          };
          expect(
            () => _decoder().add(_bytes(1, 'accepted', {'lease': lease})),
            _failure(),
          );
        }
        final duplicate = _decoder()..add(_accepted());
        expect(
          () => duplicate.add(
            _bytes(2, 'accepted', {'lease': _lease().toJson()}),
          ),
          _failure(),
        );
      },
    );

    test(
      'sequence gaps, duplicates, reorder, session/protocol mismatches fail',
      () {
        for (final seq in [0, 1, 3, 2147483648]) {
          final decoder = _decoder()..add(_accepted());
          expect(
            () => decoder.add(_bytes(seq, 'stdout', {'text': 'x'})),
            _failure(),
          );
        }
        for (final replacement in [
          {'sessionId': '0123456789abcdef0123456789abcdee'},
          {'sessionId': _session.toUpperCase()},
          {'protocol': 'qfli-interop/1'},
        ]) {
          final decoder = _decoder()..add(_accepted());
          expect(
            () => decoder.add(
              utf8.encode(
                '${jsonEncode({
                  ..._frame(2, 'stdout', {'text': 'x'}),
                  ...replacement,
                })}\n',
              ),
            ),
            _failure(),
          );
        }
      },
    );

    test('all per-event payloads are closed, mandatory and strictly typed', () {
      for (final fields in [
        {'text': 'x', 'extra': 1},
        <String, Object>{},
        {'text': true},
      ]) {
        final decoder = _decoder()..add(_accepted());
        expect(() => decoder.add(_bytes(2, 'stdout', fields)), _failure());
      }
      for (final fields in [
        {'exitCode': 0, 'outputTruncated': 'false'},
        {'exitCode': 256, 'outputTruncated': false},
        {'exitCode': 0, 'outputTruncated': false, 'text': 'extra'},
      ]) {
        final decoder = _decoder()..add(_accepted());
        expect(() => decoder.add(_bytes(2, 'done', fields)), _failure());
      }
      for (final code in ToolchainErrorCode.all) {
        final decoder = _decoder()..add(_accepted());
        decoder.add(
          _bytes(2, 'error', {
            'code': code,
            'text': 'actual failure',
            'exitCode': 255,
            'outputTruncated': true,
          }),
        );
        decoder.finish(processExitCode: 255, supervisorConfirmedStop: true);
        expect(decoder.terminal!.code, code);
        expect(decoder.outputTruncated, isTrue);
      }
      for (final fields in [
        {
          'code': 'invented',
          'text': 'e',
          'exitCode': 1,
          'outputTruncated': false,
        },
        {
          'code': 'internal',
          'text': 'e',
          'exitCode': 0,
          'outputTruncated': false,
        },
      ]) {
        final decoder = _decoder()..add(_accepted());
        expect(() => decoder.add(_bytes(2, 'error', fields)), _failure());
      }
      expect(
        () => (_decoder()..add(_accepted())).add(_bytes(2, 'opened')),
        _failure(),
      );
    });

    test(
      'one terminal, no frames or bytes afterwards, and cleanup/exit agree',
      () {
        for (final trailing in [
          _done(3),
          _bytes(3, 'stdout', {'text': 'late'}),
          [32],
        ]) {
          final decoder = _decoder()
            ..add(_accepted())
            ..add(_done(2));
          expect(() => decoder.add(trailing), _failure());
        }
        for (final exit in [0, 255]) {
          final decoder = _decoder()
            ..add(_accepted())
            ..add(_done(2, exit: exit));
          decoder.finish(processExitCode: exit, supervisorConfirmedStop: true);
        }
        expect(
          () => (_decoder()..add(_accepted())).finish(
            processExitCode: 0,
            supervisorConfirmedStop: true,
          ),
          _failure(),
        );
        expect(
          () =>
              (_decoder()
                    ..add(_accepted())
                    ..add(_done(2)))
                  .finish(processExitCode: 1, supervisorConfirmedStop: true),
          _failure(),
        );
        expect(
          () =>
              (_decoder()
                    ..add(_accepted())
                    ..add(_done(2)))
                  .finish(processExitCode: 0, supervisorConfirmedStop: false),
          _failure(),
        );
        expect(
          () =>
              (_decoder()
                    ..add(_accepted())
                    ..add(_done(2)))
                  .finish(processExitCode: -9, supervisorConfirmedStop: true),
          _failure(),
        );
      },
    );
  });

  group('bounded aggregate retention and transport', () {
    test(
      'retains shared Unicode-boundary prefix and drains through terminal',
      () {
        final decoder = _decoder(retained: 1024)..add(_accepted());
        decoder.addDiagnostics(List.filled(1021, 'd').join());
        final events = decoder.add(_bytes(2, 'stdout', {'text': 'é😀later'}));
        expect((events.single as ToolchainTextEvent).text, 'é');
        decoder.add(_bytes(3, 'stderr', {'text': 'ignored'}));
        decoder.addDiagnostics('ignored diagnostics');
        decoder.add(_done(4));
        decoder.finish(processExitCode: 0, supervisorConfirmedStop: true);
        expect(decoder.retainedOutputBytes, 1023);
        expect(decoder.stdout, 'é');
        expect(decoder.stderr, isEmpty);
        expect(decoder.outputTruncated, isTrue);
        expect(decoder.eventCount, 4);
      },
    );

    test('8192 events are accepted and event 8193 is rejected', () {
      final exact = _decoder()..add(_accepted());
      for (var seq = 2; seq < 8192; seq++) {
        exact.add(_bytes(seq, 'stdout', {'text': ''}));
      }
      exact.add(_done(8192));
      exact.finish(processExitCode: 0, supervisorConfirmedStop: true);
      expect(exact.eventCount, 8192);
      final over = _decoder()..add(_accepted());
      for (var seq = 2; seq <= 8192; seq++) {
        over.add(_bytes(seq, 'stdout', {'text': ''}));
      }
      expect(() => over.add(_done(8193)), _failure('output_limit'));
    });

    test('serialized transport exactly 1 MiB works; byte 1 MiB+1 fails', () {
      ToolchainJsonlDecoder fill({required bool exact}) {
        final decoder = _decoder()..add(_accepted());
        var seq = 2;
        // Leave room for a padded final stdout frame and the terminal.
        while (decoder.transportBytes +
                _bytes(seq, 'stdout', {
                  'text': List.filled(4096, 'x').join(),
                }).length +
                5000 <
            1048576) {
          decoder.add(
            _bytes(seq++, 'stdout', {'text': List.filled(4096, 'x').join()}),
          );
        }
        final last = _bytes(seq, 'stdout', {'text': ''});
        final terminal = _done(seq + 1);
        final padding =
            1048576 - decoder.transportBytes - last.length - terminal.length;
        // Insignificant JSON whitespace is valid and still counts on the wire.
        decoder.add([
          ...last.sublist(0, last.length - 1),
          ...List.filled(padding, 32),
          10,
        ]);
        if (exact) {
          decoder.add(terminal);
          decoder.finish(processExitCode: 0, supervisorConfirmedStop: true);
        } else {
          final noLf = terminal.sublist(0, terminal.length - 1);
          decoder.add([...noLf, 32]);
          expect(decoder.transportBytes, 1048576);
          expect(() => decoder.add([10]), _failure('output_limit'));
        }
        return decoder;
      }

      expect(fill(exact: true).transportBytes, 1048576);
      fill(exact: false);
    });
  });

  group('preview grammar is untrusted metadata', () {
    Map<String, Object> preview() => {
      'presentation': 'caller',
      'frontMode': 'none',
      'bridgeHost': '127.0.0.1',
      'bridgePort': 38127,
      'bridgeHealthPath': '/__qfli/health',
      'bridgeBasePath': '/session-token/',
      'frontHost': '127.0.0.1',
      'frontPort': 38127,
      'frontHealthPath': '/__qfli/health',
      'healthOk': true,
      'startURL': 'http://127.0.0.1:38127/session-token/index.html',
      'startupTimeoutMs': 10000,
    };

    test(
      'decoder returns closed metadata, never claims listener or URL proof',
      () {
        final decoder = _decoder()..add(_accepted());
        final event = decoder
            .add(_bytes(2, 'preview-ready', {'preview': preview()}))
            .single;
        expect(event, isA<ToolchainPreviewEvent>());
        final metadata = (event as ToolchainPreviewEvent).preview;
        expect(metadata.fields['frontPort'], 38127);
        expect(() => metadata.fields['frontPort'] = 1, throwsUnsupportedError);
        expect(
          () => decoder.add(_bytes(3, 'preview-ready', {'preview': preview()})),
          _failure(),
        );
      },
    );

    test(
      'unknown/missing fields, nonboolean health and direct-port mismatch reject',
      () {
        for (final descriptor in [
          {...preview(), 'secret': 'not-a-wire-field'},
          {...preview()}..remove('startURL'),
          {...preview(), 'healthOk': 'true'},
          {...preview(), 'frontPort': 38128},
        ]) {
          final decoder = _decoder()..add(_accepted());
          expect(
            () => decoder.add(
              _bytes(2, 'preview-ready', {'preview': descriptor}),
            ),
            _failure(),
          );
        }
      },
    );
  });

  group('typed artifact metadata', () {
    test('unknown output needs explicit negotiated program classification', () {
      final missing = _decoder(action: ToolchainAction.compile)
        ..add(_accepted());
      missing.add(
        _bytes(2, 'artifact', {'artifact': _artifact(type: 'owner-bytecode')}),
      );
      expect(() => missing.add(_done(3)), _failure());
      final explicit = _decoder(
        action: ToolchainAction.compile,
        programArtifactTypes: {'owner-bytecode'},
      )..add(_accepted());
      explicit.add(
        _bytes(2, 'artifact', {'artifact': _artifact(type: 'owner-bytecode')}),
      );
      explicit.add(_done(3));
      explicit.finish(processExitCode: 0, supervisorConfirmedStop: true);
      expect(explicit.artifacts.single.type, 'owner-bytecode');
      for (final type in [
        'diagnostics',
        'query-result',
        'formatted-document',
        'html-document',
      ]) {
        expect(
          () => _decoder(
            action: ToolchainAction.compile,
            programArtifactTypes: {type},
          ),
          throwsArgumentError,
        );
      }
    });

    test(
      'compile requires a program artifact, not just diagnostics or formatting',
      () {
        for (final type in [
          'diagnostics',
          'query-result',
          'formatted-document',
        ]) {
          final decoder = _decoder(action: ToolchainAction.compile)
            ..add(_accepted());
          decoder.add(
            _bytes(2, 'artifact', {
              'artifact': _artifact(type: type, mode: 'none'),
            }),
          );
          expect(() => decoder.add(_done(3)), _failure());
        }
        final decoder = _decoder(action: ToolchainAction.compile)
          ..add(_accepted());
        decoder.add(_bytes(2, 'artifact', {'artifact': _artifact()}));
        decoder.add(_done(3));
        decoder.finish(processExitCode: 0, supervisorConfirmedStop: true);
        expect(decoder.artifacts.single.type, 'dart-kernel');
      },
    );

    test(
      'rejects closed-field, path, ABI, digest, lexical size, count and aggregate violations',
      () {
        final invalid = [
          {..._artifact(), 'extra': 1},
          {..._artifact(), 'sha256': _digest.toUpperCase()},
          _artifact(path: '../x'),
          _artifact(abi: 'x86_64'),
          _artifact(mode: 'exec'),
          _artifact(type: 'Dart-Kernel'),
          {..._artifact(), 'size': 1.0},
        ];
        for (final artifact in invalid) {
          final decoder = _decoder()..add(_accepted());
          expect(
            () => decoder.add(_bytes(2, 'artifact', {'artifact': artifact})),
            _failure(),
          );
        }
        expect(
          () => (_decoder(files: 0)..add(_accepted())).add(
            _bytes(2, 'artifact', {'artifact': _artifact()}),
          ),
          _failure('output_limit'),
        );
        expect(
          () => (_decoder(artifactBytes: 7)..add(_accepted())).add(
            _bytes(2, 'artifact', {'artifact': _artifact()}),
          ),
          _failure('output_limit'),
        );
        final duplicate = _decoder()
          ..add(_accepted())
          ..add(_bytes(2, 'artifact', {'artifact': _artifact()}));
        expect(
          () => duplicate.add(
            _bytes(3, 'artifact', {
              'artifact': _artifact(id: 'other', path: 'out/main.dill/child'),
            }),
          ),
          _failure(),
        );
      },
    );
  });
}

Future<void> _flush() async {
  for (var index = 0; index < 12; index++) {
    await Future<void>.value();
  }
}

class _ManualTimer implements Timer {
  _ManualTimer(this.due, this.callback);
  final Duration due;
  final void Function() callback;
  bool _active = true;
  int _tick = 0;
  @override
  bool get isActive => _active;
  @override
  int get tick => _tick;
  @override
  void cancel() {
    _active = false;
  }

  void fire() {
    if (!_active) return;
    _active = false;
    _tick++;
    callback();
  }
}

class _Clock {
  Duration now = Duration.zero;
  final timers = <_ManualTimer>[];
  Timer timer(Duration delay, void Function() callback) {
    final timer = _ManualTimer(now + delay, callback);
    timers.add(timer);
    return timer;
  }

  void advance(Duration delta) {
    final target = now + delta;
    while (true) {
      final due =
          timers
              .where((timer) => timer.isActive && timer.due <= target)
              .toList()
            ..sort((a, b) => a.due.compareTo(b.due));
      if (due.isEmpty) break;
      now = due.first.due;
      due.first.fire();
    }
    now = target;
  }

  ToolchainDispatcher dispatcher() =>
      ToolchainDispatcher(clock: () => now, timerFactory: timer);
}

class _Process implements ToolchainProcess {
  final output = StreamController<List<int>>(sync: true);
  final diagnostic = StreamController<List<int>>(sync: true);
  final exited = Completer<ToolchainProcessExit>();
  final stops = <ToolchainStopReason>[];
  void Function(ToolchainStopReason)? onStop;
  @override
  Stream<List<int>> get stdout => output.stream;
  @override
  Stream<List<int>> get stderr => diagnostic.stream;
  @override
  Future<ToolchainProcessExit> get done => exited.future;
  @override
  Future<void> requestStop(ToolchainStopReason reason) async {
    stops.add(reason);
    onStop?.call(reason);
  }

  Future<void> finish({int code = 0, bool confirmed = true}) async {
    await output.close();
    await diagnostic.close();
    exited.complete(
      ToolchainProcessExit(exitCode: code, supervisorConfirmedStop: confirmed),
    );
  }
}

void _dispatchTests() {
  group('dispatch registration, cancellation and real cleanup', () {
    test(
      'preserves output emitted before the launcher returns its handle',
      () async {
        final process = _Process();
        final events = <ToolchainEvent>[];
        final operation = _Clock().dispatcher().start(
          sessionId: _session,
          lease: _lease(),
          limits: ToolchainProtocolLimits(),
          onEvent: events.add,
          launch: (_) async {
            process.output.add([
              ..._accepted(),
              ..._bytes(2, 'stdout', {'text': 'before handle'}),
              ..._done(3),
            ]);
            process.diagnostic.add(utf8.encode('early diagnostic'));
            return process;
          },
        );
        await _flush();
        await process.finish();
        final result = await operation.result;
        expect(result.status, ToolchainDispatchStatus.completed);
        expect(result.stdout, 'before handle');
        expect(result.diagnostics, 'early diagnostic');
        expect(events.map((event) => event.seq), [1, 2, 3]);
        await operation.done;
      },
    );

    test(
      'start forwards explicit output program classification without input permission',
      () async {
        for (final allowed in [false, true]) {
          final process = _Process();
          final operation = _Clock().dispatcher().start(
            sessionId: _session,
            lease: _lease(),
            limits: ToolchainProtocolLimits(),
            action: ToolchainAction.compile,
            programArtifactTypes: allowed ? {'owner-bytecode'} : {},
            launch: (_) async => process,
          );
          await _flush();
          process.output.add([
            ..._accepted(),
            ..._bytes(2, 'artifact', {
              'artifact': _artifact(type: 'owner-bytecode'),
            }),
            ..._done(3),
          ]);
          await process.finish();
          expect(
            (await operation.result).status,
            allowed
                ? ToolchainDispatchStatus.completed
                : ToolchainDispatchStatus.protocolFailed,
          );
          await operation.done;
        }
      },
    );

    test(
      'synchronous handle registers before launch and cancelled start never launches',
      () async {
        final clock = _Clock();
        final dispatcher = clock.dispatcher();
        var launches = 0;
        final operation = dispatcher.start(
          sessionId: _session,
          lease: _lease(),
          limits: ToolchainProtocolLimits(),
          launch: (context) async {
            launches++;
            return _Process();
          },
        );
        expect(operation.context.generation, 1);
        expect(operation.context.deadline, const Duration(seconds: 120));
        expect(launches, 0);
        operation.cancel();
        operation.cancel();
        await _flush();
        final result = await operation.result;
        expect(launches, 0);
        expect(result.status, ToolchainDispatchStatus.cancelled);
        expect(result.cancelRequested, isTrue);
        expect(result.confirmedStop, isTrue); // no launch/resources existed
        expect(result.exitCode, 130);
        await operation.done;
      },
    );

    test(
      'cancel while asynchronous launch is pending registers and stops late process',
      () async {
        final clock = _Clock();
        final dispatcher = clock.dispatcher();
        final pending = Completer<ToolchainProcess>();
        final received = <ToolchainEvent>[];
        final operation = dispatcher.start(
          sessionId: _session,
          lease: _lease(),
          limits: ToolchainProtocolLimits(),
          onEvent: received.add,
          launch: (context) => pending.future,
        );
        await _flush();
        operation.cancel();
        clock.advance(const Duration(seconds: 5));
        final early = await operation.result;
        expect(early.status, ToolchainDispatchStatus.cancelled);
        expect(early.confirmedStop, isFalse);
        expect(early.exitCode, isNull);
        var done = false;
        unawaited(
          operation.done.then((_) {
            done = true;
          }),
        );
        expect(
          () => dispatcher.start(
            sessionId: _session,
            lease: _lease(),
            limits: ToolchainProtocolLimits(),
            launch: (_) async => _Process(),
          ),
          _failure('busy'),
        );
        final process = _Process();
        pending.complete(process);
        await _flush();
        process.output.add([
          ..._accepted(),
          ..._bytes(2, 'stdout', {'text': 'late'}),
        ]);
        expect(process.stops, [ToolchainStopReason.cancelled]);
        expect(received, isEmpty);
        expect(done, isFalse);
        await process.finish(code: -9);
        await operation.done;
        expect(done, isTrue);
        expect(operation.context.active, isFalse);
        expect(
          (await operation.result).confirmedStop,
          isFalse,
        ); // immutable early report
        final next = dispatcher.start(
          sessionId: _session,
          lease: _lease(),
          limits: ToolchainProtocolLimits(),
          launch: (_) async => _Process(),
        );
        expect(next.context.generation, 2);
        next.cancel();
        await next.done;
      },
    );

    test(
      'deadline before first frame reports timedOut only after explicit cleanup',
      () async {
        final clock = _Clock();
        final process = _Process();
        final operation = clock.dispatcher().start(
          sessionId: _session,
          lease: _lease(),
          limits: ToolchainProtocolLimits(),
          timeout: const Duration(seconds: 1),
          launch: (_) async => process,
        );
        await _flush();
        clock.advance(const Duration(seconds: 1));
        await _flush();
        expect(operation.cancelRequested, isTrue);
        expect(process.stops, [ToolchainStopReason.timedOut]);
        var reported = false;
        unawaited(
          operation.result.then((_) {
            reported = true;
          }),
        );
        await _flush();
        expect(reported, isFalse);
        process.output.add(_accepted()); // cancelled generation must not revive
        await process.finish(code: -9);
        final result = await operation.result;
        expect(result.status, ToolchainDispatchStatus.timedOut);
        expect(result.exitCode, 124);
        expect(result.confirmedStop, isTrue);
        expect(result.stdout, isEmpty);
        await operation.done;
      },
    );

    test(
      'elapsed deadline is rechecked even if watchdog callback is delayed',
      () async {
        final clock = _Clock();
        final pending = Completer<ToolchainProcess>();
        final dispatcher = clock.dispatcher();
        final events = <ToolchainEvent>[];
        final operation = dispatcher.start(
          sessionId: _session,
          lease: _lease(),
          limits: ToolchainProtocolLimits(),
          timeout: const Duration(seconds: 1),
          onEvent: events.add,
          launch: (_) => pending.future,
        );
        await _flush();
        clock.now = const Duration(seconds: 2); // do not run timer callbacks
        final process = _Process();
        pending.complete(process);
        await _flush();
        process.output.add([..._accepted(), ..._done(2)]);
        await process.finish();
        expect(
          (await operation.result).status,
          ToolchainDispatchStatus.timedOut,
        );
        expect(events, isEmpty);
        await operation.done;
      },
    );

    test(
      'cancel from accepted fences remaining frames in the same byte chunk',
      () async {
        final process = _Process();
        final clock = _Clock();
        final events = <ToolchainEvent>[];
        late ToolchainOperation operation;
        operation = clock.dispatcher().start(
          sessionId: _session,
          lease: _lease(),
          limits: ToolchainProtocolLimits(),
          launch: (_) async => process,
          onEvent: (event) {
            events.add(event);
            operation.cancel();
          },
        );
        await _flush();
        process.output.add([
          ..._accepted(),
          ..._bytes(2, 'stdout', {'text': 'must not retain'}),
          ..._done(3),
        ]);
        await _flush();
        await process.finish(code: -15);
        final result = await operation.result;
        expect(events.map((event) => event.kind), [
          ToolchainEventKind.accepted,
        ]);
        expect(result.stdout, isEmpty);
        expect(result.status, ToolchainDispatchStatus.cancelled);
        expect(process.stops, [ToolchainStopReason.cancelled]);
        await operation.done;
      },
    );

    test(
      'malformed frame requests stop once, drains and reports protocolFailed',
      () async {
        final process = _Process();
        final operation = _Clock().dispatcher().start(
          sessionId: _session,
          lease: _lease(),
          limits: ToolchainProtocolLimits(),
          launch: (_) async => process,
        );
        await _flush();
        process.output.add([
          ..._accepted(),
          ..._bytes(3, 'stdout', {'text': 'gap'}),
        ]);
        process.output.add(_done(2));
        await _flush();
        await process.finish(code: -9);
        final result = await operation.result;
        expect(result.status, ToolchainDispatchStatus.protocolFailed);
        expect(result.code, 'protocol_error');
        expect(result.confirmedStop, isTrue);
        expect(process.stops, [ToolchainStopReason.protocolFailed]);
        await operation.done;
      },
    );

    test(
      'driver terminal remains provisional until streams and supervisor finish',
      () async {
        final process = _Process();
        final operation = _Clock().dispatcher().start(
          sessionId: _session,
          lease: _lease(),
          limits: ToolchainProtocolLimits(),
          launch: (_) async => process,
        );
        await _flush();
        process.output.add([
          ..._accepted(),
          ..._bytes(2, 'stdout', {'text': 'actual'}),
          ..._done(3),
        ]);
        var completed = false;
        unawaited(
          operation.result.then((_) {
            completed = true;
          }),
        );
        await _flush();
        expect(completed, isFalse);
        process.diagnostic.add([0xf0, 0x9f]);
        process.diagnostic.add([0x98, 0x80]);
        await process.finish();
        final result = await operation.result;
        expect(result.status, ToolchainDispatchStatus.completed);
        expect(result.stdout, 'actual');
        expect(result.diagnostics, '😀');
        expect(result.confirmedStop, isTrue);
        await operation.done;
      },
    );

    test(
      'correlated driver timeout/cancel preserves real exit and does not invent host stop',
      () async {
        for (final code in ['timeout', 'cancelled']) {
          final process = _Process();
          final operation = _Clock().dispatcher().start(
            sessionId: _session,
            lease: _lease(),
            limits: ToolchainProtocolLimits(),
            launch: (_) async => process,
          );
          await _flush();
          process.output.add([
            ..._accepted(),
            ..._bytes(2, 'error', {
              'code': code,
              'text': 'actual driver outcome',
              'exitCode': 7,
              'outputTruncated': false,
            }),
          ]);
          await process.finish(code: 7);
          final result = await operation.result;
          expect(
            result.status,
            code == 'timeout'
                ? ToolchainDispatchStatus.timedOut
                : ToolchainDispatchStatus.cancelled,
          );
          expect(result.exitCode, 7);
          expect(result.confirmedStop, isTrue);
          expect(result.cancelRequested, isFalse);
          expect(process.stops, isEmpty);
          await operation.done;
        }
      },
    );

    test(
      'launcher exception supplies no invented cleanup receipt or reusable lane',
      () async {
        final dispatcher = _Clock().dispatcher();
        final operation = dispatcher.start(
          sessionId: _session,
          lease: _lease(),
          limits: ToolchainProtocolLimits(),
          launch: (_) async => throw StateError('launch failed'),
        );
        final result = await operation.result;
        expect(result.status, ToolchainDispatchStatus.protocolFailed);
        expect(result.confirmedStop, isFalse);
        expect(
          () => dispatcher.start(
            sessionId: _session,
            lease: _lease(),
            limits: ToolchainProtocolLimits(),
            launch: (_) async => _Process(),
          ),
          _failure('busy'),
        );
      },
    );

    test(
      'terminal/exit mismatch or unconfirmed cleanup cannot be successful',
      () async {
        for (final confirmed in [true, false]) {
          final process = _Process();
          final dispatcher = _Clock().dispatcher();
          final operation = dispatcher.start(
            sessionId: _session,
            lease: _lease(),
            limits: ToolchainProtocolLimits(),
            launch: (_) async => process,
          );
          await _flush();
          process.output.add([..._accepted(), ..._done(2)]);
          await process.finish(code: confirmed ? 1 : 0, confirmed: confirmed);
          final result = await operation.result;
          expect(result.status, ToolchainDispatchStatus.protocolFailed);
          expect(result.confirmedStop, confirmed);
          if (confirmed) {
            await operation.done;
          } else {
            expect(
              () => dispatcher.start(
                sessionId: _session,
                lease: _lease(),
                limits: ToolchainProtocolLimits(),
                launch: (_) async => _Process(),
              ),
              _failure('busy'),
            );
          }
        }
      },
    );
  });

  group('owner-bound preview delivery, no HTTP listener proof', () {
    Map<String, Object> descriptor() => {
      'presentation': 'caller',
      'frontMode': 'none',
      'bridgeHost': '127.0.0.1',
      'bridgePort': 38127,
      'bridgeHealthPath': '/__qfli/health',
      'bridgeBasePath': '/owned-token/',
      'frontHost': '127.0.0.1',
      'frontPort': 38127,
      'frontHealthPath': '/__qfli/health',
      'healthOk': true,
      'startURL': 'http://127.0.0.1:38127/owned-token/index.html',
      'startupTimeoutMs': 10000,
    };

    for (final scenario in [
      'matching',
      'wrong-session',
      'wrong-port',
      'wrong-base-path',
      'missing',
    ]) {
      test(
        '$scenario binding is explicit and never inferred from healthOk',
        () async {
          final process = _Process();
          final events = <ToolchainEvent>[];
          final preview = descriptor();
          if (scenario == 'wrong-port') {
            preview['bridgePort'] = 38128;
            preview['frontPort'] = 38128;
            preview['startURL'] =
                'http://127.0.0.1:38128/owned-token/index.html';
          }
          if (scenario == 'wrong-base-path') {
            preview['bridgeBasePath'] = '/foreign-token/';
            preview['startURL'] =
                'http://127.0.0.1:38127/foreign-token/index.html';
          }
          final operation = _Clock().dispatcher().start(
            sessionId: _session,
            lease: _lease(),
            limits: ToolchainProtocolLimits(),
            launch: (_) async => process,
            onEvent: events.add,
            validatePreviewBinding: scenario == 'missing'
                ? null
                : (context, metadata) {
                    final expectedSession = scenario == 'wrong-session'
                        ? 'foreign'
                        : _session;
                    return context.sessionId == expectedSession &&
                        context.active &&
                        metadata.fields['frontPort'] == 38127 &&
                        metadata.fields['bridgeBasePath'] == '/owned-token/' &&
                        metadata.fields['startURL'] ==
                            'http://127.0.0.1:38127/owned-token/index.html';
                  },
          );
          await _flush();
          process.output.add([
            ..._accepted(),
            ..._bytes(2, 'preview-ready', {'preview': preview}),
          ]);
          await _flush();
          if (scenario == 'matching') {
            expect(events.whereType<ToolchainPreviewEvent>(), hasLength(1));
            process.output.add(_done(3));
          } else {
            expect(events.whereType<ToolchainPreviewEvent>(), isEmpty);
            expect(process.stops, [ToolchainStopReason.protocolFailed]);
          }
          await process.finish();
          final result = await operation.result;
          expect(
            result.previewReadiness,
            scenario == 'matching'
                ? ToolchainPreviewReadiness.ownerValidated
                : scenario == 'missing'
                ? ToolchainPreviewReadiness.unavailable
                : ToolchainPreviewReadiness.bindingMismatch,
          );
          expect(
            result.status,
            scenario == 'matching'
                ? ToolchainDispatchStatus.completed
                : ToolchainDispatchStatus.protocolFailed,
          );
          if (scenario == 'missing')
            expect(result.code, 'toolchain_unavailable');
          await operation.done;
        },
      );
    }
  });
}
