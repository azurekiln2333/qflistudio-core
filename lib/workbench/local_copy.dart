import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../git/git_backend.dart';
import '../host/remote_identity.dart';
import '../models/cloud_project.dart';
import '../models/project.dart';
import '../services/cloud_project_actions.dart';
import 'account_project.dart';

/// How much of a project this device holds.
enum LocalCopyPhase {
  notDownloaded,
  downloading,

  /// Only recent history, or files that were not all fetched.
  partial,

  /// All files and, for a repository, the whole history.
  complete,

  /// The last download failed, or the folder cannot be read.
  failed,
}

/// The state of one project on this device. Null counts are unknown, not zero.
@immutable
class LocalCopyStatus {
  const LocalCopyStatus({
    required this.phase,
    this.progress,
    this.isRepository = false,
    this.branch,
    this.origin,
    this.uncommitted,
    this.unpushed,
    this.behind,
    this.error,
  });

  static const LocalCopyStatus notDownloaded = LocalCopyStatus(
    phase: LocalCopyPhase.notDownloaded,
  );

  final LocalCopyPhase phase;

  /// From 0 to 1 while downloading, when the total is known.
  final double? progress;
  final bool isRepository;
  final String? branch;

  /// The repository behind the `origin` remote. It connects this folder to the
  /// account project and to the hosting platform.
  final RemoteIdentity? origin;
  final int? uncommitted;
  final int? unpushed;
  final int? behind;
  final String? error;

  /// What the account list records for this device. Null records nothing.
  AccountDeviceState? get deviceState => switch (phase) {
    LocalCopyPhase.complete => AccountDeviceState.complete,
    LocalCopyPhase.partial => AccountDeviceState.partial,
    _ => null,
  };
}

/// Reads the state of project folders. It never contacts a network.
class LocalCopyInspector {
  const LocalCopyInspector({GitBackend Function(String root)? openGit})
    : _openGit = openGit;

  final GitBackend Function(String root)? _openGit;

  Future<LocalCopyStatus> inspect(Project project) async {
    if (project.isCloud) {
      throw ArgumentError.value(project.id, 'project', 'use fromCloudCache');
    }
    if (!await Directory(project.path).exists()) {
      return LocalCopyStatus.notDownloaded;
    }
    final files =
        project.placeholder || (project.isDevice && !project.filesPulled)
        ? LocalCopyPhase.partial
        : LocalCopyPhase.complete;
    final openGit = _openGit;
    // Skip spawning a Git child for a folder without a `.git` entry so plain
    // directories do not fork `git rev-parse` or leave fake-async timeout
    // timers pending in widget tests.
    if (openGit == null) {
      final gitMarker = p.join(project.path, '.git');
      final isGitCheckout =
          await Directory(gitMarker).exists() || await File(gitMarker).exists();
      if (!isGitCheckout) return LocalCopyStatus(phase: files);
    }
    GitBackend? git;
    try {
      git = (openGit ?? GitBackendFactory.open)(project.path);
      final snapshot = await git.snapshot();
      if (!snapshot.isRepository) return LocalCopyStatus(phase: files);
      final tracking = git is GitTrackingReader
          ? await (git as GitTrackingReader).tracking()
          : null;
      RemoteIdentity? origin;
      for (final remote in snapshot.remotes) {
        if (remote.name == 'origin') origin = RemoteIdentity.parse(remote.url);
      }
      return LocalCopyStatus(
        phase: tracking?.shallow == true ? LocalCopyPhase.partial : files,
        isRepository: true,
        branch: snapshot.branch,
        origin: origin,
        uncommitted: snapshot.changes.length,
        unpushed: tracking?.unpushed,
        behind: tracking?.behind,
      );
    } on GitOperationException catch (error) {
      // The files are here and usable. Only their Git state is unknown, for
      // example because Git is not installed on this computer.
      return LocalCopyStatus(phase: files, error: error.message);
    } finally {
      await git?.dispose();
    }
  }

  /// Inspects many folders, at most [concurrency] at a time.
  Future<Map<String, LocalCopyStatus>> inspectAll(
    Iterable<Project> projects, {
    int concurrency = 4,
  }) async {
    final result = <String, LocalCopyStatus>{};
    final queue = projects.where((project) => !project.isCloud).iterator;
    Future<void> worker() async {
      while (queue.moveNext()) {
        final project = queue.current;
        try {
          result[project.id] = await inspect(project);
        } on Object catch (error) {
          result[project.id] = LocalCopyStatus(
            phase: LocalCopyPhase.failed,
            error: '$error',
          );
        }
      }
    }

    await Future.wait([for (var i = 0; i < concurrency; i++) worker()]);
    return result;
  }

  /// Translates the state that the cloud cache already keeps.
  static LocalCopyStatus fromCloudCache(CloudCacheStatus status) =>
      switch (status.phase) {
        CloudCachePhase.notCached => LocalCopyStatus.notDownloaded,
        CloudCachePhase.caching => LocalCopyStatus(
          phase: LocalCopyPhase.downloading,
          progress: status.totalFiles == 0
              ? null
              : status.completedFiles / status.totalFiles,
        ),
        CloudCachePhase.cached => const LocalCopyStatus(
          phase: LocalCopyPhase.complete,
        ),
        CloudCachePhase.failed => LocalCopyStatus(
          phase: LocalCopyPhase.failed,
          error: status.error,
        ),
      };

  /// Bytes that a folder uses on this device, without following links.
  static Future<int> measure(String path) => Isolate.run(() {
    final directory = Directory(path);
    if (!directory.existsSync()) return 0;
    var bytes = 0;
    final pending = [directory];
    while (pending.isNotEmpty) {
      try {
        for (final item in pending.removeLast().listSync(followLinks: false)) {
          if (item is Directory) pending.add(item);
          if (item is File) bytes += item.lengthSync();
        }
      } on FileSystemException {
        // A folder without read access does not hide the size of the rest.
      }
    }
    return bytes;
  });
}

/// Resolves the real on-this-computer [LocalCopyStatus] for a project list.
///
/// Local folders are inspected once in the background by [LocalCopyInspector]
/// and cached per [revision]; cloud projects reuse the cache state that
/// [CloudProjectActions] already holds (no new download, no new request). The
/// map is rebuilt only when the project set, [revision] or the cloud cache
/// changes, so repeated builds never re-read the disk synchronously.
///
/// This is the shared source of truth for the workbench project table's
/// 「这台电脑」 column. A missing entry means the inspector has not reported
/// yet; the column stays blank rather than guessing a state.
class LocalCopyResolver extends ChangeNotifier {
  LocalCopyResolver({
    required this.projects,
    required this.revision,
    this.cloudActions,
    LocalCopyInspector? inspector,
  }) : _inspector = inspector ?? const LocalCopyInspector() {
    cloudActions?.addListener(_onCloudChanged);
    _scheduleInspect();
  }

  final List<Project> projects;
  final int revision;
  final CloudProjectActions? cloudActions;
  final LocalCopyInspector _inspector;

  Map<String, LocalCopyStatus> _statuses = const {};
  int _inspectedRevision = -1;
  bool _disposed = false;

  /// The resolved statuses keyed by project id. Missing ids are unknown, not
  /// failures: the inspector reports asynchronously and a retry only happens
  /// on the next [revision].
  Map<String, LocalCopyStatus> get statuses => _statuses;

  void _onCloudChanged() {
    if (_disposed) return;
    _rebuildCloudStatuses();
  }

  void _scheduleInspect() {
    final locals = [
      for (final project in projects)
        if (!project.isCloud) project,
    ];
    _rebuildCloudStatuses();
    if (locals.isEmpty || _inspectedRevision == revision) return;
    final captured = revision;
    _inspector
        .inspectAll(locals)
        .then((result) {
          if (_disposed || _inspectedRevision == captured) return;
          _inspectedRevision = captured;
          final next = Map<String, LocalCopyStatus>.of(_statuses)
            ..addAll(result);
          _statuses = next;
          notifyListeners();
        })
        .onError<Object>((_, _) {
          // Keep the previous map. A refresh or account change reads again.
        });
  }

  void _rebuildCloudStatuses() {
    final actions = cloudActions;
    if (actions == null) return;
    var changed = false;
    final next = Map<String, LocalCopyStatus>.of(_statuses);
    for (final project in projects) {
      if (!project.isCloud) continue;
      final status = LocalCopyInspector.fromCloudCache(actions.status(project));
      if (next[project.id] != status) {
        next[project.id] = status;
        changed = true;
      }
    }
    if (changed) {
      _statuses = next;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    cloudActions?.removeListener(_onCloudChanged);
    _inspectedRevision = revision;
    super.dispose();
  }
}

/// 云项目「本机有没有下载 + 下载了就读本地 git」的状态读取。
///
/// [LocalCopyInspector.inspect] 拒绝云项目（缓存状态请走 fromCloudCache）；
/// 这里只查本地：目录不在 → [LocalCopyStatus.notDownloaded]，卡片据此显示
/// 明确文案而不是一直空等；目录在（已下载）→ 按同路径的本地项目照常读
/// git。
Future<LocalCopyStatus> inspectCloudLocalCopy(
  Project project,
  LocalCopyInspector inspector,
) async {
  if (!await Directory(project.path).exists()) {
    return LocalCopyStatus.notDownloaded;
  }
  return inspector.inspect(
    Project.create(name: project.name, path: project.path),
  );
}
