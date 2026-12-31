import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/community/models.dart';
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

/// The phone Home is split into 「项目 / 工作区」 segments (screens.md §1).
/// Picking 「项目」 keeps the old filter strip; picking 「工作区」 mounts the
/// saved-workspaces page. The overflow menu exposes select / refresh / the
/// tab-reorder hint on top of the existing create/clone/import/add/remove
/// actions, without dropping any of them.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late PathProviderPlatform originalPaths;
  StudioProfile? originalProfile;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('qfli_home_segment_');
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

  testWidgets('the segment switcher swaps projects and workspaces', (
    tester,
  ) async {
    final fixture = await _mount(tester, root, loggedIn: true);

    // 默认停在项目段：筛选子条在，工作区页没挂。
    expect(find.byKey(const ValueKey('home-segment-switcher')), findsOneWidget);
    expect(find.byType(HomeScopeBar), findsOneWidget);

    // 切到工作区：筛选子条隐藏，工作区页挂载（分段驱动 _projectTabs 到
    // workspace scope）。点分段按钮里的「工作区」，不是子条里的同名页签。
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('home-segment-switcher')),
        matching: find.text('工作区'),
      ),
    );
    await _settle(tester);
    expect(find.byType(HomeScopeBar), findsNothing);
    expect(tester.takeException(), isNull);

    // 切回项目：筛选子条回来。分段按钮里「项目」段的 label 就是「项目」
    // （分段按钮只有「项目 / 工作区」两段，不是筛选子条里的「全部项目」）。
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('home-segment-switcher')),
        matching: find.text('项目'),
      ),
    );
    await _settle(tester);
    expect(find.byType(HomeScopeBar), findsOneWidget);
    expect(tester.takeException(), isNull);
    fixture.dispose();
  });

  testWidgets('the menu keeps create actions and adds select/refresh/reorder', (
    tester,
  ) async {
    final fixture = await _mount(tester, root, loggedIn: true);
    await tester.tap(find.byKey(const ValueKey('home-actions-menu')));
    await _settle(tester);

    // 旧的创建/导入动作一项不丢。
    expect(find.text('新建项目'), findsOneWidget);
    expect(find.text('导入项目（.qsz）'), findsOneWidget);
    expect(find.text('克隆 Git 仓库'), findsOneWidget);
    expect(find.text('移除失效项目'), findsOneWidget);
    // 新增：选择 / 刷新 / 排序页签。
    expect(find.text('选择'), findsOneWidget);
    expect(find.text('刷新'), findsOneWidget);
    expect(find.text('排序页签'), findsOneWidget);
    expect(tester.takeException(), isNull);
    fixture.dispose();
  });

  testWidgets('the menu 「选择」 enters multi-select on the project list', (
    tester,
  ) async {
    final fixture = await _mount(tester, root, loggedIn: true);
    // 确保停在项目段。
    expect(find.byType(HomeScopeBar), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('home-actions-menu')));
    await _settle(tester);
    await tester.tap(find.text('选择'));
    await _settle(tester);

    // ProjectListView 的多选条：「已选 N 个 / 合成工作区 / 取消」。
    expect(
      find.byKey(const ValueKey('project-selection-count')),
      findsOneWidget,
    );
    expect(find.text('合成工作区'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    expect(tester.takeException(), isNull);
    fixture.dispose();
  });

  testWidgets('the reorder hint item shows a guidance snackbar', (
    tester,
  ) async {
    final fixture = await _mount(tester, root, loggedIn: true);
    await tester.tap(find.byKey(const ValueKey('home-actions-menu')));
    await _settle(tester);
    await tester.tap(find.text('排序页签'));
    await _settle(tester);

    expect(find.text('长按上面的筛选页签，拖动即可排序。'), findsOneWidget);
    expect(tester.takeException(), isNull);
    fixture.dispose();
  });

  testWidgets('the segment choice persists to the tab order store', (
    tester,
  ) async {
    final backend = LocalMemoryBackend();
    final fixture = await _mount(
      tester,
      root,
      loggedIn: true,
      backend: backend,
    );

    // 切到工作区：写 workspaceSelected = true。
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('home-segment-switcher')),
        matching: find.text('工作区'),
      ),
    );
    await _settle(tester);
    expect(backend.payload, contains('"workspaceSelected":true'));

    // 切回项目：写回 false。
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('home-segment-switcher')),
        matching: find.text('项目'),
      ),
    );
    await _settle(tester);
    expect(backend.payload, contains('"workspaceSelected":false'));
    expect(tester.takeException(), isNull);
    fixture.dispose();
  });

  testWidgets('a saved workspace segment is restored on the next mount', (
    tester,
  ) async {
    // 预置存盘：上次停在工作区段。
    final backend = LocalMemoryBackend(
      '{"version":1,"order":[],"workspaceSelected":true}',
    );
    final fixture = await _mount(
      tester,
      root,
      loggedIn: true,
      backend: backend,
    );

    // 恢复后停在工作区段：筛选子条不挂。
    expect(find.byKey(const ValueKey('home-segment-switcher')), findsOneWidget);
    expect(find.byType(HomeScopeBar), findsNothing);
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
  LocalMemoryBackend? backend,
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
        'token-segment',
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
        tabOrderStore: HomeTabOrderStore(
          backend: backend ?? LocalMemoryBackend(),
        ),
      ),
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
    final directory = root.createTempSync('segment_');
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
