import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/shell/side_stack.dart';
import 'package:qfli_studio_core/widgets/material_symbols.dart';

import 'support/symbol_finder.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';

import 'support/fake_harness_host.dart';

Widget _host(Widget child, {Size size = const Size(1400, 800)}) => MaterialApp(
  localizationsDelegates: const [
    StudioLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: StudioLocalizations.supportedLocales,
  theme: WorkbenchTheme.from(
    ThemeData(useMaterial3: true),
    formFactor: AppFormFactor.desktop,
  ),
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(size: size),
      child: SizedBox(width: size.width, height: size.height, child: child),
    ),
  ),
);

HarnessHub _hub(List<HarnessHost> hosts) =>
    HarnessHub(hosts: hosts, desktop: true);

void main() {
  group('SideStack', () {
    testWidgets('visible shows 292 wide panel with the no-data card', (
      tester,
    ) async {
      await tester.pumpWidget(_host(SideStack(visible: true, onToggle: () {})));
      await tester.pumpAndSettle();
      expect(find.byKey(SideStack.stackKey), findsOneWidget);
      // The 292 width is the panel's own contract; the workbench lays it out
      // in a Row, so the constant is what the width assertion can pin.
      expect(SideStack.width, 292);
      // With no hub, only the empty progress card renders. The removed
      // hard-coded 「这台电脑」「没上线」「线上」 strings must not come back.
      expect(find.text('No active task'), findsOneWidget);
      expect(find.text('This computer'), findsNothing);
      expect(find.text('Not deployed'), findsNothing);
      expect(find.text('Live'), findsNothing);
      expect(find.text('Running'), findsNothing);
      expect(find.text('Where it runs'), findsNothing);
      // No Running/Where-it-runs cards: no card-region ListView either (the
      // empty card's own scrolling ListView is the only one present).
      expect(find.byType(ListView), findsOneWidget);
    });

    testWidgets('hub with no sessions still shows only the empty card', (
      tester,
    ) async {
      final hub = _hub([
        FakeHarnessHost(
          id: 'local',
          label: 'This PC',
          kind: HarnessHostKind.local,
        ),
      ]);
      addTearDown(hub.dispose);
      await tester.pumpWidget(
        _host(SideStack(visible: true, onToggle: () {}, hub: hub)),
      );
      await tester.pumpAndSettle();
      expect(find.text('No active task'), findsOneWidget);
      expect(find.text('Running'), findsNothing);
      expect(find.text('Where it runs'), findsNothing);
      expect(find.byType(ListView), findsOneWidget);
    });

    testWidgets('idle sessions stay listed but do not count as active', (
      tester,
    ) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: 'This PC',
        kind: HarnessHostKind.local,
        initialSessions: [
          fakeSession(
            hostId: 'local',
            id: 's1',
            title: 'Idle chat',
            status: HarnessSessionStatus.idle,
          ),
          fakeSession(
            hostId: 'local',
            id: 's2',
            title: 'Another idle chat',
            status: HarnessSessionStatus.idle,
          ),
        ],
      );
      final hub = _hub([host]);
      addTearDown(hub.dispose);
      hub.listenAll();
      await tester.pumpWidget(
        _host(SideStack(visible: true, onToggle: () {}, hub: hub)),
      );
      // The status dots animate (idle dot included), so a bounded pump
      // replaces pumpAndSettle.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // Idle sessions are no longer dropped: both stay in the Running card,
      // they just do not count toward the active summary.
      expect(find.text('Running'), findsOneWidget);
      expect(find.text('Idle chat'), findsOneWidget);
      expect(find.text('Another idle chat'), findsOneWidget);
      expect(find.text('0 of 2 active'), findsOneWidget);
      expect(find.text('No active task'), findsNothing);
    });

    testWidgets('idle sessions stay listed and tap opens them', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: 'This PC',
        kind: HarnessHostKind.local,
        initialSessions: [
          fakeSession(
            hostId: 'local',
            id: 's1',
            title: 'Idle chat',
            status: HarnessSessionStatus.idle,
          ),
          fakeSession(
            hostId: 'local',
            id: 's2',
            title: 'Busy chat',
            status: HarnessSessionStatus.working,
          ),
        ],
      );
      final hub = _hub([host]);
      addTearDown(hub.dispose);
      hub.listenAll();
      HarnessSessionInfo? opened;
      await tester.pumpWidget(
        _host(
          SideStack(
            visible: true,
            onToggle: () {},
            hub: hub,
            onOpenSession: (session) => opened = session,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // The idle session is not dropped from the panel.
      expect(find.text('Running'), findsOneWidget);
      expect(find.text('Idle chat'), findsOneWidget);
      expect(find.text('Busy chat'), findsOneWidget);
      // Idle sessions are clickable: tapping returns the session info.
      await tester.tap(find.text('Idle chat'));
      await tester.pump();
      expect(opened?.id, 's1');
    });

    testWidgets('sessions sort working first, idle after', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: 'This PC',
        kind: HarnessHostKind.local,
        initialSessions: [
          fakeSession(
            hostId: 'local',
            id: 's1',
            title: 'Idle one',
            status: HarnessSessionStatus.idle,
          ),
          fakeSession(
            hostId: 'local',
            id: 's2',
            title: 'Working one',
            status: HarnessSessionStatus.working,
          ),
        ],
      );
      final hub = _hub([host]);
      addTearDown(hub.dispose);
      hub.listenAll();
      await tester.pumpWidget(
        _host(SideStack(visible: true, onToggle: () {}, hub: hub)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final idle = tester.getCenter(find.text('Idle one'));
      final working = tester.getCenter(find.text('Working one'));
      expect(working.dy, lessThan(idle.dy));
      // Active/total summary: one working of two listed.
      expect(find.text('1 of 2 active'), findsOneWidget);
    });

    testWidgets('working sessions render the Running card with host names', (
      tester,
    ) async {
      final local = FakeHarnessHost(
        id: 'local',
        label: 'This PC',
        kind: HarnessHostKind.local,
        initialSessions: [
          fakeSession(
            hostId: 'local',
            id: 's1',
            title: 'Fix the build',
            status: HarnessSessionStatus.working,
          ),
        ],
      );
      final vps = FakeHarnessHost(
        id: 'vps',
        label: 'My VPS',
        kind: HarnessHostKind.remote,
        initialSessions: [
          fakeSession(
            hostId: 'vps',
            id: 's2',
            title: 'Deploy preview',
            status: HarnessSessionStatus.working,
          ),
          fakeSession(
            hostId: 'vps',
            id: 's3',
            title: 'Old chat',
            status: HarnessSessionStatus.done,
          ),
        ],
      );
      final hub = _hub([local, vps]);
      addTearDown(hub.dispose);
      hub.listenAll();
      await tester.pumpWidget(
        _host(SideStack(visible: true, onToggle: () {}, hub: hub)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Running'), findsOneWidget);
      expect(find.text('Fix the build'), findsOneWidget);
      expect(find.text('Deploy preview'), findsOneWidget);
      // The done session stays listed instead of disappearing.
      expect(find.text('Old chat'), findsOneWidget);
      // 2 working of 3 listed sessions across both hosts.
      expect(find.text('2 of 3 active'), findsOneWidget);
      // Both hosts appear under Where it runs: 「This PC」 has one working
      // agent; 「My VPS」 has one working agent (the done session does not
      // count as an agent). Host names also label each session row, so the
      // text appears once per row plus once in the host card.
      expect(find.text('Where it runs'), findsOneWidget);
      expect(find.text('This PC'), findsWidgets);
      expect(find.text('My VPS'), findsWidgets);
      expect(find.text('1 agent'), findsNWidgets(2));
      // Real data present: the empty card is not rendered.
      expect(find.text('No active task'), findsNothing);
    });

    testWidgets('offline host shows its state label in Where it runs', (
      tester,
    ) async {
      final host = FakeHarnessHost(
        id: 'vps',
        label: 'My VPS',
        kind: HarnessHostKind.remote,
        initialState: HarnessHostState.offline,
        initialSessions: [
          fakeSession(
            hostId: 'vps',
            id: 's1',
            title: 'Queued task',
            status: HarnessSessionStatus.working,
          ),
        ],
      );
      final hub = _hub([host]);
      addTearDown(hub.dispose);
      hub.listenAll();
      await tester.pumpWidget(
        _host(SideStack(visible: true, onToggle: () {}, hub: hub)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('My VPS'), findsWidgets);
      expect(find.text('Offline'), findsOneWidget);
    });

    testWidgets('list updates when a session stops working', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: 'This PC',
        kind: HarnessHostKind.local,
        initialSessions: [
          fakeSession(
            hostId: 'local',
            id: 's1',
            title: 'Fix the build',
            status: HarnessSessionStatus.working,
          ),
        ],
      );
      final hub = _hub([host]);
      addTearDown(hub.dispose);
      hub.listenAll();
      await tester.pumpWidget(
        _host(SideStack(visible: true, onToggle: () {}, hub: hub)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Fix the build'), findsOneWidget);
      host.emitSessions([
        fakeSession(
          hostId: 'local',
          id: 's1',
          title: 'Fix the build',
          status: HarnessSessionStatus.done,
        ),
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // The finished session stays listed; the done dot keeps its color, so
      // a bounded pump stands in for pumpAndSettle here as well.
      expect(find.text('Fix the build'), findsOneWidget);
      expect(find.text('No active task'), findsNothing);
    });

    testWidgets('hidden shows toggle button only', (tester) async {
      await tester.pumpWidget(
        _host(SideStack(visible: false, onToggle: () {})),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(SideStack.stackKey), findsNothing);
      expect(find.byKey(SideStack.toggleKey), findsOneWidget);
    });

    testWidgets('toggle button calls onToggle', (tester) async {
      var toggled = 0;
      await tester.pumpWidget(
        _host(SideStack(visible: false, onToggle: () => toggled++)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SideStack.toggleKey));
      expect(toggled, 1);
    });

    testWidgets('unbounded-height host falls back to natural height', (
      tester,
    ) async {
      // 无界高度宿主（可滚动容器）：Expanded/Flexible 与卡内 ListView 不能
      // 在 performLayout/paint 抛断言，退回自然高度（PR #33 run 52623453853
      // screenshots 红的回归）。
      final local = FakeHarnessHost(
        id: 'local',
        label: 'This PC',
        kind: HarnessHostKind.local,
        initialSessions: [
          fakeSession(
            hostId: 'local',
            id: 's1',
            title: 'Fix the build',
            status: HarnessSessionStatus.working,
          ),
        ],
      );
      final vps = FakeHarnessHost(
        id: 'vps',
        label: 'My VPS',
        kind: HarnessHostKind.remote,
        initialSessions: [
          fakeSession(
            hostId: 'vps',
            id: 's2',
            title: 'Deploy preview',
            status: HarnessSessionStatus.working,
          ),
        ],
      );
      final hub = _hub([local, vps]);
      addTearDown(hub.dispose);
      hub.listenAll();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            StudioLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: StudioLocalizations.supportedLocales,
          theme: WorkbenchTheme.from(
            ThemeData(useMaterial3: true),
            formFactor: AppFormFactor.desktop,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: SideStack(visible: true, onToggle: () {}, hub: hub),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      expect(find.text('Running'), findsOneWidget);
      expect(find.text('Fix the build'), findsOneWidget);
      expect(find.text('Where it runs'), findsOneWidget);
    });

    testWidgets('cards split the column height flexibly and scroll inside', (
      tester,
    ) async {
      // Many sessions and hosts: neither list may stretch the column; each
      // card region takes a flex share of the available height and scrolls
      // its own overflow inside the region.
      final sessions = <HarnessSessionInfo>[
        for (var i = 0; i < 20; i++)
          fakeSession(
            hostId: 'local',
            id: 's$i',
            title: 'Task $i',
            status: HarnessSessionStatus.working,
          ),
      ];
      final hosts = <HarnessHost>[
        for (var i = 0; i < 6; i++)
          FakeHarnessHost(
            id: 'h$i',
            label: 'Host $i',
            kind: HarnessHostKind.remote,
          ),
      ];
      final local = FakeHarnessHost(
        id: 'local',
        label: 'This PC',
        kind: HarnessHostKind.local,
        initialSessions: sessions,
      );
      final hub = _hub([local, ...hosts]);
      addTearDown(hub.dispose);
      hub.listenAll();
      // 默认测试视图只有 800×600，Scaffold body 会把宿主 SizedBox 压到
      // 600 高；要让面板真的拿到 800 高必须放大测试视图本身。
      tester.view.physicalSize = const Size(1400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        _host(SideStack(visible: true, onToggle: () {}, hub: hub)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Running'), findsOneWidget);
      expect(find.text('Where it runs'), findsOneWidget);

      // The panel is 292 wide and 800 tall in this host; both card regions
      // stay inside it instead of one list filling the whole column.
      final stackSize = tester.getSize(find.byKey(SideStack.stackKey));
      expect(stackSize.height, 800);
      final runningBottom = tester.getBottomLeft(find.text('Running')).dy;
      final hostsTop = tester.getTopLeft(find.text('Where it runs')).dy;
      expect(runningBottom, lessThan(hostsTop));
      expect(hostsTop, lessThan(800));
      // Each card region holds its own scrollable list (regions scroll
      // internally rather than the whole column scrolling).
      expect(find.byType(ListView), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('collapse button calls onToggle', (tester) async {
      var toggled = 0;
      await tester.pumpWidget(
        _host(SideStack(visible: true, onToggle: () => toggled++)),
      );
      await tester.pumpAndSettle();
      await tester.tap(findSymbol(MaterialSymbols.chevronRight));
      expect(toggled, 1);
    });

    testWidgets('header title ellipsizes at 200% text scale', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(_host(SideStack(visible: true, onToggle: () {})));
      await tester.pumpAndSettle();
      // 「Progress」appears in the header and on the empty card; the header
      // one carries the key and is the one the scale contract pins.
      final header = find.byKey(const ValueKey('side-stack-title'));
      expect(header, findsOneWidget);
      final title = tester.widget<Text>(header);
      expect(title.maxLines, 1);
      expect(title.overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
    });

    testWidgets('cards use 8 radius and no gradient', (tester) async {
      await tester.pumpWidget(_host(SideStack(visible: true, onToggle: () {})));
      await tester.pumpAndSettle();
      final containers = tester.widgetList<Container>(
        find.descendant(
          of: find.byKey(SideStack.stackKey),
          matching: find.byType(Container),
        ),
      );
      for (final container in containers) {
        final decoration = container.decoration;
        if (decoration is BoxDecoration) {
          expect(decoration.gradient, isNull);
          if (decoration.borderRadius != null) {
            expect(decoration.borderRadius, BorderRadius.circular(8));
          }
        }
      }
    });
  });
}
