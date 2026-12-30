import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/shell/side_stack.dart';
import 'package:qfli_studio_core/shell/side_stack_section_card.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';
import 'package:qfli_studio_core/widgets/material_symbols.dart';

import 'support/fake_harness_host.dart';
import 'support/symbol_finder.dart';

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
      expect(find.text('Where it runs'), findsNothing);
      // No Running/Where-it-runs cards: no card-region scrollable either (the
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
      expect(find.text('Where it runs'), findsNothing);
      expect(find.byType(ListView), findsOneWidget);
    });

    testWidgets('progress card shows the top session with its current stage', (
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
            title: 'Busy chat',
            status: HarnessSessionStatus.working,
            cwd: '/work/list',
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
      // The status dot pulses, so a bounded pump replaces pumpAndSettle.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // The progress card is the working session (sorts first), titled by the
      // session itself; the old full Running list is gone.
      expect(find.text('Busy chat'), findsOneWidget);
      expect(find.text('Idle chat'), findsNothing);
      expect(find.text('Running'), findsNothing);
      // Current stage row with real data only: status label, project dir.
      expect(find.text('Working'), findsOneWidget);
      expect(find.text('list'), findsOneWidget);
      expect(find.text('No active task'), findsNothing);
      // Tapping the card body jumps to that session (the title row toggles
      // collapse instead, so the tap lands on the stage line).
      await tester.tap(find.text('Working'));
      await tester.pump();
      expect(opened?.id, 's2');
    });

    testWidgets('progress card stage follows the session status', (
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
      expect(find.text('Working'), findsOneWidget);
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
      // The stage row updates with the real status instead of dropping the
      // card; the done stage keeps the card out of the empty state.
      expect(find.text('Done'), findsOneWidget);
      expect(find.text('Fix the build'), findsOneWidget);
      expect(find.text('No active task'), findsNothing);
    });

    testWidgets('hosts card lists devices with their state', (tester) async {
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
        initialState: HarnessHostState.offline,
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
        _host(SideStack(visible: true, onToggle: () {}, hub: hub)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Where it runs'), findsOneWidget);
      expect(find.text('This PC'), findsOneWidget);
      expect(find.text('My VPS'), findsOneWidget);
      expect(find.text('Offline'), findsOneWidget);
      // Online host shows the working agent count.
      expect(find.text('1 agent'), findsOneWidget);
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
      // 无界高度宿主（可滚动容器）：Flexible 与卡内列表不能在
      // performLayout/paint 抛断言，退回自然高度（PR #33 run 52623453853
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
      final hub = _hub([local]);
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
      expect(find.text('Fix the build'), findsOneWidget);
      expect(find.text('Where it runs'), findsOneWidget);
    });

    testWidgets('expanded cards stay inside the column and scroll inside', (
      tester,
    ) async {
      // Many hosts: the hosts card must not stretch the whole column; each
      // expanded card is capped by the allocation and scrolls its own
      // overflow inside the card.
      final sessions = <HarnessSessionInfo>[
        fakeSession(
          hostId: 'local',
          id: 's1',
          title: 'Fix the build',
          status: HarnessSessionStatus.working,
        ),
      ];
      final hosts = <HarnessHost>[
        for (var i = 0; i < 10; i++)
          FakeHarnessHost(
            id: 'h$i',
            label: 'Host $i',
            kind: HarnessHostKind.remote,
            initialSessions: [
              fakeSession(
                hostId: 'h$i',
                id: 'hs$i',
                title: 'Remote task $i',
                status: HarnessSessionStatus.working,
              ),
            ],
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
      expect(find.text('Where it runs'), findsOneWidget);

      // The panel is 292 wide and 800 tall in this host; both cards stay
      // inside it, the hosts card is capped below the full column height.
      final stackSize = tester.getSize(find.byKey(SideStack.stackKey));
      expect(stackSize.height, 800);
      final progressBottom = tester
          .getBottomLeft(find.byKey(SideStackSectionCard.cardKey('progress')))
          .dy;
      final hostsTop = tester
          .getTopLeft(find.byKey(SideStackSectionCard.cardKey('hosts')))
          .dy;
      final hostsBottom = tester
          .getBottomLeft(find.byKey(SideStackSectionCard.cardKey('hosts')))
          .dy;
      expect(progressBottom, lessThan(hostsTop));
      expect(hostsBottom, lessThanOrEqualTo(800));
      // Hosts card is capped: 10 hosts at 44px each exceed its max, so the
      // card stays shorter than the whole column and scrolls inside.
      expect(hostsBottom - hostsTop, lessThan(700));
      expect(tester.takeException(), isNull);
    });

    testWidgets('an expanded card with short content shrinks below its max', (
      tester,
    ) async {
      // 一个设备的「在哪跑」内容很短：卡按内容收缩到自己的 max 以下，
      // 剩下的留白在卡下面，不被列表撑满。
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
      tester.view.physicalSize = const Size(1400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        _host(SideStack(visible: true, onToggle: () {}, hub: hub)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final hostsTop = tester
          .getTopLeft(find.byKey(SideStackSectionCard.cardKey('hosts')))
          .dy;
      final hostsBottom = tester
          .getBottomLeft(find.byKey(SideStackSectionCard.cardKey('hosts')))
          .dy;
      // hosts max 300：一个设备的卡按内容收缩，远比 max 矮。
      expect(hostsBottom - hostsTop, lessThan(300));
      expect(hostsBottom, lessThan(800));
      expect(tester.takeException(), isNull);
    });

    testWidgets('200% text scale: minimum-height cards do not overflow', (
      tester,
    ) async {
      // 文字放大 2 倍时标题行变高：分配器按 textScaler 抬高每卡 min，
      // 卡内标题自然排版、正文只拿剩下的高度，任何卡都不报溢出。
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
      tester.view.physicalSize = const Size(1400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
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
            body: MediaQuery(
              data: const MediaQueryData(
                size: Size(1400, 800),
                textScaler: TextScaler.linear(2.0),
              ),
              child: SizedBox(
                width: 1400,
                height: 800,
                child: SideStack(visible: true, onToggle: () {}, hub: hub),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(SideStackSectionCard.cardKey('hosts')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('card title row collapses and expands with animation', (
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
            title: 'Fix the build',
            status: HarnessSessionStatus.working,
          ),
        ],
      );
      final hub = _hub([host]);
      addTearDown(hub.dispose);
      hub.listenAll();
      tester.view.physicalSize = const Size(1400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        _host(SideStack(visible: true, onToggle: () {}, hub: hub)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Where it runs'), findsOneWidget);
      expect(find.text('This PC'), findsOneWidget);

      // 收起「在哪跑」：只剩标题行，设备行消失；高度明显变矮。
      final before = tester.getSize(
        find.byKey(SideStackSectionCard.cardKey('hosts')),
      );
      await tester.tap(find.byKey(SideStackSectionCard.toggleKey('hosts')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Where it runs'), findsOneWidget);
      expect(find.text('This PC'), findsNothing);
      final after = tester.getSize(
        find.byKey(SideStackSectionCard.cardKey('hosts')),
      );
      expect(after.height, lessThan(before.height));

      // 再点一次展开：设备行回来。
      await tester.tap(find.byKey(SideStackSectionCard.toggleKey('hosts')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('This PC'), findsOneWidget);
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

  group('allocateSideCardHeights', () {
    const progress = SideStackCardSpec(
      id: 'progress',
      minHeight: 120,
      maxHeight: 320,
      weight: 3,
    );
    const hosts = SideStackCardSpec(
      id: 'hosts',
      minHeight: 100,
      maxHeight: 300,
      weight: 2,
    );

    test('splits by weight when nothing clamps', () {
      final heights = allocateSideCardHeights(500, [progress, hosts]);
      expect(heights[0], closeTo(300, 0.01));
      expect(heights[1], closeTo(200, 0.01));
    });

    test('clamps at max and redistributes the leftover', () {
      const git = SideStackCardSpec(
        id: 'git',
        minHeight: 110,
        maxHeight: 240,
        weight: 1,
      );
      const files = SideStackCardSpec(
        id: 'files',
        minHeight: 160,
        maxHeight: 460,
        weight: 3,
      );
      // 700 按 1:3 分是 175/525；files 卡到 max 460，省下的 65 二次分给
      // 还没到 max 的 git，git 长到自己的 max 240。
      final heights = allocateSideCardHeights(700, [git, files]);
      expect(heights[0], 240);
      expect(heights[1], 460);
    });

    test('a single card never exceeds its own max', () {
      final heights = allocateSideCardHeights(800, [hosts]);
      expect(heights.single, 300);
    });

    test('gives the mins untouched when the mins do not fit', () {
      // min 总和 220 放不下：不再等比缩（缩了卡内标题都放不下），
      // 按 min 原样给，多出来的高度由外层栏滚动兜住（t1h 2026-12-30）。
      final heights = allocateSideCardHeights(150, [progress, hosts]);
      expect(heights[0], 120);
      expect(heights[1], 100);
    });

    test('mins scaled up by the text scaler still exceed and stay whole', () {
      // 文字放大 2 倍：每卡 min 抬到 28 + 24×2 = 76 起步。两张卡的 min
      // （120 与 100）本来就超过 76，之和 220 在 100 内放不下时仍按
      // min 原样给，不缩不裁标题。
      final heights = allocateSideCardHeights(
        100,
        [progress, hosts],
        textScaler: 2.0,
      );
      expect(heights[0], 120);
      expect(heights[1], 100);
    });

    test('empty and non-positive inputs stay safe', () {
      expect(allocateSideCardHeights(500, const []), isEmpty);
      expect(allocateSideCardHeights(0, [hosts]), [0.0]);
      expect(allocateSideCardHeights(-10, [hosts]), [0.0]);
    });
  });
}
