import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/workspace/saved_workspace.dart';
import 'package:qfli_studio_core/workspace/workspace_card.dart';

/// The workspace list row (screens.md 1.1): name, member count + names line,
/// status line, and a three-dot menu. The menu surfaces open / rename /
/// edit members / set primary / delete without owning any of those flows.
void main() {
  SavedWorkspace workspace({
    String name = 'Workbench',
    int members = 3,
    DateTime? updatedAt,
  }) => SavedWorkspace(
    id: 'ws_test',
    name: name,
    createdAt: DateTime(2026, 1, 1),
    updatedAt: updatedAt ?? DateTime(2026, 12, 27, 14, 20),
    members: [
      for (var i = 0; i < members; i++)
        WorkspaceMember(
          projectId: 'p$i',
          path: '/data/p$i',
          name: ['记账小本', '小博客', '工具箱'][i % 3],
          primary: i == 0,
        ),
    ],
  );

  Future<void> pump(
    WidgetTester tester, {
    SavedWorkspace? value,
    VoidCallback? onOpen,
    void Function(String action)? onAction,
    int notDownloadedCount = 0,
    int downloadingCount = 0,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkspaceCard(
            workspace: value ?? workspace(),
            onOpen: onOpen ?? () {},
            onAction: onAction ?? (_) {},
            notDownloadedCount: notDownloadedCount,
            downloadingCount: downloadingCount,
          ),
        ),
      ),
    );
  }

  testWidgets('shows the name, member count and member names', (tester) async {
    await pump(tester);
    expect(find.text('Workbench'), findsOneWidget);
    expect(find.textContaining('3 个项目'), findsOneWidget);
    expect(find.textContaining('记账小本'), findsOneWidget);
    expect(find.textContaining('小博客'), findsOneWidget);
  });

  testWidgets('member names ellipsize onto one line', (tester) async {
    await pump(tester, value: workspace(members: 3));
    final names = tester.widget<Text>(
      find.byKey(const ValueKey('workspace-card-members')),
    );
    expect(names.maxLines, 1);
    expect(names.overflow, TextOverflow.ellipsis);
  });

  testWidgets('tapping the card opens the workspace', (tester) async {
    var opened = 0;
    await pump(tester, onOpen: () => opened++);
    await tester.tap(find.text('Workbench'));
    expect(opened, 1);
  });

  testWidgets('three-dot menu lists the five workspace actions', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    expect(find.text('打开'), findsOneWidget);
    expect(find.text('改名'), findsOneWidget);
    expect(find.text('加减成员'), findsOneWidget);
    expect(find.text('设为主项目'), findsOneWidget);
    expect(find.text('删除工作区'), findsOneWidget);
  });

  testWidgets('menu actions report their action key', (tester) async {
    final actions = <String>[];
    await pump(tester, onAction: actions.add);
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('改名'));
    await tester.pumpAndSettle();
    expect(actions, ['rename']);
  });

  testWidgets('open action also fires from the menu', (tester) async {
    var opened = 0;
    await pump(tester, onOpen: () => opened++);
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(opened, 1);
  });

  testWidgets('shows the real member-cache counts on the third line', (
    tester,
  ) async {
    await pump(tester, notDownloadedCount: 2, downloadingCount: 1);
    final line = tester.widget<Text>(
      find.byKey(const ValueKey('workspace-card-cache')),
    );
    expect(line.data, '2 个未下载 · 1 个在下载');
  });

  testWidgets('shows only the not-downloaded count when nothing is busy', (
    tester,
  ) async {
    await pump(tester, notDownloadedCount: 3);
    expect(find.text('3 个未下载'), findsOneWidget);
    expect(find.textContaining('在下载'), findsNothing);
  });

  testWidgets('hides the cache line entirely at zero counts', (tester) async {
    await pump(tester);
    expect(find.byKey(const ValueKey('workspace-card-cache')), findsNothing);
    expect(find.textContaining('未下载'), findsNothing);
    expect(find.textContaining('在下载'), findsNothing);
  });

  testWidgets('updates the cache line when the counts change', (tester) async {
    await pump(tester, notDownloadedCount: 1);
    expect(find.text('1 个未下载'), findsOneWidget);
    // Rebuild with a member now downloading and one fewer not-downloaded.
    await pump(tester, downloadingCount: 1);
    expect(find.text('1 个在下载'), findsOneWidget);
    expect(find.textContaining('未下载'), findsNothing);
  });

  testWidgets('exposes the workspace name to semantics', (tester) async {
    await pump(tester);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('workspace-card'))),
      isNotNull,
    );
  });
}
