// Visual-contract tests for the project workbench page. Do not run locally.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/pages/project_workbench_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Project local() =>
      Project.create(name: 'Reading notes', path: '/storage/reading');

  Future<void> mount(
    WidgetTester tester,
    Project project, {
    double width = 390,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: Size(width, 844)),
          child: ProjectWorkbenchPage(project: project),
        ),
      ),
    );
  }

  testWidgets('the page shows all six tabs in order', (tester) async {
    await mount(tester, local());
    await tester.pump();

    for (final label in ['事情', '代码', '构建', '上线', '备份', '在哪跑']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone width uses a horizontal TabBar and TabBarView', (
    tester,
  ) async {
    await mount(tester, local(), width: 390);
    await tester.pump();

    expect(find.byType(TabBar), findsOneWidget);
    expect(find.byType(TabBarView), findsOneWidget);
    final tabBar = tester.widget<TabBar>(find.byType(TabBar));
    expect(tabBar.isScrollable, isTrue);
    // Desktop vertical selector must not be present.
    expect(find.byType(NavigationRail), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop width uses a vertical selector, not a TabBar', (
    tester,
  ) async {
    await mount(tester, local(), width: 1280);
    await tester.pump();

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(TabBar), findsNothing);
    expect(find.byType(TabBarView), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('code tab shows an honest empty state without a backend', (
    tester,
  ) async {
    await mount(tester, local());
    await tester.pump();

    await tester.tap(find.text('代码'));
    await tester.pumpAndSettle();

    // No GitBackend injected, no real repo on disk: the page must not
    // fabricate a repository view.
    expect(
      find.byKey(const ValueKey('project-workbench-code-unavailable')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('build/deploy/backup/run tabs show honest empty states', (
    tester,
  ) async {
    await mount(tester, local());
    await tester.pump();

    for (final label in ['构建', '上线', '备份', '在哪跑']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey('project-workbench-empty-$label')),
        findsOneWidget,
        reason: label,
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('things tab shows the no-trellis empty state for a plain project', (
    tester,
  ) async {
    await mount(tester, local());
    await tester.pump();

    // Default selected tab is 事情. The project has no .trellis workflow,
    // so the page says so instead of inventing cards.
    expect(
      find.byKey(const ValueKey('project-workbench-things-empty')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('swiping the TabBarView changes the visible tab body', (
    tester,
  ) async {
    await mount(tester, local(), width: 390);
    await tester.pump();

    // Things empty state is visible first.
    expect(
      find.byKey(const ValueKey('project-workbench-things-empty')),
      findsOneWidget,
    );

    // Fling the TabBarView left to advance to the next tab.
    await tester.fling(
      find.byType(TabBarView),
      const Offset(-400, 0),
      800,
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('project-workbench-code-unavailable')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
