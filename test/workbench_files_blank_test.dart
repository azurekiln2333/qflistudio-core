import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/chat/composer_draft.dart';
import 'package:qfli_studio_core/editor/retained_editor_host.dart';
import 'package:qfli_studio_core/harness/harness_session_target.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/pages/home_page.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/project_templates.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/services/task_activity_service.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/shell/large_screen_workbench.dart';
import 'package:qfli_studio_core/shell/workbench_chrome.dart';
import 'package:qfli_studio_core/shell/workbench_explorer.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/workspace/saved_workspace.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';

Future<void> _finishExplorerTransition(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(
    WorkbenchExplorer.duration + const Duration(milliseconds: 16),
  );
}

class _FilePanel extends StatefulWidget {
  const _FilePanel({super.key});

  @override
  State<_FilePanel> createState() => _FilePanelState();
}

class _FilePanelState extends State<_FilePanel> {
  @override
  Widget build(BuildContext context) => const Text('Retained file panel');
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getTemporaryPath() async => root;
}

class _Editors extends RetainedEditorController {
  final _opened =
      <({String key, Project project, SavedWorkspace? workspace})>[];
  String? active;

  @override
  bool get isVisible => active != null;
  @override
  String? get activeSessionKey => active;
  @override
  Project? get activeProject =>
      _opened.where((session) => session.key == active).firstOrNull?.project;

  @override
  List<({String key, Project project, SavedWorkspace? workspace})>
  get sessionInfos => [
    for (final session in _opened)
      (
        key: session.key,
        project: session.project,
        workspace: session.workspace,
      ),
  ];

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
  }) {
    final key = 'test:${project.id}';
    if (!_opened.any((session) => session.key == key)) {
      _opened.add((key: key, project: project, workspace: workspace));
    }
    active = key;
    notifyListeners();
  }

  @override
  void resumeSession(String key) {
    active = key;
    notifyListeners();
  }

  @override
  void minimize() {
    active = null;
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late PathProviderPlatform previousPaths;
  StudioProfile? previousProfile;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('workbench_files_blank_');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root.path);
    await AppPaths.storageDirectory();
    await TaskActivityService.instance.initialize();
  });
  tearDownAll(() async {
    PathProviderPlatform.instance = previousPaths;
    if (root.existsSync()) await root.delete(recursive: true);
  });
  setUp(() {
    previousProfile = StudioProfile.current;
    StudioProfile.current = const StudioProfile(
      id: 'java',
      appTitle: 'Workbench test',
      templates: [ProjectTemplate.java],
      isOffline: true,
    );
  });
  tearDown(() => StudioProfile.current = previousProfile);

  Future<({LargeScreenController layout, _Editors editors})> mount(
    WidgetTester tester, {
    Size size = const Size(1200, 850),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final auth = AuthStore();
    final settings = SettingsStore();
    final store = ProjectStore(
      storageFile: File(p.join(root.path, 'projects.json')),
    );
    final editors = _Editors();
    await tester.runAsync(() async {
      await store.load();
      for (final name in ['Alpha', 'Beta']) {
        final directory = Directory(p.join(root.path, name));
        await directory.create(recursive: true);
        await store.addExisting(directory.path);
      }
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      editors.dispose();
      auth.dispose();
      settings.dispose();
      store.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: LargeScreenWorkbench(
          editors: editors,
          store: store,
          auth: auth,
          settings: settings,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    return (
      layout: LargeScreenScope.maybeOf(tester.element(find.byType(HomeTab)))!,
      editors: editors,
    );
  }

  Future<void> project(WidgetTester tester, String name) async {
    await tester.tap(
      find.descendant(
        of: find.byType(WorkbenchProjectRow),
        matching: find.text(name),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
  }

  testWidgets(
    'files page is not blank after the editor minimizes on a narrow window',
    (tester) async {
      final fixture = await mount(tester);
      final layout = fixture.layout;
      final editors = fixture.editors;
      await project(tester, 'Alpha');
      expect(layout.explorerPage, ExplorerPage.files);

      final owner = Object();
      layout.registerFiles(
        owner,
        (_) => const _FilePanel(key: ValueKey('retained-test-files')),
      );
      layout.activateFiles(owner);
      await tester.pump();
      await tester.pump();
      expect(find.byType(_FilePanel), findsOneWidget);
      final panel = tester.state(find.byType(_FilePanel));

      // Shrink to a narrow window, then minimize the editor. The controller's
      // activeEditor becomes null while the page stays on Files.
      tester.view.physicalSize = const Size(500, 800);
      await tester.pump();
      expect(layout.compact, isTrue);
      editors.minimize();
      layout.activateFiles(null);
      await tester.pump();
      await _finishExplorerTransition(tester);
      expect(layout.activeEditor, isNull);
      expect(layout.explorerPage, ExplorerPage.files);

      // The retained file panel must stay mounted and must still be shown:
      // a blank Files page is the bug under test. The hidden-panels branch
      // keeps every panel offstage when activeEditor is null, so also assert
      // the panel is actually onstage, not just present in the tree.
      expect(panel.mounted, isTrue);
      expect(
        tester.state(find.byType(_FilePanel, skipOffstage: false)),
        same(panel),
      );
      expect(
        find.byType(_FilePanel),
        findsOneWidget,
        reason:
            'files page went blank when activeEditor became null on a narrow '
            'window',
      );
      final panelRect = tester.getRect(find.byType(_FilePanel));
      expect(
        panelRect.width,
        greaterThan(0),
        reason: 'files panel is mounted but not visible',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
