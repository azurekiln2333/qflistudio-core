import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/workspace/saved_workspace.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';

/// The workspace three-dot menu (screens.md 1.1) needs rename / removeMembers /
/// setPrimary on the store. These round-trip the same atomic-write and
/// session-preservation rules as `save`.
void main() {
  late Directory temporary;
  late Directory metadata;
  late WorkspaceStore store;
  late Project first;
  late Project second;
  late Project third;
  late List<WorkspaceStore> stores;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('qfli_ws_members_');
    metadata = Directory(p.join(temporary.path, 'workspaces'));
    first = Project.create(name: 'First', path: p.join(temporary.path, 'a'));
    second = Project.create(name: 'Second', path: p.join(temporary.path, 'b'));
    third = Project.create(name: 'Third', path: p.join(temporary.path, 'c'));
    for (final project in [first, second, third]) {
      await Directory(project.path).create();
    }
    store = WorkspaceStore(root: metadata);
    stores = [store];
  });

  tearDown(() async {
    for (final instance in stores) {
      await instance.settle();
      instance.dispose();
    }
    await temporary.delete(recursive: true);
  });

  WorkspaceStore anotherStore() {
    final instance = WorkspaceStore(root: metadata);
    stores.add(instance);
    return instance;
  }

  Future<SavedWorkspace> seed() async {
    final result = await store.save(
      name: 'Workbench',
      members: [first, second, third],
      primary: first,
    );
    expect(result.error, isNull);
    return result.workspace!;
  }

  group('rename', () {
    test(
      'updates the name and bumps updatedAt, keeping members and session',
      () async {
        final original = await seed();
        final result = await store.rename(original.id, ' Renamed ');
        expect(result, isNotNull);
        expect(result!.name, 'Renamed');
        expect(result.members.map((m) => m.projectId), [
          first.id,
          second.id,
          third.id,
        ]);
        expect(result.primaryMember!.projectId, first.id);
        expect(result.createdAt, original.createdAt);
        expect(result.updatedAt.isAfter(original.updatedAt), isTrue);
        expect(store.byId(original.id)!.name, 'Renamed');
      },
    );

    test('rejects a duplicate name against the current disk state', () async {
      await seed();
      final other = await store.save(
        name: 'Taken',
        members: [second],
        primary: second,
      );
      final workspace = store.workspaces.firstWhere(
        (w) => w.name == 'Workbench',
      );
      final result = await store.rename(workspace.id, 'taken');
      expect(result, isNull);
      expect(store.byId(workspace.id)!.name, 'Workbench');
      expect(store.byId(other.workspace!.id)!.name, 'Taken');
    });

    test('rejects an empty name', () async {
      final original = await seed();
      final result = await store.rename(original.id, '   ');
      expect(result, isNull);
      expect(store.byId(original.id)!.name, 'Workbench');
    });

    test('returns null when the workspace is missing', () async {
      final result = await store.rename('ws_missing', 'Anything');
      expect(result, isNull);
    });
  });

  group('removeMembers', () {
    test(
      'removes members by path and keeps the primary when it survives',
      () async {
        final original = await seed();
        final result = await store.removeMembers(original.id, [second.path]);
        expect(result, isNotNull);
        expect(result!.members.map((m) => m.projectId), [first.id, third.id]);
        expect(result.primaryMember!.projectId, first.id);
        expect(store.byId(original.id)!.members, hasLength(2));
      },
    );

    test(
      'promotes the first surviving member when the primary is removed',
      () async {
        final original = await seed();
        final result = await store.removeMembers(original.id, [first.path]);
        expect(result, isNotNull);
        expect(result!.members.map((m) => m.projectId), [second.id, third.id]);
        expect(result.primaryMember!.projectId, second.id);
      },
    );

    test(
      'is a no-op when nothing matches, returning the current record',
      () async {
        final original = await seed();
        final result = await store.removeMembers(original.id, [
          p.join(temporary.path, 'missing'),
        ]);
        expect(result, isNotNull);
        expect(result!.members, hasLength(3));
      },
    );

    test(
      'returns null without writing when removal would empty the workspace',
      () async {
        final original = await seed();
        final result = await store.removeMembers(original.id, [
          first.path,
          second.path,
          third.path,
        ]);
        expect(result, isNull);
        expect(store.byId(original.id)!.members, hasLength(3));
      },
    );

    test('returns null when the workspace is missing', () async {
      final result = await store.removeMembers('ws_missing', [first.path]);
      expect(result, isNull);
    });
  });

  group('setPrimary', () {
    test('moves the primary flag to another member', () async {
      final original = await seed();
      final result = await store.setPrimary(original.id, third.path);
      expect(result, isNotNull);
      expect(result!.primaryMember!.projectId, third.id);
      expect(result.members.where((m) => m.primary).map((m) => m.projectId), [
        third.id,
      ]);
      expect(store.byId(original.id)!.primaryMember!.projectId, third.id);
    });

    test('matches by projectId as well as by path', () async {
      final original = await seed();
      final result = await store.setPrimary(original.id, second.id);
      expect(result, isNotNull);
      expect(result!.primaryMember!.projectId, second.id);
    });

    test(
      'returns the current record when the target is already primary',
      () async {
        final original = await seed();
        final result = await store.setPrimary(original.id, first.path);
        expect(result, isNotNull);
        expect(result!.primaryMember!.projectId, first.id);
        expect(result.updatedAt, original.updatedAt);
      },
    );

    test('returns null when the target is not a member', () async {
      final original = await seed();
      final result = await store.setPrimary(
        original.id,
        p.join(temporary.path, 'nope'),
      );
      expect(result, isNull);
      expect(store.byId(original.id)!.primaryMember!.projectId, first.id);
    });

    test('returns null when the workspace is missing', () async {
      final result = await store.setPrimary('ws_missing', first.path);
      expect(result, isNull);
    });
  });

  test('member edits are visible from another store after reload', () async {
    final original = await seed();
    await store.rename(original.id, 'Renamed');
    await store.setPrimary(original.id, second.path);
    await store.removeMembers(original.id, [third.path]);
    final other = anotherStore();
    await other.load();
    final reloaded = other.byId(original.id)!;
    expect(reloaded.name, 'Renamed');
    expect(reloaded.primaryMember!.projectId, second.id);
    expect(reloaded.members.map((m) => m.projectId), [first.id, second.id]);
  });

  test('primary fallback survives a fresh-store reload', () async {
    // Removing the primary falls back to the first surviving member. That
    // fallback must be written to disk, not only kept in memory: a store that
    // reads the file cold must resolve the same fallback primary.
    final original = await seed();
    await store.removeMembers(original.id, [first.path]);
    expect(store.byId(original.id)!.primaryMember!.projectId, second.id);
    final other = anotherStore();
    await other.load();
    final reloaded = other.byId(original.id)!;
    expect(reloaded.members.map((m) => m.projectId), [second.id, third.id]);
    expect(reloaded.primaryMember!.projectId, second.id);
    expect(reloaded.members.where((m) => m.primary).map((m) => m.projectId), [
      second.id,
    ]);
  });
}
