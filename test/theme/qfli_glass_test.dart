import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_glass.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';

void main() {
  for (final theme in [AppTheme.light, AppTheme.dark]) {
    final t = theme.extension<QfliTokens>()!;
    for (final role in QfliGlassRole.values) {
      final bar = role == QfliGlassRole.bar;
      for (final enabled in [true, false]) {
        testWidgets('${theme.brightness} $role enabled=$enabled', (
          tester,
        ) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: BackdropGroup(
                child: QfliGlass(
                  role: role,
                  enabled: enabled,
                  showTopBorder: bar,
                  borderRadius: bar ? BorderRadius.zero : QfliTokens.radiusTop,
                  opacity: 0.5,
                  child: const Text('content'),
                ),
              ),
            ),
          );
          final glass = find.byType(QfliGlass);
          Finder inside(Type type) =>
              find.descendant(of: glass, matching: find.byType(type));
          expect(
            inside(BackdropFilter),
            enabled ? findsOneWidget : findsNothing,
          );
          final clip = tester.widget<ClipRRect>(inside(ClipRRect));
          expect(
            clip.borderRadius,
            bar ? BorderRadius.zero : QfliTokens.radiusTop,
          );
          final layer = tester.widget<DecoratedBox>(inside(DecoratedBox));
          final style = layer.decoration as BoxDecoration;
          final tint = bar ? t.glassNavBg : t.bg;
          final alpha = bar ? t.glassNavOpacity : t.glassSheetOpacity;
          final fallback = bar ? t.container : t.bg;
          expect(
            style.color,
            enabled ? tint.withValues(alpha: alpha) : fallback,
          );
          if (bar) {
            final top = (style.border! as Border).top;
            expect(top.color, t.line);
            expect(top.width, 0.75);
          } else {
            expect(style.border, isNull);
          }
          expect(tester.widget<Opacity>(inside(Opacity)).opacity, 0.5);
          expect(
            find.descendant(
              of: inside(Opacity),
              matching: find.text('content'),
            ),
            findsNothing,
          );
          expect(find.text('content'), findsOneWidget);
        });
      }
    }
  }
}
