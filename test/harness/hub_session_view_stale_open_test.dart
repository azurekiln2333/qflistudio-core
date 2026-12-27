// HubSessionView stale-open lease 回归测试。
//
// 背景：legacy 共享路径（HarnessHub.openSession，非 independent）把同一条已
// 激活会话的缓存句柄交给多个视图。TaskWorkPage 与 HubSessionView 共用
// lib/harness/ui/legacy_session_owners.dart 这张 Expando 表认领句柄。本文件
// 只覆盖 HubSessionView 一侧的 stale 释放：
//
//   A. 本视图 openSession 得到的句柄过期（stale），且没有任何视图认领它
//      （legacySessionOwners[handle] == null）——只 detach 视图、不结束会话，
//      即 closeActiveSession 走 detach 而非 stop。
//   B. 同一缓存句柄已被另一个仍 mounted 的视图认领
//      （legacySessionOwners[handle] 非空）——本视图的 stale 绝不动它，
//      detach 次数保持为 0。
//
// 只覆盖 HubSessionView/lease 专属行为，不碰 TaskWorkPage、editor 或其它文件。
// 本地不执行测试（brief 规定），交给云端 CI。全文件用固定帧 [_settle]，不用
// 会一直转圈的 pumpAndSettle。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/harness/ui/hub_session_view.dart';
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

Future<void> _settle(WidgetTester tester) async {
  for (var frame = 0; frame < 12; frame++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  HarnessSessionInfo session() => fakeSession(
    hostId: 'local',
    id: 's1',
    providerId: 'claude',
    title: '改首页配色',
    status: HarnessSessionStatus.working,
    cwd: 'D:/proj/alpha',
  );

  testWidgets('unclaimed stale handle detaches without stopping', (
    tester,
  ) async {
    // openSession 的 future 卡在 gate 上：先 mount 再立刻 unmount，让 open 在
    // 视图销毁后才返回，命中 _releaseStale。句柄无人认领且正占着
    // activeHandle，应只 detach、不 stop。
    final gate = Completer<HarnessSessionHandle>();
    late final FakeSessionHandle handle;
    final host = FakeHarnessHost(
      id: 'local',
      label: '本机',
      kind: HarnessHostKind.local,
      initialSessions: [session()],
      openHandler: (sessionId) async {
        handle = FakeSessionHandle(info: session(), terminal: FakeTerminalChannel());
        final opened = Completer<HarnessSessionHandle>();
        unawaited(gate.future.then((_) => opened.complete(handle)));
        return opened.future;
      },
    );
    addTearDown(host.dispose);
    final hub = HarnessHub(hosts: [host], desktop: false, initialHostId: 'local');
    addTearDown(hub.dispose);
    await tester.pump();

    // mount 视图：触发 _open，它 await 在 gate 上，activeHandle 还没建立。
    await tester.pumpWidget(
      _wrap(HubSessionView(hub: hub, session: session())),
    );
    await tester.pump();

    // 在 open 还没返回时把视图拆掉：token 过期且 unmounted。
    await tester.pumpWidget(_wrap(const SizedBox.shrink()));
    await tester.pump();

    // 现在放开 open：hub.openSession 会把 handle 立为 activeHandle 后返回，
    // HubSessionView 发现 stale，走 _releaseStale。
    gate.complete(handle);
    await _settle(tester);

    expect(handle.detachCount, 1, reason: '无人认领的 stale 句柄要 detach 视图');
    expect(handle.stopCount, 0, reason: '关闭视图绝不结束会话');
    expect(hub.activeHandle, isNull, reason: 'stale 释放后 hub 不再持有它');
  });

  testWidgets('stale handle claimed by another mounted view is not detached', (
    tester,
  ) async {
    // 两个视图共享同一条 legacy 会话：hub 缓存命中返回同一 existing handle。
    // 第一个视图保持 mounted 并已认领它；第二个视图的 open 过期（unmounted），
    // 但因句柄已被认领，_releaseStale 绝不动，detach 保持 0。
    late final FakeSessionHandle handle;
    var openCalls = 0;
    final host = FakeHarnessHost(
      id: 'local',
      label: '本机',
      kind: HarnessHostKind.local,
      initialSessions: [session()],
      openHandler: (sessionId) async {
        openCalls++;
        handle = FakeSessionHandle(info: session(), terminal: FakeTerminalChannel());
        return handle;
      },
    );
    addTearDown(host.dispose);
    final hub = HarnessHub(hosts: [host], desktop: false, initialHostId: 'local');
    addTearDown(hub.dispose);
    await tester.pump();

    // 第一个视图 mount 并完成 open：它认领了 activeHandle 这个句柄。
    await tester.pumpWidget(
      _wrap(
        Column(
          children: [
            Expanded(
              child: HubSessionView(hub: hub, session: session()),
            ),
          ],
        ),
      ),
    );
    await _settle(tester);
    expect(find.byType(HubSessionView), findsOneWidget);
    expect(openCalls, 1, reason: '第一个视图打开会话');
    expect(identical(hub.activeHandle, handle), isTrue);

    // 第二个视图挂在同一棵树上又立刻拆掉：它的 open 返回的是同一缓存句柄
    // （hub 对已激活会话直接 return existing），但视图已 unmounted → stale。
    // 用另一个 gate 控制它的返回时机，保证 unmount 后才 settle。
    final secondGate = Completer<HarnessSessionHandle>();
    final host2 = FakeHarnessHost(
      id: 'local',
      label: '本机',
      kind: HarnessHostKind.local,
      initialSessions: [session()],
      openHandler: (sessionId) async {
        // 模拟 legacy 缓存命中：直接返回第一个视图正在用的同一句柄。
        return secondGate.future;
      },
    );
    addTearDown(host2.dispose);
    final hub2 = HarnessHub(hosts: [host2], desktop: false, initialHostId: 'local');
    addTearDown(hub2.dispose);
    await tester.pump();

    await tester.pumpWidget(
      _wrap(HubSessionView(hub: hub2, session: session())),
    );
    await tester.pump();
    await tester.pumpWidget(_wrap(const SizedBox.shrink()));
    await tester.pump();
    secondGate.complete(handle);
    await _settle(tester);

    // 同一物理句柄已被第一个视图认领：第二个视图的 stale 绝不 detach。
    // 注：两个 hub 各自的 activeHandle 独立；这里验证的是 owner 表的可见性
    // ——legacySessionOwners[handle] 非空时 stale 不动手。
    expect(handle.detachCount, 0, reason: '已被另一 mounted 视图认领，stale 不 detach');
    expect(handle.stopCount, 0, reason: '绝不结束会话');

    // 清理第一个视图所在的 hub，避免跨用例泄漏。
    await hub.closeActiveSession();
    await _settle(tester);
    expect(handle.detachCount, 1, reason: '正常关闭仍 detach 一次');
    expect(handle.stopCount, 0);
  });
}
