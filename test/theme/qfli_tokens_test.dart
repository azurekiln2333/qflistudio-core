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

  test('both application themes use the mint palette and one corner', () {
    expect(QfliTokens.radius, 8);
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      final t = theme.extension<QfliTokens>()!;
      final expectedBrand = theme.brightness == Brightness.light
          ? const Color(0xff4fa08a)
          : const Color(0xff6fbfa8);
      expect(t.brand, expectedBrand);
      expect(t.onBrand, const Color(0xff04261d));
      expect(t.glassSigma, 24);
      expect(t.glassSheetOpacity, 0.90);
      expect(theme.cardTheme.shape, QfliTokens.shape);
      expect(theme.dialogTheme.shape, QfliTokens.shape);
      expect(theme.bottomSheetTheme.shape, QfliTokens.shapeTop);
      expect(theme.bottomSheetTheme.backgroundColor, t.bg);
      expect(theme.navigationBarTheme.indicatorShape, QfliTokens.shape);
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
    expect(mid.glassNavOpacity, closeTo(0.835, 0.0001));
    for (var i = 0; i < start.avatarHues.length; i++) {
      final a = start.avatarHues[i];
      final b = end.avatarHues[i];
      expect(mid.avatarHues[i].bg, Color.lerp(a.bg, b.bg, 0.5));
      expect(mid.avatarHues[i].ink, Color.lerp(a.ink, b.ink, 0.5));
    }
  });
}
