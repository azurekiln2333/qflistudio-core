// Focused tests for the home → ProjectWorkbenchPage navigation (screens.md §1
// 项目行 → 项目页). The card tap pushes the workbench page; the workbench page's
// 「打开编辑器」 button opens the retained editor through the existing
// `openEditorPage` host. Do not run locally.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/app.dart';
import 'package:qfli_studio_core/editor/retained_editor_host.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/pages/home_page.dart';
import 'package:qfli_studio_core/pages/home_project_tabs.dart';
import 'package:qfli_studio_core/pages/project_workbench_page.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/local_store_backend.dart';
import 'package:qfli_studio_core/services/project_templates.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late PathProviderPlatform originalPaths;
  StudioProfile? originalProfile;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('qfli_home_workbench_');
    originalPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TemporaryPaths(root.path);
    await AppPaths.storageDirectory();
    await AppPaths.projectsRoot(create: true);
  });

  setUp(() {
    originalProfile = StudioProfile.current;
    StudioProfile.current = const StudioProfile(
      id: 'studio',
      appTitle: 'QFLIStudioN',
      templates: [ProjectTemplate.java],
      isOffline: false,
      productKey: StudioProductCatalog.qfliStudioKey,
    );
  });

  tearDown(() {
    StudioProfile.current = originalProfile;
  });

  tearDownAll(() {
    PathProviderPlatform.instance = originalPaths;
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  testWidgets('tapping a project card pushes ProjectWorkbenchPage', (
    tester,
  ) async {
    final fixture = await _mount(tester, root, loggedIn: true);

    // The project list shows the seeded project.
    expect(find.text('Alpha'), findsOneWidget);

    // Tap the card: the workbench page is pushed, not the editor directly.
    await tester.tap(find.text('Alpha'));
    await _settle(tester);

    expect(find.byType(ProjectWorkbenchPage), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('事情'), findsOneWidget);
    expect(find.text('代码'), findsOneWidget);
    expect(find.text('构建'), findsOneWidget);
    expect(find.text('上线'), findsOneWidget);
    expect(find.text('备份'), findsOneWidget);
    expect(find.text('在哪跑'), findsOneWidget);
    // No editor yet: the retained editor host is not visible.
    final editors = tester.widget<RetainedEditorHost>(
      find.byType(RetainedEditorHost),
    );
    expect(editors.controller.isVisible, isFalse);
    expect(tester.takeException(), isNull);
    fixture.dispose();
  });

  testWidgets('the workbench page 「打开编辑器」 opens the retained editor', (
    tester,
  ) async {
    final fixture = await _mount(tester, root, loggedIn: true);

    await tester.tap(find.text('Alpha'));
    await _settle(tester);
    expect(find.byType(ProjectWorkbenchPage), findsOneWidget);

    // The workbench page's 「打开编辑器」 button routes through the host.
    await tester.tap(find.text('打开编辑器'));
    await _settle(tester);

    // The retained editor is now visible.
    final editors = tester.widget<RetainedEditorHost>(
      find.byType(RetainedEditorHost),
    );
    expect(editors.controller.isVisible, isTrue);
    expect(editors.controller.activeProject?.name, 'Alpha');
    expect(tester.takeException(), isNull);
    fixture.dispose();
  });
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

Future<_Fixture> _mount(
  WidgetTester tester,
  Directory root, {
  bool loggedIn = false,
}) async {
  tester.view.physicalSize = const Size(700, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final fixture = _Fixture.create(root);
  await tester.runAsync(fixture.projects.load);
  if (loggedIn) {
    await tester.runAsync(
      () => fixture.auth.signIn(
        'token-workbench',
        const CommunityUser(
          id: 'u1',
          username: 'tester',
          nickname: 'Tester',
          bio: '',
          avatarColor: '#2196F3',
          points: 0,
          checkinStreak: 0,
          provider: 'local',
        ),
      ),
    );
    await _settle(tester);
  }
  await tester.pumpWidget(
    QfliApp(
      formFactor: AppFormFactor.phone,
      store: fixture.projects,
      auth: fixture.auth,
      settings: fixture.settings,
    ),
  );
  await _settle(tester);
  return fixture;
}

class _Fixture {
  _Fixture(this.directory, this.projects, this.auth, this.settings);

  final Directory directory;
  final ProjectStore projects;
  final AuthStore auth;
  final SettingsStore settings;

  factory _Fixture.create(Directory root) {
    final directory = root.createTempSync('workbench_');
    final projectDirectory = Directory(p.join(directory.path, 'Alpha'))
      ..createSync();
    File(
      p.join(projectDirectory.path, 'Main.java'),
    ).writeAsStringSync('class Main {}');
    final project = Project.create(
      name: 'Alpha',
      path: projectDirectory.path,
      language: 'Java',
      type: 'java',
    );
    final registry = File(p.join(directory.path, 'projects.json'))
      ..writeAsStringSync(
        jsonEncode({
          'version': 1,
          'projects': [project.toJson()],
        }),
      );
    return _Fixture(
      directory,
      ProjectStore(storageFile: registry),
      AuthStore(),
      SettingsStore(),
    );
  }

  void dispose() {
    projects.dispose();
    auth.dispose();
    settings.dispose();
  }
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
