import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/services/process_supervisor.dart';

void main() {
  test(
    'onRegistered observes immediate stdout and stderr before start completes',
    () async {
      var stdoutSourceEmittedBeforeStart = false;
      var stderrSourceEmittedBeforeStart = false;
      var startCompleted = false;
      final process = _FakeProcess(
        pid: 61,
        stdoutBytes: <int>[65, 66],
        stderrBytes: <int>[67, 68],
        synchronousInitialOutput: true,
        onStdoutInitialEmission: () {
          stdoutSourceEmittedBeforeStart = !startCompleted;
        },
        onStderrInitialEmission: () {
          stderrSourceEmittedBeforeStart = !startCompleted;
        },
        exitCode: 0,
      );
      late ProcessSupervisor supervisor;
      var registered = false;
      final stdout = <int>[];
      final stderr = <int>[];
      supervisor = ProcessSupervisor(
        processStarter:
            (
              String executable,
              List<String> arguments, {
              String? workingDirectory,
              Map<String, String>? environment,
              bool includeParentEnvironment = true,
              bool runInShell = false,
              ProcessStartMode mode = ProcessStartMode.normal,
            }) async {
              expect(registered, isTrue);
              expect(supervisor.activeCount, 1);
              return process;
            },
      );
      final managed = await supervisor
          .start(
            'fixture',
            const <String>[],
            onRegistered: (registeredProcess) {
              registered = true;
              expect(
                supervisor.activeProcesses.single,
                same(registeredProcess),
              );
              registeredProcess.stdout.listen((bytes) {
                stdout.addAll(bytes);
              });
              registeredProcess.stderr.listen((bytes) {
                stderr.addAll(bytes);
              });
            },
          )
          .then((managed) {
            startCompleted = true;
            return managed;
          });
      process.complete();
      await managed.exitCode;
      expect(stdout, <int>[65, 66]);
      expect(stderr, <int>[67, 68]);
      expect(stdoutSourceEmittedBeforeStart, isTrue);
      expect(stderrSourceEmittedBeforeStart, isTrue);
      expect(supervisor.activeCount, 0);
    },
  );

  test(
    'onRegistered failure skips starter and closes registered streams',
    () async {
      final failure = StateError('registration callback failed');
      var starts = 0;
      late ManagedProcess registered;
      late Future<void> stdoutDone;
      late Future<void> stderrDone;
      late Future<void> exitAssertion;
      final supervisor = ProcessSupervisor(
        processStarter:
            (
              String executable,
              List<String> arguments, {
              String? workingDirectory,
              Map<String, String>? environment,
              bool includeParentEnvironment = true,
              bool runInShell = false,
              ProcessStartMode mode = ProcessStartMode.normal,
            }) async {
              starts++;
              return _FakeProcess(pid: 62, exitCode: 0);
            },
      );
      final starting = supervisor.start(
        'fixture',
        const <String>[],
        onRegistered: (process) {
          registered = process;
          stdoutDone = process.stdout.drain<void>();
          stderrDone = process.stderr.drain<void>();
          exitAssertion = expectLater(process.exitCode, throwsA(same(failure)));
          throw failure;
        },
      );
      await expectLater(starting, throwsA(same(failure)));
      expect(supervisor.activeCount, 0);
      expect(registered.isDone, isTrue);
      await exitAssertion;
      await Future.wait<void>(<Future<void>>[stdoutDone, stderrDone]);
      await registered.cancel();
      expect(starts, 0);
      expect(registered.isDone, isTrue);
      expect(supervisor.activeCount, 0);
      await supervisor.dispose();
    },
  );

  test(
    'onRegistered failure releases ownership with paused output listeners',
    () async {
      final failure = StateError('registration callback failed');
      late ManagedProcess registered;
      StreamSubscription<List<int>>? stdout;
      StreamSubscription<List<int>>? stderr;
      final supervisor = ProcessSupervisor(
        processStarter:
            (
              String executable,
              List<String> arguments, {
              String? workingDirectory,
              Map<String, String>? environment,
              bool includeParentEnvironment = true,
              bool runInShell = false,
              ProcessStartMode mode = ProcessStartMode.normal,
            }) async => _FakeProcess(pid: 63, exitCode: 0),
      );
      final starting = supervisor.start(
        'fixture',
        const <String>[],
        onRegistered: (process) {
          registered = process;
          stdout = process.stdout.listen((_) {});
          stderr = process.stderr.listen((_) {});
          stdout!.pause();
          stderr!.pause();
          throw failure;
        },
      );

      await expectLater(starting, throwsA(same(failure)));
      expect(registered.isDone, isTrue);
      expect(supervisor.activeCount, 0);
      await stdout!.cancel();
      await stderr!.cancel();
      await supervisor.dispose();
    },
  );

  test(
    'starter failure after registration retains the original failure',
    () async {
      final failure = ProcessException(
        'fixture',
        const <String>[],
        'start failed',
      );
      late ManagedProcess registered;
      late Future<void> stdoutDone;
      late Future<void> stderrDone;
      late Future<void> exitAssertion;
      var callbacks = 0;
      var starts = 0;
      final supervisor = ProcessSupervisor(
        processStarter:
            (
              String executable,
              List<String> arguments, {
              String? workingDirectory,
              Map<String, String>? environment,
              bool includeParentEnvironment = true,
              bool runInShell = false,
              ProcessStartMode mode = ProcessStartMode.normal,
            }) async {
              starts++;
              expect(callbacks, 1);
              throw failure;
            },
      );
      final starting = supervisor.start(
        'fixture',
        const <String>[],
        onRegistered: (process) {
          callbacks++;
          registered = process;
          stdoutDone = process.stdout.drain<void>();
          stderrDone = process.stderr.drain<void>();
          exitAssertion = expectLater(process.exitCode, throwsA(same(failure)));
        },
      );
      await expectLater(starting, throwsA(same(failure)));
      expect(supervisor.activeCount, 0);
      expect(registered.isDone, isTrue);
      await exitAssertion;
      await Future.wait<void>(<Future<void>>[stdoutDone, stderrDone]);
      await registered.cancel();
      expect(callbacks, 1);
      expect(starts, 1);
      expect(supervisor.activeCount, 0);
      expect(registered.isDone, isTrue);
    },
  );

  test('forwards output and removes a naturally completed process', () async {
    final process = _FakeProcess(
      pid: 41,
      stdoutBytes: <int>[1, 2],
      stderrBytes: <int>[3],
      exitCode: 7,
    );
    final supervisor = ProcessSupervisor(
      processStarter:
          (
            String executable,
            List<String> arguments, {
            String? workingDirectory,
            Map<String, String>? environment,
            bool includeParentEnvironment = true,
            bool runInShell = false,
            ProcessStartMode mode = ProcessStartMode.normal,
          }) async {
            return process as Process;
          },
    );

    final managed = await supervisor.start('fixture', <String>['arg']);
    final stdout = managed.stdout.expand((chunk) => chunk).toList();
    final stderr = managed.stderr.expand((chunk) => chunk).toList();
    process.complete();

    expect(await managed.exitCode, 7);
    expect(await stdout, <int>[1, 2]);
    expect(await stderr, <int>[3]);
    expect(supervisor.activeCount, 0);
    expect(managed.isDone, isTrue);
  });

  test(
    'registers before starter completion and cancellation is idempotent',
    () async {
      final starterCompleter = Completer<Process>();
      final process = _FakeProcess(pid: 99, exitCode: -15);
      final supervisor = ProcessSupervisor(
        processStarter:
            (
              String executable,
              List<String> arguments, {
              String? workingDirectory,
              Map<String, String>? environment,
              bool includeParentEnvironment = true,
              bool runInShell = false,
              ProcessStartMode mode = ProcessStartMode.normal,
            }) => starterCompleter.future,
      );

      final startFuture = supervisor.start('fixture', const <String>[]);
      await Future<void>.delayed(Duration.zero);
      expect(supervisor.activeCount, 1);

      final managed =
          await Future.wait<ManagedProcess>(<Future<ManagedProcess>>[
            startFuture,
            Future<ManagedProcess>.microtask(() async {
              starterCompleter.complete(process);
              return startFuture;
            }),
          ]).then((values) => values.first);
      final firstCancel = managed.cancel();
      final secondCancel = managed.cancel();
      process.completeWhenKilled = true;

      await Future.wait(<Future<void>>[firstCancel, secondCancel]);
      expect(process.killCount, 1);
      expect(process.stdinClosed, isTrue);
      expect(await managed.exitCode, -15);
      expect(supervisor.activeCount, 0);
    },
  );

  test('uses Windows tree termination and falls back to direct kill', () async {
    final process = _FakeProcess(pid: 123, exitCode: -1);
    var terminatedPid = 0;
    final supervisor = ProcessSupervisor(
      isWindows: true,
      windowsProcessTreeTerminator: (pid) async {
        terminatedPid = pid;
        process.complete();
        return true;
      },
      processStarter:
          (
            String executable,
            List<String> arguments, {
            String? workingDirectory,
            Map<String, String>? environment,
            bool includeParentEnvironment = true,
            bool runInShell = false,
            ProcessStartMode mode = ProcessStartMode.normal,
          }) async {
            return process as Process;
          },
    );

    final managed = await supervisor.start('fixture', const <String>[]);
    await managed.cancel();

    expect(terminatedPid, 123);
    expect(process.killCount, 0);
    expect(supervisor.activeCount, 0);
  });

  test(
    'Windows tree termination starts before blocked stdin and retains ownership',
    () async {
      final process = _FakeProcess(pid: 474, exitCode: 0);
      final treeEntered = Completer<void>();
      final treeResult = Completer<bool>();
      var treeCalls = 0;
      var stdinSettled = false;
      var cancellationSettled = false;
      final supervisor = ProcessSupervisor(
        isWindows: true,
        windowsProcessTreeTerminator: (pid) {
          expect(pid, process.pid);
          treeCalls++;
          treeEntered.complete();
          return treeResult.future;
        },
        processStarter:
            (
              String executable,
              List<String> arguments, {
              String? workingDirectory,
              Map<String, String>? environment,
              bool includeParentEnvironment = true,
              bool runInShell = false,
              ProcessStartMode mode = ProcessStartMode.normal,
            }) async => process,
      );
      final managed = await supervisor.start('fixture', const []);
      // Hold actual queued input and its done event, not just the cancel call.
      process.pauseStdin();
      process.stdin.add([65]);
      final stdinDone = process.stdin.done.then<void>((_) {
        stdinSettled = true;
      });
      final cancellation = managed.cancel().whenComplete(() {
        cancellationSettled = true;
      });
      try {
        await treeEntered.future.timeout(const Duration(seconds: 1));
        expect(treeCalls, 1);
        expect(stdinSettled, isFalse);
        expect(cancellationSettled, isFalse);
        expect(process.killCount, 0);

        // Root exit cannot release the owner while the tree command is pending.
        process.complete();
        expect(await process.exitCode, 0);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(managed.isDone, isFalse);
        expect(supervisor.activeCount, 1);
        expect(cancellationSettled, isFalse);
        expect(stdinSettled, isFalse);

        treeResult.complete(true);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(process.killCount, 0);
        expect(managed.isDone, isFalse);
        expect(supervisor.activeCount, 1);
        expect(cancellationSettled, isFalse);
        expect(stdinSettled, isFalse);
      } finally {
        if (!treeResult.isCompleted) treeResult.complete(true);
        process.resumeStdin();
        process.complete();
        await cancellation.timeout(const Duration(seconds: 2));
        await stdinDone;
      }
      expect(cancellationSettled, isTrue);
      expect(stdinSettled, isTrue);
      expect(process.killCount, 0);
      expect(await managed.exitCode, 0);
      expect(managed.isDone, isTrue);
      expect(supervisor.activeCount, 0);
    },
  );

  for (final treeThrows in [false, true]) {
    final treeFailure = treeThrows ? 'throwing' : 'unavailable';
    test(
      'Windows $treeFailure tree fallback kills before blocked stdin settles',
      () async {
        final process = _FakeProcess(pid: 475, exitCode: -1);
        final treeEntered = Completer<void>();
        var stdinSettled = false;
        var cancellationSettled = false;
        final supervisor = ProcessSupervisor(
          isWindows: true,
          windowsProcessTreeTerminator: (pid) async {
            expect(pid, process.pid);
            treeEntered.complete();
            if (treeThrows) throw StateError('tree command unavailable');
            return false;
          },
          processStarter:
              (
                String executable,
                List<String> arguments, {
                String? workingDirectory,
                Map<String, String>? environment,
                bool includeParentEnvironment = true,
                bool runInShell = false,
                ProcessStartMode mode = ProcessStartMode.normal,
              }) async => process,
        );
        final managed = await supervisor.start('fixture', const []);
        process.pauseStdin();
        process.stdin.add([66]);
        final stdinDone = process.stdin.done.then<void>((_) {
          stdinSettled = true;
        });
        final cancellation = managed.cancel().whenComplete(() {
          cancellationSettled = true;
        });
        try {
          await treeEntered.future.timeout(const Duration(seconds: 1));
          await Future<void>.delayed(const Duration(milliseconds: 20));
          expect(process.killSignals, [ProcessSignal.sigterm]);
          expect(await process.exitCode, -1);
          expect(stdinSettled, isFalse);
          expect(cancellationSettled, isFalse);
          expect(managed.isDone, isFalse);
          expect(supervisor.activeCount, 1);
        } finally {
          process.resumeStdin();
          process.complete();
          await cancellation.timeout(const Duration(seconds: 2));
          await stdinDone;
        }
        expect(stdinSettled, isTrue);
        expect(cancellationSettled, isTrue);
        expect(process.killCount, 1);
        expect(await managed.exitCode, -1);
        expect(managed.isDone, isTrue);
        expect(supervisor.activeCount, 0);
      },
    );
  }

  test(
    'POSIX cancellation escalates an ignored TERM and drains output',
    () async {
      final process = _FakeProcess(
        pid: 471,
        stdoutBytes: <int>[1, 2, 3],
        stderrBytes: <int>[4, 5],
        exitCode: -9,
      )..ignoreTerm = true;
      final supervisor = ProcessSupervisor(
        isWindows: false,
        processStarter:
            (
              String executable,
              List<String> arguments, {
              String? workingDirectory,
              Map<String, String>? environment,
              bool includeParentEnvironment = true,
              bool runInShell = false,
              ProcessStartMode mode = ProcessStartMode.normal,
            }) async => process,
      );
      final managed = await supervisor.start('fixture', const []);
      final output = managed.stdout.expand((bytes) => bytes).toList();
      final errors = managed.stderr.expand((bytes) => bytes).toList();

      await managed.cancel().timeout(const Duration(seconds: 3));

      expect(process.killSignals, [
        ProcessSignal.sigterm,
        ProcessSignal.sigkill,
      ]);
      expect(await managed.exitCode, -9);
      expect(await output, [1, 2, 3]);
      expect(await errors, [4, 5]);
      expect(supervisor.activeCount, 0);
    },
  );

  test(
    'Windows unavailable tree command keeps its direct kill fallback',
    () async {
      final process = _FakeProcess(pid: 472, exitCode: -1);
      final supervisor = ProcessSupervisor(
        isWindows: true,
        windowsProcessTreeTerminator: (_) async => false,
        processStarter:
            (
              String executable,
              List<String> arguments, {
              String? workingDirectory,
              Map<String, String>? environment,
              bool includeParentEnvironment = true,
              bool runInShell = false,
              ProcessStartMode mode = ProcessStartMode.normal,
            }) async => process,
      );
      final managed = await supervisor.start('fixture', const []);

      await managed.cancel();

      expect(process.killSignals, [ProcessSignal.sigterm]);
      expect(supervisor.activeCount, 0);
    },
  );

  test(
    'natural exit cannot clean up while cancellation is still pending',
    () async {
      final process = _FakeProcess(pid: 473, exitCode: 0);
      final supervisor = ProcessSupervisor(
        isWindows: false,
        processStarter:
            (
              String executable,
              List<String> arguments, {
              String? workingDirectory,
              Map<String, String>? environment,
              bool includeParentEnvironment = true,
              bool runInShell = false,
              ProcessStartMode mode = ProcessStartMode.normal,
            }) async => process,
      );
      final managed = await supervisor.start('fixture', const []);
      process.completeExitOnly();
      await Future<void>.delayed(Duration.zero);
      process.pauseStdin();
      final cancellation = managed.cancel();
      process.closeOutputStreams();
      try {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(managed.isDone, isFalse);
        expect(supervisor.activeCount, 1);
      } finally {
        process.resumeStdin();
        await cancellation;
      }
      expect(managed.isDone, isTrue);
      expect(supervisor.activeCount, 0);
    },
  );
}

class _ImmediateOutputStream extends Stream<List<int>> {
  _ImmediateOutputStream(
    this.initial,
    this.remaining, {
    this.onInitialEmission,
  });

  final List<int> initial;
  final Stream<List<int>> remaining;
  final void Function()? onInitialEmission;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final subscription = remaining.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
    if (initial.isNotEmpty) {
      onInitialEmission?.call();
      onData?.call(List<int>.of(initial));
    }
    return subscription;
  }
}

class _FakeProcess implements Process {
  _FakeProcess({
    required this.pid,
    required int exitCode,
    List<int> stdoutBytes = const <int>[],
    List<int> stderrBytes = const <int>[],
    bool synchronousInitialOutput = false,
    void Function()? onStdoutInitialEmission,
    void Function()? onStderrInitialEmission,
  }) : _exitCode = Completer<int>(),
       _stdoutController = StreamController<List<int>>(),
       _stderrController = StreamController<List<int>>(),
       stdinController = StreamController<List<int>>() {
    _stdinSubscription = stdinController.stream.listen((_) {});
    _plannedExitCode = exitCode;
    stdout = synchronousInitialOutput
        ? _ImmediateOutputStream(
            stdoutBytes,
            _stdoutController.stream,
            onInitialEmission: onStdoutInitialEmission,
          )
        : _stdoutController.stream;
    stderr = synchronousInitialOutput
        ? _ImmediateOutputStream(
            stderrBytes,
            _stderrController.stream,
            onInitialEmission: onStderrInitialEmission,
          )
        : _stderrController.stream;
    stdin = IOSink(stdinController.sink);
    if (!synchronousInitialOutput) {
      if (stdoutBytes.isNotEmpty) _stdoutController.add(stdoutBytes);
      if (stderrBytes.isNotEmpty) _stderrController.add(stderrBytes);
    }
  }

  final Completer<int> _exitCode;
  final StreamController<List<int>> _stdoutController;
  final StreamController<List<int>> _stderrController;
  final StreamController<List<int>> stdinController;
  late final StreamSubscription<List<int>> _stdinSubscription;
  late final int _plannedExitCode;

  @override
  final int pid;

  @override
  late final Future<int> exitCode = _exitCode.future;

  @override
  late final IOSink stdin;

  @override
  late final Stream<List<int>> stdout;

  @override
  late final Stream<List<int>> stderr;

  int killCount = 0;
  final killSignals = <ProcessSignal>[];
  bool completeWhenKilled = false;
  bool ignoreTerm = false;

  bool get stdinClosed => stdinController.isClosed;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killCount++;
    killSignals.add(signal);
    if (ignoreTerm && signal == ProcessSignal.sigterm) return true;
    if (completeWhenKilled || !_exitCode.isCompleted) {
      complete();
    }
    return true;
  }

  void complete() {
    completeExitOnly();
    closeOutputStreams();
  }

  void pauseStdin() => _stdinSubscription.pause();

  void resumeStdin() => _stdinSubscription.resume();

  void completeExitOnly() {
    if (!_exitCode.isCompleted) _exitCode.complete(_plannedExitCode);
  }

  void closeOutputStreams() {
    if (!_stdoutController.isClosed) _stdoutController.close();
    if (!_stderrController.isClosed) _stderrController.close();
  }
}
