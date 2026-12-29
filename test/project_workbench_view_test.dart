import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/editor/editor_page.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/harness/ui/hub_session_view.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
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

  testWidgets('a matching session opens the conversation directly', (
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
      ],
    );
    final hub = HarnessHub(hosts: [host], desktop: true);
    addTearDown(() async => hub.dispose());

    await tester.pumpWidget(
      _app(
        ProjectWorkbenchView(
          project: project(path: root),
          hub: hub,
          onBackProjects: () {},
          onOpenFile: (_) {},
          onModeChanged: (_) {},
          onStartConversation: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(HubSessionView), findsOneWidget);
    expect(find.byKey(ProjectWorkbenchView.sayInputKey), findsNothing);
    expect(find.byKey(ProjectWorkbenchView.backKey), findsOneWidget);
    expect(find.byKey(ProjectWorkbenchView.thingsTabKey), findsOneWidget);
    expect(find.byKey(ProjectWorkbenchView.codeTabKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no session shows say-something and recent files, code stays delegated', (
    tester,
  ) async {
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('qfli_workbench_view_'),
    ))!;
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
    await tester.pumpAndSettle();

    expect(find.byKey(ProjectWorkbenchView.sayInputKey), findsOneWidget);
    expect(find.text('lib/b.dart'), findsOneWidget);
    expect(find.byType(EditorPage), findsNothing);

    await tester.enterText(
      find.byKey(ProjectWorkbenchView.sayInputKey),
      '修一下构建',
    );
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();
    expect(started, ['修一下构建']);

    await tester.tap(find.byKey(ProjectWorkbenchView.recentFileKey(0)));
    await tester.pumpAndSettle();
    expect(openedFiles, [p.join(directory.path, 'lib/b.dart')]);
    expect(find.byType(EditorPage), findsNothing);

    await tester.tap(
      find.byKey(ProjectWorkbenchView.modeKey(ProjectWorkbenchMode.code)),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ProjectWorkbenchView.modeKey(ProjectWorkbenchMode.split)),
    );
    await tester.pumpAndSettle();
    expect(modes, containsAll(<ProjectWorkbenchMode>[
      ProjectWorkbenchMode.code,
      ProjectWorkbenchMode.split,
    ]));
    expect(find.byKey(ProjectWorkbenchView.sayInputKey), findsOneWidget);
    expect(find.byType(EditorPage), findsNothing);
    expect(tester.takeException(), isNull);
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
