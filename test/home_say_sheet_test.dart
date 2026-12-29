import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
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

import 'support/fake_harness_host.dart';

/// The home FAB is 「说件事」: it opens the real agent launch sheet, never a
/// fake composer. The sheet lists real projects and the providers the hub
/// actually reports; confirming launches a real session through
/// `HarnessHub.launch` and routes to the editor's Agents pane.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late PathProviderPlatform originalPaths;
  StudioProfile? originalProfile;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('qfli_home_say_');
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

  testWidgets('the FAB reads 说件事, not 新建项目', (tester) async {
    final fixture = await _mount(tester, root);
    // FAB 有稳定 key，避免与弹层里的同名标题撞文本。
    expect(find.byKey(const ValueKey('home-say-fab')), findsOneWidget);
    expect(find.text('说件事'), findsOneWidget);
    // 新建项目没有消失：它挪进了右上角菜单。
    expect(find.text('新建项目'), findsNothing);
    fixture.dispose();
  });

  testWidgets('the overflow menu still creates a project', (tester) async {
    final fixture = await _mount(tester, root);
    await tester.tap(find.byKey(const ValueKey('home-actions-menu')));
    await _settle(tester);
    final createItem = find.text('新建项目');
    expect(createItem, findsOneWidget);
    await tester.tap(createItem);
    await _settle(tester);
    // 菜单里的新建沿用原来那个 scope 感知的本地项目对话框（R1）。
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('项目类型'), findsOneWidget);
    expect(tester.takeException(), isNull);
    fixture.dispose();
  });

  testWidgets('说件事 lists the real providers and launches through the hub', (
    tester,
  ) async {
    final host = FakeHarnessHost(
      id: 'studio',
      label: '内置 AI',
      kind: HarnessHostKind.studio,
      providerList: const [
        HarnessProviderInfo(id: 'pi', label: 'Pi', available: true),
        HarnessProviderInfo(id: 'codex', label: 'Codex', available: false),
      ],
    );
    final hub = HarnessHub(hosts: [host], desktop: false);
    addTearDown(hub.shutdown);
    final fixture = await _mount(tester, root, harnessHub: hub);

    await tester.tap(find.byKey(const ValueKey('home-say-fab')));
    await _settle(tester);

    // 真实项目在选择里；没有假数据。
    expect(find.text('Alpha'), findsWidgets);
    // 谁来做列的是 hub 真实报上来的 provider；不可用的禁用而不是消失。
    expect(find.text('Pi'), findsOneWidget);
    expect(find.text('Codex'), findsOneWidget);
    expect(find.text('未安装'), findsOneWidget);

    // 选可用的 Pi 并发起：走 HarnessHub.launch，cwd 是项目根。
    await tester.tap(find.text('Pi'));
    await _settle(tester);
    await tester.tap(find.text('开始'));
    await _settle(tester);

    expect(host.sessions, hasLength(1));
    final launched = host.sessions.single;
    expect(launched.providerId, 'pi');
    expect(launched.cwd, fixture.projectPath);
    expect(tester.takeException(), isNull);
    fixture.dispose();
  });

  testWidgets(
    '说件事 without an available project explains instead of launching',
    (tester) async {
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
      final fixture = await _mount(tester, root, harnessHub: hub, empty: true);

      await tester.tap(find.byKey(const ValueKey('home-say-fab')));
      await _settle(tester);

      // 没有项目可干活时不发起会话，给一句说明和一个能点的下一步。
      expect(find.text('Pi'), findsNothing);
      expect(host.sessions, isEmpty);
      expect(tester.takeException(), isNull);
      fixture.dispose();
    },
  );
}

class _Fixture {
  _Fixture(
    this.directory,
    this.projects,
    this.auth,
    this.settings,
    this.projectPath,
  );

  final Directory directory;
  final ProjectStore projects;
  final AuthStore auth;
  final SettingsStore settings;
  final String projectPath;

  bool _disposed = false;

  /// Disposing the stores twice trips ChangeNotifier's debug assert, so the
  /// test body's explicit dispose and the tear-down share this guarded path.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    projects.dispose();
    auth.dispose();
    settings.dispose();
  }
}

Future<_Fixture> _mount(
  WidgetTester tester,
  Directory root, {
  HarnessHub? harnessHub,
  bool empty = false,
}) async {
  tester.view.physicalSize = const Size(700, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final directory = root.createTempSync('say_');
  String projectPath = '';
  final projects = <Map<String, dynamic>>[];
  if (!empty) {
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
    projectPath = projectDirectory.path;
    projects.add(project.toJson());
  }
  final registry = File(p.join(directory.path, 'projects.json'))
    ..writeAsStringSync(jsonEncode({'version': 1, 'projects': projects}));
  final store = ProjectStore(storageFile: registry);
  final auth = AuthStore();
  final settings = SettingsStore();
  final fixture = _Fixture(directory, store, auth, settings, projectPath);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });
  await tester.runAsync(store.load);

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
        store: store,
        auth: auth,
        settings: settings,
        harnessHub: harnessHub,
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
