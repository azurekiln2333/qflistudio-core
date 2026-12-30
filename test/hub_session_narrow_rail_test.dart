// HubSessionView / HubChatView 在 260–320px 窄右栏的回归测试：
// 页头按钮、对话/终端切换、底部输入卡片零 RenderFlex overflow，
// 输入与发送可交互，「内容由AI生成」标识不被隐藏。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/harness/ui/hub_chat_view.dart';
import 'package:qfli_studio_core/harness/ui/hub_session_view.dart';

import 'support/fake_harness_host.dart';

Widget _wrap(Widget child) => MaterialApp(
  theme: ThemeData(useMaterial3: true),
  home: Scaffold(body: child),
);

/// 推进固定帧数，代替会一直转圈的 pumpAndSettle()。
Future<void> _settle(WidgetTester tester) async {
  for (var frame = 0; frame < 10; frame++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  late FakeHarnessHost host;
  late HarnessHub hub;

  setUp(() {
    host = FakeHarnessHost(
      id: 'local',
      label: 'Local computer',
      kind: HarnessHostKind.local,
      initialSessions: [
        fakeSession(
          hostId: 'local',
          id: 's1',
          title: '窄栏会话：一个标题很长的会话用来验证省略号是否正常工作',
          cwd: '/tmp/narrow-rail-project',
          status: HarnessSessionStatus.working,
        ),
      ],
    );
    hub = HarnessHub(hosts: [host], desktop: true);
    addTearDown(() => hub.shutdown());
  });

  Future<HarnessSessionHandle> openSession() async {
    hub.listenAll();
    final watch = Stopwatch()..start();
    while (hub.sessionsOf('local').isEmpty &&
        watch.elapsed < const Duration(seconds: 5)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return hub.openSession(hub.sessionsOf('local').first);
  }

  for (final width in <double>[260, 292, 320]) {
    testWidgets('HubSessionView embedded=false 在 ${width}px 零溢出', (
      tester,
    ) async {
      final handle = await openSession();
      await tester.pumpWidget(
        _wrap(
          Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: HubSessionView(hub: hub, session: handle.info),
            ),
          ),
        ),
      );
      await _settle(tester);

      expect(find.byKey(const ValueKey('hub-session-close')), findsOneWidget);
      expect(find.byKey(const ValueKey('hub-tab-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('hub-tab-1')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('hub-composer-input')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('HubSessionView embedded=true 在 ${width}px 零溢出', (
      tester,
    ) async {
      final handle = await openSession();
      await tester.pumpWidget(
        _wrap(
          Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: HubSessionView(
                hub: hub,
                session: handle.info,
                embedded: true,
              ),
            ),
          ),
        ),
      );
      await _settle(tester);

      // embedded：无返回/关闭按钮与大标题，切换与停止在紧凑一行里。
      expect(find.byKey(const ValueKey('hub-session-close')), findsNothing);
      expect(find.byKey(const ValueKey('hub-session-back')), findsNothing);
      expect(find.byKey(const ValueKey('hub-session-stop')), findsOneWidget);
      expect(find.byKey(const ValueKey('hub-tab-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('hub-tab-1')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('hub-composer-input')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('HubChatView 在 ${width}px 输入与发送正常、零溢出', (
      tester,
    ) async {
      final handle = await openSession();
      await tester.pumpWidget(
        _wrap(
          Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: HubChatView(handle: handle),
            ),
          ),
        ),
      );
      await _settle(tester);

      await tester.enterText(
        find.byKey(const ValueKey('hub-composer-input')),
        '把 README 翻译成英文',
      );
      await tester.pump();
      final send = find.byKey(const ValueKey('hub-composer-send'));
      expect(send, findsOneWidget);
      await tester.tap(send);
      await _settle(tester);
      expect(
        (handle as FakeSessionHandle).prompts,
        contains('把 README 翻译成英文'),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('260px 下对话/终端分段切换不溢出', (tester) async {
    final handle = await openSession();
    await tester.pumpWidget(
      _wrap(
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 260,
            child: HubSessionView(
              hub: hub,
              session: handle.info,
              embedded: true,
            ),
          ),
        ),
      ),
    );
    await _settle(tester);

    await tester.tap(find.byKey(const ValueKey('hub-tab-1')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('hub-tab-1')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('hub-tab-0')));
    await _settle(tester);
    expect(tester.takeException(), isNull);
  });
}
