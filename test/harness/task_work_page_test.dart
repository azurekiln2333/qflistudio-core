// 一件事工作页的 widget 测试（screens.md 第 5 节）。
//
// 方案 A：对话页签接真实 HubChatView；试用、改动、构建三个页签保留但显示
// 诚实空态——这些数据契约（任务/卡片、构建记录）在 12-26-workbench-p1-loop
// 未定，这里不编造任何卡片数据、CI 状态或后端能力。
//
// 本地不执行测试（brief 规定），这些用例交给云端 CI。全文件不用
// `pumpAndSettle()`（界面有不确定转圈），统一用 [_settle] 推进固定帧数。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/harness/ui/hub_chat_view.dart';
import 'package:qfli_studio_core/harness/ui/hub_session_view.dart';
import 'package:qfli_studio_core/harness/ui/task_work_page.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';

import '../support/fake_harness_host.dart';

Widget _wrap(Widget child) => MaterialApp(
  theme: ThemeData(useMaterial3: true),
  locale: const Locale('zh', 'CN'),
  supportedLocales: StudioLocalizations.supportedLocales,
  localizationsDelegates: const [
    StudioLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: Scaffold(body: child),
);

/// 推进固定帧数，代替会一直转圈的 `pumpAndSettle()`。
Future<void> _settle(WidgetTester tester) async {
  for (var frame = 0; frame < 10; frame++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  late FakeHarnessHost local;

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
          title: '改首页配色',
          status: HarnessSessionStatus.working,
          cwd: 'D:/proj/alpha',
        ),
      ],
    );
  });

  tearDown(() async {
    await local.dispose();
  });

  HarnessHub buildHub() =>
      HarnessHub(hosts: [local], desktop: false, initialHostId: 'local');

  testWidgets('phone shows all four tabs', (tester) async {
    final hub = buildHub();
    addTearDown(hub.dispose);
    await tester.pump();
    final handle = await hub.openSession(hub.sessionsOf('local').first);
    await tester.pumpWidget(
      _wrap(TaskWorkPage(hub: hub, session: handle.info)),
    );
    await _settle(tester);

    for (final label in ['对话', '试用', '改动', '构建']) {
      expect(find.text(label), findsOneWidget, reason: '$label 页签要在');
    }
  });

  testWidgets('conversation tab wires the real HubChatView', (tester) async {
    final hub = buildHub();
    addTearDown(hub.dispose);
    await tester.pump();
    final handle =
        await hub.openSession(hub.sessionsOf('local').first)
            as FakeSessionHandle;
    await tester.pumpWidget(
      _wrap(TaskWorkPage(hub: hub, session: handle.info)),
    );
    await _settle(tester);

    // 对话页签默认选中，里面是真实会话对话。
    expect(find.byType(HubChatView), findsOneWidget);

    // 真实发一条消息，走真实 handle。
    await tester.enterText(
      find.byKey(const ValueKey('hub-composer-input')),
      '跑一下测试',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('hub-composer-send')));
    await _settle(tester);
    expect(handle.prompts, ['跑一下测试']);
  });

  testWidgets('preview / changes / build tabs show honest empty states', (
    tester,
  ) async {
    final hub = buildHub();
    addTearDown(hub.dispose);
    await tester.pump();
    final handle = await hub.openSession(hub.sessionsOf('local').first);
    await tester.pumpWidget(
      _wrap(TaskWorkPage(hub: hub, session: handle.info)),
    );
    await _settle(tester);

    // 每个非对话页签都显示诚实空态，且没有任何编造的卡片数据或 CI 状态。
    for (final tab in ['试用', '改动', '构建']) {
      await tester.tap(find.text(tab));
      await _settle(tester);
      expect(
        find.byKey(ValueKey('task-work-empty-$tab')),
        findsOneWidget,
        reason: '$tab 页签要显示诚实空态',
      );
      // 空态文案要点明能力还没接，不是伪造的「正在构建」「可试用」之类。
      expect(find.textContaining('还没接'), findsWidgets);
    }
  });

  testWidgets('empty states carry no fabricated build or card data', (
    tester,
  ) async {
    final hub = buildHub();
    addTearDown(hub.dispose);
    await tester.pump();
    final handle = await hub.openSession(hub.sessionsOf('local').first);
    await tester.pumpWidget(
      _wrap(TaskWorkPage(hub: hub, session: handle.info)),
    );
    await _settle(tester);

    for (final tab in ['试用', '改动', '构建']) {
      await tester.tap(find.text(tab));
      await _settle(tester);
      // 不出现任何伪造的进行态或结果态。
      expect(find.textContaining('正在构建'), findsNothing);
      expect(find.textContaining('构建通过'), findsNothing);
      expect(find.textContaining('点击安装'), findsNothing);
    }
  });

  testWidgets('phone uses a Material TabBar for the four tabs', (
    tester,
  ) async {
    final hub = buildHub();
    addTearDown(hub.dispose);
    await tester.pump();
    final handle = await hub.openSession(hub.sessionsOf('local').first);
    await tester.pumpWidget(
      _wrap(TaskWorkPage(hub: hub, session: handle.info)),
    );
    await _settle(tester);

    // 自制 TextButton 页签已换成 MD3 TabBar，带选中 indicator。
    expect(find.byType(TabBar), findsOneWidget);
    expect(
      find.byKey(const ValueKey('task-work-tab-conversation')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('task-work-tab-preview')),
      findsOneWidget,
    );
    // 点页签仍驱动同一份 _tab 状态：点「改动」显示它的空态。
    await tester.tap(find.text('改动'));
    await _settle(tester);
    expect(find.byKey(const ValueKey('task-work-empty-改动')), findsOneWidget);
  });

  testWidgets('five-phase strip is neutral and unwired', (tester) async {
    final hub = buildHub();
    addTearDown(hub.dispose);
    await tester.pump();
    final handle = await hub.openSession(hub.sessionsOf('local').first);
    await tester.pumpWidget(
      _wrap(TaskWorkPage(hub: hub, session: handle.info)),
    );
    await _settle(tester);

    // 五阶段条在：需求 / 改代码 / 构建 / 试用 / 合并。
    expect(find.byKey(const ValueKey('task-work-phases')), findsOneWidget);
    for (final phase in ['需求', '改代码', '构建', '试用', '合并']) {
      expect(
        find.byKey(ValueKey('task-work-phase-$phase')),
        findsOneWidget,
        reason: '$phase 阶段段要在',
      );
    }
    // 文案说清五个阶段都没接入、不显示进度，不编造任何完成/进行态。
    expect(find.text('五个阶段都还没接入，不显示进度。'), findsOneWidget);
    expect(find.textContaining('已完成'), findsNothing);
    expect(find.textContaining('进行中'), findsNothing);
  });

  testWidgets('phase strip carries no fabricated progress', (tester) async {
    final hub = buildHub();
    addTearDown(hub.dispose);
    await tester.pump();
    final handle = await hub.openSession(hub.sessionsOf('local').first);
    await tester.pumpWidget(
      _wrap(TaskWorkPage(hub: hub, session: handle.info)),
    );
    await _settle(tester);

    // 中性未知条：不画任何进度条 / 勾号 / 百分比。
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byIcon(Icons.check_circle), findsNothing);
    expect(find.byIcon(Icons.check), findsNothing);
    expect(find.textContaining('%'), findsNothing);
  });

  testWidgets('wide layout renders the conversation exactly once', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final hub = buildHub();
    addTearDown(hub.dispose);
    await tester.pump();
    final handle = await hub.openSession(hub.sessionsOf('local').first);
    await tester.pumpWidget(
      _wrap(TaskWorkPage(hub: hub, session: handle.info)),
    );
    await _settle(tester);

    // 宽屏对话只渲染一次（在主区），右栏页签里不重复出现同一棵树。
    expect(find.byType(HubChatView), findsOneWidget);
    // 右栏仍有 MD3 TabBar（不含「对话」页签）。
    expect(find.byType(TabBar), findsOneWidget);
    expect(
      find.byKey(const ValueKey('task-work-tab-preview')),
      findsOneWidget,
    );
  });

  testWidgets('open pending A, switch to B, stale A auto-retries B', (
    tester,
  ) async {
    // 场景：session A 的 open 被闸门拖住（pending），此时切换到 session B。
    // A 的 handle 晚到且已过期 → stale 释放后应自动重试，把 B 接上。
    final openGate = Completer<void>();
    final opened = <FakeSessionHandle>[];
    final requested = <String>[];
    final remote = FakeHarnessHost(
      id: 'remote:1',
      label: 'MacBook',
      kind: HarnessHostKind.remote,
      initialSessions: [
        fakeSession(hostId: 'remote:1', id: 's-a', title: '会话A'),
        fakeSession(hostId: 'remote:1', id: 's-b', title: '会话B'),
      ],
      openHandler: (sessionId) async {
        requested.add(sessionId);
        await openGate.future;
        final handle = FakeSessionHandle(
          info: fakeSession(
            hostId: 'remote:1',
            id: sessionId,
            title: sessionId == 's-a' ? '会话A' : '会话B',
          ),
          terminal: FakeTerminalChannel(),
        );
        opened.add(handle);
        return handle;
      },
    );
    addTearDown(remote.dispose);
    final hub = HarnessHub(hosts: [remote], desktop: false, ownsHosts: false);
    addTearDown(hub.dispose);
    await tester.pump();

    final sessionA = hub
        .sessionsOf('remote:1')
        .firstWhere((s) => s.id == 's-a');
    final sessionB = hub
        .sessionsOf('remote:1')
        .firstWhere((s) => s.id == 's-b');

    // 用可换 session 的宿主重建，模拟 open A pending 期间切到 B。
    var current = sessionA;
    late StateSetter rebuildShell;
    await tester.pumpWidget(
      _wrap(
        StatefulBuilder(
          builder: (context, setState) {
            rebuildShell = setState;
            return TaskWorkPage(hub: hub, session: current);
          },
        ),
      ),
    );
    await tester.pump();
    // A 的 open 被闸门拖住：还在转圈，hub._opening 为 true。
    expect(requested, ['s-a']);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    // A 还没打开时切到 B：_openToken 过期，B 的 open 因 hub 闸门排队。
    rebuildShell(() => current = sessionB);
    await tester.pump();

    // 放闸：A 的 open 完成（被 B 的 openSession 先 closeActiveSession detach），
    // B 的 open 随后完成并装上。
    openGate.complete();
    await _settle(tester);

    // A 只被 detach 不 stop（stale 释放不结束会话），B 被真实接上。
    expect(requested, ['s-a', 's-b'], reason: 'A open 后 B 重试接上');
    expect(opened, hasLength(2));
    final a = opened.firstWhere((h) => h.info.id == 's-a');
    final b = opened.firstWhere((h) => h.info.id == 's-b');
    expect(a.stopCount, 0, reason: 'stale A 不结束会话');
    expect(a.detachCount, greaterThanOrEqualTo(1), reason: 'stale A 被释放');
    expect(b.stopCount, 0);
    expect(
      identical(hub.activeHandle, b),
      isTrue,
      reason: '自动重试后 B 成为 activeHandle',
    );

    // 四个页签仍在，对话页签接的是 B。
    for (final label in ['对话', '试用', '改动', '构建']) {
      expect(find.text(label), findsOneWidget, reason: '重试后 $label 页签在');
    }
    expect(find.byType(HubChatView), findsOneWidget);
  });

  testWidgets('terminal action detaches, opens HubSessionView, reopens', (
    tester,
  ) async {
    // 记录每次 host.open 返回的 handle，验证「detach → 终端接管 → 重开」。
    final openedHandles = <FakeSessionHandle>[];
    final host = FakeHarnessHost(
      id: 'local',
      label: '本机',
      kind: HarnessHostKind.local,
      initialSessions: [
        fakeSession(
          hostId: 'local',
          id: 'l1',
          providerId: 'claude',
          title: '改首页配色',
          status: HarnessSessionStatus.working,
          cwd: 'D:/proj/alpha',
        ),
      ],
      openHandler: (sessionId) async {
        final handle = FakeSessionHandle(
          info: fakeSession(
            hostId: 'local',
            id: sessionId,
            providerId: 'claude',
            title: '改首页配色',
            status: HarnessSessionStatus.working,
            cwd: 'D:/proj/alpha',
          ),
          terminal: FakeTerminalChannel(),
        );
        openedHandles.add(handle);
        return handle;
      },
    );
    addTearDown(host.dispose);

    final hub = HarnessHub(
      hosts: [host],
      desktop: false,
      initialHostId: 'local',
    );
    addTearDown(hub.dispose);
    await tester.pump();
    await tester.pumpWidget(
      _wrap(TaskWorkPage(hub: hub, session: hub.sessionsOf('local').first)),
    );
    await _settle(tester);

    // 任务页打开了一次会话，header 有独立可见的终端动作。
    expect(openedHandles, hasLength(1));
    expect(
      find.byKey(const ValueKey('task-work-open-terminal')),
      findsOneWidget,
    );

    // 点终端：任务页 detach 自己的句柄（不结束会话），push 出 HubSessionView。
    await tester.tap(find.byKey(const ValueKey('task-work-open-terminal')));
    await _settle(tester);
    expect(openedHandles[0].detachCount, 1, reason: '任务页先 detach，不 stop');
    expect(openedHandles[0].stopCount, 0, reason: 'detach 不结束会话');
    expect(find.byType(HubSessionView), findsOneWidget, reason: '终端路由打开');
    // 终端路由接管了会话（又 open 了一次）。
    expect(openedHandles.length, greaterThanOrEqualTo(2));

    // 关掉终端路由：任务页重新打开会话，四个页签还在。
    Navigator.of(
      tester.element(find.byType(HubSessionView)),
    ).pop();
    await _settle(tester);
    expect(find.byType(TaskWorkPage), findsOneWidget);
    for (final label in ['对话', '试用', '改动', '构建']) {
      expect(find.text(label), findsOneWidget, reason: '重开后 $label 页签还在');
    }
  });

  testWidgets('wide layout keeps the conversation and a side tab panel', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final hub = buildHub();
    addTearDown(hub.dispose);
    await tester.pump();
    final handle = await hub.openSession(hub.sessionsOf('local').first);
    await tester.pumpWidget(
      _wrap(TaskWorkPage(hub: hub, session: handle.info)),
    );
    await _settle(tester);

    // 宽屏：对话主区在（真实会话），右侧栏可切试用/改动/构建。
    // 宽屏下「对话」就是主区本身，不作为页签文字出现。
    expect(find.byType(HubChatView), findsOneWidget);
    for (final label in ['试用', '改动', '构建']) {
      expect(find.text(label), findsOneWidget, reason: '宽屏下 $label 页签可切');
    }

    // 宽屏右栏默认落在第一个辅助页签（试用），显示诚实空态。
    expect(find.byKey(const ValueKey('task-work-empty-试用')), findsOneWidget);
  });
}
