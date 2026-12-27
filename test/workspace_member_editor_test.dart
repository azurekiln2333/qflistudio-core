import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/workspace/saved_workspace.dart';
import 'package:qfli_studio_core/workspace/workspace_member_editor.dart';

/// Full member editor (screens.md 1.1 三个点「加减成员」): lists every
/// registered local project; checked means it belongs to the workspace. The
/// primary member is always checked and disabled. Confirming returns the
/// add/remove delta; the caller runs the store calls.
void main() {
  List<Project> registered() => [
    Project.create(name: 'dart', path: '/data/dart'),
    Project.create(name: 'cpp', path: '/data/cpp'),
    Project.create(name: 'rust', path: '/data/rust'),
    Project.create(name: 'cloud-app', path: '/data/cloud', cloudId: 'proj_1'),
  ];

  SavedWorkspace workspace() => SavedWorkspace(
    id: 'ws_1',
    name: 'Workbench',
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 12, 27),
    members: const [
      WorkspaceMember(
        projectId: 'p-dart',
        path: '/data/dart',
        name: 'dart',
        primary: true,
      ),
      WorkspaceMember(projectId: 'p-cpp', path: '/data/cpp', name: 'cpp'),
    ],
  );

  Future<void> pump(
    WidgetTester tester, {
    List<Project>? available,
    SavedWorkspace? value,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkspaceMemberEditor(
            workspace: value ?? workspace(),
            projects: available ?? registered(),
          ),
        ),
      ),
    );
  }

  testWidgets('lists every registered local project', (tester) async {
    await pump(tester);
    expect(find.text('dart'), findsOneWidget);
    expect(find.text('cpp'), findsOneWidget);
    expect(find.text('rust'), findsOneWidget);
  });

  testWidgets('cloud projects are excluded from the list', (tester) async {
    await pump(tester, available: registered());
    expect(find.text('cloud-app'), findsNothing);
  });

  testWidgets('current members start checked, non-members unchecked', (
    tester,
  ) async {
    await pump(tester);
    CheckboxListTile tile(String path) => tester.widget<CheckboxListTile>(
      find.byKey(ValueKey('workspace-member-editor-$path')),
    );
    expect(tile('/data/dart').value, isTrue);
    expect(tile('/data/cpp').value, isTrue);
    expect(tile('/data/rust').value, isFalse);
  });

  testWidgets('primary member is checked and disabled', (tester) async {
    await pump(tester);
    final tile = tester.widget<CheckboxListTile>(
      find.byKey(const ValueKey('workspace-member-editor-/data/dart')),
    );
    expect(tile.value, isTrue);
    expect(tile.onChanged, isNull);
  });

  testWidgets('confirm reports only the delta: added and removed paths', (
    tester,
  ) async {
    MemberEditResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => FilledButton(
            onPressed: () async {
              result = await showWorkspaceMemberEditor(
                context,
                workspace: workspace(),
                projects: registered(),
              );
            },
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    // Add rust, remove cpp.
    await tester.tap(find.text('rust'));
    await tester.pump();
    await tester.tap(find.text('cpp'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '应用'));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.added, ['/data/rust']);
    expect(result!.removed, ['/data/cpp']);
  });

  testWidgets('confirm with no change reports empty delta', (tester) async {
    MemberEditResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => FilledButton(
            onPressed: () async {
              result = await showWorkspaceMemberEditor(
                context,
                workspace: workspace(),
                projects: registered(),
              );
            },
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '应用'));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.added, isEmpty);
    expect(result!.removed, isEmpty);
  });

  testWidgets('cancel returns null', (tester) async {
    MemberEditResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => FilledButton(
            onPressed: () async {
              result = await showWorkspaceMemberEditor(
                context,
                workspace: workspace(),
                projects: registered(),
              );
            },
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });
}
