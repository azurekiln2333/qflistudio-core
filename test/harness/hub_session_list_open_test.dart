// HubSessionGroups 默认打开行为的 widget 测试。
//
// 需求：会话列表的「正常打开」接入 TaskWorkPage（普通会话详情入口），且只接
// 真实 HarnessHub 会话。外层提供了 onSelect 的场景（如 editor_page 的
// `_openHubSession`）行为完全不变——终端、关闭、旧会话操作都由外层详情视图
// 保留，本文件不碰。只有外层没给 onSelect 时，列表行才默认 push 一个
// TaskWorkPage。
//
// 本地不执行测试（brief 规定），交给云端 CI。全文件用固定帧 [_settle]，不用
// 会一直转圈的 pumpAndSettle。

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/harness/ui/hub_chat_view.dart';
import 'package:qfli_studio_core/harness/ui/hub_session_list.dart';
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

Future<void> _settle(WidgetTester tester) async {
  for (var frame = 0; frame < 12; frame++) {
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
      HarnessHub(hosts: [local], desktop: true, initialHostId: 'local');

  /// main 的 HarnessHub 按需订阅会话列表：订阅后等首帧，分组才可见。
  Future<void> loadSessions(WidgetTester tester, HarnessHub hub) async {
    hub.ensureListening('local');
    await tester.pump();
  }

  testWidgets('tapping a row with no onSelect opens TaskWorkPage', (
    tester,
  ) async {
    final hub = buildHub();
    addTearDown(hub.dispose);
    await tester.pump();
    await loadSessions(tester, hub);
    await tester.pumpWidget(_wrap(HubSessionGroups(hub: hub)));
    await _settle(tester);

    // 行是可点的（默认打开），点开普通会话详情。
    await tester.tap(find.byKey(const ValueKey('hub-session-local-l1')));
    await _settle(tester);

    expect(find.byType(TaskWorkPage), findsOneWidget, reason: '默认打开一件事工作页');
    expect(find.byType(HubChatView), findsOneWidget, reason: '详情里接真实会话对话');
    // 唯一有真实数据的页签是对话；试用/改动/构建的契约未定，不露入口。
    expect(find.text('对话'), findsNothing, reason: '单页签不画页签栏');
    expect(find.byType(TabBar), findsNothing);
    for (final tab in ['试用', '改动', '构建']) {
      expect(find.text(tab), findsNothing, reason: '$tab 页签不露入口');
    }
  });

  testWidgets('default-opened TaskWorkPage drives the real session', (
    tester,
  ) async {
    // 捕获 hub.openSession 返回的真实 handle，验证默认打开驱动的是它。
    FakeSessionHandle? captured;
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
        captured = FakeSessionHandle(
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
        return captured!;
      },
    );
    addTearDown(host.dispose);

    final hub = HarnessHub(
      hosts: [host],
      desktop: true,
      initialHostId: 'local',
    );
    addTearDown(hub.dispose);
    await tester.pump();
    hub.ensureListening('local');
    await tester.pump();
    await tester.pumpWidget(_wrap(HubSessionGroups(hub: hub)));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('hub-session-local-l1')));
    await _settle(tester);

    // 真实发一条消息，走真实会话 handle。
    await tester.enterText(
      find.byKey(const ValueKey('hub-composer-input')),
      '跑一下测试',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('hub-composer-send')));
    await _settle(tester);

    expect(captured, isNotNull);
    expect(captured!.prompts, contains('跑一下测试'));
  });

  testWidgets('a provided onSelect still wins (existing behavior preserved)', (
    tester,
  ) async {
    final hub = buildHub();
    addTearDown(hub.dispose);
    await tester.pump();
    await loadSessions(tester, hub);

    HarnessSessionInfo? selected;
    await tester.pumpWidget(
      _wrap(HubSessionGroups(hub: hub, onSelect: (s) => selected = s)),
    );
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('hub-session-local-l1')));
    await _settle(tester);

    // 外层给了 onSelect：走外层回调，不 push TaskWorkPage。现有终端/关闭行为
    // 由外层详情视图保留，这里不动。
    expect(selected?.id, 'l1');
    expect(find.byType(TaskWorkPage), findsNothing);
  });
}
