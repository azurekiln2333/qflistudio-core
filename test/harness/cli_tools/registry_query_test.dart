@Timeout(Duration(seconds: 30))
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/cli_tools/windows_environment.dart';
import 'package:qfli_studio_core/services/process_supervisor.dart';

void main() {
  group('RegQueryWindowsRegistryReader output handling', () {
    test('parses a successful query', () async {
      final reader = RegQueryWindowsRegistryReader(
        runner: _FixedRunner(
          const RegistryQueryOutput(
            exitCode: 0,
            stdout:
                'HKEY_LOCAL_MACHINE\\E\n'
                '    Path    REG_EXPAND_SZ    %SystemRoot%\\System32\n'
                '    PATHEXT    REG_SZ    .COM;.EXE\n',
          ),
        ),
      );

      final values = await reader.readValues(keyPath: kMachineEnvironmentKey);
      expect(values['Path'], r'%SystemRoot%\System32');
      expect(values['PATHEXT'], '.COM;.EXE');
    });

    test('readValue matches the name case-insensitively', () async {
      final reader = RegQueryWindowsRegistryReader(
        runner: _FixedRunner(
          const RegistryQueryOutput(
            exitCode: 0,
            stdout: '    path    REG_SZ    C:\\bin\n',
          ),
        ),
      );

      expect(
        await reader.readValue(keyPath: 'HKLM\\E', valueName: 'Path'),
        r'C:\bin',
      );
      expect(
        await reader.readValue(keyPath: 'HKLM\\E', valueName: 'PATH'),
        r'C:\bin',
      );
    });

    test('returns nothing for a non-zero exit, timeout or overflow', () async {
      for (final output in <RegistryQueryOutput>[
        const RegistryQueryOutput(
          exitCode: 1,
          stdout: '    Path    REG_SZ    C:\\bin\n',
        ),
        const RegistryQueryOutput(exitCode: -1, stdout: '', timedOut: true),
        const RegistryQueryOutput(
          exitCode: -1,
          stdout: '    Path    REG_SZ    C:\\bin\n',
          outputLimitExceeded: true,
        ),
      ]) {
        final reader = RegQueryWindowsRegistryReader(
          runner: _FixedRunner(output),
        );
        expect(
          await reader.readValues(keyPath: kMachineEnvironmentKey),
          isEmpty,
          reason: output.toString(),
        );
      }
    });

    test('a throwing runner degrades to an empty result', () async {
      final reader = RegQueryWindowsRegistryReader(runner: _ThrowingRunner());
      expect(await reader.readValues(keyPath: kMachineEnvironmentKey), isEmpty);
      expect(
        await reader.readValue(
          keyPath: kMachineEnvironmentKey,
          valueName: 'Path',
        ),
        isNull,
      );
    });
  });

  group('SupervisedRegistryQueryRunner', () {
    test('captures bounded stdout and cancels a hung query', () async {
      final process = _FakeProcess();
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
            }) async => process as Process,
      );
      final runner = SupervisedRegistryQueryRunner(supervisor: supervisor);

      final result = await runner.run(
        const <String>['query', kMachineEnvironmentKey],
        timeout: const Duration(milliseconds: 30),
        maxOutputBytes: 1024,
      );

      // 超时必须真正结束子进程；不能把活着的 reg 留给下一次查询。
      expect(result.timedOut, isTrue);
      expect(result.succeeded, isFalse);
      expect(result.exitCode, -1);
      expect(process.killCount, greaterThan(0));
      expect(supervisor.activeCount, 0);
    });

    test('reports overflow and keeps the captured prefix', () async {
      final process = _FakeProcess(stdoutBytes: List<int>.filled(256, 0x41));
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
            }) async => process as Process,
      );
      final runner = SupervisedRegistryQueryRunner(supervisor: supervisor);

      final future = runner.run(
        const <String>['query', kMachineEnvironmentKey],
        timeout: const Duration(seconds: 2),
        maxOutputBytes: 32,
      );
      await Future<void>.delayed(Duration.zero);
      process.complete();

      final result = await future;
      expect(result.outputLimitExceeded, isTrue);
      expect(result.exitCode, -1);
      expect(result.stdout.length, 32);
    });

    test('keeps stdout that the child writes before start() returns', () async {
      final process = _FakeProcess(
        stdoutBytes:
            'HKEY_LOCAL_MACHINE\\E\n    Path    REG_SZ    C:\\bin\n'.codeUnits,
      );
      final runner = SupervisedRegistryQueryRunner(
        supervisor: ProcessSupervisor(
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
              }) async {
                process.complete();
                return process as Process;
              },
        ),
      );

      final result = await runner.run(
        const <String>['query', kMachineEnvironmentKey],
        timeout: const Duration(seconds: 2),
        maxOutputBytes: 1024,
      );

      expect(result.succeeded, isTrue);
      expect(result.stdout, contains(r'C:\bin'));
      expect(
        RegQueryWindowsRegistryReader.parseQueryOutput(result.stdout)['Path'],
        r'C:\bin',
      );
    });

    test('returns a start failure without throwing', () async {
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
            }) async => throw const ProcessException('reg', <String>[]),
      );
      final runner = SupervisedRegistryQueryRunner(supervisor: supervisor);

      final result = await runner.run(
        const <String>['query', kMachineEnvironmentKey],
        timeout: const Duration(seconds: 1),
        maxOutputBytes: 1024,
      );

      expect(result.succeeded, isFalse);
      expect(result.stdout, isEmpty);
    });
  });
}

class _FixedRunner implements RegistryQueryRunner {
  _FixedRunner(this.output);

  final RegistryQueryOutput output;

  @override
  Future<RegistryQueryOutput> run(
    List<String> arguments, {
    required Duration timeout,
    required int maxOutputBytes,
  }) async => output;
}

class _ThrowingRunner implements RegistryQueryRunner {
  @override
  Future<RegistryQueryOutput> run(
    List<String> arguments, {
    required Duration timeout,
    required int maxOutputBytes,
  }) async => throw StateError('registry unavailable');
}

class _FakeProcess implements Process {
  _FakeProcess({List<int> stdoutBytes = const <int>[], int exitCode = 0})
    : _exitCode = Completer<int>(),
      _stdoutController = StreamController<List<int>>(),
      _stderrController = StreamController<List<int>>() {
    _stdinController.stream.listen((_) {});
    stdout = _stdoutController.stream;
    stderr = _stderrController.stream;
    stdin = IOSink(_stdinController.sink);
    _plannedExitCode = exitCode;
    if (stdoutBytes.isNotEmpty) _stdoutController.add(stdoutBytes);
  }

  final Completer<int> _exitCode;
  final StreamController<List<int>> _stdoutController;
  final StreamController<List<int>> _stderrController;
  final StreamController<List<int>> _stdinController =
      StreamController<List<int>>();
  late final int _plannedExitCode;

  int killCount = 0;

  @override
  int get pid => 9001;

  @override
  late final Future<int> exitCode = _exitCode.future;

  @override
  late final IOSink stdin;

  @override
  late final Stream<List<int>> stdout;

  @override
  late final Stream<List<int>> stderr;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killCount += 1;
    complete();
    return true;
  }

  void complete() {
    if (!_exitCode.isCompleted) _exitCode.complete(_plannedExitCode);
    if (!_stdoutController.isClosed) _stdoutController.close();
    if (!_stderrController.isClosed) _stderrController.close();
    if (!_stdinController.isClosed) _stdinController.close();
  }
}
