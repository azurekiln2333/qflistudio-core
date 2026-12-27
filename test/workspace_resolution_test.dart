import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/models/cloud_project.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/workspace/saved_workspace.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';

/// `WorkspaceStore.resolve` must split a cloud member that is registered but
/// has no local checkout (not downloaded) from a member that is gone from the
/// registry entirely (missing). The open flow offers different guidance for
/// each, so conflating them loses the distinction screens.md §1.1 requires.
void main() {
  late Directory root;
  late ProjectStore store;
  late WorkspaceStore workspaces;
  late CloudProjectScope scope;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('workspace-resolution-test-');
    store = ProjectStore(storageFile: File(p.join(root.path, 'projects.json')));
    await store.load();
    workspaces = WorkspaceStore(root: Directory(p.join(root.path, 'ws')));
    scope = CloudProjectScope(
      origin: 'https://cloud.example.com',
      accountId: 'acct-1',
    );
  });

  tearDown(() async {
    await workspaces.settle();
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<Project> registerLocal(String name) async {
    final dir = Directory(p.join(root.path, 'src', name));
    await dir.create(recursive: true);
    await File(p.join(dir.path, 'main.txt')).writeAsString('x');
    final result = await store.addExisting(dir.path);
    return result.project!;
  }

  /// Registers a cloud project whose local checkout [checkoutPath] does NOT
  /// exist — a real "not downloaded" cloud member.
  Future<Project> registerCloudNotDownloaded(String name) async {
    final generation = store.invalidateCloudRefresh(scope);
    final checkout = p.join(root.path, 'cloud-cache', name);
    final project = Project.create(
      name: name,
      path: checkout,
      cloudId: 'proj_$name',
      cloudOrigin: scope.origin,
      cloudAccountId: scope.accountId,
    );
    await store.mergeCloudProjects(
      [project],
      scope: scope,
      generation: generation,
    );
    return project;
  }

  SavedWorkspace buildWorkspace(List<WorkspaceMember> members) =>
      SavedWorkspace(
        id: 'ws_r',
        name: 'R',
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
        members: members,
      );

  test(
    'registered local member with existing dir resolves as openable',
    () async {
      final project = await registerLocal('dart');
      final ws = buildWorkspace([
        WorkspaceMember.fromProject(project, primary: true),
      ]);
      final resolution = await workspaces.resolve(ws, store);
      expect(resolution.projects, hasLength(1));
      expect(resolution.missing, isEmpty);
      expect(resolution.notDownloaded, isEmpty);
      expect(resolution.primary, project);
    },
  );

  test('member gone from registry resolves as missing', () async {
    final ws = buildWorkspace([
      const WorkspaceMember(
        projectId: 'gone',
        path: '/nope/gone',
        name: 'gone',
        primary: true,
      ),
    ]);
    final resolution = await workspaces.resolve(ws, store);
    expect(resolution.projects, isEmpty);
    expect(resolution.missing, hasLength(1));
    expect(resolution.notDownloaded, isEmpty);
  });

  test(
    'registered cloud member with no local checkout resolves as notDownloaded',
    () async {
      final cloud = await registerCloudNotDownloaded('cloudapp');
      final ws = buildWorkspace([
        WorkspaceMember.fromProject(cloud, primary: true),
      ]);
      final resolution = await workspaces.resolve(ws, store);
      expect(resolution.projects, isEmpty);
      expect(resolution.missing, isEmpty);
      expect(resolution.notDownloaded, hasLength(1));
      expect(resolution.notDownloaded.single.name, 'cloudapp');
    },
  );

  test(
    'local member whose dir was deleted resolves as missing, not notDownloaded',
    () async {
      final project = await registerLocal('temp');
      await Directory(project.path).delete(recursive: true);
      final ws = buildWorkspace([
        WorkspaceMember.fromProject(project, primary: true),
      ]);
      final resolution = await workspaces.resolve(ws, store);
      expect(resolution.missing, hasLength(1));
      expect(resolution.notDownloaded, isEmpty);
    },
  );

  test('mixed workspace splits openable / notDownloaded / missing', () async {
    final local = await registerLocal('localapp');
    final cloud = await registerCloudNotDownloaded('cloudapp');
    final ws = buildWorkspace([
      WorkspaceMember.fromProject(local, primary: true),
      WorkspaceMember.fromProject(cloud),
      const WorkspaceMember(
        projectId: 'gone',
        path: '/nope/gone',
        name: 'gone',
      ),
    ]);
    final resolution = await workspaces.resolve(ws, store);
    expect(resolution.projects.single.name, 'localapp');
    expect(resolution.notDownloaded.single.name, 'cloudapp');
    expect(resolution.missing.single.name, 'gone');
  });

  test(
    'primary stays the openable local project, not the cloud member',
    () async {
      final local = await registerLocal('keep');
      final cloud = await registerCloudNotDownloaded('cloudapp');
      final ws = buildWorkspace([
        WorkspaceMember.fromProject(local, primary: true),
        WorkspaceMember.fromProject(cloud),
      ]);
      final resolution = await workspaces.resolve(ws, store);
      expect(resolution.isEmpty, isFalse);
      expect(resolution.primary!.name, 'keep');
    },
  );

  test(
    'a cloud member whose checkout now exists opens like a local one',
    () async {
      final cloud = await registerCloudNotDownloaded('cloudapp');
      // Create the checkout directory afterwards: now downloaded.
      await Directory(cloud.path).create(recursive: true);
      final ws = buildWorkspace([
        WorkspaceMember.fromProject(cloud, primary: true),
      ]);
      final resolution = await workspaces.resolve(ws, store);
      expect(resolution.notDownloaded, isEmpty);
      expect(resolution.missing, isEmpty);
      expect(resolution.projects.single.name, 'cloudapp');
    },
  );
}
