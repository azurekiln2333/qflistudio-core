@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/editor/editor_diagnostics.dart';
import 'package:qfli_studio_core/editor/editor_page.dart';
import 'package:qfli_studio_core/editor/highlight_import.dart';
import 'package:qfli_studio_core/editor/retained_editor_restore_control.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:re_editor/re_editor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late Project project;
  late ProjectStore store;
  late AuthStore auth;
  late SettingsStore settings;
  StudioProfile? previousProfile;

  setUp(() async {
    previousProfile = StudioProfile.current;
    StudioProfile.current = const StudioProfile(
      id: 'editor-theme-parity-test',
      appTitle: 'QFLIStudioN',
      templates: [],
      productKey: StudioProductCatalog.qfliStudioKey,
      isOffline: true,
    );
    directory = await Directory.systemTemp.createTemp('qfli_editor_theme_');
    File(
      p.join(directory.path, 'main.dart'),
    ).writeAsStringSync('void main() {\n  print(1);\n}\n');
    project = Project.create(name: 'Demo', path: directory.path);
    store = ProjectStore();
    auth = AuthStore();
    settings = SettingsStore();
  });

  tearDown(() async {
    StudioProfile.current = previousProfile;
    store.dispose();
    settings.dispose();
    auth.dispose();
    try {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    } on FileSystemException {
      // Queued history writes may still hold a handle briefly.
    }
  });

  Future<CodeEditorStyle> mountEmbeddedEditor(
    WidgetTester tester, {
    required ThemeData theme,
    required SettingsStore settings,
  }) async {
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        localizationsDelegates: const [
          StudioLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: StudioLocalizations.supportedLocales,
        home: Scaffold(
          body: EditorPage(
            key: UniqueKey(),
            project: project,
            store: store,
            auth: auth,
            settings: settings,
            initialOpenPath: p.join(directory.path, 'main.dart'),
            embedded: true,
          ),
        ),
      ),
    );
    for (
      var i = 0;
      i < 200 && find.byType(CodeEditor).evaluate().isEmpty;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await tester.pump();
    final editor = tester.widget<CodeEditor>(find.byType(CodeEditor));
    return editor.style!;
  }

  testWidgets(
    'embedded EditorPage uses QfliTokens.card when syntax theme matches app brightness',
    (tester) async {
      settings.highlightTheme = 'system';
      final lightSystem = await mountEmbeddedEditor(
        tester,
        theme: AppTheme.light,
        settings: settings,
      );
      expect(lightSystem.backgroundColor, const QfliTokens.light().card);

      settings.highlightTheme = 'light';
      final lightExplicit = await mountEmbeddedEditor(
        tester,
        theme: AppTheme.light,
        settings: settings,
      );
      expect(lightExplicit.backgroundColor, const QfliTokens.light().card);

      settings.highlightTheme = 'system';
      final darkSystem = await mountEmbeddedEditor(
        tester,
        theme: AppTheme.dark,
        settings: settings,
      );
      expect(darkSystem.backgroundColor, const QfliTokens.dark().card);

      settings.highlightTheme = 'dark';
      final darkExplicit = await mountEmbeddedEditor(
        tester,
        theme: AppTheme.dark,
        settings: settings,
      );
      expect(darkExplicit.backgroundColor, const QfliTokens.dark().card);
    },
  );

  testWidgets(
    'embedded EditorPage preserves syntax root background on brightness mismatch',
    (tester) async {
      // Dark syntax theme inside light app must keep dark syntax background.
      settings.highlightTheme = 'dark';
      final darkInLight = await mountEmbeddedEditor(
        tester,
        theme: AppTheme.light,
        settings: settings,
      );
      expect(darkInLight.backgroundColor, isNot(const QfliTokens.light().card));
      expect(darkInLight.backgroundColor!.computeLuminance(), lessThan(0.2));

      // Light syntax theme inside dark app must keep light syntax background.
      settings.highlightTheme = 'light';
      final lightInDark = await mountEmbeddedEditor(
        tester,
        theme: AppTheme.dark,
        settings: settings,
      );
      expect(lightInDark.backgroundColor, isNot(const QfliTokens.dark().card));
      expect(lightInDark.backgroundColor!.computeLuminance(), greaterThan(0.8));
    },
  );

  testWidgets(
    'embedded EditorPage respects custom imported editor.background and blends when omitted',
    (tester) async {
      settings.importedHighlightTheme = ImportedHighlightTheme.parse(
        '{"colors":{"editor.background":"#123456","editor.foreground":"#EEEEEE"},"tokenColors":[{"scope":"comment","settings":{"foreground":"#888888"}}]}',
        name: 'CustomBg',
      );
      settings.highlightTheme = 'custom';
      settings.highlightRevision++;

      final withBg = await mountEmbeddedEditor(
        tester,
        theme: AppTheme.light,
        settings: settings,
      );
      expect(withBg.backgroundColor, const Color(0xFF123456));

      settings.importedHighlightTheme = ImportedHighlightTheme.parse(
        '{"colors":{"editor.foreground":"#111111"},"tokenColors":[{"scope":"comment","settings":{"foreground":"#888888"}}]}',
        name: 'CustomNoBg',
      );
      settings.highlightTheme = 'custom';
      settings.highlightRevision++;

      final withoutBg = await mountEmbeddedEditor(
        tester,
        theme: AppTheme.light,
        settings: settings,
      );
      expect(withoutBg.backgroundColor, const QfliTokens.light().card);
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
