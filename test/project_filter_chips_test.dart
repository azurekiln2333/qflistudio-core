// Tests for the language filter strip. Do not run locally.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/pages/home_project_tabs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> mount(
    WidgetTester tester, {
    List<String> languages = const ['Dart', 'Python'],
    String selected = '',
    required ValueChanged<String> onSelected,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          StudioLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Scaffold(
          body: ProjectFilterChips(
            languages: languages,
            selected: selected,
            onSelected: onSelected,
          ),
        ),
      ),
    );
  }

  testWidgets('offers the all-languages chip and one chip per language', (
    tester,
  ) async {
    await mount(tester, onSelected: (_) {});
    await tester.pump();

    final l10n = StudioLocalizations.of(
      tester.element(find.byType(ProjectFilterChips)),
    );
    expect(find.text(l10n.allLanguages), findsOneWidget);
    expect(find.text('Dart'), findsOneWidget);
    expect(find.text('Python'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the active language chip is selected', (tester) async {
    await mount(tester, selected: 'Dart', onSelected: (_) {});
    await tester.pump();

    final l10n = StudioLocalizations.of(
      tester.element(find.byType(ProjectFilterChips)),
    );
    final dart = tester.widget<FilterChip>(
      find.ancestor(
        of: find.text('Dart'),
        matching: find.byType(FilterChip),
      ),
    );
    expect(dart.selected, isTrue);
    final all = tester.widget<FilterChip>(
      find.ancestor(
        of: find.text(l10n.allLanguages),
        matching: find.byType(FilterChip),
      ),
    );
    expect(all.selected, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping a language chip selects it', (tester) async {
    String? picked;
    await mount(tester, onSelected: (value) => picked = value);
    await tester.pump();

    await tester.tap(find.text('Python'));
    expect(picked, 'Python');
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping the active language chip clears the filter', (
    tester,
  ) async {
    String? picked;
    await mount(
      tester,
      selected: 'Dart',
      onSelected: (value) => picked = value,
    );
    await tester.pump();

    await tester.tap(find.text('Dart'));
    expect(picked, '');
    expect(tester.takeException(), isNull);
  });

  testWidgets('every chip rounds to radius 8, never a stadium', (tester) async {
    await mount(tester, onSelected: (_) {});
    await tester.pump();

    for (final chip in tester.widgetList<FilterChip>(
      find.byType(FilterChip),
    )) {
      final shape = chip.shape;
      expect(shape, isA<RoundedRectangleBorder>());
      final border = shape! as RoundedRectangleBorder;
      final topLeft = border.borderRadius.topLeft;
      expect(topLeft, isA<Radius>());
      expect((topLeft as Radius).x, 8.0);
    }
    expect(tester.takeException(), isNull);
  });
}
