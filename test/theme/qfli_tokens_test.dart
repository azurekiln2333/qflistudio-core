import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';

void _check(
  Color foreground,
  Color background,
  String name, [
  double min = 4.5,
]) {
  final a = Color.alphaBlend(foreground, background).computeLuminance();
  final b = background.computeLuminance();
  final ratio = a > b ? (a + 0.05) / (b + 0.05) : (b + 0.05) / (a + 0.05);
  expect(
    ratio,
    greaterThanOrEqualTo(min),
    reason: '$name ($foreground on $background) has contrast $ratio',
  );
}

void main() {
  const themes = {
    'phone light': QfliTokens.light(),
    'phone dark': QfliTokens.dark(),
    'desktop light': QfliTokens.lightDesktop(),
    'desktop dark': QfliTokens.darkDesktop(),
  };

  for (final entry in themes.entries) {
    final t = entry.value;
    final name = entry.key;
    test('$name body, status and action contrast', () {
      final surfaces = [
        t.bg,
        t.bgDesktop,
        t.card,
        t.sunk,
        t.panel,
        t.container,
      ];
      for (final surface in surfaces) {
        _check(t.ink, surface, 'body');
        _check(t.mute, surface, 'secondary');
      }
      for (final surface in [t.bg, t.card, t.sunk, t.panel]) {
        _check(t.runningText, surface, 'running');
        _check(t.waitText, surface, 'waiting');
        _check(t.errorText, surface, 'error');
      }
      _check(t.onBrand, t.brand, 'primary');
      _check(t.onTonal, t.tonal, 'tonal');
      _check(t.onTonal, t.indicator, 'navigation');
      _check(t.mute, t.card, 'secondary on card', 5.2);
      _check(t.mute, t.bg, 'secondary on background', 5.2);
    });

    test('$name stable high-contrast avatar hues', () {
      expect(t.avatarHues, hasLength(8));
      expect(t.avatarHues.map((hue) => hue.bg).toSet(), hasLength(8));
      for (var i = 0; i < 8; i++) {
        final hue = t.avatarHueForProject(i);
        expect(hue, t.avatarHues[i]);
        expect(t.avatarHueForProject(i + 8), hue);
        _check(hue.ink, hue.bg, 'avatar $i', 7);
      }
    });
  }

  test('desktop surfaces follow the colour table in design.md', () {
    const light = QfliTokens.lightDesktop();
    const dark = QfliTokens.darkDesktop();

    expect(light.bgDesktop, const Color(0xFFE0EFEA));
    expect(light.panel, const Color(0xFFF3FAF8));
    expect(light.card, const Color(0xFFFFFFFF));
    expect(light.sunk, const Color(0xFFEEF3F2));
    expect(light.mute, const Color(0xFF55636F));
    expect(dark.bgDesktop, const Color(0xFF0A1216));
    expect(dark.panel, const Color(0xFF141F24));
    expect(dark.card, const Color(0xFF141B24));
    expect(dark.sunk, const Color(0xFF1C2530));
    expect(dark.mute, const Color(0xFFA0ADBA));
    // The desktop window stays opaque: a translucent root caused freezes.
    for (final t in [light, dark]) {
      for (final surface in [t.bgDesktop, t.panel, t.card, t.sunk]) {
        expect(surface.a, 1.0);
      }
    }
  });

  test('both application themes use the mint palette and one corner', () {
    expect(QfliTokens.radius, 8);
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      final t = theme.extension<QfliTokens>()!;
      expect(t.brandGraphic, const Color(0xFF1FCBA1));
      expect(t.glassSigma, 24);
      expect(t.glassSheetOpacity, 0.93);
      expect(theme.cardTheme.shape, QfliTokens.shape);
      expect(theme.dialogTheme.shape, QfliTokens.shape);
      expect(theme.bottomSheetTheme.shape, QfliTokens.shapeTop);
      expect(theme.bottomSheetTheme.backgroundColor, t.bg);
      // The phone bottom bar is the one exception: Material's own shape.
      expect(theme.navigationBarTheme.indicatorShape, isNull);
      expect(theme.snackBarTheme.shape, QfliTokens.shape);
      _check(theme.colorScheme.onError, theme.colorScheme.error, 'onError');
      for (final style in [
        theme.outlinedButtonTheme.style!,
        theme.textButtonTheme.style!,
      ]) {
        _check(style.foregroundColor!.resolve({})!, t.bg, 'button');
      }
    }
  });

  testWidgets('the phone bottom bar draws the default indicator', (
    tester,
  ) async {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            bottomNavigationBar: NavigationBar(
              destinations: const [
                NavigationDestination(icon: Icon(Icons.folder), label: 'a'),
                NavigationDestination(icon: Icon(Icons.person), label: 'b'),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final indicators = tester.widgetList<NavigationIndicator>(
        find.byType(NavigationIndicator),
      );
      expect(indicators, isNotEmpty);
      for (final indicator in indicators) {
        expect(indicator.shape, isA<StadiumBorder>());
        expect(indicator.color, theme.extension<QfliTokens>()!.indicator);
      }
    }
  });

  test('copy and animated transitions preserve custom theme roles', () {
    const start = QfliTokens.light();
    const end = QfliTokens.dark();
    final override = start.copyWith(wait: end.ink, glassSigma: 12);
    expect(override.wait, end.ink);
    expect(override.glassSigma, 12);
    expect(override.ink, start.ink);
    final mid = start.lerp(end, 0.5);
    expect(mid.card, Color.lerp(start.card, end.card, 0.5));
    expect(mid.mute, Color.lerp(start.mute, end.mute, 0.5));
    expect(mid.glassNavOpacity, closeTo(0.905, 0.0001));
    for (var i = 0; i < start.avatarHues.length; i++) {
      final a = start.avatarHues[i];
      final b = end.avatarHues[i];
      expect(mid.avatarHues[i].bg, Color.lerp(a.bg, b.bg, 0.5));
      expect(mid.avatarHues[i].ink, Color.lerp(a.ink, b.ink, 0.5));
    }
  });
}
