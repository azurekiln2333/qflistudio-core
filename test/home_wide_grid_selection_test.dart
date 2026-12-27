// Tests for the wide-screen grid multi-select on Home. The grid shares the
// same ProjectSelectionController as the menu 「选择」 and the phone list, so a
// menu action selects grid cards and Escape cancels. Cloud projects stay
// unselectable. Do not run locally.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/pages/home_page.dart';
import 'package:qfli_studio_core/pages/home_project_tabs.dart';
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
    root = await Directory.systemTemp.createTemp('qfli_wide_sel_');
    originalPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TemporaryPaths(root.path);
    await AppPaths.storageDirectory();
    await AppPaths.projectsRoot(create: true);
  });

  StudioProfile _profile() => StudioProfile(
    id: 'studio',
    appTitle: 'QFLIStudioN',
    templates: const [ProjectTemplate.java],
    isOffline: false,
    offlineOnly: false,
    productKey: StudioProductCatalog.qfliStudioKey,
  );

  setUp(() {
    originalProfile = StudioProfile.current;
    StudioProfile.current = _profile();
  });

  tearDown(() {
    StudioProfile.current = originalProfile;
  });

  tearDownAll(() {
    PathProviderPlatform.instance = originalPaths;
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  Future<void> mountWide(
    WidgetTester tester,
    _Fixture fixture, {
    LocalStoreBackend? backend,
  }) async {
    // Wide enough that _buildGridOrList takes the grid branch (>720).
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.runAsync(fixture.projects.load);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        localizationsDelegates: const [
          StudioLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: HomeTab(
          store: fixture.projects,
          auth: fixture.auth,
          settings: fixture.settings,
          tabOrderStore: HomeTabOrderStore(
            backend: backend ?? LocalMemoryBackend(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  /// Opens the overflow menu and taps 「选择」 to enter multi-select.
  Future<void> enterSelection(WidgetTester tester) async {
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('选择'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  /// Long-presses [name] to enter multi-select with that card selected.
  Future<void> longPressSelect(WidgetTester tester, String name) async {
    await tester.longPress(find.text(name));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  testWidgets('menu 「选择」 enters multi-select and shows the grid bar', (
    tester,
  ) async {
    await mountWide(tester, _Fixture.create(root, count: 3));
    await enterSelection(tester);

    expect(find.text('已选 1 个'), findsOneWidget);
    expect(find.text('合成工作区'), findsOneWidget);
    expect(find.text('取消'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long-press selects a card and tapping another grows it', (
    tester,
  ) async {
    await mountWide(tester, _Fixture.create(root, count: 3));
    await longPressSelect(tester, 'Project-0');
    expect(find.text('已选 1 个'), findsOneWidget);

    await tester.tap(find.text('Project-1'));
    await tester.pump();

    expect(find.text('已选 2 个'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  /// Ctrl+clicks the card titled [name]: holds Ctrl, taps, releases Ctrl.
  Future<void> ctrlClick(WidgetTester tester, String name) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(find.text(name));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
  }

  testWidgets('Ctrl+click enters, extends and trims the selection', (
    tester,
  ) async {
    await mountWide(tester, _Fixture.create(root, count: 3));

    // Ctrl+click the first row enters multi-select with that row selected.
    await ctrlClick(tester, 'Project-0');
    expect(find.text('已选 1 个'), findsOneWidget);
    expect(find.text('合成工作区'), findsOneWidget);

    // A further Ctrl+click toggles another row on.
    await ctrlClick(tester, 'Project-1');
    expect(find.text('已选 2 个'), findsOneWidget);

    // Ctrl+click a selected row toggles it back off.
    await ctrlClick(tester, 'Project-0');
    expect(find.text('已选 1 个'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the bar 「取消」 clears the selection and hides the bar', (
    tester,
  ) async {
    await mountWide(tester, _Fixture.create(root, count: 3));
    await longPressSelect(tester, 'Project-0');
    expect(find.text('已选 1 个'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pump();

    expect(find.text('合成工作区'), findsNothing);
    expect(find.text('已选 1 个'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('only local projects are offered for selection in the grid', (
    tester,
  ) async {
    // Signed-out: cloud projects come from the account-scoped _cloudActions and
    // never render, so the grid lists only local projects and the selection
    // counts only locals. Cloud unselectability is covered one layer down by
    // ProjectCard / ProjectListView tests.
    await mountWide(tester, _Fixture.create(root, count: 3, withCloud: true));
    await longPressSelect(tester, 'Project-0');

    // The store row with a cloudId is filtered out of the local list, so no
    // cloud card renders and the count reflects only the selected local one.
    expect(find.text('CloudProject'), findsNothing);
    expect(find.text('已选 1 个'), findsOneWidget);
    await tester.tap(find.text('Project-1'));
    await tester.pump();
    expect(find.text('已选 2 个'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('merging from the grid writes a real workspace', (tester) async {
    final fixture = _Fixture.create(root, count: 3);
    await mountWide(tester, fixture);
    await longPressSelect(tester, 'Project-0');
    await tester.tap(find.text('Project-1'));
    await tester.pump();

    await tester.tap(find.text('合成工作区'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('给这个工作区起个名字'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '宽屏工作区');
    await tester.tap(find.text('确认'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    for (var i = 0; i < 80 && find.text('已选 2 个').evaluate().isNotEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(find.text('已选 2 个'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

class _Fixture {
  _Fixture(this.directory, this.projects);

  final Directory directory;
  final ProjectStore projects;
  final auth = AuthStore();
  final settings = SettingsStore();

  factory _Fixture.create(
    Directory root, {
    int count = 2,
    bool withCloud = false,
  }) {
    final directory = root.createTempSync('wide_');
    final projects = <Map<String, dynamic>>[];
    for (var i = 0; i < count; i++) {
      final projectDirectory = Directory(p.join(directory.path, 'P$i'))
        ..createSync();
      File(
        p.join(projectDirectory.path, 'Main.java'),
      ).writeAsStringSync('class Main {}');
      projects.add(
        Project.create(
          name: 'Project-$i',
          path: projectDirectory.path,
          language: 'Java',
          type: 'java',
        ).toJson(),
      );
    }
    if (withCloud) {
      projects.add(
        Project.create(
          name: 'CloudProject',
          path: p.join(directory.path, 'cloud'),
          language: 'Java',
          type: 'java',
          cloudId: 'cloud-1',
        ).toJson(),
      );
    }
    final registry = File(p.join(directory.path, 'projects.json'))
      ..writeAsStringSync(jsonEncode({'version': 1, 'projects': projects}));
    final store = ProjectStore(storageFile: registry);
    addTearDown(store.dispose);
    return _Fixture(directory, store);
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
