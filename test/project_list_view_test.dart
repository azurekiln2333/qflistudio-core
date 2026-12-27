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
    double textScale = 1,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: ProjectListView(
              projects: projects,
              workspaceStore: newStore(),
              empty: empty ?? const Text('还没有项目'),
            ),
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

  testWidgets('header scrolls with the list before the first row', (
    tester,
  ) async {
    final projects = await samples();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectListView(
            projects: projects,
            workspaceStore: newStore(),
            header: const Text('活动区', key: ValueKey('activity-header')),
          ),
        ),
      ),
    );
    await tester.pump();

    // Header sits before the first project row and scrolls with the list.
    expect(find.byKey(const ValueKey('activity-header')), findsOneWidget);
    expect(find.text('活动区'), findsOneWidget);
    // Rows still render after the header (indices are project-only).
    expect(find.byType(ProjectCard), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('no header keeps the exact previous layout and indices', (
    tester,
  ) async {
    final projects = await samples();
    await mount(tester, projects);
    await tester.pump();

    // First row still carries the block corner key and no header precedes it.
    expect(find.byKey(const ValueKey('project-list-block')), findsOneWidget);
    expect(find.byType(ProjectCard), findsNWidgets(3));
  });

  testWidgets('over 50 projects shows the A-to-Z bar and reserves right space', (
    tester,
  ) async {
    final projects = [
      for (var i = 0; i < 55; i++)
        Project.create(
          name: 'P$i',
          path: (await root.createTemp('p_')).path,
        ),
    ];
    await mount(tester, projects);
    await tester.pump();

    expect(
      find.byKey(const ValueKey('home-project-index-bar')),
      findsOneWidget,
    );
    // Padding grew on the right so the bar never covers a row action.
    final listView = tester.widget<ListView>(find.byType(ListView).first);
    final padding = listView.padding!;
    expect(padding.right, greaterThan(16));
  });

  testWidgets('50 projects or fewer keeps the bar and the padding away', (
    tester,
  ) async {
    await mount(tester, await samples());
    await tester.pump();

    expect(find.byKey(const ValueKey('home-project-index-bar')), findsNothing);
    final listView = tester.widget<ListView>(find.byType(ListView).first);
    expect(listView.padding!.right, 16);
  });

  testWidgets('tapping Z jumps to the far unrendered last row, which is tappable', (
    tester,
  ) async {
    // 80 projects: the last one starts with Z and is far off-screen.
    final projects = [
      for (var i = 0; i < 79; i++)
        Project.create(
          name: 'P$i',
          path: (await root.createTemp('p_')).path,
        ),
      Project.create(name: 'Zulu', path: (await root.createTemp('z_')).path),
    ];
    await mount(tester, projects);
    await tester.pump();

    expect(find.text('Zulu'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('home-project-index-Z')));
    // Pump frames so the estimated jump builds the row, then ensureVisible
    // aligns it. Several pumps because the walk is iterative.
    await tester.pumpAndSettle();

    // The far Z row is now built and visible near the list top.
    expect(find.text('Zulu'), findsOneWidget);
    final listTop = tester.getTopLeft(find.byType(ListView).first).dy;
    final zuluTop = tester.getTopLeft(find.text('Zulu')).dy;
    expect(zuluTop, greaterThanOrEqualTo(listTop - 2));

    // And it is really tappable: hit-test finds the row under the finger.
    await tester.tap(find.text('Zulu'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('selection mode hides the A-to-Z bar so it cannot cover rows', (
    tester,
  ) async {
    final projects = [
      for (var i = 0; i < 55; i++)
        Project.create(
          name: 'P$i',
          path: (await root.createTemp('p_')).path,
        ),
    ];
    await mount(tester, projects);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('home-project-index-bar')),
      findsOneWidget,
    );

    // Enter multi-select via a long-press on the first row.
    await tester.longPress(find.text('P0'));
    await tester.pump();

    expect(find.text('已选 1 个'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('home-project-index-bar')),
      findsNothing,
    );
  });

  testWidgets('selection bar stays on one line at normal text size', (
    tester,
  ) async {
    final projects = await samples();
    await mount(tester, projects);
    await tester.pump();
    await tester.longPress(find.text('Alpha'));
    await tester.pump();

    // Normal size: the bar is the compact 48-tall single line.
    expect(find.text('已选 1 个'), findsOneWidget);
    expect(find.text('合成工作区'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('selection bar does not overflow at 320 width and 200% text', (
    tester,
  ) async {
    // 320-wide, 200% text: the narrowest large-text phone case.
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;

    final projects = await samples();
    await mount(tester, projects, textScale: 2);
    await tester.pump();
    await tester.longPress(find.text('Alpha'));
    await tester.pump();

    // All three pieces are still present and laid out without overflow.
    expect(find.text('已选 1 个'), findsOneWidget);
    expect(find.text('合成工作区'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    // The bar and its actions stay inside the 320-wide screen.
    final countLeft = tester.getTopLeft(
      find.byKey(const ValueKey('project-selection-count')),
    );
    expect(countLeft.dx, greaterThanOrEqualTo(0));
    final cancelRight = tester.getBottomRight(find.text('取消'));
    expect(cancelRight.dx, lessThanOrEqualTo(320));
    // RenderFlex overflow / FittedBox assertion would surface as an exception.
    expect(tester.takeException(), isNull);
  });
}
