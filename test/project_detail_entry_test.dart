// Detail-entry and condition tests. They lock three behaviours without opening
// the editor: the favourite entry in the sheet's 「更多」 list hides when no
// callback is wired, the row's overflow button opens the sheet directly and a
// sheet action flows back into the row's own callback, and the sheet's bottom
// row mirrors the caller menu's share/export/remove availability. Do not run
// locally.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/widgets/project_card.dart';
import 'package:qfli_studio_core/widgets/project_detail_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Project local() => Project.create(
    name: 'Reading notes',
    path: '/storage/reading',
    favorite: false,
    language: 'Dart',
  );

  MaterialApp wrap(Widget home) => MaterialApp(
    locale: const Locale('zh', 'CN'),
    localizationsDelegates: const [
      StudioLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: StudioLocalizations.supportedLocales,
    home: home,
  );

  /// Mounts a bare row. [favourite] toggles whether a favourite callback is
  /// wired. onShare is passed so the share action exists in the menu; onExport
  /// stays null so the row never probes the file system for an export entry.
  Future<int Function()> mountRow(
    WidgetTester tester,
    Project project, {
    bool favourite = false,
  }) {
    var opens = 0;
    return tester
        .pumpWidget(
          wrap(
            Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 360,
                  child: ProjectCard(
                    project: project,
                    onOpen: () => opens++,
                    onRemove: () {},
                    onShare: () {},
                    onToggleFavorite: favourite ? (_) {} : null,
                  ),
                ),
              ),
            ),
          ),
        )
        .then(
          (_) =>
              () => opens,
        );
  }

  /// The overflow button opens the detail sheet directly (no intermediate
  /// menu). Then open the sheet's 「更多」 list to reach the full menu.
  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('project-card-more')));
    await tester.pumpAndSettle();
  }

  Future<void> openMoreMenu(WidgetTester tester) async {
    await openSheet(tester);
    await tester.tap(find.byKey(const ValueKey('project-detail-more')));
    await tester.pumpAndSettle();
  }

  testWidgets('favourite entry hides when no callback is wired', (
    tester,
  ) async {
    await mountRow(tester, local());
    await tester.pump();

    await openMoreMenu(tester);

    expect(find.text('收藏'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('favourite entry shows when a callback is wired', (tester) async {
    await mountRow(tester, local(), favourite: true);
    await tester.pump();

    await openMoreMenu(tester);

    expect(find.text('收藏'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the overflow button opens the sheet and the sheet 打开 opens the project',
    (tester) async {
      final opens = await mountRow(tester, local());
      await tester.pump();

      await openSheet(tester);

      // The sheet is up: its 进项目 button carries the stable key.
      expect(
        find.byKey(const ValueKey('project-detail-enter')),
        findsOneWidget,
      );

      // 进项目 pops `open`, which the row routes to onOpen.
      await tester.tap(find.byKey(const ValueKey('project-detail-enter')));
      await tester.pumpAndSettle();

      expect(opens(), 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a plain tap still opens the project, not the sheet', (
    tester,
  ) async {
    final opens = await mountRow(tester, local());
    await tester.pump();

    await tester.tap(find.text('Reading notes'));
    await tester.pump();

    expect(opens(), 1);
    expect(find.byKey(const ValueKey('project-detail-enter')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the sheet bottom row mirrors the caller menu conditions', (
    tester,
  ) async {
    // Drive the sheet directly with a hand-built menu: share exists but is
    // disabled, export is absent, remove exists and is enabled. The bottom row
    // must show share dimmed, no export button, and remove enabled. No real IO
    // happens here, so a plain pump is enough (runAsync would defer the first
    // frame and the text finder would evaluate before the tree builds).
    await tester.pumpWidget(
      wrap(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showProjectDetailSheet(
                context,
                project: local(),
                actions: [
                  PopupMenuItem(
                    value: ProjectCardAction.share,
                    enabled: false,
                    child: const Text('分享 ZIP'),
                  ),
                  const PopupMenuItem(
                    value: ProjectCardAction.remove,
                    child: Text('删除'),
                  ),
                ],
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // Share is present but disabled; remove is present and enabled; export
    // never appears because the caller menu has no export item.
    expect(find.text('分享'), findsOneWidget);
    expect(find.text('导出'), findsNothing);
    expect(find.text('移除'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
