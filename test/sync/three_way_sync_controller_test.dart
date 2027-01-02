import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/remote_control/models/protocol.dart';
import 'package:qfli_studio_core/sync/cloud_sync_manifest.dart';
import 'package:qfli_studio_core/sync/device_file_port.dart';
import 'package:qfli_studio_core/sync/sync_ignore.dart';
import 'package:qfli_studio_core/sync/three_way_sync_controller.dart';
import 'package:qfli_studio_core/sync/three_way_sync_state.dart';

void main() {
  late Directory tempDir;
  late Directory workspace;
  late CloudSyncManifestStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('qfli-3way-sync-test-');
    workspace = Directory(p.join(tempDir.path, 'files'));
    await workspace.create(recursive: true);
    store = CloudSyncManifestStore(
      manifestPath: p.join(tempDir.path, CloudSyncManifestStore.fileName),
    );
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<void> writeLocal(String relative, String content) async {
    final file = File(p.join(workspace.path, p.joinAll(relative.split('/'))));
    await file.parent.create(recursive: true);
    await file.writeAsString(content, flush: true);
  }

  Future<String> readLocal(String relative) => File(
    p.join(workspace.path, p.joinAll(relative.split('/'))),
  ).readAsString();

  test(
    'tracks local changes across restart and pushes to cloud with progress',
    () async {
      final cloud = _FakeCloudPort(<String, List<int>>{});
      final controller1 = ThreeWaySyncController(
        workspaceDir: workspace.path,
        manifestStore: store,
        cloudPort: cloud,
      );

      await writeLocal('lib/main.dart', 'void main() {}');
      await writeLocal('pubspec.yaml', 'name: demo');

      final localState = await controller1.refreshLocalState();
      expect(localState.phase, ThreeWaySyncPhase.localChangesPending);
      expect(localState.localDiff.added, hasLength(2));

      final progressHistory = <ThreeWaySyncProgress>[];
      controller1.addListener(() {
        final p = controller1.state.progress;
        if (p != null) progressHistory.add(p);
      });

      final synced = await controller1.syncWithCloud();
      expect(synced.phase, ThreeWaySyncPhase.synced);
      expect(synced.revision, 1);
      expect(synced.hasUnsyncedLocalChanges, isFalse);
      expect(
        progressHistory.any((p) => p.doneFiles == 2 && p.percentage == 100),
        isTrue,
      );
      expect(utf8.decode(cloud.files['lib/main.dart']!), 'void main() {}');
      controller1.dispose();

      // Simulate app restart: modify a file and open a fresh controller.
      await writeLocal('lib/main.dart', 'void main() { print("v2"); }');
      final controller2 = ThreeWaySyncController(
        workspaceDir: workspace.path,
        manifestStore: store,
        cloudPort: cloud,
      );
      final afterRestart = await controller2.refreshLocalState();
      expect(afterRestart.phase, ThreeWaySyncPhase.localChangesPending);
      expect(afterRestart.localDiff.modified.map((e) => e.path), <String>[
        'lib/main.dart',
      ]);
      controller2.dispose();
    },
  );

  test(
    'detects conflict and resolves with keepLocal, keepRemote, keepBoth, and skip',
    () async {
      final cloud = _FakeCloudPort(<String, List<int>>{
        'a.txt': utf8.encode('base-a'),
        'b.txt': utf8.encode('base-b'),
        'c.txt': utf8.encode('base-c'),
        'd.txt': utf8.encode('base-d'),
      });
      await writeLocal('a.txt', 'base-a');
      await writeLocal('b.txt', 'base-b');
      await writeLocal('c.txt', 'base-c');
      await writeLocal('d.txt', 'base-d');

      final controller = ThreeWaySyncController(
        workspaceDir: workspace.path,
        manifestStore: store,
        cloudPort: cloud,
      );
      // Establish synced baseline.
      final initial = await controller.syncWithCloud();
      expect(initial.phase, ThreeWaySyncPhase.synced);

      // Diverge all 4 files on both sides.
      await writeLocal('a.txt', 'local-a');
      await writeLocal('b.txt', 'local-b');
      await writeLocal('c.txt', 'local-c');
      await writeLocal('d.txt', 'local-d');
      cloud.put('a.txt', 'remote-a');
      cloud.put('b.txt', 'remote-b');
      cloud.put('c.txt', 'remote-c');
      cloud.put('d.txt', 'remote-d');

      // Sync without resolutions stops safely in conflict state.
      final conflictState = await controller.syncWithCloud();
      expect(conflictState.phase, ThreeWaySyncPhase.conflict);
      expect(conflictState.conflicts, hasLength(4));
      expect(await readLocal('a.txt'), 'local-a');
      expect(utf8.decode(cloud.files['a.txt']!), 'remote-a');

      // Apply all 4 resolution strategies.
      final resolved = await controller.syncWithCloud(
        resolutions: const <String, SyncConflictResolution>{
          'a.txt': SyncConflictResolution.keepLocal,
          'b.txt': SyncConflictResolution.keepRemote,
          'c.txt': SyncConflictResolution.keepBoth,
          'd.txt': SyncConflictResolution.skip,
        },
      );

      // `d.txt` was skipped, so it remains a pending conflict.
      expect(resolved.phase, ThreeWaySyncPhase.conflict);
      expect(resolved.conflicts.map((c) => c.path), <String>['d.txt']);

      // Verify outcomes for a, b, c.
      expect(await readLocal('a.txt'), 'local-a');
      expect(utf8.decode(cloud.files['a.txt']!), 'local-a');

      expect(await readLocal('b.txt'), 'remote-b');
      expect(utf8.decode(cloud.files['b.txt']!), 'remote-b');

      expect(await readLocal('c.txt'), 'remote-c');
      expect(await readLocal('c.conflict-local.txt'), 'local-c');
      expect(utf8.decode(cloud.files['c.conflict-local.txt']!), 'local-c');

      // Resolve remaining `d.txt` via resolveAllConflicts.
      final finalState = await controller.resolveAllConflicts(
        SyncConflictResolution.keepRemote,
      );
      expect(finalState.phase, ThreeWaySyncPhase.synced);
      expect(finalState.conflicts, isEmpty);
      expect(await readLocal('d.txt'), 'remote-d');
      controller.dispose();
    },
  );

  test(
    'invokes onConflictPrompt callback automatically during syncWithCloud',
    () async {
      final cloud = _FakeCloudPort(<String, List<int>>{
        'note.md': utf8.encode('v1'),
      });
      await writeLocal('note.md', 'v1');

      var promptedCount = 0;
      final controller = ThreeWaySyncController(
        workspaceDir: workspace.path,
        manifestStore: store,
        cloudPort: cloud,
        onConflictPrompt: (conflicts) async {
          promptedCount = conflicts.length;
          return <String, SyncConflictResolution>{
            for (final item in conflicts)
              item.path: SyncConflictResolution.keepLocal,
          };
        },
      );

      await controller.syncWithCloud();
      await writeLocal('note.md', 'phone-v2');
      cloud.put('note.md', 'cloud-v2');

      final result = await controller.syncWithCloud();
      expect(promptedCount, 1);
      expect(result.phase, ThreeWaySyncPhase.synced);
      expect(utf8.decode(cloud.files['note.md']!), 'phone-v2');
      controller.dispose();
    },
  );

  test(
    'coordinates 3-way check and pull with Desktop DeviceFilePort',
    () async {
      final cloud = _FakeCloudPort(<String, List<int>>{
        'main.dart': utf8.encode('v1'),
      });
      final desktop = _FakeDevicePort(<String, List<int>>{
        'main.dart': utf8.encode('desktop-v2'),
        'helper.dart': utf8.encode('int k = 1;'),
      });
      await writeLocal('main.dart', 'v1');

      final controller = ThreeWaySyncController(
        workspaceDir: workspace.path,
        manifestStore: store,
        cloudPort: cloud,
        desktopPort: desktop,
        desktopRemoteRoot: '/pc/demo',
        desktopLocalRoot: tempDir.path,
      );

      // Seed baseline first.
      await controller.syncWithCloud();

      // 3-way status check sees desktop has newer files.
      final checked = await controller.checkStatus();
      expect(checked.phase, ThreeWaySyncPhase.remoteChangesAvailable);
      expect(
        checked.endpoints[SyncEndpoint.desktop]?.connection,
        SyncEndpointConnectionState.online,
      );
      expect(
        checked.endpoints[SyncEndpoint.cloud]?.connection,
        SyncEndpointConnectionState.online,
      );

      // Pull from desktop and verify local files + persisted manifest updated.
      final pulled = await controller.syncWithDesktop();
      expect(pulled.phase, ThreeWaySyncPhase.synced);
      expect(await readLocal('main.dart'), 'desktop-v2');
      expect(await readLocal('helper.dart'), 'int k = 1;');

      final reloaded = await store.load();
      expect(reloaded, isNotNull);
      expect(
        reloaded!.entries.keys,
        unorderedEquals(<String>['main.dart', 'helper.dart']),
      );
      controller.dispose();
    },
  );

  test(
    'transitions cleanly to offline when network throws SocketException',
    () async {
      final cloud = _FakeCloudPort(<String, List<int>>{})..throwOffline = true;
      await writeLocal('draft.dart', 'const draft = true;');

      final controller = ThreeWaySyncController(
        workspaceDir: workspace.path,
        manifestStore: store,
        cloudPort: cloud,
      );

      final result = await controller.syncWithCloud();
      expect(result.phase, ThreeWaySyncPhase.offline);
      expect(
        result.endpoints[SyncEndpoint.cloud]?.connection,
        SyncEndpointConnectionState.offline,
      );
      expect(result.errorMessage, isNotNull);
      expect(await readLocal('draft.dart'), 'const draft = true;');
      controller.dispose();
    },
  );
}

class _FakeCloudPort implements CloudRemotePort {
  _FakeCloudPort(this.files);

  final Map<String, List<int>> files;
  bool throwOffline = false;
  int _clock = 1700000000000;

  void put(String path, String content) {
    _clock += 1000;
    files[path] = utf8.encode(content);
  }

  @override
  Future<Map<String, RemoteFileDescriptor>> listFiles() async {
    if (throwOffline) {
      throw const SocketException('Network is unreachable');
    }
    return <String, RemoteFileDescriptor>{
      for (final entry in files.entries)
        entry.key: RemoteFileDescriptor(
          path: entry.key,
          size: entry.value.length,
          mtimeMs: _clock,
          sha256: CloudSyncChangeDetector.hashBytes(entry.value),
        ),
    };
  }

  @override
  Future<List<int>> readFile(String relativePath) async {
    if (throwOffline) {
      throw const SocketException('Network is unreachable');
    }
    return List<int>.of(files[relativePath]!);
  }

  @override
  Future<void> syncBatch({
    required List<({String path, List<int> bytes})> writes,
    required List<String> deletes,
  }) async {
    if (throwOffline) {
      throw const SocketException('Network is unreachable');
    }
    _clock += 1000;
    for (final item in writes) {
      files[item.path] = List<int>.of(item.bytes);
    }
    for (final path in deletes) {
      files.remove(path);
    }
  }
}

class _FakeDevicePort implements DeviceFilePort {
  _FakeDevicePort(this.files);

  final Map<String, List<int>> files;

  @override
  Future<GitProjectInfo> gitInfo(String root) =>
      throw UnimplementedError('Not needed for file sync');

  @override
  Future<FsManifest> manifest(String root) async => FsManifest(
    root: root,
    ignoreVersion: kSyncIgnoreVersion,
    truncated: false,
    entries: <FsEntry>[
      for (final entry in files.entries)
        FsEntry(
          path: entry.key,
          kind: 'file',
          size: entry.value.length,
          hash: CloudSyncChangeDetector.hashBytes(entry.value),
        ),
    ],
  );

  @override
  Future<FsChunk> read(String path, {required int offset, int? length}) async {
    final data = files[path]!;
    final end = length == null
        ? data.length
        : (offset + length).clamp(0, data.length);
    return FsChunk(
      path: path,
      offset: offset,
      bytes: data.sublist(offset, end),
      eof: end >= data.length,
    );
  }
}
