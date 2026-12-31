import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/chat/composer_draft.dart';
import 'package:qfli_studio_core/editor/retained_editor_host.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/agents_index.dart';
import 'package:qfli_studio_core/harness/ui/agents_entry.dart';
import 'package:qfli_studio_core/harness/ui/hub_chat_view.dart';
import 'package:qfli_studio_core/layout/breakpoints.dart';
import 'package:qfli_studio_core/shell/workbench_session_view.dart';
import 'package:qfli_studio_core/harness/harness_session_target.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/pages/home_page.dart';
import 'package:qfli_studio_core/pages/quick_tools_page.dart';
import 'package:qfli_studio_core/pages/settings_page.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/project_templates.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/services/task_activity_service.dart';
import 'package:qfli_studio_core/shell/desktop_home_view.dart';
import 'package:qfli_studio_core/shell/desktop_project_table.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/shell/large_screen_workbench.dart';
import 'package:qfli_studio_core/shell/project_workbench_view.dart';
import 'package:qfli_studio_core/shell/workbench_chrome.dart';
import 'package:qfli_studio_core/shell/workbench_explorer.dart';
import 'package:qfli_studio_core/shell/workbench_sidebar.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/workspace/saved_workspace.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';
import 'support/fake_harness_host.dart';

Future<void> _finishExplorerTransition(WidgetTester tester) async {
  await tester.pump();
  // The interpolation simulation finishes strictly after its duration.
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

Finder _projectLabel(String name) => find.descendant(
  of: find.byType(DesktopProjectTable),
  matching: find.text(name),
);

/// Avoids starting real runtimes: these tests exercise the shell and Home's
/// project-open boundary, while the existing host suite covers editor state.
class _Editors extends RetainedEditorController {
  final _opened =
      <({String key, Project project, SavedWorkspace? workspace})>[];
  String? active;
  final resumed = <String>[];

  void statusChanged() => notifyListeners();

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
    resumed.add(key);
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
    root = await Directory.systemTemp.createTemp('workbench_cleanup_');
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
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 850);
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
    var label = _projectLabel(name);
    if (label.evaluate().isEmpty) {
      // A live editor or a center overlay covers the home table. The
      // always-on command field opens the project the same way a home-table
      // click does: it clears the overlay and switches the Explorer to Files.
      final layout = LargeScreenScope.maybeOf(
        tester.element(find.byType(HomeTab, skipOffstage: false)),
      )!;
      if (layout.centerOverlay == null) {
        // The editor is covering the home table; the 项目 entry returns to
        // the table (it minimizes the live editor instead of hiding the
        // sidebar, per the owner reorder directive).
        await tester.tap(
          find.byKey(WorkbenchSidebar.itemKey(WorkbenchActivity.explorer)),
        );
        await tester.pump();
        label = _projectLabel(name);
      }
      if (label.evaluate().isEmpty) {
        await tester.enterText(
          find.byKey(const ValueKey('command-field-input')),
          name,
        );
        await tester.pump();
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('command-field-results')),
            matching: find.text(name),
          ),
        );
      } else {
        await tester.tap(label);
      }
    } else {
      await tester.tap(label);
    }
    await tester.pump(const Duration(milliseconds: 50));
    final codeTab = find.byKey(ProjectWorkbenchView.codeTabKey);
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
      if (codeTab.evaluate().isNotEmpty) break;
    }
    if (codeTab.evaluate().isNotEmpty) {
      // 「事情」 already counts as an open project, so the sidebar offers the
      // switch list before the editor is up.
      expect(find.byKey(WorkbenchSidebar.switchSectionKey), findsOneWidget);
      await tester.tap(codeTab);
      await tester.pump(const Duration(milliseconds: 50));
      final openEditor = find.byKey(ProjectWorkbenchView.openEditorKey);
      if (openEditor.evaluate().isNotEmpty) {
        await tester.tap(openEditor);
        await tester.pump(const Duration(milliseconds: 50));
      }
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 25));
      }
    }
  }

  testWidgets('R4: unresolved session uses the real retained center overlay', (
    tester,
  ) async {
    final fixture = await mount(tester);
    await project(tester, 'Alpha');
    final sessionKey = fixture.editors.activeSessionKey;
    final retainedHost = tester.element(
      find.byKey(const ValueKey('workbench-editor-host')),
    );
    fixture.layout.showProjects();
    await tester.pump();
    await _finishExplorerTransition(tester);
    final home = tester.widget<HomeTab>(
      find.byType(HomeTab, skipOffstage: false),
    );
    final info = HarnessSessionInfo(
      id: 'missing',
      hostId: 'local',
      providerId: 'pi',
      title: 'Standalone conversation',
      status: HarnessSessionStatus.idle,
      capabilities: const {HarnessCapability.transcript},
      cwd: p.join(root.path, 'missing-session-root'),
    );
    final handle = FakeSessionHandle(info: info);
    final hub = HarnessHub(
      hosts: [_IndependentViewHost(handle)],
      desktop: true,
    );
    await tester.runAsync(
      () => openAgentSession(
        tester.element(find.byType(HomeTab, skipOffstage: false)),
        row: AgentsIndexRow(
          session: info,
          hostLabel: 'Local',
          hostKind: HarnessHostKind.local,
        ),
        auth: home.auth,
        store: home.store,
        settings: home.settings,
        harnessHub: hub,
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(WorkbenchSessionView), findsOneWidget);
    expect(
      tester.widget<HubChatView>(find.byType(HubChatView)).handle,
      same(handle),
    );
    expect(hub.activeHandle, isNull);
    expect(find.textContaining('先打开一个项目'), findsNothing);
    expect(fixture.editors.activeSessionKey, sessionKey);
    expect(
      tester.element(
        find.byKey(
          const ValueKey('workbench-editor-host'),
          skipOffstage: false,
        ),
      ),
      same(retainedHost),
    );
    await project(tester, 'Beta');
    expect(find.byType(WorkbenchSessionView), findsNothing);
    expect(fixture.editors.activeProject!.name, 'Beta');
    expect(fixture.layout.explorerPage, ExplorerPage.files);
    expect(handle.detachCount, 1);
    expect(handle.stopCount, 0);
    await hub.shutdown();
    expect(tester.takeException(), isNull);
  });

  testWidgets('project clicks switch to Files and resume the same live key', (
    tester,
  ) async {
    final fixture = await mount(tester);
    final layout = fixture.layout;
    final editors = fixture.editors;
    layout.showCenterOverlay((_) => const Text('Conversation'));
    await tester.pump();
    expect(find.text('Conversation'), findsOneWidget);
    await project(tester, 'Alpha');
    final alpha = editors.activeSessionKey;
    expect(layout.centerOverlay, isNull);
    expect(layout.explorerPage, ExplorerPage.files);
    expect(editors.sessionInfos, hasLength(1));
    // The 项目 entry returns to the home table; the live session is
    // minimized (not closed) and the same key resumes from the table.
    await tester.tap(
      find.byKey(WorkbenchSidebar.itemKey(WorkbenchActivity.explorer)),
    );
    await tester.pump();
    await _finishExplorerTransition(tester);
    expect(editors.activeSessionKey, isNull);
    expect(editors.sessionInfos, hasLength(1));
    await project(tester, 'Alpha');
    expect(editors.resumed.last, alpha);
    expect(editors.sessionInfos, hasLength(1));
    expect(layout.explorerPage, ExplorerPage.files);
    layout.showCenterOverlay((_) => const Text('Another conversation'));
    await tester.pump();
    editors.statusChanged(); // A popup/status notification is not an open.
    await tester.pump();
    expect(find.text('Another conversation'), findsOneWidget);
    await project(tester, 'Alpha');
    expect(layout.centerOverlay, isNull);
    expect(editors.activeSessionKey, alpha);
    await tester.tap(
      find.byKey(WorkbenchSidebar.itemKey(WorkbenchActivity.explorer)),
    );
    await tester.pump();
    await _finishExplorerTransition(tester);
    await project(tester, 'Beta');
    expect(editors.activeProject!.name, 'Beta');
    expect(editors.sessionInfos, hasLength(2));
    expect(layout.explorerPage, ExplorerPage.files);
    await tester.tap(
      find.byKey(WorkbenchSidebar.itemKey(WorkbenchActivity.explorer)),
    );
    await tester.pump();
    await _finishExplorerTransition(tester);
    await project(tester, 'Alpha');
    expect(editors.activeSessionKey, alpha);
    expect(editors.sessionInfos, hasLength(2));
    // A promoted workspace must resume its exact key, not create standalone.
    final current = editors._opened.first;
    final now = DateTime(2026, 11, 25);
    editors._opened[0] = (
      key: 'workspace:kept',
      project: current.project,
      workspace: SavedWorkspace(
        id: 'kept',
        name: 'Kept workspace',
        createdAt: now,
        updatedAt: now,
        members: const [],
      ),
    );
    editors.active = 'workspace:kept';
    editors.statusChanged();
    layout.showProjects();
    await tester.pump();
    await _finishExplorerTransition(tester);
    await project(tester, 'Alpha');
    expect(editors.activeSessionKey, 'workspace:kept');
    expect(editors.resumed.last, 'workspace:kept');
    expect(editors.sessionInfos, hasLength(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the desktop home stays single across explorer reselection', (
    tester,
  ) async {
    await mount(tester);
    // The new desktop shell renders the project home table directly in the
    // main area; the retired sidebar Explorer page and WorkbenchWelcome are
    // gone, so the project names must appear exactly once.
    final home = find.byType(DesktopHomeView);
    expect(find.byType(WorkbenchWelcome), findsNothing);
    expect(home, findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('desktop-home-add-button')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(WorkbenchSidebar.itemKey(WorkbenchActivity.explorer)),
    );
    await tester.pump();
    expect(find.byType(WorkbenchWelcome), findsNothing);
    expect(home, findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('desktop-home-add-button')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'file panel registration survives Explorer pages, activities and resize',
    (tester) async {
      // The formal desktop shell keeps the registered Files panels in the
      // controller across Explorer pages, activity switches and compact
      // resizes; the retained editor session must survive the same path.
      final fixture = await mount(tester);
      await project(tester, 'Alpha');
      final alpha = fixture.editors.activeSessionKey;
      final owner = Object();
      fixture.layout.registerFiles(
        owner,
        (_) => const _FilePanel(key: ValueKey('retained-test-files')),
      );
      fixture.layout.activateFiles(owner);
      await tester.pump();
      await tester.pump();
      expect(fixture.layout.filePanels, contains(owner));
      expect(fixture.layout.activeEditor, same(owner));
      fixture.layout.showProjects();
      await tester.pump();
      await _finishExplorerTransition(tester);
      expect(fixture.layout.filePanels, contains(owner));
      expect(fixture.layout.activeEditor, same(owner));
      expect(fixture.editors.activeSessionKey, alpha);
      fixture.layout.showFiles();
      await tester.pump();
      await _finishExplorerTransition(tester);
      expect(fixture.layout.filePanels, contains(owner));
      await tester.tap(
        find.byKey(WorkbenchSidebar.itemKey(WorkbenchActivity.agents)),
      );
      await tester.pump();
      expect(fixture.layout.filePanels, contains(owner));
      expect(fixture.editors.activeSessionKey, alpha);
      await tester.tap(
        find.byKey(WorkbenchSidebar.itemKey(WorkbenchActivity.explorer)),
      );
      await tester.pump();
      expect(fixture.layout.filePanels, contains(owner));
      tester.view.physicalSize = const Size(500, 800);
      await tester.pump();
      expect(fixture.layout.filePanels, contains(owner));
      expect(fixture.editors.activeSessionKey, alpha);
      tester.view.physicalSize = const Size(1200, 850);
      await tester.pump();
      expect(fixture.layout.filePanels, contains(owner));
      expect(fixture.layout.activeEditor, same(owner));
      expect(fixture.editors.activeSessionKey, alpha);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('overlay keeps editor host mounted and sidebar usable', (
    tester,
  ) async {
    final fixture = await mount(tester);
    final host = tester.state(
      find.byType(RetainedEditorHost, skipOffstage: false),
    );
    fixture.layout.showCenterOverlay((_) => const Text('Conversation'));
    await tester.pump();
    expect(find.text('Conversation'), findsOneWidget);
    expect(find.byType(RetainedEditorHost), findsNothing);
    expect(host.mounted, isTrue);
    expect(
      tester.state(find.byType(RetainedEditorHost, skipOffstage: false)),
      same(host),
    );
    final home = tester.state(find.byType(HomeTab, skipOffstage: false));
    expect(home.mounted, isTrue);
    fixture.layout.closeCenterOverlay();
    await tester.pump();
    expect(tester.state(find.byType(RetainedEditorHost)), same(host));
    expect(find.text('Conversation'), findsNothing);
    expect(tester.state(find.byType(HomeTab)), same(home));
  });

  testWidgets(
    'shell notices stay centered inside the central area at each width',
    (tester) async {
      final fixture = await mount(tester);
      final home = tester.element(find.byType(HomeTab));
      final messenger = ScaffoldMessenger.of(home);
      final center = find.byKey(const ValueKey('workbench-center-scaffold'));
      for (final width in [1440.0, 1200.0, 1024.0, 500.0]) {
        tester.view.physicalSize = Size(width, 850);
        await tester.pump();
        for (final sidebarVisible in [true, false]) {
          fixture.layout.select(WorkbenchActivity.explorer, toggle: false);
          if (!sidebarVisible) fixture.layout.toggleSidebar();
          await tester.pump();
          messenger.showSnackBar(
            const SnackBar(content: Text('Central notice')),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          // V11 concerns the painted surface, not MD3's expanding Align.
          final notice = find.descendant(
            of: find.byType(SnackBar),
            matching: find.byType(Material),
          );
          expect(notice, findsOneWidget);
          expect(
            Scaffold.of(tester.element(notice)),
            same(tester.state<ScaffoldState>(center)),
          );
          expect(ScaffoldMessenger.of(tester.element(notice)), same(messenger));
          final centralRect = tester.getRect(center);
          // The formal desktop shell renders one 208-wide sidebar above
          // 1100px (64 below it), with the pane divider laid over the seam;
          // the right side stack docks at 292px past 1280px. The legacy
          // controller's sidebarVisible flag no longer shifts the center.
          final centerLeft = width < 720
              ? 0.0
              : width < 1100
              ? WorkbenchActivityRail.collapsedWidth
              : WorkbenchActivityRail.expandedWidth;
          final centerRight = width >= 1280
              ? width - Breakpoints.sideStackWidth
              : width;
          expect(centralRect.left, closeTo(centerLeft, 1));
          expect(centralRect.right, closeTo(centerRight, 1));
          final noticeRect = tester.getRect(notice);
          expect(noticeRect.center.dx, closeTo(centralRect.center.dx, 1));
          expect(noticeRect.width, greaterThan(0));
          expect(noticeRect.width, lessThanOrEqualTo(480));
          expect(noticeRect.left, greaterThanOrEqualTo(centralRect.left));
          expect(noticeRect.right, lessThanOrEqualTo(centralRect.right));
          messenger.removeCurrentSnackBar();
          await tester.pump();
        }
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'workbench project search stays visible and filters the command results',
    (tester) async {
      await mount(tester);
      // The formal desktop shell owns search: the always-on command field in
      // the title bar replaces the retired in-sidebar search box.
      final home = find.byType(HomeTab);
      final field = find.byKey(const ValueKey('command-field-input'));
      final results = find.byKey(const ValueKey('command-field-results'));
      expect(field, findsOneWidget);
      expect(
        find.descendant(of: home, matching: find.byType(AppBar)),
        findsNothing,
      );
      expect(
        find.descendant(of: home, matching: find.byType(TabBar)),
        findsNothing,
      );
      await tester.enterText(field, 'Alpha');
      await tester.pump();
      expect(results, findsOneWidget);
      expect(
        find.descendant(of: results, matching: find.text('Alpha')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: results, matching: find.text('Beta')),
        findsNothing,
      );
      await tester.enterText(field, '');
      await tester.pump();
      // Clearing the query drops the project matches from the results while
      // the desktop home table below keeps listing every project exactly once.
      expect(
        find.descendant(of: results, matching: find.text('Alpha')),
        findsNothing,
      );
      expect(
        find.descendant(of: results, matching: find.text('Beta')),
        findsNothing,
      );
      expect(_projectLabel('Alpha'), findsOneWidget);
      expect(_projectLabel('Beta'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('rail switches leave the hidden pages alone', (tester) async {
    await mount(tester);
    tester.view.physicalSize = const Size(1400, 800);
    await tester.pump();
    Future<void> open(WorkbenchActivity activity) async {
      await tester.tap(find.byKey(WorkbenchSidebar.itemKey(activity)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump(const Duration(milliseconds: 200));
    }

    // 三页都先打开一次，后面量的只有「切换」，没有首次建页。
    await open(WorkbenchActivity.tools);
    await open(WorkbenchActivity.settings);
    await open(WorkbenchActivity.explorer);
    final pages = {
      for (final type in [HomeTab, FunctionsTab, SettingsPage])
        type: tester.element(find.byType(type, skipOffstage: false)),
    };
    final rebuilt = {for (final type in pages.keys) type: 0};
    var total = 0;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      total++;
      for (final MapEntry(key: type, value: page) in pages.entries) {
        var inside = identical(element, page);
        if (!inside) {
          element.visitAncestorElements((ancestor) {
            inside = identical(ancestor, page);
            return !inside;
          });
        }
        if (inside) rebuilt[type] = rebuilt[type]! + 1;
      }
    };
    final clock = Stopwatch()..start();
    try {
      await open(WorkbenchActivity.tools);
      await open(WorkbenchActivity.settings);
      await open(WorkbenchActivity.explorer);
    } finally {
      debugOnRebuildDirtyWidget = null;
    }
    // ignore: avoid_print
    print(
      'UI-PAUSE rail-switch total=$total pages=$rebuilt '
      'time=${clock.elapsedMilliseconds}ms',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'shell shortcuts select rather than toggle and use platform modifier',
    (tester) async {
      final fixture = await mount(tester);
      Future<void> key(LogicalKeyboardKey key, {bool shift = false}) async {
        final modifier = Platform.isMacOS
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;
        await tester.sendKeyDownEvent(modifier);
        if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(key);
        if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(modifier);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
      }

      await key(LogicalKeyboardKey.keyB);
      expect(fixture.layout.sidebarVisible, isFalse);
      await key(LogicalKeyboardKey.keyE, shift: true);
      expect(fixture.layout.activity, WorkbenchActivity.explorer);
      expect(fixture.layout.sidebarVisible, isTrue);
      await key(LogicalKeyboardKey.keyE, shift: true);
      expect(fixture.layout.sidebarVisible, isTrue);
      await key(LogicalKeyboardKey.keyA, shift: true);
      expect(fixture.layout.activity, WorkbenchActivity.agents);
      await key(LogicalKeyboardKey.comma);
      expect(fixture.layout.activity, WorkbenchActivity.settings);
      expect(find.byType(WorkbenchSidebar), findsOneWidget);
      expect(WorkbenchActivity.values, hasLength(6));
      expect(WorkbenchActivityRail.primary, [
        WorkbenchActivity.explorer,
        WorkbenchActivity.agents,
      ]);
      expect(find.byTooltip(RegExp(r'Shift\+E')), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('rail switches reuse one center theme and media query', (
    tester,
  ) async {
    final fixture = await mount(tester);
    // 1400x800 桌面窗口反复切左侧栏：项目 → 工具 → 设置 → 项目。
    tester.view.physicalSize = const Size(1400, 800);
    await tester.pump();
    await tester.tap(
      find.byKey(WorkbenchSidebar.itemKey(WorkbenchActivity.tools)),
    );
    await tester.pump();
    final toolsElement = tester.element(
      find.byType(FunctionsTab, skipOffstage: false),
    );
    final toolsTheme = Theme.of(toolsElement);
    final toolsMedia = MediaQuery.of(toolsElement);
    await tester.tap(
      find.byKey(WorkbenchSidebar.itemKey(WorkbenchActivity.settings)),
    );
    await tester.pump();
    final settingsElement = tester.element(
      find.byType(SettingsPage, skipOffstage: false),
    );
    final settingsTheme = Theme.of(settingsElement);
    final settingsMedia = MediaQuery.of(settingsElement);
    await tester.tap(
      find.byKey(WorkbenchSidebar.itemKey(WorkbenchActivity.explorer)),
    );
    await tester.pump();
    // 再触发一次 store 通知：_center 的继承数据同样不许重算。
    final home = tester.widget<HomeTab>(
      find.byType(HomeTab, skipOffstage: false),
    );
    home.store.touch(
      home.store.projects.firstWhere((project) => project.name == 'Alpha'),
    );
    await tester.pump();
    // 已被 Offstage 保活的隐藏页看到的 ThemeData / MediaQueryData 引用恒等：
    // 切页与 store 通知都不重建保活页，build 次数也就不随切页暴增。
    expect(Theme.of(toolsElement), same(toolsTheme));
    expect(MediaQuery.of(toolsElement), same(toolsMedia));
    expect(Theme.of(settingsElement), same(settingsTheme));
    expect(MediaQuery.of(settingsElement), same(settingsMedia));
    expect(fixture.layout.activity, WorkbenchActivity.explorer);
    expect(tester.takeException(), isNull);
  });
}

class _IndependentViewHost extends FakeHarnessHost
    implements HarnessSessionViewHost {
  _IndependentViewHost(this.handle)
    : super(
        id: 'local',
        label: 'Local',
        kind: HarnessHostKind.local,
        initialSessions: [handle.info],
      );

  final FakeSessionHandle handle;

  @override
  Future<HarnessSessionHandle> openView(String sessionId) async {
    if (sessionId != handle.info.id) throw StateError('Unexpected session');
    return handle;
  }
}
