import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/app.dart';
import 'package:qfli_studio_core/editor/editor_page.dart';
import 'package:qfli_studio_core/editor/editor_quick_bar.dart';
import 'package:qfli_studio_core/editor/retained_editor_host.dart';
import 'package:qfli_studio_core/editor/symbols_bar.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/pages/project_open_page.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/project_templates.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/shell/large_screen_workbench.dart';
import 'package:qfli_studio_core/shell/project_workbench_view.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';
import 'package:re_editor/re_editor.dart';

import 'support/fake_harness_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late PathProviderPlatform originalPaths;
  StudioProfile? originalProfile;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('qfli_mobile_embedded_');
    originalPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TemporaryPaths(root.path);
    await AppPaths.storageDirectory();
    await AppPaths.projectsRoot(create: true);
    await WorkspaceStore.instance.load(force: true);
  });

  tearDownAll(() async {
    PathProviderPlatform.instance = originalPaths;
    if (await root.exists()) await root.delete(recursive: true);
  });

  setUp(() => originalProfile = StudioProfile.current);
  tearDown(() => StudioProfile.current = originalProfile);

  testWidgets(
    'mobile ProjectWorkbenchView embeds editor below header and horizontal tabs',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final dir = root.createTempSync('wb_mobile_');
      final projectPath = p.join(dir.path, 'MintMobile');
      Directory(projectPath).createSync();
      final project = Project.create(
        name: 'MintMobile',
        path: projectPath,
        language: 'Java',
        type: 'java',
      );
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
      );
      final hub = HarnessHub(hosts: [host], desktop: false);
      addTearDown(() async => hub.dispose());

      final probeKey = GlobalKey<_KeepAliveProbeState>();
      var openCalls = 0;

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh', 'CN'),
          supportedLocales: StudioLocalizations.supportedLocales,
          localizationsDelegates: const [
            StudioLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: AppTheme.light,
          home: Scaffold(
            body: ProjectWorkbenchView(
              phonePage: true,
              project: project,
              hub: hub,
              embeddedEditorHost: _KeepAliveProbe(key: probeKey),
              onBackProjects: () {},
              onOpenFile: (_) {},
              onOpenEditor: () => openCalls++,
              onModeChanged: (_) {},
              onStartConversation: (_) {},
            ),
          ),
        ),
      );
      await _frames(tester);

      // Initially on 「事情」: editor slot is mounted offstage.
      expect(find.byKey(ProjectWorkbenchView.mobileTabBarKey), findsOneWidget);
      expect(find.byType(_KeepAliveProbe), findsNothing);
      expect(find.byType(_KeepAliveProbe, skipOffstage: false), findsOneWidget);
      final initialState = probeKey.currentState!;

      // Switch to 「代码」: header + horizontal tabs stay visible above editor slot.
      await tester.tap(find.byKey(ProjectWorkbenchView.codeTabKey));
      await _frames(tester);
      expect(openCalls, 1);
      expect(find.byKey(ProjectWorkbenchView.mobileTabBarKey), findsOneWidget);
      expect(
        find.byKey(ProjectWorkbenchView.embeddedEditorSlotKey),
        findsOneWidget,
      );
      expect(find.byType(_KeepAliveProbe), findsOneWidget);
      expect(
        tester.getRect(find.byKey(ProjectWorkbenchView.mobileTabBarKey)).bottom,
        lessThanOrEqualTo(
          tester
              .getRect(find.byKey(ProjectWorkbenchView.embeddedEditorSlotKey))
              .top,
        ),
      );

      // Switch away to 「在哪跑」 and back to 「代码」: same probe instance survives.
      await tester.tap(find.byKey(ProjectWorkbenchView.runtimeTabKey));
      await _frames(tester);
      expect(find.byType(_KeepAliveProbe), findsNothing);
      expect(probeKey.currentState, same(initialState));

      await tester.tap(find.byKey(ProjectWorkbenchView.codeTabKey));
      await _frames(tester);
      expect(find.byType(_KeepAliveProbe), findsOneWidget);
      expect(probeKey.currentState, same(initialState));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'mobile embedded EditorPage keeps quick bar, tabs, symbols, TabBarView, viewInsets, and QfliTokens background',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final dir = root.createTempSync('editor_mobile_');
      final projectPath = p.join(dir.path, 'Alpha');
      Directory(projectPath).createSync();
      final mainFile = File(p.join(projectPath, 'Main.java'))
        ..writeAsStringSync('class Main {}\n');
      final helperFile = File(p.join(projectPath, 'Helper.java'))
        ..writeAsStringSync('class Helper {}\n');
      File(p.join(projectPath, 'history.json')).writeAsStringSync(
        jsonEncode({
          'files': <String, Object?>{},
          'openFiles': ['Main.java', 'Helper.java'],
          'activeFile': 'Main.java',
        }),
      );
      final project = Project.create(
        name: 'Alpha',
        path: projectPath,
        language: 'Java',
        type: 'java',
      );
      final store = ProjectStore(
        storageFile: File(p.join(dir.path, 'projects.json')),
      );
      final auth = AuthStore(storageFile: File(p.join(dir.path, 'auth.json')));
      final settings = SettingsStore(
        storageFile: File(p.join(dir.path, 'settings.json')),
      );
      addTearDown(() async {
        await _unmount(tester);
        store.dispose();
        auth.dispose();
        settings.dispose();
      });

      Widget buildApp({required ThemeData theme, double keyboardBottom = 0}) =>
          MaterialApp(
            locale: const Locale('zh', 'CN'),
            supportedLocales: StudioLocalizations.supportedLocales,
            localizationsDelegates: const [
              StudioLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            theme: theme,
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(390, 844),
                viewInsets: EdgeInsets.only(bottom: keyboardBottom),
              ),
              child: EditorPage(
                project: project,
                auth: auth,
                store: store,
                settings: settings,
                initialOpenPath: mainFile.path,
                embedded: true,
                embeddedPresentation: EmbeddedEditorPresentation.mobile,
              ),
            ),
          );

      // Light theme: quick bar, tabs, TabBarView, and tokens.bg surface. The
      // symbols wait for the keyboard, as in the full-screen phone editor.
      await tester.pumpWidget(buildApp(theme: AppTheme.light));
      await _drainIo(
        tester,
        () => find.text('Helper.java').evaluate().isNotEmpty,
      );
      await _frames(tester);

      expect(find.byType(EditorQuickBar), findsOneWidget);
      expect(find.byType(SymbolsBar), findsNothing);
      expect(find.byType(TabBar), findsOneWidget);
      expect(find.byType(TabBarView), findsOneWidget);
      final lightScaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(lightScaffold.backgroundColor, const QfliTokens.light().bg);

      // Hide tabs via setting: TabBar hides, but TabBarView stays mounted.
      await settings.setShowEditorTabs(false);
      await _frames(tester);
      expect(find.byType(TabBar), findsNothing);
      expect(find.byType(TabBarView), findsOneWidget);
      await settings.setShowEditorTabs(true);
      await _frames(tester);

      // Dark theme + keyboard viewInsets: background aligns with dark tokens.bg
      // and editor bottom stays above the keyboard.
      await tester.pumpWidget(
        buildApp(theme: AppTheme.dark, keyboardBottom: 280),
      );
      await _frames(tester);
      final darkScaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(darkScaffold.backgroundColor, const QfliTokens.dark().bg);
      final paneRect = tester.getRect(
        find.byKey(const ValueKey('editor-pane-with-quick-bar')),
      );
      expect(paneRect.bottom, lessThanOrEqualTo(844 - 280));
      expect(find.byType(SymbolsBar), findsOneWidget);
      expect(find.byType(EditorQuickBar), findsNothing);
      expect(helperFile.existsSync(), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'LargeScreenWorkbench keeps embedded editor alive across the 720px threshold',
    (tester) async {
      StudioProfile.current = const StudioProfile(
        id: 'java',
        appTitle: 'Compact workbench test',
        productKey: StudioProductCatalog.jvmxKey,
        templates: [ProjectTemplate.java],
        isOffline: true,
        offlineOnly: false,
        entryFileNames: ['Main.java'],
        supportedFileExtensions: ['.java'],
      );
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);

      final dir = root.createTempSync('lsw_resize_');
      final projectPath = p.join(dir.path, 'Alpha');
      Directory(projectPath).createSync();
      File(p.join(projectPath, 'Main.java')).writeAsStringSync('class Main {}');
      final project = Project.create(
        name: 'Alpha',
        path: projectPath,
        language: 'Java',
        type: 'java',
      );
      final registry = File(p.join(dir.path, 'projects.json'))
        ..writeAsStringSync(
          jsonEncode({
            'version': 1,
            'projects': [project.toJson()],
          }),
        );
      final store = ProjectStore(storageFile: registry);
      final auth = AuthStore(storageFile: File(p.join(dir.path, 'auth.json')));
      final settings = SettingsStore(
        storageFile: File(p.join(dir.path, 'settings.json')),
      );
      final editors = RetainedEditorController();
      addTearDown(() async {
        await _unmount(tester);
        editors.dispose();
        store.dispose();
        auth.dispose();
        settings.dispose();
      });
      await tester.runAsync(store.load);

      await tester.pumpWidget(
        QfliApp(
          formFactor: AppFormFactor.desktop,
          store: store,
          auth: auth,
          settings: settings,
        ),
      );
      await _drainIo(tester, () => find.text('Alpha').evaluate().isNotEmpty);
      await _frames(tester);

      // Open project and switch to Code tab at desktop width (1000px).
      await tester.tap(find.text('Alpha').first);
      await _drainIo(
        tester,
        () => find.byType(ProjectWorkbenchView).evaluate().isNotEmpty,
      );
      await _frames(tester);
      await tester.tap(find.byKey(ProjectWorkbenchView.codeTabKey));
      await _drainIo(
        tester,
        () => find.byType(EditorPage).evaluate().isNotEmpty,
      );
      await _frames(tester);

      final editorState = tester.state(find.byType(EditorPage));
      expect(
        find.byKey(ProjectWorkbenchView.embeddedEditorSlotKey),
        findsOneWidget,
      );
      expect(find.byType(LargeScreenWorkbench), findsOneWidget);

      // Resize below 720px: editor stays embedded with the exact same State.
      tester.view.physicalSize = const Size(600, 800);
      await _frames(tester);
      expect(
        find.byKey(ProjectWorkbenchView.embeddedEditorSlotKey),
        findsOneWidget,
      );
      expect(find.byType(EditorPage), findsOneWidget);
      expect(tester.state(find.byType(EditorPage)), same(editorState));
      expect(find.byKey(ProjectWorkbenchView.codeTabKey), findsOneWidget);

      // Resize back above 720px: exact same State survives.
      tester.view.physicalSize = const Size(1000, 800);
      await _frames(tester);
      expect(tester.state(find.byType(EditorPage)), same(editorState));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ProjectOpenPage with initialOpenFile triggers a single route push and opens the file in the embedded slot',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final dir = root.createTempSync('open_file_single_');
      final projectPath = p.join(dir.path, 'Alpha');
      Directory(projectPath).createSync();
      final targetFile = File(p.join(projectPath, 'App.java'))
        ..writeAsStringSync('class App {}\n');
      final project = Project.create(
        name: 'Alpha',
        path: projectPath,
        language: 'Java',
        type: 'java',
      );
      final store = ProjectStore(
        storageFile: File(p.join(dir.path, 'projects.json')),
      );
      final auth = AuthStore(storageFile: File(p.join(dir.path, 'auth.json')));
      final settings = SettingsStore(
        storageFile: File(p.join(dir.path, 'settings.json')),
      );
      final hub = HarnessHub(hosts: const [], desktop: false);
      final controller = RetainedEditorController();
      final pushCounter = _PushCounterObserver();
      addTearDown(() async {
        await _unmount(tester);
        controller.dispose();
        hub.dispose();
        store.dispose();
        auth.dispose();
        settings.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh', 'CN'),
          supportedLocales: StudioLocalizations.supportedLocales,
          localizationsDelegates: const [
            StudioLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: AppTheme.light,
          navigatorObservers: [pushCounter, controller.navigatorObserver],
          builder: (context, child) =>
              RetainedEditorHost(controller: controller, child: child!),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () {
                    Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => ProjectOpenPage(
                          project: project,
                          store: store,
                          hub: hub,
                          initialTab: ProjectWorkbenchTab.code,
                          initialOpenFile: targetFile.path,
                          remoteHostOpener: () async => null,
                          openEditor:
                              (
                                ctx,
                                proj, {
                                initialOpenFile,
                                revealAgentPane = false,
                                session,
                                composerPrefill,
                              }) => openEditorPage(
                                ctx,
                                project: proj,
                                auth: auth,
                                store: store,
                                settings: settings,
                                initialOpenPath: initialOpenFile,
                                revealAgentPane: revealAgentPane,
                                harnessSession: session,
                                composerPrefill: composerPrefill,
                              ),
                        ),
                      ),
                    );
                  },
                  child: const Text('Open App.java'),
                ),
              ),
            ),
          ),
        ),
      );
      await _frames(tester);
      final baselinePushes = pushCounter.pushes;

      await tester.tap(find.text('Open App.java'));
      await _drainIo(tester, () => find.text('App.java').evaluate().isNotEmpty);
      await _frames(tester);

      // Exactly one route push for ProjectOpenPage.
      expect(pushCounter.pushes - baselinePushes, 1);
      expect(find.byType(ProjectOpenPage), findsOneWidget);
      expect(
        find.byKey(ProjectWorkbenchView.embeddedEditorSlotKey),
        findsOneWidget,
      );
      expect(find.text('App.java'), findsWidgets);

      // Back cleanly pops ProjectOpenPage to the previous screen.
      await tester.binding.handlePopRoute();
      await _frames(tester);
      expect(find.byType(ProjectOpenPage), findsNothing);
      expect(find.text('Open App.java'), findsOneWidget);
      expect(controller.isVisible, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('leaving the project and coming back keeps unsaved text', (
    tester,
  ) async {
    final controller = await _mountProjectPage(tester, root);
    await _openAppFile(tester);
    final editor = tester.state(find.byType(EditorPage));
    _code(tester).text = 'class App { /* not saved */ }';
    await tester.pump();

    await tester.binding.handlePopRoute();
    await _frames(tester);
    await _frames(tester);
    expect(find.byType(ProjectOpenPage), findsNothing);
    expect(controller.isVisible, isFalse);
    expect(editor.mounted, isTrue);

    await _openAppFile(tester);
    expect(find.byType(ProjectOpenPage), findsOneWidget);
    expect(tester.state(find.byType(EditorPage)), same(editor));
    expect(_code(tester).text, contains('not saved'));
    expect(tester.takeException(), isNull);
    await _unmount(tester);
  });

  testWidgets('Back closes the file drawer before it leaves the project', (
    tester,
  ) async {
    await _mountProjectPage(tester, root);
    await _openAppFile(tester);
    await tester.tap(find.byKey(const ValueKey('embedded-editor-drawer')));
    await _frames(tester);
    expect(find.byType(Drawer), findsOneWidget);

    await tester.binding.handlePopRoute();
    await _frames(tester);
    expect(find.byType(Drawer), findsNothing);
    expect(find.byType(ProjectOpenPage), findsOneWidget);
    expect(find.byType(EditorPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('typing folds the tabs, selecting brings cut, copy and paste', (
    tester,
  ) async {
    await _mountProjectPage(tester, root);
    await _openAppFile(tester);
    expect(find.byKey(ProjectWorkbenchView.mobileTabBarKey), findsOneWidget);
    expect(find.byType(EditorQuickBar), findsOneWidget);
    expect(find.byType(SymbolsBar), findsNothing);

    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await _frames(tester);
    expect(find.byKey(ProjectWorkbenchView.mobileTabBarKey), findsNothing);
    expect(find.byType(EditorQuickBar), findsNothing);
    expect(find.byType(SymbolsBar), findsOneWidget);
    expect(
      tester
          .getRect(find.byKey(const ValueKey('editor-pane-with-quick-bar')))
          .bottom,
      closeTo(844 - 300, 1),
    );

    tester.view.viewInsets = FakeViewPadding.zero;
    await _frames(tester);
    expect(find.byKey(ProjectWorkbenchView.mobileTabBarKey), findsOneWidget);
    expect(find.byType(EditorQuickBar), findsOneWidget);

    _code(tester).selection = const CodeLineSelection(
      baseIndex: 0,
      baseOffset: 0,
      extentIndex: 0,
      extentOffset: 5,
    );
    await _frames(tester);
    for (final action in ['全选', '剪切', '复制', '粘贴']) {
      expect(find.byTooltip(action), findsOneWidget, reason: action);
    }
    _code(tester).selection = const CodeLineSelection.collapsed(
      index: 0,
      offset: 0,
    );
    await _frames(tester);
    expect(find.byTooltip('剪切'), findsNothing);
    expect(find.byKey(const ValueKey('workbench-editor-run')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the phone editor keeps one row above the code', (tester) async {
    await _mountProjectPage(tester, root);
    await _openAppFile(tester);
    final row = tester.getRect(
      find.byKey(const ValueKey('workbench-editor-title-bar')),
    );
    final code = tester.getRect(find.byType(CodeEditor));
    final tools = tester.getRect(find.byType(EditorQuickBar));

    // File tree, file tab, run and more share that row, and the name of the
    // file shows once.
    for (final part in [
      find.byKey(const ValueKey('embedded-editor-drawer')),
      find.byType(TabBar),
      find.byKey(const ValueKey('workbench-editor-run')),
      find.byKey(const ValueKey('workbench-editor-more')),
    ]) {
      expect(row.contains(tester.getCenter(part)), isTrue, reason: '$part');
    }
    expect(find.text('App.java'), findsOneWidget);
    expect(code.top, closeTo(row.bottom, 1));
    // The tools are finger-sized and the last thing on the screen.
    expect(tools.top, greaterThanOrEqualTo(code.bottom));
    expect(tools.bottom, closeTo(844, 1));
    expect(
      tester.getSize(find.byKey(const ValueKey('quick-save'))).height,
      greaterThanOrEqualTo(44),
    );
    expect(find.byKey(const ValueKey('editor-status-bar')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('scrolling the code folds the project header and back', (
    tester,
  ) async {
    await _mountProjectPage(
      tester,
      root,
      source: [for (var i = 0; i < 200; i++) '// line $i'].join('\n'),
    );
    await _openAppFile(tester);
    final row = find.byKey(const ValueKey('workbench-editor-title-bar'));
    final resting = tester.getRect(row).top;
    expect(resting, greaterThan(0));

    await tester.drag(find.byType(CodeEditor), const Offset(0, -240));
    await _frames(tester);
    expect(find.byKey(ProjectWorkbenchView.mobileTabBarKey), findsNothing);
    expect(find.byKey(ProjectWorkbenchView.backKey), findsNothing);
    expect(tester.getRect(row).top, 0);

    await tester.drag(find.byType(CodeEditor), const Offset(0, 80));
    await _frames(tester);
    expect(find.byKey(ProjectWorkbenchView.mobileTabBarKey), findsOneWidget);
    expect(tester.getRect(row).top, resting);
    expect(tester.takeException(), isNull);
  });
}

/// A stand-in project list whose button opens App.java in the real
/// [ProjectOpenPage], under the app-level host as in the phone app.
Future<RetainedEditorController> _mountProjectPage(
  WidgetTester tester,
  Directory root, {
  String source = 'class App {}\n',
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final dir = root.createTempSync('project_page_');
  final projectPath = p.join(dir.path, 'Alpha');
  Directory(projectPath).createSync();
  final file = File(p.join(projectPath, 'App.java'))
    ..writeAsStringSync(source);
  final project = Project.create(
    name: 'Alpha',
    path: projectPath,
    language: 'Java',
    type: 'java',
  );
  final store = ProjectStore(
    storageFile: File(p.join(dir.path, 'projects.json')),
  );
  final auth = AuthStore(storageFile: File(p.join(dir.path, 'auth.json')));
  final settings = SettingsStore(
    storageFile: File(p.join(dir.path, 'settings.json')),
  );
  final hub = HarnessHub(hosts: const [], desktop: false);
  final controller = RetainedEditorController();
  addTearDown(() async {
    await _unmount(tester);
    controller.dispose();
    hub.dispose();
    store.dispose();
    auth.dispose();
    settings.dispose();
  });

  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh', 'CN'),
      supportedLocales: StudioLocalizations.supportedLocales,
      localizationsDelegates: const [
        StudioLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.light,
      navigatorObservers: [controller.navigatorObserver],
      builder: (context, child) => RetainedEditorHost(
        controller: controller,
        showRestoreControl: false,
        child: child!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => ProjectOpenPage(
                    project: project,
                    store: store,
                    hub: hub,
                    initialTab: ProjectWorkbenchTab.code,
                    initialOpenFile: file.path,
                    remoteHostOpener: () async => null,
                    openEditor:
                        (
                          context,
                          project, {
                          initialOpenFile,
                          revealAgentPane = false,
                          session,
                          composerPrefill,
                        }) => openEditorPage(
                          context,
                          project: project,
                          auth: auth,
                          store: store,
                          settings: settings,
                          initialOpenPath: initialOpenFile,
                          revealAgentPane: revealAgentPane,
                          harnessSession: session,
                          composerPrefill: composerPrefill,
                        ),
                  ),
                ),
              ),
              child: const Text('Open project'),
            ),
          ),
        ),
      ),
    ),
  );
  await _frames(tester);
  return controller;
}

Future<void> _openAppFile(WidgetTester tester) async {
  await tester.tap(find.text('Open project'));
  await _drainIo(tester, () => find.byType(CodeEditor).evaluate().isNotEmpty);
  await _frames(tester);
  await _frames(tester);
}

CodeLineEditingController _code(WidgetTester tester) =>
    tester.widget<CodeEditor>(find.byType(CodeEditor)).controller!;

class _KeepAliveProbe extends StatefulWidget {
  const _KeepAliveProbe({super.key});

  @override
  State<_KeepAliveProbe> createState() => _KeepAliveProbeState();
}

class _KeepAliveProbeState extends State<_KeepAliveProbe> {
  @override
  Widget build(BuildContext context) => const Center(child: Text('Probe'));
}

class _PushCounterObserver extends NavigatorObserver {
  int pushes = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushes++;
  }
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 500));
  }
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _drainIo(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(done(), isTrue);
}

class _TemporaryPaths extends PathProviderPlatform {
  _TemporaryPaths(this.root);

  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getTemporaryPath() async => p.join(root, 'tmp');
}
