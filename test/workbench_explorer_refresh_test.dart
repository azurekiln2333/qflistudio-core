import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/shell/workbench_explorer.dart';
import 'package:qfli_studio_core/widgets/material_symbols.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';

import 'support/symbol_finder.dart';
import 'package:qfli_studio_core/workbench/local_copy.dart';
import 'package:qfli_studio_core/workspace/saved_workspace.dart';

/// Refresh of the desktop Explorer: real project rows as a table, a workspaces
/// table, the project/workspace toggle, status text and keyboard navigation.
///
/// The previous contract (permanent search, menu shortcuts, retained page
/// slide) is covered by `workbench_explorer_test.dart`,
/// `workbench_density_test.dart` and `large_screen_workbench_cleanup_test.dart`;
/// these cases only cover the refreshed presentation and must not loosen the
/// retained-behaviour guarantees those files pin down.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ThemeData desktopTheme(Brightness brightness) => WorkbenchTheme.from(
    ThemeData(useMaterial3: true, brightness: brightness),
    formFactor: AppFormFactor.desktop,
  );

  Project projectOf(
    String name, {
    bool favorite = false,
    String language = '',
    bool cloud = false,
    DateTime? lastOpened,
  }) {
    final project = Project.create(
      name: name,
      path: '/work/$name',
      cloudId: cloud ? 'proj_$name' : null,
      language: language,
    );
    project.favorite = favorite;
    if (lastOpened != null) project.lastOpenedAt = lastOpened;
    return project;
  }

  SavedWorkspace workspaceOf(
    String name,
    List<Project> members, {
    DateTime? updatedAt,
  }) {
    final now = updatedAt ?? DateTime(2026, 12, 26, 14, 20);
    return SavedWorkspace(
      id: 'ws_$name',
      name: name,
      createdAt: now,
      updatedAt: now,
      members: [
        for (var i = 0; i < members.length; i++)
          WorkspaceMember.fromProject(members[i], primary: i == 0),
      ],
    );
  }

  Widget wrap(Widget child, {Brightness brightness = Brightness.light}) =>
      MaterialApp(
        theme: desktopTheme(brightness),
        home: Scaffold(body: LargeScreenTestScope(child: child)),
      );

  group('presence label from real LocalCopyStatus', () {
    final project = Project.create(name: 'Alpha', path: '/work/Alpha');

    String label(LocalCopyStatus? status) => workbenchPresenceLabel(
      project,
      status,
      StudioLocalizations(const Locale('en')),
    );

    test('unknown status stays blank', () {
      expect(label(null), '');
    });

    test('unpushed wins over phase wording', () {
      expect(
        label(
          const LocalCopyStatus(
            phase: LocalCopyPhase.complete,
            isRepository: true,
            unpushed: 3,
          ),
        ),
        '3 commits not pushed',
      );
      expect(
        label(
          const LocalCopyStatus(
            phase: LocalCopyPhase.complete,
            isRepository: true,
            unpushed: 1,
          ),
        ),
        '1 commit not pushed',
      );
    });

    test('behind only shows when nothing is unpushed', () {
      expect(
        label(
          const LocalCopyStatus(
            phase: LocalCopyPhase.complete,
            isRepository: true,
            behind: 2,
          ),
        ),
        'Behind 2 commits',
      );
    });

    test('phases follow the design wording', () {
      expect(label(LocalCopyStatus.notDownloaded), 'Not downloaded');
      expect(
        label(const LocalCopyStatus(phase: LocalCopyPhase.downloading)),
        'Downloading',
      );
      expect(
        label(
          const LocalCopyStatus(
            phase: LocalCopyPhase.downloading,
            progress: 0.4,
          ),
        ),
        'Downloading 40%',
      );
      expect(
        label(const LocalCopyStatus(phase: LocalCopyPhase.failed)),
        'Download failed, resume it',
      );
      expect(
        label(const LocalCopyStatus(phase: LocalCopyPhase.partial)),
        'Recent history only',
      );
      expect(
        label(
          const LocalCopyStatus(
            phase: LocalCopyPhase.complete,
            isRepository: true,
          ),
        ),
        'Downloaded',
      );
    });
  });

  group('project row as a real desktop row', () {
    testWidgets(
      'shows status, language and last-opened instead of only a name',
      (tester) async {
        final project = projectOf(
          'Alpha',
          favorite: true,
          language: 'Dart',
          lastOpened: DateTime(2026, 12, 26, 14, 20),
        );
        await tester.pumpWidget(
          wrap(
            SizedBox(
              width: 520,
              child: WorkbenchProjectRow(
                project: project,
                current: false,
                opened: false,
                onOpen: () {},
                menuItems: const [],
                showStatus: true,
              ),
            ),
          ),
        );
        expect(find.text('Alpha'), findsOneWidget);
        // Real, non-fake secondary data: favourite marker, language and time.
        expect(findSymbol(MaterialSymbols.star), findsOneWidget);
        expect(find.text('Dart'), findsOneWidget);
        expect(find.textContaining('2026'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('keeps compact desktop height and presence wording from real '
        'LocalCopyStatus', (tester) async {
      final local = projectOf('Local');
      final cloud = projectOf('Cloud', cloud: true);
      await tester.pumpWidget(
        wrap(
          SizedBox(
            width: 520,
            child: Column(
              children: [
                WorkbenchProjectRow(
                  project: local,
                  current: false,
                  opened: false,
                  onOpen: () {},
                  menuItems: const [],
                  showStatus: true,
                  status: const LocalCopyStatus(
                    phase: LocalCopyPhase.complete,
                    isRepository: true,
                  ),
                ),
                WorkbenchProjectRow(
                  project: cloud,
                  current: false,
                  opened: false,
                  onOpen: () {},
                  menuItems: const [],
                  showStatus: true,
                  status: const LocalCopyStatus(
                    phase: LocalCopyPhase.notDownloaded,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      final localRow = find.byKey(ValueKey('workbench-project-${local.id}'));
      expect(tester.getSize(localRow).height, 32);
      // Status must be words, not only colour: a downloaded local copy says
      // 「已下载」, a cloud row that has not landed says 「没下载」.
      expect(find.textContaining('下载'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('presence column stays blank until the inspector reports', (
      tester,
    ) async {
      final local = projectOf('Local');
      await tester.pumpWidget(
        wrap(
          SizedBox(
            width: 520,
            child: WorkbenchProjectRow(
              project: local,
              current: false,
              opened: false,
              onOpen: () {},
              menuItems: const [],
              showStatus: true,
            ),
          ),
        ),
      );
      // Null status must not guess a state: no presence text renders.
      expect(find.textContaining('下载'), findsNothing);
      expect(find.textContaining('本机'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('project / workspace toggle', () {
    testWidgets('shows a projects/workspaces toggle and switches the body', (
      tester,
    ) async {
      var segment = WorkbenchExplorerSegment.projects;
      await tester.pumpWidget(
        wrap(
          StatefulBuilder(
            builder: (context, setState) => SizedBox(
              width: 520,
              height: 400,
              child: WorkbenchProjectsPanel(
                searchController: TextEditingController(),
                onSearchChanged: (_) {},
                onCreate: () {},
                filterItems: const [],
                moreItems: const [],
                progress: const SizedBox.shrink(),
                body: const Text('project body'),
                segment: segment,
                onSegmentChanged: (next) => setState(() => segment = next),
                workspaceBody: const Text('workspace body'),
              ),
            ),
          ),
        ),
      );
      expect(find.text('project body'), findsOneWidget);
      expect(find.text('workspace body'), findsNothing);
      // The toggle is visible in the panel header area on desktop.
      expect(find.byKey(WorkbenchProjectsPanel.segmentKey), findsOneWidget);
      await tester.tap(find.text('工作区'));
      await tester.pump();
      expect(find.text('workspace body'), findsOneWidget);
      expect(find.text('project body'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('omits the toggle when no workspace body is provided', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          SizedBox(
            width: 520,
            child: WorkbenchProjectsPanel(
              searchController: TextEditingController(),
              onSearchChanged: (_) {},
              onCreate: () {},
              filterItems: const [],
              moreItems: const [],
              progress: const SizedBox.shrink(),
              body: const Text('project body'),
            ),
          ),
        ),
      );
      expect(find.byKey(WorkbenchProjectsPanel.segmentKey), findsNothing);
      expect(find.text('project body'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('workspace table', () {
    testWidgets(
      'lists real workspaces with members, machine and recent columns',
      (tester) async {
        final members = [
          projectOf('记账小本'),
          projectOf('小博客'),
          projectOf('商城'),
          projectOf('后台'),
        ];
        final workspaces = [
          workspaceOf('店面', members),
          workspaceOf('玩具', [projectOf(' Solo ')]),
        ];
        var opened = 0;
        await tester.pumpWidget(
          wrap(
            SizedBox(
              width: 720,
              height: 400,
              child: WorkbenchWorkspaceTable(
                workspaces: workspaces,
                onOpen: (_) => opened++,
              ),
            ),
          ),
        );
        // Header columns per screens.md §1.1 desktop table.
        expect(find.text('名字'), findsOneWidget);
        expect(find.text('成员'), findsOneWidget);
        expect(find.text('这台电脑'), findsWidgets);
        expect(find.text('最近'), findsOneWidget);
        expect(find.text('店面'), findsOneWidget);
        expect(find.text('玩具'), findsOneWidget);
        // Member count and member names are real data, not placeholders.
        expect(find.textContaining('4 个项目'), findsOneWidget);
        expect(find.textContaining('记账小本'), findsWidgets);
        await tester.tap(find.text('店面'));
        await tester.pump();
        expect(opened, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('empty state tells the user what a workspace is and the next '
        'step', (tester) async {
      await tester.pumpWidget(
        wrap(
          const SizedBox(
            width: 720,
            child: WorkbenchWorkspaceTable(workspaces: []),
          ),
        ),
      );
      expect(find.textContaining('把几个一起改的项目'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('keyboard: up/down moves selection, enter opens', (
      tester,
    ) async {
      final workspaces = [
        workspaceOf('A', [projectOf('p1')]),
        workspaceOf('B', [projectOf('p2')]),
      ];
      final opened = <String>[];
      await tester.pumpWidget(
        wrap(
          SizedBox(
            width: 720,
            height: 400,
            child: WorkbenchWorkspaceTable(
              workspaces: workspaces,
              onOpen: (w) => opened.add(w.name),
            ),
          ),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(opened, ['B']);
      expect(tester.takeException(), isNull);
    });
  });

  group('project list keyboard navigation', () {
    testWidgets('up/down/enter/space drive a project table', (tester) async {
      final projects = [projectOf('Alpha'), projectOf('Beta')];
      final opened = <String>[];
      final detailed = <String>[];
      await tester.pumpWidget(
        wrap(
          SizedBox(
            width: 520,
            height: 300,
            child: WorkbenchProjectTable(
              projects: projects,
              currentId: null,
              openedIds: const {},
              onOpen: (p) => opened.add(p.name),
              onDetails: (p) => detailed.add(p.name),
              menuBuilder: (_) => const [],
            ),
          ),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(opened, ['Alpha']);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(detailed, ['Beta']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('narrow layout collapses the table into two-line rows but '
        'stays desktop-styled', (tester) async {
      final projects = [projectOf('Alpha', language: 'Go')];
      await tester.pumpWidget(
        wrap(
          SizedBox(
            width: 320,
            height: 200,
            child: WorkbenchProjectTable(
              projects: projects,
              currentId: null,
              openedIds: const {},
              onOpen: (_) {},
              menuBuilder: (_) => const [],
              narrow: true,
            ),
          ),
        ),
      );
      // Name stays visible; the wide status columns are dropped in narrow
      // layout and no phone-style card is introduced.
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.textContaining('Go'), findsNothing);
      expect(find.byType(Card), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('workbench explorer keeps both pages retained after refresh', (
    tester,
  ) async {
    final controller = LargeScreenController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: desktopTheme(Brightness.light),
        home: Scaffold(
          body: LargeScreenTestScope(
            child: SizedBox(
              width: 300,
              child: WorkbenchExplorer(
                controller: controller,
                projectName: 'Alpha',
                projects: const Text('Projects'),
                files: const Text('Files'),
              ),
            ),
          ),
        ),
      ),
    );
    controller.showFiles();
    await tester.pump();
    await tester.pump(
      WorkbenchExplorer.duration + const Duration(milliseconds: 16),
    );
    expect(find.text('Alpha'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}

/// Supplies a [LargeScreenScope] so `LargeScreenScope.isDesktop` resolves to
/// the desktop family without booting the whole shell.
class LargeScreenTestScope extends StatelessWidget {
  const LargeScreenTestScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => LargeScreenScope(
    controller: LargeScreenController(),
    formFactor: AppFormFactor.desktop,
    child: child,
  );
}
