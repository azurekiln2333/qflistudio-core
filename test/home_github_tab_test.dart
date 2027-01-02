import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/github/github_auth_controller.dart';
import 'package:qfli_studio_core/github/github_models.dart';
import 'package:qfli_studio_core/github/github_scope.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/pages/git/github_repository_list.dart';
import 'package:qfli_studio_core/pages/git/github_repository_picker.dart';
import 'package:qfli_studio_core/pages/home_page.dart';
import 'package:qfli_studio_core/pages/home_project_tabs.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/local_store_backend.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/widgets/collapsed_search_field.dart';
import 'package:qfli_studio_core/widgets/home_scope_bar.dart';

// Cloud CI only. The real HomeTab owns pagination, ordering and retention.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late PathProviderPlatform oldPaths;
  StudioProfile? oldProfile;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('qfli_home_github_');
    oldPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root.path);
    await AppPaths.storageDirectory();
    await AppPaths.projectsRoot(create: true);
  });
  setUp(() {
    oldProfile = StudioProfile.current;
    StudioProfile.current = const StudioProfile(
      id: 'studio',
      appTitle: 'Studio',
      templates: [],
      offlineOnly: false,
    );
  });
  tearDown(() => StudioProfile.current = oldProfile);
  tearDownAll(() {
    PathProviderPlatform.instance = oldPaths;
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  testWidgets('connection inserts an inline tab using the existing pager', (
    tester,
  ) async {
    final fixture = _Fixture(root);
    await _mount(tester, fixture);
    expect(_tab('github'), findsNothing);
    expect(
      find.byType(GitHubRepositoryList, skipOffstage: false),
      findsNothing,
    );
    fixture.github.connect();
    await _settle(tester);
    expect(_tab('github'), findsOneWidget);
    expect(find.byType(HomeScopeBar), findsOneWidget);
    expect(find.byType(TabBarView), findsOneWidget);
    expect(
      find.byType(GitHubRepositoryList, skipOffstage: false),
      findsNothing,
    );
    final controller = tester
        .widget<HomeScopeBar>(find.byType(HomeScopeBar))
        .controller;
    expect(
      tester.widget<TabBarView>(find.byType(TabBarView)).controller,
      same(controller),
    );

    await _select(tester, 'github');
    expect(find.text('octocat/hello-world').hitTestable(), findsOneWidget);
    expect(find.text('octocat/dart-tools').hitTestable(), findsOneWidget);
    expect(find.byType(GitHubRepositoryPicker), findsNothing);
    expect(find.byKey(const ValueKey('github-search')), findsNothing);
    expect(
      find.descendant(
        of: find.byType(GitHubRepositoryList),
        matching: find.byType(TextField),
      ),
      findsNothing,
    );

    // Open the shared top header search bar while on the GitHub tab.
    await tester.tap(find.byType(CollapsedSearchButton));
    await _settle(tester);
    final topSearch = find.byKey(const ValueKey('home-project-search-field'));
    expect(topSearch, findsOneWidget);
    expect(find.byKey(const ValueKey('home-search-github')), findsOneWidget);

    // Typing filters the GitHub repositories instead of local projects.
    await tester.enterText(topSearch, 'dart');
    await _settle(tester);
    expect(find.text('octocat/dart-tools').hitTestable(), findsOneWidget);
    expect(find.text('octocat/hello-world'), findsNothing);
    expect(find.text('Local'), findsNothing);

    // Clearing via the in-field clear button restores all GitHub repositories.
    final clearButton = find.descendant(
      of: topSearch,
      matching: find.byIcon(Icons.clear),
    );
    await tester.tap(clearButton);
    await _settle(tester);
    expect(find.text('octocat/hello-world').hitTestable(), findsOneWidget);
    expect(find.text('octocat/dart-tools').hitTestable(), findsOneWidget);

    // Closing search via the top close button clears query and returns to tab.
    await tester.enterText(topSearch, 'hello');
    await _settle(tester);
    expect(find.text('octocat/hello-world').hitTestable(), findsOneWidget);
    expect(find.text('octocat/dart-tools'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('home-search-close')));
    await _settle(tester);
    expect(topSearch, findsNothing);
    expect(find.text('octocat/hello-world').hitTestable(), findsOneWidget);
    expect(find.text('octocat/dart-tools').hitTestable(), findsOneWidget);

    await _select(tester, 'history');
    await _select(tester, 'github');
    expect(find.text('octocat/hello-world').hitTestable(), findsOneWidget);
    expect(
      tester.widget<HomeScopeBar>(find.byType(HomeScopeBar)).controller,
      same(controller),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'disconnect preserves local projects and the saved tab position',
    (tester) async {
      final fixture = _Fixture(root)..github.connect();
      final saved = [
        'favorite',
        'github',
        'history',
        'all',
        'workspace',
        'cloud',
        'agents',
      ];
      // The workspace scope is no longer a tab: it stays in the saved order but
      // does not render in the filter bar.
      final rendered = saved.where((value) => value != 'workspace').toList();
      final backend = LocalMemoryBackend(
        jsonEncode({'version': 1, 'order': saved}),
      );
      await _mount(tester, fixture, backend: backend);
      expect(_order(tester), rendered);
      await _select(tester, 'github');
      fixture.github.disconnectForTest();
      await _settle(tester);
      expect(
        _order(tester),
        rendered.where((value) => value != 'github').toList(),
      );
      final controller = tester
          .widget<HomeScopeBar>(find.byType(HomeScopeBar))
          .controller;
      expect(_order(tester)[controller.index], 'history');
      expect(fixture.projects.projects.single.id, fixture.project.id);
      expect(Directory(fixture.project.path).existsSync(), isTrue);
      fixture.github.connect();
      await _settle(tester);
      expect(_order(tester), rendered);
      expect(fixture.projects.projects.single.id, fixture.project.id);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'embedded Projects shows GitHub without Agents or a connection menu',
    (tester) async {
      final fixture = _Fixture(root)..github.connect();
      await _mount(tester, fixture, embedded: true);
      expect(_tab('agents'), findsNothing);
      expect(_tab('github'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
      await _select(tester, 'github');
      expect(find.text('octocat/hello-world').hitTestable(), findsOneWidget);
      expect(find.byKey(const ValueKey('github-connect')), findsNothing);
      await tester.tap(find.byIcon(Icons.more_vert).first);
      await _settle(tester);
      expect(find.text('连接 GitHub'), findsNothing);
      expect(find.text('Connect GitHub'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'tapping Clone does not jump to Profile page and shows clone status without 更多详情',
    (tester) async {
      final fixture = _Fixture(root)..github.connect();
      var profileOpens = 0;

      await _mount(tester, fixture, onOpenProfile: () => profileOpens++);
      fixture.projects.remove(fixture.project);
      await _select(tester, 'github');

      expect(find.text('octocat/hello-world').hitTestable(), findsOneWidget);
      expect(find.text('更多详情'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('github-clone-status-7')),
          matching: find.text('未克隆'),
        ),
        findsOneWidget,
      );

      // Tapping Clone when credential is missing shows feedback instead of
      // jumping to the Profile ("我的") page.
      await tester.tap(find.byKey(const ValueKey('github-open-7')));
      for (var i = 0; i < 8 && find.byType(SnackBar).evaluate().isEmpty; i++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
      }
      await _settle(tester);

      expect(profileOpens, 0);
      expect(find.text('octocat/hello-world').hitTestable(), findsOneWidget);
      expect(find.text('GitHub 登录已过期，请重新连接。'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

Finder _tab(String scope) => find.byKey(ValueKey('home-scope-tab-$scope'));

List<String> _order(WidgetTester tester) => [
  for (final tab in tester.widgetList<Tab>(
    find.descendant(of: find.byType(HomeScopeBar), matching: find.byType(Tab)),
  ))
    ((tab.key! as ValueKey<String>).value).replaceFirst('home-scope-tab-', ''),
];

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

Future<void> _select(WidgetTester tester, String scope) async {
  await tester.ensureVisible(_tab(scope));
  await _settle(tester);
  await tester.tap(_tab(scope));
  await _settle(tester);
}

Future<void> _mount(
  WidgetTester tester,
  _Fixture fixture, {
  LocalStoreBackend? backend,
  bool embedded = false,
  VoidCallback? onOpenProfile,
}) async {
  tester.view.physicalSize = Size(embedded ? 300 : 900, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.runAsync(fixture.projects.load);
  await tester.pumpWidget(
    GitHubScope(
      controller: fixture.github,
      child: MaterialApp(
        locale: const Locale('zh', 'CN'),
        supportedLocales: StudioLocalizations.supportedLocales,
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
          embedded: embedded,
          showAgentsScope: !embedded,
          onOpenProfile: onOpenProfile,
          agentsTabBuilder: (_) => const Text('Agent fixture'),
          tabOrderStore: HomeTabOrderStore(
            backend: backend ?? LocalMemoryBackend(),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
}

class _Fixture {
  _Fixture(Directory root) {
    final directory = root.createTempSync('case_');
    final folder = Directory(p.join(directory.path, 'Local'))..createSync();
    project = Project.create(name: 'Local', path: folder.path);
    final registry = File(p.join(directory.path, 'projects.json'))
      ..writeAsStringSync(
        jsonEncode({
          'version': 1,
          'projects': [project.toJson()],
        }),
      );
    projects = ProjectStore(storageFile: registry);
    addTearDown(() {
      github.dispose();
      auth.dispose();
      settings.dispose();
      projects.dispose();
    });
  }
  final github = _GitHub();
  final auth = AuthStore();
  final settings = SettingsStore();
  late final Project project;
  late final ProjectStore projects;
}

class _GitHub extends GitHubAuthController {
  bool connected = false;
  @override
  GitHubAuthStatus get status =>
      connected ? GitHubAuthStatus.authenticated : GitHubAuthStatus.signedOut;
  @override
  bool get hasConnection => connected;
  @override
  GitHubAccount? get account =>
      connected ? const GitHubAccount(id: 1, login: 'octocat') : null;
  @override
  List<GitHubRepository> get repositories => connected
      ? const [
          GitHubRepository(
            id: 7,
            name: 'hello-world',
            fullName: 'octocat/hello-world',
            ownerLogin: 'octocat',
            isPrivate: false,
            htmlUrl: 'https://github.com/octocat/hello-world',
            cloneUrl: 'https://github.com/octocat/hello-world.git',
          ),
          GitHubRepository(
            id: 8,
            name: 'dart-tools',
            fullName: 'octocat/dart-tools',
            ownerLogin: 'octocat',
            isPrivate: false,
            htmlUrl: 'https://github.com/octocat/dart-tools',
            cloneUrl: 'https://github.com/octocat/dart-tools.git',
            description: 'Workspace tooling',
          ),
        ]
      : const [];
  void connect() {
    connected = true;
    notifyListeners();
  }

  void disconnectForTest() {
    connected = false;
    notifyListeners();
  }
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getTemporaryPath() async => p.join(root, 'tmp');
}
