import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/editor/editor_page.dart';
import 'package:qfli_studio_core/editor/project_history.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/harness/ui/hub_session_view.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/shell/project_entry_resolver.dart';
import 'package:qfli_studio_core/shell/project_workbench_view.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';

import 'support/fake_harness_host.dart';

void main() {
  Project project({required String path}) => Project(
    id: 'p1',
    name: 'Demo',
    path: path,
    createdAt: DateTime.utc(2026, 1, 1),
    lastOpenedAt: DateTime.utc(2026, 1, 2),
    language: 'dart',
    type: 'dart',
  );

  testWidgets('opening a project lands on the things tab by default', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final root = p.normalize(p.absolute('work/demo'));
    final host = FakeHarnessHost(
      id: 'local',
      label: '本机',
      kind: HarnessHostKind.local,
      initialSessions: [
        fakeSession(
          hostId: 'local',
          id: 's1',
          title: '修登录',
          status: HarnessSessionStatus.working,
          cwd: root,
          updatedAt: DateTime.utc(2026, 1, 3),
        ),
      ],
    );
    final hub = HarnessHub(hosts: [host], desktop: true);
    addTearDown(() async => hub.dispose());
    final modes = <ProjectWorkbenchMode>[];

    await tester.pumpWidget(
      _app(
        ProjectWorkbenchView(
          project: project(path: root),
          hub: hub,
          onBackProjects: () {},
          onOpenFile: (_) {},
          onModeChanged: modes.add,
          onStartConversation: (_) {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    // 默认落在「事情」页签：左侧任务分组，右侧对话流。
    expect(find.byType(HubSessionView), findsOneWidget);
    expect(find.byKey(ProjectWorkbenchView.backKey), findsOneWidget);
    expect(find.byKey(ProjectWorkbenchView.thingsTabKey), findsOneWidget);
    expect(find.byKey(ProjectWorkbenchView.codeTabKey), findsOneWidget);
    expect(find.byKey(ProjectWorkbenchView.backupTabKey), findsOneWidget);
    expect(find.byKey(ProjectWorkbenchView.runtimeTabKey), findsOneWidget);
    expect(find.text('构建'), findsNothing);
    expect(find.text('上线'), findsNothing);
    expect(modes, [ProjectWorkbenchMode.conversation]);
    expect(find.byType(EditorPage), findsNothing);

    // 切到「代码」页签：通知外壳代码模式，不直接新建 EditorPage。
    await tester.tap(find.byKey(ProjectWorkbenchView.codeTabKey));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(ProjectWorkbenchView.codePanelKey), findsOneWidget);
    expect(modes, [
      ProjectWorkbenchMode.conversation,
      ProjectWorkbenchMode.code,
    ]);
    expect(find.byType(EditorPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test(
    'the entry resolver picks history, then README, then the entry file',
    () async {
      final base = await Directory.systemTemp.createTemp(
        'qfli_entry_resolver_',
      );
      addTearDown(() => base.delete(recursive: true));

      Future<Directory> scenario(String name) async {
        final directory = Directory(p.join(base.path, name));
        await directory.create(recursive: true);
        return directory;
      }

      // 空目录没有可打开的文件：返回 null，编辑器照常打开自己的空会话。
      final empty = await scenario('empty');
      expect(await resolveProjectEntryFile(empty.path), isNull);

      // history.json 是会话记忆，不算可打开的源码文件。
      final historyOnly = await scenario('history_only');
      await File(p.join(historyOnly.path, 'history.json')).writeAsString(
        jsonEncode({
          'files': <String, Object?>{},
          'openFiles': <String>[],
          'activeFile': null,
        }),
      );
      expect(await resolveProjectEntryFile(historyOnly.path), isNull);

      // README 优先于根目录源码文件。
      final readme = await scenario('readme');
      await File(p.join(readme.path, 'a.dart')).writeAsString('');
      await File(p.join(readme.path, 'README.md')).writeAsString('# demo');
      expect(
        await resolveProjectEntryFile(readme.path),
        p.join(readme.path, 'README.md'),
      );

      // README.zh-CN.md 在同一优先级。
      final readmeZh = await scenario('readme_zh');
      await File(p.join(readmeZh.path, 'a.dart')).writeAsString('');
      await File(p.join(readmeZh.path, 'README.zh-CN.md')).writeAsString('# 例');
      expect(
        await resolveProjectEntryFile(readmeZh.path),
        p.join(readmeZh.path, 'README.zh-CN.md'),
      );

      // 项目入口（RunnerService.findEntry 的默认入口名）优先于首个源码文件。
      final entry = await scenario('entry');
      await Directory(p.join(entry.path, 'src')).create();
      await File(p.join(entry.path, 'src', 'main.py')).writeAsString('');
      await File(p.join(entry.path, 'a.dart')).writeAsString('');
      expect(
        await resolveProjectEntryFile(entry.path),
        p.join(entry.path, 'src', 'main.py'),
      );

      // 没有入口时取根目录首个可读源码文件（入口名优先，其余按文件名排序）。
      final plain = await scenario('plain');
      await File(p.join(plain.path, 'z.dart')).writeAsString('');
      await File(p.join(plain.path, 'b.dart')).writeAsString('');
      expect(
        await resolveProjectEntryFile(plain.path),
        p.join(plain.path, 'b.dart'),
      );

      // 最近打开记录中仍存在的文件最优先；已丢失的记录跳过。
      final recent = await scenario('recent');
      await Directory(p.join(recent.path, 'lib')).create();
      await File(p.join(recent.path, 'lib', 'b.dart')).writeAsString('');
      await File(p.join(recent.path, 'README.md')).writeAsString('# demo');
      await File(p.join(recent.path, 'history.json')).writeAsString(
        jsonEncode({
          'files': <String, Object?>{},
          'openFiles': ['lib/a.dart', 'lib/b.dart'],
          'activeFile': 'lib/a.dart',
        }),
      );
      expect(
        await resolveProjectEntryFile(recent.path),
        p.join(recent.path, 'lib', 'b.dart'),
      );
    },
  );

  testWidgets('things tab keeps say-something, recent files and split', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('qfli_workbench_view_'),
    ))!;
    final previousTimeout = ProjectHistory.debugAdmissionTimeout;
    ProjectHistory.debugAdmissionTimeout = const Duration(milliseconds: 50);
    addTearDown(() {
      ProjectHistory.debugAdmissionTimeout = previousTimeout;
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => directory.delete(recursive: true));
    });
    await tester.runAsync(() async {
      File(p.join(directory.path, 'history.json')).writeAsStringSync(
        jsonEncode({
          'files': <String, Object?>{},
          'openFiles': ['lib/a.dart', 'lib/b.dart'],
          'activeFile': 'lib/b.dart',
        }),
      );
    });
    final host = FakeHarnessHost(
      id: 'local',
      label: '本机',
      kind: HarnessHostKind.local,
    );
    final hub = HarnessHub(hosts: [host], desktop: true);
    addTearDown(() async => hub.dispose());
    final openedFiles = <String>[];
    final modes = <ProjectWorkbenchMode>[];
    final started = <String>[];

    await tester.pumpWidget(
      _app(
        ProjectWorkbenchView(
          project: project(path: directory.path),
          hub: hub,
          onBackProjects: () {},
          onOpenFile: openedFiles.add,
          onModeChanged: modes.add,
          onStartConversation: started.add,
        ),
      ),
    );
    for (var attempt = 0; attempt < 40; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
      if (find.text('lib/b.dart').evaluate().isNotEmpty) break;
    }

    // 默认「事情」页签：说件事输入框和最近文件都在。
    expect(find.byKey(ProjectWorkbenchView.sayInputKey), findsOneWidget);
    expect(find.text('lib/b.dart'), findsOneWidget);
    expect(find.byType(EditorPage), findsNothing);
    expect(modes, [ProjectWorkbenchMode.conversation]);

    // 最近文件点开仍然交给外壳的单一保活编辑器，不在这里新建 EditorPage。
    await tester.tap(find.byKey(ProjectWorkbenchView.recentFileKey(0)));
    await tester.pumpAndSettle();
    expect(openedFiles, [p.join(directory.path, 'lib/b.dart')]);
    expect(find.byType(EditorPage), findsNothing);

    await tester.enterText(
      find.byKey(ProjectWorkbenchView.sayInputKey),
      '修一下构建',
    );
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();
    expect(started, ['修一下构建']);

    // 分屏按钮切换分屏模式，编辑器仍然交给外壳。
    await tester.tap(find.byKey(ProjectWorkbenchView.splitToggleKey));
    await tester.pumpAndSettle();
    expect(
      modes,
      containsAll(<ProjectWorkbenchMode>[
        ProjectWorkbenchMode.conversation,
        ProjectWorkbenchMode.split,
      ]),
    );
    expect(find.byKey(ProjectWorkbenchView.sayInputKey), findsOneWidget);
    expect(find.byType(EditorPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('expanding a side session lands things on its conversation', (
    tester,
  ) async {
    final root = p.normalize(p.absolute('work/demo'));
    final host = FakeHarnessHost(
      id: 'local',
      label: '本机',
      kind: HarnessHostKind.local,
      initialSessions: [
        fakeSession(
          hostId: 'local',
          id: 's1',
          title: '修登录',
          status: HarnessSessionStatus.working,
          cwd: root,
          updatedAt: DateTime.utc(2026, 1, 3),
        ),
        fakeSession(
          hostId: 'local',
          id: 's2',
          title: '写测试',
          status: HarnessSessionStatus.idle,
          cwd: root,
          updatedAt: DateTime.utc(2026, 1, 2),
        ),
      ],
    );
    final hub = HarnessHub(hosts: [host], desktop: true);
    addTearDown(() async => hub.dispose());
    final modes = <ProjectWorkbenchMode>[];

    Widget view({HarnessSessionInfo? expand}) => _app(
      ProjectWorkbenchView(
        project: project(path: root),
        hub: hub,
        expandSession: expand,
        onBackProjects: () {},
        onOpenFile: (_) {},
        onModeChanged: modes.add,
        onStartConversation: (_) {},
      ),
    );

    // 带着选中会话打开：直接落在「事情」页签的对话流。
    await tester.pumpWidget(view(expand: host.sessions.first));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byKey(const ValueKey('project-workbench-session-s1')),
      findsOneWidget,
    );
    expect(modes, [ProjectWorkbenchMode.conversation]);

    // 右栏「⤢ 放大到中间」：把 s2 切进中间主区的「事情/对话流」。
    await tester.pumpWidget(view(expand: host.sessions.last));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byKey(const ValueKey('project-workbench-session-s2')),
      findsOneWidget,
    );
    expect(find.byType(HubSessionView), findsOneWidget);
    expect(modes, [ProjectWorkbenchMode.conversation]);
    expect(tester.takeException(), isNull);
  });

  test('the controller tracks the expanded project session', () {
    final controller = LargeScreenController();
    addTearDown(controller.dispose);
    final root = p.normalize(p.absolute('work/demo'));
    final session = fakeSession(hostId: 'local', id: 's1', cwd: root);
    expect(controller.selectedProjectSession, isNull);

    controller.selectProjectSession(session);
    expect(controller.selectedProjectSession, same(session));
    controller.clearSelectedProjectSession();
    expect(controller.selectedProjectSession, isNull);

    // 打开或离开项目工作台时清空待放大的会话。
    controller.selectProjectSession(session);
    controller.openProjectWorkbench(project(path: root));
    expect(controller.selectedProjectSession, isNull);
    controller.selectProjectSession(session);
    controller.showProjects();
    expect(controller.selectedProjectSession, isNull);
  });

  test('the controller exposes one project file opening callback', () {
    final controller = LargeScreenController();
    addTearDown(controller.dispose);
    final owner = Object();
    final opened = <String>[];
    controller.bindProjectFileOpener(owner, opened.add);
    final demo = project(path: p.normalize(p.absolute('work/demo')));

    controller.openProjectWorkbench(demo);
    expect(controller.workbenchProject, same(demo));
    controller.openProjectFile('lib/a.dart');
    expect(opened, ['lib/a.dart']);

    controller.showProjects();
    expect(controller.workbenchProject, isNull);
    controller.unbindProjectFileOpener(owner);
  });
}

MaterialApp _app(Widget home) => MaterialApp(
  locale: const Locale('en'),
  supportedLocales: StudioLocalizations.supportedLocales,
  localizationsDelegates: const [
    StudioLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  theme: AppTheme.light,
  home: Scaffold(body: home),
);
