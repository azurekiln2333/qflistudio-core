import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/community/models.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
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
import 'package:qfli_studio_core/widgets/home_scope_bar.dart';

import 'support/fake_harness_host.dart';

/// The home FAB is now 「说件事」; project creation moved into the overflow
/// menu (R1 keeps its scope-aware dialog there). The FAB opens the real agent
/// launch sheet, so these tests inject a fake-backed hub.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late PathProviderPlatform originalPaths;
  StudioProfile? originalProfile;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('qfli_home_fab_');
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

  // 项目范围从项目子条选；「工作区」是一个分段，从分段开关进（项目子条
  // 不再重复 workspace）。每个范围都验：FAB 开「说件事」，菜单本地新建。
  for (final MapEntry(key: scope, value: fromSegment) in {
    '按语言': false,
    '全部': false,
    '收藏': false,
    '工作区': true,
  }.entries) {
    testWidgets('on $scope the FAB opens 说件事, the menu creates locally', (
      tester,
    ) async {
      final fixture = await _mount(tester, root, loggedIn: true);
      await _selectScope(tester, scope, fromSegment: fromSegment);

      // FAB 是「说件事」：打开真实发起层，不再是新建对话框。
      await tester.tap(find.byKey(const ValueKey('home-say-fab')));
      await _settle(tester);
      expect(find.text('谁来做'), findsOneWidget);
      expect(find.text('新建项目'), findsNothing);
      // 关掉发起层。
      await tester.binding.handlePopRoute();
      await _settle(tester);

      // 新建挪进了菜单，沿用原来那个 scope 感知的本地项目对话框。
      await tester.tap(find.byKey(const ValueKey('home-actions-menu')));
      await _settle(tester);
      await tester.tap(find.text('新建项目'));
      await _settle(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('新建项目'),
        ),
        findsOneWidget,
      );
      expect(find.text('项目类型'), findsOneWidget);
      expect(find.text('新建云端项目'), findsNothing);
      expect(tester.takeException(), isNull);
      fixture.dispose();
    });
  }

  testWidgets('on the cloud scope the menu creates a cloud project', (
    tester,
  ) async {
    final fixture = await _mount(tester, root, loggedIn: true);
    await _selectScope(tester, '云项目');
    await tester.tap(find.byKey(const ValueKey('home-actions-menu')));
    await _settle(tester);
    await tester.tap(find.text('新建项目'));
    await _settle(tester);

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('新建云端项目'), findsOneWidget);
    expect(find.text('项目类型'), findsOneWidget);
    expect(tester.takeException(), isNull);
    fixture.dispose();
  });

  testWidgets('the cloud scope menu asks for a session instead of creating', (
    tester,
  ) async {
    // A cloud scope with no session is possible: the scope is decided by the
    // product, not by whether someone has signed in yet.
    final fixture = await _mount(tester, root);
    await _selectScope(tester, '云项目');
    await tester.tap(find.byKey(const ValueKey('home-actions-menu')));
    await _settle(tester);
    await tester.tap(find.text('新建项目'));
    await _settle(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('请先在「我的」页登录，再新建云端项目'), findsOneWidget);
    expect(tester.takeException(), isNull);
    fixture.dispose();
  });
}

/// 选一个范围：项目范围点项目子条里对应的页签；「工作区」是分段，点
/// 分段开关里的「工作区」段，不假设项目子条里还有 workspace 页签。
Future<void> _selectScope(
  WidgetTester tester,
  String label, {
  bool fromSegment = false,
}) async {
  if (fromSegment) {
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('home-segment-switcher')),
        matching: find.text(label),
      ),
    );
  } else {
    await tester.tap(
      find.descendant(
        of: find.byType(HomeScopeBar),
        matching: find.text(label),
      ),
    );
  }
  await _settle(tester);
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
  // FAB 是「说件事」：注入假 hub，发起层列真实 provider，不碰真主机。
  final host = FakeHarnessHost(
    id: 'studio',
    label: '内置 AI',
    kind: HarnessHostKind.studio,
    providerList: const [
      HarnessProviderInfo(id: 'pi', label: 'Pi', available: true),
    ],
  );
  final hub = HarnessHub(hosts: [host], desktop: false);
  addTearDown(hub.shutdown);
  if (loggedIn) {
    await tester.runAsync(
      () => fixture.auth.signIn(
        'token-fab',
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
        harnessHub: hub,
        tabOrderStore: HomeTabOrderStore(backend: LocalMemoryBackend()),
      ),
    ),
  );
  await _settle(tester);
  return fixture;
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

class _Fixture {
  _Fixture(this.directory, this.projects, this.auth, this.settings);

  final Directory directory;
  final ProjectStore projects;
  final AuthStore auth;
  final SettingsStore settings;

  factory _Fixture.create(Directory root) {
    final directory = root.createTempSync('fab_');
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
