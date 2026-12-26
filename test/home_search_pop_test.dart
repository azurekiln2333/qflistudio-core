import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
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

/// The system back gesture closes an open search before it leaves the page.
///
/// Contract: the first back while search is open (with or without a query)
/// closes search, clears the input and keeps the page; the page's ordinary
/// back behaviour is unchanged once search is closed, so a second back pops.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late PathProviderPlatform originalPaths;
  StudioProfile? originalProfile;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('qfli_home_search_pop_');
    originalPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TemporaryPaths(root.path);
    await AppPaths.storageDirectory();
    await AppPaths.projectsRoot(create: true);
  });

  setUp(() {
    originalProfile = StudioProfile.current;
    StudioProfile.current = const StudioProfile(
      id: 'java',
      appTitle: 'QFLIJVMX',
      productKey: StudioProductCatalog.jvmxKey,
      templates: [ProjectTemplate.java],
      isOffline: true,
      showHomeTabs: false,
    );
  });

  tearDown(() {
    StudioProfile.current = originalProfile;
  });

  tearDownAll(() {
    PathProviderPlatform.instance = originalPaths;
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  final searchField = find.byKey(const ValueKey('home-project-search-field'));

  testWidgets('back on an open empty search closes it and keeps the page', (
    tester,
  ) async {
    await _mount(tester, root);
    await tester.tap(find.byIcon(Icons.search));
    await _settle(tester);
    expect(searchField, findsOneWidget);

    await tester.binding.handlePopRoute();
    await _settle(tester);

    expect(searchField, findsNothing);
    expect(find.text('QFLIJVMX'), findsOneWidget);
    expect(find.byType(HomeTab), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('back on a typed search clears the query and keeps the page', (
    tester,
  ) async {
    await _mount(tester, root);
    await tester.tap(find.byIcon(Icons.search));
    await _settle(tester);
    await tester.enterText(searchField, 'zzz-no-match');
    await _settle(tester);
    expect(find.text('Alpha'), findsNothing);

    await tester.binding.handlePopRoute();
    await _settle(tester);

    // Search is gone, the unfiltered list is back and the page never popped.
    expect(searchField, findsNothing);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.byType(HomeTab), findsOneWidget);

    // Reopening starts empty: the cleared query was not retained.
    await tester.tap(find.byIcon(Icons.search));
    await _settle(tester);
    expect(searchField, findsOneWidget);
    final editable = tester.widget<EditableText>(
      find.descendant(of: searchField, matching: find.byType(EditableText)),
    );
    expect(editable.controller.text, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a second back after closing search pops the page', (
    tester,
  ) async {
    await _mount(tester, root);
    await tester.tap(find.byIcon(Icons.search));
    await _settle(tester);

    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.byType(HomeTab), findsOneWidget);

    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.byType(HomeTab), findsNothing);
    expect(find.byKey(const ValueKey('search-pop-under')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('back with search closed pops the page immediately', (
    tester,
  ) async {
    await _mount(tester, root);
    expect(searchField, findsNothing);

    await tester.binding.handlePopRoute();
    await _settle(tester);

    expect(find.byType(HomeTab), findsNothing);
    expect(find.byKey(const ValueKey('search-pop-under')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Close-button path: the same _closeSearch the back gesture now calls, but
  // reached through the AppBar's arrow so both entries stay covered.

  testWidgets('close button on an empty search closes it and restores the title', (
    tester,
  ) async {
    await _mount(tester, root);
    await tester.tap(find.byIcon(Icons.search));
    await _settle(tester);
    expect(searchField, findsOneWidget);

    // The empty field offers no clear (×) button, only the close arrow.
    expect(find.byIcon(Icons.close), findsNothing);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await _settle(tester);

    expect(searchField, findsNothing);
    expect(find.text('QFLIJVMX'), findsOneWidget);
    expect(find.byType(HomeTab), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('close button on a typed search clears the filter and keeps the page', (
    tester,
  ) async {
    await _mount(tester, root);
    await tester.tap(find.byIcon(Icons.search));
    await _settle(tester);
    await tester.enterText(searchField, 'zzz-no-match');
    await _settle(tester);
    expect(find.text('Alpha'), findsNothing);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await _settle(tester);

    expect(searchField, findsNothing);
    // The filter went with the search: the unfiltered list is back on screen.
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.byType(HomeTab), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reopening after a close starts empty and focused', (
    tester,
  ) async {
    await _mount(tester, root);
    await tester.tap(find.byIcon(Icons.search));
    await _settle(tester);
    await tester.enterText(searchField, 'alpha');
    await _settle(tester);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await _settle(tester);

    await tester.tap(find.byIcon(Icons.search));
    await _settle(tester);

    final editable = tester.widget<EditableText>(
      find.descendant(of: searchField, matching: find.byType(EditableText)),
    );
    // The cleared query is not retained across a close…
    expect(editable.controller.text, isEmpty);
    // …and reopening keeps the collapsed-search contract: autofocus requests
    // the keyboard, so the field is focused right away.
    expect(editable.widget.autofocus, isTrue);
    expect(editable.focusNode.hasFocus, isTrue);
    // The full list is back under the reopened, still-empty search.
    expect(find.text('Alpha'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _mount(WidgetTester tester, Directory root) async {
  tester.view.physicalSize = const Size(600, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final directory = root.createTempSync('pop_');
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
  final projects = ProjectStore(storageFile: registry);
  final auth = AuthStore();
  final settings = SettingsStore();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    projects.dispose();
    auth.dispose();
    settings.dispose();
  });
  await tester.runAsync(projects.load);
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
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              key: const ValueKey('search-pop-under'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => HomeTab(
                    store: projects,
                    auth: auth,
                    settings: settings,
                    tabOrderStore: HomeTabOrderStore(
                      backend: LocalMemoryBackend(),
                    ),
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  await tester.tap(find.byKey(const ValueKey('search-pop-under')));
  await _settle(tester);
  expect(find.byType(HomeTab), findsOneWidget);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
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
