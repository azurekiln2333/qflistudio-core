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
}
