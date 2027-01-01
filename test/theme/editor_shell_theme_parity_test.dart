import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/editor/editor_diagnostics.dart';
import 'package:qfli_studio_core/editor/highlight_import.dart';
import 'package:qfli_studio_core/editor/highlight_themes.dart';
import 'package:qfli_studio_core/editor/retained_editor_restore_control.dart';
import 'package:qfli_studio_core/services/code_analysis.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:re_editor/re_editor.dart';

void main() {
  testWidgets(
    'HighlightThemes.matchesAppSurface aligns embedded background with syntax palette',
    (tester) async {
      final settings = SettingsStore();

      Future<({bool matches, Color? rootBg})> evaluate(ThemeData theme) async {
        late bool matches;
        Color? rootBg;
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            theme: theme,
            home: Builder(
              builder: (context) {
                matches = HighlightThemes.matchesAppSurface(context, settings);
                rootBg = HighlightThemes.paletteFor(
                  context,
                  settings,
                )['root']?.backgroundColor;
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        return (matches: matches, rootBg: rootBg);
      }

      settings.highlightTheme = 'system';
      expect((await evaluate(AppTheme.light)).matches, isTrue);
      expect((await evaluate(AppTheme.dark)).matches, isTrue);

      settings.highlightTheme = 'light';
      expect((await evaluate(AppTheme.light)).matches, isTrue);
      final lightInDark = await evaluate(AppTheme.dark);
      expect(lightInDark.matches, isFalse);
      expect(lightInDark.rootBg!.computeLuminance(), greaterThan(0.8));

      settings.highlightTheme = 'dark';
      expect((await evaluate(AppTheme.dark)).matches, isTrue);
      final darkInLight = await evaluate(AppTheme.light);
      expect(darkInLight.matches, isFalse);
      expect(darkInLight.rootBg!.computeLuminance(), lessThan(0.2));

      settings.importedHighlightTheme = ImportedHighlightTheme.parse(
        '{"colors":{"editor.background":"#123456","editor.foreground":"#EEEEEE"},"tokenColors":[{"scope":"comment","settings":{"foreground":"#888888"}}]}',
        name: 'CustomBg',
      );
      settings.highlightTheme = 'custom';
      final customWithBg = await evaluate(AppTheme.light);
      expect(customWithBg.matches, isFalse);
      expect(customWithBg.rootBg, const Color(0xFF123456));

      settings.importedHighlightTheme = ImportedHighlightTheme.parse(
        '{"colors":{"editor.foreground":"#111111"},"tokenColors":[{"scope":"comment","settings":{"foreground":"#888888"}}]}',
        name: 'CustomNoBg',
      );
      final customWithoutBg = await evaluate(AppTheme.light);
      expect(customWithoutBg.matches, isTrue);
    },
  );

  testWidgets(
    'RetainedEditorRestoreControl renders flat elevation 0 with 8px rounded shape',
    (tester) async {
      for (final mode in RestoreControlMode.values) {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: SizedBox(
                width: 400,
                height: 600,
                child: RetainedEditorRestoreControl(
                  key: UniqueKey(),
                  visible: true,
                  interactive: true,
                  projectName: 'Alpha',
                  hasMultipleSessions: false,
                  initialMode: mode,
                  onRestore: () {},
                  onSelect: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final targetKey = mode == RestoreControlMode.expanded
            ? const ValueKey('restore-control-expanded')
            : const ValueKey('restore-control-collapsed');
        final material = tester.widget<Material>(
          find
              .descendant(
                of: find.byKey(targetKey),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(material.elevation, 0);
        expect(material.shape, isA<RoundedRectangleBorder>());
        final shape = material.shape! as RoundedRectangleBorder;
        expect(shape.borderRadius, QfliTokens.radiusAll);
        expect(shape.side.color, const QfliTokens.light().outline);
      }
    },
  );

  testWidgets(
    'EditorFileDiagnostics resolves warning underline color from theme tokens',
    (tester) async {
      final controller = CodeLineEditingController.fromText('final x = 1;');
      final diagnostics = EditorFileDiagnostics('main.dart')
        ..attach(controller);
      diagnostics.update('final x = 1;', const [
        CodeDiagnostic(
          filePath: 'main.dart',
          message: 'unused',
          severity: CodeDiagnosticSeverity.warning,
          startOffset: 6,
          endOffset: 7,
        ),
      ]);
      addTearDown(() {
        diagnostics.dispose();
        controller.dispose();
      });

      Future<Color?> resolveWarningColor(ThemeData theme) async {
        Color? color;
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            theme: theme,
            home: Builder(
              builder: (context) {
                final span = diagnostics.decorate(
                  context: context,
                  index: 0,
                  codeLine: controller.codeLines[0],
                  textSpan: const TextSpan(text: 'final x = 1;'),
                  style: const TextStyle(),
                );
                for (final child in span.children ?? const <InlineSpan>[]) {
                  if (child is TextSpan &&
                      child.style?.decorationColor != null) {
                    color = child.style!.decorationColor;
                  }
                }
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        return color;
      }

      final lightColor = await resolveWarningColor(AppTheme.light);
      final darkColor = await resolveWarningColor(AppTheme.dark);

      expect(lightColor, const QfliTokens.light().waitText);
      expect(darkColor, const QfliTokens.dark().waitText);
      expect(lightColor, isNot(Colors.orange));
      expect(darkColor, isNot(Colors.orange));
      expect(lightColor, isNot(darkColor));
    },
  );

  test('editor_diagnostics.dart contains no hardcoded Colors.orange', () {
    final source = File(
      'lib/editor/editor_diagnostics.dart',
    ).readAsStringSync();
    expect(source.contains('Colors.orange'), isFalse);
  });
}
