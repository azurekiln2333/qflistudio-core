import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_app_cli.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_app_host.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_app_models.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_app_platform.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_cli.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_host.dart';

const String _lsJson =
    '{"hidden_finished":1,"terminals":['
    '{"address":"qflistudio-next/2","agent":"pi","cwd":"D:\\\\work\\\\next",'
    '"state":"live","status":"working","turn":3,'
    '"where":"qflistudio-next / 2"},'
    '{"address":"qflistudio-core/1","agent":"claude","cwd":"D:\\\\work\\\\core",'
    '"state":"live","status":"done","turn":7,"where":"qflistudio-core / 1"},'
    '{"address":"misc/1","agent":"","cwd":null,"state":"finished",'
    '"status":"done","turn":1,"where":"misc / 1"}'
    ']}';

/// Canned CLI that records argv, so the tests assert the exact command.
class _FakeAppCli {
  final List<List<String>> argv = <List<String>>[];
  bool serverUp = true;
  String lsPayload = _lsJson;

  Future<HerdrProcessResult> run(
    List<String> command, {
    String? workingDirectory,
    required Duration timeout,
  }) async {
    argv.add(List<String>.unmodifiable(command));
    final key = command.join(' ');
    if (key == '--version') {
      return const HerdrProcessResult(
        exitCode: 0,
        stdout: 'herdr-core 1.4.2\n',
      );
    }
    if (key == 'server status --json') {
      return serverUp
          ? const HerdrProcessResult(exitCode: 0, stdout: '{"running":true}')
          : const HerdrProcessResult(exitCode: 1, stderr: 'server not running');
    }
    if (key == 'ls --json') {
      return HerdrProcessResult(exitCode: 0, stdout: lsPayload);
    }
    if (key.startsWith('read ')) {
      return const HerdrProcessResult(exitCode: 0, stdout: 'screen\n');
    }
    if (key.startsWith('wait ')) {
      // Behave like a wait whose budget expired: the loop refreshes and waits
      // again instead of spinning.
      return const HerdrProcessResult(exitCode: 1, stderr: 'timeout');
    }
    if (key.startsWith('send ') ||
        key.startsWith('keys ') ||
        key.startsWith('kill ')) {
      return const HerdrProcessResult(exitCode: 0);
    }
    return const HerdrProcessResult(exitCode: 0, stdout: '{}');
  }

  HerdrAppCli cli() => HerdrAppCli(executable: 'herdr-core', runner: run);
}

/// Runner that delegates to the canned CLI, so discovery tests drive the real
/// initialize path (version + server status) without a process.
class _FixtureAppRunner extends HerdrAppCliRunner {
  _FixtureAppRunner(this.fake);

  final _FakeAppCli fake;

  @override
  Future<HerdrProcessResult> call(
    List<String> argv, {
    String? workingDirectory,
    required Duration timeout,
  }) async {
    return fake.run(
      argv.sublist(1),
      workingDirectory: workingDirectory,
      timeout: timeout,
    );
  }
}

HerdrAppHost _host(
  _FakeAppCli fake, {
  Duration idleRefresh = const Duration(milliseconds: 20),
  Duration waitBudget = const Duration(milliseconds: 150),
  Duration waitFloor = const Duration(milliseconds: 20),
}) {
  final host = HerdrAppHost(
    cli: fake.cli(),
    locator: ({String? explicitPath}) async => 'herdr-core',
    idleRefresh: idleRefresh,
    waitBudget: waitBudget,
    waitFloor: waitFloor,
  );
  // 断言失败也要释放：刷新循环与快照定时器不会自己停，留一个就能把
  // 整个测试进程拖住。
  addTearDown(host.dispose);
  return host;
}

/// 每个用例都带超时：一旦哪个 await 永远不回来，要失败得又快又准。
void testT(String description, Future<void> Function() body) =>
    test(description, () => body().timeout(const Duration(seconds: 15)));

/// Poll the snapshot instead of depending on which event a broadcast stream
/// happens to deliver.
Future<List<HarnessSessionInfo>> _sessions(
  HerdrAppHost host, {
  int min = 1,
}) async {
  final subscription = host.watchSessions().listen((_) {});
  try {
    for (var attempt = 0; attempt < 200; attempt++) {
      final list = host.currentSessions;
      if (list.length >= min) return list;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return host.currentSessions;
  } finally {
    await subscription.cancel();
  }
}

void main() {
  group('ls --json parsing', () {
    test('maps terminals onto harness sessions verbatim', () async {
      final fake = _FakeAppCli();
      final host = _host(fake);
      final sessions = await _sessions(host, min: 3);

      expect(sessions, hasLength(3));
      final pi = sessions[0];
      expect(pi.id, 'qflistudio-next/2');
      expect(pi.hostId, 'herdr_app');
      expect(pi.providerId, 'pi');
      expect(pi.title, 'pi · qflistudio-next / 2');
      expect(pi.status, HarnessSessionStatus.working);
      expect(pi.cwd, r'D:\work\next');
      expect(
        pi.capabilities,
        containsAll(<HarnessCapability>[
          HarnessCapability.terminal,
          HarnessCapability.prompt,
          HarnessCapability.stop,
        ]),
      );

      final claude = sessions[1];
      expect(claude.status, HarnessSessionStatus.done);

      // A finished terminal is exited regardless of its last activity, and a
      // bare terminal groups under the shell provider.
      final finished = sessions[2];
      expect(finished.status, HarnessSessionStatus.exited);
      expect(finished.providerId, 'shell');
      expect(finished.title, 'misc / 1');
    });

    test('parses the payload shape without a host', () {
      final list = HerdrAppTerminalList.fromJson(const <String, dynamic>{
        'hidden_finished': 2,
        'terminals': <Map<String, dynamic>>[
          <String, dynamic>{
            'address': 'a/1',
            'agent': 'pi',
            'state': 'live',
            'status': 'blocked',
          },
        ],
      });
      expect(list.hiddenFinished, 2);
      expect(list.terminals, hasLength(1));
      final terminal = list.terminals.single;
      expect(terminal.address, 'a/1');
      expect(terminal.state, HerdrAppTerminalState.live);
      expect(terminal.status, HerdrAppTerminalStatus.blocked);
      expect(
        harnessStatusForHerdrApp(terminal.state, terminal.status),
        HarnessSessionStatus.blocked,
      );
    });

    test('unknown enum values degrade instead of throwing', () {
      final terminal = HerdrAppTerminalInfo.fromJson(const <String, dynamic>{
        'address': 'a/9',
        'agent': 'pi',
        'state': 'paused',
        'status': 'sleeping',
      });
      expect(terminal.state, HerdrAppTerminalState.unknown);
      expect(terminal.status, HerdrAppTerminalStatus.unknown);
      expect(
        harnessStatusForHerdrApp(terminal.state, terminal.status),
        HarnessSessionStatus.unknown,
      );
    });
  });

  group('detection and dual-engine coexistence', () {
    test('only the Herdr App installed: TUI stays unsupported', () async {
      final fake = _FakeAppCli();
      final host = _host(fake);
      await _sessions(host, min: 3);
      expect(host.state.value, HarnessHostState.online);
      expect(host.label, 'Herdr App');
      expect(host.id, 'herdr_app');

      // The TUI host on the same machine simply finds no binary.
      final tui = HerdrHost(locator: ({String? explicitPath}) async => null);
      addTearDown(tui.dispose);
      expect(await tui.providers(), isEmpty);
      expect(tui.state.value, HarnessHostState.unsupported);
      expect(tui.label, 'Herdr TUI');
      expect(tui.id, 'herdr');
    });

    test('missing Herdr App degrades silently to unsupported', () async {
      final host = HerdrAppHost(
        locator: ({String? explicitPath}) async => null,
      );
      addTearDown(host.dispose);
      expect(await host.providers(), isEmpty);
      expect(host.state.value, HarnessHostState.unsupported);
      expect(host.installHint?.title, '未安装 Herdr App');
    });

    test('both engines mount as two independent hosts', () async {
      final fake = _FakeAppCli();
      final app = _host(fake);
      // 双引擎并存的核心断言：两个 host 的 id/label 不同，会话来源互不相同。
      final appSessions = await _sessions(app, min: 3);
      expect(app.id, 'herdr_app');
      expect(app.label, 'Herdr App');
      expect(app.kind, HarnessHostKind.local);
      expect(appSessions.map((session) => session.hostId).toSet(), <String>{
        'herdr_app',
      });

      final tui = HerdrHost(locator: ({String? explicitPath}) async => null);
      addTearDown(tui.dispose);
      expect(tui.id, 'herdr');
      expect(tui.label, 'Herdr TUI');
      expect(tui.kind, HarnessHostKind.local);
      expect(await tui.providers(), isEmpty);
    });

    test('server down reports offline, not unsupported', () async {
      final fake = _FakeAppCli()..serverUp = false;
      // 注入 runner 而不是 cli：走真实的探测路径（version + server status）。
      final runner = _FixtureAppRunner(fake);
      final host = HerdrAppHost(
        runner: runner,
        locator: ({String? explicitPath}) async => 'herdr-core',
      );
      addTearDown(runner.dispose);
      addTearDown(host.dispose);
      expect(await host.providers(), isEmpty);
      expect(host.state.value, HarnessHostState.offline);
      expect(host.installHint?.title, 'Herdr App 服务未运行');
      expect(host.version, '1.4.2');
      expect(fake.argv, <List<String>>[
        <String>['--version'],
        <String>['server', 'status', '--json'],
      ]);
    });
  });

  group('command assembly', () {
    test('send / keys / read / kill build the exact argv', () async {
      final fake = _FakeAppCli();
      final host = _host(fake);
      await _sessions(host, min: 3);

      final handle = await host.open('qflistudio-next/2');
      addTearDown(handle.detach);
      await handle.sendPrompt('继续修复冻结');
      // 回车是控制字节，翻译器把它转成 keys 调用（字面文本走 send）。
      handle.terminal!.write(Uint8List.fromList('\r'.codeUnits));

      // 快照终端的输入先排队成 send/keys；drain 是异步的，等它落地。
      for (var attempt = 0; attempt < 200; attempt++) {
        if (fake.argv.any((command) => command.first == 'keys')) break;
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }

      await handle.stop();

      // Dart 的 List == 是引用相等：contains 里的期望值必须再包 equals 做
      // 逐元素深比较。
      expect(
        fake.argv,
        contains(equals(<String>['send', 'qflistudio-next/2', '继续修复冻结'])),
      );
      expect(
        fake.argv,
        contains(equals(<String>['keys', 'qflistudio-next/2', 'enter'])),
      );
      expect(
        fake.argv.where((command) => command.first == 'read').first,
        <String>['read', 'qflistudio-next/2', '--lines', '200'],
      );
      expect(
        fake.argv,
        contains(equals(<String>['kill', 'qflistudio-next/2'])),
      );
      expect(handle.status.value, HarnessSessionStatus.exited);
    });

    test('send rejects empty text and keys reject unknown names', () async {
      final fake = _FakeAppCli();
      final cli = fake.cli();
      expect(() => cli.sendText('a/1', '   '), throwsA(isA<ArgumentError>()));
      expect(
        () => cli.sendKeys('a/1', const <String>['meta+shift+f13']),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => cli.readTerminal('bad address!'),
        throwsA(isA<ArgumentError>()),
      );
      // 参数校验在调用前完成，不允许发出任何进程。
      expect(fake.argv, isEmpty);
    });

    test('prompt on a stopped handle throws instead of sending', () async {
      final fake = _FakeAppCli();
      final host = _host(fake);
      await _sessions(host, min: 3);
      final handle = await host.open('qflistudio-core/1');
      await handle.stop();
      await expectLater(handle.sendPrompt('again'), throwsA(isA<StateError>()));
      expect(
        fake.argv.where(
          (command) =>
              command.first == 'send' &&
              command.contains('qflistudio-core/1') &&
              command.last == 'again',
        ),
        isEmpty,
      );
    });
  });

  group('session lifecycle', () {
    test('a terminal killed outside marks the handle exited', () async {
      final fake = _FakeAppCli();
      final host = _host(fake);
      final sessions = await _sessions(host, min: 3);
      final handle = await host.open('qflistudio-next/2');
      addTearDown(handle.detach);

      // 下一次 ls 不再返回这个终端。
      fake.lsPayload =
          '{"hidden_finished":0,"terminals":['
          '{"address":"qflistudio-core/1","agent":"claude","state":"live",'
          '"status":"done","where":"qflistudio-core / 1"}'
          ']}';
      await host.refreshNow();
      for (var attempt = 0; attempt < 200; attempt++) {
        if (handle.status.value == HarnessSessionStatus.exited) break;
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(handle.status.value, HarnessSessionStatus.exited);
      expect(sessions, isNotEmpty);
    });

    test('open returns the cached handle while the view is alive', () async {
      final fake = _FakeAppCli();
      final host = _host(fake);
      await _sessions(host, min: 3);
      final first = await host.open('qflistudio-next/2');
      final second = await host.open('qflistudio-next/2');
      expect(identical(first, second), isTrue);
      await first.detach();
    });

    test('opening an unknown address reports notFound', () async {
      final fake = _FakeAppCli();
      final host = _host(fake);
      await _sessions(host, min: 3);
      await expectLater(
        host.open('nowhere/9'),
        throwsA(
          isA<HerdrException>().having(
            (error) => error.failure,
            'failure',
            HerdrFailure.notFound,
          ),
        ),
      );
    });

    test('launch explains that terminals come from the Herdr App', () async {
      final fake = _FakeAppCli();
      final host = _host(fake);
      await expectLater(
        host.launch(
          const HarnessLaunchRequest(providerId: 'pi', cwd: r'D:\work'),
        ),
        throwsA(
          isA<HerdrException>().having(
            (error) => error.failure,
            'failure',
            HerdrFailure.invalidArgument,
          ),
        ),
      );
    });

    test('setSessionsEnabled pauses and resumes the refresh loop', () async {
      final fake = _FakeAppCli();
      final host = _host(fake);
      await _sessions(host, min: 3);
      host.setSessionsEnabled(false);
      // 等可能在飞的刷新落地，再计数。
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final lsCalls = fake.argv.where((c) => c.join(' ') == 'ls --json').length;
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(
        fake.argv.where((c) => c.join(' ') == 'ls --json').length,
        lsCalls,
      );
      host.setSessionsEnabled(true);
      for (var attempt = 0; attempt < 200; attempt++) {
        if (fake.argv.where((c) => c.join(' ') == 'ls --json').length >
            lsCalls) {
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      fail('resume did not refresh the terminal list');
    });
  });

  group('executable discovery', () {
    test('honours QFLI_HERDR_APP_PATH before PATH', () async {
      final path = await locateHerdrAppExecutable(
        environment: const <String, String>{
          'QFLI_HERDR_APP_PATH': r'D:\custom\herdr-core.exe',
          'PATH': r'D:\bin',
        },
        isExecutable: (candidate) =>
            candidate == r'D:\custom\herdr-core.exe' ||
            candidate == r'D:\bin\herdr-core.exe',
        isWindows: true,
        isMacOS: false,
      );
      expect(path, r'D:\custom\herdr-core.exe');
    });

    test('prefers herdr-core over the hc alias on PATH', () async {
      final path = await locateHerdrAppExecutable(
        environment: const <String, String>{'PATH': r'D:\bin'},
        isExecutable: (candidate) =>
            candidate == r'D:\bin\herdr-core.exe' ||
            candidate == r'D:\bin\hc.exe',
        isWindows: true,
        isMacOS: false,
      );
      expect(path, r'D:\bin\herdr-core.exe');
    });

    test('falls back to the hc alias when herdr-core is absent', () async {
      final path = await locateHerdrAppExecutable(
        environment: const <String, String>{'PATH': '/usr/local/bin'},
        isExecutable: (candidate) => candidate == '/usr/local/bin/hc',
        isWindows: false,
        isMacOS: false,
      );
      expect(path, '/usr/local/bin/hc');
    });

    test('uses the Windows install directory when PATH is empty', () async {
      final path = await locateHerdrAppExecutable(
        environment: const <String, String>{
          'PATH': '',
          'ProgramFiles': r'D:\ProgramFiles',
        },
        isExecutable: (candidate) =>
            candidate == r'D:\ProgramFiles\Herdr\herdr-core.exe',
        isWindows: true,
        isMacOS: false,
      );
      expect(path, r'D:\ProgramFiles\Herdr\herdr-core.exe');
    });

    test('uses the POSIX install directories when PATH is empty', () async {
      final path = await locateHerdrAppExecutable(
        environment: const <String, String>{'PATH': '', 'HOME': '/home/dev'},
        isExecutable: (candidate) =>
            candidate == '/opt/homebrew/bin/herdr-core',
        isWindows: false,
        isMacOS: true,
      );
      expect(path, '/opt/homebrew/bin/herdr-core');
    });

    test('reports missing when nothing matches', () async {
      final path = await locateHerdrAppExecutable(
        environment: const <String, String>{'PATH': '', 'HOME': '/home/dev'},
        isExecutable: (_) => false,
        listDirectory: (_) => const <String>[],
        isWindows: false,
        isMacOS: false,
      );
      expect(path, isNull);
    });
  });
}
