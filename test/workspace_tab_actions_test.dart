import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/models/cloud_project.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/services/cloud_cache_service.dart';
import 'package:qfli_studio_core/services/cloud_project_actions.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/workspace/saved_workspace.dart';
import 'package:qfli_studio_core/workspace/saved_workspaces_tab.dart';
import 'package:qfli_studio_core/workspace/workspace_member_editor.dart';
import 'package:qfli_studio_core/workspace/workspace_picker_sheet.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';

/// The workspace tab's three-dot menu must run the real store operations
/// (screens.md 1.1): rename, edit members, set primary, delete. These tests
/// seed a workspace on disk and drive the menu end to end.
void main() {
  late _Fixture fixture;

  setUp(() async {
    fixture = await _Fixture.create();
  });

  tearDown(() {
    fixture.dispose();
  });

  testWidgets('rename updates the stored workspace name', (tester) async {
    final workspace = (await tester.runAsync(fixture.seed))!;
    await fixture.mount(tester);
    await tester.tap(find.byIcon(Icons.more_vert).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('改名'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '新名字');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    for (var attempt = 0; attempt < 60; attempt++) {
      if (fixture.workspaceStore.byId(workspace.id)?.name == '新名字') break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(fixture.workspaceStore.byId(workspace.id)!.name, '新名字');
  });

  testWidgets('set primary moves the flag to another member', (tester) async {
    final workspace = (await tester.runAsync(fixture.seed))!;
    await fixture.mount(tester);
    await tester.tap(find.byIcon(Icons.more_vert).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('设为主项目'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('cpp').last);
    await tester.pumpAndSettle();
    for (var attempt = 0; attempt < 60; attempt++) {
      final current = fixture.workspaceStore.byId(workspace.id);
      if (current?.primaryMember?.name == 'cpp') break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(
      fixture.workspaceStore.byId(workspace.id)!.primaryMember!.name,
      'cpp',
    );
  });

  testWidgets('edit members removes an unchecked member', (tester) async {
    final workspace = (await tester.runAsync(fixture.seed))!;
    await fixture.mount(tester);
    await tester.tap(find.byIcon(Icons.more_vert).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('加减成员'));
    await tester.pumpAndSettle();
    // Uncheck 'cpp', then confirm.
    await tester.tap(find.text('cpp'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '应用'));
    for (var attempt = 0; attempt < 60; attempt++) {
      final current = fixture.workspaceStore.byId(workspace.id);
      if (current != null && current.members.length == 1) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(fixture.workspaceStore.byId(workspace.id)!.members, hasLength(1));
    expect(
      fixture.workspaceStore.byId(workspace.id)!.members.single.name,
      'dart',
    );
  });

  testWidgets('edit members adds a checked registered project', (tester) async {
    final workspace = (await tester.runAsync(fixture.seed))!;
    // Register a third project so the editor can add it.
    await tester.runAsync(() async {
      final dir = Directory(p.join(fixture.directory.path, 'go'));
      dir.createSync(recursive: true);
      File(p.join(dir.path, 'main.go')).writeAsStringSync('x');
      await fixture.store.addExisting(dir.path);
    });
    await fixture.mount(tester);
    await tester.tap(find.byIcon(Icons.more_vert).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('加减成员'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '应用'));
    for (var attempt = 0; attempt < 60; attempt++) {
      final current = fixture.workspaceStore.byId(workspace.id);
      if (current != null && current.members.length == 3) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    final members = fixture.workspaceStore.byId(workspace.id)!.members;
    expect(members, hasLength(3));
    expect(members.map((m) => m.name), containsAll(['dart', 'cpp', 'go']));
    expect(
      fixture.workspaceStore.byId(workspace.id)!.primaryMember!.name,
      'dart',
    );
  });

  testWidgets(
    'opening a workspace with a not-downloaded member shows guidance',
    (tester) async {
      // Seed a workspace whose second member is a registered cloud project with
      // no local checkout (not downloaded), plus one openable local member.
      final workspace = (await tester.runAsync(() async {
        final dart = fixture.first;
        final scope = CloudProjectScope(
          origin: 'https://cloud.example.com',
          accountId: 'acct-1',
        );
        final gen = fixture.store.invalidateCloudRefresh(scope);
        final cloud = Project.create(
          name: 'cloud-app',
          path: p.join(fixture.directory.path, 'cloud-cache', 'cloud-app'),
          cloudId: 'proj_cloudapp',
          cloudOrigin: scope.origin,
          cloudAccountId: scope.accountId,
        );
        await fixture.store.mergeCloudProjects(
          [cloud],
          scope: scope,
          generation: gen,
        );
        final saved = await fixture.workspaceStore.save(
          name: 'Mixed',
          members: [dart, cloud],
          primary: dart,
        );
        return saved.workspace!;
      }))!;
      await fixture.mount(tester, waitFor: 'Mixed');
      await tester.tap(find.byKey(ValueKey('workspace-${workspace.id}')));
      // resolve() performs real filesystem IO; let the event loop finish it,
      // then pump so the guidance dialog builds.
      for (var attempt = 0; attempt < 80; attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (find.text('有成员没下载').evaluate().isNotEmpty) break;
      }
      expect(find.text('有成员没下载'), findsOneWidget);
      expect(find.textContaining('cloud-app'), findsWidgets);
      expect(find.text('下载后打开'), findsOneWidget);
      expect(find.text('先开已有的'), findsOneWidget);
    },
  );

  testWidgets('partial download failure preserves successes and offers retry', (
    tester,
  ) async {
    // Two not-downloaded cloud members; the first downloads, the second fails.
    final workspace = (await tester.runAsync(() async {
      final dart = fixture.first;
      final scope = CloudProjectScope(
        origin: 'https://cloud.example.com',
        accountId: 'acct-1',
      );
      final gen = fixture.store.invalidateCloudRefresh(scope);
      final cloudA = Project.create(
        name: 'cloud-a',
        path: p.join(fixture.directory.path, 'cloud-cache', 'cloud-a'),
        cloudId: 'proj_a',
        cloudOrigin: scope.origin,
        cloudAccountId: scope.accountId,
      );
      final cloudB = Project.create(
        name: 'cloud-b',
        path: p.join(fixture.directory.path, 'cloud-cache', 'cloud-b'),
        cloudId: 'proj_b',
        cloudOrigin: scope.origin,
        cloudAccountId: scope.accountId,
      );
      await fixture.store.mergeCloudProjects(
        [cloudA, cloudB],
        scope: scope,
        generation: gen,
      );
      final saved = await fixture.workspaceStore.save(
        name: 'Partial',
        members: [dart, cloudA, cloudB],
        primary: dart,
      );
      return saved.workspace!;
    }))!;
    // Override the downloader: cloud-a caches, cloud-b reports failed. A tiny
    // delay lets the live progress dialog build before each download resolves.
    fixture.downloadOverride = (project) async {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      if (project.name == 'cloud-a') {
        return const CloudCacheStatus(phase: CloudCachePhase.cached);
      }
      return const CloudCacheStatus(
        phase: CloudCachePhase.failed,
        error: '网络中断',
      );
    };
    await fixture.mount(tester, waitFor: 'Partial');
    await tester.tap(find.byKey(ValueKey('workspace-${workspace.id}')));
    for (var attempt = 0; attempt < 80; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (find.text('有成员没下载').evaluate().isNotEmpty) break;
    }
    // Choose 下载后打开: the live progress dialog appears while downloading.
    await tester.tap(find.text('下载后打开'));
    for (var attempt = 0; attempt < 80; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (find.text('正在下载成员').evaluate().isNotEmpty) break;
    }
    expect(find.text('正在下载成员'), findsOneWidget);
    // The override path has no live cache, so no count is ever fabricated.
    expect(find.text('正在下载…'), findsOneWidget);
    // One succeeds, one fails -> partial-failure dialog.
    for (var attempt = 0; attempt < 80; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (find.text('有成员没下完').evaluate().isNotEmpty) break;
    }
    expect(find.text('有成员没下完'), findsOneWidget);
    expect(find.textContaining('cloud-b'), findsWidgets);
    expect(find.textContaining('已下载 1 个，会保留'), findsOneWidget);
    expect(find.textContaining('网络中断'), findsOneWidget);
    expect(find.text('重试没下完的'), findsOneWidget);
  });

  testWidgets('all-missing re-add opens the member editor and keeps members', (
    tester,
  ) async {
    // Seed a two-member local workspace, then delete both project directories:
    // resolve() now reports every member missing, so opening shows the
    // all-missing prompt. The projects stay registered (local, not cloud), so
    // the member editor still lists them.
    final workspace = (await tester.runAsync(() async {
      final saved = await fixture.seed();
      Directory(
        p.join(fixture.directory.path, 'dart'),
      ).deleteSync(recursive: true);
      Directory(
        p.join(fixture.directory.path, 'cpp'),
      ).deleteSync(recursive: true);
      return saved;
    }))!;
    await fixture.mount(tester);
    await tester.tap(find.byKey(ValueKey('workspace-${workspace.id}')));
    // resolve() runs real filesystem IO; let it finish so the prompt builds.
    for (var attempt = 0; attempt < 80; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (find.text('无法打开工作区').evaluate().isNotEmpty) break;
    }
    expect(find.text('无法打开工作区'), findsOneWidget);
    expect(find.text('重新添加'), findsOneWidget);

    await tester.tap(find.text('重新添加'));
    await tester.pumpAndSettle();

    // Re-add reuses the existing member editor, exactly one instance.
    expect(find.byType(WorkspaceMemberEditor), findsOneWidget);
    expect(find.text('加减成员'), findsOneWidget);

    // Both existing members stay selected in the editor (the record's
    // membership is untouched by re-adding).
    for (final member in workspace.members) {
      final tile = tester.widget<CheckboxListTile>(
        find.byKey(ValueKey('workspace-member-editor-${member.path}')),
      );
      expect(tile.value, isTrue, reason: '${member.name} must stay selected');
    }

    // No file operation: the deleted project directories are not recreated,
    // and the workspace record keeps its two members.
    expect(
      Directory(p.join(fixture.directory.path, 'dart')).existsSync(),
      isFalse,
    );
    expect(
      Directory(p.join(fixture.directory.path, 'cpp')).existsSync(),
      isFalse,
    );
    expect(fixture.workspaceStore.byId(workspace.id)!.members, hasLength(2));
    final workspaceFiles = Directory(
      p.join(fixture.directory.path, 'workspaces'),
    ).listSync().whereType<File>().where((file) => file.path.endsWith('.json'));
    expect(workspaceFiles, hasLength(1));
  });

  testWidgets('delete removes the record after confirmation', (tester) async {
    final workspace = (await tester.runAsync(fixture.seed))!;
    await fixture.mount(tester);
    await tester.tap(find.byIcon(Icons.more_vert).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除工作区'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除记录'));
    for (var attempt = 0; attempt < 60; attempt++) {
      if (fixture.workspaceStore.byId(workspace.id) == null) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(fixture.workspaceStore.byId(workspace.id), isNull);
  });

  testWidgets(
    'workspace with a not-downloaded cloud member shows the real count',
    (tester) async {
      // A workspace whose one cloud member has no local checkout: the summary
      // line must report the real not-downloaded count from the filesystem.
      await tester.runAsync(() async {
        final dart = fixture.first;
        final scope = CloudProjectScope(
          origin: 'https://cloud.example.com',
          accountId: 'acct-1',
        );
        final gen = fixture.store.invalidateCloudRefresh(scope);
        final cloud = Project.create(
          name: 'cloud-app',
          path: p.join(fixture.directory.path, 'cloud-cache', 'cloud-app'),
          cloudId: 'proj_cloudapp',
          cloudOrigin: scope.origin,
          cloudAccountId: scope.accountId,
        );
        await fixture.store.mergeCloudProjects(
          [cloud],
          scope: scope,
          generation: gen,
        );
        await fixture.workspaceStore.save(
          name: 'Mixed',
          members: [dart, cloud],
          primary: dart,
        );
      });
      await fixture.mount(tester, waitFor: 'Mixed');
      // The summary line appears after the background filesystem resolve.
      for (var attempt = 0; attempt < 80; attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (find.text('1 个未下载').evaluate().isNotEmpty) break;
      }
      expect(find.text('1 个未下载'), findsOneWidget);
    },
  );

  testWidgets('local-only workspace shows no cache status line', (
    tester,
  ) async {
    // The seeded workspace has two local members and no cloud member, so no
    // resolve runs and no cache line is ever shown.
    await tester.runAsync(fixture.seed);
    await fixture.mount(tester);
    for (var attempt = 0; attempt < 40; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.byKey(const ValueKey('workspace-card-cache')), findsNothing);
    expect(find.textContaining('个未下载'), findsNothing);
  });

  testWidgets('busy cloud member shows the real in-download count', (
    tester,
  ) async {
    // Inject an isolated CloudCacheService that reports one member busy. The
    // card's third line must show the real in-download count.
    final busyCache = _FakeBusyCache();
    fixture.cacheOverride = busyCache;
    await tester.runAsync(() async {
      final dart = fixture.first;
      final scope = CloudProjectScope(
        origin: 'https://cloud.example.com',
        accountId: 'acct-1',
      );
      final gen = fixture.store.invalidateCloudRefresh(scope);
      final cloud = Project.create(
        name: 'cloud-busy',
        path: p.join(fixture.directory.path, 'cloud-cache', 'cloud-busy'),
        cloudId: 'proj_busy',
        cloudOrigin: scope.origin,
        cloudAccountId: scope.accountId,
      );
      await fixture.store.mergeCloudProjects(
        [cloud],
        scope: scope,
        generation: gen,
      );
      await fixture.workspaceStore.save(
        name: 'Busy',
        members: [dart, cloud],
        primary: dart,
      );
      busyCache.busyIds.add('proj_busy');
    });
    await fixture.mount(tester, waitFor: 'Busy');
    for (var attempt = 0; attempt < 80; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (find.textContaining('1 个在下载').evaluate().isNotEmpty) break;
    }
    expect(find.textContaining('1 个在下载'), findsOneWidget);
  });

  testWidgets('new workspace entry creates a workspace from picked projects', (
    tester,
  ) async {
    await tester.runAsync(fixture.seed);
    await fixture.mount(tester);
    await tester.tap(find.text('新建工作区'));
    await tester.pumpAndSettle();
    // The picker is a bottom sheet; check both projects inside it.
    final sheet = find.byType(WorkspacePickerSheet);
    await tester.tap(find.descendant(of: sheet, matching: find.text('dart')));
    await tester.pump();
    await tester.tap(find.descendant(of: sheet, matching: find.text('cpp')));
    await tester.pump();
    await tester.enterText(
      find.descendant(of: sheet, matching: find.byType(TextField)),
      '合成测试',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '合成工作区'));
    for (var attempt = 0; attempt < 60; attempt++) {
      if (fixture.workspaceStore.workspaces.any((w) => w.name == '合成测试')) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    final created = fixture.workspaceStore.workspaces.singleWhere(
      (w) => w.name == '合成测试',
    );
    expect(created.members, hasLength(2));
    expect(created.primaryMember!.name, 'dart');
  });
}

class _Fixture {
  _Fixture(
    this.directory,
    this.store,
    this.workspaceStore,
    this.first,
    this.second,
  );

  final Directory directory;
  final ProjectStore store;
  final WorkspaceStore workspaceStore;
  final Project first;
  final Project second;
  final auth = AuthStore();
  final settings = SettingsStore();
  Future<CloudCacheStatus> Function(Project project)? downloadOverride;
  CloudCacheService? cacheOverride;

  static Future<_Fixture> create() async {
    final directory = await Directory.systemTemp.createTemp('qfli_ws_actions_');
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
    return _Fixture(
      directory,
      store,
      workspaceStore,
      store.projects.singleWhere((project) => project.name == 'dart'),
      store.projects.singleWhere((project) => project.name == 'cpp'),
    );
  }

  Future<SavedWorkspace> seed() async {
    final result = await workspaceStore.save(
      name: 'Workbench',
      members: [first, second],
      primary: first,
    );
    return result.workspace!;
  }

  Future<void> mount(WidgetTester tester, {String? waitFor}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SavedWorkspacesTab(
            store: store,
            auth: auth,
            settings: settings,
            workspaceStore: workspaceStore,
            downloadOverride: downloadOverride,
            cacheOverride: cacheOverride,
          ),
        ),
      ),
    );
    final target = waitFor ?? 'Workbench';
    for (var attempt = 0; attempt < 60; attempt++) {
      if (find.text(target).evaluate().isNotEmpty) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text(target), findsOneWidget);
  }

  void dispose() {
    auth.dispose();
    settings.dispose();
  }
}

/// An isolated [CloudCacheService] whose busy set the test controls directly,
/// so the in-download count can be driven without the global static instance
/// or a network. Busy membership is keyed by cloud id only; the tab derives
/// the scope from each member, and the fake ignores it.
class _FakeBusyCache extends CloudCacheService {
  final Set<String> busyIds = {};

  @override
  bool isBusy(CloudProjectScope scope, String id) => busyIds.contains(id);
}
