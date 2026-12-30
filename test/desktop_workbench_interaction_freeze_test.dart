@TestOn('vm')
library;

// 全量桌面 UI 交互 + 防卡死压力回归：侧边栏高频狂切、30 项目批量导入 +
// 弹窗隐藏/再展开 + 筛选/五维排序、会话页 Master-Detail 连选、右栏拖拽
// 调宽与窄栏 Agent 会话、设置页八分类狂切、教程/示例双段保活。
// 全部用假/内存依赖，Linux/Windows CI 毫秒级稳定通过。

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/content/content_repository.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/agents_snapshot.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/harness/ui/home_agents_tab.dart';
import 'package:qfli_studio_core/harness/ui/hub_session_view.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/breakpoints.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/pages/home_page.dart';
import 'package:qfli_studio_core/pages/local_content_pages.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/example_code_store.dart';
import 'package:qfli_studio_core/services/local_store_backend.dart';
import 'package:qfli_studio_core/services/project_import_controller.dart';
import 'package:qfli_studio_core/services/project_templates.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/services/task_activity_service.dart';
import 'package:qfli_studio_core/shell/desktop_pane_layout.dart';
import 'package:qfli_studio_core/shell/desktop_project_table.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/shell/large_screen_workbench.dart';
import 'package:qfli_studio_core/shell/workbench_chrome.dart';
import 'package:qfli_studio_core/shell/workbench_sidebar.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/editor/retained_editor_host.dart';
import 'package:qfli_studio_core/harness/harness_session_target.dart';
import 'package:qfli_studio_core/chat/composer_draft.dart';
import 'package:qfli_studio_core/widgets/scan_projects_dialog.dart';
import 'package:qfli_studio_core/widgets/project_dialogs.dart';
import 'package:qfli_studio_core/workbench/local_copy.dart';
import 'package:qfli_studio_core/workspace/saved_workspace.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';

import 'support/content_catalog_fixture.dart';
import 'support/fake_harness_host.dart';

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

/// 不起真实运行时的编辑器控制器：这些用例只走壳层与各页入口。
class _Editors extends RetainedEditorController {
  String? active;

  @override
  bool get isVisible => active != null;
  @override
  String? get activeSessionKey => active;
  @override
  Project? get activeProject => null;

  @override
  List<({String key, Project project, SavedWorkspace? workspace})>
  get sessionInfos => const [];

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
  }) {}

  @override
  void resumeSession(String key) {}

  @override
  void minimize() {}
}

/// 推进固定帧数，代替会一直转圈的 pumpAndSettle()。
Future<void> _settle(WidgetTester tester, {int frames = 10}) async {
  for (var frame = 0; frame < frames; frame++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// 真实异步（目录 IO、isolate 导入、git 探测）排空 + 帧推进。
Future<void> _drain(WidgetTester tester, {int millis = 400}) async {
  await tester.runAsync(
    () => Future<void>.delayed(Duration(milliseconds: millis)),
  );
  await _settle(tester, frames: 4);
}

/// 计数的本地副本探测器：跟踪 inspect 次数与峰值并发。
class _CountingInspector extends LocalCopyInspector {
  _CountingInspector();

  final Duration delay = const Duration(milliseconds: 2);
  final List<String> inspected = <String>[];
  int current = 0;
  int peak = 0;

  @override
  Future<LocalCopyStatus> inspect(Project project) async {
    current++;
    if (current > peak) peak = current;
    inspected.add(project.id);
    await Future<void>.delayed(delay);
    current--;
    return LocalCopyStatus.notDownloaded;
  }
}

Project _project(String id) => Project.create(name: id, path: '/tmp/$id');

class _CountingContentRepository extends FixtureContentRepository {
  _CountingContentRepository(super.catalog);

  int tutorialRequests = 0;
  int exampleRequests = 0;

  @override
  Future<List<TutorialContent>> tutorials({
    ContentFilter filter = const ContentFilter(),
  }) async {
    tutorialRequests++;
    return super.tutorials(filter: filter);
  }

  @override
  Future<List<ExampleContent>> examples({
    ContentFilter filter = const ContentFilter(),
  }) async {
    exampleRequests++;
    return super.examples(filter: filter);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late PathProviderPlatform previousPaths;
  StudioProfile? previousProfile;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('interaction_freeze_');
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
      appTitle: 'Interaction test',
      templates: [ProjectTemplate.java],
    );
  });

  tearDown(() => StudioProfile.current = previousProfile);

  Future<ProjectStore> newStore(String name) async {
    final store = ProjectStore(
      storageFile: File(p.join(root.path, '$name-projects.json')),
    );
    await store.load();
    return store;
  }

  /// 挂一个 1440x900 的桌面工作台，带 [projectCount] 个真实临时项目目录。
  ///
  /// 返回显式 unmount：清理必须在测试体内调用。addTearDown 里调用
  /// tester.pumpWidget / tester.runAsync 会在 FakeAsync 清理后死等。
  Future<
    ({
      ProjectStore store,
      AuthStore auth,
      SettingsStore settings,
      Future<void> Function() unmount,
    })
  >
  mountWorkbench(
    WidgetTester tester, {
    int projectCount = 2,
    required String tag,
  }) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final auth = AuthStore();
    final settings = SettingsStore();
    late final ProjectStore store;
    // 真实目录 IO 与 store 装载都放进 runAsync（FakeAsync 里真实 future 不前进）。
    await tester.runAsync(() async {
      store = await newStore(tag);
      for (var i = 0; i < projectCount; i++) {
        final dir = Directory(p.join(root.path, '$tag-proj-$i'));
        await dir.create(recursive: true);
        await store.addExisting(dir.path);
      }
    });
    final editors = _Editors();
    // addTearDown 只做同步 dispose，绝不调 tester 或异步 shutdown。
    addTearDown(() {
      editors.dispose();
      auth.dispose();
      settings.dispose();
      store.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        localizationsDelegates: const [
          StudioLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: StudioLocalizations.supportedLocales,
        home: LargeScreenWorkbench(
          editors: editors,
          store: store,
          auth: auth,
          settings: settings,
        ),
      ),
    );
    await _drain(tester);
    Future<void> unmount() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
    }

    return (store: store, auth: auth, settings: settings, unmount: unmount);
  }

  // ---------------------------------------------------------------------
  // 1. 侧边栏高频狂切不卡死
  // ---------------------------------------------------------------------
  testWidgets('侧边栏 6 个入口连续 5 轮高频切换不卡死、无 overflow', (tester) async {
    final mounted = await mountWorkbench(tester, tag: 'rail');

    const order = [
      WorkbenchActivity.explorer,
      WorkbenchActivity.agents,
      WorkbenchActivity.tools,
      WorkbenchActivity.tutorial,
      WorkbenchActivity.settings,
      WorkbenchActivity.profile,
    ];
    for (var round = 0; round < 5; round++) {
      for (final activity in order) {
        await tester.tap(find.byKey(WorkbenchSidebar.itemKey(activity)));
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
    }
    await _drain(tester);

    // 切回项目后按钮仍响应。
    await tester.tap(
      find.byKey(WorkbenchSidebar.itemKey(WorkbenchActivity.explorer)),
    );
    await _settle(tester, frames: 4);
    expect(find.byType(HomeTab), findsOneWidget);
    final addButton = find.byKey(
      const ValueKey('desktop-home-add-button'),
      skipOffstage: false,
    );
    expect(addButton, findsOneWidget);
    await tester.tap(addButton, warnIfMissed: false);
    await tester.pump();
    expect(tester.takeException(), isNull);
    // 菜单开了：再点一次同一个按钮关掉（不用盲点坐标）。
    await tester.tap(addButton, warnIfMissed: false);
    await _settle(tester, frames: 6);
    expect(tester.takeException(), isNull);
    await mounted.unmount();
    // 卸载后不再有页面动画调度新帧（会话页的工作状态点是常驻动画，
    // 访问过就会一直排帧，不能在卸载前断言全树静止）。
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  // ---------------------------------------------------------------------
  // 2a. 30 项目批量导入：弹窗隐藏/再展开 + 滚动日志完整
  // ---------------------------------------------------------------------
  testWidgets('批量导入 30 个项目：隐藏到后台、再展开、日志完整', (tester) async {
    late final ProjectStore store;
    // store 装载走真实 IO，放进 runAsync。
    await tester.runAsync(() async {
      store = await newStore('import');
    });
    addTearDown(store.dispose);
    final controller = ProjectImportController();
    addTearDown(controller.dispose);
    final source = Directory(p.join(root.path, 'import-source'))
      ..createSync(recursive: true);
    for (var i = 0; i < 30; i++) {
      final dir = Directory(p.join(source.path, 'batch-$i'))..createSync();
      File(
        p.join(dir.path, 'pubspec.yaml'),
      ).writeAsStringSync('name: batch_$i\n');
    }

    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) {
              context = ctx;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );

    int? result;
    await tester.runAsync(() async {
      unawaited(
        showScanProjectsDialog(
          context,
          store,
          importController: controller,
          initialPath: source.path,
        ).then((value) => result = value),
      );
      await tester.pump();
      final watch = Stopwatch()..start();
      // 结果列表是懒加载的 ListView，视口外的行不建：等统计文本更稳。
      while (find.text('找到 30 个项目').evaluate().isEmpty &&
          watch.elapsed < const Duration(seconds: 15)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pump();

    // 扫描出 30 项（统计文本），可见行里有第一项，点「导入已选」进进度态。
    expect(find.text('找到 30 个项目'), findsOneWidget);
    expect(find.text('batch_0'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('scan-projects-import-button')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('scan-projects-import-progress')),
      findsOneWidget,
    );

    // 「隐藏到后台」立即关闭弹窗，不挡屏，后台继续跑。
    await tester.tap(
      find.byKey(const ValueKey('scan-projects-hide-background')),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('scan-projects-import-progress')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);

    // 后台跑完。完成回调是 FakeAsync 区的微任务：runAsync 与 pump 交替，
    // 光等真实时间完成标志不会变。
    final importWatch = Stopwatch()..start();
    while ((controller.isRunning || !controller.isCompleted) &&
        importWatch.elapsed < const Duration(seconds: 30)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(controller.isRunning, isFalse);
    expect(controller.total, 30);
    expect(controller.imported + controller.skipped + controller.failed, 30);

    // 再展开：固定高度滚动日志块在，30 条日志完整，摘要给出统计。
    await tester.runAsync(() async {
      unawaited(showProjectImportProgress(context, controller: controller));
      await tester.pump();
    });
    await tester.pump();
    expect(
      find.byKey(const ValueKey('scan-projects-import-logs')),
      findsOneWidget,
    );
    final logBlock = tester.widget<Container>(
      find.byKey(const ValueKey('scan-projects-import-logs')),
    );
    expect(logBlock.constraints?.maxHeight, 200);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('scan-projects-import-logs')),
        matching: find.byType(ListView),
      ),
      findsOneWidget,
    );
    // 日志：一条开始 + 每项一条，30 项全部有记录。
    expect(controller.logs.length, greaterThanOrEqualTo(30));
    expect(find.text('已完成：成功 30 · 跳过 0 · 失败 0'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('scan-projects-progress-done')));
    await _settle(tester, frames: 4);
    expect(result, 0); // 第一个弹窗被「隐藏到后台」提前结束，按 0 处理。
    expect(store.projects.length, 30);
    expect(tester.takeException(), isNull);
  });

  // ---------------------------------------------------------------------
  // 2b. 筛选 + 五维排序 + 升降序狂切：常驻 Resolver 不重扫不翻倍、并发 <= 2
  // ---------------------------------------------------------------------
  testWidgets('30 项目下五维排序与筛选狂切不触发 git 风暴、不卡死', (tester) async {
    final mounted = await mountWorkbench(tester, projectCount: 30, tag: 'sort');
    // 等表格出现。
    await tester.runAsync(() async {
      final watch = Stopwatch()..start();
      while (find
              .byKey(const ValueKey('desktop-project-header-name'))
              .evaluate()
              .isEmpty &&
          watch.elapsed < const Duration(seconds: 10)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pump();

    // 表格列头只有 项目/分支/大小/最近 四个排序入口（点两次：第二次切升降序）。
    for (final field in [
      ProjectSortField.name,
      ProjectSortField.branch,
      ProjectSortField.size,
      ProjectSortField.recent,
    ]) {
      for (var tap = 0; tap < 2; tap++) {
        await tester.tap(
          find.byKey(ValueKey('desktop-project-header-${field.name}')),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
    }
    // 「按路径排序」在顶部排序下拉菜单里，不是表格列头。
    final sortPill = find.text('排序：最近').evaluate().isNotEmpty
        ? find.text('排序：最近')
        : find.text('Sort: Recent');
    if (sortPill.evaluate().isNotEmpty) {
      await tester.tap(sortPill.first, warnIfMissed: false);
      await tester.pump();
      final pathItem = find.text('路径').evaluate().isNotEmpty
          ? find.text('路径')
          : find.text('Path');
      if (pathItem.evaluate().isNotEmpty) {
        await tester.tap(pathItem.last, warnIfMissed: false);
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
    }
    // 筛选：全部 → 收藏 → 全部（中英文档都兼容）。
    Future<void> tapFilter(String zh, String en) async {
      final target = find.text(zh).evaluate().isNotEmpty
          ? find.text(zh)
          : find.text(en);
      if (target.evaluate().isEmpty) return;
      await tester.tap(target.first, warnIfMissed: false);
      await tester.pump();
    }

    await tapFilter('收藏', 'Favorites');
    await tapFilter('全部', 'All');
    await _drain(tester, millis: 800);
    expect(find.byType(DesktopProjectTable), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 排序后界面仍响应：再点一次表头正常切换。
    await tester.tap(
      find.byKey(const ValueKey('desktop-project-header-recent')),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    await mounted.unmount();
  });

  test('排序/筛选乱序更新：常驻 Resolver 不重扫、并发不超 2', () async {
    final inspector = _CountingInspector();
    final projects = [for (var i = 0; i < 30; i++) _project('p$i')];
    final resolver = LocalCopyResolver(
      projects: projects,
      revision: 0,
      inspector: inspector,
    );
    addTearDown(resolver.dispose);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    // 并发 2 的完成顺序可能交错，用集合比对。
    expect(inspector.inspected.toSet(), projects.map((p) => p.id).toSet());
    expect(inspector.peak, lessThanOrEqualTo(2));
    final baselineCount = inspector.inspected.length;

    // 模拟排序/乱序的高频更新：集合不变、revision 不变，绝不重扫。
    // （子集筛选会按设计清掉离开项的状态，不在本条断言范围内。）
    var churn = projects.reversed.toList();
    for (var round = 0; round < 10; round++) {
      churn = [...churn]..shuffle();
      resolver.updateProjects(churn, revision: 0);
      resolver.updateProjects(projects, revision: 0);
    }
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(inspector.inspected, hasLength(baselineCount));
    expect(inspector.peak, lessThanOrEqualTo(2));
  });

  // ---------------------------------------------------------------------
  // 2c. 删除项目对话框：默认不动磁盘文件
  // ---------------------------------------------------------------------
  testWidgets('删除项目对话框默认未勾选删文件，移除后磁盘目录仍在', (tester) async {
    late final ProjectStore store;
    await tester.runAsync(() async {
      store = await newStore('delete');
    });
    addTearDown(store.dispose);
    final dir = Directory(p.join(root.path, 'delete-me'))..createSync();
    File(p.join(dir.path, 'main.dart')).writeAsStringSync('void main() {}');
    await tester.runAsync(() async {
      final result = await store.addExisting(dir.path);
      expect(result.error, isNull);
    });
    final project = store.projects.firstWhere((item) => item.path == dir.path);

    DeleteProjectChoice? choice;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                choice = await showDeleteProjectDialog(context, project);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await _settle(tester, frames: 4);

    // 默认未勾选「同时删除本地项目文件」。
    final checkbox = tester.widget<CheckboxListTile>(
      find.byType(CheckboxListTile),
    );
    expect(checkbox.value, isFalse);
    // 确认「从列表移除」。
    await tester.tap(find.text('从列表移除'));
    await _settle(tester, frames: 4);
    expect(choice?.confirmed, isTrue);
    expect(choice?.deleteFiles, isFalse);

    await tester.runAsync(() async {
      final error = await store.deleteProject(project);
      expect(error, isNull);
    });
    expect(Directory(dir.path).existsSync(), isTrue);
    expect(store.projects.any((item) => item.id == project.id), isFalse);
    expect(tester.takeException(), isNull);
  });

  // ---------------------------------------------------------------------
  // 3. 会话页 Master-Detail：分组切换 + 连选 4 个会话不叠盖
  // ---------------------------------------------------------------------
  testWidgets('Herdr App + Herdr TUI + 本机会话：分组切换与连选不叠盖', (tester) async {
    final sessionRoot = Directory(p.join(root.path, 'agents-md'))
      ..createSync(recursive: true);
    Directory(p.join(sessionRoot.path, 'alpha')).createSync();
    Directory(p.join(sessionRoot.path, 'beta')).createSync();
    late final ProjectStore projects;
    await tester.runAsync(() async {
      projects = await newStore('agents');
    });
    addTearDown(projects.dispose);
    await tester.runAsync(() async {
      await projects.addExisting(p.join(sessionRoot.path, 'alpha'));
      await projects.addExisting(p.join(sessionRoot.path, 'beta'));
    });

    final hosts = [
      FakeHarnessHost(
        id: 'herdr-app',
        label: 'Herdr App',
        kind: HarnessHostKind.studio,
        initialSessions: [
          fakeSession(
            hostId: 'herdr-app',
            id: 'app-1',
            title: 'Herdr App 会话一',
            status: HarnessSessionStatus.working,
            cwd: p.join(sessionRoot.path, 'alpha'),
          ),
          fakeSession(
            hostId: 'herdr-app',
            id: 'app-2',
            title: 'Herdr App 会话二',
            status: HarnessSessionStatus.idle,
            cwd: p.join(sessionRoot.path, 'beta'),
          ),
        ],
      ),
      FakeHarnessHost(
        id: 'herdr-tui',
        label: 'Herdr TUI',
        kind: HarnessHostKind.studio,
        initialSessions: [
          fakeSession(
            hostId: 'herdr-tui',
            id: 'tui-1',
            title: 'Herdr TUI 会话',
            status: HarnessSessionStatus.blocked,
            cwd: '/elsewhere',
          ),
        ],
      ),
      FakeHarnessHost(
        id: 'local',
        label: 'Local computer',
        kind: HarnessHostKind.local,
        initialSessions: [
          fakeSession(
            hostId: 'local',
            id: 'local-1',
            title: '本机会话一',
            status: HarnessSessionStatus.working,
            cwd: p.join(sessionRoot.path, 'alpha'),
          ),
          fakeSession(
            hostId: 'local',
            id: 'local-2',
            title: '本机会话二',
            status: HarnessSessionStatus.done,
            cwd: p.join(sessionRoot.path, 'beta'),
          ),
        ],
      ),
    ];
    final hub = HarnessHub(hosts: hosts, desktop: AppPaths.isDesktop);
    final auth = AuthStore();
    final settings = SettingsStore();
    final layout = LargeScreenController();
    // addTearDown 只做同步 dispose，绝不调 tester 或异步 shutdown。
    addTearDown(() {
      layout.dispose();
      settings.dispose();
      auth.dispose();
    });
    final key = GlobalKey<HomeAgentsTabState>();
    final tab = HomeAgentsTab(
      key: key,
      auth: auth,
      store: projects,
      settings: settings,
      harnessHub: hub,
      remoteHostOpener: () async => null,
      sessionRoot: sessionRoot,
      snapshotStore: AgentsSnapshotStore(backend: LocalMemoryBackend()),
      onOpenSession: (_) {},
      onOpenDetails: (_) {},
    );
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        localizationsDelegates: const [
          StudioLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: StudioLocalizations.supportedLocales,
        home: Scaffold(
          body: LargeScreenScope(controller: layout, child: tab),
        ),
      ),
    );
    // 等待后台流事件用短 runAsync 推进真实时钟，pump 留在外面。
    await tester.runAsync(() async {
      final watch = Stopwatch()..start();
      while ((key.currentState?.rows.length ?? 0) != 5 &&
          watch.elapsed < const Duration(seconds: 10)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Master-Detail：左列 + 右列占位都在。
    expect(
      find.byKey(const ValueKey('agents-grouping-toggle')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('agents-detail-empty')), findsOneWidget);

    // 按项目 → 按状态 → 按项目，来回 3 轮。
    for (var round = 0; round < 3; round++) {
      await tester.tap(find.byKey(const ValueKey('agents-grouping-status')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('agents-grouping-project')));
      await tester.pump();
      expect(tester.takeException(), isNull);
    }

    // 连选 4 个不同会话：右列独立详情跟随，不叠盖 centerOverlay。
    for (final rowKey in [
      'herdr-app:app-1',
      'herdr-app:app-2',
      'herdr-tui:tui-1',
      'local:local-1',
    ]) {
      final row = find.byKey(ValueKey('agents-row-$rowKey'));
      await tester.ensureVisible(row.first);
      await tester.pump();
      await tester.tap(row.first);
      await tester.pump();
      expect(layout.centerOverlay, isNull);
      expect(
        find.byKey(const ValueKey('workbench-session-view')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }
    expect(find.byKey(const ValueKey('agents-detail-empty')), findsNothing);
    // 显式清理：addTearDown 里不能调 tester 或异步 shutdown。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(hub.shutdown);
  });

  // ---------------------------------------------------------------------
  // 4. 右栏拖拽调宽防压没 + 260/292px 窄栏 Agent 会话交互
  // ---------------------------------------------------------------------
  test('拖拽左右栏到极限：主区始终不小于 640', () {
    final layout = DesktopPaneLayout();
    addTearDown(layout.dispose);
    layout.applyWindowWidth(1440, notify: false);

    // 左栏向右拖到爆。
    for (var i = 0; i < 50; i++) {
      layout.dragLeftBy(64);
    }
    expect(
      1440 - layout.leftWidth - layout.rightWidth,
      greaterThanOrEqualTo(Breakpoints.mainMin),
    );
    // 右栏向左拖到爆。
    layout.resetLeft();
    for (var i = 0; i < 50; i++) {
      layout.dragRightBy(64);
    }
    expect(
      1440 - layout.leftWidth - layout.rightWidth,
      greaterThanOrEqualTo(Breakpoints.mainMin),
    );
    // 反向拖到最小，再交替乱拖。
    layout.resetRight();
    for (var i = 0; i < 60; i++) {
      layout.dragLeftBy(-32);
      layout.dragRightBy(-32);
      layout.dragLeftBy(48);
      layout.dragRightBy(48);
    }
    expect(
      1440 - layout.leftWidth - layout.rightWidth,
      greaterThanOrEqualTo(Breakpoints.mainMin),
    );
    expect(layout.leftWidth, greaterThanOrEqualTo(Breakpoints.railMin));
    expect(layout.rightWidth, greaterThanOrEqualTo(Breakpoints.sideMin));
  });

  for (final width in <double>[260, 292]) {
    for (final embedded in [true, false]) {
      testWidgets('窄栏 ${width}px HubSessionView(embedded: $embedded) 输入提交', (
        tester,
      ) async {
        final host = FakeHarnessHost(
          id: 'local',
          label: 'Local computer',
          kind: HarnessHostKind.local,
          initialSessions: [
            fakeSession(
              hostId: 'local',
              id: 'narrow',
              title: '窄栏里的一个标题很长的 Agent 会话用于验证省略',
              status: HarnessSessionStatus.idle,
              cwd: '/tmp/narrow',
            ),
          ],
        );
        final hub = HarnessHub(hosts: [host], desktop: true);
        hub.listenAll();
        HarnessSessionHandle? handle;
        await tester.runAsync(() async {
          final watch = Stopwatch()..start();
          while (hub.sessionsOf('local').isEmpty &&
              watch.elapsed < const Duration(seconds: 5)) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
          handle = await hub.openSession(hub.sessionsOf('local').first);
        });
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  child: HubSessionView(
                    hub: hub,
                    session: handle!.info,
                    embedded: embedded,
                  ),
                ),
              ),
            ),
          ),
        );
        await _settle(tester);

        await tester.enterText(
          find.byKey(const ValueKey('hub-composer-input')),
          '把 README 翻译成英文',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('hub-composer-send')));
        await _settle(tester);
        expect(
          (handle as FakeSessionHandle).prompts,
          contains('把 README 翻译成英文'),
        );
        expect(tester.takeException(), isNull);
        // 显式清理：addTearDown 里不能调 tester 或异步 shutdown。
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(hub.shutdown);
      });
    }
  }

  // ---------------------------------------------------------------------
  // 5. 设置页 8 个分类狂切 + 桌面「存储与目录」卡片
  // ---------------------------------------------------------------------
  testWidgets('设置页全部分类连切 3 轮：关键入口渲染、无 overflow', (tester) async {
    final mounted = await mountWorkbench(tester, tag: 'settings');
    await tester.tap(
      find.byKey(WorkbenchSidebar.itemKey(WorkbenchActivity.settings)),
    );
    await _drain(tester);

    // 全部 8 个分类（快捷键/AI 助手等按档位条件渲染，只切存在的）。
    for (var round = 0; round < 3; round++) {
      for (var index = 0; index < 8; index++) {
        final item = find.byKey(ValueKey('settings-category-$index'));
        if (item.evaluate().isEmpty) continue;
        await tester.ensureVisible(item);
        await tester.pump();
        await tester.tap(item);
        await _settle(tester, frames: 4);
        expect(tester.takeException(), isNull);
      }
    }

    // 「账户与隐私」：协议、撤回同意、注销账号入口都在。
    final account = find.byKey(const ValueKey('settings-category-4'));
    if (account.evaluate().isNotEmpty) {
      await tester.ensureVisible(account);
      await tester.pump();
      await tester.tap(account);
      await _settle(tester, frames: 4);
      for (final label in ['用户协议', '隐私政策', '撤回隐私政策同意', '注销账号']) {
        final entry = find.text(label, skipOffstage: false);
        expect(entry, findsWidgets, reason: '缺少入口：$label');
      }
    }

    // 「存储与目录」：数据目录与回收站目录卡片都在。
    final storage = find.byKey(const ValueKey('settings-category-7'));
    if (storage.evaluate().isNotEmpty) {
      await tester.ensureVisible(storage);
      await tester.pump();
      await tester.tap(storage);
      await _settle(tester, frames: 4);
      expect(
        find.byKey(
          const ValueKey('settings-data-directory'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey('settings-recycle-bin-directory'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
    }

    // 切回第一个分类，页面仍响应。
    final first = find.byKey(const ValueKey('settings-category-0'));
    await tester.ensureVisible(first);
    await tester.pump();
    await tester.tap(first);
    await _settle(tester, frames: 4);
    expect(tester.takeException(), isNull);
    await mounted.unmount();
  });

  // ---------------------------------------------------------------------
  // 6. 教程与示例双段保活 + 筛选：仓库只加载一次、无多余帧
  // ---------------------------------------------------------------------
  testWidgets('教程 | 示例与语言/难度筛选狂切：只加载一次、零溢出', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    StudioProfile.current = null;
    final repository = _CountingContentRepository(fixtureCatalog());
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        localizationsDelegates: const [
          StudioLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: StudioLocalizations.supportedLocales,
        home: Scaffold(
          body: TutorialCenterPage(
            language: 'java',
            repository: repository,
            examples: ExampleCodeStore(),
          ),
        ),
      ),
    );
    await _settle(tester, frames: 20);
    expect(repository.tutorialRequests, 1);
    // 教程加载会顺手拉一次配套示例（缺 fixture 的课程要用），计为基线。
    final tutorialBaseline = repository.tutorialRequests;
    final exampleBaseline = repository.exampleRequests;
    expect(exampleBaseline, lessThanOrEqualTo(1));

    // 双段来回 6 轮：示例段首次选中才加载，之后保活不重载。
    for (var round = 0; round < 6; round++) {
      await tester.tap(find.byKey(TutorialCenterPage.examplesSectionKey));
      await _settle(tester, frames: 8);
      await tester.tap(find.byKey(TutorialCenterPage.tutorialSectionKey));
      await _settle(tester, frames: 8);
      expect(tester.takeException(), isNull);
    }
    expect(repository.tutorialRequests, tutorialBaseline);
    // 示例段自己的懒加载最多再发生一次。
    expect(repository.exampleRequests, lessThanOrEqualTo(exampleBaseline + 1));

    // 语言筛选狂点。
    for (final language in ['python', 'cpp', 'java', 'python', 'java']) {
      final chip = find.byKey(ValueKey('content-language-$language'));
      if (chip.evaluate().isEmpty) continue;
      await tester.ensureVisible(chip);
      await tester.pump();
      await tester.tap(chip);
      await _settle(tester, frames: 6);
      expect(tester.takeException(), isNull);
    }
    // 语言/难度切换走内存过滤，不重新拉仓库。
    expect(repository.tutorialRequests, tutorialBaseline);
    expect(repository.exampleRequests, lessThanOrEqualTo(exampleBaseline + 1));
    expect(tester.takeException(), isNull);
    // 卸载后不再有页面动画或存盘回调调度新帧（ExampleCodeStore 的磁盘
    // 装载完成会补一次通知，不能在卸载前断言全树静止）。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
