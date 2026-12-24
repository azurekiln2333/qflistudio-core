// Agents 界面的 widget 测试：主机切换、会话分组与状态标签、结束会话前的
// 确认、关闭视图只 detach、手机端按键栏。
//
// 本地不执行测试（brief 规定），这些用例交给云端 CI。
//
// 全文件不用 `pumpAndSettle()`：界面里有不确定进度的转圈（会话状态
// 「运行中」、会话打开中、输入卡片发送中），它们一直请求下一帧，
// `pumpAndSettle()` 永远等不到静止，只能耗满 10 分钟超时才报错。统一用
// [_settle] 推进固定帧数，足够走完对话框这类有限动画。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_session_identity.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_result.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_spec.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/harness/local/harness_provider.dart';
import 'package:qfli_studio_core/harness/local/local_harness_host.dart';
import 'package:qfli_studio_core/harness/local/provider_registry.dart';
import 'package:qfli_studio_core/harness/ui/hub_agents_surface.dart';
import 'package:qfli_studio_core/harness/ui/hub_chat_view.dart';
import 'package:qfli_studio_core/harness/ui/hub_host_switcher.dart';
import 'package:qfli_studio_core/harness/ui/hub_session_list.dart';
import 'package:qfli_studio_core/harness/ui/hub_session_view.dart';
import 'package:qfli_studio_core/harness/ui/hub_terminal_key_bar.dart';
import 'package:qfli_studio_core/harness/ui/hub_terminal_view.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:xterm/xterm.dart';

import '../support/fake_harness_host.dart';
import 'local/support/fake_pty.dart';
import 'protocol/protocol_adapter_fakes.dart';

Widget _wrap(Widget child, {Locale? locale}) => MaterialApp(
  theme: ThemeData(useMaterial3: true),
  locale: locale,
  supportedLocales: locale == null
      ? const [Locale('en', 'US')]
      : StudioLocalizations.supportedLocales,
  localizationsDelegates: locale == null
      ? const []
      : const [
          StudioLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
  home: Scaffold(body: child),
);

class _SessionListHost extends FakeHarnessHost {
  _SessionListHost()
    : super(id: 'session-list', label: 'Host', kind: HarnessHostKind.local);

  final updates = StreamController<List<HarnessSessionInfo>>.broadcast();
  int subscriptions = 0;

  @override
  Stream<List<HarnessSessionInfo>> watchSessions() {
    subscriptions++;
    return updates.stream;
  }

  @override
  Future<void> dispose() async {
    await updates.close();
    await super.dispose();
  }
}

class _BoundStopHandle extends FakeSessionHandle
    implements HarnessBoundSessionHandle {
  _BoundStopHandle({required super.info, required this.sessionIdentity});

  @override
  final AgentSessionIdentity sessionIdentity;

  @override
  Future<void> stop() async {
    stopCount++;
    status.value = HarnessSessionStatus.idle;
  }
}

const _controlsThreadId = 'saved:thread/1';
const _controlsTurnId = 'saved:turn/1';

class _CodexControlsResolver extends AdapterFakeResolver {
  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) async => CliToolInvocation(
    id: tool.id,
    executable: '/fresh/${tool.id.id}',
    arguments: List<String>.unmodifiable(arguments),
    workingDirectory: workingDirectory,
    environment: const <String, String>{'PATH': '/fresh'},
    runInShell: false,
    support: CliInvocationSupport.supported,
  );
}

class _CodexControlsFixture {
  _CodexControlsFixture() {
    factory = AdapterFakeFactory((_) {
      final transport = AdapterFakeTransport();
      transport.onRequest = (method, params) {
        final thread = <String, Object?>{
          'id': _controlsThreadId,
          'cwd': Directory.current.path,
          'name': 'Saved Codex thread',
        };
        return switch (method) {
          'initialize' => <String, Object?>{'userAgent': 'codex/0.173.0'},
          'thread/list' => <String, Object?>{
            'data': <Object?>[thread],
          },
          'thread/read' ||
          'thread/resume' => <String, Object?>{'thread': thread},
          'thread/items/list' => <String, Object?>{'data': <Object?>[]},
          'turn/start' => <String, Object?>{
            'turn': <String, Object?>{
              'id': _controlsTurnId,
              'status': 'inProgress',
            },
          },
          'turn/interrupt' => <String, Object?>{},
          _ => throw StateError('Unexpected Codex control method $method'),
        };
      };
      return transport;
    });
    host = LocalHarnessHost(
      registry: ProviderRegistry(
        configPathResolver: () async => '/fake/providers.json',
        configReader: (_) async => jsonEncode(<String, Object?>{
          'providers': <Object?>[
            for (final spec in kBuiltInHarnessProviders)
              <String, Object?>{
                'id': spec.id,
                'executable': spec.id,
                'enabled': spec.id == 'codex',
              },
          ],
        }),
      ),
      launcher: FakePtyLauncher(allocatesTerminal: false),
      supported: true,
      protocolResolver: _CodexControlsResolver()..version = 'codex 0.173.0',
      protocolOverridePath: (_) => '/fresh/codex',
      protocolTransportFactory: factory,
      protocolWorkingDirectory: Directory.current.path,
    );
  }

  late final LocalHarnessHost host;
  late final AdapterFakeFactory factory;

  Future<HarnessSessionInfo> loadSession(WidgetTester tester) async {
    await awaitOperation(
      tester,
      () => host.refreshLogSessions(),
      description: 'refresh Codex sessions',
    );
    // Read the snapshot through an explicit subscription instead of `.first`.
    // Subscribing and taking the value inside the bounded operation keeps the
    // snapshot on the zone the host publishes from. The cancel future settles
    // on a later host turn, so start it without awaiting it inside the
    // operation; awaiting would hold the operation open past its turn budget.
    final snapshot = await awaitOperation(tester, () async {
      final first = Completer<List<HarnessSessionInfo>>();
      final subscription = host.watchSessions().listen(
        (sessions) {
          if (!first.isCompleted) first.complete(sessions);
        },
        onError: (Object error, StackTrace stack) {
          if (!first.isCompleted) first.completeError(error, stack);
        },
      );
      try {
        return await first.future;
      } finally {
        // `watchSessions` hands back a `Stream.multi`, and its `cancel()`
        // takes its own zone turn to forward to the host subscription.
        // Awaiting it inside the operation would keep `completed` false
        // until that turn runs; the host only needs the value we already
        // hold, so start the cancel and let it settle on its own.
        unawaited(subscription.cancel());
      }
    }, description: 'read the initial Codex session snapshot');
    return snapshot.single;
  }

  /// Runs one host or protocol operation to completion without parking a zone.
  ///
  /// The work belongs to the widget zone: a widget's `initState` open, a host
  /// refresh, lease release and stream cancellation. Awaiting it inside
  /// `tester.runAsync` parks that same zone, so its microtasks never run while
  /// the real zone waits for them: the await never returns, the case burns its
  /// ten-minute limit, and the next case starts with the binding still inside a
  /// test (`!inTest`). Alternate one pumped frame and one real-zone turn so
  /// both sides keep advancing, and fail with the caller's description.
  Future<T> awaitOperation<T>(
    WidgetTester tester,
    Future<T> Function() operation, {
    required String description,
  }) async {
    Object? outcome;
    Object? failure;
    StackTrace? failureStack;
    var completed = false;
    Future<void> settle() async {
      try {
        outcome = await operation();
      } on Object catch (error, stack) {
        failure = error;
        failureStack = stack;
      } finally {
        completed = true;
      }
    }

    unawaited(settle());
    for (var turn = 0; turn < 20 && !completed; turn++) {
      await tester.pump(const Duration(milliseconds: 10));
      if (completed) break;
      await tester.runAsync(() async {
        await Future<void>.delayed(Duration.zero);
      });
    }
    if (!completed) {
      throw StateError('Did not $description after 20 scheduler turns.');
    }
    if (failure != null) {
      Error.throwWithStackTrace(failure!, failureStack ?? StackTrace.current);
    }
    return outcome as T;
  }

  /// Waits for a protocol view opened by a widget's initState.
  ///
  /// The open belongs to the widget zone, so it must never be awaited inside
  /// `runAsync`. Alternate one frame and one real-zone turn instead.
  Future<void> awaitRuntime(WidgetTester tester) async {
    for (var turn = 0; turn < 20; turn++) {
      if (factory.transports.any(
        (transport) =>
            transport.calls.any((call) => call.method == 'thread/resume'),
      )) {
        return;
      }
      await tester.pump(const Duration(milliseconds: 10));
      await tester.runAsync(() async {
        await Future<void>.delayed(Duration.zero);
      });
    }
    throw StateError('Codex protocol view did not finish opening.');
  }

  AdapterFakeTransport get runtime => factory.transports.singleWhere(
    (transport) =>
        transport.calls.any((call) => call.method == 'thread/resume'),
  );
  List<Map> get responses => runtime.sent
      .whereType<Map>()
      .where((frame) => frame.containsKey('result'))
      .toList(growable: false);

  void completeTurn(String status) => runtime.emit(<String, Object?>{
    'method': 'turn/completed',
    'params': <String, Object?>{
      'threadId': _controlsThreadId,
      'turn': <String, Object?>{'id': _controlsTurnId, 'status': status},
    },
  });

  void approval(Object id, {required bool fileChange}) =>
      runtime.emit(<String, Object?>{
        'id': id,
        'method': fileChange
            ? 'item/fileChange/requestApproval'
            : 'item/commandExecution/requestApproval',
        'params': <String, Object?>{
          'kind': 'command',
          'threadId': _controlsThreadId,
          'turnId': _controlsTurnId,
          'itemId': fileChange ? 'file' : 'command',
          'startedAtMs': 100,
          if (fileChange) 'reason': 'Write file',
          if (!fileChange) 'command': 'git status',
        },
      });

  void resolve(Object id) => runtime.emit(<String, Object?>{
    'method': 'serverRequest/resolved',
    'params': <String, Object?>{'threadId': _controlsThreadId, 'requestId': id},
  });
}

/// 推进固定帧数，代替会一直转圈的 `pumpAndSettle()`。
///
/// 600 毫秒足以走完对话框、指示器切换这类有限动画；再多的等待要靠
/// `expect` 断言界面状态，而不是等动画静止。
Future<void> _settle(WidgetTester tester) async {
  for (var frame = 0; frame < 10; frame++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() condition, {
  required String description,
}) async {
  for (var turn = 0; turn < 20; turn++) {
    if (condition()) return;
    await tester.pump(const Duration(milliseconds: 10));
    await tester.runAsync(() async {
      await Future<void>.delayed(Duration.zero);
    });
  }
  throw StateError('Did not $description after 20 scheduler turns.');
}

void main() {
  late FakeHarnessHost local;
  late FakeHarnessHost remote;

  setUp(() {
    local = FakeHarnessHost(
      id: 'local',
      label: '本机',
      kind: HarnessHostKind.local,
      initialSessions: [
        fakeSession(
          hostId: 'local',
          id: 'l1',
          providerId: 'claude',
          title: 'Claude 会话',
          status: HarnessSessionStatus.working,
          cwd: 'D:/proj/alpha',
          updatedAt: DateTime(2026, 11, 22, 10),
        ),
        fakeSession(
          hostId: 'local',
          id: 'l2',
          providerId: 'codex',
          title: 'Codex 会话',
          status: HarnessSessionStatus.blocked,
          cwd: 'D:/proj/beta',
        ),
      ],
      providerList: const [
        HarnessProviderInfo(
          id: 'claude',
          label: 'Claude Code',
          available: true,
        ),
        HarnessProviderInfo(id: 'codex', label: 'Codex', available: true),
      ],
    );
    remote = FakeHarnessHost(
      id: 'remote-pc',
      label: '我的电脑',
      kind: HarnessHostKind.remote,
      initialState: HarnessHostState.offline,
      initialSessions: [
        fakeSession(hostId: 'remote-pc', id: 'r1', title: '远程会话'),
      ],
    );
  });

  tearDown(() async {
    await local.dispose();
    await remote.dispose();
  });

  HarnessHub buildHub({String? initialHostId}) => HarnessHub(
    hosts: [local, remote],
    desktop: true,
    initialHostId: initialHostId,
  );

  /// 等 hub 收到主机的第一份会话列表。
  ///
  /// [HarnessHost.watchSessions] 的首次快照是异步送来的，`buildHub()`
  /// 之后立刻读 `sessionsOf()` 只会拿到空列表，`.first` 会抛
  /// `Bad state: No element`。
  Future<void> awaitSessions(WidgetTester tester) async {
    await tester.pump();
  }

  testWidgets('host switcher lists hosts, shows the online dot and switches', (
    tester,
  ) async {
    final hub = buildHub();
    await tester.pumpWidget(_wrap(HubHostSwitcher(hub: hub)));
    await tester.pump();

    expect(find.text('本机'), findsOneWidget);
    expect(find.text('我的电脑'), findsOneWidget);
    expect(find.byKey(const ValueKey('hub-host-dot-online')), findsOneWidget);
    expect(find.byKey(const ValueKey('hub-host-dot-offline')), findsOneWidget);

    await tester.tap(find.text('我的电脑'));
    await tester.pump();

    expect(hub.currentHostId, 'remote-pc');
    hub.dispose();
  });

  testWidgets('add computer entry calls back', (tester) async {
    final hub = buildHub();
    var tapped = 0;
    await tester.pumpWidget(
      _wrap(HubHostSwitcher(hub: hub, onAddComputer: () => tapped++)),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('hub-add-computer')));
    await tester.pump();

    expect(tapped, 1);
    hub.dispose();
  });

  testWidgets('session list groups by provider and shows status and cwd', (
    tester,
  ) async {
    final hub = buildHub();
    await tester.pumpWidget(
      _wrap(
        SingleChildScrollView(
          child: HubSessionGroups(hub: hub, hostId: 'local'),
        ),
      ),
    );
    await tester.pump();
    await hub.providersOf('local');
    await tester.pump();

    expect(
      find.byKey(const ValueKey('hub-provider-group-claude')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('hub-provider-group-codex')),
      findsOneWidget,
    );
    expect(find.text('Claude Code'), findsOneWidget);
    expect(find.text('D:/proj/alpha'), findsOneWidget);
    expect(find.text('运行中'), findsOneWidget);
    expect(find.text('待确认'), findsOneWidget);
    hub.dispose();
  });

  testWidgets('tapping a session row opens it through the hub', (tester) async {
    final hub = buildHub();
    HarnessSessionInfo? selected;
    await tester.pumpWidget(
      _wrap(
        SingleChildScrollView(
          child: HubSessionGroups(
            hub: hub,
            hostId: 'local',
            onSelect: (session) => selected = session,
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('hub-session-local-l2')));
    await tester.pump();

    expect(selected?.id, 'l2');
    hub.dispose();
  });

  testWidgets('stopping a session asks for confirmation first', (tester) async {
    final hub = buildHub();
    // hub 要活到控件树拆完：在用例体内释放会让还在挂载的视图拿着一台已释放的
    // ChangeNotifier，拆卸阶段一碰就报错。
    addTearDown(hub.dispose);
    await awaitSessions(tester);
    final handle = await hub.openSession(hub.sessionsOf('local').first);
    await tester.pumpWidget(
      _wrap(HubSessionView(hub: hub, session: handle.info)),
    );
    await _settle(tester);

    await tester.tap(find.byKey(const ValueKey('hub-session-stop')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('hub-stop-dialog')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('hub-stop-cancel')));
    await _settle(tester);
    expect((handle as FakeSessionHandle).stopCount, 0);

    await tester.tap(find.byKey(const ValueKey('hub-session-stop')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('hub-stop-confirm')));
    await _settle(tester);

    expect(handle.stopCount, 1);
  });

  testWidgets(
    'an open stop dialog rebuilds after the view is replaced without a deactivated lookup',
    (tester) async {
      final hub = buildHub();
      addTearDown(hub.dispose);
      await awaitSessions(tester);
      final handle = await hub.openSession(hub.sessionsOf('local').first);
      await tester.pumpWidget(
        _wrap(HubSessionView(hub: hub, session: handle.info)),
      );
      await _settle(tester);

      await tester.tap(find.byKey(const ValueKey('hub-session-stop')));
      await _settle(tester);
      expect(find.byKey(const ValueKey('hub-stop-dialog')), findsOneWidget);

      // Replacing the view while the dialog route is still open rebuilds the
      // dialog after the State that opened it was deactivated. Its theme must
      // come from the dialog's own BuildContext, never the deactivated one.
      await tester.pumpWidget(_wrap(const SizedBox()));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('hub-stop-dialog')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hub-stop-cancel')));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('hub-stop-dialog')), findsNothing);
    },
  );

  testWidgets('closing the view detaches and keeps the session running', (
    tester,
  ) async {
    final hub = buildHub();
    addTearDown(hub.dispose);
    await awaitSessions(tester);
    final handle = await hub.openSession(hub.sessionsOf('local').first);
    var closed = 0;
    await tester.pumpWidget(
      _wrap(
        HubSessionView(hub: hub, session: handle.info, onClose: () => closed++),
      ),
    );
    await _settle(tester);

    await tester.tap(find.byKey(const ValueKey('hub-session-close')));
    await _settle(tester);

    expect(closed, 1);
    expect((handle as FakeSessionHandle).detachCount, 1);
    expect(handle.stopCount, 0);
    expect(hub.activeSession, isNull);
  });

  testWidgets('chat tab sends prompts through the handle', (tester) async {
    final hub = buildHub();
    addTearDown(hub.dispose);
    await awaitSessions(tester);
    final handle =
        await hub.openSession(hub.sessionsOf('local').first)
            as FakeSessionHandle;
    handle.status.value = HarnessSessionStatus.idle;
    await tester.pumpWidget(
      _wrap(HubSessionView(hub: hub, session: handle.info)),
    );
    await _settle(tester);

    await tester.enterText(
      find.byKey(const ValueKey('hub-composer-input')),
      '跑一下测试',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('hub-composer-send')));
    await _settle(tester);

    expect(handle.prompts, ['跑一下测试']);
  });

  testWidgets('approval options reply with the request id', (tester) async {
    final hub = buildHub();
    addTearDown(hub.dispose);
    await awaitSessions(tester);
    final handle =
        await hub.openSession(hub.sessionsOf('local').first)
            as FakeSessionHandle;
    await tester.pumpWidget(
      _wrap(HubSessionView(hub: hub, session: handle.info)),
    );
    await _settle(tester);

    handle.addEvent(
      const TranscriptEvent(
        id: 'e1',
        role: TranscriptRole.assistant,
        text: '要执行 rm -rf build 吗？',
        requestId: 'req-1',
        options: ['允许', '拒绝'],
      ),
    );
    await _settle(tester);

    await tester.tap(find.text('允许'));
    await _settle(tester);

    expect(handle.replies.single.requestId, 'req-1');
    expect(handle.replies.single.choice, '允许');
  });

  testWidgets(
    'agents surface keeps the studio pane until an external host is chosen',
    (tester) async {
      final studio = FakeHarnessHost(
        id: 'studio',
        label: '内置 Agent',
        kind: HarnessHostKind.studio,
      );
      final hub = HarnessHub(
        hosts: [studio, local, remote],
        desktop: true,
        initialHostId: 'studio',
      );
      addTearDown(hub.dispose);
      addTearDown(studio.dispose);
      await tester.pumpWidget(
        _wrap(
          HubAgentsSurface(
            hub: hub,
            studioPane: const Center(child: Text('STUDIO-PANE')),
            projectRoot: 'D:/proj/alpha',
          ),
        ),
      );
      await tester.pump();

      expect(find.text('STUDIO-PANE'), findsOneWidget);

      // 切主机要等会话列表和供应商列表都落到 hub 上，单帧不够。
      await tester.tap(find.text('本机'));
      await _settle(tester);

      expect(find.text('STUDIO-PANE'), findsNothing);
      expect(find.text('选择一个会话'), findsOneWidget);

      // 会话列表是面板的兄弟组件（编辑器侧边栏里的 HubSessionList），
      // 不在面板内部；面板只负责详情。这里直接通过 hub 打开，
      // 验证面板自己会从空态切成会话视图。
      await hub.openSession(hub.sessionsOf('local').first);
      await _settle(tester);

      expect(find.text('Claude 会话'), findsOneWidget);
      expect(find.byKey(const ValueKey('hub-tab-0')), findsOneWidget);
    },
  );

  testWidgets('the paired computer is only opened when the user asks for it', (
    tester,
  ) async {
    final studio = FakeHarnessHost(
      id: 'studio',
      label: '内置 Agent',
      kind: HarnessHostKind.studio,
    );
    final paired = FakeHarnessHost(
      id: 'remote-pc2',
      label: '书房的电脑',
      kind: HarnessHostKind.remote,
      initialSessions: [
        fakeSession(hostId: 'remote-pc2', id: 'r9', title: '远程会话'),
      ],
    );
    final hub = HarnessHub(
      hosts: [studio],
      desktop: true,
      initialHostId: 'studio',
      ownsHosts: false,
    );
    final gate = Completer<HarnessHost?>();
    var opened = 0;
    await tester.pumpWidget(
      _wrap(
        HubAgentsSurface(
          hub: hub,
          studioPane: const Center(child: Text('STUDIO-PANE')),
          projectRoot: 'D:/proj/alpha',
          openRemoteHost: () {
            opened++;
            return gate.future;
          },
        ),
      ),
    );
    await tester.pump();

    // 挂载不等于连接：面板在编辑器页里是常挂的，这时不该去开远程。
    expect(opened, 0);
    expect(
      find.byKey(const ValueKey('hub-host-pending-remote')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('hub-host-pending-remote')));
    await tester.pump();

    // 第一次点击：进入连接中，占位芯片不能重复点。
    expect(opened, 1);
    expect(find.byKey(const ValueKey('hub-remote-connecting')), findsOneWidget);

    gate.complete(paired);
    await _settle(tester);

    // 连上之后主机入列、切过去，占位芯片让位给真正的主机芯片。
    expect(hub.currentHostId, 'remote-pc2');
    expect(hub.isListening('remote-pc2'), isTrue);
    expect(find.byKey(const ValueKey('hub-host-remote-pc2')), findsOneWidget);
    expect(find.byKey(const ValueKey('hub-host-pending-remote')), findsNothing);

    hub.dispose();
    await studio.dispose();
    await paired.dispose();
  });

  testWidgets('a failed remote open sends the user to pairing', (tester) async {
    final studio = FakeHarnessHost(
      id: 'studio',
      label: '内置 Agent',
      kind: HarnessHostKind.studio,
    );
    final hub = HarnessHub(
      hosts: [studio],
      desktop: true,
      initialHostId: 'studio',
      ownsHosts: false,
    );
    var pairingTaps = 0;
    await tester.pumpWidget(
      _wrap(
        HubAgentsSurface(
          hub: hub,
          studioPane: const Center(child: Text('STUDIO-PANE')),
          projectRoot: 'D:/proj/alpha',
          openRemoteHost: () async => null,
          onAddComputer: () => pairingTaps++,
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('hub-host-pending-remote')));
    await _settle(tester);

    // 没配对：主机数不变，入口还在，再点时带去配对而不是又空转一次。
    expect(hub.hosts, hasLength(1));
    await tester.tap(find.byKey(const ValueKey('hub-host-pending-remote')));
    await tester.pump();
    expect(pairingTaps, 1);

    hub.dispose();
    await studio.dispose();
  });

  testWidgets('the composer stop button asks for confirmation too', (
    tester,
  ) async {
    final hub = buildHub();
    await awaitSessions(tester);
    final handle =
        await hub.openSession(hub.sessionsOf('local').first)
            as FakeSessionHandle;
    // 卡住这次发送，让输入卡片进入“发送中”，才会出现停止按钮。
    handle.sendGate = Completer<void>();
    handle.status.value = HarnessSessionStatus.idle;
    await tester.pumpWidget(
      _wrap(HubSessionView(hub: hub, session: handle.info)),
    );
    await _settle(tester);

    await tester.enterText(
      find.byKey(const ValueKey('hub-composer-input')),
      '跑一下测试',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('hub-composer-send')));
    await tester.pump();

    // 点停止：先弹确认，会话还没结束。
    await tester.tap(find.byKey(const ValueKey('hub-composer-stop')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('hub-stop-dialog')), findsOneWidget);
    expect(handle.stopCount, 0);

    await tester.tap(find.byKey(const ValueKey('hub-stop-cancel')));
    await _settle(tester);
    expect(handle.stopCount, 0);

    handle.sendGate!.complete();
    await _settle(tester);
    hub.dispose();
  });

  testWidgets(
    'Codex history keeps editable input and exact-turn stop after acknowledgment',
    (tester) async {
      final fixture = _CodexControlsFixture();
      addTearDown(fixture.host.dispose);
      final row = await fixture.loadSession(tester);
      expect(row.providerId, 'codex');
      expect(row.capabilities, contains(HarnessCapability.prompt));
      final hub = HarnessHub(hosts: [fixture.host], desktop: true);
      addTearDown(hub.dispose);
      await tester.pumpWidget(
        _wrap(HubSessionView(hub: hub, session: row, independent: true)),
      );
      await _settle(tester);
      await fixture.awaitRuntime(tester);
      final runtime = fixture.runtime;
      expect(
        runtime.calls
            .where((call) => call.method == 'thread/resume')
            .single
            .params,
        <String, Object?>{'threadId': _controlsThreadId, 'excludeTurns': true},
      );
      final input = find.byKey(const ValueKey('hub-composer-input'));
      expect(tester.widget<TextField>(input).enabled, isTrue);
      await tester.enterText(input, 'continue saved thread');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('hub-composer-send')));
      await _waitFor(
        tester,
        () =>
            runtime.calls.any((call) => call.method == 'turn/start') &&
            find
                .byKey(const ValueKey('hub-composer-stop'))
                .evaluate()
                .isNotEmpty,
        description: 'start the Codex turn',
      );
      expect(tester.widget<TextField>(input).controller!.text, isEmpty);
      await tester.enterText(input, 'draft during active turn');
      await tester.pump();

      // A completed item is not the completion of the acknowledged turn.
      runtime.emit(<String, Object?>{
        'method': 'item/completed',
        'params': <String, Object?>{
          'threadId': _controlsThreadId,
          'turnId': _controlsTurnId,
          'item': <String, Object?>{
            'id': 'answer',
            'type': 'agentMessage',
            'text': 'partial answer',
          },
        },
      });
      await _settle(tester);
      expect(find.byKey(const ValueKey('hub-composer-stop')), findsOneWidget);
      expect(tester.widget<TextField>(input).enabled, isTrue);
      expect(
        tester.widget<TextField>(input).controller!.text,
        'draft during active turn',
      );
      await tester.tap(find.byKey(const ValueKey('hub-composer-stop')));
      await _settle(tester);
      expect(find.byKey(const ValueKey('hub-stop-dialog')), findsOneWidget);
      expect(
        runtime.calls.any((call) => call.method == 'turn/interrupt'),
        isFalse,
      );
      await tester.tap(find.byKey(const ValueKey('hub-stop-cancel')));
      await _settle(tester);

      fixture.completeTurn('completed');
      await _settle(tester);
      expect(find.byKey(const ValueKey('hub-composer-stop')), findsNothing);
      expect(find.byKey(const ValueKey('hub-composer-send')), findsOneWidget);
      expect(
        tester.widget<TextField>(input).controller!.text,
        'draft during active turn',
      );
      await tester.tap(find.byKey(const ValueKey('hub-composer-send')));
      await _waitFor(
        tester,
        () =>
            runtime.calls.where((call) => call.method == 'turn/start').length >=
                2 &&
            find
                .byKey(const ValueKey('hub-composer-stop'))
                .evaluate()
                .isNotEmpty,
        description: 'start the second Codex turn',
      );
      await tester.tap(find.byKey(const ValueKey('hub-composer-stop')));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('hub-stop-confirm')));
      await _waitFor(
        tester,
        () => runtime.calls.any((call) => call.method == 'turn/interrupt'),
        description: 'interrupt the Codex turn',
      );
      final interrupt = runtime.calls.singleWhere(
        (call) => call.method == 'turn/interrupt',
      );
      expect(interrupt.params, <String, Object?>{
        'threadId': _controlsThreadId,
        'turnId': _controlsTurnId,
      });
      await tester.pumpWidget(_wrap(const SizedBox()));
      await _settle(tester);
      await fixture.awaitOperation(tester, () async {
        await hub.shutdown();
        await fixture.host.dispose();
      }, description: 'dispose the Codex hub and fixture host');
    },
  );

  for (final binding in const [
    (
      provider: 'claude',
      kind: 'claude-stream-json',
      source: 'protocol',
      exact: true,
      keep: true,
    ),
    (
      provider: 'claude',
      kind: 'claude-log',
      source: 'protocol',
      exact: true,
      keep: true,
    ),
    (
      provider: 'pi',
      kind: 'pi-session-path',
      source: 'protocol',
      exact: true,
      keep: true,
    ),
    (
      provider: 'pi',
      kind: 'pi-session-id',
      source: 'protocol',
      exact: true,
      keep: true,
    ),
    (
      provider: 'opencode',
      kind: 'acp-v1',
      source: 'protocol',
      exact: true,
      keep: true,
    ),
    (
      provider: 'codex',
      kind: 'pty',
      source: 'protocol',
      exact: true,
      keep: false,
    ),
    (
      provider: 'codex',
      kind: 'codex-app-server',
      source: 'herdr:codex',
      exact: true,
      keep: false,
    ),
    (
      provider: 'codex',
      kind: 'codex-app-server',
      source: 'protocol',
      exact: false,
      keep: false,
    ),
    (
      provider: 'pi',
      kind: 'codex-app-server',
      source: 'protocol',
      exact: true,
      keep: false,
    ),
  ]) {
    testWidgets(
      'stop binding ${binding.provider}/${binding.kind}/${binding.source}/'
      '${binding.exact} preserves=${binding.keep}',
      (tester) async {
        final identity = AgentSessionIdentity(
          hostId: 'bound-host',
          providerId: binding.provider,
          sessionId: 'exact-session',
          sourceKind: binding.kind,
          sourceRef: binding.provider == 'pi' || binding.provider == 'claude'
              ? '/exact/saved-session'
              : null,
        );
        final info = HarnessSessionInfo(
          id: identity.key,
          hostId: identity.hostId,
          providerId: identity.providerId,
          title: 'Bound conversation',
          status: HarnessSessionStatus.working,
          capabilities: const {
            HarnessCapability.transcript,
            HarnessCapability.prompt,
            HarnessCapability.stop,
          },
          sourceRef: identity.sourceRef ?? identity.sessionId,
          source: HarnessSessionSource(
            agent: identity.providerId,
            kind: identity.sourceKind!,
            source: binding.source,
            value: binding.exact ? identity.sessionId : 'different-session',
          ),
        );
        final handle = _BoundStopHandle(info: info, sessionIdentity: identity);
        final host = FakeHarnessHost(
          id: identity.hostId,
          label: 'Bound host',
          kind: HarnessHostKind.local,
          initialSessions: [info],
          openHandler: (_) async => handle,
        );
        final hub = HarnessHub(hosts: [host], desktop: true);
        addTearDown(hub.dispose);
        await hub.openSession(info);
        var closed = 0;
        await tester.pumpWidget(
          _wrap(
            HubSessionView(hub: hub, session: info, onClose: () => closed++),
          ),
        );
        await _settle(tester);
        final input = find.byKey(const ValueKey('hub-composer-input'));
        await tester.enterText(input, 'preserved draft');
        await tester.tap(find.byKey(const ValueKey('hub-session-stop')));
        await _settle(tester);
        expect(
          find.textContaining('对话会保留。'),
          binding.keep ? findsOneWidget : findsNothing,
        );
        await tester.tap(find.byKey(const ValueKey('hub-stop-confirm')));
        await _settle(tester);
        expect(handle.stopCount, 1);
        expect(closed, binding.keep ? 0 : 1);
        expect(handle.detachCount, binding.keep ? 0 : 1);
        if (binding.keep) {
          expect(hub.activeHandle, same(handle));
          expect(
            tester.widget<HubChatView>(find.byType(HubChatView)).handle,
            same(handle),
          );
          expect(
            tester.widget<TextField>(input).controller!.text,
            'preserved draft',
          );
        } else {
          expect(hub.activeHandle, isNull);
        }
        await tester.pumpWidget(_wrap(const SizedBox()));
        await _settle(tester);
      },
    );
  }

  for (final stopKey in <String>['hub-session-stop', 'hub-composer-stop']) {
    testWidgets(
      'Codex $stopKey interrupts without replacing the original view or draft',
      (tester) async {
        final fixture = _CodexControlsFixture();
        addTearDown(fixture.host.dispose);
        final row = await fixture.loadSession(tester);
        final hub = HarnessHub(hosts: [fixture.host], desktop: true);
        addTearDown(hub.dispose);
        var closed = 0;
        await tester.pumpWidget(
          _wrap(
            HubSessionView(
              hub: hub,
              session: row,
              independent: true,
              onClose: () => closed++,
            ),
          ),
        );
        await _settle(tester);
        await fixture.awaitRuntime(tester);
        final originalState = tester.state(find.byType(HubChatView));
        final original = tester
            .widget<HubChatView>(find.byType(HubChatView))
            .handle;
        final identity =
            (original as HarnessBoundSessionHandle).sessionIdentity;
        final runtime = fixture.runtime;
        final input = find.byKey(const ValueKey('hub-composer-input'));
        await tester.enterText(input, 'first turn');
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('hub-composer-send')));
        await _settle(tester);
        await tester.enterText(input, 'next turn draft');
        fixture.approval(1, fileChange: false);
        await _settle(tester);
        expect(find.byType(HubRequestCard), findsOneWidget);

        await tester.tap(find.byKey(ValueKey(stopKey)));
        await _settle(tester);
        expect(find.textContaining('当前轮次。对话会保留。'), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const ValueKey('hub-stop-confirm')),
              )
              .child,
          isA<Text>().having((text) => text.data, 'text', '中断当前轮次'),
        );
        await tester.tap(find.byKey(const ValueKey('hub-stop-cancel')));
        await _settle(tester);
        expect(closed, 0);
        expect(
          runtime.calls.where((call) => call.method == 'turn/interrupt'),
          isEmpty,
        );
        expect(
          tester.widget<TextField>(input).controller!.text,
          'next turn draft',
        );
        expect(find.byType(HubRequestCard), findsOneWidget);
        expect(tester.state(find.byType(HubChatView)), same(originalState));

        await tester.tap(find.byKey(ValueKey(stopKey)));
        await _settle(tester);
        await tester.tap(find.byKey(const ValueKey('hub-stop-confirm')));
        await _waitFor(
          tester,
          () => runtime.calls.any((call) => call.method == 'turn/interrupt'),
          description: 'interrupt the Codex turn',
        );
        expect(closed, 0);
        expect(find.byType(HubChatView), findsOneWidget);
        expect(tester.state(find.byType(HubChatView)), same(originalState));
        expect(
          tester.widget<HubChatView>(find.byType(HubChatView)).handle,
          same(original),
        );
        expect(
          (original as HarnessBoundSessionHandle).sessionIdentity,
          identity,
        );
        expect(runtime.closeCount, 0);
        expect(
          tester.widget<TextField>(input).controller!.text,
          'next turn draft',
        );
        final interrupt = runtime.calls.singleWhere(
          (call) => call.method == 'turn/interrupt',
        );
        expect(interrupt.params, <String, Object?>{
          'threadId': _controlsThreadId,
          'turnId': _controlsTurnId,
        });
        fixture.completeTurn('interrupted');
        await _settle(tester);
        expect(original.status.value, HarnessSessionStatus.idle);
        expect(find.byType(HubRequestCard), findsNothing);
        expect(tester.widget<TextField>(input).enabled, isTrue);
        await tester.tap(find.byKey(const ValueKey('hub-composer-send')));
        await _settle(tester);
        final prompts = runtime.calls
            .where((call) => call.method == 'turn/start')
            .toList();
        expect(prompts, hasLength(2));
        expect(prompts.last.params, <String, Object?>{
          'threadId': _controlsThreadId,
          'input': <Object?>[
            <String, Object?>{
              'type': 'text',
              'text': 'next turn draft',
              'text_elements': <Object?>[],
            },
          ],
        });
        expect(
          fixture.factory.transports
              .expand((transport) => transport.calls)
              .where((call) => call.method == 'thread/resume'),
          hasLength(1),
        );
        expect(
          fixture.factory.transports
              .expand((transport) => transport.calls)
              .any((call) => call.method == 'thread/start'),
          isFalse,
        );
        expect(
          tester.widget<HubChatView>(find.byType(HubChatView)).handle,
          same(original),
        );
        expect(closed, 0);
        await tester.pumpWidget(_wrap(const SizedBox()));
        await _settle(tester);
        await fixture.awaitOperation(tester, () async {
          await hub.shutdown();
          await fixture.host.dispose();
        }, description: 'dispose the Codex hub and fixture host');
      },
    );
  }

  for (final resolvedId in <Object>[1, '1']) {
    testWidgets('Codex resolved $resolvedId (${resolvedId.runtimeType}) '
        'retires only its exact controls', (tester) async {
      final fixture = _CodexControlsFixture();
      addTearDown(fixture.host.dispose);
      final row = await fixture.loadSession(tester);
      final handle = await fixture.awaitOperation(
        tester,
        () => fixture.host.openView(row.id),
        description: 'open the Codex session view',
      );
      addTearDown(handle.detach);
      await tester.pumpWidget(_wrap(HubChatView(handle: handle)));
      await _settle(tester);
      await fixture.awaitRuntime(tester);
      fixture.approval(1, fileChange: false);
      fixture.approval('1', fileChange: true);
      final controls = find.byWidgetPredicate(
        (widget) =>
            widget is FilledButton &&
            widget.child is Text &&
            (widget.child! as Text).data == 'accept',
      );
      await _waitFor(
        tester,
        () => controls.evaluate().length == 2,
        description: 'render both Codex approval controls',
      );
      expect(controls, findsNWidgets(2));
      final stale = tester
          .widget<FilledButton>(controls.at(resolvedId is int ? 0 : 1))
          .onPressed!;
      final request = await fixture.awaitOperation(
        tester,
        () => handle.transcript!.firstWhere(
          (event) =>
              event.conversationEvent?.toolName ==
              (resolvedId is int ? 'commandExecution' : 'fileChange'),
        ),
        description: 'replay the pending Codex approval request',
      );
      fixture.resolve(resolvedId);
      // A retained pre-resolution callback must not answer stale controls.
      await tester.pump();
      stale();
      await _settle(tester);
      expect(controls, findsOneWidget);
      expect(find.byType(MaterialBanner), findsNothing);
      expect(fixture.responses, isEmpty);
      await expectLater(
        handle.reply(
          HarnessReply(requestId: request.requestId!, choice: 'accept'),
        ),
        throwsStateError,
      );
      expect(fixture.responses, isEmpty);
      final page = await (handle as HarnessPagedTranscriptHandle)
          .readTranscriptPage();
      // The reader's protocol page is empty; the live replacement remains
      // in the view and cannot be resurrected by refreshing history.
      expect(page.events, isEmpty);
      fixture.resolve(resolvedId);
      await _settle(tester);
      expect(controls, findsOneWidget);
      await tester.ensureVisible(controls);
      await tester.tap(controls);
      await _settle(tester);
      final response = fixture.responses.single;
      expect(response['id'], resolvedId is int ? '1' : 1);
      expect(response['result'], <String, Object?>{'decision': 'accept'});
      await tester.pumpWidget(_wrap(const SizedBox()));
      await _settle(tester);
      await fixture.awaitOperation(
        tester,
        () => fixture.host.dispose(),
        description: 'dispose the Codex fixture host',
      );
    });
  }

  testWidgets('chat view rebinds when the handle changes', (tester) async {
    final hub = buildHub();
    await awaitSessions(tester);
    final first =
        await hub.openSession(hub.sessionsOf('local').first)
            as FakeSessionHandle;
    await tester.pumpWidget(_wrap(HubChatView(handle: first)));
    await _settle(tester);

    first.addEvent(
      const TranscriptEvent(
        id: 'a1',
        role: TranscriptRole.assistant,
        text: '第一个会话的话',
      ),
    );
    await _settle(tester);
    expect(find.text('第一个会话的话'), findsOneWidget);

    // 同一个 State 换句柄：旧会话的事件不能留着。
    final second = FakeSessionHandle(
      info: fakeSession(hostId: 'local', id: 'l9', title: '第二个会话'),
    );
    await tester.pumpWidget(_wrap(HubChatView(handle: second)));
    await _settle(tester);
    expect(find.text('第一个会话的话'), findsNothing);

    second.addEvent(
      const TranscriptEvent(
        id: 'b1',
        role: TranscriptRole.assistant,
        text: '第二个会话的话',
      ),
    );
    await _settle(tester);
    expect(find.text('第二个会话的话'), findsOneWidget);
    hub.dispose();
  });

  testWidgets('the session list section stays out of the studio host', (
    tester,
  ) async {
    final studio = FakeHarnessHost(
      id: 'studio',
      label: '内置 Agent',
      kind: HarnessHostKind.studio,
      initialSessions: [fakeSession(hostId: 'studio', id: 's1', title: '内置')],
    );
    final hub = HarnessHub(
      hosts: [studio],
      desktop: true,
      initialHostId: 'studio',
    );
    await tester.pumpWidget(
      _wrap(HubSessionListSection(hub: hub, cwd: 'D:/proj/alpha')),
    );
    await tester.pump();

    // 内置会话由编辑器原有的列表画，这里不能再列一遍。
    expect(
      find.byKey(const ValueKey('hub-session-section-title')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('hub-session-studio-s1')), findsNothing);

    hub.dispose();
    await studio.dispose();
  });

  for (final copy in const [
    (
      locale: Locale('zh', 'CN'),
      failed: '会话列表读取失败，请刷新',
      unavailable: '当前主机的会话管理不可用',
      connecting: '正在连接…',
      offline: '电脑未连接。',
      empty: '还没有会话，用右上角的新建按钮启动一个 harness。',
      refresh: '刷新',
    ),
    (
      locale: Locale('zh', 'TW'),
      failed: '工作階段清單讀取失敗，請重新整理',
      unavailable: '目前主機的工作階段管理無法使用',
      connecting: '正在連線…',
      offline: '電腦未連線。',
      empty: '還沒有工作階段，請用右上角的新增按鈕啟動 harness。',
      refresh: '重新整理',
    ),
    (
      locale: Locale('en'),
      failed: 'Session list loading failed. Refresh the list.',
      unavailable: 'Session management is unavailable for this host.',
      connecting: 'Connecting…',
      offline: 'Computer disconnected.',
      empty:
          'No sessions yet. Start a harness with the new-session button above.',
      refresh: 'Refresh',
    ),
  ]) {
    testWidgets(
      'C7 session errors keep loaded rows and support refresh: ${copy.locale}',
      (tester) async {
        final source = _SessionListHost();
        final hub = HarnessHub(
          hosts: [source],
          desktop: true,
          initialHostId: source.id,
          ownsHosts: false,
        );
        addTearDown(() async {
          hub.dispose();
          await source.dispose();
        });
        await tester.pumpWidget(
          _wrap(
            HubSessionListSection(hub: hub, cwd: 'D:/proj'),
            locale: copy.locale,
          ),
        );
        source.updates.add([
          fakeSession(hostId: source.id, id: 'one', title: 'Retained session'),
        ]);
        await _settle(tester);
        source.updates.addError(StateError('list read failed'));
        await _settle(tester);
        expect(find.text(copy.failed), findsOneWidget);
        expect(find.text('Retained session'), findsOneWidget);
        expect(find.textContaining('list read failed'), findsNothing);
        expect(find.text(copy.unavailable), findsNothing);
        await tester.tap(find.byKey(const ValueKey('hub-session-refresh')));
        await tester.runAsync(() async {
          await Future<void>.delayed(Duration.zero);
        });
        await _settle(tester);
        expect(source.subscriptions, 2);
        expect(find.text(copy.failed), findsNothing);
        source.updates.add(const []);
        await _settle(tester);
        source.updates.addError(StateError('empty list read failed'));
        await _settle(tester);
        expect(find.text(copy.failed), findsOneWidget);
        expect(find.text(copy.empty), findsNothing);
        expect(find.byTooltip(copy.refresh), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('C7 host states stay distinct: ${copy.locale}', (tester) async {
      final source = FakeHarnessHost(
        id: 'empty',
        label: 'Host',
        kind: HarnessHostKind.local,
        initialState: HarnessHostState.unsupported,
      );
      final hub = HarnessHub(
        hosts: [source],
        desktop: true,
        initialHostId: source.id,
        ownsHosts: false,
      );
      addTearDown(() async {
        hub.dispose();
        await source.dispose();
      });
      await tester.pumpWidget(
        _wrap(
          HubSessionListSection(hub: hub, cwd: 'D:/proj'),
          locale: copy.locale,
        ),
      );
      await tester.pump();
      for (final entry in [
        (HarnessHostState.unsupported, copy.unavailable),
        (HarnessHostState.connecting, copy.connecting),
        (HarnessHostState.offline, copy.offline),
        (HarnessHostState.online, copy.empty),
      ]) {
        source.setState(entry.$1);
        await _settle(tester);
        expect(find.text(entry.$2), findsOneWidget);
        expect(find.text(copy.failed), findsNothing);
        expect(find.byKey(const ValueKey('hub-session-refresh')), findsNothing);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'terminal view joins a multi-byte character split in two chunks',
    (tester) async {
      final channel = FakeTerminalChannel();
      await tester.pumpWidget(_wrap(HubTerminalView(channel: channel)));
      await tester.pump();

      // 「你」的 UTF-8 是 E4 BD A0，故意拆成两块送进来。
      channel.emitBytes(const [0xE4, 0xBD]);
      await tester.pump();
      channel.emitBytes(const [0xA0]);
      await tester.pump();

      final terminal = tester
          .widget<TerminalView>(find.byType(TerminalView))
          .terminal;
      expect(terminal.buffer.getText(), contains('你'));
      // 拆包不能变成替换字符。
      expect(terminal.buffer.getText(), isNot(contains('\uFFFD')));

      await channel.close();
      await _settle(tester);
    },
  );

  testWidgets('terminal key bar sends control keys with modifiers', (
    tester,
  ) async {
    final sent = <(TerminalKey, bool, bool)>[];
    final pasted = <String>[];
    await tester.pumpWidget(
      _wrap(
        HubTerminalKeyBar(
          onKey: (key, {required ctrl, required alt}) =>
              sent.add((key, ctrl, alt)),
          onPaste: pasted.add,
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('hub-key-esc')));
    await tester.tap(find.byKey(const ValueKey('hub-key-tab')));
    await tester.tap(find.byKey(const ValueKey('hub-key-right')));
    await tester.pump();

    expect(sent.map((entry) => entry.$1), [
      TerminalKey.escape,
      TerminalKey.tab,
      TerminalKey.arrowRight,
    ]);
    expect(sent.every((entry) => !entry.$2 && !entry.$3), isTrue);

    // Ctrl 是粘滞开关：打开后方向键带 ctrl 一起发。
    await tester.tap(find.byKey(const ValueKey('hub-key-ctrl')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('hub-key-left')));
    await tester.pump();

    expect(sent.last.$1, TerminalKey.arrowLeft);
    expect(sent.last.$2, isTrue);
    expect(sent.last.$3, isFalse);

    await tester.tap(find.byKey(const ValueKey('hub-key-ctrl')));
    await tester.tap(find.byKey(const ValueKey('hub-key-alt')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('hub-key-up')));
    await tester.pump();

    expect(sent.last.$2, isFalse);
    expect(sent.last.$3, isTrue);
  });

  testWidgets('terminal key bar pastes clipboard text', (tester) async {
    final pasted = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': 'ls -la'};
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pumpWidget(
      _wrap(
        HubTerminalKeyBar(
          onKey: (key, {required ctrl, required alt}) {},
          onPaste: pasted.add,
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('hub-key-paste')));
    await _settle(tester);

    expect(pasted, ['ls -la']);
  });
}
