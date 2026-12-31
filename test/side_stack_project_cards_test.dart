// 项目态右栏卡片：分支 / Git、远端与同步、项目文件（用户 2026-12-30 右栏
// 卡片体系）。
//
// - 项目态（activeProject != null）右栏只放这三张卡，不放 Agents；
// - 「分支 / Git」显示当前分支、未提交变更数、ahead/behind（共享的
//   LocalCopyStatus，测试注入内存版检查器）；
// - 「远端与同步」每个 remote 一行（URL 脱敏只留 host/路径、领先/落后或
//   未跟踪）+ 本地拷贝/云同步状态行；切项目取消旧查询、折叠不刷新、结果
//   按项目 id 缓存；
// - 「项目文件」复用文件树行样式，点文件调 onOpenProjectFile；
// - LargeScreenController 的 t1 接口最小实现：openProjectFile 调已绑定回调。

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/models/cloud_project.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/shell/side_project_cards.dart';
import 'package:qfli_studio_core/shell/side_stack.dart';
import 'package:qfli_studio_core/shell/side_stack_section_card.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';
import 'package:qfli_studio_core/workbench/cloud_sync_snapshot.dart';
import 'package:qfli_studio_core/workbench/local_copy.dart';
import 'package:qfli_studio_core/workbench/remote_sync_status.dart';

import 'support/fake_harness_host.dart';

/// 内存版检查器：按项目 id 返回预置状态（对齐 home_project_filters_test
/// 的 _FakeInspector 模式，不在 widget 测试里跑真实 git / 目录探测）。
class _FakeCopyInspector implements LocalCopyInspector {
  _FakeCopyInspector(this.statuses);

  final Map<String, LocalCopyStatus> statuses;

  @override
  Future<LocalCopyStatus> inspect(Project project) async =>
      statuses[project.id] ?? LocalCopyStatus.notDownloaded;

  @override
  Future<Map<String, LocalCopyStatus>> inspectAll(
    Iterable<Project> projects, {
    int concurrency = 4,
    bool Function()? isCancelled,
  }) async => {
    for (final project in projects)
      project.id: statuses[project.id] ?? LocalCopyStatus.notDownloaded,
  };

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 按项目路径查表的假检查器：云项目已下载时右栏用同路径的本地项目替身
/// 去读 git，id 会换，只能按路径对上。
class _PathCopyInspector implements LocalCopyInspector {
  _PathCopyInspector(this.statusesByPath);

  final Map<String, LocalCopyStatus> statusesByPath;

  @override
  Future<LocalCopyStatus> inspect(Project project) async =>
      statusesByPath[project.path] ?? LocalCopyStatus.notDownloaded;

  @override
  Future<Map<String, LocalCopyStatus>> inspectAll(
    Iterable<Project> projects, {
    int concurrency = 4,
    bool Function()? isCancelled,
  }) async => {
    for (final project in projects)
      project.id: statusesByPath[project.path] ?? LocalCopyStatus.notDownloaded,
  };

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _host(Widget child, {Size size = const Size(1400, 800)}) => MaterialApp(
  localizationsDelegates: const [
    StudioLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: StudioLocalizations.supportedLocales,
  theme: WorkbenchTheme.from(
    ThemeData(useMaterial3: true),
    formFactor: AppFormFactor.desktop,
  ),
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(size: size),
      child: SizedBox(width: size.width, height: size.height, child: child),
    ),
  ),
);

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('side_cards_'));
  tearDown(() => root.deleteSync(recursive: true));

  /// 没有远端的 stub 查询器：不让测试去跑真实 git。
  RemoteSyncInspector stubRemotes() => RemoteSyncInspector(
    runner: (_, _) async => (code: 128, out: '', err: 'not a repository'),
  );

  Project projectWithFiles({bool gitMarker = true}) {
    final dir = Directory(p.join(root.path, 'app'))..createSync();
    File(p.join(dir.path, 'pubspec.yaml')).writeAsStringSync('name: app');
    Directory(p.join(dir.path, 'lib')).createSync();
    File(
      p.join(dir.path, 'lib', 'main.dart'),
    ).writeAsStringSync('void main() {}');
    if (gitMarker) Directory(p.join(dir.path, '.git')).createSync();
    return Project.create(name: 'app', path: dir.path);
  }

  HarnessHub hubWithSession() {
    final host = FakeHarnessHost(
      id: 'local',
      label: 'This PC',
      kind: HarnessHostKind.local,
      initialSessions: [
        fakeSession(
          hostId: 'local',
          id: 's1',
          title: 'Fix the build',
          status: HarnessSessionStatus.working,
        ),
      ],
    );
    final hub = HarnessHub(hosts: [host], desktop: true);
    hub.listenAll();
    addTearDown(hub.dispose);
    return hub;
  }

  group('SideStack project mode', () {
    testWidgets('shows project cards only, no Agents cards', (tester) async {
      final hub = hubWithSession();
      final project = projectWithFiles();
      await tester.pumpWidget(
        _host(
          SideStack(
            visible: true,
            onToggle: () {},
            hub: hub,
            project: project,
            gitInspector: _FakeCopyInspector({
              project.id: const LocalCopyStatus(phase: LocalCopyPhase.complete),
            }),
            remotesInspector: stubRemotes(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Branch / Git'), findsOneWidget);
      expect(find.text('Remotes & sync'), findsOneWidget);
      expect(find.text('Project files'), findsOneWidget);
      // 项目态不放 Agents（不和会话页重复）：没有进度卡、没有「在哪跑」。
      expect(find.text('Fix the build'), findsNothing);
      expect(find.text('Where it runs'), findsNothing);
      expect(find.text('No active task'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('file tree lists project files and tap opens the file', (
      tester,
    ) async {
      final project = projectWithFiles();
      final opened = <String>[];
      await tester.pumpWidget(
        _host(
          SideStack(
            visible: true,
            onToggle: () {},
            project: project,
            onOpenProjectFile: opened.add,
            gitInspector: _FakeCopyInspector({
              project.id: const LocalCopyStatus(phase: LocalCopyPhase.complete),
            }),
            remotesInspector: stubRemotes(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      // 文件树读目录是真实 IO：runAsync 里真等事件循环落地，再回 fake
      // async 布局。
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
      // 根目录展开：pubspec.yaml 与 lib 都在。
      expect(find.text('pubspec.yaml'), findsOneWidget);
      expect(find.text('lib'), findsOneWidget);
      // 展开 lib 看到 main.dart。
      await tester.tap(find.text('lib'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
      expect(find.text('main.dart'), findsOneWidget);
      // 点文件：路径回调给外层（接到 controller.openProjectFile）。
      await tester.tap(find.text('main.dart'));
      await tester.pump();
      expect(opened, [p.join(project.path, 'lib', 'main.dart')]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('git card shows branch, uncommitted count and ahead/behind', (
      tester,
    ) async {
      final project = projectWithFiles();
      await tester.pumpWidget(
        _host(
          SideStack(
            visible: true,
            onToggle: () {},
            project: project,
            gitInspector: _FakeCopyInspector({
              project.id: const LocalCopyStatus(
                phase: LocalCopyPhase.complete,
                isRepository: true,
                branch: 'main',
                uncommitted: 2,
                unpushed: 2,
                behind: 3,
              ),
            }),
            remotesInspector: stubRemotes(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // 状态探测（.git 目录判断）是真实 IO：runAsync 里真等事件循环。
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
      expect(find.text('main'), findsOneWidget);
      expect(find.text('2 uncommitted changes'), findsOneWidget);
      expect(find.text('ahead 2, behind 3'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('git card says so when the folder is not a repository', (
      tester,
    ) async {
      final project = projectWithFiles(gitMarker: false);
      await tester.pumpWidget(
        _host(
          SideStack(
            visible: true,
            onToggle: () {},
            project: project,
            gitInspector: _FakeCopyInspector({
              project.id: const LocalCopyStatus(phase: LocalCopyPhase.complete),
            }),
            remotesInspector: stubRemotes(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Not a Git repository'), findsOneWidget);
      // 文件树读目录是真实 IO：runAsync 里真等事件循环落地。
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
      // 不是仓库时文件卡照常。
      expect(find.text('pubspec.yaml'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'cloud project without a local copy shows a note, no loading gap',
      (tester) async {
        final project = Project.create(
          name: 'cloud-app',
          path: p.join(root.path, 'not-on-this-pc'),
          cloudId: 'c1',
          cloudOrigin: 'https://x.test',
          cloudAccountId: 'u1',
        );
        await tester.pumpWidget(
          _host(
            SideStack(
              visible: true,
              onToggle: () {},
              project: project,
              // 目录不在本机时 inspectCloudLocalCopy 不会调到检查器；给
              // 空表只是满足接口。
              gitInspector: _FakeCopyInspector({}),
              remotesInspector: stubRemotes(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        // 云项目的本地目录探测是真实 IO：runAsync 里真等事件循环落地。
        await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump();
        expect(
          find.text('Cloud project. Download it to this PC to see the branch.'),
          findsOneWidget,
        );
        expect(find.text('Not a Git repository'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('downloaded cloud project still reads local git', (
      tester,
    ) async {
      final dir = Directory(p.join(root.path, 'cloud-app'))..createSync();
      final project = Project.create(
        name: 'cloud-app',
        path: dir.path,
        cloudId: 'c1',
        cloudOrigin: 'https://x.test',
        cloudAccountId: 'u1',
      );
      await tester.pumpWidget(
        _host(
          SideStack(
            visible: true,
            onToggle: () {},
            project: project,
            // 检查器收到的是同路径的本地项目替身（id 不同），按路径查表。
            gitInspector: _PathCopyInspector({
              dir.path: const LocalCopyStatus(
                phase: LocalCopyPhase.complete,
                isRepository: true,
                branch: 'main',
                uncommitted: 1,
              ),
            }),
            remotesInspector: stubRemotes(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // 云项目已下载：本地目录探测是真实 IO，runAsync 里真等事件循环。
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
      expect(find.text('main'), findsOneWidget);
      expect(find.text('1 uncommitted change'), findsOneWidget);
      expect(
        find.text('Cloud project. Download it to this PC to see the branch.'),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('project mode also works in an unbounded host', (tester) async {
      final project = projectWithFiles();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            StudioLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: StudioLocalizations.supportedLocales,
          theme: WorkbenchTheme.from(
            ThemeData(useMaterial3: true),
            formFactor: AppFormFactor.desktop,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: SideStack(
                visible: true,
                onToggle: () {},
                project: project,
                gitInspector: _FakeCopyInspector({
                  project.id: const LocalCopyStatus(
                    phase: LocalCopyPhase.complete,
                  ),
                }),
                remotesInspector: stubRemotes(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      expect(find.text('Branch / Git'), findsOneWidget);
      expect(find.text('Project files'), findsOneWidget);
    });
  });

  group('SideStack remotes & sync card', () {
    _FakeCopyInspector mainBranchStatus(Project project) => _FakeCopyInspector({
      project.id: const LocalCopyStatus(
        phase: LocalCopyPhase.complete,
        isRepository: true,
        branch: 'main',
      ),
    });

    RemoteGitRunner scriptRemotes({
      Map<String, ({int code, String out, String err})>? extra,
    }) {
      return (String cwd, List<String> args) async {
        final key = args.join(' ');
        final custom = extra?[key];
        if (custom != null) return custom;
        if (key == 'remote') {
          return (code: 0, out: 'origin\nupstream\n', err: '');
        }
        if (key == 'remote get-url -- origin') {
          return (
            code: 0,
            out: 'https://oauth2:SECRET@gitlab.com/team/app.git\n',
            err: '',
          );
        }
        if (key == 'remote get-url -- upstream') {
          return (code: 0, out: 'git@github.com:me/app.git\n', err: '');
        }
        if (key == 'rev-parse --verify --quiet refs/remotes/origin/main') {
          return (code: 0, out: 'abc\n', err: '');
        }
        if (key == 'rev-parse --verify --quiet refs/remotes/upstream/main') {
          return (code: 1, out: '', err: '');
        }
        if (key == 'rev-list --count origin/main..HEAD') {
          return (code: 0, out: '2\n', err: '');
        }
        if (key == 'rev-list --count HEAD..origin/main') {
          return (code: 0, out: '3\n', err: '');
        }
        return (code: 1, out: '', err: '');
      };
    }

    testWidgets('shows redacted remotes with ahead/behind and untracked', (
      tester,
    ) async {
      final project = projectWithFiles();
      await tester.pumpWidget(
        _host(
          SideStack(
            visible: true,
            onToggle: () {},
            project: project,
            gitInspector: mainBranchStatus(project),
            remotesInspector: RemoteSyncInspector(runner: scriptRemotes()),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Remotes & sync'), findsOneWidget);
      expect(find.text('origin'), findsOneWidget);
      expect(find.text('ahead 2, behind 3'), findsOneWidget);
      // URL 脱敏：只留 host/路径，没有用户名和 token。
      expect(find.text('gitlab.com/team/app.git'), findsOneWidget);
      expect(find.textContaining('SECRET'), findsNothing);
      expect(find.textContaining('oauth2'), findsNothing);
      expect(find.text('upstream'), findsOneWidget);
      expect(find.text('Untracked'), findsOneWidget);
      expect(find.text('github.com:me/app.git'), findsOneWidget);
      // 同步状态行：复用 LocalCopyStatus 的措辞（已下载）。
      expect(find.text('Downloaded'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('switching projects cancels the previous remotes query', (
      tester,
    ) async {
      final calls = <String, int>{};
      var blockFirst = true;
      final firstGate = Completer<void>();
      Future<({int code, String out, String err})> runner(
        String cwd,
        List<String> args,
      ) async {
        calls[cwd] = (calls[cwd] ?? 0) + 1;
        if (blockFirst) {
          blockFirst = false;
          await firstGate.future;
        }
        if (args.join(' ') == 'remote') {
          return (code: 0, out: 'origin\n', err: '');
        }
        if (args.join(' ') == 'remote get-url -- origin') {
          return (code: 0, out: 'https://github.com/me/app.git\n', err: '');
        }
        return (code: 1, out: '', err: '');
      }

      final projectA = projectWithFiles();
      final dirB = Directory(p.join(root.path, 'appB'))..createSync();
      final projectB = Project.create(name: 'appB', path: dirB.path);
      final inspector = RemoteSyncInspector(runner: runner);
      await tester.pumpWidget(
        _host(
          SideStack(
            visible: true,
            onToggle: () {},
            project: projectA,
            gitInspector: mainBranchStatus(projectA),
            remotesInspector: inspector,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // A 的 remotes 查询在飞（被 gate 堵住）。
      expect(calls[projectA.path] ?? 0, greaterThan(0));
      // 切到 B：A 的查询被取消（代数失效），B 开始查。
      await tester.pumpWidget(
        _host(
          SideStack(
            visible: true,
            onToggle: () {},
            project: projectB,
            gitInspector: mainBranchStatus(projectB),
            remotesInspector: inspector,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      firstGate.complete();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      // B 的查询已发生，A 的过期结果没有落进卡片，也没有异常。
      expect(calls[dirB.path] ?? 0, greaterThan(0));
      expect(tester.takeException(), isNull);
    });

    testWidgets('collapsed remotes card does not refresh until expanded', (
      tester,
    ) async {
      var calls = 0;
      Future<({int code, String out, String err})> runner(
        String cwd,
        List<String> args,
      ) async {
        calls++;
        if (args.join(' ') == 'remote') {
          return (code: 0, out: 'origin\n', err: '');
        }
        if (args.join(' ') == 'remote get-url -- origin') {
          return (code: 0, out: 'https://github.com/me/app.git\n', err: '');
        }
        return (code: 1, out: '', err: '');
      }

      final project = projectWithFiles();
      await tester.pumpWidget(
        _host(
          SideStack(
            visible: true,
            onToggle: () {},
            project: project,
            gitInspector: mainBranchStatus(project),
            remotesInspector: RemoteSyncInspector(runner: runner),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('origin'), findsOneWidget);
      final afterFirstLoad = calls;
      expect(afterFirstLoad, greaterThan(0));

      // 折叠「远端与同步」：缓存已在，不发起新查询。
      await tester.tap(
        find.byKey(SideStackSectionCard.toggleKey('remotes-sync')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(calls, afterFirstLoad);
      expect(find.text('origin'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('SideRemotesSyncCard cloud sync states', () {
    Project cloudProject() => Project.create(
      name: 'cloud-app',
      path: p.join(root.path, 'cloud-app'),
      cloudId: 'c1',
      cloudOrigin: 'https://x.test',
      cloudAccountId: 'u1',
    );

    Widget cardWith(CloudSyncSnapshot snapshot) => _host(
      SideRemotesSyncCard(
        project: cloudProject(),
        bounded: false,
        status: null,
        report: null,
        cloudSync: snapshot,
      ),
    );

    CloudSyncSnapshot snapshot({
      bool online = true,
      CloudCachePhase phase = CloudCachePhase.cached,
      bool localChanges = false,
      bool? cloudHasNewer,
      DateTime? cachedAt,
    }) => CloudSyncSnapshot(
      online: online,
      phase: phase,
      localChanges: localChanges,
      cloudHasNewer: cloudHasNewer,
      cachedAt: cachedAt,
    );

    testWidgets('offline shows 离线 without a sync time', (tester) async {
      await tester.pumpWidget(
        cardWith(snapshot(online: false, cachedAt: null)),
      );
      await tester.pump();
      expect(find.text('Offline'), findsOneWidget);
      expect(find.textContaining('Last synced'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('local changes not uploaded beats the cached state', (
      tester,
    ) async {
      await tester.pumpWidget(
        cardWith(
          snapshot(
            localChanges: true,
            cachedAt: DateTime(2026, 12, 29, 10, 30),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Local changes not uploaded'), findsOneWidget);
      expect(find.textContaining('Last synced'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('cloud has updates shows when the source knows it', (
      tester,
    ) async {
      await tester.pumpWidget(
        cardWith(
          snapshot(
            cloudHasNewer: true,
            cachedAt: DateTime(2026, 12, 29, 10, 30),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Cloud has updates'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('synced shows with the last sync time', (tester) async {
      await tester.pumpWidget(
        cardWith(snapshot(cachedAt: DateTime(2026, 12, 29, 10, 30))),
      );
      await tester.pump();
      expect(find.text('Synced'), findsOneWidget);
      expect(find.textContaining('Last synced 2026/12/29'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('SideStack shows the cloud sync state from the provider', (
      tester,
    ) async {
      final project = cloudProject();
      await tester.pumpWidget(
        _host(
          SideStack(
            visible: true,
            onToggle: () {},
            project: project,
            gitInspector: _FakeCopyInspector({}),
            remotesInspector: stubRemotes(),
            cloudSyncStatusOf: (p) => CloudSyncSnapshot(
              online: true,
              phase: CloudCachePhase.cached,
              localChanges: false,
              cachedAt: DateTime(2026, 12, 29, 10, 30),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Remotes & sync'), findsOneWidget);
      expect(find.text('Synced'), findsOneWidget);
      expect(find.textContaining('Last synced 2026/12/29'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('LargeScreenController t1 interface (minimal)', () {
    test('openProjectFile forwards to the bound opener only', () {
      final controller = LargeScreenController();
      addTearDown(controller.dispose);
      final opened = <String>[];
      // 没绑定就不动。
      controller.openProjectFile('/tmp/a.dart');
      expect(opened, isEmpty);
      controller.bindProjectFileOpener(controller, opened.add);
      controller.openProjectFile('/tmp/a.dart');
      expect(opened, ['/tmp/a.dart']);
      controller.unbindProjectFileOpener(controller);
      controller.openProjectFile('/tmp/b.dart');
      expect(opened, ['/tmp/a.dart']);
    });

    test('activeProject and projectWorkspaceMode notify listeners', () {
      final controller = LargeScreenController();
      addTearDown(controller.dispose);
      var notifications = 0;
      controller.addListener(() => notifications++);
      expect(controller.activeProject, isNull);
      final project = Project.create(name: 'app', path: '/tmp/app');
      controller.setActiveProject(project);
      expect(controller.activeProject?.id, project.id);
      expect(notifications, 1);
      // 项目态判断：activeProject != null。
      controller.setActiveProject(null);
      expect(controller.activeProject, isNull);
      expect(notifications, 2);
      expect(
        controller.projectWorkspaceMode,
        ProjectWorkspaceMode.conversation,
      );
      controller.setProjectWorkspaceMode(ProjectWorkspaceMode.split);
      expect(controller.projectWorkspaceMode, ProjectWorkspaceMode.split);
      expect(notifications, 3);
    });
  });
}
