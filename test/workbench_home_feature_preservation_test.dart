// 新工作台首页正式接线后的旧入口保留测试。对照 qflistudio-next 任务
// 12-26-workbench-ui 的 screens.md「现有功能去哪了」与
// feature-preservation-audit.md 第一节，逐项钉住正式 UI 上的旧行为。
//
// 本文件只测「真点真走」：用当前分工树的真实 HomeTab（含「项目 / 工作区」
// 分段、筛选子条、下拉刷新、长按多选、RetainedEditorScope 编辑器路由）、
// 真实 SavedWorkspacesTab + WorkspaceStore（root 覆盖）、真实
// ProjectStore/AuthStore（临时目录落盘）、FakeHarnessHost 与
// LocalMemoryBackend，断言旧入口还在、显示条件还在、点了真的调到
// 对应 store / controller / 路由。
//
// 已由其它测试钉住、这里不重复的情形：
// - 页签默认顺序、拖动排序与持久化：home_project_tabs_widget_test.dart。
// - 语言筛选芯片的组件形状与选中回调：project_filter_chips_test.dart。
// - 多选值对象 ProjectSelection 的进入/切换/取消/云端排除：
//   project_list_selection_test.dart、project_list_view_test.dart。
// - 工作区卡五点菜单逐项动作：workspace_card_test.dart、
//   main_saved_workspaces_tab_test.dart。
// - 八个 ProjectCardAction 的忙时禁用与云缓存/清理文案：
//   project_card_cloud_actions_test.dart。
// - 编辑器路由本身（openEditorPage 落在 Agents 面板、保活宿主）：
//   retained_editor_* 系列。这里只钉「首页 → 编辑器」的接线契约。
//
// 已知缺口（不假装覆盖）：
// - 「管理员可见」在 HomeTab 的 project scopes、筛选子条和 AppBar 菜单上
//   没有 isAdmin 条件（已核实：home_page.dart 无 isAdmin 引用，它只出现在
//   个人资料页的每日任务/兑换等处）。管理员登录不改变任何 Home 入口，
//   这条用「与未登录一致」断言表达，而不是断言某个 admin 专属入口。
// - 「添加现有项目」菜单项只在桌面平台出现（AppPaths.isDesktop），测试
//   进程按 Linux 桌面判定，本文件在桌面条件下断言它在。

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/community/models.dart';
import 'package:qfli_studio_core/config/api_config.dart';
import 'package:qfli_studio_core/editor/retained_editor_host.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/models/cloud_project.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/pages/home_page.dart';
import 'package:qfli_studio_core/pages/home_project_tabs.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/local_store_backend.dart';
import 'package:qfli_studio_core/services/project_templates.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/services/task_activity_service.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/widgets/project_card.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';

import 'support/fake_harness_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late PathProviderPlatform originalPaths;
  StudioProfile? originalProfile;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('qfli_home_preserve_');
    originalPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TemporaryPaths(root.path);
    await AppPaths.storageDirectory();
    await AppPaths.projectsRoot(create: true);
    await TaskActivityService.instance.initialize();
  });

  setUp(() {
    originalProfile = StudioProfile.current;
    StudioProfile.current = StudioProfile(
      id: 'studio',
      appTitle: 'QFLIStudioN',
      templates: const [ProjectTemplate.java],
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

  group('项目页签与分段', () {
    testWidgets('默认显示历史/工作区/全部/收藏/云端/Agents，GitHub 未连不出现', (
      tester,
    ) async {
      final fixture = await _mount(tester, root, withProjects: true);
      expect(_tabTexts(tester), [
        '历史项目',
        '工作区',
        '全部项目',
        '收藏项目',
        '云端项目',
        'Agents',
      ]);
      expect(_tabTexts(tester), isNot(contains('GitHub')));
      fixture.dispose();
    });

    testWidgets('「项目 / 工作区」分段切换在工作区挂 SavedWorkspacesTab', (
      tester,
    ) async {
      final fixture = await _mount(tester, root, withProjects: true);
      final switcher = find.byKey(const ValueKey('home-segment-switcher'));
      expect(switcher, findsOneWidget);

      // 切到工作区段：子筛选条消失，挂真实 SavedWorkspacesTab。
      await tester.tap(find.text('工作区'));
      await _settle(tester);
      expect(find.text('把几个一起改的项目放成一个工作区'), findsOneWidget);
      expect(find.byType(TabBar), findsNothing);

      // 切回项目段：子筛选条回来。
      await tester.tap(find.text('全部项目'));
      await _settle(tester);
      expect(find.byType(TabBar), findsOneWidget);
      fixture.dispose();
    });
  });

  group('筛选', () {
    testWidgets('全部项目页签点语言芯片真过滤项目列表', (tester) async {
      final fixture = await _mount(tester, root, withProjects: true);
      await _openTab(tester, '全部项目');
      await _drainIo(tester);
      // 两个项目都在。
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Beta'), findsOneWidget);

      // 点 Python 芯片：只剩 Beta（Java 的 Alpha 被过滤掉）。
      await tester.tap(find.text('Python'));
      await _settle(tester);
      expect(find.text('Alpha'), findsNothing);
      expect(find.text('Beta'), findsOneWidget);

      // 再点一次清掉：两个都回来。
      await tester.tap(find.text('Python'));
      await _settle(tester);
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Beta'), findsOneWidget);
      fixture.dispose();
    });

    testWidgets('收藏页签只列收藏的项目', (tester) async {
      final fixture = await _mount(tester, root, withProjects: true);
      final alpha = fixture.projects.projects.firstWhere(
        (project) => project.name == 'Alpha',
      );
      await tester.runAsync(() => fixture.projects.setFavorite(alpha, true));
      await _openTab(tester, '收藏项目');
      await _drainIo(tester);
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Beta'), findsNothing);
      fixture.dispose();
    });
  });

  group('刷新 / 多选 / 排序（保留入口）', () {
    testWidgets('下拉刷新真的触发 ProjectStore.refresh', (tester) async {
      final fixture = await _mount(tester, root, withProjects: true);
      await _openTab(tester, '全部项目');
      await _drainIo(tester);
      var notified = 0;
      void listener() => notified++;
      fixture.projects.addListener(listener);
      addTearDown(() => fixture.projects.removeListener(listener));

      final indicator = find.byType(RefreshIndicator).first;
      await tester.fling(indicator, const Offset(0, 400), 1000);
      await _settle(tester);
      await _drainIo(tester);
      // refresh 走 store._reload + notifyListeners，listener 至少收到一次。
      expect(notified, greaterThan(0));
      fixture.dispose();
    });

    testWidgets('长按项目行进入多选，出现「已选 N 个 / 合成工作区」条', (
      tester,
    ) async {
      final fixture = await _mount(tester, root, withProjects: true);
      await _openTab(tester, '全部项目');
      await _drainIo(tester);
      // 未进多选时没有选择条。
      expect(find.byKey(const ValueKey('project-selection-count')), findsNothing);

      // 长按 Alpha 行进入多选并选中它。
      await tester.longPress(find.text('Alpha'));
      await _settle(tester);
      expect(
        find.byKey(const ValueKey('project-selection-count')),
        findsOneWidget,
      );
      expect(find.text('已选 1 个'), findsOneWidget);
      expect(find.text('合成工作区'), findsOneWidget);

      // 再点 Beta 一起勾上，变成两个。
      await tester.tap(find.text('Beta'));
      await _settle(tester);
      expect(find.text('已选 2 个'), findsOneWidget);

      // 取消退出多选：选择条消失，项目一个不删。
      await tester.tap(find.text('取消'));
      await _settle(tester);
      expect(
        find.byKey(const ValueKey('project-selection-count')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      expect(fixture.projects.projects, hasLength(2));
      fixture.dispose();
    });
  });

  group('工作区入口', () {
    testWidgets('空态「选项目」勾选并起名后真的写入 WorkspaceStore', (
      tester,
    ) async {
      final fixture = await _mount(tester, root, withProjects: true);
      final workspaceStore = fixture.workspaceStore;
      // 切到工作区段，空态给「选项目」入口。
      await tester.tap(find.text('工作区'));
      await _settle(tester);
      await _drainIo(tester);
      expect(find.text('选项目'), findsOneWidget);

      await tester.tap(find.text('选项目'));
      await _settle(tester);
      // 真实合成工作区弹层：列出本地项目、要起名、勾选后点「合成工作区」。
      expect(find.text('合成工作区'), findsWidgets);
      await tester.tap(
        find.byKey(ValueKey('workspace-picker-${fixture.alphaPath}')),
      );
      await _settle(tester);
      await tester.enterText(find.byType(TextField).first, '周末两件套');
      await _settle(tester);
      await tester.tap(find.text('合成工作区').last);
      await _settle(tester);
      await _drainIo(tester);

      // 工作区记录已写入真实 WorkspaceStore（root 覆盖，不碰全局单例）。
      expect(workspaceStore.workspaces, isNotEmpty);
      expect(workspaceStore.workspaces.single.name, '周末两件套');
      expect(
        workspaceStore.workspaces.single.members.any(
          (member) => member.path.contains('Alpha'),
        ),
        isTrue,
      );
      fixture.dispose();
    });
  });

  group('离线 / 云端可见性', () {
    testWidgets('未登录云端页签不列项目', (tester) async {
      final fixture = await _mount(tester, root, withProjects: true);
      await _openTab(tester, '云端项目');
      await _drainIo(tester);
      expect(find.text('Alpha'), findsNothing);
      expect(find.text('Beta'), findsNothing);
      fixture.dispose();
    });

    testWidgets('登录后云项目行列出缓存/清理/分享，不列本地导出与资源管理器', (
      tester,
    ) async {
      final fixture = await _mount(tester, root);
      await _signIn(fixture, tester);
      await tester.runAsync(() async {
        final result = await fixture.projects.addCloudProject(
          name: 'CloudAlpha',
          cloudId: 'proj_cloud_alpha',
          cachePath: p.join(fixture.directory.path, 'cloud_alpha'),
          scope: CloudProjectScope(
            origin: ApiConfig.origin,
            accountId: fixture.auth.user!.id,
          ),
        );
        expect(result.error, isNull);
      });
      await _settle(tester);
      await _openTab(tester, '云端项目');
      await _drainIo(tester);
      expect(find.text('CloudAlpha'), findsOneWidget);

      await tester.tap(find.byType(PopupMenuButton<ProjectCardAction>));
      await _settle(tester);
      expect(find.text('缓存项目'), findsOneWidget);
      expect(find.text('清理缓存'), findsOneWidget);
      expect(find.text('导出并分享 ZIP'), findsOneWidget);
      expect(find.text('压缩导出项目'), findsNothing);
      expect(find.text('在资源管理器中显示'), findsNothing);
      fixture.dispose();
    });

    testWidgets('断网产品（offlineOnly）不显示云端项目页签与克隆菜单项', (
      tester,
    ) async {
      StudioProfile.current = StudioProfile(
        id: 'java',
        appTitle: 'QFLIJVMX',
        templates: const [ProjectTemplate.java],
        isOffline: true,
        productKey: StudioProductCatalog.jvmxKey,
      );
      final fixture = await _mount(tester, root, withProjects: true);
      expect(_tabTexts(tester), isNot(contains('云端项目')));
      await tester.tap(find.byIcon(Icons.more_vert));
      await _settle(tester);
      expect(find.text('克隆 Git 仓库'), findsNothing);
      expect(find.text('新建项目'), findsOneWidget);
      expect(find.text('导入项目（.qsz）'), findsOneWidget);
      await tester.tapAt(const Offset(8, 8));
      await _settle(tester);
      fixture.dispose();
    });
  });

  group('管理员可见性', () {
    testWidgets('管理员登录不改变 Home 入口（无 admin 专属页签或菜单）', (
      tester,
    ) async {
      final fixture = await _mount(tester, root, withProjects: true);
      await tester.runAsync(
        () => fixture.auth.signIn(
          'token-admin',
          const CommunityUser(
            id: 'admin_user',
            username: 'admin',
            nickname: 'Admin',
            bio: '',
            avatarColor: '#2196F3',
            points: 0,
            checkinStreak: 0,
            provider: 'local',
            isAdmin: true,
          ),
        ),
      );
      await _settle(tester);
      // 与未登录一致的页签集合：没有任何 admin 专属入口出现在 Home。
      expect(_tabTexts(tester), [
        '历史项目',
        '工作区',
        '全部项目',
        '收藏项目',
        '云端项目',
        'Agents',
      ]);
      await tester.tap(find.byIcon(Icons.more_vert));
      await _settle(tester);
      expect(find.text('新建项目'), findsOneWidget);
      expect(find.text('添加现有项目'), findsOneWidget);
      await tester.tapAt(const Offset(8, 8));
      await _settle(tester);
      fixture.dispose();
    });
  });

  group('项目行菜单与打开分发', () {
    testWidgets('本地项目菜单列出收藏/打开/导出/分享/删除', (tester) async {
      final fixture = await _mount(tester, root, withProjects: true);
      await _openAllProjects(fixture, tester);
      await tester.tap(find.byType(PopupMenuButton<ProjectCardAction>).first);
      await _settle(tester);
      expect(find.text('收藏'), findsOneWidget);
      expect(find.text('打开项目'), findsOneWidget);
      expect(find.text('压缩导出项目'), findsOneWidget);
      expect(find.text('导出并分享 ZIP'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      expect(find.text('缓存项目'), findsNothing);
      fixture.dispose();
    });

    testWidgets('点「收藏」真的改 ProjectStore 收藏位', (tester) async {
      final fixture = await _mount(tester, root, withProjects: true);
      await _openAllProjects(fixture, tester);
      final alpha = fixture.projects.projects.firstWhere(
        (project) => project.name == 'Alpha',
      );
      expect(alpha.favorite, isFalse);

      await tester.tap(find.byType(PopupMenuButton<ProjectCardAction>).first);
      await _settle(tester);
      await tester.tap(find.text('收藏'));
      await _settle(tester);
      expect(alpha.favorite, isTrue);
      fixture.dispose();
    });
  });

  group('编辑器导航', () {
    testWidgets('点项目卡片真的调 RetainedEditorController.open', (
      tester,
    ) async {
      final fixture = await _mount(tester, root, withProjects: true);
      await _openAllProjects(fixture, tester);
      expect(fixture.editorController.sessionInfos, isEmpty);

      await tester.tap(find.text('Alpha'));
      await _settle(tester);
      // 首页 → 编辑器走真实 RetainedEditorScope：controller 记录了一个
      // 该项目的会话，编辑器路由本身由 retained_editor_* 覆盖。
      expect(fixture.editorController.sessionInfos, isNotEmpty);
      expect(
        fixture.editorController.sessionInfos.any(
          (session) => session.project.name == 'Alpha',
        ),
        isTrue,
      );
      fixture.dispose();
    });

    testWidgets('Agents 会话行 cwd 命中已注册项目走编辑器路由，不弹说明框', (
      tester,
    ) async {
      final fixture = await _mount(tester, root, withProjects: true);
      final alphaPath = fixture.projects.projects
          .firstWhere((project) => project.name == 'Alpha')
          .path;
      final host = FakeHarnessHost(
        id: 'studio',
        label: '内置 AI',
        kind: HarnessHostKind.studio,
        initialSessions: [
          HarnessSessionInfo(
            id: 's-1',
            hostId: 'studio',
            providerId: 'pi',
            title: '修构建',
            status: HarnessSessionStatus.idle,
            cwd: alphaPath,
            capabilities: const {HarnessCapability.transcript},
          ),
        ],
      );
      final hub = HarnessHub(hosts: [host], desktop: false, ownsHosts: false);
      addTearDown(hub.shutdown);
      // 重挂一个带 hub 的 fixture，共享同一个 controller。
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
      final fixture2 = await _mount(
        tester,
        root,
        withProjects: true,
        harnessHub: hub,
        editorController: fixture.editorController,
      );
      await _openTab(tester, 'Agents');
      await _drainIo(tester);
      expect(find.text('修构建'), findsOneWidget);

      await tester.tap(find.text('修构建'));
      await _drainIo(tester);
      await _settle(tester);
      // cwd 命中已注册项目：openAgentSession 走编辑器路由，不弹
      // 「先打开一个项目」，RetainedEditorController 记录该会话目标。
      expect(find.text('先打开一个项目'), findsNothing);
      expect(tester.takeException(), isNull);
      expect(fixture2.editorController.sessionInfos, isNotEmpty);
      expect(
        fixture2.editorController.sessionInfos.any(
          (session) => session.project.name == 'Alpha',
        ),
        isTrue,
      );
      fixture2.dispose();
    });
  });
}

Future<void> _signIn(_Fixture fixture, WidgetTester tester) {
  return tester.runAsync(
    () => fixture.auth.signIn(
      'token-preserve',
      const CommunityUser(
        id: 'user_preserve',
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
}

Future<void> _openAllProjects(_Fixture fixture, WidgetTester tester) async {
  await _openTab(tester, '全部项目');
  await _drainIo(tester);
  expect(find.text('Alpha'), findsOneWidget);
}

Future<void> _openTab(WidgetTester tester, String label) async {
  final tab = find.descendant(
    of: find.byType(TabBar),
    matching: find.text(label),
  );
  await tester.ensureVisible(tab);
  await tester.tap(tab);
  await _settle(tester);
}

List<String> _tabTexts(WidgetTester tester) {
  final labels = find.descendant(
    of: find.byType(TabBar),
    matching: find.byType(Text),
  );
  final entries = [
    for (final element in labels.evaluate())
      (
        (element.renderObject! as RenderBox).localToGlobal(Offset.zero).dx,
        (element.widget as Text).data ?? '',
      ),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final entry in entries) entry.$2];
}

Future<void> _drainIo(WidgetTester tester) async {
  for (var attempt = 0; attempt < 8; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

class _Fixture {
  _Fixture(
    this.directory,
    this.projects,
    this.auth,
    this.settings,
    this.workspaceStore,
    this.editorController,
  );

  final Directory directory;
  final ProjectStore projects;
  final AuthStore auth;
  final SettingsStore settings;
  final WorkspaceStore workspaceStore;
  final RetainedEditorController editorController;

  /// Alpha 项目的真实目录（withProjects 为 true 时存在）。
  String get alphaPath => p.join(directory.path, 'Alpha');

  void dispose() {
    projects.dispose();
    auth.dispose();
    settings.dispose();
    workspaceStore.dispose();
    // editorController 归调用方保留，便于跨 fixture 断言；由 addTearDown 释放。
  }
}

Future<_Fixture> _mount(
  WidgetTester tester,
  Directory root, {
  bool withProjects = false,
  HarnessHub? harnessHub,
  RetainedEditorController? editorController,
}) async {
  tester.view.physicalSize = const Size(700, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final directory = root.createTempSync('preserve_');
  final projects = <Map<String, dynamic>>[];
  if (withProjects) {
    for (final spec in [('Alpha', 'Java', 'java'), ('Beta', 'Python', 'py')]) {
      final dir = Directory(p.join(directory.path, spec.$1))..createSync();
      File(p.join(dir.path, 'Main.${spec.$3}')).writeAsStringSync('');
      projects.add(
        Project.create(
          name: spec.$1,
          path: dir.path,
          language: spec.$2,
          type: spec.$2.toLowerCase(),
        ).toJson(),
      );
    }
  }
  final registry = File(p.join(directory.path, 'projects.json'))
    ..writeAsStringSync(jsonEncode({'version': 1, 'projects': projects}));
  final store = ProjectStore(storageFile: registry);
  final auth = AuthStore(storageFile: File(p.join(directory.path, 'auth.json')));
  final settings = SettingsStore();
  final workspaceStore = WorkspaceStore(
    root: Directory(p.join(directory.path, 'workspaces')),
  );
  final controller = editorController ?? RetainedEditorController();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
    auth.dispose();
    settings.dispose();
    workspaceStore.dispose();
    controller.dispose();
  });
  await tester.runAsync(() async {
    await auth.load();
    await store.load();
  });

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
      home: RetainedEditorScope(
        controller: controller,
        child: HomeTab(
          store: store,
          auth: auth,
          settings: settings,
          harnessHub: harnessHub,
          tabOrderStore: HomeTabOrderStore(backend: LocalMemoryBackend()),
        ),
      ),
    ),
  );
  await _settle(tester);
  return _Fixture(directory, store, auth, settings, workspaceStore, controller);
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
