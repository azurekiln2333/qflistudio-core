// Tap-routing tests for ProjectCard. They lock the plain-click and
// unselectable-row semantics without opening the editor: no navigation, only
// which callback fires. Do not run locally.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/widgets/project_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Project local() => Project.create(
    name: 'Reading notes',
    path: '/storage/reading',
    favorite: false,
    language: 'Dart',
  );

  /// Mounts a bare row and counts which callbacks fire. No export/share
  /// callbacks are passed so the card never probes the file system.
  Future<_TapLog> mount(
    WidgetTester tester,
    Project project, {
    bool selectionMode = false,
    bool selected = false,
    bool selectable = true,
    bool home = false,
  }) {
    final log = _TapLog();
    return tester
        .pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 360,
                  child: ProjectCard(
                    project: project,
                    home: home,
                    onOpen: () => log.opens++,
                    onRemove: () => log.removes++,
                    selectionMode: selectionMode,
                    selected: selected,
                    onToggleSelect: selectable ? () => log.toggles++ : null,
                    onLongPress: () => log.longPresses++,
                  ),
                ),
              ),
            ),
          ),
        )
        .then((_) => log);
  }

  testWidgets('plain tap with selection off only calls onOpen', (tester) async {
    final log = await mount(tester, local());
    await tester.pump();

    await tester.tap(find.text('Reading notes'));
    await tester.pump();

    expect(log.opens, 1);
    expect(log.toggles, 0);
    expect(log.longPresses, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ctrl+tap on an unselectable row still only calls onOpen', (
    tester,
  ) async {
    // onToggleSelect == null means the row cannot join a selection (a cloud
    // project). A Ctrl+tap must not route into the enter-selection callback;
    // it falls through to opening the project.
    final log = await mount(tester, local(), selectable: false);
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(find.text('Reading notes'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(log.opens, 1);
    expect(log.toggles, 0);
    expect(log.longPresses, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('plain tap in selection mode calls onToggleSelect, not onOpen', (
    tester,
  ) async {
    final log = await mount(tester, local(), selectionMode: true);
    await tester.pump();

    await tester.tap(find.text('Reading notes'));
    await tester.pump();

    expect(log.toggles, 1);
    expect(log.opens, 0);
    expect(log.longPresses, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ctrl+tap on a selectable row enters selection, not onOpen', (
    tester,
  ) async {
    // Complements the acceptance: the first Ctrl+click reuses the long-press
    // enter-selection callback instead of opening the project.
    final log = await mount(tester, local());
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(find.text('Reading notes'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(log.longPresses, 1);
    expect(log.opens, 0);
    expect(log.toggles, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('holding the second line of a home row enters selection', (
    tester,
  ) async {
    // The line carries a hover hint, which must not take the long press.
    final log = await mount(tester, local(), home: true);
    await tester.pump();

    await tester.longPress(find.byKey(const ValueKey('project-card-summary')));
    await tester.pump();

    expect(log.longPresses, 1);
    expect(log.opens, 0);
    expect(tester.takeException(), isNull);
  });
}

class _TapLog {
  int opens = 0;
  int removes = 0;
  int toggles = 0;
  int longPresses = 0;
}
