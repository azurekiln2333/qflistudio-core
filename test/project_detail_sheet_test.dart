// Visual-contract tests for the project detail sheet. Do not run locally.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/pages/project_workbench_page.dart';
import 'package:qfli_studio_core/widgets/project_card.dart';
import 'package:qfli_studio_core/widgets/project_detail_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Project local({bool favorite = false}) => Project.create(
    name: 'Reading notes',
    path: '/storage/reading',
    favorite: favorite,
    language: 'Dart',
  );

  List<PopupMenuEntry<ProjectCardAction>> actions() => const [
    PopupMenuItem(value: ProjectCardAction.favorite, child: Text('收藏')),
    PopupMenuItem(value: ProjectCardAction.open, child: Text('打开项目')),
    PopupMenuItem(value: ProjectCardAction.share, child: Text('分享')),
    PopupMenuItem(value: ProjectCardAction.remove, child: Text('删除')),
  ];

  /// Mount a host button that opens the sheet, then return the tap target.
  Future<ProjectCardAction?> openSheet(
    WidgetTester tester, {
    required Project project,
    double width = 390,
    String? branch,
  }) async {
    ProjectCardAction? result;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: Size(width, 844)),
          child: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () async {
                    result = await showProjectDetailSheet(
                      context,
                      project: project,
                      actions: actions(),
                      branch: branch,
                    );
                  },
                  child: const Text('open-sheet'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-sheet'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('phone shows a modal bottom sheet with drag handle', (
    tester,
  ) async {
    await openSheet(tester, project: local());
    // showModalBottomSheet mounts a BottomSheet widget.
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byType(DragHandle), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('sheet header shows avatar, name and favorite star', (
    tester,
  ) async {
    await openSheet(tester, project: local(favorite: true));
    expect(find.text('Reading notes'), findsOneWidget);
    expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    expect(find.byKey(const ValueKey('project-detail-avatar')), findsOneWidget);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('primary enter-project button is always present', (tester) async {
    await openSheet(tester, project: local());
    expect(
      find.byKey(const ValueKey('project-detail-enter')),
      findsOneWidget,
    );
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail rows show the five info lines with branch', (
    tester,
  ) async {
    await openSheet(tester, project: local(), branch: 'main');
    expect(find.text('分支'), findsOneWidget);
    expect(find.text('main'), findsOneWidget);
    expect(find.text('大小'), findsOneWidget);
    expect(find.text('备份或来源'), findsOneWidget);
    expect(find.text('哪些设备有'), findsOneWidget);
    expect(find.text('最近'), findsOneWidget);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('without git branch the branch row says so', (tester) async {
    await openSheet(tester, project: local());
    expect(find.text('分支'), findsOneWidget);
    expect(find.text('没用 Git'), findsOneWidget);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping enter-project pops ProjectCardAction.open', (
    tester,
  ) async {
    ProjectCardAction? result;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(390, 844)),
          child: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () async {
                    result = await showProjectDetailSheet(
                      context,
                      project: local(),
                      actions: actions(),
                    );
                  },
                  child: const Text('open-sheet'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-sheet'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('project-detail-enter')));
    await tester.pumpAndSettle();
    expect(result, ProjectCardAction.open);
    expect(find.byType(BottomSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('more menu carries the caller actions and pops the enum', (
    tester,
  ) async {
    ProjectCardAction? result;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(390, 844)),
          child: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () async {
                    result = await showProjectDetailSheet(
                      context,
                      project: local(),
                      actions: actions(),
                    );
                  },
                  child: const Text('open-sheet'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-sheet'));
    await tester.pumpAndSettle();

    // Open the trailing "更多" menu and pick 分享.
    await tester.tap(find.byKey(const ValueKey('project-detail-more')));
    await tester.pumpAndSettle();
    expect(find.text('分享'), findsWidgets);
    await tester.tap(find.text('分享').last);
    await tester.pumpAndSettle();
    expect(result, ProjectCardAction.share);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide desktop window shows a 480 dialog not a bottom sheet', (
    tester,
  ) async {
    await openSheet(tester, project: local(), width: 1280);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(Dialog), findsOneWidget);

    final dialog = tester.widget<Dialog>(find.byType(Dialog));
    final child = dialog.child;
    expect(child, isA<ConstrainedBox>());
    expect((child! as ConstrainedBox).constraints.maxWidth, 480);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('enter-project with onOpenWorkbench pops and runs the callback', (
    tester,
  ) async {
    var called = 0;
    ProjectCardAction? result = ProjectCardAction.remove;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(390, 844)),
          child: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () async {
                    result = await showProjectDetailSheet(
                      context,
                      project: local(),
                      actions: actions(),
                      onOpenWorkbench: () => called++,
                    );
                  },
                  child: const Text('open-sheet'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-sheet'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('project-detail-enter')));
    await tester.pumpAndSettle();

    expect(called, 1);
    // The sheet closed through navigation, not through an action enum:
    // the existing editor action must not fire when a workbench callback
    // handles 进项目.
    expect(result, isNull);
    expect(find.byType(BottomSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('enter-project with onOpenWorkbench works in the wide dialog', (
    tester,
  ) async {
    var called = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(1280, 844)),
          child: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () => showProjectDetailSheet(
                    context,
                    project: local(),
                    actions: actions(),
                    onOpenWorkbench: () => called++,
                  ),
                  child: const Text('open-sheet'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-sheet'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('project-detail-enter')));
    await tester.pumpAndSettle();

    expect(called, 1);
    expect(find.byType(Dialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('workbench callback can push ProjectWorkbenchPage with real data', (
    tester,
  ) async {
    final project = local();
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(390, 844)),
          child: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () => showProjectDetailSheet(
                    context,
                    project: project,
                    actions: actions(),
                    onOpenWorkbench: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            ProjectWorkbenchPage(project: project),
                      ),
                    ),
                  ),
                  child: const Text('open-sheet'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-sheet'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('project-detail-enter')));
    await tester.pumpAndSettle();

    // The sheet is gone, the workbench page is up with the same project,
    // all six tabs are there, and the honest empty state shows instead of
    // fabricated cards.
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(ProjectWorkbenchPage), findsOneWidget);
    expect(find.text('Reading notes'), findsOneWidget);
    for (final label in ['事情', '代码', '构建', '上线', '备份', '在哪跑']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(
      find.byKey(const ValueKey('project-workbench-things-empty')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  /// Mount a sheet over a host button and return a getter for the popped
  /// action. Keeps the feature-preservation cases below one screen each.
  Future<ProjectCardAction? Function()> mounted(
    WidgetTester tester, {
    required Project project,
    required List<PopupMenuEntry<ProjectCardAction>> menu,
  }) async {
    ProjectCardAction? result;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(390, 844)),
          child: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () async {
                    result = await showProjectDetailSheet(
                      context,
                      project: project,
                      actions: menu,
                    );
                  },
                  child: const Text('open-sheet'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-sheet'));
    await tester.pumpAndSettle();
    return () => result;
  }

  testWidgets('favorite star pops favorite for both values, arg not lost', (
    tester,
  ) async {
    // Unfavorited project: tapping the outline star asks to favorite.
    var result = await mounted(
      tester,
      project: local(),
      menu: actions(),
    );
    await tester.tap(find.byIcon(Icons.star_outline_rounded));
    await tester.pumpAndSettle();
    expect(result(), ProjectCardAction.favorite);

    // Favorited project: tapping the filled star asks to unfavorite.
    result = await mounted(
      tester,
      project: local(favorite: true),
      menu: actions(),
    );
    await tester.tap(find.byIcon(Icons.star_rounded));
    await tester.pumpAndSettle();
    expect(result(), ProjectCardAction.favorite);
    expect(tester.takeException(), isNull);
  });

  testWidgets('bottom row pops share, export and remove unchanged', (
    tester,
  ) async {
    final cases = <(IconData, ProjectCardAction)>[
      (Icons.share_outlined, ProjectCardAction.share),
      (Icons.inventory_2_outlined, ProjectCardAction.export),
      (Icons.delete_outline, ProjectCardAction.remove),
    ];
    for (final (icon, expected) in cases) {
      final result = await mounted(tester, project: local(), menu: actions());
      await tester.tap(find.byIcon(icon));
      await tester.pumpAndSettle();
      expect(result(), expected, reason: '$expected');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('more menu preserves every caller action value', (tester) async {
    // Drive the menu once per action and confirm each enum comes back whole.
    const full = [
      ProjectCardAction.open,
      ProjectCardAction.reveal,
      ProjectCardAction.remove,
      ProjectCardAction.favorite,
      ProjectCardAction.export,
      ProjectCardAction.share,
      ProjectCardAction.cache,
      ProjectCardAction.clearCache,
    ];
    for (final action in full) {
      final result = await mounted(
        tester,
        project: local(),
        menu: [
          PopupMenuItem(value: action, child: Text('item-${action.name}')),
        ],
      );
      await tester.tap(find.byKey(const ValueKey('project-detail-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('item-${action.name}'));
      await tester.pumpAndSettle();
      expect(result(), action, reason: action.name);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('cloud project with a cache action shows the download primary', (
    tester,
  ) async {
    final cloud = Project.create(
      name: 'Cloud notes',
      path: '/cloud/notes',
      cloudId: 'proj_abc123',
    );
    ProjectCardAction? result;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(390, 844)),
          child: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () async {
                    result = await showProjectDetailSheet(
                      context,
                      project: cloud,
                      actions: const [
                        PopupMenuItem(
                          value: ProjectCardAction.cache,
                          child: Text('缓存项目'),
                        ),
                        PopupMenuItem(
                          value: ProjectCardAction.open,
                          child: Text('打开项目'),
                        ),
                      ],
                    );
                  },
                  child: const Text('open-sheet'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-sheet'));
    await tester.pumpAndSettle();

    final primary = find.byKey(const ValueKey('project-detail-primary'));
    expect(primary, findsOneWidget);
    expect(find.text('下载'), findsOneWidget);
    await tester.tap(primary);
    await tester.pumpAndSettle();
    expect(result, ProjectCardAction.cache);
    expect(tester.takeException(), isNull);
  });

  testWidgets('barrier dismiss pops null', (tester) async {
    ProjectCardAction? result = ProjectCardAction.open;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(390, 844)),
          child: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () async {
                    result = await showProjectDetailSheet(
                      context,
                      project: local(),
                      actions: actions(),
                    );
                  },
                  child: const Text('open-sheet'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-sheet'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(find.byType(BottomSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'more menu excludes the detail entry so the sheet stays single-layered',
    (tester) async {
      // The caller menu carries the menu-only `detail` entry, exactly as the
      // row's full menu does. The sheet's 「更多」 list must not show it, so
      // picking 更多 can never ask for a second sheet on top of this one.
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(390, 844)),
            child: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () => showProjectDetailSheet(
                      context,
                      project: local(),
                      actions: const [
                        PopupMenuItem(
                          value: ProjectCardAction.open,
                          child: Text('打开项目'),
                        ),
                        PopupMenuItem(
                          value: ProjectCardAction.share,
                          child: Text('分享'),
                        ),
                        PopupMenuDivider(),
                        PopupMenuItem(
                          value: ProjectCardAction.detail,
                          child: Text('详情'),
                        ),
                      ],
                    ),
                    child: const Text('open-sheet'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open-sheet'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);

      // Open the trailing 「更多」 menu inside the sheet.
      await tester.tap(find.byKey(const ValueKey('project-detail-more')));
      await tester.pumpAndSettle();

      // Real actions are there; the detail entry is filtered out.
      expect(find.text('打开项目'), findsOneWidget);
      expect(find.text('分享'), findsOneWidget);
      expect(find.text('详情'), findsNothing);

      // Pick a real action: the sheet pops it and closes, still one layer.
      await tester.tap(find.text('分享'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
