@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';

/// AppTheme ColorScheme role mapping, from design.md 「和 MD3 的关系」.
///
/// The workbench UI writes the ColorScheme by hand instead of
/// `ColorScheme.fromSeed` (the seed algorithm greys the mint brand colour).
/// Every role that existing UI code reads must be filled with the matching
/// token value (primary carries the readable green, because lib/ paints text
/// and icons with it; fills use the brand token directly); a stale `fromSeed`-style value leaks the old blue look into
/// the mint redesign.
///
/// This file owns the role-level contract. `qfli_tokens_test.dart` owns the
/// raw token values and contrast floors; nothing is duplicated on purpose —
/// failures here point at a wrong role mapping, not at a wrong token value.
void main() {
  group('design.md role mapping (light)', () {
    final scheme = AppTheme.light.colorScheme;
    const tokens = QfliTokens.light();

    final expected = <String, (Color, Color)>{
      'primary': (scheme.primary, tokens.runningText),
      'onPrimary': (scheme.onPrimary, tokens.card),
      'secondaryContainer': (scheme.secondaryContainer, tokens.tonal),
      'onSecondaryContainer': (scheme.onSecondaryContainer, tokens.onTonal),
      'surface': (scheme.surface, tokens.bg),
      'surfaceContainerLow': (scheme.surfaceContainerLow, tokens.card),
      'surfaceContainer': (scheme.surfaceContainer, tokens.sunk),
      'surfaceContainerHigh': (scheme.surfaceContainerHigh, tokens.container),
      'onSurface': (scheme.onSurface, tokens.ink),
      'onSurfaceVariant': (scheme.onSurfaceVariant, tokens.mute),
      'outline': (scheme.outline, tokens.outline),
      'outlineVariant': (scheme.outlineVariant, tokens.line),
      'error': (scheme.error, tokens.errorText),
    };

    expected.forEach((role, pair) {
      test('$role maps to the mint token', () {
        expect(
          pair.$1,
          pair.$2,
          reason: 'light $role must come from QfliTokens, not a seed',
        );
      });
    });
  });

  group('design.md role mapping (dark)', () {
    final scheme = AppTheme.dark.colorScheme;
    const tokens = QfliTokens.dark();

    final expected = <String, (Color, Color)>{
      'primary': (scheme.primary, tokens.runningText),
      'onPrimary': (scheme.onPrimary, tokens.onBrand),
      'secondaryContainer': (scheme.secondaryContainer, tokens.tonal),
      'onSecondaryContainer': (scheme.onSecondaryContainer, tokens.onTonal),
      'surface': (scheme.surface, tokens.bg),
      'surfaceContainerLow': (scheme.surfaceContainerLow, tokens.card),
      'surfaceContainer': (scheme.surfaceContainer, tokens.sunk),
      'surfaceContainerHigh': (scheme.surfaceContainerHigh, tokens.container),
      'onSurface': (scheme.onSurface, tokens.ink),
      'onSurfaceVariant': (scheme.onSurfaceVariant, tokens.mute),
      'outline': (scheme.outline, tokens.outline),
      'outlineVariant': (scheme.outlineVariant, tokens.line),
      'error': (scheme.error, tokens.errorText),
    };

    expected.forEach((role, pair) {
      test('$role maps to the mint token', () {
        expect(
          pair.$1,
          pair.$2,
          reason: 'dark $role must come from QfliTokens, not a seed',
        );
      });
    });
  });

  group('remaining roles that existing UI reads', () {
    // These roles are read by pre-existing screens (chat error bubbles,
    // approval cards, editor surfaces, dialogs). They must stay coherent
    // with the mint tokens or those screens render off-design colours.

    for (final brightness in Brightness.values) {
      final theme = brightness == Brightness.light
          ? AppTheme.light
          : AppTheme.dark;
      final tokens = brightness == Brightness.light
          ? const QfliTokens.light()
          : const QfliTokens.dark();
      final label = brightness == Brightness.light ? 'light' : 'dark';
      final scheme = theme.colorScheme;

      test('$label surfaceContainerLowest is the window background', () {
        expect(scheme.surfaceContainerLowest, tokens.bg);
      });

      test('$label surfaceContainerHighest stays in the container family', () {
        // design.md has no fifth container slot; the highest tier reuses
        // `container` so search fields and sunk chips keep one mint tone.
        expect(scheme.surfaceContainerHighest, tokens.container);
      });

      test('$label onError contrasts with error containers used by chat', () {
        expect(scheme.onError, tokens.card);
      });

      test('$label errorContainer family follows the tonal pair', () {
        expect(scheme.errorContainer, tokens.tonal);
        expect(scheme.onErrorContainer, tokens.onTonal);
      });

      test('$label tertiary surfaces running state', () {
        expect(scheme.tertiary, tokens.running);
        expect(scheme.onTertiary, tokens.onBrand);
        expect(scheme.tertiaryContainer, tokens.tonal);
        expect(scheme.onTertiaryContainer, tokens.onTonal);
      });

      test('$label primaryContainer mirrors the tonal pair', () {
        expect(scheme.primaryContainer, tokens.tonal);
        expect(scheme.onPrimaryContainer, tokens.onTonal);
      });

      test('$label secondary mirrors the brand pair', () {
        expect(scheme.secondary, tokens.brand);
        expect(scheme.onSecondary, tokens.onBrand);
      });

      test('$label inverse pair flips ink and bg', () {
        expect(scheme.inverseSurface, tokens.ink);
        expect(scheme.onInverseSurface, tokens.bg);
        expect(scheme.inversePrimary, tokens.tonal);
      });

      test('$label shadow and scrim stay pure black', () {
        expect(scheme.shadow, Colors.black);
        expect(scheme.scrim, Colors.black);
      });

      test('$label surfaceTint is transparent (no MD3 tint wash)', () {
        expect(scheme.surfaceTint, Colors.transparent);
      });
    }
  });

  group('theme component wiring', () {
    for (final brightness in Brightness.values) {
      final theme = brightness == Brightness.light
          ? AppTheme.light
          : AppTheme.dark;
      final tokens = brightness == Brightness.light
          ? const QfliTokens.light()
          : const QfliTokens.dark();
      final label = brightness == Brightness.light ? 'light' : 'dark';

      test('$label navigation bar indicator uses the mint indicator token', () {
        expect(theme.navigationBarTheme.indicatorColor, tokens.indicator);
      });

      test('$label progress indicators use brand on track', () {
        expect(theme.progressIndicatorTheme.color, tokens.brand);
        expect(theme.progressIndicatorTheme.linearTrackColor, tokens.track);
        expect(theme.progressIndicatorTheme.circularTrackColor, tokens.track);
      });

      test('$label divider uses the hairline token', () {
        expect(theme.dividerTheme.color, tokens.line);
      });

      test('$label chip selection uses the tonal pair', () {
        expect(theme.chipTheme.selectedColor, tokens.tonal);
      });

      test('$label switch is brand track with a white thumb', () {
        final thumb = theme.switchTheme.thumbColor!.resolve(const {});
        final thumbSelected = theme.switchTheme.thumbColor!.resolve({
          WidgetState.selected,
        });
        final selected = theme.switchTheme.trackColor!.resolve({
          WidgetState.selected,
        });
        final unselected = theme.switchTheme.trackColor!.resolve(const {});
        expect(thumb, const Color(0xFFFFFFFF));
        expect(thumbSelected, const Color(0xFFFFFFFF));
        expect(selected, tokens.brand);
        expect(
          unselected,
          theme.brightness == Brightness.light
              ? const Color(0xFFD5DAE0)
              : const Color(0xFF333942),
        );
        expect(
          theme.switchTheme.trackOutlineColor!.resolve(const {}),
          Colors.transparent,
        );
      });

      test('$label elevated and filled buttons use brand on onBrand', () {
        final elevatedBg = theme.elevatedButtonTheme.style?.backgroundColor
            ?.resolve(const {});
        final elevatedFg = theme.elevatedButtonTheme.style?.foregroundColor
            ?.resolve(const {});
        final filledBg = theme.filledButtonTheme.style?.backgroundColor
            ?.resolve(const {});
        expect(elevatedBg, tokens.brand);
        expect(elevatedFg, tokens.onBrand);
        expect(filledBg, tokens.brand);
      });

      test('$label segmented button selection uses the tonal pair', () {
        final selectedBg = theme.segmentedButtonTheme.style?.backgroundColor
            ?.resolve({WidgetState.selected});
        final selectedFg = theme.segmentedButtonTheme.style?.foregroundColor
            ?.resolve({WidgetState.selected});
        final unselectedFg = theme.segmentedButtonTheme.style?.foregroundColor
            ?.resolve(const {});
        expect(selectedBg, tokens.tonal);
        expect(selectedFg, tokens.onTonal);
        expect(unselectedFg, tokens.mute);
      });

      test('$label tab bar uses brand indicator with ink/mute labels', () {
        expect(theme.tabBarTheme.labelColor, tokens.ink);
        expect(theme.tabBarTheme.unselectedLabelColor, tokens.mute);
        expect(theme.tabBarTheme.dividerColor, tokens.line);
        final indicator = theme.tabBarTheme.indicator as UnderlineTabIndicator;
        expect(indicator.borderSide.color, tokens.brand);
      });

      test(
        '$label FAB keeps brand background with the single allowed shadow',
        () {
          expect(theme.floatingActionButtonTheme.backgroundColor, tokens.brand);
          expect(
            theme.floatingActionButtonTheme.foregroundColor,
            tokens.onBrand,
          );
          // design.md: the phone primary button carries the only shadow in the
          // app (y 2, blur 6, pure black 18%). The FAB theme keeps elevation 2.
          expect(theme.floatingActionButtonTheme.elevation, 2);
          expect(theme.floatingActionButtonTheme.shape, QfliTokens.shape);
        },
      );
    }
  });

  group('launch window colours stay wired', () {
    test(
      'deprecated brandSeed is preserved for the launch window reference',
      () {
        // app.dart re-exports AppTheme.brandSeed for the native splash; the
        // constant must stay available until the native side is migrated.
        // ignore: deprecated_member_use_from_same_package
        expect(AppTheme.brandSeed, const Color(0xFF2196F3));
      },
    );

    test('native launch surfaces remain untouched by the redesign', () {
      // These colours are mirrored by Android / iOS / OHOS launch windows;
      // the mint redesign must not shift them without a native change.
      expect(AppTheme.lightSurface, const Color(0xFFF8F9FF));
      expect(AppTheme.darkSurface, const Color(0xFF111418));
    });
  });
}
