import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';

void main() {
  for (final base in [AppTheme.light, AppTheme.dark]) {
    for (final factor in [AppFormFactor.desktop, AppFormFactor.tablet]) {
      test('${base.brightness} $factor uses workbench surfaces', () {
        final theme = WorkbenchTheme.from(base, formFactor: factor);
        final tokens = theme.extension<QfliTokens>()!;
        final expected = base.brightness == Brightness.light
            ? const QfliTokens.lightDesktop()
            : const QfliTokens.darkDesktop();
        expect(tokens.card, expected.card);
        expect(theme.colorScheme.surface, expected.bgDesktop);
        expect(theme.colorScheme.onSurfaceVariant, expected.mute);
        expect(theme.navigationRailTheme.indicatorShape, QfliTokens.shape);
        expect(theme.navigationRailTheme.indicatorColor, expected.indicator);
        expect(theme.cardTheme.color, expected.card);
        expect(base.colorScheme.surface, isNot(expected.bgDesktop));
      });
    }
  }

  test('desktop text theme follows design.md sizes', () {
    for (final base in [AppTheme.light, AppTheme.dark]) {
      final theme = WorkbenchTheme.from(
        base,
        formFactor: AppFormFactor.desktop,
      );
      final tt = theme.textTheme;
      expect(tt.titleLarge?.fontSize, 23);
      expect(tt.titleLarge?.fontWeight, FontWeight.w700);
      expect(tt.titleSmall?.fontSize, 14);
      expect(tt.titleSmall?.fontWeight, FontWeight.w600);
      expect(tt.bodyLarge?.fontSize, 13.5);
      expect(tt.bodyMedium?.fontSize, 13.5);
      expect(tt.bodySmall?.fontSize, 12.5);
      expect(tt.labelSmall?.fontSize, 12);
      expect(tt.labelLarge?.fontSize, 13.5);
      expect(tt.labelLarge?.fontWeight, FontWeight.w600);
    }
  });

  test('tablet keeps the phone text theme', () {
    final theme = WorkbenchTheme.from(
      AppTheme.light,
      formFactor: AppFormFactor.tablet,
    );
    expect(theme.textTheme.bodyMedium?.fontSize, 14);
  });
}
