import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/git/git_backend.dart';
import 'package:qfli_studio_core/models/cloud_project.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/workbench/account_project.dart';
import 'package:qfli_studio_core/workbench/local_copy.dart';

class _Git implements GitBackend {
  _Git(this.root, {this.value = const GitSnapshot(isRepository: false)});

  @override
  final String root;
  final GitSnapshot value;
  GitOperationException? failure;
  int disposals = 0;

  @override
  GitBackendKind get kind => GitBackendKind.native;

  @override
  Future<GitSnapshot> snapshot() async {
    if (failure case final error?) throw error;
    return value;
  }

  @override
  Future<void> dispose() async => disposals++;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TrackingGit extends _Git implements GitTrackingReader {
  _TrackingGit(super.root, this.status) : super(value: _repository);

  final GitTrackingStatus status;

  @override
  Future<GitTrackingStatus> tracking() async => status;
}

const _repository = GitSnapshot(
  isRepository: true,
  branch: 'topic',
  changes: [GitChange(path: 'a.dart', unstaged: true)],
  remotes: [
    GitRemoteInfo(name: 'upstream', url: 'https://github.com/up/app'),
    GitRemoteInfo(name: 'origin', url: 'git@github.com:me/app.git'),
  ],
);

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('qfli_local_copy_'));
  tearDown(() => root.deleteSync(recursive: true));

  Project folder(String name, {bool create = true}) {
    final directory = Directory(p.join(root.path, name));
    if (create) directory.createSync();
    return Project.create(name: name, path: directory.path);
  }

  test('reports counts, branch and origin of a repository', () async {
    final git = _TrackingGit(
      root.path,
      const GitTrackingStatus(unpushed: 3, behind: 2),
    );
    final inspector = LocalCopyInspector(openGit: (_) => git);
    final status = await inspector.inspect(folder('app'));
    expect(status.phase, LocalCopyPhase.complete);
    expect(status.deviceState, AccountDeviceState.complete);
    expect(status.branch, 'topic');
    expect('${status.origin}', 'github.com/me/app');
    expect((status.uncommitted, status.unpushed, status.behind), (1, 3, 2));
    expect(git.disposals, 1);
  });

  test('recent history only is partial', () async {
    final inspector = LocalCopyInspector(
      openGit: (path) => _TrackingGit(
        path,
        const GitTrackingStatus(unpushed: 0, shallow: true),
      ),
    );
    final status = await inspector.inspect(folder('app'));
    expect(status.phase, LocalCopyPhase.partial);
    expect(status.deviceState, AccountDeviceState.partial);
  });

  test('unknown counts stay unknown', () async {
    final inspector = LocalCopyInspector(
      openGit: (path) => _Git(path, value: _repository),
    );
    final status = await inspector.inspect(folder('app'));
    expect(status.unpushed, isNull);
    expect(status.behind, isNull);
  });

  test('tells a missing folder from one without readable Git', () async {
    final inspector = LocalCopyInspector(
      openGit: (path) =>
          _Git(path)..failure = const GitOperationException('no git'),
    );
    final gone = await inspector.inspect(folder('gone', create: false));
    expect(gone.phase, LocalCopyPhase.notDownloaded);
    expect(gone.deviceState, isNull);
    final plain = await inspector.inspect(folder('plain'));
    expect(plain.phase, LocalCopyPhase.complete);
    expect(plain.error, 'no git');
  });

  test('inspects many folders and skips cloud projects', () async {
    final projects = [for (var i = 0; i < 9; i++) folder('p$i')];
    final cloud = Project.create(name: 'c', path: root.path, cloudId: 'proj_1');
    final inspector = LocalCopyInspector(
      openGit: (path) =>
          path.endsWith('p4') ? throw StateError('broken') : _Git(path),
    );
    final result = await inspector.inspectAll([...projects, cloud]);
    expect(result, hasLength(9));
    expect(result[projects[4].id]?.phase, LocalCopyPhase.failed);
    expect(result[projects[8].id]?.phase, LocalCopyPhase.complete);
  });

  test('translates the cloud cache', () {
    final loading = LocalCopyInspector.fromCloudCache(
      const CloudCacheStatus(
        phase: CloudCachePhase.caching,
        completedFiles: 1,
        totalFiles: 4,
      ),
    );
    expect(loading.phase, LocalCopyPhase.downloading);
    expect(loading.progress, 0.25);
    expect(
      LocalCopyInspector.fromCloudCache(const CloudCacheStatus()).phase,
      LocalCopyPhase.notDownloaded,
    );
  });

  test('measures a folder on disk', () async {
    final project = folder('sized');
    final nested = Directory(p.join(project.path, 'nested'))..createSync();
    File(p.join(project.path, 'a')).writeAsBytesSync(List.filled(10, 0));
    File(p.join(nested.path, 'b')).writeAsBytesSync(List.filled(5, 0));
    expect(await LocalCopyInspector.measure(project.path), 15);
    expect(await LocalCopyInspector.measure(p.join(root.path, 'none')), 0);
  });
}
