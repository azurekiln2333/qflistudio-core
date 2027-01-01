import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/chat/composer_draft.dart';
import 'package:qfli_studio_core/editor/editor_page.dart';
import 'package:qfli_studio_core/editor/retained_editor_host.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/harness_session_target.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub_scope.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/pages/home_page.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/project_templates.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/services/task_activity_service.dart';
import 'package:qfli_studio_core/shell/command_field.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/shell/large_screen_workbench.dart';
import 'package:qfli_studio_core/shell/project_workbench_view.dart';
import 'package:qfli_studio_core/shell/workbench_chrome.dart';
import 'package:qfli_studio_core/shell/workbench_sidebar.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/workspace/saved_workspace.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';

import '../support/fake_harness_host.dart';

class _TestPaths extends PathProviderPlatform {
  _TestPaths(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getTemporaryPath() async => root;
}

class _OpenRecord {
  const _OpenRecord({
    required this.project,
    required this.initialOpenPath,
    required this.revealAgentPane,
    required this.harnessHub,
    required this.composerPrefill,
  });

  final Project project;
  final String? initialOpenPath;
  final bool revealAgentPane;
  final HarnessHub? harnessHub;
  final ComposerDraft? composerPrefill;
}

class _RecordingEditors extends RetainedEditorController {
  final opens = <_OpenRecord>[];
  final _sessions =
      <({String key, Project project, SavedWorkspace? workspace})>[];
  String? _active;

  @override
  bool get isVisible => _active != null;

  @override
  String? get activeSessionKey => _active;

  @override
  Project? get activeProject =>
      _sessions.where((session) => session.key == _active).firstOrNull?.project;

  @override
  List<({String key, Project project, SavedWorkspace? workspace})>
  get sessionInfos => List.unmodifiable(_sessions);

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
    opens.add(
      _OpenRecord(
        project: project,
        initialOpenPath: initialOpenPath,
        revealAgentPane: revealAgentPane,
        harnessHub: harnessHub,
        composerPrefill: composerPrefill,
      ),
    );
    final key = 'test:${project.id}';
    if (!_sessions.any((session) => session.key == key)) {
      _sessions.add((key: key, project: project, workspace: workspace));
    }
    _active = key;
    notifyListeners();
  }

  @override
  void resumeSession(String key) {
    _active = key;
    notifyListeners();
  }

  @override
  void minimize() {
    _active = null;
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late PathProviderPlatform previousPaths;
  StudioProfile? previousProfile;

  setUpAll(() async {
    root = Directory.systemTemp.createTempSync('workbench_open_entry_');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TestPaths(root.path);
    await AppPaths.storageDirectory();
    await TaskActivityService.instance.initialize();
  });

  tearDownAll(() {
    PathProviderPlatform.instance = previousPaths;
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  setUp(() {
    previousProfile = StudioProfile.current;
    StudioProfile.current = null;
  });

  tearDown(() => StudioProfile.current = previousProfile);

  Future<
    ({
      LargeScreenController layout,
      _RecordingEditors editors,
      ProjectStore store,
      HarnessHub hub,
      Project alpha,
      Project beta,
    })
  >
  mount(WidgetTester tester, {MethodChannel? folderDropChannel}) async {
    tester.view.physicalSize = const Size(1400, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final runDir = Directory.systemTemp.createTempSync('workbench_case_');
    addTearDown(() {
      if (runDir.existsSync()) runDir.deleteSync(recursive: true);
    });

    final alphaDir = Directory(p.join(runDir.path, 'Alpha'))
      ..createSync(recursive: true);
    File(p.join(alphaDir.path, 'README.md')).writeAsStringSync('# Alpha');
    final betaDir = Directory(p.join(runDir.path, 'Beta'))
      ..createSync(recursive: true);
    File(p.join(betaDir.path, 'README.md')).writeAsStringSync('# Beta');

    final auth = AuthStore();
    final settings = SettingsStore();
    final store = ProjectStore(
      storageFile: File(p.join(runDir.path, 'projects.json')),
    );
    final editors = _RecordingEditors();

    await tester.runAsync(() async {
      await store.load();
      await store.addExisting(alphaDir.path);
      await store.addExisting(betaDir.path);
    });
    final alpha = store.projects.firstWhere((item) => item.name == 'Alpha');
    final beta = store.projects.firstWhere((item) => item.name == 'Beta');
    await tester.runAsync(() => store.setFavorite(alpha, true));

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
          formFactor: AppFormFactor.desktop,
          folderDropChannel: folderDropChannel,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    final homeElement = tester.element(
      find.byType(HomeTab, skipOffstage: false),
    );
    return (
      layout: LargeScreenScope.maybeOf(homeElement)!,
      editors: editors,
      store: store,
      hub: HarnessHubScope.maybeOf(homeElement)!,
      alpha: alpha,
      beta: beta,
    );
  }

  Future<void> pumpResolve(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
  }

  testWidgets(
    'sidebar favorites and switch list open ProjectWorkbenchView on things tab and pass shared HarnessHub + initialOpenPath on code tab',
    (tester) async {
      final fixture = await mount(tester);

      fixture.layout.showCenterOverlay((_) => const Text('Overlay'));
      await tester.pump();
      expect(find.text('Overlay'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byKey(WorkbenchSidebar.favoriteSectionKey),
          matching: find.text('Alpha'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(fixture.layout.centerOverlay, isNull);
      expect(fixture.layout.workbenchProject?.id, fixture.alpha.id);
      expect(find.byType(ProjectWorkbenchView), findsOneWidget);
      expect(find.byKey(ProjectWorkbenchView.splitToggleKey), findsOneWidget);
      expect(find.byKey(ProjectWorkbenchView.codePanelKey), findsNothing);
      expect(fixture.editors.opens, isEmpty);

      // Switching to the code tab resolves README.md and passes the shared hub.
      await tester.tap(find.byKey(ProjectWorkbenchView.codeTabKey));
      await pumpResolve(tester);

      expect(fixture.editors.opens, hasLength(1));
      expect(fixture.editors.opens.single.project.id, fixture.alpha.id);
      expect(
        fixture.editors.opens.single.initialOpenPath,
        p.join(fixture.alpha.path, 'README.md'),
      );
      expect(fixture.editors.opens.single.harnessHub, same(fixture.hub));

      // Switching to Beta from the sidebar minimizes Alpha and lands Beta on things.
      await tester.tap(
        find.descendant(
          of: find.byKey(WorkbenchSidebar.switchSectionKey),
          matching: find.text('Beta'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(fixture.layout.workbenchProject?.id, fixture.beta.id);
      expect(fixture.editors.isVisible, isFalse);
      expect(find.byKey(ProjectWorkbenchView.splitToggleKey), findsOneWidget);
      expect(find.byKey(ProjectWorkbenchView.codePanelKey), findsNothing);

      await tester.tap(find.byKey(ProjectWorkbenchView.codeTabKey));
      await pumpResolve(tester);

      expect(fixture.editors.opens, hasLength(2));
      expect(fixture.editors.opens.last.project.id, fixture.beta.id);
      expect(
        fixture.editors.opens.last.initialOpenPath,
        p.join(fixture.beta.path, 'README.md'),
      );
      expect(fixture.editors.opens.last.harnessHub, same(fixture.hub));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'CommandField.onOpenProject lands on things tab and passes shared HarnessHub + initialOpenPath',
    (tester) async {
      final fixture = await mount(tester);

      fixture.layout.showCenterOverlay((_) => const Text('Overlay'));
      await tester.pump();
      expect(find.text('Overlay'), findsOneWidget);

      await tester.enterText(find.byKey(CommandField.fieldKey), 'Beta');
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: find.byKey(CommandField.overlayKey),
          matching: find.text('Beta'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(fixture.layout.centerOverlay, isNull);
      expect(fixture.layout.workbenchProject?.id, fixture.beta.id);
      expect(find.byType(ProjectWorkbenchView), findsOneWidget);
      expect(find.byKey(ProjectWorkbenchView.splitToggleKey), findsOneWidget);
      expect(find.byKey(ProjectWorkbenchView.codePanelKey), findsNothing);
      expect(fixture.editors.opens, isEmpty);

      await tester.tap(find.byKey(ProjectWorkbenchView.codeTabKey));
      await pumpResolve(tester);

      expect(fixture.editors.opens, hasLength(1));
      expect(fixture.editors.opens.single.project.id, fixture.beta.id);
      expect(
        fixture.editors.opens.single.initialOpenPath,
        p.join(fixture.beta.path, 'README.md'),
      );
      expect(fixture.editors.opens.single.harnessHub, same(fixture.hub));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DesktopFolderDrop.onOpen lands on things tab and passes shared HarnessHub + initialOpenPath',
    (tester) async {
      const channel = MethodChannel('qflistudio/folder_drop.workbench_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            if (call.method == 'takePending') return const <Object?>[];
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final fixture = await mount(tester, folderDropChannel: channel);

      fixture.layout.showCenterOverlay((_) => const Text('Overlay'));
      await tester.pump();
      expect(find.text('Overlay'), findsOneWidget);

      await tester.runAsync(() async {
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              channel.name,
              const StandardMethodCodec().encodeMethodCall(
                MethodCall('incoming', <String, Object?>{
                  'id': 'drop-1',
                  'paths': <String>[fixture.beta.path],
                }),
              ),
              (_) {},
            );
      });
      await pumpResolve(tester);

      expect(fixture.layout.centerOverlay, isNull);
      expect(fixture.layout.workbenchProject?.id, fixture.beta.id);
      expect(find.byType(ProjectWorkbenchView), findsOneWidget);
      expect(find.byKey(ProjectWorkbenchView.splitToggleKey), findsOneWidget);
      expect(find.byKey(ProjectWorkbenchView.codePanelKey), findsNothing);
      expect(fixture.editors.opens, isEmpty);

      await tester.tap(find.byKey(ProjectWorkbenchView.codeTabKey));
      await pumpResolve(tester);

      expect(fixture.editors.opens, hasLength(1));
      expect(fixture.editors.opens.single.project.id, fixture.beta.id);
      expect(
        fixture.editors.opens.single.initialOpenPath,
        p.join(fixture.beta.path, 'README.md'),
      );
      expect(fixture.editors.opens.single.harnessHub, same(fixture.hub));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('CommandField.onSubmit routes non-empty text and ignores blank', (
    tester,
  ) async {
    final fixture = await mount(tester);

    // Whitespace-only input is ignored.
    await tester.enterText(find.byKey(CommandField.fieldKey), '   ');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(fixture.layout.activity, WorkbenchActivity.explorer);
    expect(fixture.editors.opens, isEmpty);

    // Without an active project, non-empty text switches to Agents view.
    await tester.enterText(
      find.byKey(CommandField.fieldKey),
      '  review release notes  ',
    );
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 200));
    expect(fixture.layout.activity, WorkbenchActivity.agents);
    expect(fixture.editors.opens, isEmpty);

    // With an active project, trimmed text opens the editor with composerPrefill and shared hub.
    fixture.layout.openProjectWorkbench(fixture.alpha);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(
      find.byKey(CommandField.fieldKey),
      '  fix login flow  ',
    );
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 200));

    expect(fixture.editors.opens, hasLength(1));
    final record = fixture.editors.opens.single;
    expect(record.project.id, fixture.alpha.id);
    expect(record.revealAgentPane, isTrue);
    expect(record.composerPrefill?.text, 'fix login flow');
    expect(record.harnessHub, same(fixture.hub));
    expect(tester.takeException(), isNull);
  });

  testWidgets('CommandField.onSubmit does not open Agent UI when offlineOnly', (
    tester,
  ) async {
    StudioProfile.current = const StudioProfile(
      id: 'java',
      appTitle: 'Offline test',
      templates: [ProjectTemplate.java],
      isOffline: true,
    );
    final fixture = await mount(tester);

    // Without active project: stays on explorer, does not switch to agents.
    await tester.enterText(
      find.byKey(CommandField.fieldKey),
      'do something online',
    );
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 200));
    expect(fixture.layout.activity, WorkbenchActivity.explorer);
    expect(fixture.editors.opens, isEmpty);

    // With active project: does not open Agent pane.
    fixture.layout.openProjectWorkbench(fixture.alpha);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(
      find.byKey(CommandField.fieldKey),
      'ask agent offline',
    );
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 200));
    expect(fixture.editors.opens, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('_SessionEditor.onProjectSelected preserves session.harnessHub', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final runDir = Directory.systemTemp.createTempSync('session_editor_hub_');
    addTearDown(() {
      if (runDir.existsSync()) runDir.deleteSync(recursive: true);
    });
    final alphaDir = Directory(p.join(runDir.path, 'Alpha'))
      ..createSync(recursive: true);
    final betaDir = Directory(p.join(runDir.path, 'Beta'))
      ..createSync(recursive: true);

    final auth = AuthStore();
    final settings = SettingsStore();
    final store = ProjectStore(
      storageFile: File(p.join(runDir.path, 'projects.json')),
    );
    final controller = RetainedEditorController();
    final sharedHub = HarnessHub(
      hosts: [
        FakeHarnessHost(
          id: 'local',
          label: 'Local',
          kind: HarnessHostKind.local,
        ),
      ],
      desktop: true,
    );

    await tester.runAsync(() async {
      await store.load();
      await store.addExisting(alphaDir.path);
      await store.addExisting(betaDir.path);
    });
    final alpha = store.projects.firstWhere((item) => item.name == 'Alpha');
    final beta = store.projects.firstWhere((item) => item.name == 'Beta');

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      controller.dispose();
      sharedHub.dispose();
      auth.dispose();
      settings.dispose();
      store.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: RetainedEditorHost(
          controller: controller,
          showRestoreControl: false,
          child: const SizedBox.shrink(),
        ),
      ),
    );
    controller.open(
      project: alpha,
      auth: auth,
      store: store,
      settings: settings,
      harnessHub: sharedHub,
    );
    await tester.pump(const Duration(milliseconds: 300));

    final alphaPage = tester.widget<EditorPage>(find.byType(EditorPage));
    expect(alphaPage.project.id, alpha.id);
    expect(alphaPage.harnessHub, same(sharedHub));
    expect(alphaPage.ownsHarnessHub, isFalse);

    alphaPage.onProjectSelected!.call(beta);
    await tester.pump(const Duration(milliseconds: 300));

    final betaPage = tester.widget<EditorPage>(find.byType(EditorPage));
    expect(betaPage.project.id, beta.id);
    expect(betaPage.harnessHub, same(sharedHub));
    expect(betaPage.ownsHarnessHub, isFalse);
    expect(tester.takeException(), isNull);

    // Unmount and drain EditorPage's post-frame scheduleTask timer and any
    // bounded one-shot timers inside the test body so invariant verification
    // sees no pending timers even on Flutter 3.41 (where _verifyInvariants
    // runs before addTearDown).
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  });
}
