// Tests for the single-block project list. Do not run locally.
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
    root = await Directory.systemTemp.createTemp('qfli_list_view_');
  });

  tearDownAll(() async {
    await root.delete(recursive: true);
  });

  Future<List<Project>> samples() async => [
    Project.create(name: 'Alpha', path: (await root.createTemp('a_')).path),
    Project.create(
      name: 'Beta',
      path: (await root.createTemp('b_')).path,
      favorite: true,
    ),
    Project.create(
      name: 'Gamma',
      path: (await root.createTemp('c_')).path,
      language: 'Dart',
    ),
  ];

  WorkspaceStore newStore() =>
      WorkspaceStore(root: Directory('${root.path}/ws'));

  Future<void> mount(
    WidgetTester tester,
    List<Project> projects, {
    Widget? empty,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectListView(
            projects: projects,
            workspaceStore: newStore(),
            empty: empty ?? const Text('还没有项目'),
          ),
        ),
      ),
    );
  }

  testWidgets('renders one row per project in order', (tester) async {
    await mount(tester, await samples());
    await tester.pump();

    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);
    expect(find.text('Gamma'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the block rounds its outer corners with radius 8', (
    tester,
  ) async {
    await mount(tester, await samples());
    await tester.pump();

    final clip = tester.widget<ClipRRect>(
      find.byKey(const ValueKey('project-list-block')),
    );
    final topLeft = clip.borderRadius.topLeft;
    expect(topLeft, isA<Radius>());
    expect((topLeft as Radius).x, 8.0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rows are separated by a two-pixel gap, not a card margin', (
    tester,
  ) async {
    final projects = await samples();
    await mount(tester, projects);
    await tester.pump();

    final gaps = tester.widgetList<SizedBox>(
      find.byKey(const ValueKey('project-list-gap')),
    );
    expect(gaps.length, projects.length - 1);
    for (final gap in gaps) {
      expect(gap.height, 2.0);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('the default row builder renders ProjectCard rows', (
    tester,
  ) async {
    await mount(tester, await samples());
    await tester.pump();

    expect(find.byType(ProjectCard), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty list shows the supplied empty state instead of rows', (
    tester,
  ) async {
    await mount(tester, const [], empty: const Text('还没有项目'));
    await tester.pump();

    expect(find.text('还没有项目'), findsOneWidget);
    expect(find.byType(ProjectCard), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
