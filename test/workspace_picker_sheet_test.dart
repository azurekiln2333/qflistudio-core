import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/workspace/workspace_picker_sheet.dart';

/// Multi-select project picker used by 「合成工作区」: check local projects,
/// name the workspace, confirm. The sheet returns the picked projects plus the
/// chosen name; the caller runs the store save.
void main() {
  List<Project> projects() => [
    Project.create(name: '记账小本', path: '/data/a'),
    Project.create(name: '小博客', path: '/data/b'),
    Project.create(name: '工具箱', path: '/data/c'),
  ];

  Future<void> pump(
    WidgetTester tester, {
    List<Project>? available,
    Set<String>? preselected,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkspacePickerSheet(
            projects: available ?? projects(),
            preselectedPaths: preselected ?? const {},
          ),
        ),
      ),
    );
  }

  testWidgets('lists every local project with a checkbox', (tester) async {
    await pump(tester);
    expect(find.text('记账小本'), findsOneWidget);
    expect(find.text('小博客'), findsOneWidget);
    expect(find.text('工具箱'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNWidgets(3));
  });

  testWidgets('confirm needs a checked project and a non-empty name', (
    tester,
  ) async {
    await pump(tester);
    // Nothing checked, empty name: disabled.
    var button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '合成工作区'),
    );
    expect(button.onPressed, isNull);
    // Checked but still no name: the sheet requires both, so it stays disabled.
    await tester.tap(find.text('记账小本'));
    await tester.pump();
    button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '合成工作区'),
    );
    expect(button.onPressed, isNull);
    // A non-empty name on top of the selection enables confirm.
    await tester.enterText(find.byType(TextField), '桌面工具集');
    await tester.pump();
    button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '合成工作区'),
    );
    expect(button.onPressed, isNotNull);
  });

  testWidgets('confirm is disabled until the name is non-empty', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('记账小本'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '   ');
    await tester.pump();
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '合成工作区'),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('preselected projects start checked', (tester) async {
    final all = projects();
    await pump(tester, available: all, preselected: {all.first.path});
    final checkbox = tester.widget<CheckboxListTile>(
      find.byKey(ValueKey('workspace-picker-${all.first.path}')),
    );
    expect(checkbox.value, isTrue);
  });

  testWidgets('popping returns the checked projects and trimmed name', (
    tester,
  ) async {
    final all = projects();
    WorkspacePickerResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => FilledButton(
            onPressed: () async {
              result = await showWorkspacePickerSheet(
                context,
                projects: all,
                preselectedPaths: {all.first.path},
              );
            },
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('小博客'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '  桌面工具集  ');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '合成工作区'));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.name, '桌面工具集');
    expect(result!.projects.map((p) => p.name), ['记账小本', '小博客']);
  });

  testWidgets('cancel returns null', (tester) async {
    WorkspacePickerResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => FilledButton(
            onPressed: () async {
              result = await showWorkspacePickerSheet(
                context,
                projects: projects(),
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
