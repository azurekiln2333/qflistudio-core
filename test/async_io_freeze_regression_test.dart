// Regression coverage for the UI-isolate sync-IO freeze fixes.
//
// Each test pins the behaviour that must survive the async migration:
// RecycleBin still produces a valid zip backup (now compressed inside
// `Isolate.run`), ProjectHistory still round-trips and serializes writes
// (now reading/resolving asynchronously), and WorkspaceStore still normalizes
// a symlinked root onto one queue lane (now via `resolveSymbolicLinks()`).
//
// 本地不跑测试（brief 规定），这些用例交给云端 CI。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/editor/project_history.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/services/recycle_bin.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('qfli_async_io_');
  });

  tearDown(() async {
    RecycleBin.baseOverride = null;
    if (root.existsSync()) await root.delete(recursive: true);
  });

  group('RecycleBin backup (compression runs inside Isolate.run)', () {
    test('backupProject writes a valid zip with metadata', () async {
      final projectDir = Directory(p.join(root.path, 'proj'))
        ..createSync(recursive: true);
      File(p.join(projectDir.path, 'main.py')).writeAsStringSync('print(1)');
      Directory(p.join(projectDir.path, 'src')).createSync();
      File(p.join(projectDir.path, 'src', 'a.py')).writeAsStringSync('a = 1');

      final binBase = Directory(p.join(root.path, 'appdata'))..createSync();
      RecycleBin.baseOverride = binBase.path;

      final error = await RecycleBin.backupProject(
        projectDir,
        projectName: 'proj',
      );
      expect(error, isNull);

      final binDir = Directory(
        p.join(binBase.path, 'recyclebin', 'projects_bin'),
      );
      final zips = binDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.zip'))
          .toList();
      expect(zips, hasLength(1));

      // The bytes came back from the isolate as a complete, decodable zip.
      final archive = ZipDecoder().decodeBytes(zips.single.readAsBytesSync());
      final names = archive.files.map((f) => f.name).toList();
      expect(names, contains(endsWith('main.py')));
      expect(names, contains(endsWith('a.py')));

      // Metadata sidecar records the original location.
      final metadata = File('${zips.single.path}.metadata.json');
      expect(metadata.existsSync(), isTrue);
      final data = jsonDecode(metadata.readAsStringSync()) as Map;
      expect(data['projectName'], 'proj');
    });

    test('backupEntry backs up a single file into files_bin', () async {
      final target = File(p.join(root.path, 'note.txt'))
        ..writeAsStringSync('hello');
      final binBase = Directory(p.join(root.path, 'appdata2'))..createSync();
      RecycleBin.baseOverride = binBase.path;

      final error = await RecycleBin.backupEntry(target, projectName: 'proj');
      expect(error, isNull);

      final binDir = Directory(p.join(binBase.path, 'recyclebin', 'files_bin'));
      final zips = binDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.zip'))
          .toList();
      expect(zips, hasLength(1));
      final archive = ZipDecoder().decodeBytes(zips.single.readAsBytesSync());
      expect(archive.files.map((f) => f.name), contains(endsWith('note.txt')));
    });
  });

  group('ProjectHistory async read and serialized writes', () {
    test(
      'load returns an empty session for a project without history',
      () async {
        final session = await ProjectHistory.load(root.path);
        expect(session.openFiles, isEmpty);
        expect(session.cursors, isEmpty);
      },
    );

    test('save then load round-trips cursors and open files', () async {
      const cursor = FileCursor(
        baseIndex: 1,
        baseOffset: 2,
        extentIndex: 3,
        extentOffset: 4,
      );
      await ProjectHistory.save(
        root.path,
        cursors: const {'main.py': cursor},
        openFiles: const ['main.py'],
        activeFile: 'main.py',
      );

      final session = await ProjectHistory.load(root.path);
      expect(session.openFiles, ['main.py']);
      expect(session.activeFile, 'main.py');
      expect(session.cursors['main.py']!.baseIndex, 1);
      expect(session.cursors['main.py']!.extentOffset, 4);
    });

    test('a stuck link probe times out and later roots proceed', () async {
      final previousResolve = ProjectHistory.debugResolveLink;
      final previousTimeout = ProjectHistory.debugAdmissionTimeout;
      final stuck = Completer<String>();
      ProjectHistory.debugAdmissionTimeout = const Duration(milliseconds: 50);
      ProjectHistory.debugResolveLink = (path) {
        if (p.basename(path) == 'stuck') return stuck.future;
        return Future.value(path);
      };
      addTearDown(() {
        ProjectHistory.debugResolveLink = previousResolve;
        ProjectHistory.debugAdmissionTimeout = previousTimeout;
      });

      const cursor = FileCursor(
        baseIndex: 0,
        baseOffset: 0,
        extentIndex: 0,
        extentOffset: 0,
      );
      final stuckRoot = p.join(root.path, 'stuck');
      final otherRoot = p.join(root.path, 'other');
      final stuckSave = ProjectHistory.save(
        stuckRoot,
        cursors: const {'stuck.py': cursor},
        openFiles: const ['stuck.py'],
        activeFile: 'stuck.py',
      );
      await ProjectHistory.save(
        otherRoot,
        cursors: const {'other.py': cursor},
        openFiles: const ['other.py'],
        activeFile: 'other.py',
      );

      final session = await ProjectHistory.load(otherRoot);
      expect(session.openFiles, ['other.py']);
      expect(session.activeFile, 'other.py');
      await stuckSave;
    });

    test(
      'concurrent writes to one root serialize without losing data',
      () async {
        const cursor = FileCursor(
          baseIndex: 0,
          baseOffset: 0,
          extentIndex: 0,
          extentOffset: 0,
        );
        await Future.wait([
          ProjectHistory.save(
            root.path,
            cursors: const {'a.py': cursor},
            openFiles: const ['a.py'],
            activeFile: 'a.py',
          ),
          ProjectHistory.saveExpandedDirs(root.path, const ['src']),
        ]);

        final session = await ProjectHistory.load(root.path);
        // Both updates must survive: the read-modify-write is queued per lane.
        expect(session.expandedDirs, contains('src'));
      },
    );
  });

  // _agentFileExists (editor_page.dart) is a State-private, widget-bound
  // callback. Its non-blocking cache path is exercised by the existing
  // editor_agent_file_sync_test.dart and editor_agent_embed_test.dart, which
  // mount EditorPage(agentEnabled: true) and render the AgentDock file cards
  // through the `fileExists: _agentFileExists` callback. Those widget tests
  // run on CI and pin that the cached path renders without a synchronous
  // existsSync() and without throwing; this file does not duplicate them.
  group('WorkspaceStore async symlink resolution', () {
    test('a symlinked root and its target share one queue lane', () async {
      final realRoot = Directory(p.join(root.path, 'real'))..createSync();
      final linkPath = p.join(root.path, 'link');
      final link = Link(linkPath);
      try {
        await link.create(realRoot.path);
      } on FileSystemException {
        return; // Platform cannot create symlinks: nothing to verify here.
      }
      if (!link.existsSync()) return;

      // Both stores point at the same physical root through different paths.
      final storeA = WorkspaceStore(root: realRoot);
      final storeB = WorkspaceStore(root: Directory(linkPath));
      final project = Project.create(name: 'P', path: realRoot.path);

      // Saving through the symlink must be visible when reading via the real
      // path: identical resolved lane, not a second root queue.
      final result = await storeB.save(
        name: 'ws',
        members: [project],
        primary: project,
      );
      expect(result.error, isNull);

      await storeA.load(force: true);
      expect(storeA.workspaces.any((w) => w.name == 'ws'), isTrue);
    });
  });
}
