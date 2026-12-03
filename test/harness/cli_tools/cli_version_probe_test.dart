@Timeout(Duration(seconds: 30))
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_resolver.dart';
import 'package:qfli_studio_core/services/process_supervisor.dart';

void main() {
  test('merges stdout and stderr into one bounded probe result', () async {
    final process = _FakeProcess(
      stdoutBytes: <int>[0x31, 0x2E, 0x30],
      stderrBytes: <int>[0x20, 0x2D, 0x20, 0x62],
      exitCode: 0,
    );
    final probe = SupervisedCliVersionProbe(
      supervisor: ProcessSupervisor(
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
      ),
    );

    final future = probe.run(
      executable: '/usr/bin/git',
      arguments: const <String>['--version'],
      workingDirectory: '/work',
      environment: const <String, String>{'PATH': '/usr/bin'},
      runInShell: false,
    );
    await Future<void>.delayed(Duration.zero);
    process.complete();

    final output = await future;
    expect(output.exitCode, 0);
    expect(output.timedOut, isFalse);
    expect(output.outputLimitExceeded, isFalse);
    // 两个管道都保留：CLI 常把版本写进 stderr。
    expect(output.output, contains('1.0'));
    expect(output.output, contains(' - b'));
  });

  test('caps output and reports the overflow instead of truncating silently', () async {
    final process = _FakeProcess(
      stdoutBytes: List<int>.filled(4096, 0x78),
      exitCode: 0,
    );
    final probe = SupervisedCliVersionProbe(
      supervisor: ProcessSupervisor(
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
      ),
      maxOutputBytes: 64,
    );

    final future = probe.run(
      executable: '/usr/bin/node',
      arguments: const <String>['--version'],
      workingDirectory: '/work',
      environment: const <String, String>{},
      runInShell: false,
    );
    await Future<void>.delayed(Duration.zero);
    process.complete();

    final output = await future;
    expect(output.outputLimitExceeded, isTrue);
    expect(output.exitCode, -1);
    expect(output.output.length, 64);
  });

  test('cancels a hung probe and reports a timeout', () async {
    final process = _FakeProcess();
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
          }) async => process as Process,
      windowsProcessTreeTerminator: (_) async {
        process.complete();
        return true;
      },
    );
    final probe = SupervisedCliVersionProbe(
      supervisor: supervisor,
      timeout: const Duration(milliseconds: 30),
    );

    final output = await probe.run(
      executable: '/usr/bin/pi',
      arguments: const <String>['--version'],
      workingDirectory: '/work',
      environment: const <String, String>{},
      runInShell: false,
    );

    expect(output.timedOut, isTrue);
    expect(output.exitCode, -1);
    expect(supervisor.activeCount, 0);
  });

  test('keeps output that the child writes before start() returns', () async {
    // 极短的 --version 可能已写完并退出，而 start() 尚未返回。注册后立即
    // 订阅才不会丢掉这些字节。
    final process = _FakeProcess(
      stdoutBytes: <int>[0x32, 0x2E, 0x30],
      exitCode: 0,
    );
    var started = false;
    final probe = SupervisedCliVersionProbe(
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
              started = true;
              return process as Process;
            },
      ),
    );

    final output = await probe.run(
      executable: '/usr/bin/claude',
      arguments: const <String>['--version'],
      workingDirectory: '/work',
      environment: const <String, String>{},
      runInShell: false,
    );

    expect(started, isTrue);
    expect(output.startFailed, isFalse);
    expect(output.output, '2.0');
  });

  test('completes once per pipe error and keeps bytes after it', () async {
    // 受监督子进程在管道报错后仍会关闭流并送 done：错误和 done 都会调用
    // 同一个 Completer。未加保护的 complete() 会抛 StateError；吞掉错误
    // 再取消订阅则会丢掉错误之后送到的字节。
    final process = _FakeProcess(exitCode: 0);
    bool? sawIncludeParentEnvironment;
    Map<String, String>? sawEnvironment;
    final probe = SupervisedCliVersionProbe(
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
              sawIncludeParentEnvironment = includeParentEnvironment;
              sawEnvironment = environment;
              return process as Process;
            },
      ),
    );

    final future = probe.run(
      executable: '/usr/bin/codex',
      arguments: const <String>['--version'],
      workingDirectory: '/work',
      environment: const <String, String>{'PATH': '/usr/bin'},
      runInShell: false,
    );
    await Future<void>.delayed(Duration.zero);
    // 两个管道都先报错，再各送一段字节，最后关闭并送 done。错误和 done 都
    // 会完成同一个 Completer；报错之后的字节也必须照常追加。
    process
      ..addStdoutError(StateError('stdout pipe broke'))
      ..addStdout(<int>[0x33, 0x2E, 0x31])
      ..addStderrError(StateError('stderr pipe broke'))
      ..addStderr(<int>[0x20, 0x2D, 0x20, 0x73]);
    // 让两个管道的事件先送到探测器，再让子进程退出。
    for (var turn = 0; turn < 4; turn++) {
      await Future<void>.delayed(Duration.zero);
    }
    process.complete();

    final output = await future;

    // 探测自己合并环境：不得再叠加父进程环境。
    expect(sawIncludeParentEnvironment, isFalse);
    expect(sawEnvironment, const <String, String>{'PATH': '/usr/bin'});
    expect(output.startFailed, isFalse);
    expect(output.exitCode, 0);
    expect(output.timedOut, isFalse);
    expect(output.outputLimitExceeded, isFalse);
    // 报错之后的字节不能丢，两个管道都要保留。
    expect(output.output, contains('3.1'));
    expect(output.output, contains(' - s'));
    expect(output.output.length, 7);
  });

  test('reports a start failure instead of throwing', () async {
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
          }) async => throw const ProcessException('missing', <String>[]),
    );
    final probe = SupervisedCliVersionProbe(supervisor: supervisor);

    final output = await probe.run(
      executable: '/missing/tool',
      arguments: const <String>['--version'],
      workingDirectory: '/work',
      environment: const <String, String>{},
      runInShell: false,
    );

    expect(output.startFailed, isTrue);
    expect(output.exitCode, -1);
    expect(output.output, isEmpty);
  });
}

class _FakeProcess implements Process {
  _FakeProcess({
    List<int> stdoutBytes = const <int>[],
    List<int> stderrBytes = const <int>[],
    int exitCode = 0,
  }) : _exitCode = Completer<int>(),
       _stdoutController = StreamController<List<int>>(),
       _stderrController = StreamController<List<int>>() {
    _stdinSubscription = _stdinController.stream.listen((_) {});
    stdout = _stdoutController.stream;
    stderr = _stderrController.stream;
    stdin = IOSink(_stdinController.sink);
    _plannedExitCode = exitCode;
    if (stdoutBytes.isNotEmpty) _stdoutController.add(stdoutBytes);
    if (stderrBytes.isNotEmpty) _stderrController.add(stderrBytes);
  }

  final Completer<int> _exitCode;
  final StreamController<List<int>> _stdoutController;
  final StreamController<List<int>> _stderrController;
  final StreamController<List<int>> _stdinController =
      StreamController<List<int>>();
  late final StreamSubscription<List<int>> _stdinSubscription;
  late final int _plannedExitCode;

  @override
  int get pid => 4242;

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
    complete();
    return true;
  }

  void addStdout(List<int> bytes) {
    if (!_stdoutController.isClosed) _stdoutController.add(bytes);
  }

  void addStderr(List<int> bytes) {
    if (!_stderrController.isClosed) _stderrController.add(bytes);
  }

  void addStdoutError(Object error) {
    if (!_stdoutController.isClosed) _stdoutController.addError(error);
  }

  void addStderrError(Object error) {
    if (!_stderrController.isClosed) _stderrController.addError(error);
  }

  void complete() {
    if (!_exitCode.isCompleted) _exitCode.complete(_plannedExitCode);
    if (!_stdoutController.isClosed) _stdoutController.close();
    if (!_stderrController.isClosed) _stderrController.close();
    if (!_stdinController.isClosed) _stdinController.close();
  }
}
