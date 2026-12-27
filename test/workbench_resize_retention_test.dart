import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/chat/composer_draft.dart';
import 'package:qfli_studio_core/editor/retained_editor_host.dart';
import 'package:qfli_studio_core/harness/harness_session_target.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/shell/large_screen_workbench.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/workspace/saved_workspace.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';

Widget _host(Widget child, {required Size size}) => MaterialApp(
  localizationsDelegates: const [
    StudioLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: StudioLocalizations.supportedLocales,
  theme: WorkbenchTheme.from(
    ThemeData(useMaterial3: true),
    formFactor: AppFormFactor.desktop,
  ),
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(size: size),
      child: SizedBox(width: size.width, height: size.height, child: child),
    ),
  ),
);

void main() {
  group('Workbench resize retention', () {
    testWidgets('editor host survives 1100-1280 to 1280+ resize', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final editors = _FakeEditors();
      await tester.pumpWidget(
        _host(
          LargeScreenWorkbench(
            editors: editors,
            store: ProjectStore(),
            auth: AuthStore(),
            settings: SettingsStore(),
          ),
          size: const Size(1200, 800),
        ),
      );
      await tester.pump();
      final hostBefore = tester.state(find.byType(RetainedEditorHost));

      tester.view.physicalSize = const Size(1400, 800);
      await tester.pump();
      final hostAfter = tester.state(find.byType(RetainedEditorHost));
      expect(hostAfter, same(hostBefore));
      expect(tester.takeException(), isNull);
      editors.dispose();
    });

    testWidgets('editor host survives 1280+ to 1100-1280 resize', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final editors = _FakeEditors();
      await tester.pumpWidget(
        _host(
          LargeScreenWorkbench(
            editors: editors,
            store: ProjectStore(),
            auth: AuthStore(),
            settings: SettingsStore(),
          ),
          size: const Size(1400, 800),
        ),
      );
      await tester.pump();
      final hostBefore = tester.state(find.byType(RetainedEditorHost));

      tester.view.physicalSize = const Size(1200, 800);
      await tester.pump();
      final hostAfter = tester.state(find.byType(RetainedEditorHost));
      expect(hostAfter, same(hostBefore));
      expect(tester.takeException(), isNull);
      editors.dispose();
    });

    testWidgets('editor host survives 720-1100 to 1100-1280 resize', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(840, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final editors = _FakeEditors();
      await tester.pumpWidget(
        _host(
          LargeScreenWorkbench(
            editors: editors,
            store: ProjectStore(),
            auth: AuthStore(),
            settings: SettingsStore(),
          ),
          size: const Size(840, 800),
        ),
      );
      await tester.pump();
      final hostBefore = tester.state(find.byType(RetainedEditorHost));

      tester.view.physicalSize = const Size(1200, 800);
      await tester.pump();
      final hostAfter = tester.state(find.byType(RetainedEditorHost));
      expect(hostAfter, same(hostBefore));
      expect(tester.takeException(), isNull);
      editors.dispose();
    });
  });
}

class _FakeEditors extends RetainedEditorController {
  @override
  bool get isVisible => false;
  @override
  String? get activeSessionKey => null;
  @override
  Project? get activeProject => null;
  @override
  List<({String key, Project project, SavedWorkspace? workspace})>
      get sessionInfos => [];
  @override
  void open({
    required Project project,
    required AuthStore auth,
    required ProjectStore store,
    required SettingsStore settings,
    String? initialOpenPath,
    SavedWorkspace? workspace,
    List<Project>? workspaceProjects,
    WorkspaceStore? workspaceStore,
    bool revealAgentPane = false,
    HarnessSessionTarget? harnessSession,
    HarnessHub? harnessHub,
    ComposerDraft? composerPrefill,
  }) {}
  @override
  void resumeSession(String key) {}
  @override
  void minimize() {}
}
