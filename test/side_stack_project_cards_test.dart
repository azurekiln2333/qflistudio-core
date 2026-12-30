// 项目态右栏卡片：分支 / Git 与项目文件（用户 2026-12-30 右栏卡片体系）。
//
// - 项目态（activeProject != null）右栏只放这两张卡，不放 Agents；
// - 「分支 / Git」显示当前分支、未提交变更数、ahead/behind（LocalCopyInspector
//   本地读取，不新增网络请求；测试注入假 GitBackend）；
// - 「项目文件」复用文件树行样式，点文件调 onOpenProjectFile；
// - LargeScreenController 的 t1 接口最小实现：openProjectFile 调已绑定回调。

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/git/git_backend.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/shell/side_stack.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';
import 'package:qfli_studio_core/workbench/local_copy.dart';

import 'support/fake_harness_host.dart';

class _Git implements GitBackend {
  _Git(this.root, {this.value = const GitSnapshot(isRepository: false)});

  @override
  final String root;
  final GitSnapshot value;

  @override
  GitBackendKind get kind => GitBackendKind.native;

  @override
  Future<GitSnapshot> snapshot() async => value;

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TrackingGit extends _Git implements GitTrackingReader {
  _TrackingGit(super.root, this.status, {super.value});

  final GitTrackingStatus status;

  @override
  Future<GitTrackingStatus> tracking() async => status;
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
    testWidgets('shows git and files cards only, no Agents cards', (
      tester,
    ) async {
      final hub = hubWithSession();
      await tester.pumpWidget(
        _host(
          SideStack(
            visible: true,
            onToggle: () {},
            hub: hub,
            project: projectWithFiles(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Branch / Git'), findsOneWidget);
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
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // 根目录展开：pubspec.yaml 与 lib 都在。
      expect(find.text('pubspec.yaml'), findsOneWidget);
      expect(find.text('lib'), findsOneWidget);
      // 展开 lib 看到 main.dart。
      await tester.tap(find.text('lib'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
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
      final git = _TrackingGit(
        project.path,
        const GitTrackingStatus(unpushed: 2, behind: 3),
        value: const GitSnapshot(
          isRepository: true,
          branch: 'main',
          changes: [
            GitChange(path: 'a.dart', unstaged: true),
            GitChange(path: 'b.dart', untracked: true),
          ],
        ),
      );
      await tester.pumpWidget(
        _host(
          SideStack(
            visible: true,
            onToggle: () {},
            project: project,
            gitInspector: LocalCopyInspector(openGit: (_) => git),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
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
          SideStack(visible: true, onToggle: () {}, project: project),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Not a Git repository'), findsOneWidget);
      // 不是仓库时文件卡照常。
      expect(find.text('pubspec.yaml'), findsOneWidget);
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
