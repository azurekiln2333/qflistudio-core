import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_session_identity.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_cli.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_host.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_platform.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_session.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_terminal.dart';
import 'package:qfli_studio_core/harness/pty/harness_pty.dart';

const String _agentsJson =
    '{"result":{"type":"agent_list","agents":['
    '{"agent":"pi","agent_status":"working","cwd":"D:\\\\work","focused":true,'
    '"name":"pi-ui","pane_id":"w37:p14","workspace_id":"w37","tab_id":"w37:t1",'
    '"terminal_title":"π - work","terminal_title_stripped":"π - work"},'
    '{"agent":"claude","agent_status":"done","cwd":"D:\\\\work","focused":false,'
    '"pane_id":"w37:p15","workspace_id":"w37","tab_id":"w37:t1",'
    '"terminal_title":"Herdr 会话","terminal_title_stripped":"Herdr 会话"}'
    ']}}';

const String _workspacesJson =
    '{"result":{"type":"workspace_list","workspaces":['
    '{"workspace_id":"w37","label":"qflistudio","number":3,"focused":true,'
    '"agent_status":"done","pane_count":2,"tab_count":1,"active_tab_id":"w37:t1"}'
    ']}}';

/// Canned CLI that records argv, so the tests assert the exact command.
class _FakeHerdrCli {
  final List<List<String>> argv = <List<String>>[];
  final List<List<String>> waitRequests = <List<String>>[];

  Future<HerdrProcessResult> run(
    List<String> command, {
    String? workingDirectory,
    required Duration timeout,
  }) async {
    argv.add(List<String>.unmodifiable(command));
    final key = command.join(' ');
    if (key == '--version') {
      return const HerdrProcessResult(exitCode: 0, stdout: 'herdr 0.9.3\n');
    }
    if (key == 'status') {
      return const HerdrProcessResult(
        exitCode: 0,
        stdout:
            'client:\n  version: 0.9.3\n  protocol: 22\n\n'
            'server:\n  status: running\n  socket: /tmp/herdr.sock\n',
      );
    }
    if (key == 'agent list') {
      return const HerdrProcessResult(exitCode: 0, stdout: _agentsJson);
    }
    if (key == 'workspace list') {
      return const HerdrProcessResult(exitCode: 0, stdout: _workspacesJson);
    }
    if (command.length > 2 && command[0] == 'agent' && command[1] == 'wait') {
      waitRequests.add(List<String>.unmodifiable(command));
      // Behave like a short wait that timed out: the loop refreshes and waits
      // again instead of spinning.
      return const HerdrProcessResult(
        exitCode: 1,
        stdout: '{"error":{"code":"timeout","message":"150ms"}}',
      );
    }
    if (key.startsWith('agent prompt')) {
      return const HerdrProcessResult(
        exitCode: 0,
        stdout:
            '{"result":{"type":"agent_prompted",'
            '"agent":{"pane_id":"w37:p14","workspace_id":"w37",'
            '"tab_id":"w37:t1","agent":"pi","agent_status":"working",'
            '"focused":false}}}',
      );
    }
    if (key.startsWith('pane close')) {
      return const HerdrProcessResult(
        exitCode: 0,
        stdout: '{"result":{"type":"ok"}}',
      );
    }
    if (key.startsWith('workspace create')) {
      return const HerdrProcessResult(
        exitCode: 0,
        stdout:
            '{"result":{"type":"workspace_created",'
            '"workspace":{"workspace_id":"w9","number":9,"label":"new",'
            '"focused":false,"pane_count":1,"tab_count":1,'
            '"active_tab_id":"w9:t1","agent_status":"unknown"},'
            '"tab":{"tab_id":"w9:t1"},'
            '"root_pane":{"pane_id":"w9:p1","terminal_id":"t",'
            '"workspace_id":"w9","tab_id":"w9:t1","focused":false,'
            '"agent_status":"unknown","revision":1}}}',
      );
    }
    if (key.startsWith('agent start')) {
      return const HerdrProcessResult(
        exitCode: 0,
        stdout:
            '{"result":{"type":"agent_started","argv":["claude"],'
            '"agent":{"pane_id":"w9:p1","workspace_id":"w9","tab_id":"w9:t1",'
            '"agent":"claude","agent_status":"idle","focused":false,'
            '"terminal_title":"新项目","terminal_title_stripped":"新项目"}}}',
      );
    }
    if (key.startsWith('pane send-text') || key.startsWith('pane send-keys')) {
      return const HerdrProcessResult(exitCode: 0);
    }
    if (key.startsWith('pane read')) {
      return const HerdrProcessResult(exitCode: 0, stdout: 'screen\n');
    }
    return const HerdrProcessResult(exitCode: 0, stdout: '{"result":{}}');
  }

  HerdrCli cli() => HerdrCli(executable: 'herdr', runner: run);
}

Map<String, Object?> _sourceJson(HarnessSessionSource source) => {
  'agent': source.agent,
  'kind': source.kind,
  'source': source.source,
  'value': source.value,
};

/// A single pane whose exact binding can change while an open is pending.
class _BoundHerdrCli extends _FakeHerdrCli {
  _BoundHerdrCli(HarnessSessionSource? source)
    : pane = {
        'pane_id': 'w37:p14',
        'workspace_id': 'w37',
        'tab_id': 'w37:t1',
        'terminal_id': 'terminal-original',
        'agent': 'pi',
        'agent_status': 'working',
        'name': 'pi-ui',
        'focused': false,
        'cwd': r'D:\work',
        'terminal_title_stripped': 'Same title',
        if (source != null) 'agent_session': _sourceJson(source),
      };

  final Map<String, Object?> pane;
  int paneReads = 0;

  @override
  Future<HerdrProcessResult> run(
    List<String> command, {
    String? workingDirectory,
    required Duration timeout,
  }) async {
    if (command.join(' ') == 'pane get w37:p14') {
      argv.add(List<String>.unmodifiable(command));
      paneReads++;
      return HerdrProcessResult(
        exitCode: 0,
        stdout: jsonEncode({
          'result': {'type': 'pane_info', 'pane': pane},
        }),
      );
    }
    if (command.join(' ') == 'agent list') {
      argv.add(List<String>.unmodifiable(command));
      return HerdrProcessResult(
        exitCode: 0,
        stdout: jsonEncode({
          'result': {
            'type': 'agent_list',
            'agents': [pane],
          },
        }),
      );
    }
    return super.run(
      command,
      workingDirectory: workingDirectory,
      timeout: timeout,
    );
  }
}

const _recordedApproval = TranscriptEvent(
  id: 'recorded-approval',
  role: TranscriptRole.system,
  text: 'Recorded approval',
  requestId: 'original-request',
  options: ['allow-once', 'deny'],
);

/// Each call to the injected opener must create a separately owned reader.
class _RecordingTranscriptLease implements LocalTranscriptSessionHandle {
  _RecordingTranscriptLease({
    required this.info,
    required this.source,
    this.detachError,
  }) : _status = ValueNotifier(info.status);

  @override
  final HarnessSessionInfo info;
  final HarnessSessionSource source;
  final Object? detachError;
  final ValueNotifier<HarnessSessionStatus> _status;
  final StreamController<TranscriptEvent> _events =
      StreamController<TranscriptEvent>.broadcast();
  final List<(int, String?)> pageReads = [];
  final List<bool> activity = [];
  int earlierReads = 0;
  int detachCalls = 0;
  int stopCalls = 0;
  bool _detached = false;

  @override
  AgentSessionIdentity get sessionIdentity => AgentSessionIdentity(
    hostId: info.hostId,
    providerId: source.agent,
    sessionId: jsonEncode(_sourceJson(source)),
    sourceKind: source.kind,
    sourceRef: source.value,
  );

  @override
  ValueListenable<HarnessSessionStatus> get status => _status;

  @override
  Stream<TranscriptEvent> get transcript => _events.stream;

  void emit(TranscriptEvent event) => _events.add(event);

  @override
  HarnessTerminalChannel? get terminal => null;

  @override
  bool get hasEarlier => true;

  @override
  String get beforeCursor => 'reader-cursor';

  @override
  Future<HarnessTranscriptPage> readTranscriptPage({
    int limit = 80,
    String? beforeCursor,
  }) async {
    if (_detached) throw StateError('Transcript lease detached');
    pageReads.add((limit, beforeCursor));
    return const HarnessTranscriptPage(
      events: [_recordedApproval],
      hasEarlier: true,
      beforeCursor: 'reader-cursor',
    );
  }

  @override
  Future<HarnessTranscriptPage> loadEarlier() async {
    if (_detached) throw StateError('Transcript lease detached');
    earlierReads++;
    return const HarnessTranscriptPage(events: [_recordedApproval]);
  }

  @override
  void setViewActive(bool active) => activity.add(active);

  @override
  Future<void> sendPrompt(String text) async {
    throw UnsupportedError('Transcript lease is read-only');
  }

  @override
  Future<void> reply(HarnessReply reply) async {
    throw UnsupportedError('Transcript lease cannot approve');
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    throw UnsupportedError('Transcript lease does not own a pane');
  }

  @override
  Future<void> detach() async {
    detachCalls++;
    if (_detached) return;
    _detached = true;
    _status.dispose();
    unawaited(_events.close());
    final error = detachError;
    if (error != null) throw error;
  }
}

class _FailingCloseTerminal implements HerdrTerminal {
  _FailingCloseTerminal(this.error);

  final Object error;
  int closeCalls = 0;

  @override
  int get columns => 100;

  @override
  int get rows => 30;

  @override
  Stream<Uint8List> get output => const Stream<Uint8List>.empty();

  @override
  void write(Uint8List data) {}

  @override
  void resize(int columns, int rows) {}

  @override
  Future<void> close() async {
    closeCalls++;
    throw error;
  }
}

HarnessSessionSource _piSource(String path) => HarnessSessionSource(
  agent: 'pi',
  kind: 'path',
  source: 'herdr:pi',
  value: path,
);

String _piRecord(String id, String? parentId, String role, String text) =>
    '${jsonEncode({
      'type': 'message',
      'id': id,
      'parentId': parentId,
      'message': {
        'role': role,
        'content': [
          {'type': 'text', 'text': text},
        ],
      },
    })}\n';

/// PTY factory that records the attach command and streams output.
class _FakePtyFactory implements HarnessPtyFactory {
  final List<List<String>> starts = <List<String>>[];
  final List<Map<String, String>?> environments = <Map<String, String>?>[];
  final StreamController<Uint8List> output =
      StreamController<Uint8List>.broadcast();
  final List<Uint8List> writes = <Uint8List>[];
  final List<(int, int)> resizes = <(int, int)>[];
  bool killed = false;

  @override
  Future<HarnessPty> start({
    required List<String> argv,
    String? workingDirectory,
    Map<String, String>? environment,
    int columns = 80,
    int rows = 24,
  }) async {
    starts.add(List<String>.unmodifiable(argv));
    environments.add(environment);
    return _FakePty(this);
  }
}

class _RetryPtyFactory extends _FakePtyFactory {
  _RetryPtyFactory({required this.onStart});

  final void Function() onStart;

  @override
  Future<HarnessPty> start({
    required List<String> argv,
    String? workingDirectory,
    Map<String, String>? environment,
    int columns = 80,
    int rows = 24,
  }) {
    onStart();
    return super.start(
      argv: argv,
      workingDirectory: workingDirectory,
      environment: environment,
      columns: columns,
      rows: rows,
    );
  }
}

class _FakePty implements HarnessPty {
  _FakePty(this.owner);

  final _FakePtyFactory owner;

  @override
  int? get pid => 4242;

  @override
  Stream<Uint8List> get output => owner.output.stream;

  @override
  Future<int> get exitCode => Future<int>.value(0);

  @override
  void write(Uint8List data) => owner.writes.add(data);

  @override
  void resize(int columns, int rows) => owner.resizes.add((columns, rows));

  @override
  Future<void> kill() async {
    owner.killed = true;
  }
}

class _FailingPtyFactory implements HarnessPtyFactory {
  @override
  Future<HarnessPty> start({
    required List<String> argv,
    String? workingDirectory,
    Map<String, String>? environment,
    int columns = 80,
    int rows = 24,
  }) async => throw const HarnessPtyException('没有可用的 PTY');
}

/// Fails the first `agent list` with an error the CLI layer does not model.
class _FlakyHerdrCli extends _FakeHerdrCli {
  bool broken = true;

  @override
  Future<HerdrProcessResult> run(
    List<String> command, {
    String? workingDirectory,
    required Duration timeout,
  }) {
    if (broken && command.join(' ') == 'agent list') {
      broken = false;
      throw StateError('unexpected shape');
    }
    return super.run(
      command,
      workingDirectory: workingDirectory,
      timeout: timeout,
    );
  }
}

HerdrHost _host(
  _FakeHerdrCli fake, {
  HarnessPtyFactory? pty,
  HerdrExactTranscriptOpener? transcriptOpener,
  Duration idleRefresh = const Duration(milliseconds: 20),
  Duration waitBudget = const Duration(milliseconds: 150),
  Duration waitFloor = const Duration(milliseconds: 20),
}) {
  final host = HerdrHost(
    cli: fake.cli(),
    ptyFactory: pty,
    transcriptOpener: transcriptOpener,
    locator: ({String? explicitPath}) async => 'herdr',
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

/// The host publishes its first list after the first refresh; poll the snapshot
/// instead of depending on which event a broadcast stream happens to deliver.
Future<List<HarnessSessionInfo>> _sessions(
  HerdrHost host, {
  int min = 1,
}) async {
  // 订阅只用来启动刷新循环，读快照就够了：用完取消，不留给后面用例。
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
  testT('providers retries discovery after Herdr is installed', () async {
    final fake = _FakeHerdrCli();
    final runner = _FixtureRunner(fake);
    String? installed;
    var lookups = 0;
    final host = HerdrHost(
      runner: runner,
      locator: ({String? explicitPath}) async {
        lookups++;
        return installed;
      },
    );
    addTearDown(runner.dispose);
    addTearDown(host.dispose);

    expect(await host.providers(), isEmpty);
    expect(host.state.value, HarnessHostState.unsupported);
    installed = '/new/herdr';
    expect(await host.providers(), isNotEmpty);
    expect(lookups, 2);
    expect(fake.argv, <List<String>>[
      <String>['--version'],
      <String>['status'],
    ]);
    expect(host.version, '0.9.3');
    expect(host.state.value, HarnessHostState.online);
    expect(host.installHint, isNull);
  });

  testT('provider refresh coalesces only pending discovery', () async {
    final lookup = Completer<String?>();
    var lookups = 0;
    final host = HerdrHost(
      locator: ({String? explicitPath}) {
        lookups++;
        return lookup.future;
      },
    );
    addTearDown(host.dispose);
    final first = host.providers();
    final second = host.providers();
    expect(lookups, 1);
    lookup.complete(null);
    expect(await first, isEmpty);
    expect(await second, isEmpty);
    expect(await host.providers(), isEmpty);
    expect(lookups, 2);
  });

  testT('disposal during discovery prevents version startup', () async {
    final lookup = Completer<String?>();
    final fake = _FakeHerdrCli();
    final runner = _FixtureRunner(fake);
    final host = HerdrHost(
      runner: runner,
      locator: ({String? explicitPath}) => lookup.future,
    );
    addTearDown(runner.dispose);
    final pending = host.providers();
    await host.dispose();
    lookup.complete('/new/herdr');
    expect(await pending, isEmpty);
    expect(fake.argv, isEmpty);
    expect(host.installHint, isNull);
  });

  testT('disposal during version prevents status startup', () async {
    final started = Completer<void>();
    final version = Completer<void>();
    final fake = _FakeHerdrCli();
    final runner = _FixtureRunner(fake)
      ..beforeCall = (argv) async {
        started.complete();
        await version.future;
      };
    final host = HerdrHost(
      runner: runner,
      locator: ({String? explicitPath}) async => '/new/herdr',
    );
    addTearDown(runner.dispose);
    final pending = host.providers();
    await started.future;
    await host.dispose();
    version.complete();
    expect(await pending, isEmpty);
    expect(fake.argv, <List<String>>[
      <String>['--version'],
    ]);
    expect(host.version, isNull);
    expect(host.serverStatus, isNull);
  });

  testT('PTY attach refreshes automatic paths and saved overrides', () async {
    var environment = <String, String>{'PATH': '/a', 'MARKER': 'first'};
    String? saved;
    final fake = _FakeHerdrCli();
    final runner = _FixtureRunner(
      fake,
      readEnvironment: () async => environment,
      readOverride: () async => saved,
      isExecutable: (path) =>
          <String>{'/a/herdr', '/b/herdr', '/saved/herdr'}.contains(path),
    );
    final pty = _FakePtyFactory();
    final host = HerdrHost(
      runner: runner,
      locator: ({String? explicitPath}) async => '/a/herdr',
      ptyFactory: pty,
    );
    addTearDown(runner.dispose);
    addTearDown(host.dispose);
    await host.refreshNow();
    expect(fake.argv.take(2), <List<String>>[
      <String>['--version'],
      <String>['status'],
    ]);
    environment = <String, String>{'PATH': '/b', 'MARKER': 'second'};
    await host.open('w37:p14');
    expect(pty.starts.single, <String>['/b/herdr', 'agent', 'attach', 'pi-ui']);
    expect(pty.environments.single, environment);
    saved = '/saved/herdr';
    await host.open('w37:p15');
    expect(pty.starts.last.first, '/saved/herdr');
    expect(pty.environments.last, environment);
  });

  testT('providers refreshes current environment availability', () async {
    var path = '/a';
    final runner = _FixtureRunner(
      _FakeHerdrCli(),
      readEnvironment: () async => <String, String>{'PATH': path},
      isExecutable: (candidate) => candidate == '/b/codex',
    );
    final host = HerdrHost(
      runner: runner,
      locator: ({String? explicitPath}) async => '/a/herdr',
    );
    addTearDown(runner.dispose);
    addTearDown(host.dispose);
    final first = await host.providers();
    expect(first.singleWhere((item) => item.id == 'codex').available, isFalse);
    path = '/b';
    final second = await host.providers();
    expect(second.singleWhere((item) => item.id == 'codex').available, isTrue);
  });

  testT(
    'reports unsupported with an install hint when herdr is missing',
    () async {
      final host = HerdrHost(locator: ({String? explicitPath}) async => null);
      addTearDown(host.dispose);
      expect(host.state.value, HarnessHostState.offline);
      await host.providers();
      expect(host.state.value, HarnessHostState.unsupported);
      expect(host.installHint, isNotNull);
      expect(host.installHint!.message, contains('herdr'));
      await host.dispose();
    },
  );

  testT('lists agent panes with mapped status, cwd and provider', () async {
    final fake = _FakeHerdrCli();
    final host = _host(fake);
    final list = await _sessions(host, min: 2);
    expect(list, hasLength(2));
    final byId = <String, HarnessSessionInfo>{
      for (final info in list) info.id: info,
    };
    final pi = byId['w37:p14']!;
    expect(pi.providerId, 'pi');
    expect(pi.status, HarnessSessionStatus.working);
    expect(pi.cwd, r'D:\work');
    expect(pi.title, 'π - work');
    expect(
      pi.capabilities,
      containsAll(<HarnessCapability>[
        HarnessCapability.terminal,
        HarnessCapability.prompt,
        HarnessCapability.stop,
      ]),
    );
    expect(
      byId['w37:p15']!.status,
      HarnessSessionStatus.done,
      reason: 'done means the turn finished and needs attention',
    );
    expect(
      list.map((info) => info.id),
      <String>['w37:p14', 'w37:p15'],
      reason: 'Herdr order is authoritative, not status or title order',
    );
    expect(host.state.value, HarnessHostState.online);
    await host.dispose();
  });

  testT(
    'drives status refresh through agent wait, not tight polling',
    () async {
      final fake = _FakeHerdrCli();
      // 用够长的地板观察节流：400 ms 里最多几次，而不是上千次。
      final host = _host(fake, waitFloor: const Duration(milliseconds: 100));
      await _sessions(host, min: 2);
      for (var attempt = 0; attempt < 100; attempt++) {
        if (fake.waitRequests.isNotEmpty) break;
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(fake.waitRequests, isNotEmpty);
      expect(fake.waitRequests.first[2], 'pi-ui');
      expect(
        fake.waitRequests.first,
        containsAllInOrder(<String>['agent', 'wait', 'pi-ui', '--until']),
      );

      // 这个假 CLI 让 `agent wait` 立即超时返回。没有地板时循环会空转：
      // 400 ms 能塞进上千次，有地板时最多几次。
      final before = fake.waitRequests.length;
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(fake.waitRequests.length - before, lessThan(6));

      await host.dispose();
    },
  );

  testT('dispose stops the refresh loop', () async {
    final fake = _FakeHerdrCli();
    final host = _host(fake);
    await _sessions(host);

    await host.dispose();
    // 放正在飞的那次读取跑完，再记基准。
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final calls = fake.argv.length;
    await Future<void>.delayed(const Duration(milliseconds: 120));

    // 释放之后不该再跑任何 CLI 调用。
    expect(fake.argv.length, calls);
  });

  testT('providers list herdr agent kinds, not a bare shell', () async {
    final fake = _FakeHerdrCli();
    final host = _host(fake);
    final providers = await host.providers();
    expect(providers, isNotEmpty);
    final ids = providers.map((provider) => provider.id).toList();
    expect(ids, containsAll(<String>['pi', 'claude', 'codex', 'opencode']));
    expect(
      ids,
      isNot(contains('shell')),
      reason: 'agent list never shows a bare shell pane',
    );
    await host.dispose();
  });

  testT('open attaches the pane in a PTY and forwards bytes', () async {
    final fake = _FakeHerdrCli();
    final pty = _FakePtyFactory();
    final host = _host(fake, pty: pty);
    await _sessions(host, min: 2);

    final handle = await host.open('w37:p14');
    expect(handle.info.title, 'π - work');
    expect(handle.transcript, isNull);
    expect(handle.terminal, isNotNull);
    expect(pty.starts.single.take(3), <String>['herdr', 'agent', 'attach']);
    expect(pty.starts.single[3], 'pi-ui');

    handle.terminal!.write(Uint8List.fromList(<int>[0x6c, 0x73]));
    expect(pty.writes.single, <int>[0x6c, 0x73]);
    handle.terminal!.resize(120, 40);
    expect(pty.resizes.single, (120, 40));

    // Detaching releases the view only: no pane command is sent.
    await handle.detach();
    expect(pty.killed, isTrue);
    expect(
      fake.argv.any((argv) => argv.join(' ').startsWith('pane close')),
      isFalse,
    );
    await host.dispose();
  });

  testT(
    'concurrent legacy opens finish on one eager cached PTY handle',
    () async {
      final fake = _FakeHerdrCli();
      final pty = _FakePtyFactory();
      final host = _host(fake, pty: pty);
      await _sessions(host, min: 2);

      final opening = host.open('w37:p14');
      final concurrent = host.open('w37:p14');
      expect(concurrent, same(opening));
      final handles = await Future.wait([opening, concurrent]);
      final handle = handles.first;
      expect(handles.last, same(handle));
      expect(handle.terminal, isNotNull);
      expect(pty.starts, hasLength(1));
      expect(pty.starts.single.take(4), ['herdr', 'agent', 'attach', 'pi-ui']);
      expect(await host.open('w37:p14'), same(handle));
      expect(pty.starts, hasLength(1));
      await handle.detach();
      expect(pty.killed, isTrue);
      expect(
        fake.argv.where((argv) => argv.take(2).join(' ') == 'pane close'),
        isEmpty,
      );
    },
  );

  testT('a failed legacy open clears its pending slot for retry', () async {
    final fake = _FakeHerdrCli();
    var starts = 0;
    final failure = StateError('attach failed');
    final host = _host(
      fake,
      pty: _RetryPtyFactory(
        onStart: () {
          starts++;
          if (starts == 1) throw failure;
        },
      ),
    );
    await _sessions(host, min: 2);

    await expectLater(host.open('w37:p14'), throwsA(same(failure)));
    final handle = await host.open('w37:p14');
    expect(starts, 2);
    expect(handle.terminal, isNotNull);
    await handle.detach();
  });

  testT(
    'sendPrompt submits through agent prompt; reply needs a terminal',
    () async {
      final fake = _FakeHerdrCli();
      final host = _host(fake, pty: _FakePtyFactory());
      await _sessions(host, min: 2);
      final handle = await host.open('w37:p14');

      await handle.sendPrompt('继续 修复');
      final prompt = fake.argv.firstWhere(
        (argv) => argv.length > 1 && argv[0] == 'agent' && argv[1] == 'prompt',
      );
      expect(prompt[2], 'pi-ui');
      expect(prompt[3], '继续 修复');

      await expectLater(
        handle.reply(const HarnessReply(requestId: 'r1', choice: 'allow')),
        throwsA(isA<UnsupportedError>()),
      );
      await handle.detach();
      await host.dispose();
    },
  );

  testT('stop closes the pane after an explicit call', () async {
    final fake = _FakeHerdrCli();
    final host = _host(fake, pty: _FakePtyFactory());
    await _sessions(host, min: 2);
    final handle = await host.open('w37:p14');
    await handle.stop();
    expect(
      fake.argv.where((argv) => argv.join(' ') == 'pane close w37:p14'),
      hasLength(1),
    );
    await host.dispose();
  });

  testT('launch creates a workspace and starts the requested agent', () async {
    final fake = _FakeHerdrCli();
    final host = _host(fake, pty: _FakePtyFactory());
    await _sessions(host, min: 2);

    final handle = await host.launch(
      const HarnessLaunchRequest(
        providerId: 'claude',
        cwd: r'D:\work\new-project',
        title: '新项目',
      ),
    );
    expect(handle.info.id, 'w9:p1');
    expect(handle.info.providerId, 'claude');

    final create = fake.argv.firstWhere(
      (argv) => argv.join(' ').startsWith('workspace create'),
    );
    expect(
      create,
      containsAllInOrder(<String>['workspace', 'create', '--cwd']),
    );
    expect(create, contains('--no-focus'));
    final start = fake.argv.firstWhere(
      (argv) => argv.join(' ').startsWith('agent start'),
    );
    expect(start, containsAllInOrder(<String>['--kind', 'claude']));
    expect(start, containsAllInOrder(<String>['--pane', 'w9:p1']));
    await host.dispose();
  });

  testT('a plain shell is refused on the herdr host', () async {
    final fake = _FakeHerdrCli();
    final host = _host(fake);
    await _sessions(host, min: 2);
    await expectLater(
      host.launch(
        const HarnessLaunchRequest(providerId: 'shell', cwd: r'D:\work'),
      ),
      throwsA(isA<HerdrException>()),
    );
    expect(
      fake.argv.any((argv) => argv.join(' ').startsWith('workspace create')),
      isFalse,
    );
    await host.dispose();
  });

  testT('a failing PTY falls back to the snapshot terminal', () async {
    final fake = _FakeHerdrCli();
    final host = _host(fake, pty: _FailingPtyFactory());
    await _sessions(host, min: 2);
    final handle = await host.open('w37:p14');
    expect(handle.terminal, isNotNull);
    for (var attempt = 0; attempt < 100; attempt++) {
      if (fake.argv.any((argv) => argv.join(' ').startsWith('pane read'))) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(
      fake.argv.any((argv) => argv.join(' ').startsWith('pane read')),
      isTrue,
      reason: 'the snapshot fallback reads the pane text',
    );
    await handle.detach();
    await host.dispose();
  });

  testT('the snapshot fallback reads pane text with ANSI colors', () async {
    final fake = _FakeHerdrCli();
    final host = _host(fake, pty: _FailingPtyFactory());
    await _sessions(host, min: 2);
    final handle = await host.open('w37:p14');
    expect(handle.terminal, isNotNull);
    for (var attempt = 0; attempt < 100; attempt++) {
      if (fake.argv.any((argv) => argv.join(' ').startsWith('pane read'))) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final reads = fake.argv
        .where((argv) => argv.join(' ').startsWith('pane read'))
        .toList();
    expect(reads, isNotEmpty);
    expect(
      reads.every((argv) => argv.contains('--ansi')),
      isTrue,
      reason: 'AGY/CLI color highlighting needs raw ANSI screen text',
    );
    await handle.detach();
    await host.dispose();
  });

  testT('a broken executable is reported as unsupported, not online', () async {
    final host = HerdrHost(
      locator: ({String? explicitPath}) async => 'C:/broken/herdr.exe',
      runner: _MissingRunner(),
    );
    addTearDown(host.dispose);
    host.watchSessions().listen((_) {});
    for (var attempt = 0; attempt < 100; attempt++) {
      if (host.state.value == HarnessHostState.unsupported) break;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(host.state.value, HarnessHostState.unsupported);
    expect(host.installHint, isNotNull);
    await host.dispose();
  });

  testT(
    'an explicit path that cannot run is not called "not installed"',
    () async {
      final host = HerdrHost(
        executablePath: 'D:/tools/herdr.exe',
        locator: ({String? explicitPath}) async => null,
      );
      addTearDown(host.dispose);
      await host.providers();
      expect(host.state.value, HarnessHostState.unsupported);
      expect(host.installHint!.title, 'Herdr 路径无效');
      expect(host.installHint!.resolvedPath, 'D:/tools/herdr.exe');
      await host.dispose();
    },
  );

  testT('a stopped pane reopens with a live terminal', () async {
    final fake = _FakeHerdrCli();
    final host = _host(fake);
    await _sessions(host, min: 2);

    final handle = await host.open('w37:p14');
    await handle.stop();
    expect(
      fake.argv.where((argv) => argv.join(' ') == 'pane close w37:p14'),
      hasLength(1),
    );

    // The pane is still in the agent list while the desktop catches up; the
    // second open must not return the closed handle.
    final again = await host.open('w37:p14');
    expect(identical(again, handle), isFalse);
    expect(again.terminal, isNotNull);

    await again.detach();
    await host.dispose();
  });

  testT('a kind herdr knows but we do not is not hidden', () async {
    final host = _host(_FakeHerdrCli());
    final providers = await host.providers();
    final byId = <String, HarnessProviderInfo>{
      for (final provider in providers) provider.id: provider,
    };
    // The table has no executable name for these, so a PATH probe would be a
    // guess; `agent start --kind` is what actually decides.
    for (final kind in const <String>[
      'agy',
      'maki',
      'muse',
      'hermes',
      'kilo',
      'qodercli',
      'letta',
      'mastracode',
      'kiro',
    ]) {
      expect(byId[kind]?.available, isTrue, reason: kind);
    }
    await host.dispose();
  });

  testT('an unexpected refresh error does not stop the loop', () async {
    final host = _host(_FlakyHerdrCli());
    // The first `agent list` throws a plain StateError; the list still arrives.
    final list = await _sessions(host, min: 2);
    expect(list, hasLength(2));
    await host.dispose();
  });

  group('exact local transcript views', () {
    testT(
      'default opener reads the exact Pi file with independent leases',
      () async {
        final root = await Directory.systemTemp.createTemp('herdr-exact-');
        addTearDown(() => root.delete(recursive: true));
        final file = File('${root.path}/selected.jsonl');
        await file.writeAsString(
          _piRecord('user-1', null, 'user', 'selected question') +
              _piRecord(
                'assistant-1',
                'user-1',
                'assistant',
                'selected answer',
              ),
        );
        final decoy = File('${root.path}/newest-same-title.jsonl');
        await decoy.writeAsString(
          _piRecord('decoy', null, 'assistant', 'wrong conversation'),
        );
        await decoy.setLastModified(DateTime.utc(2032, 1, 2));
        final source = _piSource(file.path);
        final fake = _BoundHerdrCli(source);
        final pty = _FakePtyFactory();
        final host = _host(fake, pty: pty);

        final first = await host.openView('w37:p14');
        final second = await host.openView('w37:p14');
        expect(identical(first, second), isFalse);
        expect(first.info.source, source);
        expect(
          first.info.capabilities,
          containsAll(<HarnessCapability>[
            HarnessCapability.transcript,
            HarnessCapability.terminal,
            HarnessCapability.prompt,
            HarnessCapability.stop,
          ]),
        );
        expect(first.terminal, isNotNull);
        expect(first.transcript, isNotNull);
        expect(
          pty.starts,
          isEmpty,
          reason: 'Independent views never steal attach',
        );
        final bound = first as HarnessBoundSessionHandle;
        expect(bound.sessionIdentity.sourceKind, 'path');
        expect(bound.sessionIdentity.sourceRef, file.path);
        final paged = first as HarnessPagedTranscriptHandle;
        final recent = await paged.readTranscriptPage(limit: 1);
        expect(recent.events.map((event) => event.text), ['selected answer']);
        expect(recent.hasEarlier, isTrue);
        expect(recent.beforeCursor, isNotNull);
        final earlier = await paged.loadEarlier();
        expect(earlier.events.map((event) => event.text), [
          'selected question',
        ]);

        await first.detach();
        final stillOwned = await (second as HarnessPagedTranscriptHandle)
            .readTranscriptPage(limit: 1);
        expect(stillOwned.events.map((event) => event.text), [
          'selected answer',
        ]);
        expect(second.terminal, isNotNull);
        await second.detach();
        expect(await file.exists(), isTrue);
        expect(
          fake.argv.where((argv) => argv.take(2).join(' ') == 'pane close'),
          isEmpty,
        );
      },
    );

    testT(
      'injected opener retains the opaque tuple and delegates recorded events',
      () async {
        final source = _piSource(r'D:\exact logs\recorded.jsonl');
        final fake = _BoundHerdrCli(source);
        late _RecordingTranscriptLease lease;
        HarnessSessionSource? openedSource;
        HarnessSessionInfo? openedInfo;
        final host = _host(
          fake,
          transcriptOpener: ({required source, required info}) async {
            openedSource = source;
            openedInfo = info;
            return lease = _RecordingTranscriptLease(
              info: info,
              source: source,
            );
          },
        );

        final handle = await host.openView('w37:p14');
        expect(openedSource, source);
        expect(openedInfo!.source, source);
        expect(openedInfo!.id, 'w37:p14');
        expect(openedInfo!.hostId, 'herdr');
        expect(handle.info.source, source);
        expect(
          handle.info.capabilities,
          contains(HarnessCapability.transcript),
        );
        expect(
          fake.paneReads,
          2,
          reason: 'Revalidate after opening the reader',
        );
        final bound = handle as HarnessBoundSessionHandle;
        expect(bound.sessionIdentity.sourceRef, source.value);
        expect(bound.sessionIdentity.sourceKind, source.kind);
        final paged = handle as HarnessPagedTranscriptHandle;
        final page = await paged.readTranscriptPage(
          limit: 7,
          beforeCursor: 'older-token',
        );
        expect(lease.pageReads, [(7, 'older-token')]);
        expect(page.events.single, same(_recordedApproval));
        expect(page.events.single.requestId, 'original-request');
        expect(page.events.single.options, ['allow-once', 'deny']);
        expect(paged.hasEarlier, isTrue);
        expect(paged.beforeCursor, 'reader-cursor');
        await paged.loadEarlier();
        expect(lease.earlierReads, 1);
        final live = handle.transcript!.first;
        lease.emit(_recordedApproval);
        expect(await live, same(_recordedApproval));
        (handle as HarnessSessionActivityHandle).setViewActive(false);
        expect(lease.activity, [false]);

        await handle.sendPrompt('continue exact pane');
        final prompt = fake.argv.singleWhere(
          (argv) => argv.take(2).join(' ') == 'agent prompt',
        );
        expect(prompt.take(4), [
          'agent',
          'prompt',
          'w37:p14',
          'continue exact pane',
        ]);
        await expectLater(
          handle.reply(
            const HarnessReply(
              requestId: 'original-request',
              choice: 'allow-once',
            ),
          ),
          throwsA(isA<UnsupportedError>()),
        );
        await handle.detach();
        expect(lease.detachCalls, 1);
        expect(lease.stopCalls, 0);
      },
    );

    testT(
      'Codex injected opener keeps its recorded ID rather than a resolved path',
      () async {
        const source = HarnessSessionSource(
          agent: 'codex',
          kind: 'id',
          source: 'herdr:codex',
          value: '11111111-2222-4333-8444-555555555555',
        );
        final fake = _BoundHerdrCli(source);
        fake.pane['agent'] = 'codex';
        late _RecordingTranscriptLease lease;
        final host = _host(
          fake,
          transcriptOpener: ({required source, required info}) async {
            expect(source.agent, 'codex');
            expect(source.kind, 'id');
            expect(source.source, 'herdr:codex');
            expect(source.value, '11111111-2222-4333-8444-555555555555');
            return lease = _RecordingTranscriptLease(
              info: info,
              source: source,
            );
          },
        );
        final handle = await host.openView('w37:p14');
        expect(handle.info.source, source);
        expect(handle.info.providerId, 'codex');
        final identity = (handle as HarnessBoundSessionHandle).sessionIdentity;
        expect(identity.sourceKind, 'id');
        expect(identity.sourceRef, source.value);
        await handle.detach();
        expect(lease.detachCalls, 1);
      },
    );

    final rejected = <String, HarnessSessionSource?>{
      'missing tuple': null,
      'incomplete tuple': const HarnessSessionSource(
        agent: 'pi',
        kind: '',
        source: 'herdr:pi',
        value: '/exact/log.jsonl',
      ),
      'different agent': const HarnessSessionSource(
        agent: 'codex',
        kind: 'id',
        source: 'herdr:codex',
        value: 'recorded-id',
      ),
    };
    for (final entry in rejected.entries) {
      testT('${entry.key} never reaches the exact opener', () async {
        final fake = _BoundHerdrCli(entry.value);
        var opens = 0;
        final host = _host(
          fake,
          transcriptOpener: ({required source, required info}) async {
            opens++;
            throw StateError('Invalid binding reached the opener');
          },
        );
        final handle = await host.openView('w37:p14');
        expect(opens, 0);
        expect(handle.transcript, isNull);
        expect(
          handle.info.capabilities,
          isNot(contains(HarnessCapability.transcript)),
        );
        expect(handle.terminal, isNotNull);
        await handle.detach();
      });
    }

    testT(
      'unsupported complete source retains terminal without fabricated events',
      () async {
        const source = HarnessSessionSource(
          agent: 'pi',
          kind: 'future-kind',
          source: 'future-source',
          value: 'opaque',
        );
        final fake = _BoundHerdrCli(source);
        var opens = 0;
        final host = _host(
          fake,
          transcriptOpener: ({required source, required info}) async {
            opens++;
            expect(source, info.source);
            return null;
          },
        );
        final handle = await host.openView('w37:p14');
        expect(opens, 1);
        expect(handle.info.source, source);
        expect(handle.transcript, isNull);
        expect(
          handle.info.capabilities,
          isNot(contains(HarnessCapability.transcript)),
        );
        expect(handle.terminal, isNotNull);
        await handle.detach();
      },
    );

    testT('default opener propagates a supported missing-file error', () async {
      final root = await Directory.systemTemp.createTemp('herdr-missing-');
      addTearDown(() => root.delete(recursive: true));
      final source = _piSource('${root.path}/missing.jsonl');
      final fake = _BoundHerdrCli(source);
      final host = _host(fake);
      await expectLater(
        host.openView('w37:p14'),
        throwsA(isA<FileSystemException>()),
      );
      expect(fake.paneReads, 1);
      expect(
        fake.argv.where((argv) => argv.take(2).join(' ') == 'pane read'),
        isEmpty,
      );
    });

    testT(
      'injected supported read errors propagate without terminal fallback',
      () async {
        final source = _piSource('/exact/denied.jsonl');
        final failure = FileSystemException(
          'Exact source is unreadable',
          source.value,
        );
        final fake = _BoundHerdrCli(source);
        var opens = 0;
        final host = _host(
          fake,
          transcriptOpener: ({required source, required info}) async {
            opens++;
            throw failure;
          },
        );
        await expectLater(host.openView('w37:p14'), throwsA(same(failure)));
        expect(opens, 1, reason: 'Never retry an opener with a guessed source');
        expect(fake.paneReads, 1);
      },
    );

    testT(
      'binding changed during open releases its reader and preserves the error',
      () async {
        final source = _piSource('/exact/original.jsonl');
        final fake = _BoundHerdrCli(source);
        late _RecordingTranscriptLease lease;
        final host = _host(
          fake,
          transcriptOpener: ({required source, required info}) async {
            lease = _RecordingTranscriptLease(
              info: info,
              source: source,
              detachError: StateError('cleanup failure'),
            );
            fake.pane['agent_session'] = _sourceJson(
              _piSource('/exact/replacement.jsonl'),
            );
            return lease;
          },
        );
        await expectLater(
          host.openView('w37:p14'),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              contains('pane session changed'),
            ),
          ),
        );
        expect(lease.detachCalls, 1);
        expect(lease.stopCalls, 0);
        await host.dispose();
        expect(lease.detachCalls, 1);
        expect(
          fake.argv.where((argv) => argv.take(2).join(' ') == 'pane close'),
          isEmpty,
        );
      },
    );

    testT(
      'fresh binding validation rejects prompt and stop for a replacement',
      () async {
        final source = _piSource('/exact/original.jsonl');
        final fake = _BoundHerdrCli(source);
        late _RecordingTranscriptLease lease;
        final host = _host(
          fake,
          transcriptOpener: ({required source, required info}) async =>
              lease = _RecordingTranscriptLease(info: info, source: source),
        );
        final handle = await host.openView('w37:p14');
        fake.pane['terminal_id'] = 'terminal-replacement';
        await expectLater(
          handle.sendPrompt('must not send'),
          throwsA(isA<StateError>()),
        );
        await expectLater(handle.stop(), throwsA(isA<StateError>()));
        expect(fake.paneReads, 4);
        expect(
          fake.argv.where((argv) => argv.take(2).join(' ') == 'agent prompt'),
          isEmpty,
        );
        expect(
          fake.argv.where((argv) => argv.take(2).join(' ') == 'pane close'),
          isEmpty,
        );
        await handle.detach();
        expect(lease.detachCalls, 1);
      },
    );

    testT(
      'detaching one view preserves the other view and host cleanup is independent',
      () async {
        final source = _piSource('/exact/shared.jsonl');
        final fake = _BoundHerdrCli(source);
        final leases = <_RecordingTranscriptLease>[];
        final host = _host(
          fake,
          transcriptOpener: ({required source, required info}) async {
            final lease = _RecordingTranscriptLease(info: info, source: source);
            leases.add(lease);
            return lease;
          },
        );
        final first = await host.openView('w37:p14');
        final second = await host.openView('w37:p14');
        expect(leases, hasLength(2));
        expect(
          (first as HarnessBoundSessionHandle).sessionIdentity.key,
          (second as HarnessBoundSessionHandle).sessionIdentity.key,
        );
        await first.detach();
        expect(leases[0].detachCalls, 1);
        expect(leases[1].detachCalls, 0);
        final page = await (second as HarnessPagedTranscriptHandle)
            .readTranscriptPage();
        expect(page.events.single, same(_recordedApproval));
        (second as HarnessSessionActivityHandle).setViewActive(false);
        expect(leases[0].activity, isEmpty);
        expect(leases[1].activity, [false]);
        expect(second.terminal, isNotNull);
        await host.dispose();
        expect(leases.map((lease) => lease.detachCalls), [1, 1]);
        expect(leases.map((lease) => lease.stopCalls), [0, 0]);
        expect(
          fake.argv.where((argv) => argv.take(2).join(' ') == 'pane close'),
          isEmpty,
        );
      },
    );

    testT(
      'host disposal during exact open releases only the newly opened lease',
      () async {
        final source = _piSource('/exact/pending.jsonl');
        final fake = _BoundHerdrCli(source);
        final started = Completer<void>();
        final pending = Completer<LocalTranscriptSessionHandle?>();
        late _RecordingTranscriptLease lease;
        final host = _host(
          fake,
          transcriptOpener: ({required source, required info}) {
            lease = _RecordingTranscriptLease(info: info, source: source);
            started.complete();
            return pending.future;
          },
        );
        final opening = host.openView('w37:p14');
        final rejected = expectLater(opening, throwsA(isA<StateError>()));
        await started.future;
        await host.dispose();
        pending.complete(lease);
        await rejected;
        expect(lease.detachCalls, 1);
        expect(lease.stopCalls, 0);
        expect(fake.paneReads, 1);
        expect(
          fake.argv.where((argv) => argv.take(2).join(' ') == 'pane close'),
          isEmpty,
        );
      },
    );

    testT(
      'a failing reader release cannot prevent other owned views from detaching',
      () async {
        final source = _piSource('/exact/shared.jsonl');
        final fake = _BoundHerdrCli(source);
        final failure = StateError('first reader release failed');
        final leases = <_RecordingTranscriptLease>[];
        var factoryDisposals = 0;
        final host = HerdrHost(
          cli: fake.cli(),
          transcriptOpener: ({required source, required info}) async {
            final lease = _RecordingTranscriptLease(
              info: info,
              source: source,
              detachError: leases.isEmpty ? failure : null,
            );
            leases.add(lease);
            return lease;
          },
          disposePtyFactory: () async {
            factoryDisposals++;
          },
        );
        addTearDown(host.dispose);
        final first = await host.openView('w37:p14');
        final second = await host.openView('w37:p14');
        await expectLater(host.dispose(), throwsA(same(failure)));
        expect(leases.map((lease) => lease.detachCalls), [1, 1]);
        expect(first.terminal, isNull);
        expect(second.terminal, isNull);
        expect(factoryDisposals, 1);
        expect(leases.map((lease) => lease.stopCalls), [0, 0]);
        expect(
          fake.argv.where((argv) => argv.take(2).join(' ') == 'pane close'),
          isEmpty,
        );
        await host.dispose();
        expect(factoryDisposals, 1);
      },
    );

    testT(
      'a terminal close failure still releases the transcript and owner callback',
      () async {
        final source = _piSource('/exact/shared.jsonl');
        final fake = _BoundHerdrCli(source);
        final agent = await fake.cli().pane('w37:p14');
        final lease = _RecordingTranscriptLease(
          info: agent.toSessionInfo(hostId: 'herdr'),
          source: source,
        );
        final failure = StateError('terminal release failed');
        final terminal = _FailingCloseTerminal(failure);
        var detached = 0;
        final handle = HerdrSessionHandle(
          cli: fake.cli(),
          agent: agent,
          terminal: terminal,
          transcriptHandle: lease,
          onChanged: () async {},
          onDetached: (_) async {
            detached++;
          },
        );
        addTearDown(handle.dispose);
        await expectLater(handle.detach(), throwsA(same(failure)));
        expect(terminal.closeCalls, 1);
        expect(lease.detachCalls, 1);
        expect(detached, 1);
        await handle.dispose();
        expect(lease.detachCalls, 1);
      },
    );
  });

  testT('dispose releases the injected pty factory', () async {
    // 工厂握着 PTY 启动器与进程订阅：主机不释放它，每关一个编辑页就漏一套。
    final fake = _FakeHerdrCli();
    var disposed = 0;
    final host = HerdrHost(
      cli: fake.cli(),
      ptyFactory: _FakePtyFactory(),
      disposePtyFactory: () async => disposed++,
      locator: ({String? explicitPath}) async => 'herdr',
      idleRefresh: const Duration(milliseconds: 20),
      waitBudget: const Duration(milliseconds: 150),
    );
    addTearDown(host.dispose);
    await _sessions(host);

    await host.dispose();

    expect(disposed, 1);
  });

  testT('dispose survives a factory that throws on release', () async {
    final fake = _FakeHerdrCli();
    final host = HerdrHost(
      cli: fake.cli(),
      disposePtyFactory: () async => throw StateError('boom'),
      locator: ({String? explicitPath}) async => 'herdr',
    );
    addTearDown(host.dispose);
    await host.providers();

    // 工厂释放失败不能把主机的其它收尾（会话流、状态）挡住。
    await host.dispose();
  });
}

/// Keeps real invocation preparation but serves canned CLI command responses.
class _FixtureRunner extends HerdrCliRunner {
  _FixtureRunner(
    this.fake, {
    Future<Map<String, String>> Function()? readEnvironment,
    Future<String?> Function()? readOverride,
    HerdrPathProbe? isExecutable,
  }) : super(
         readOverride: readOverride ?? (() async => null),
         readEnvironment: readEnvironment ?? (() async => <String, String>{}),
         isExecutable: isExecutable ?? ((_) => false),
         listDirectory: (_) => <String>[],
         isWindows: false,
         isMacOS: false,
       );

  final _FakeHerdrCli fake;
  Future<void> Function(List<String> argv)? beforeCall;

  @override
  Future<HerdrProcessResult> call(
    List<String> argv, {
    String? workingDirectory,
    required Duration timeout,
  }) async {
    await beforeCall?.call(argv);
    return fake.run(
      argv.sublist(1),
      workingDirectory: workingDirectory,
      timeout: timeout,
    );
  }
}

/// A runner whose binary cannot be started; the host must report `unsupported`.
class _MissingRunner extends HerdrCliRunner {
  @override
  Future<HerdrProcessResult> call(
    List<String> argv, {
    String? workingDirectory,
    required Duration timeout,
  }) async => const HerdrProcessResult(exitCode: -1, spawnError: 'ENOENT');

  @override
  Future<void> dispose() async {}
}
