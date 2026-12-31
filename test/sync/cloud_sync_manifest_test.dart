import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/config/api_config.dart';
import 'package:qfli_studio_core/models/cloud_project.dart';
import 'package:qfli_studio_core/services/api_client.dart';
import 'package:qfli_studio_core/services/cloud_cache_service.dart';
import 'package:qfli_studio_core/services/cloud_sync_service.dart';
import 'package:qfli_studio_core/sync/cloud_sync_manifest.dart';
import 'package:qfli_studio_core/sync/three_way_sync_state.dart';

void main() {
  late Directory tempDir;
  late Directory workspace;
  late CloudSyncManifestStore store;
  const detector = CloudSyncChangeDetector();

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('qfli-sync-manifest-test-');
    workspace = Directory(p.join(tempDir.path, 'workspace'));
    await workspace.create(recursive: true);
    store = CloudSyncManifestStore(
      manifestPath: p.join(tempDir.path, CloudSyncManifestStore.fileName),
      legacyWorkspaceJsonPath: p.join(tempDir.path, 'workspace.json'),
    );
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<File> writeFile(String relative, String content) async {
    final file = File(p.join(workspace.path, p.joinAll(relative.split('/'))));
    await file.parent.create(recursive: true);
    await file.writeAsString(content, flush: true);
    return file;
  }

  group('CloudSyncManifestStore & SHA-256 diffing', () {
    test(
      'persists manifest across simulated restarts and detects changes',
      () async {
        await writeFile('lib/main.dart', 'void main() {}');
        await writeFile('README.md', '# Demo');

        final initialScan = await detector.scanWorkspace(workspace.path);
        await store.save(
          initialScan.copyWith(
            revision: 3,
            syncedAt: DateTime.utc(2026, 12, 31),
          ),
        );

        // Simulate restart with a fresh store instance.
        final restartedStore = CloudSyncManifestStore(
          manifestPath: store.manifestPath,
        );
        final loaded = await restartedStore.load();
        expect(loaded, isNotNull);
        expect(loaded!.revision, 3);
        expect(
          loaded.entries.keys,
          unorderedEquals(<String>['lib/main.dart', 'README.md']),
        );

        // Immediately after restart with no edits: in sync.
        final cleanCheck = await detector.inspectWorkspace(
          workspace.path,
          baseline: loaded,
        );
        expect(cleanCheck.diff.hasChanges, isFalse);
        expect(cleanCheck.diff.unchanged, hasLength(2));

        // Edit one file, add one file, delete one file.
        await writeFile('lib/main.dart', 'void main() { print(1); }');
        await writeFile('lib/util.dart', 'int add(int a, int b) => a + b;');
        await File(p.join(workspace.path, 'README.md')).delete();

        final dirtyCheck = await detector.inspectWorkspace(
          workspace.path,
          baseline: loaded,
        );
        expect(dirtyCheck.diff.hasChanges, isTrue);
        expect(dirtyCheck.diff.totalChangedCount, 3);
        expect(dirtyCheck.diff.added.map((e) => e.path), <String>[
          'lib/util.dart',
        ]);
        expect(dirtyCheck.diff.modified.map((e) => e.path), <String>[
          'lib/main.dart',
        ]);
        expect(dirtyCheck.diff.deleted, <String>['README.md']);
      },
    );

    test(
      'imports legacy workspace.json baseline when sync_manifest.json is absent',
      () async {
        await writeFile('src/app.dart', 'const v = 1;');
        final hash = CloudSyncChangeDetector.hashBytes(
          utf8.encode('const v = 1;'),
        );
        await File(store.legacyWorkspaceJsonPath!).writeAsString(
          jsonEncode(<String, dynamic>{'src/app.dart': hash}),
          flush: true,
        );

        final loaded = await store.load();
        expect(loaded, isNotNull);
        expect(loaded!.entries['src/app.dart']?.sha256, hash);

        final clean = await detector.inspectWorkspace(
          workspace.path,
          baseline: loaded,
        );
        expect(clean.diff.hasChanges, isFalse);

        await writeFile('src/app.dart', 'const v = 2;');
        final dirty = await detector.inspectWorkspace(
          workspace.path,
          baseline: loaded,
        );
        expect(dirty.diff.hasChanges, isTrue);
        expect(dirty.diff.modified.map((e) => e.path), <String>[
          'src/app.dart',
        ]);
      },
    );

    test('skips ignored directories and transient files', () async {
      await writeFile('lib/app.dart', 'class App {}');
      await writeFile('.git/HEAD', 'ref: refs/heads/main');
      await writeFile('build/output.bin', 'binary');
      await writeFile('node_modules/pkg/index.js', 'module.exports = {}');
      await writeFile('.dart_tool/package_config.json', '{}');
      await writeFile('debug.log', 'log line');
      await writeFile('draft.dart.tmp', 'temp');
      await writeFile('download.part', 'partial');
      await writeFile('.DS_Store', 'mac');

      final scan = await detector.scanWorkspace(workspace.path);
      expect(scan.entries.keys, <String>['lib/app.dart']);
    });

    test('verifyAllHashes detects same-size same-mtime tampering', () async {
      final file = await writeFile('data.txt', 'aaaa');
      // Pin mtime to an even whole-second UTC timestamp before scanning the
      // baseline so sub-second filesystem/stat precision differences cannot
      // cause the fast-path mtime check to miss.
      file.setLastModifiedSync(DateTime.utc(2026, 1, 1));
      final baseline = await detector.scanWorkspace(workspace.path);
      final baselineEntry = baseline.entries['data.txt']!;

      // Overwrite with same byte length and restore the exact baseline mtime.
      await file.writeAsString('bbbb', flush: true);
      file.setLastModifiedSync(
        DateTime.fromMillisecondsSinceEpoch(baselineEntry.mtimeMs, isUtc: true),
      );
      expect(
        (await file.stat()).modified.toUtc().millisecondsSinceEpoch,
        baselineEntry.mtimeMs,
      );

      final fastScan = await detector.inspectWorkspace(
        workspace.path,
        baseline: baseline,
        verifyAllHashes: false,
      );
      expect(fastScan.diff.hasChanges, isFalse);

      final fullScan = await detector.inspectWorkspace(
        workspace.path,
        baseline: baseline,
        verifyAllHashes: true,
      );
      expect(fullScan.diff.hasChanges, isTrue);
      expect(fullScan.diff.modified.map((e) => e.path), <String>['data.txt']);
    });

    test('returns null cleanly when manifest file is corrupt', () async {
      await File(
        store.manifestPath,
      ).writeAsString('{not valid json', flush: true);
      expect(await store.load(), isNull);
    });
  });

  group('3-way diffing & conflict classification', () {
    test(
      'classifies inSync, localOnly, remoteOnly, and all 4 conflict kinds',
      () {
        final base = CloudSyncManifest(
          revision: 1,
          syncedAt: DateTime.utc(2026, 12, 30),
          entries: <String, SyncManifestEntry>{
            'same.txt': const SyncManifestEntry(
              path: 'same.txt',
              sha256: 'h_same',
              size: 4,
              mtimeMs: 100,
            ),
            'local_edit.txt': const SyncManifestEntry(
              path: 'local_edit.txt',
              sha256: 'h_base',
              size: 4,
              mtimeMs: 100,
            ),
            'remote_edit.txt': const SyncManifestEntry(
              path: 'remote_edit.txt',
              sha256: 'h_base',
              size: 4,
              mtimeMs: 100,
            ),
            'both_mod.txt': const SyncManifestEntry(
              path: 'both_mod.txt',
              sha256: 'h_base',
              size: 4,
              mtimeMs: 100,
            ),
            'converged.txt': const SyncManifestEntry(
              path: 'converged.txt',
              sha256: 'h_base',
              size: 4,
              mtimeMs: 100,
            ),
            'mod_vs_del.txt': const SyncManifestEntry(
              path: 'mod_vs_del.txt',
              sha256: 'h_base',
              size: 4,
              mtimeMs: 100,
            ),
            'del_vs_mod.txt': const SyncManifestEntry(
              path: 'del_vs_mod.txt',
              sha256: 'h_base',
              size: 4,
              mtimeMs: 100,
            ),
          },
        );

        final local = CloudSyncManifest(
          revision: 1,
          syncedAt: DateTime.utc(2026, 12, 31),
          entries: <String, SyncManifestEntry>{
            'same.txt': const SyncManifestEntry(
              path: 'same.txt',
              sha256: 'h_same',
              size: 4,
              mtimeMs: 100,
            ),
            'local_edit.txt': const SyncManifestEntry(
              path: 'local_edit.txt',
              sha256: 'h_local_new',
              size: 6,
              mtimeMs: 200,
            ),
            'remote_edit.txt': const SyncManifestEntry(
              path: 'remote_edit.txt',
              sha256: 'h_base',
              size: 4,
              mtimeMs: 100,
            ),
            'both_mod.txt': const SyncManifestEntry(
              path: 'both_mod.txt',
              sha256: 'h_local_conflict',
              size: 7,
              mtimeMs: 200,
            ),
            'converged.txt': const SyncManifestEntry(
              path: 'converged.txt',
              sha256: 'h_identical_new',
              size: 8,
              mtimeMs: 200,
            ),
            'mod_vs_del.txt': const SyncManifestEntry(
              path: 'mod_vs_del.txt',
              sha256: 'h_local_mod',
              size: 5,
              mtimeMs: 200,
            ),
            'both_added.txt': const SyncManifestEntry(
              path: 'both_added.txt',
              sha256: 'h_added_local',
              size: 5,
              mtimeMs: 200,
            ),
          },
        );

        final remote = <String, RemoteFileDescriptor>{
          'same.txt': const RemoteFileDescriptor(
            path: 'same.txt',
            size: 4,
            mtimeMs: 100,
            sha256: 'h_same',
          ),
          'local_edit.txt': const RemoteFileDescriptor(
            path: 'local_edit.txt',
            size: 4,
            mtimeMs: 100,
            sha256: 'h_base',
          ),
          'remote_edit.txt': const RemoteFileDescriptor(
            path: 'remote_edit.txt',
            size: 9,
            mtimeMs: 300,
            sha256: 'h_remote_new',
          ),
          'both_mod.txt': const RemoteFileDescriptor(
            path: 'both_mod.txt',
            size: 10,
            mtimeMs: 300,
            sha256: 'h_remote_conflict',
          ),
          'converged.txt': const RemoteFileDescriptor(
            path: 'converged.txt',
            size: 8,
            mtimeMs: 300,
            sha256: 'h_identical_new',
          ),
          'del_vs_mod.txt': const RemoteFileDescriptor(
            path: 'del_vs_mod.txt',
            size: 11,
            mtimeMs: 300,
            sha256: 'h_remote_mod',
          ),
          'both_added.txt': const RemoteFileDescriptor(
            path: 'both_added.txt',
            size: 6,
            mtimeMs: 300,
            sha256: 'h_added_remote',
          ),
        };

        final results = <String, ThreeWayFileOutcome>{
          for (final item in detector.diffThreeWay(
            base: base,
            local: local,
            remote: remote,
          ))
            item.path: item.outcome,
        };

        expect(results['same.txt'], ThreeWayFileOutcome.inSync);
        expect(results['local_edit.txt'], ThreeWayFileOutcome.localOnly);
        expect(results['remote_edit.txt'], ThreeWayFileOutcome.remoteOnly);
        expect(
          results['both_mod.txt'],
          ThreeWayFileOutcome.conflictBothModified,
        );
        expect(results['converged.txt'], ThreeWayFileOutcome.inSync);
        expect(
          results['mod_vs_del.txt'],
          ThreeWayFileOutcome.conflictLocalModifiedRemoteDeleted,
        );
        expect(
          results['del_vs_mod.txt'],
          ThreeWayFileOutcome.conflictLocalDeletedRemoteModified,
        );
        expect(
          results['both_added.txt'],
          ThreeWayFileOutcome.conflictBothAddedDifferent,
        );
      },
    );
  });

  group('CloudSyncService persistent manifest integration', () {
    test(
      'retains unsynced state across simulated restart and clears on pushPendingChanges',
      () async {
        final api = _FakeCloudApi({
          'src/main.dart': utf8.encode('print("hello");'),
        });
        final cache = CloudCacheService(
          api: api,
          projectsRootOverride: tempDir.path,
        );
        final scope = CloudProjectScope(
          origin: ApiConfig.origin,
          accountId: 'u1',
        );
        final session = CloudSession(
          scope: scope,
          token: 'tok',
          isCurrent: () => true,
        );

        final service1 = await CloudSyncService.open(
          cloudId: 'proj1',
          name: 'Demo',
          scope: scope,
          session: session,
          cache: cache,
        );
        final pulled = await service1.pullAll(token: 'tok');
        expect(pulled.error, isNull);
        expect(await service1.hasUnsyncedChanges(), isFalse);

        // Modify a file locally without pushing, then dispose (simulate app close).
        final mainFile = File(p.join(service1.localPath, 'src', 'main.dart'));
        await mainFile.writeAsString('print("edited");', flush: true);
        final addedFile = File(p.join(service1.localPath, 'src', 'extra.dart'));
        await addedFile.writeAsString('const x = 1;', flush: true);
        service1.dispose();

        // Re-open with a brand-new CloudSyncService instance (simulated restart).
        final service2 = await CloudSyncService.open(
          cloudId: 'proj1',
          name: 'Demo',
          scope: scope,
          session: session,
          cache: cache,
        );
        final diff = await service2.inspectLocalChanges();
        expect(diff.hasChanges, isTrue);
        expect(diff.modified.map((e) => e.path), <String>['src/main.dart']);
        expect(diff.added.map((e) => e.path), <String>['src/extra.dart']);

        final progressEvents = <ThreeWaySyncProgress>[];
        final pushed = await service2.pushPendingChanges(
          token: 'tok',
          onProgress: progressEvents.add,
        );
        expect(pushed.error, isNull);
        expect(pushed.uploaded, 2);
        expect(pushed.deleted, 0);
        expect(progressEvents, hasLength(2));
        expect(progressEvents.last.percentage, 100);
        expect(await service2.hasUnsyncedChanges(), isFalse);
        expect(api.syncBatchCalls, 1);
        expect(utf8.decode(api.files['src/main.dart']!), 'print("edited");');
        expect(utf8.decode(api.files['src/extra.dart']!), 'const x = 1;');

        service2.dispose();
        cache.dispose();
      },
    );
  });
}

class _FakeCloudApi extends ApiClient {
  _FakeCloudApi(this.files);

  final Map<String, List<int>> files;
  int syncBatchCalls = 0;

  @override
  Future<Map<String, dynamic>> cloudFileTree(String token, String id) async =>
      <String, dynamic>{
        'files': <Map<String, dynamic>>[
          for (final entry in files.entries)
            <String, dynamic>{
              'path': entry.key,
              'size': entry.value.length,
              'mtime': 1700000000000,
            },
        ],
      };

  @override
  Future<Map<String, dynamic>> cloudReadFile(
    String token,
    String id,
    String path,
  ) async => <String, dynamic>{
    'path': path,
    'content': base64Encode(files[path]!),
    'mtime': 1700000000000,
  };

  @override
  Future<void> cloudWriteFile(
    String token,
    String id,
    String path,
    String base64Content,
  ) async {
    files[path] = base64Decode(base64Content);
  }

  @override
  Future<void> cloudDeleteFile(String token, String id, String path) async {
    files.remove(path);
  }

  @override
  Future<Map<String, dynamic>> cloudSync(
    String token,
    String id, {
    List<Map<String, dynamic>> files = const <Map<String, dynamic>>[],
    List<String> deletes = const <String>[],
  }) async {
    syncBatchCalls++;
    final applied = <Map<String, dynamic>>[];
    for (final item in files) {
      final path = item['path'] as String;
      final bytes = base64Decode(item['content'] as String);
      this.files[path] = bytes;
      applied.add(<String, dynamic>{'path': path, 'mtime': 1700000001000});
    }
    for (final path in deletes) {
      this.files.remove(path);
      applied.add(<String, dynamic>{'path': path, 'deleted': true});
    }
    return <String, dynamic>{'applied': applied};
  }
}
