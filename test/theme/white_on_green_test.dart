import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';
import 'package:qfli_studio_core/terminal/theme/app_theme.dart' as terminal;
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/brand_fill.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';

/// The owner's rule of 2026-12-31, which overrides the preview picture: text,
/// icons and switch thumbs on solid green are white, in light and dark, on
/// desktop and phone.
const _white = Color(0xFFFFFFFF);
const _on = {WidgetState.selected};

double _contrast(Color a, Color b) {
  final x = a.computeLuminance() + 0.05, y = b.computeLuminance() + 0.05;
  return x > y ? x / y : y / x;
}

void main() {
  const tokenSets = {
    'light': QfliTokens.light(),
    'dark': QfliTokens.dark(),
    'light desktop': QfliTokens.lightDesktop(),
    'dark desktop': QfliTokens.darkDesktop(),
  };
  for (final MapEntry(key: name, value: tokens) in tokenSets.entries) {
    test('$name tokens put readable white on the solid green', () {
      expect(tokens.onBrand, _white);
      expect(
        _contrast(tokens.onBrand, tokens.brand),
        greaterThanOrEqualTo(4.5),
      );
      // The mint stays for graphics that carry nothing.
      expect(tokens.brandGraphic, const Color(0xFF1FCBA1));
    });
  }

  final themes = {
    'light': AppTheme.light,
    'dark': AppTheme.dark,
    for (final base in [AppTheme.light, AppTheme.dark])
      '${base.brightness.name} desktop': WorkbenchTheme.from(
        base,
        formFactor: AppFormFactor.desktop,
      ),
  };
  for (final MapEntry(key: name, value: theme) in themes.entries) {
    final brand = theme.extension<QfliTokens>()!.brand;

    test('$name switches, check marks and slider bubbles are white', () {
      final toggle = theme.switchTheme;
      expect(toggle.thumbColor!.resolve(_on), _white);
      expect(toggle.thumbColor!.resolve(const {}), _white);
      expect(toggle.trackColor!.resolve(_on), brand);
      expect(theme.checkboxTheme.fillColor!.resolve(_on), brand);
      expect(theme.checkboxTheme.checkColor!.resolve(_on), _white);
      expect(theme.sliderTheme.valueIndicatorColor, brand);
      expect(theme.sliderTheme.valueIndicatorTextStyle!.color, _white);
    });

    testWidgets('$name filled buttons paint white on the solid green', (
      tester,
    ) async {
      final keys = {
        for (final kind in ['filled', 'elevated', 'icon', 'fab'])
          kind: GlobalKey(),
      };
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Column(
              children: [
                FilledButton(
                  onPressed: () {},
                  child: Text('A', key: keys['filled']),
                ),
                ElevatedButton(
                  onPressed: () {},
                  child: Text('B', key: keys['elevated']),
                ),
                Builder(
                  builder: (context) => IconButton.filled(
                    style: brandIconButtonStyle(context),
                    onPressed: () {},
                    icon: Icon(Icons.send, key: keys['icon']),
                  ),
                ),
              ],
            ),
            floatingActionButton: FloatingActionButton.extended(
              onPressed: () {},
              label: Text('C', key: keys['fab']),
            ),
          ),
        ),
      );
      for (final kind in ['filled', 'elevated', 'fab']) {
        final context = keys[kind]!.currentContext!;
        expect(DefaultTextStyle.of(context).style.color, _white, reason: kind);
        expect(_fillBehind(context), brand, reason: kind);
      }
      final icon = keys['icon']!.currentContext!;
      expect(IconTheme.of(icon).color, _white);
      expect(_fillBehind(icon), brand);
    });
  }

  test('the terminal theme follows the same switch rule', () {
    for (final theme in [
      terminal.AppTheme.light(terminal.AppTheme.seeds.first.color),
      terminal.AppTheme.dark(terminal.AppTheme.seeds.first.color),
    ]) {
      final track = theme.switchTheme.trackColor!.resolve(_on)!;
      expect(theme.switchTheme.thumbColor!.resolve(_on), _white);
      expect(_contrast(_white, track), greaterThanOrEqualTo(4.5));
    }
  });

  test('no widget pairs a fill with the Material on-colours', () {
    // `primary` is the readable green for text, so its on-colour is dark at
    // night. A filled spot takes QfliTokens.brand with QfliTokens.onBrand.
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/');
      if (path == 'lib/theme/app_theme.dart') continue;
      final source = entity.readAsStringSync();
      if (RegExp(
        r'([sS]cheme|colors)\.on(Primary|Secondary|Tertiary)\b',
      ).hasMatch(source)) {
        offenders.add(path);
      }
      for (final match in RegExp(
        r'IconButton\.filled\(\s*(?:key: [^\n]*\n\s*)?([^\n]*)',
      ).allMatches(source)) {
        if (!match.group(1)!.startsWith('style: brandIconButtonStyle(')) {
          offenders.add('$path: IconButton.filled');
        }
      }
    }
    expect(offenders, isEmpty);
  });
}

/// The colour of the nearest [Material] behind [context].
Color? _fillBehind(BuildContext context) =>
    context.findAncestorWidgetOfExactType<Material>()!.color;
