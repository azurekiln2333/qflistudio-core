import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/agents_index.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/layout/breakpoints.dart';
import 'package:qfli_studio_core/shell/side_stack.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';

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

void main() {
  group('SideStack', () {
    testWidgets('visible shows 292 wide panel with the no-data card', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(SideStack(visible: true, onToggle: () {})),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(SideStack.stackKey), findsOneWidget);
      expect(tester.getSize(find.byKey(SideStack.stackKey)).width, 292);
      // With no real running sessions, only the empty progress card renders.
      // The removed hard-coded 「这台电脑」「没上线」 strings must not come back.
      expect(find.text('No active task'), findsOneWidget);
      expect(find.text('This computer'), findsNothing);
      expect(find.text('Not deployed'), findsNothing);
      expect(find.text('Live'), findsNothing);
    });

    testWidgets('real running sessions render the running and where cards', (
      tester,
    ) async {
      AgentsIndexRow row(String id, String host) => AgentsIndexRow(
        session: HarnessSessionInfo(
          id: id,
          hostId: 'local',
          providerId: 'pi',
          title: 'Task $id',
          status: HarnessSessionStatus.working,
          capabilities: const {},
        ),
        hostLabel: host,
        hostKind: HarnessHostKind.local,
      );
      await tester.pumpWidget(
        _host(
          SideStack(
            visible: true,
            onToggle: () {},
            running: [row('1', '本机'), row('2', '已绑定的电脑')],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Running'), findsOneWidget);
      expect(find.text('Task 1'), findsOneWidget);
      expect(find.text('Task 2'), findsOneWidget);
      expect(find.text('Where it runs'), findsOneWidget);
      expect(find.text('本机'), findsOneWidget);
      expect(find.text('已绑定的电脑'), findsOneWidget);
      // When real data is present the empty card is not rendered.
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

    testWidgets('collapse button calls onToggle', (tester) async {
      var toggled = 0;
      await tester.pumpWidget(
        _host(SideStack(visible: true, onToggle: () => toggled++)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.chevron_right));
      expect(toggled, 1);
    });

    testWidgets('header title ellipsizes at 200% text scale', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        _host(SideStack(visible: true, onToggle: () {})),
      );
      await tester.pumpAndSettle();
      expect(find.text('Progress'), findsOneWidget);
      final title = tester.widget<Text>(find.text('Progress'));
      expect(title.maxLines, 1);
      expect(title.overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
    });

    testWidgets('cards use 8 radius and no gradient', (tester) async {
      await tester.pumpWidget(
        _host(SideStack(visible: true, onToggle: () {})),
      );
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
