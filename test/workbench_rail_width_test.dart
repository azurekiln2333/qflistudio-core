import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/shell/workbench_chrome.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';

Widget _host(Widget child, {Size size = const Size(800, 600)}) => MaterialApp(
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
      child: Align(
        alignment: Alignment.centerLeft,
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: child,
        ),
      ),
    ),
  ),
);

void main() {
  group('WorkbenchActivityRail widths', () {
    for (final width in [0.0, 64.0, 80.0, 208.0]) {
      testWidgets('rail renders at $width', (tester) async {
        await tester.pumpWidget(
          _host(
            WorkbenchActivityRail(
              selected: WorkbenchActivity.explorer,
              onSelected: (_) {},
              width: width,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byType(WorkbenchActivityRail)).width,
          width,
        );
        expect(find.byType(NavigationRail), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('collapsed rail hides labels', (tester) async {
      await tester.pumpWidget(
        _host(
          WorkbenchActivityRail(
            selected: WorkbenchActivity.explorer,
            onSelected: (_) {},
            width: WorkbenchActivityRail.collapsedWidth,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
      expect(rail.labelType, NavigationRailLabelType.none);
    });

    testWidgets('expanded rail shows labels left-aligned', (tester) async {
      await tester.pumpWidget(
        _host(
          WorkbenchActivityRail(
            selected: WorkbenchActivity.explorer,
            onSelected: (_) {},
            width: WorkbenchActivityRail.expandedWidth,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
      expect(rail.labelType, NavigationRailLabelType.all);
      expect(find.text('Explorer'), findsOneWidget);
    });

    testWidgets('default rail uses RoundedRectangleBorder indicator', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          WorkbenchActivityRail(
            selected: WorkbenchActivity.explorer,
            onSelected: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
      expect(rail.indicatorShape, isA<RoundedRectangleBorder>());
      expect(
        (rail.indicatorShape as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(8),
      );
    });
  });
}
