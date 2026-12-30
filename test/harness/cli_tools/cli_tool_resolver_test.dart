@Timeout(Duration(seconds: 20))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_catalog.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_resolver.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_spec.dart';
import 'package:qfli_studio_core/harness/cli_tools/windows_environment.dart';

void main() {
  group('POSIX resolution', () {
    test(
      'resolves the first PATH hit and probes fixed version arguments',
      () async {
        final probe = _RecordingProbe(output: 'claude 2.0.1\n');
        final resolver = _posixResolver(
          probe: probe,
          environment: <String, String>{
            'PATH': '/opt/bin:/usr/bin',
            'HOME': '/home/dev',
          },
          files: <String>{'/opt/bin/claude', '/usr/bin/claude'},
        );

        final result = await resolver.resolve(
          cliToolSpecFor(CliToolId.claude)!,
        );

        expect(result.status, CliDiscoveryStatus.available);
        expect(result.resolvedPath, '/opt/bin/claude');
        expect(result.version, 'claude 2.0.1');
        expect(result.pathSource, CliPathSource.system);
        expect(probe.executables, <String>['/opt/bin/claude']);
        expect(probe.arguments.single, <String>['--version']);
        expect(probe.runInShell.single, isFalse);
      },
    );

    test('reports notFound without probing when PATH has no match', () async {
      final probe = _RecordingProbe();
      final resolver = _posixResolver(
        probe: probe,
        environment: <String, String>{'PATH': '/usr/bin'},
        files: <String>{},
      );

      final result = await resolver.resolve(cliToolSpecFor(CliToolId.gh)!);

      expect(result.status, CliDiscoveryStatus.notFound);
      expect(result.resolvedPath, isNull);
      expect(result.checkedAt, isNotNull);
      expect(probe.executables, isEmpty);
    });

    test('keeps PATH precedence over platform install directories', () async {
      final resolver = _posixResolver(
        environment: <String, String>{'PATH': '/usr/bin', 'HOME': '/home/dev'},
        files: <String>{'/usr/bin/git', '/opt/homebrew/bin/git'},
        additionalSearchDirectories: <String>['/opt/homebrew/bin'],
      );

      final result = await resolver.resolve(cliToolSpecFor(CliToolId.git)!);
      expect(result.resolvedPath, '/usr/bin/git');
    });

    test('unsupported platform never spawns a probe', () async {
      final probe = _RecordingProbe();
      final resolver = LocalCliToolResolver(
        environmentSource: _StaticEnvironment(
          CliRuntimeEnvironment.inherited(<String, String>{}, isWindows: false),
        ),
        versionProbe: probe,
        fileSystem: _files(<String>{'/usr/bin/git'}),
        isWindows: false,
        isDesktop: false,
      );

      final result = await resolver.resolve(cliToolSpecFor(CliToolId.git)!);

      expect(result.status, CliDiscoveryStatus.unsupportedPlatform);
      expect(result.checkedAt, isNotNull);
      expect(probe.executables, isEmpty);
    });
  });

  group('override precedence', () {
    test('override wins over PATH and reports manualOverride', () async {
      final probe = _RecordingProbe(output: '2.5.0');
      final resolver = _posixResolver(
        probe: probe,
        environment: <String, String>{'PATH': '/usr/bin'},
        files: <String>{'/usr/bin/codex', '/opt/custom/codex'},
      );

      final result = await resolver.resolve(
        cliToolSpecFor(CliToolId.codex)!,
        overridePath: '/opt/custom/codex',
      );

      expect(result.resolvedPath, '/opt/custom/codex');
      expect(result.pathSource, CliPathSource.manualOverride);
      expect(probe.executables.single, '/opt/custom/codex');
    });

    test(
      'invalid override keeps the entered text and does not fall back',
      () async {
        final probe = _RecordingProbe();
        final resolver = _posixResolver(
          probe: probe,
          environment: <String, String>{'PATH': '/usr/bin'},
          files: <String>{'/usr/bin/codex'},
        );

        final result = await resolver.resolve(
          cliToolSpecFor(CliToolId.codex)!,
          overridePath: '/missing/codex',
        );

        expect(result.status, CliDiscoveryStatus.invalidOverride);
        expect(result.resolvedPath, '/missing/codex');
        expect(result.pathSource, CliPathSource.manualOverride);
        expect(probe.executables, isEmpty);
      },
    );

    test(
      'override given as a bare name is treated as a path, not PATH lookup',
      () async {
        final resolver = _posixResolver(
          environment: <String, String>{'PATH': '/usr/bin'},
          files: <String>{'/usr/bin/codex'},
        );

        final result = await resolver.resolve(
          cliToolSpecFor(CliToolId.codex)!,
          overridePath: 'codex',
        );

        expect(result.status, CliDiscoveryStatus.invalidOverride);
      },
    );

    test('legacy provider executable is used before PATH', () async {
      final probe = _RecordingProbe(output: '1.0.0');
      final resolver = LocalCliToolResolver(
        environmentSource: _StaticEnvironment(
          CliRuntimeEnvironment.inherited(<String, String>{
            'PATH': '/usr/local/bin',
            'HOME': '/home/dev',
          }, isWindows: false),
        ),
        versionProbe: probe,
        legacyProviders: _FakeLegacy(<CliToolId, CliLegacyLaunch>{
          CliToolId.claude: const CliLegacyLaunch(
            executable: '~/.claude/local/claude',
          ),
        }),
        fileSystem: _files(<String>{
          '/home/dev/.claude/local/claude',
          '/usr/local/bin/claude',
        }),
        homeDirectory: '/home/dev',
        isWindows: false,
      );

      final result = await resolver.resolve(cliToolSpecFor(CliToolId.claude)!);

      expect(result.resolvedPath, '/home/dev/.claude/local/claude');
      expect(result.pathSource, CliPathSource.legacyProviderConfig);
    });

    test('legacy detectPaths are tried before its executable', () async {
      final resolver = LocalCliToolResolver(
        environmentSource: _StaticEnvironment(
          CliRuntimeEnvironment.inherited(<String, String>{
            'PATH': '/usr/local/bin',
          }, isWindows: false),
        ),
        versionProbe: _RecordingProbe(output: '1.0.0'),
        legacyProviders: _FakeLegacy(<CliToolId, CliLegacyLaunch>{
          CliToolId.pi: const CliLegacyLaunch(
            executable: '/opt/pi-old',
            detectPaths: <String>['/opt/pi-new'],
          ),
        }),
        fileSystem: _files(<String>{'/opt/pi-new', '/opt/pi-old'}),
        isWindows: false,
      );

      final result = await resolver.resolve(cliToolSpecFor(CliToolId.pi)!);
      expect(result.resolvedPath, '/opt/pi-new');
    });
  });

  group('Windows PATHEXT and registry view', () {
    test('follows PATHEXT order rather than file-system order', () async {
      final probe = _RecordingProbe(output: '1.0.0');
      final resolver = _windowsResolver(
        probe: probe,
        pathExt: '.CMD;.EXE',
        path: r'C:\npm',
        files: <String>{r'C:\npm\claude.cmd', r'C:\npm\claude.exe'},
      );

      final result = await resolver.resolve(cliToolSpecFor(CliToolId.claude)!);

      expect(result.resolvedPath, r'C:\npm\claude.cmd');
      expect(result.diagnosticCode, 'shell_shim');
    });

    test('supports executable names that already carry an extension', () async {
      final resolver = _windowsResolver(
        pathExt: '.EXE;.CMD',
        path: r'C:\tools',
        files: <String>{r'C:\tools\cursor-agent.cmd'},
      );

      final result = await resolver.resolve(
        cliToolSpecFor(CliToolId.cursorAgent)!,
      );
      expect(result.resolvedPath, r'C:\tools\cursor-agent.cmd');
    });

    test('falls through to the secondary executable name', () async {
      final resolver = _windowsResolver(
        pathExt: '.EXE;.CMD',
        path: r'C:\tools',
        files: <String>{r'C:\tools\cursor-agent.cmd'},
      );

      final result = await resolver.resolve(
        const CliToolSpec(
          id: CliToolId.cursorAgent,
          label: 'Cursor Agent',
          executableNames: <String>['cursor-agent', 'cursor-agent.cmd'],
          versionArguments: <String>['--version'],
        ),
      );
      expect(result.resolvedPath, r'C:\tools\cursor-agent.cmd');
    });

    test(
      'matches an existing file case-insensitively without losing real casing',
      () async {
        final resolver = _windowsResolver(
          pathExt: '.EXE',
          path: r'C:\Program Files\nodejs',
          files: <String>{r'C:\Program Files\nodejs\NODE.EXE'},
        );

        final result = await resolver.resolve(cliToolSpecFor(CliToolId.node)!);
        expect(result.resolvedPath, r'C:\Program Files\nodejs\NODE.EXE');
      },
    );

    test('expands percent variables in PATH entries before probing', () async {
      final resolver = _windowsResolver(
        pathExt: '.EXE',
        path: r'%LOCALAPPDATA%\Programs\gh',
        variables: <String, String>{
          'LOCALAPPDATA': r'C:\Users\dev\AppData\Local',
        },
        files: <String>{r'C:\Users\dev\AppData\Local\Programs\gh\gh.exe'},
      );

      final result = await resolver.resolve(cliToolSpecFor(CliToolId.gh)!);
      expect(
        result.resolvedPath,
        r'C:\Users\dev\AppData\Local\Programs\gh\gh.exe',
      );
    });

    test('quoted PATH entries are usable', () async {
      final resolver = _windowsResolver(
        pathExt: '.EXE',
        path: r'"C:\Program Files\Git\cmd"',
        files: <String>{r'C:\Program Files\Git\cmd\git.exe'},
      );

      final result = await resolver.resolve(cliToolSpecFor(CliToolId.git)!);
      expect(result.resolvedPath, r'C:\Program Files\Git\cmd\git.exe');
    });

    test(
      'a PATHEXT without runnable types falls back to the Windows defaults',
      () async {
        // PATHEXT 只含 `.PS1` 时仍要找到已安装的 .exe：否则整台机器会把所有
        // 工具报成 notFound，界面无法区分“没装”与“PATHEXT 坏了”。
        final probe = _RecordingProbe(output: '1.0.0');
        final resolver = _windowsResolver(
          probe: probe,
          pathExt: '.PS1;.PY',
          path: r'C:\tools',
          files: <String>{r'C:\tools\git.exe'},
        );

        final result = await resolver.resolve(cliToolSpecFor(CliToolId.git)!);

        expect(result.status, CliDiscoveryStatus.available);
        expect(result.resolvedPath, r'C:\tools\git.exe');
        expect(probe.executables, <String>[r'C:\tools\git.exe']);
      },
    );
  });

  group('probe outcomes', () {
    test(
      'non-zero exit keeps the path and reports versionUnavailable',
      () async {
        final resolver = _posixResolver(
          probe: _RecordingProbe(exitCode: 3, output: 'some version 1.2.3'),
          environment: <String, String>{'PATH': '/usr/bin'},
          files: <String>{'/usr/bin/git'},
        );

        final result = await resolver.resolve(cliToolSpecFor(CliToolId.git)!);
        expect(result.resolvedPath, '/usr/bin/git');
        expect(result.status, CliDiscoveryStatus.versionUnavailable);
        expect(result.version, 'some version 1.2.3');
        expect(result.diagnosticCode, 'version_command_failed');
      },
    );

    test(
      'empty output reports versionUnavailable with the path retained',
      () async {
        final resolver = _posixResolver(
          probe: _RecordingProbe(output: '   \n\n'),
          environment: <String, String>{'PATH': '/usr/bin'},
          files: <String>{'/usr/bin/gh'},
        );

        final result = await resolver.resolve(cliToolSpecFor(CliToolId.gh)!);
        expect(result.status, CliDiscoveryStatus.versionUnavailable);
        expect(result.version, isNull);
        expect(result.resolvedPath, '/usr/bin/gh');
      },
    );

    test('timeout reports probeFailed and keeps the resolved path', () async {
      final resolver = _posixResolver(
        probe: _RecordingProbe(timedOut: true),
        environment: <String, String>{'PATH': '/usr/bin'},
        files: <String>{'/usr/bin/codex'},
      );

      final result = await resolver.resolve(cliToolSpecFor(CliToolId.codex)!);
      expect(result.status, CliDiscoveryStatus.probeFailed);
      expect(result.diagnosticCode, 'version_probe_timeout');
      expect(result.resolvedPath, '/usr/bin/codex');
    });

    test('output overflow reports probeFailed', () async {
      final resolver = _posixResolver(
        probe: _RecordingProbe(overflow: true),
        environment: <String, String>{'PATH': '/usr/bin'},
        files: <String>{'/usr/bin/node'},
      );

      final result = await resolver.resolve(cliToolSpecFor(CliToolId.node)!);
      expect(result.status, CliDiscoveryStatus.probeFailed);
      expect(result.diagnosticCode, 'version_output_too_long');
    });

    test('throwing probe reports probeFailed', () async {
      final resolver = _posixResolver(
        probe: _ThrowingProbe(),
        environment: <String, String>{'PATH': '/usr/bin'},
        files: <String>{'/usr/bin/pi'},
      );

      final result = await resolver.resolve(cliToolSpecFor(CliToolId.pi)!);
      expect(result.status, CliDiscoveryStatus.probeFailed);
      expect(result.diagnosticCode, 'probe_start_failed');
    });
  });

  group('resolveInvocation', () {
    test(
      'passes fixed arguments, current environment and runInShell false',
      () async {
        final resolver = _posixResolver(
          environment: <String, String>{
            'PATH': '/usr/bin',
            'HOME': '/home/dev',
          },
          files: <String>{'/usr/bin/codex'},
        );

        final invocation = await resolver.resolveInvocation(
          cliToolSpecFor(CliToolId.codex)!,
          arguments: const <String>['app-server', '--json'],
          workingDirectory: '/work',
        );

        expect(invocation.executable, '/usr/bin/codex');
        expect(invocation.arguments, <String>['app-server', '--json']);
        expect(invocation.workingDirectory, '/work');
        expect(invocation.environment['PATH'], '/usr/bin');
        expect(invocation.runInShell, isFalse);
        expect(invocation.support, CliInvocationSupport.supported);
        expect(invocation.canLaunch, isTrue);
      },
    );

    test('re-reads the runtime environment on every invocation', () async {
      final source = _SequencedEnvironment(<CliRuntimeEnvironment>[
        CliRuntimeEnvironment.inherited(<String, String>{
          'PATH': '/opt/one',
        }, isWindows: false),
        CliRuntimeEnvironment.inherited(<String, String>{
          'PATH': '/opt/two',
        }, isWindows: false),
      ]);
      final resolver = LocalCliToolResolver(
        environmentSource: source,
        versionProbe: _RecordingProbe(output: '1.0.0'),
        fileSystem: _files(<String>{'/opt/one/git', '/opt/two/git'}),
        isWindows: false,
      );

      final first = await resolver.resolveInvocation(
        cliToolSpecFor(CliToolId.git)!,
        arguments: const <String>['--version'],
        workingDirectory: '/work',
      );
      final second = await resolver.resolveInvocation(
        cliToolSpecFor(CliToolId.git)!,
        arguments: const <String>['--version'],
        workingDirectory: '/work',
      );

      expect(first.executable, '/opt/one/git');
      expect(first.environment['PATH'], '/opt/one');
      expect(second.executable, '/opt/two/git');
      expect(second.environment['PATH'], '/opt/two');
    });

    test(
      'throwing resolver reports a retryable status without a replacement',
      () async {
        final resolver = _posixResolver(
          environment: <String, String>{'PATH': '/usr/bin'},
          files: <String>{},
        );

        await expectLater(
          resolver.resolveInvocation(
            cliToolSpecFor(CliToolId.claude)!,
            arguments: const <String>['--version'],
            workingDirectory: '/work',
          ),
          throwsA(
            isA<CliToolResolutionException>()
                .having((e) => e.status, 'status', CliDiscoveryStatus.notFound)
                .having((e) => e.id, 'id', CliToolId.claude),
          ),
        );
      },
    );

    test('invalid override refuses to launch a different binary', () async {
      final resolver = _posixResolver(
        environment: <String, String>{'PATH': '/usr/bin'},
        files: <String>{'/usr/bin/codex'},
      );

      await expectLater(
        resolver.resolveInvocation(
          cliToolSpecFor(CliToolId.codex)!,
          arguments: const <String>['app-server'],
          workingDirectory: '/work',
          overridePath: '/missing/codex',
        ),
        throwsA(
          isA<CliToolResolutionException>().having(
            (e) => e.status,
            'status',
            CliDiscoveryStatus.invalidOverride,
          ),
        ),
      );
    });

    test(
      'probes a batch shim through cmd.exe instead of the script itself',
      () async {
        final probe = _RecordingProbe(output: '2.0.1 (Claude Code)');
        final resolver = _windowsResolver(
          probe: probe,
          pathExt: '.CMD',
          path: r'C:\npm',
          files: <String>{r'C:\npm\claude.cmd', r'C:\Windows\System32\cmd.exe'},
          variables: <String, String>{
            'ComSpec': r'C:\Windows\System32\cmd.exe',
            'SystemRoot': r'C:\Windows',
          },
        );

        final result = await resolver.resolve(
          cliToolSpecFor(CliToolId.claude)!,
        );

        expect(result.status, CliDiscoveryStatus.available);
        expect(result.version, '2.0.1 (Claude Code)');
        expect(result.diagnosticCode, 'shell_shim');
        // 关键断言：探测目标是 cmd.exe，参数是 /s /c "<script>" --version。
        expect(probe.executables, <String>[r'C:\Windows\System32\cmd.exe']);
        expect(probe.arguments.single.take(2).toList(), <String>['/s', '/c']);
        expect(
          probe.arguments.single.last,
          startsWith(r'"C:\npm\claude.cmd" --version'),
        );
        expect(probe.runInShell.single, isFalse);
      },
    );

    test(
      'an unquotable batch shim is reported without starting anything',
      () async {
        final probe = _RecordingProbe(output: '1.0.0');
        final resolver = _windowsResolver(
          probe: probe,
          pathExt: '.CMD',
          path: r'C:\npm',
          files: <String>{r'C:\npm\a%FOO%.cmd'},
        );

        const spec = CliToolSpec(
          id: CliToolId.claude,
          label: 'Claude Code',
          executableNames: <String>['a%FOO%.cmd'],
          versionArguments: <String>['--version'],
        );
        final result = await resolver.resolve(spec);

        expect(result.status, CliDiscoveryStatus.probeFailed);
        expect(result.diagnosticCode, 'shell_shim_unsupported');
        expect(result.resolvedPath, r'C:\npm\a%FOO%.cmd');
        expect(probe.executables, isEmpty);
      },
    );

    test(
      'Windows batch shim runs through cmd.exe with a safe vector',
      () async {
        final resolver = _windowsResolver(
          pathExt: '.CMD',
          path: r'C:\npm',
          files: <String>{r'C:\npm\claude.cmd', r'C:\Windows\System32\cmd.exe'},
          variables: <String, String>{
            'ComSpec': r'C:\Windows\System32\cmd.exe',
            'SystemRoot': r'C:\Windows',
          },
        );

        final invocation = await resolver.resolveInvocation(
          cliToolSpecFor(CliToolId.claude)!,
          arguments: const <String>['--resume', 'session-id'],
          workingDirectory: r'C:\work',
        );

        expect(invocation.executable, r'C:\Windows\System32\cmd.exe');
        expect(invocation.support, CliInvocationSupport.supported);
        expect(invocation.runInShell, isFalse);
        expect(invocation.arguments.first, '/s');
        expect(invocation.arguments[1], '/c');
        expect(invocation.arguments.last, contains(r'"C:\npm\claude.cmd"'));
        expect(invocation.arguments.last, contains('--resume session-id'));
      },
    );

    test(
      'unsafe shim argument yield unsupportedShellShim and no launch',
      () async {
        final resolver = _windowsResolver(
          pathExt: '.CMD',
          path: r'C:\npm',
          files: <String>{r'C:\npm\claude.cmd'},
        );

        final invocation = await resolver.resolveInvocation(
          cliToolSpecFor(CliToolId.claude)!,
          arguments: const <String>['--prompt', 'hello & whoami'],
          workingDirectory: r'C:\work',
        );

        expect(invocation.support, CliInvocationSupport.unsupportedShellShim);
        expect(invocation.canLaunch, isFalse);
        expect(invocation.arguments, <String>['--prompt', 'hello & whoami']);
      },
    );

    test('unsupported platform cannot resolve an invocation', () async {
      final resolver = LocalCliToolResolver(
        environmentSource: _StaticEnvironment(
          CliRuntimeEnvironment.inherited(<String, String>{}, isWindows: false),
        ),
        versionProbe: _RecordingProbe(),
        fileSystem: _files(<String>{'/usr/bin/git'}),
        isWindows: false,
        isDesktop: false,
      );

      await expectLater(
        resolver.resolveInvocation(
          cliToolSpecFor(CliToolId.git)!,
          arguments: const <String>['--version'],
          workingDirectory: '/work',
        ),
        throwsA(
          isA<CliToolResolutionException>().having(
            (e) => e.status,
            'status',
            CliDiscoveryStatus.unsupportedPlatform,
          ),
        ),
      );
    });
  });

  group('windowsShellShimInvocation', () {
    const script = r'C:\npm\claude.cmd';

    test('accepts plain paths and simple arguments', () {
      final vector = windowsShellShimInvocation(
        scriptPath: script,
        arguments: const <String>['--version'],
      );
      expect(vector, <String>['/s', '/c', '"$script" --version']);
    });

    test('quotes arguments with spaces', () {
      final vector = windowsShellShimInvocation(
        scriptPath: script,
        arguments: const <String>['--cwd', r'C:\My Projects\a'],
      );
      expect(vector, <String>[
        '/s',
        '/c',
        '"$script" --cwd "C:\\My Projects\\a"',
      ]);
    });

    test('rejects command metacharacters and percent expansion', () {
      for (final argument in <String>[
        'a&b',
        'a|b',
        'a>b',
        'a<b',
        'a^b',
        'a!b',
        '%PATH%',
        'a"b',
        r'a\b%',
        '(x)',
      ]) {
        expect(
          windowsShellShimInvocation(
            scriptPath: script,
            arguments: <String>[argument],
          ),
          isNull,
          reason: argument,
        );
      }
    });

    test('rejects an unsafe script path', () {
      for (final path in <String>[r'C:\a"b.cmd', r'C:\a%b.cmd', 'a\nb.cmd']) {
        expect(
          windowsShellShimInvocation(
            scriptPath: path,
            arguments: const <String>[],
          ),
          isNull,
          reason: path,
        );
      }
      expect(
        windowsShellShimInvocation(scriptPath: '', arguments: const <String>[]),
        isNull,
      );
    });

    test('rejects a command longer than the bound', () {
      expect(
        windowsShellShimInvocation(
          scriptPath: script,
          arguments: <String>['x' * 9000],
          maxCommandLength: 7000,
        ),
        isNull,
      );
    });

    test('isWindowsBatchFile is case-insensitive', () {
      expect(isWindowsBatchFile(r'C:\x\a.CMD'), isTrue);
      expect(isWindowsBatchFile(r'C:\x\a.BaT'), isTrue);
      expect(isWindowsBatchFile(r'C:\x\a.exe'), isFalse);
    });
  });

  group('legacy provider parsing', () {
    test('reads executable and detectPaths only', () {
      final launch = JsonLegacyProviderSource.parse(
        '{"providers":[{"id":"claude","executable":"claude",'
        '"detectPaths":["~/.claude/local/claude"],"args":["--x"],"enabled":false}]}',
        CliToolId.claude,
      )!;

      expect(launch.executable, 'claude');
      expect(launch.detectPaths, <String>['~/.claude/local/claude']);
    });

    test('accepts a bare array and ignores unknown ids', () {
      const raw = '[{"id":"pi","executable":"/opt/pi"}]';
      expect(
        JsonLegacyProviderSource.parse(raw, CliToolId.pi)!.executable,
        '/opt/pi',
      );
      expect(JsonLegacyProviderSource.parse(raw, CliToolId.git), isNull);
    });

    test('returns null for malformed content', () {
      expect(JsonLegacyProviderSource.parse('{', CliToolId.git), isNull);
      expect(
        JsonLegacyProviderSource.parse('{"providers":"x"}', CliToolId.git),
        isNull,
      );
      expect(
        JsonLegacyProviderSource.parse(
          '[{"id":"git","executable":"  "}]',
          CliToolId.git,
        ),
        isNull,
      );
    });
  });

  group('default file system prefetch (background isolate)', () {
    test(
      'default probes run off the UI isolate and resolve via prefetch cache',
      () async {
        // 不注入 CliFileSystem：默认真实文件系统的 PATH/ProgramFiles 探测被
        // 收集后在 Isolate.run 批量预取，UI 主线程零同步 IO。用一个不存在
        // 的 PATH 验证整段解析完成并回 notFound，而不是抛错或卡死。
        final resolver = LocalCliToolResolver(
          environmentSource: _StaticEnvironment(
            CliRuntimeEnvironment.inherited(const <String, String>{
              'PATH': '/nonexistent-qfli-dir-xyz',
              'HOME': '/nonexistent-qfli-home-xyz',
            }, isWindows: false),
          ),
          versionProbe: _RecordingProbe(output: '1.0.0'),
          isWindows: false,
          homeDirectory: '/nonexistent-qfli-home-xyz',
        );
        final result = await resolver.resolve(
          cliToolSpecFor(CliToolId.claude)!,
        );
        expect(result.status, CliDiscoveryStatus.notFound);
      },
    );
  });
}

LocalCliToolResolver _posixResolver({
  CliVersionProbe? probe,
  Map<String, String> environment = const <String, String>{},
  Set<String> files = const <String>{},
  List<String> additionalSearchDirectories = const <String>[],
}) {
  return LocalCliToolResolver(
    environmentSource: _StaticEnvironment(
      CliRuntimeEnvironment.inherited(environment, isWindows: false),
    ),
    versionProbe: probe ?? _RecordingProbe(output: '1.0.0'),
    fileSystem: CliFileSystem(fileExists: files.contains),
    isWindows: false,
    homeDirectory: environment['HOME'],
    additionalSearchDirectories: additionalSearchDirectories,
  );
}

LocalCliToolResolver _windowsResolver({
  CliVersionProbe? probe,
  String path = r'C:\bin',
  String pathExt = '.EXE',
  Map<String, String> variables = const <String, String>{},
  Set<String> files = const <String>{},
  Map<String, List<String>> directories = const <String, List<String>>{},
}) {
  // 测试用文件系统模拟 Windows：精确匹配，否则列出父目录的真实条目名。
  final byDirectory = <String, List<String>>{
    for (final entry in directories.entries)
      entry.key.toLowerCase(): entry.value,
  };
  for (final file in files) {
    final separator = file.lastIndexOf('\\');
    if (separator <= 0) continue;
    final parent = file.substring(0, separator).toLowerCase();
    final name = file.substring(separator + 1);
    final entries = byDirectory.putIfAbsent(parent, () => <String>[]);
    if (!entries.contains(name)) entries.add(name);
  }
  return LocalCliToolResolver(
    environmentSource: _StaticEnvironment(
      CliRuntimeEnvironment.fromWindowsRegistry(
        inherited: <String, String>{
          'PATH': path,
          'PATHEXT': pathExt,
          ...variables,
        },
        machineValues: <String, String>{'PATH': path, 'PATHEXT': pathExt},
        userValues: const <String, String>{},
        volatileValues: <String, String>{...variables},
      ),
    ),
    versionProbe: probe ?? _RecordingProbe(output: '1.0.0'),
    fileSystem: CliFileSystem(
      fileExists: files.contains,
      listDirectory: (String directory) => byDirectory[directory.toLowerCase()],
    ),
    isWindows: true,
  );
}

CliFileSystem _files(Set<String> files) =>
    CliFileSystem(fileExists: files.contains);

class _StaticEnvironment implements CliEnvironmentSource {
  _StaticEnvironment(this.value);

  final CliRuntimeEnvironment value;

  @override
  Future<CliRuntimeEnvironment> read() async => value;
}

class _SequencedEnvironment implements CliEnvironmentSource {
  _SequencedEnvironment(this.values);

  final List<CliRuntimeEnvironment> values;
  int _index = 0;

  @override
  Future<CliRuntimeEnvironment> read() async {
    final value = values[_index < values.length ? _index : values.length - 1];
    _index += 1;
    return value;
  }
}

class _RecordingProbe implements CliVersionProbe {
  _RecordingProbe({
    this.output = '',
    this.exitCode = 0,
    this.timedOut = false,
    this.overflow = false,
  });

  final String output;
  final int exitCode;
  final bool timedOut;
  final bool overflow;
  final List<String> executables = <String>[];
  final List<List<String>> arguments = <List<String>>[];
  final List<bool> runInShell = <bool>[];

  @override
  Future<CliProbeOutput> run({
    required String executable,
    required List<String> arguments,
    required String workingDirectory,
    required Map<String, String> environment,
    required bool runInShell,
  }) async {
    executables.add(executable);
    this.arguments.add(List<String>.from(arguments));
    this.runInShell.add(runInShell);
    return CliProbeOutput(
      exitCode: exitCode,
      output: output,
      timedOut: timedOut,
      outputLimitExceeded: overflow,
    );
  }
}

class _ThrowingProbe implements CliVersionProbe {
  @override
  Future<CliProbeOutput> run({
    required String executable,
    required List<String> arguments,
    required String workingDirectory,
    required Map<String, String> environment,
    required bool runInShell,
  }) async => throw StateError('cannot start');
}

class _FakeLegacy implements CliLegacyProviderSource {
  _FakeLegacy(this.launches);

  final Map<CliToolId, CliLegacyLaunch> launches;

  @override
  Future<CliLegacyLaunch?> forTool(CliToolId id) async => launches[id];
}
