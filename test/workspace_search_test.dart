import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/workspace/saved_workspace.dart';
import 'package:qfli_studio_core/workspace/saved_workspaces_tab.dart';
import 'package:qfli_studio_core/workspace/workspace_card.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';

/// The workspace list search (screens.md §1.1 搜索: while the workspace
/// segment is selected, search matches the workspace name and member names)
/// and the 200% text-scale fallback (screens.md §1 放不下时: the trailing
/// button drops below the row).
void main() {
  late _Fixture fixture;

  setUp(() async {
    fixture = await _Fixture.create();
  });

  tearDown(() {
    fixture.dispose();
  });

  Future<void> pumpUntil(WidgetTester tester, bool Function() done) async {
    for (var attempt = 0; attempt < 60; attempt++) {
      if (done()) return;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  testWidgets('search by workspace name narrows the list', (tester) async {
    await tester.runAsync(() async {
      await fixture.seed('Workbench');
      await fixture.seed('Side Projects');
    });
    await fixture.mount(tester, query: 'work');
    await pumpUntil(tester, () => find.text('Workbench').evaluate().isNotEmpty);
    expect(find.text('Workbench'), findsOneWidget);
    expect(find.text('Side Projects'), findsNothing);
  });

  testWidgets('search by member name finds the workspace', (tester) async {
    // The query matches a member name, not the workspace name.
    await tester.runAsync(() async {
      await fixture.seed('Workbench');
    });
    await fixture.mount(tester, query: 'cpp');
    await pumpUntil(tester, () => find.text('Workbench').evaluate().isNotEmpty);
    expect(find.text('Workbench'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('workspace-card-members')),
      findsOneWidget,
    );
  });

  testWidgets('search is case-insensitive', (tester) async {
    await tester.runAsync(() async {
      await fixture.seed('Workbench');
    });
    await fixture.mount(tester, query: 'WORKBENCH');
    await pumpUntil(tester, () => find.text('Workbench').evaluate().isNotEmpty);
    expect(find.text('Workbench'), findsOneWidget);
  });

  testWidgets('no match shows the empty-search prompt, not the new button', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await fixture.seed('Workbench');
    });
    await fixture.mount(tester, query: 'zzz-no-such');
    await pumpUntil(
      tester,
      () => find
          .byKey(const ValueKey('workspace-search-empty'))
          .evaluate()
          .isNotEmpty,
    );
    expect(
      find.byKey(const ValueKey('workspace-search-empty')),
      findsOneWidget,
    );
    expect(find.text('没有叫「zzz-no-such」的工作区'), findsOneWidget);
    // The trailing 新建工作区 button is hidden while a query filters the list.
    expect(find.text('新建工作区'), findsNothing);
  });

  testWidgets('empty query shows every workspace and the new button', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await fixture.seed('Workbench');
    });
    await fixture.mount(tester, query: '');
    await pumpUntil(tester, () => find.text('Workbench').evaluate().isNotEmpty);
    expect(find.text('Workbench'), findsOneWidget);
    expect(find.text('新建工作区'), findsOneWidget);
  });

  testWidgets('at 200% text scale the menu drops below the name block', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await fixture.seed('Workbench');
    });
    // Mount directly with a 2.0 text scaler rather than the default.
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: SavedWorkspacesTab(
              store: fixture.store,
              auth: fixture.auth,
              settings: fixture.settings,
              workspaceStore: fixture.workspaceStore,
            ),
          ),
        ),
      ),
    );
    await pumpUntil(tester, () => find.text('Workbench').evaluate().isNotEmpty);
    expect(find.text('Workbench'), findsOneWidget);
    expect(find.byIcon(Icons.more_vert), findsOneWidget);
    // The menu is laid out below the name block: its vertical position is
    // strictly greater than the members line's bottom edge.
    final menuTop = tester.getTopLeft(find.byIcon(Icons.more_vert)).dy;
    final membersBottom = tester
        .getRect(find.byKey(const ValueKey('workspace-card-members')))
        .bottom;
    expect(
      menuTop,
      greaterThan(membersBottom),
      reason: 'at 200% the three-dot menu must drop below the name block',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('below the threshold the menu stays on the row end', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await fixture.seed('Workbench');
    });
    await fixture.mount(tester);
    await pumpUntil(tester, () => find.text('Workbench').evaluate().isNotEmpty);
    // Default scale is 1.0: the menu sits to the right of the name block, so
    // its left edge is to the right of the members line's right edge.
    final menuLeft = tester.getTopLeft(find.byIcon(Icons.more_vert)).dx;
    final membersRight = tester
        .getRect(find.byKey(const ValueKey('workspace-card-members')))
        .right;
    expect(menuLeft, greaterThan(membersRight));
    expect(tester.takeException(), isNull);
  });

  testWidgets('WorkspaceCard keeps the single corner radius', (tester) async {
    // Regression: the card must keep QfliTokens.radius (8) and no gradient or
    // second radius. The card subtree holds more than one Material (the row's
    // own plus the menu button's), so match the one that carries a borderRadius
    // instead of asking the descendant finder for a single Material.
    await tester.runAsync(() async {
      await fixture.seed('Workbench');
    });
    await fixture.mount(tester);
    await pumpUntil(tester, () => find.text('Workbench').evaluate().isNotEmpty);
    final materials = tester.widgetList<Material>(
      find.descendant(
        of: find.byType(WorkspaceCard).first,
        matching: find.byWidgetPredicate(
          (widget) => widget is Material && widget.borderRadius != null,
        ),
      ),
    );
    expect(materials, isNotEmpty);
    // All corners use the same single radius (8). No stadium/circle shape.
    expect(materials.first.borderRadius, BorderRadius.circular(8));
  });
}

class _Fixture {
  _Fixture(this.directory, this.store, this.workspaceStore);

  final Directory directory;
  final ProjectStore store;
  final WorkspaceStore workspaceStore;
  final auth = AuthStore();
  final settings = SettingsStore();

  static Future<_Fixture> create() async {
    final directory = await Directory.systemTemp.createTemp('qfli_ws_search_');
    for (final name in ['dart', 'cpp']) {
      Directory(p.join(directory.path, name)).createSync(recursive: true);
      File(p.join(directory.path, name, 'main.dart')).writeAsStringSync('x');
    }
    final registry = File(p.join(directory.path, 'projects.json'))
      ..writeAsStringSync('{"projects": []}');
    final store = ProjectStore(storageFile: registry);
    await store.load();
    await store.addExisting(p.join(directory.path, 'dart'));
    await store.addExisting(p.join(directory.path, 'cpp'));
    final workspaceStore = WorkspaceStore(
      root: Directory(p.join(directory.path, 'workspaces')),
    );
    await workspaceStore.load();
    return _Fixture(directory, store, workspaceStore);
  }

  Future<SavedWorkspace> seed(String name) async {
    final dart = store.projects.singleWhere(
      (project) => project.name == 'dart',
    );
    final cpp = store.projects.singleWhere((project) => project.name == 'cpp');
    final result = await workspaceStore.save(
      name: name,
      members: [dart, cpp],
      primary: dart,
    );
    return result.workspace!;
  }

  Future<void> mount(WidgetTester tester, {String query = ''}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SavedWorkspacesTab(
            store: store,
            auth: auth,
            settings: settings,
            workspaceStore: workspaceStore,
            searchQuery: query,
          ),
        ),
      ),
    );
  }

  void dispose() {
    auth.dispose();
    settings.dispose();
  }
}
