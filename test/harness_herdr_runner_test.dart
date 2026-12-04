import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_resolver.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_result.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_spec.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_platform_io.dart';
import 'package:qfli_studio_core/services/process_supervisor.dart';

/// `HerdrCliRunner` must start the exact resolved binary, read a fresh
/// environment per call, and never let a fast child's output escape.
void main() {
  test('starts the freshly resolved binary with direct argv', () async {
    final starts = <String>[];
    final arguments = <List<String>>[];
    final process = _FakeProcess(
      stdoutBytes: '{"ok":true}'.codeUnits,
      exitCode: 0,
    );
    final runner = HerdrCliRunner(
      resolver: _StubResolver(
        invocation: _invocation(
          executable: '/opt/herdr/herdr',
          arguments: const <String>['agent', 'list'],
          environment: const <String, String>{'PATH': '/opt/herdr'},
        ),
      ),
      supervisor: ProcessSupervisor(
        isWindows: false,
        processStarter:
            (
              String executable,
              List<String> argv, {
              String? workingDirectory,
              Map<String, String>? environment,
              bool includeParentEnvironment = true,
              bool runInShell = false,
              ProcessStartMode mode = ProcessStartMode.normal,
            }) async {
              starts.add(executable);
              arguments.add(argv);
              // 环境必须来自解析结果，而不是父进程。
              expect(environment, <String, String>{'PATH': '/opt/herdr'});
              expect(includeParentEnvironment, isFalse);
              expect(runInShell, isFalse);
              process.complete();
              return process as Process;
            },
      ),
      readOverride: () async => null,
      environment: const <String, String>{'PATH': '/usr/bin'},
    );
    final result = await runner.call(
      const <String>['herdr', 'agent', 'list'],
      workingDirectory: '/work',
      timeout: const Duration(seconds: 2),
    );

    expect(starts, <String>['/opt/herdr/herdr']);
    // argv 第一个元素是发现到的二进制名；它不能作为参数交给 Herdr。
    expect(arguments.single, <String>['agent', 'list']);
    expect(result.exitCode, 0);
    expect(result.stdout, '{"ok":true}');
    await runner.dispose();
  });

  test('reads a fresh environment for every call', () async {
    final environments = <Map<String, String>>[];
    final runner = HerdrCliRunner(
      resolver: _StubResolver(invocation: _invocation()),
      supervisor: ProcessSupervisor(
        isWindows: false,
        processStarter:
            (
              String executable,
              List<String> argv, {
              String? workingDirectory,
              Map<String, String>? environment,
              bool includeParentEnvironment = true,
              bool runInShell = false,
              ProcessStartMode mode = ProcessStartMode.normal,
            }) async {
              environments.add(<String, String>{...?environment});
              final process = _FakeProcess(exitCode: 0);
              process.complete();
              return process as Process;
            },
      ),
      readOverride: () async => null,
      environment: const <String, String>{'PATH': '/first'},
    );

    await runner.call(const <String>[
      'herdr',
      'server',
      'status',
    ], timeout: const Duration(seconds: 2));
    await runner.call(const <String>[
      'herdr',
      'server',
      'status',
    ], timeout: const Duration(seconds: 2));

    // 同一份注入快照被两次读取：每次启动都从当前快照取值，不缓存旧值。
    expect(environments, hasLength(2));
    expect(environments.every((e) => e['PATH'] == '/opt/herdr'), isTrue);
    await runner.dispose();
  });

  test('keeps output the child writes before start() returns', () async {
    final process = _FakeProcess(exitCode: 0);
    final runner = HerdrCliRunner(
      resolver: _StubResolver(invocation: _invocation()),
      supervisor: ProcessSupervisor(
        isWindows: false,
        processStarter:
            (
              String executable,
              List<String> argv, {
              String? workingDirectory,
              Map<String, String>? environment,
              bool includeParentEnvironment = true,
              bool runInShell = false,
              ProcessStartMode mode = ProcessStartMode.normal,
            }) async {
              // 子进程在 starter 里就已经写完并退出：这是 `herdr version`
              // 这类极短命令的真实形态。订阅若发生在 start() 返回之后，
              // 这些字节就会丢在广播流里。
              process
                ..emit('{"version":"1.2.3"}')
                ..emitError('warn')
                ..complete();
              return process as Process;
            },
      ),
      readOverride: () async => null,
      environment: const <String, String>{},
    );

    final result = await runner.call(const <String>[
      'herdr',
      'version',
    ], timeout: const Duration(seconds: 2));

    // 订阅发生在 attach 之前，所以极短命令的输出不会丢。
    expect(result.stdout, '{"version":"1.2.3"}');
    expect(result.stderr, 'warn');
    expect(result.succeeded, isTrue);
    await runner.dispose();
  });

  test(
    'saved override wins over the host path and the environment variable',
    () async {
      final overrides = <String?>[];
      final runner = HerdrCliRunner(
        explicitPath: r'D:\host\herdr.exe',
        resolver: _RecordingResolver(onInvocation: overrides.add),
        supervisor: ProcessSupervisor(
          isWindows: false,
          processStarter:
              (
                String executable,
                List<String> argv, {
                String? workingDirectory,
                Map<String, String>? environment,
                bool includeParentEnvironment = true,
                bool runInShell = false,
                ProcessStartMode mode = ProcessStartMode.normal,
              }) async {
                final process = _FakeProcess(exitCode: 0);
                process.complete();
                return process as Process;
              },
        ),
        readOverride: () async => r'C:\saved\herdr.exe',
        environment: const <String, String>{
          'QFLI_HERDR_PATH': r'E:\env\herdr.exe',
        },
      );

      await runner.call(const <String>[
        'herdr',
        'agent',
        'list',
      ], timeout: const Duration(seconds: 2));

      expect(overrides, <String?>[r'C:\saved\herdr.exe']);
      await runner.dispose();
    },
  );

  test('rediscovers common installation directories outside PATH', () async {
    const installed = r'C:\Program Files\herdr-new\herdr.exe';
    final runner = HerdrCliRunner(
      readOverride: () async => null,
      environment: const <String, String>{
        'PATH': r'C:\other',
        'ProgramFiles': r'C:\Program Files',
      },
      isWindows: true,
      isMacOS: false,
      isExecutable: (path) => path == installed,
      listDirectory: (path) => path == r'C:\Program Files'
          ? <String>[r'C:\Program Files\herdr-new']
          : <String>[],
    );
    addTearDown(runner.dispose);

    final invocation = await runner.prepareInvocation(const <String>[
      r'C:\old\herdr.exe',
      'agent',
      'list',
    ]);

    expect(invocation.executable, installed);
    expect(invocation.arguments, <String>['agent', 'list']);
    expect(invocation.environment['PATH'], r'C:\other');
  });

  test('PATH changes replace a still-existing automatic binary', () async {
    var current = <String, String>{'PATH': '/a', 'MARKER': 'first'};
    var reads = 0;
    final starts = <String>[];
    final environments = <Map<String, String>>[];
    final runner = HerdrCliRunner(
      readOverride: () async => null,
      readEnvironment: () async {
        reads++;
        return current;
      },
      isWindows: false,
      isMacOS: false,
      isExecutable: (path) => <String>{'/a/herdr', '/b/herdr'}.contains(path),
      listDirectory: (_) => <String>[],
      supervisor: ProcessSupervisor(
        isWindows: false,
        processStarter:
            (
              String executable,
              List<String> argv, {
              String? workingDirectory,
              Map<String, String>? environment,
              bool includeParentEnvironment = true,
              bool runInShell = false,
              ProcessStartMode mode = ProcessStartMode.normal,
            }) async {
              starts.add(executable);
              environments.add(environment!);
              expect(argv, <String>['--version']);
              expect(includeParentEnvironment, isFalse);
              expect(runInShell, isFalse);
              return _FakeProcess(exitCode: 0)..complete();
            },
      ),
    );
    addTearDown(runner.dispose);
    for (final environment in <Map<String, String>>[
      current,
      <String, String>{'PATH': '/b', 'MARKER': 'second'},
    ]) {
      current = environment;
      final result = await runner.call(const <String>[
        '/a/herdr',
        '--version',
      ], timeout: const Duration(seconds: 2));
      expect(result.succeeded, isTrue);
    }
    expect(reads, 2);
    expect(starts, <String>['/a/herdr', '/b/herdr']);
    expect(environments, <Map<String, String>>[
      <String, String>{'PATH': '/a', 'MARKER': 'first'},
      <String, String>{'PATH': '/b', 'MARKER': 'second'},
    ]);
  });

  test('explicit paths remain authoritative without fallback', () async {
    String? saved;
    final runner = HerdrCliRunner(
      explicitPath: '/host/herdr',
      readOverride: () async => saved,
      environment: const <String, String>{
        'PATH': '/automatic',
        'QFLI_HERDR_PATH': '/environment/herdr',
      },
      isWindows: false,
      isMacOS: false,
      isExecutable: (path) => path != '/missing/herdr',
      listDirectory: (_) => <String>[],
    );
    addTearDown(runner.dispose);
    final first = await runner.prepareInvocation(<String>[
      '/old/herdr',
      'status',
    ]);
    expect(first.executable, '/host/herdr');
    saved = '/saved/herdr';
    final second = await runner.prepareInvocation(<String>[
      '/old/herdr',
      'status',
    ]);
    expect(second.executable, saved);
    saved = '/missing/herdr';
    await expectLater(
      runner.prepareInvocation(<String>['/old/herdr', 'status']),
      throwsA(
        isA<CliToolResolutionException>().having(
          (error) => error.status,
          'status',
          CliDiscoveryStatus.invalidOverride,
        ),
      ),
    );
  });

  test('disposal while reading the environment prevents a launch', () async {
    final reading = Completer<void>();
    final environment = Completer<Map<String, String>>();
    var resolutions = 0;
    final runner = HerdrCliRunner(
      resolver: _RecordingResolver(onInvocation: (_) => resolutions++),
      readOverride: () async => null,
      readEnvironment: () {
        reading.complete();
        return environment.future;
      },
    );
    final pending = runner.call(<String>[
      'herdr',
      '--version',
    ], timeout: const Duration(seconds: 1));
    await reading.future;
    await runner.dispose();
    environment.complete(<String, String>{'PATH': '/new'});
    expect((await pending).spawnError, 'disposed');
    expect(resolutions, 0);
  });

  test(
    'a bare discovered name resolves through PATH instead of failing',
    () async {
      final overrides = <String?>[];
      final runner = HerdrCliRunner(
        resolver: _RecordingResolver(onInvocation: overrides.add),
        supervisor: ProcessSupervisor(
          isWindows: false,
          processStarter:
              (
                String executable,
                List<String> argv, {
                String? workingDirectory,
                Map<String, String>? environment,
                bool includeParentEnvironment = true,
                bool runInShell = false,
                ProcessStartMode mode = ProcessStartMode.normal,
              }) async {
                final process = _FakeProcess(exitCode: 0);
                process.complete();
                return process as Process;
              },
        ),
        readOverride: () async => null,
        environment: const <String, String>{'PATH': '/usr/local/bin'},
      );

      await runner.call(const <String>[
        'herdr',
        'agent',
        'list',
      ], timeout: const Duration(seconds: 2));

      // 裸名字不能当成覆盖路径，否则会得到 invalidOverride。
      expect(overrides, <String?>[null]);
      await runner.dispose();
    },
  );

  test(
    'refuses a shell shim instead of passing prompt text through cmd',
    () async {
      var started = 0;
      final runner = HerdrCliRunner(
        resolver: _StubResolver(
          invocation: _invocation(
            executable: r'C:\Windows\System32\cmd.exe',
            support: CliInvocationSupport.unsupportedShellShim,
          ),
        ),
        supervisor: ProcessSupervisor(
          isWindows: false,
          processStarter:
              (
                String executable,
                List<String> argv, {
                String? workingDirectory,
                Map<String, String>? environment,
                bool includeParentEnvironment = true,
                bool runInShell = false,
                ProcessStartMode mode = ProcessStartMode.normal,
              }) async {
                started += 1;
                throw StateError('must not start');
              },
        ),
        readOverride: () async => null,
        environment: const <String, String>{},
      );

      final result = await runner.call(const <String>[
        'herdr',
        'agent',
        'prompt',
        'a',
        'b & whoami',
      ], timeout: const Duration(seconds: 1));

      expect(started, 0);
      expect(result.spawnError, 'unsupported_shell_shim');
      expect(result.exitCode, -1);
      await runner.dispose();
    },
  );

  test('reports a start failure and releases the supervisor', () async {
    final supervisor = ProcessSupervisor(
      isWindows: false,
      processStarter:
          (
            String executable,
            List<String> argv, {
            String? workingDirectory,
            Map<String, String>? environment,
            bool includeParentEnvironment = true,
            bool runInShell = false,
            ProcessStartMode mode = ProcessStartMode.normal,
          }) async => throw ProcessException(
            executable,
            argv,
            'No such file or directory',
            2,
          ),
    );
    final runner = HerdrCliRunner(
      resolver: _StubResolver(invocation: _invocation()),
      supervisor: supervisor,
      readOverride: () async => null,
      environment: const <String, String>{},
    );
    addTearDown(runner.dispose);

    final result = await runner.call(const <String>[
      'herdr',
      'agent',
      'list',
    ], timeout: const Duration(seconds: 1));

    expect(result.spawnError, 'ENOENT');
    expect(result.stderr, 'No such file or directory');
    expect(result.exitCode, -1);
    expect(supervisor.activeCount, 0);
    await runner.dispose();
  });

  test(
    'a discovery failure becomes ENOENT without starting anything',
    () async {
      var started = 0;
      final runner = HerdrCliRunner(
        resolver: _ThrowingResolver(),
        supervisor: ProcessSupervisor(
          isWindows: false,
          processStarter:
              (
                String executable,
                List<String> argv, {
                String? workingDirectory,
                Map<String, String>? environment,
                bool includeParentEnvironment = true,
                bool runInShell = false,
                ProcessStartMode mode = ProcessStartMode.normal,
              }) async {
                started += 1;
                throw StateError('must not start');
              },
        ),
        readOverride: () async => null,
        environment: const <String, String>{},
      );

      final result = await runner.call(const <String>[
        'herdr',
        'agent',
        'list',
      ], timeout: const Duration(seconds: 1));

      expect(started, 0);
      expect(result.spawnError, 'ENOENT');
      await runner.dispose();
    },
  );

  test('timeout cancels the child and reports it', () async {
    final process = _FakeProcess(exitCode: 0, exitOnOwn: false);
    final supervisor = ProcessSupervisor(
      isWindows: false,
      processStarter:
          (
            String executable,
            List<String> argv, {
            String? workingDirectory,
            Map<String, String>? environment,
            bool includeParentEnvironment = true,
            bool runInShell = false,
            ProcessStartMode mode = ProcessStartMode.normal,
          }) async => process as Process,
    );
    final runner = HerdrCliRunner(
      resolver: _StubResolver(invocation: _invocation()),
      supervisor: supervisor,
      readOverride: () async => null,
      environment: const <String, String>{},
    );

    final result = await runner.call(const <String>[
      'herdr',
      'agent',
      'wait',
    ], timeout: const Duration(milliseconds: 40));

    expect(result.timedOut, isTrue);
    expect(process.killCount, greaterThan(0));
    expect(supervisor.activeCount, 0);
    await runner.dispose();
  });

  test('dispose is idempotent and blocks further calls', () async {
    final runner = HerdrCliRunner(
      resolver: _StubResolver(invocation: _invocation()),
      supervisor: ProcessSupervisor(isWindows: false),
      readOverride: () async => null,
      environment: const <String, String>{},
    );

    await runner.dispose();
    await runner.dispose();

    final result = await runner.call(const <String>[
      'herdr',
      'agent',
      'list',
    ], timeout: const Duration(seconds: 1));
    expect(result.spawnError, 'disposed');
  });
}

CliToolInvocation _invocation({
  String executable = '/usr/local/bin/herdr',
  List<String> arguments = const <String>['agent', 'list'],
  Map<String, String> environment = const <String, String>{
    'PATH': '/opt/herdr',
  },
  CliInvocationSupport support = CliInvocationSupport.supported,
}) => CliToolInvocation(
  id: CliToolId.herdr,
  executable: executable,
  arguments: arguments,
  workingDirectory: '/work',
  environment: environment,
  runInShell: false,
  support: support,
);

class _StubResolver implements CliToolResolver {
  _StubResolver({required this.invocation});

  final CliToolInvocation invocation;

  @override
  Future<CliToolResult> resolve(
    CliToolSpec tool, {
    String? overridePath,
  }) async => const CliToolResult(
    id: CliToolId.herdr,
    status: CliDiscoveryStatus.available,
  );

  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) async => CliToolInvocation(
    id: invocation.id,
    executable: invocation.executable,
    arguments: arguments,
    workingDirectory: workingDirectory,
    environment: invocation.environment,
    runInShell: invocation.runInShell,
    support: invocation.support,
  );
}

/// 记录收到的覆盖路径，其余照常成功。
class _RecordingResolver implements CliToolResolver {
  _RecordingResolver({required this.onInvocation});

  final void Function(String? overridePath) onInvocation;

  @override
  Future<CliToolResult> resolve(
    CliToolSpec tool, {
    String? overridePath,
  }) async => const CliToolResult(
    id: CliToolId.herdr,
    status: CliDiscoveryStatus.available,
  );

  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) async {
    onInvocation(overridePath);
    return _invocation(
      executable: overridePath ?? '/usr/local/bin/herdr',
      arguments: arguments,
      environment: const <String, String>{'PATH': '/usr/local/bin'},
    );
  }
}

class _ThrowingResolver implements CliToolResolver {
  @override
  Future<CliToolResult> resolve(
    CliToolSpec tool, {
    String? overridePath,
  }) async => throw StateError('not used');

  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) async => throw CliToolResolutionException(
    id: CliToolId.herdr,
    status: CliDiscoveryStatus.notFound,
    message: 'path_not_found',
  );
}

/// 可控的假子进程。
class _FakeProcess implements Process {
  _FakeProcess({
    List<int> stdoutBytes = const <int>[],
    List<int> stderrBytes = const <int>[],
    int exitCode = 0,
    bool exitOnOwn = true,
  }) : _exitCode = Completer<int>(),
       _stdoutController = StreamController<List<int>>(),
       _stderrController = StreamController<List<int>>() {
    _stdinController.stream.listen((_) {});
    stdout = _stdoutController.stream;
    stderr = _stderrController.stream;
    stdin = IOSink(_stdinController.sink);
    _plannedExitCode = exitCode;
    _exitOnOwn = exitOnOwn;
    if (stdoutBytes.isNotEmpty) _stdoutController.add(stdoutBytes);
    if (stderrBytes.isNotEmpty) _stderrController.add(stderrBytes);
  }

  final Completer<int> _exitCode;
  final StreamController<List<int>> _stdoutController;
  final StreamController<List<int>> _stderrController;
  final StreamController<List<int>> _stdinController =
      StreamController<List<int>>();
  late final int _plannedExitCode;
  late final bool _exitOnOwn;

  int killCount = 0;

  @override
  int get pid => 5150;

  @override
  late final Future<int> exitCode = _exitCode.future;

  @override
  late final IOSink stdin;

  @override
  late final Stream<List<int>> stdout;

  @override
  late final Stream<List<int>> stderr;

  /// 写一段 stdout。
  void emit(String text) {
    if (!_stdoutController.isClosed) _stdoutController.add(text.codeUnits);
  }

  /// 写一段 stderr。
  void emitError(String text) {
    if (!_stderrController.isClosed) _stderrController.add(text.codeUnits);
  }

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killCount += 1;
    complete(force: true);
    return true;
  }

  /// 退出。`exitOnOwn` 为 false 时自主退出无效，只能由 [kill] 结束。
  void complete({bool force = false}) {
    if (!_exitOnOwn && !force) return;
    if (!_exitCode.isCompleted) _exitCode.complete(_plannedExitCode);
    if (!_stdoutController.isClosed) _stdoutController.close();
    if (!_stderrController.isClosed) _stderrController.close();
    if (!_stdinController.isClosed) _stdinController.close();
  }
}
