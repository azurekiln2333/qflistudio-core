// Tests for multi-select merge in the project list. Do not run locally.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/widgets/project_card.dart';
import 'package:qfli_studio_core/widgets/project_list_view.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('qfli_list_select_');
  });

  tearDownAll(() async {
    await root.delete(recursive: true);
  });

  Project project(String name, {bool cloud = false}) {
    final dir = root.createTempSync('proj_');
    return Project.create(
      name: name,
      path: dir.path,
      cloudId: cloud ? 'cloud_$name' : null,
    );
  }

  WorkspaceStore newStore() =>
      WorkspaceStore(root: Directory('${root.path}/ws'));

  Future<void> mount(
    WidgetTester tester,
    List<Project> projects, {
    WorkspaceStore? store,
    OnMergeSelected? onMergeSelected,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectListView(
            projects: projects,
            itemBuilder: null,
            workspaceStore: store,
            onMergeSelected: onMergeSelected,
          ),
        ),
      ),
    );
  }

  testWidgets('long press enters multi-select and selects the row', (
    tester,
  ) async {
    final projects = [project('Alpha'), project('Beta')];
    await mount(tester, projects, store: newStore());
    await tester.pump();

    expect(find.text('已选 1 个'), findsNothing);
    await tester.longPress(find.text('Alpha'));
    await tester.pump();
    expect(find.text('已选 1 个'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancel exits multi-select and clears the selection', (
    tester,
  ) async {
    final projects = [project('Alpha'), project('Beta')];
    await mount(tester, projects, store: newStore());
    await tester.pump();

    await tester.longPress(find.text('Alpha'));
    await tester.pump();
    expect(find.text('已选 1 个'), findsOneWidget);
    await tester.tap(find.text('Beta'));
    await tester.pump();
    expect(find.text('已选 2 个'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pump();
    expect(find.text('已选 2 个'), findsNothing);
    expect(find.text('合成工作区'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('merge asks for a name and saves a real workspace', (
    tester,
  ) async {
    final store = newStore();
    final projects = [project('Alpha'), project('Beta')];
    await mount(tester, projects, store: store);
    await tester.pump();

    await tester.longPress(find.text('Alpha'));
    await tester.pump();
    await tester.tap(find.text('Beta'));
    await tester.pump();
    await tester.tap(find.text('合成工作区'));
    await tester.pumpAndSettle();

    expect(find.text('给这个工作区起个名字'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '周末两件套');
    await tester.tap(find.text('确认'));
    await tester.pump();
    // The default wiring writes through the real WorkspaceStore; let its
    // file transactions settle before asserting on the saved list.
    for (var i = 0; i < 50 && store.workspaces.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(find.text('已选 2 个'), findsNothing);
    final saved = store.workspaces;
    expect(saved.length, 1);
    expect(saved.single.name, '周末两件套');
    expect(saved.single.members.length, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancel in the name dialog keeps the selection', (tester) async {
    final store = newStore();
    final projects = [project('Alpha'), project('Beta')];
    await mount(tester, projects, store: store);
    await tester.pump();

    await tester.longPress(find.text('Alpha'));
    await tester.pump();
    await tester.tap(find.text('Beta'));
    await tester.pump();
    await tester.tap(find.text('合成工作区'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('给这个工作区起个名字'), findsOneWidget);
    // The dialog and the selection bar both have a 「取消」; tap the dialog's.
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('取消')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('给这个工作区起个名字'), findsNothing);
    expect(find.text('已选 2 个'), findsOneWidget);
    expect(store.workspaces, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cloud projects are not offered for merge', (tester) async {
    final store = newStore();
    final projects = [
      project('Alpha'),
      project('Sky', cloud: true),
    ];
    await mount(tester, projects, store: store);
    await tester.pump();

    await tester.longPress(find.text('Alpha'));
    await tester.pump();
    // The cloud row does not show a checkbox affordance in selection mode.
    final skyRow = find.ancestor(
      of: find.text('Sky'),
      matching: find.byType(ProjectCard),
    );
    expect(skyRow, findsOneWidget);
    await tester.tap(find.text('Sky'));
    await tester.pump();
    // Cloud rows stay unselected: still only one local project selected.
    expect(find.text('已选 1 个'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('onMergeSelected overrides the default save wiring', (
    tester,
  ) async {
    List<Project>? merged;
    final store = newStore();
    final projects = [project('Alpha'), project('Beta')];
    await mount(
      tester,
      projects,
      store: store,
      onMergeSelected: (projects) async {
        merged = projects;
        return null;
      },
    );
    await tester.pump();

    await tester.longPress(find.text('Alpha'));
    await tester.pump();
    await tester.tap(find.text('Beta'));
    await tester.pump();
    await tester.tap(find.text('合成工作区'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(merged, isNotNull);
    expect(merged!.length, 2);
    // Custom wiring replaces the default save: nothing written to the store.
    expect(store.workspaces, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
