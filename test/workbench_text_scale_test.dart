import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/shell/command_bar.dart';
import 'package:qfli_studio_core/shell/side_stack.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';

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
  group('200% text scale', () {
    testWidgets('CommandBar does not overflow at 200% text scale', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        _host(CommandBar(visible: true, onClose: () {})),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(CommandBar.barKey), findsOneWidget);
      expect(find.byKey(CommandBar.fieldKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('SideStack does not overflow at 200% text scale', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        _host(SideStack(visible: true, onToggle: () {})),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(SideStack.stackKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('SideStack toggle does not overflow at 200% text scale', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        _host(SideStack(visible: false, onToggle: () {})),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(SideStack.toggleKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('SideStack long title does not overflow at 200% text scale', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        _host(SideStack(visible: true, onToggle: () {})),
      );
      await tester.pumpAndSettle();
      // The three card titles are short, but the header 'Progress' title is
      // in a SizedBox with fixed height 40. At 200% scale the text must not
      // overflow the header row.
      expect(find.text('Progress'), findsOneWidget);
      expect(find.byKey(SideStack.stackKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
