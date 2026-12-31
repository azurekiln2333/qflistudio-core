import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/shell/side_stack.dart';
import 'package:qfli_studio_core/widgets/material_symbols.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';

import 'support/symbol_finder.dart';

import 'support/fake_harness_host.dart';

Widget _host(Widget child, {Size size = const Size(1200, 800)}) => MaterialApp(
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

void main() {
  group('SideStackOverlay', () {
    testWidgets('shows the button, no panel until tapped', (tester) async {
      await tester.pumpWidget(_host(const SideStackOverlay(hub: null)));
      await tester.pumpAndSettle();
      expect(find.byKey(SideStackOverlay.buttonKey), findsOneWidget);
      expect(find.byKey(SideStackOverlay.panelKey), findsNothing);
      expect(find.byKey(SideStack.stackKey), findsNothing);
    });

    testWidgets('tapping the button opens the panel, toggle closes it', (
      tester,
    ) async {
      await tester.pumpWidget(_host(const SideStackOverlay(hub: null)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SideStackOverlay.buttonKey));
      await tester.pump();
      expect(find.byKey(SideStackOverlay.panelKey), findsOneWidget);
      expect(find.byKey(SideStack.stackKey), findsOneWidget);
      // No hub: only the empty progress card.
      expect(find.text('No active task'), findsOneWidget);
      // The stack's own toggle closes the overlay.
      await tester.tap(findSymbol(MaterialSymbols.chevronRight));
      await tester.pump();
      expect(find.byKey(SideStackOverlay.panelKey), findsNothing);
    });

    testWidgets('button shows the running session count', (tester) async {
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
          fakeSession(
            hostId: 'local',
            id: 's2',
            title: 'Idle chat',
            status: HarnessSessionStatus.idle,
          ),
        ],
      );
      final hub = HarnessHub(hosts: [host], desktop: true);
      addTearDown(hub.dispose);
      hub.listenAll();
      await tester.pumpWidget(_host(SideStackOverlay(hub: hub)));
      await tester.pumpAndSettle();
      // Only the working session counts.
      expect(find.text('1'), findsOneWidget);
      // Open the panel: the progress card is the working session (the old
      // per-session list is gone), and the hosts card lists the device.
      await tester.tap(find.byKey(SideStackOverlay.buttonKey));
      await tester.pump();
      expect(find.text('Fix the build'), findsOneWidget);
      expect(find.text('Idle chat'), findsNothing);
      expect(find.text('Where it runs'), findsOneWidget);
    });

    testWidgets('panel rows open the session and close the panel', (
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
        ],
      );
      final hub = HarnessHub(hosts: [host], desktop: true);
      addTearDown(hub.dispose);
      hub.listenAll();
      HarnessSessionInfo? opened;
      await tester.pumpWidget(
        _host(
          SideStackOverlay(
            hub: hub,
            onOpenSession: (session) => opened = session,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SideStackOverlay.buttonKey));
      await tester.pump();
      expect(find.byKey(SideStackOverlay.panelKey), findsOneWidget);
      // The progress card's title row toggles collapse; the session opens
      // from the card body (the stage line).
      await tester.tap(find.text('Idle'));
      await tester.pump();
      expect(opened?.id, 's1');
      expect(find.byKey(SideStackOverlay.panelKey), findsNothing);
    });

    testWidgets('no count when nothing is running', (tester) async {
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
        ],
      );
      final hub = HarnessHub(hosts: [host], desktop: true);
      addTearDown(hub.dispose);
      hub.listenAll();
      await tester.pumpWidget(_host(SideStackOverlay(hub: hub)));
      await tester.pumpAndSettle();
      expect(find.text('1'), findsNothing);
      expect(find.text('0'), findsNothing);
    });
  });
}
