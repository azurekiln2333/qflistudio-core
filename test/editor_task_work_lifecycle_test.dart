@TestOn('vm')
library;

// EditorPage 条件渲染下 TaskWorkPage 的真实生命周期集成测试。
//
// 覆盖用户报的缺陷：editor 的 AnimatedBuilder 若只看 hub.activeSession 的
// 瞬时值，TaskWorkPage._openTerminal 里 closeActiveSession 会同步清空
// activeSession，编辑器于是在慢 detach 期间把 TaskWorkPage 卸载——终端
// Navigator.push 被跳过、返回也不能复开。修复后编辑器持有稳定的
// _taskWorkSession 选中态，终端路由打开期间页面仍挂载。
//
// 用例：慢 detach、终端往返、主机切换、显式关闭、stale open 与 shared lease。
//
// 本地不执行（brief 规定），交给 GitHub Actions。

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/community/models.dart';
import 'package:qfli_studio_core/editor/editor_page.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/harness/ui/hub_chat_view.dart';
import 'package:qfli_studio_core/harness/ui/legacy_session_owners.dart';
import 'package:qfli_studio_core/harness/ui/hub_session_view.dart';
import 'package:qfli_studio_core/harness/ui/task_work_page.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';

import 'support/fake_agent.dart';
import 'support/fake_harness_host.dart';
import 'support/memory_composer_defaults.dart';

/// detach 被闸门拖住的会话 handle：模拟慢 detach。
class _GatedHandle extends FakeSessionHandle {
  _GatedHandle({required super.info, super.terminal});

  /// 非空时 detach 等它完成。
  Completer<void>? detachGate;

  @override
  Future<void> detach() async {
    final gate = detachGate;
    if (gate != null) await gate.future;
    await super.detach();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late Project project;
  late ProjectStore store;
  late AuthStore auth;
  late SettingsStore settings;
  late FakeAgentRuntime runtime;
  StudioProfile? previousProfile;

  setUp(() async {
    previousProfile = StudioProfile.current;
    StudioProfile.current = const StudioProfile(
      id: 'editor-task-work-lifecycle-test',
      appTitle: 'QFLIStudioN',
      templates: [],
      productKey: StudioProductCatalog.qfliStudioKey,
      isOffline: false,
    );
    directory = await Directory.systemTemp.createTemp('qfli_taskwork_');
    Directory(p.join(directory.path, 'src')).createSync(recursive: true);
    File(
      p.join(directory.path, 'src', 'main.dart'),
    ).writeAsStringSync('void main() {\n  print(1);\n}\n');
    project = Project.create(name: 'Demo', path: directory.path);
    store = ProjectStore();
    settings = SettingsStore();
    auth = AuthStore();
    await auth.signIn(
      'token',
      const CommunityUser(
        id: 'u1',
        username: 'demo',
        nickname: 'Demo',
        bio: '',
        avatarColor: '#000000',
        points: 0,
        checkinStreak: 0,
        provider: 'local',
      ),
    );
    runtime = FakeAgentRuntime(sessions: MemoryAgentSessionStore());
  });

  tearDown(() async {
    StudioProfile.current = previousProfile;
    store.dispose();
    settings.dispose();
    auth.dispose();
    try {
      directory.deleteSync(recursive: true);
    } on FileSystemException {
      // 后台历史写入可能还握着句柄。
    }
  });

  Future<void> _settle(WidgetTester tester) async {
    for (var frame = 0; frame < 12; frame++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> mount(
    WidgetTester tester, {
    required HarnessHub hub,
    Size size = const Size(1280, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: EditorPage(
          project: project,
          auth: auth,
          store: store,
          settings: settings,
          agentRuntime: runtime,
          agentEnabled: true,
          agentPaneRequest: 1,
          harnessHub: hub,
          ownsHarnessHub: false,
          composerDefaults: MemoryComposerDefaults(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// 包一个裸 TaskWorkPage（不经过 EditorPage）：精确控制 open 闸门与卸载。
  Widget _wrapBare(Widget child) {
    return MaterialApp(
      locale: const Locale('zh', 'CN'),
      supportedLocales: StudioLocalizations.supportedLocales,
      localizationsDelegates: const [
        StudioLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        splashFactory: NoSplash.splashFactory,
      ),
      home: Scaffold(body: child),
    );
  }

  testWidgets('task page stays mounted across a slow terminal detach', (
    tester,
  ) async {
    final opened = <_GatedHandle>[];
    final remote = FakeHarnessHost(
      id: 'remote:1',
      label: 'MacBook',
      kind: HarnessHostKind.remote,
      initialSessions: [
        fakeSession(hostId: 'remote:1', id: 's-1', title: '改登录'),
      ],
      openHandler: (sessionId) async {
        final handle = _GatedHandle(
          info: fakeSession(hostId: 'remote:1', id: sessionId, title: '改登录'),
          terminal: FakeTerminalChannel(),
        );
        opened.add(handle);
        return handle;
      },
    );
    addTearDown(remote.dispose);
    final hub = HarnessHub(
      hosts: [remote],
      desktop: true,
      initialHostId: 'remote:1',
      ownsHosts: false,
    );
    addTearDown(hub.dispose);

    await mount(tester, hub: hub);

    // 选中外部会话：editor 把它存进稳定选中态并渲染 TaskWorkPage。
    final session = hub.sessionsOf('remote:1').first;
    await hub.openSession(session);
    await _settle(tester);
    expect(find.byType(TaskWorkPage), findsOneWidget, reason: '外部会话进工作页');
    expect(opened, hasLength(1));

    // 让任务页第一次 detach 变慢：闸门先不开。
    final taskHandle = opened[0];
    taskHandle.detachGate = Completer<void>();

    // 点终端动作。_openTerminal 先 detach（被闸门拖住），此时 activeSession
    // 已被 closeActiveSession 清空；editor 不应卸载 TaskWorkPage。
    final terminalButton = find.byKey(
      const ValueKey('task-work-open-terminal'),
    );
    expect(terminalButton, findsOneWidget);
    await tester.tap(terminalButton);
    // 只推进少量帧：detach 还没放闸，push 尚未发生，但页面必须仍挂载。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(
      find.byType(TaskWorkPage),
      findsOneWidget,
      reason: '慢 detach 期间工作页不能被卸载',
    );
    expect(taskHandle.detachCount, 0, reason: 'detach 被闸门拖住还没完成');

    // 放闸：detach 完成，终端路由才 push 出来。
    taskHandle.detachGate!.complete();
    await _settle(tester);
    expect(taskHandle.detachCount, 1, reason: '放闸后 detach 完成，但不 stop');
    expect(taskHandle.stopCount, 0);
    expect(find.byType(HubSessionView), findsOneWidget, reason: '终端路由打开');

    // 退出终端：工作页重新打开同一条会话，真实会话对话回来。
    Navigator.of(tester.element(find.byType(HubSessionView))).pop();
    await _settle(tester);
    expect(find.byType(TaskWorkPage), findsOneWidget, reason: '退出终端复开工作页');
    expect(find.byType(HubChatView), findsOneWidget, reason: '复开后对话在');
  });

  testWidgets('keeps host switcher, switch host clears task page, no stop', (
    tester,
  ) async {
    final opened1 = <FakeSessionHandle>[];
    final remote1 = FakeHarnessHost(
      id: 'remote:1',
      label: 'MacBook',
      kind: HarnessHostKind.remote,
      initialSessions: [
        fakeSession(hostId: 'remote:1', id: 's-1', title: '改登录'),
      ],
      openHandler: (sessionId) async {
        final handle = FakeSessionHandle(
          info: fakeSession(hostId: 'remote:1', id: sessionId, title: '改登录'),
          terminal: FakeTerminalChannel(),
        );
        opened1.add(handle);
        return handle;
      },
    );
    final remote2 = FakeHarnessHost(
      id: 'remote:2',
      label: 'PC',
      kind: HarnessHostKind.remote,
      initialSessions: [
        fakeSession(hostId: 'remote:2', id: 's-2', title: '改注册'),
      ],
    );
    addTearDown(remote1.dispose);
    addTearDown(remote2.dispose);
    final hub = HarnessHub(
      hosts: [remote1, remote2],
      desktop: true,
      initialHostId: 'remote:1',
      ownsHosts: false,
    );
    addTearDown(hub.dispose);
    hub.ensureListening('remote:2');

    await mount(tester, hub: hub);

    // 选中 remote:1 的外部会话：进工作页，且保留可见的主机切换条。
    final session = hub.sessionsOf('remote:1').first;
    await hub.openSession(session);
    await _settle(tester);
    expect(find.byType(TaskWorkPage), findsOneWidget, reason: '外部会话进工作页');
    expect(
      find.byKey(const ValueKey('hub-host-switcher')),
      findsOneWidget,
      reason: '工作页保留可见的主机选择/添加入口',
    );
    expect(opened1, hasLength(1));
    final taskHandle = opened1[0];

    // 切到另一台主机（与点主机条 chip 等价：hub.selectHost）。
    hub.selectHost('remote:2');
    await _settle(tester);

    // 旧工作页被清掉，回该主机的 HubAgentsSurface；旧会话只 detach 不 stop。
    expect(find.byType(TaskWorkPage), findsNothing, reason: '切主机清掉旧工作页');
    expect(hub.currentHostId, 'remote:2', reason: '跟随切到的新主机');
    expect(hub.activeSession, isNull, reason: '旧会话视图已释放');
    expect(taskHandle.stopCount, 0, reason: '切主机不结束会话');
    expect(
      taskHandle.detachCount,
      greaterThanOrEqualTo(1),
      reason: '旧工作页视图被 detach',
    );

    // 切回 remote:1 并重开同一条会话：工作页回来，会话仍没 stop。
    hub.selectHost('remote:1');
    await hub.openSession(session);
    await _settle(tester);
    expect(find.byType(TaskWorkPage), findsOneWidget, reason: '切回后能重开工作页');
    expect(taskHandle.stopCount, 0, reason: '全程不结束会话');
  });

  testWidgets('explicit close returns to the session list surface', (
    tester,
  ) async {
    final remote = FakeHarnessHost(
      id: 'remote:1',
      label: 'MacBook',
      kind: HarnessHostKind.remote,
      initialSessions: [
        fakeSession(hostId: 'remote:1', id: 's-1', title: '改登录'),
      ],
    );
    addTearDown(remote.dispose);
    final hub = HarnessHub(
      hosts: [remote],
      desktop: true,
      initialHostId: 'remote:1',
      ownsHosts: false,
    );
    addTearDown(hub.dispose);

    await mount(tester, hub: hub);
    final session = hub.sessionsOf('remote:1').first;
    await hub.openSession(session);
    await _settle(tester);
    expect(find.byType(TaskWorkPage), findsOneWidget);

    // 显式关闭（工作页 header 的返回）→ 清掉选中态 → 回到 HubAgentsSurface。
    final closeButton = find.byKey(const ValueKey('task-work-back'));
    expect(closeButton, findsOneWidget);
    await tester.tap(closeButton);
    await _settle(tester);

    expect(find.byType(TaskWorkPage), findsNothing, reason: '显式关闭后离开工作页');
    expect(hub.activeSession, isNull, reason: '关闭只释放视图，不保留 activeSession');
  });

  testWidgets('stale open after unmount detaches, does not stop or leak', (
    tester,
  ) async {
    // open 被闸门拖住：放行前 TaskWorkPage 拿不到 handle。
    final openGate = Completer<void>();
    final opened = <FakeSessionHandle>[];
    final remote = FakeHarnessHost(
      id: 'remote:1',
      label: 'MacBook',
      kind: HarnessHostKind.remote,
      initialSessions: [
        fakeSession(hostId: 'remote:1', id: 's-1', title: '改登录'),
      ],
      openHandler: (sessionId) async {
        await openGate.future;
        final handle = FakeSessionHandle(
          info: fakeSession(hostId: 'remote:1', id: sessionId, title: '改登录'),
          terminal: FakeTerminalChannel(),
        );
        opened.add(handle);
        return handle;
      },
    );
    addTearDown(remote.dispose);
    final hub = HarnessHub(
      hosts: [remote],
      desktop: true,
      initialHostId: 'remote:1',
      ownsHosts: false,
    );
    addTearDown(hub.dispose);
    await tester.pump();

    final session = hub.sessionsOf('remote:1').first;
    await tester.pumpWidget(
      _wrapBare(TaskWorkPage(hub: hub, session: session)),
    );
    await tester.pump();
    // open 还没放行：页面转圈，handle 未返回。
    expect(opened, isEmpty);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    // open 进行中卸载工作页：dispose 让 _openToken 过期。
    await tester.pumpWidget(_wrapBare(const SizedBox.shrink()));
    await tester.pump();
    expect(find.byType(TaskWorkPage), findsNothing, reason: '工作页已卸载');

    // 放行 open：await 返回 handle，但页面已卸载 → stale。
    openGate.complete();
    await _settle(tester);

    // stale handle 已被释放：detach 一次、不 stop，hub activeSession 清空，
    // 不残留一个没人认领的 activeHandle。
    expect(opened, hasLength(1), reason: 'open 放行后 host 返回了一个 handle');
    final stale = opened[0];
    expect(stale.stopCount, 0, reason: 'stale 释放不结束会话');
    expect(
      stale.detachCount,
      greaterThanOrEqualTo(1),
      reason: 'stale handle 被释放（closeActiveSession → detach），不泄漏',
    );
    expect(
      hub.activeSession,
      isNull,
      reason: 'stale 释放后不留一个没人认领的 activeSession',
    );
  });

  testWidgets('stale open leaves an actively owned handle attached', (
    tester,
  ) async {
    final openGate = Completer<void>();
    final opened = <FakeSessionHandle>[];
    final remote = FakeHarnessHost(
      id: 'remote:1',
      label: 'MacBook',
      kind: HarnessHostKind.remote,
      initialSessions: [
        fakeSession(hostId: 'remote:1', id: 's-1', title: '改登录'),
      ],
      openHandler: (sessionId) async {
        await openGate.future;
        final handle = FakeSessionHandle(
          info: fakeSession(hostId: 'remote:1', id: sessionId, title: '改登录'),
          terminal: FakeTerminalChannel(),
        );
        opened.add(handle);
        return handle;
      },
    );
    addTearDown(remote.dispose);
    final hub = HarnessHub(hosts: [remote], desktop: true, ownsHosts: false);
    addTearDown(hub.dispose);
    await tester.pump();

    // 模拟 HubSessionView 在 hub 发布 activeHandle 时同步认领共享句柄。
    final otherOwner = Object();
    var claimed = false;
    void claimPublishedHandle() {
      final active = hub.activeHandle;
      if (active == null || claimed) return;
      legacySessionOwners[active] = otherOwner;
      claimed = true;
    }

    hub.addListener(claimPublishedHandle);
    addTearDown(() => hub.removeListener(claimPublishedHandle));
    final session = hub.sessionsOf('remote:1').first;
    await tester.pumpWidget(
      _wrapBare(TaskWorkPage(hub: hub, session: session)),
    );
    await tester.pump();
    expect(opened, isEmpty);
    // 页面卸载后放行 open。另一个 owner 在 openSession 发布句柄时先认领它。
    await tester.pumpWidget(_wrapBare(const SizedBox.shrink()));
    openGate.complete();
    await _settle(tester);

    expect(claimed, isTrue);
    expect(opened, hasLength(1));
    final shared = opened.single;
    expect(identical(hub.activeHandle, shared), isTrue);
    expect(shared.detachCount, 0, reason: 'stale 页不得 detach 另一页持有的句柄');
    expect(shared.stopCount, 0, reason: 'stale 页不得结束会话');

    // 清除模拟 owner 后正常关闭，避免把测试句柄留在 hub 中。
    legacySessionOwners[shared] = null;
    await hub.closeActiveSession();
    expect(shared.detachCount, 1);
  });

  testWidgets(
    'task page release does not detach a handle owned by HubSessionView',
    (tester) async {
      final opened = <FakeSessionHandle>[];
      final remote = FakeHarnessHost(
        id: 'remote:1',
        label: 'MacBook',
        kind: HarnessHostKind.remote,
        initialSessions: [
          fakeSession(hostId: 'remote:1', id: 's-1', title: '改登录'),
        ],
        openHandler: (sessionId) async {
          final handle = FakeSessionHandle(
            info: fakeSession(hostId: 'remote:1', id: sessionId, title: '改登录'),
            terminal: FakeTerminalChannel(),
          );
          opened.add(handle);
          return handle;
        },
      );
      addTearDown(remote.dispose);
      final hub = HarnessHub(hosts: [remote], desktop: true, ownsHosts: false);
      addTearDown(hub.dispose);
      await tester.pump();

      final session = hub.sessionsOf('remote:1').first;
      var showTask = true;
      var showHub = false;
      late StateSetter rebuildShell;
      await tester.pumpWidget(
        _wrapBare(
          StatefulBuilder(
            builder: (context, setState) {
              rebuildShell = setState;
              return Stack(
                fit: StackFit.expand,
                children: [
                  if (showTask) TaskWorkPage(hub: hub, session: session),
                  if (showHub) HubSessionView(hub: hub, session: session),
                ],
              );
            },
          ),
        ),
      );
      await _settle(tester);
      expect(opened, hasLength(1));
      final shared = opened.single;
      final taskOwner = legacySessionOwners[shared];
      expect(taskOwner, isNotNull, reason: 'TaskWorkPage 已认领共享句柄');

      // HubSessionView 接上当前 handle 并取得 lease，再卸载 TaskWorkPage。
      rebuildShell(() => showHub = true);
      await tester.pump();
      await _settle(tester);
      expect(find.byType(HubSessionView), findsOneWidget);
      expect(identical(hub.activeHandle, shared), isTrue);
      final hubOwner = legacySessionOwners[shared];
      expect(hubOwner, isNotNull);
      expect(
        identical(hubOwner, taskOwner),
        isFalse,
        reason: 'HubSessionView 已接手 lease',
      );
      rebuildShell(() => showTask = false);
      await tester.pump();
      await _settle(tester);

      expect(find.byType(TaskWorkPage), findsNothing);
      expect(find.byType(HubSessionView), findsOneWidget);
      expect(identical(hub.activeHandle, shared), isTrue);
      expect(
        shared.detachCount,
        0,
        reason: 'TaskWorkPage 不得 detach HubSessionView 的句柄',
      );
      expect(shared.stopCount, 0);

      // HubSessionView 作为最后一个视图退出时负责释放共享 handle。
      rebuildShell(() => showHub = false);
      await tester.pump();
      await _settle(tester);
      expect(shared.detachCount, 1);
      expect(shared.stopCount, 0);
    },
  );
}
