// Tests for the externally controlled selection of ProjectListView. When a
// ProjectSelectionController is supplied, Home's menu and keyboard actions and
// the list's rows share one ProjectSelection source; without one the list keeps
// its internal long-press selection. Do not run locally.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/widgets/project_list_view.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('qfli_list_ctrl_');
  });

  tearDownAll(() async {
    await root.delete(recursive: true);
  });

  Project localProject(String name) {
    final directory = root.createTempSync('p_');
    return Project.create(name: name, path: directory.path);
  }

  WorkspaceStore newStore() =>
      WorkspaceStore(root: Directory('${root.path}/ws_ctrl'));

  Future<ProjectSelectionController> mount(
    WidgetTester tester,
    List<Project> projects, {
    ProjectSelectionController? controller,
  }) async {
    final used = controller ?? ProjectSelectionController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectListView(
            projects: projects,
            workspaceStore: newStore(),
            selectionController: controller,
          ),
        ),
      ),
    );
    return used;
  }

  testWidgets('a supplied controller drives the selection bar and rows', (
    tester,
  ) async {
    final alpha = localProject('Alpha');
    final controller = ProjectSelectionController();
    await mount(tester, [alpha, localProject('Beta')], controller: controller);
    await tester.pump();

    // No selection yet: the bar is hidden.
    expect(find.text('已选 0 个'), findsNothing);
    expect(find.text('合成工作区'), findsNothing);

    // The Home menu / keyboard action enters selection through the controller.
    controller.enter(alpha);
    await tester.pump();

    expect(find.text('已选 1 个'), findsOneWidget);
    expect(find.text('合成工作区'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('controller toggles and cancels rebuild the list', (
    tester,
  ) async {
    final alpha = localProject('Alpha');
    final beta = localProject('Beta');
    final controller = ProjectSelectionController();
    await mount(tester, [alpha, beta], controller: controller);
    await tester.pump();

    controller.enter(alpha);
    controller.toggle(beta);
    await tester.pump();
    expect(find.text('已选 2 个'), findsOneWidget);

    controller.toggle(alpha);
    await tester.pump();
    expect(find.text('已选 1 个'), findsOneWidget);

    controller.cancel();
    await tester.pump();
    expect(find.text('合成工作区'), findsNothing);
    expect(find.text('已选 1 个'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping a row routes through the supplied controller', (
    tester,
  ) async {
    final alpha = localProject('Alpha');
    final beta = localProject('Beta');
    final controller = ProjectSelectionController();
    await mount(tester, [alpha, beta], controller: controller);
    controller.enter(alpha);
    await tester.pump();

    await tester.tap(find.text('Beta'));
    await tester.pump();

    expect(controller.selection.selectedPaths, [alpha.path, beta.path]);
    expect(find.text('已选 2 个'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('without a controller the internal long-press selection stays', (
    tester,
  ) async {
    await mount(tester, [localProject('Alpha'), localProject('Beta')]);
    await tester.pump();

    await tester.longPress(find.text('Alpha'));
    await tester.pump();

    expect(find.text('已选 1 个'), findsOneWidget);
    expect(find.text('合成工作区'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the list exposes the active selection to a GlobalKey caller', (
    tester,
  ) async {
    final key = GlobalKey<ProjectListViewState>();
    final alpha = localProject('Alpha');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectListView(
            key: key,
            projects: [alpha, localProject('Beta')],
            workspaceStore: newStore(),
          ),
        ),
      ),
    );
    await tester.pump();

    key.currentState!.startSelection(alpha);
    await tester.pump();
    expect(find.text('已选 1 个'), findsOneWidget);
    expect(key.currentState!.selectionMode, isTrue);
    expect(key.currentState!.selection.selectedPaths, [alpha.path]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cloud projects stay unselectable under a controller', (
    tester,
  ) async {
    final cloud = Project.create(
      name: 'Sky',
      path: root.createTempSync('p_').path,
      cloudId: 'cloud-sky',
    );
    final controller = ProjectSelectionController();
    await mount(tester, [localProject('Alpha'), cloud], controller: controller);
    await tester.pump();

    controller.enter(cloud);
    await tester.pump();

    expect(controller.selection.selectedPaths, isEmpty);
    expect(find.text('合成工作区'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
