import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../git/git_backend.dart';
import '../host/remote_identity.dart';
import '../models/cloud_project.dart';
import '../models/project.dart';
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

  /// 注入的后端；null 表示使用默认 [GitBackendFactory.open]。
  final GitBackend Function(String root)? _openGit;

  Future<LocalCopyStatus> inspect(Project project) async {
    if (project.isCloud) {
      throw ArgumentError.value(project.id, 'project', 'use fromCloudCache');
    }
    if (!await Directory(project.path).exists()) {
      return LocalCopyStatus.notDownloaded;
    }
    final openGit = _openGit;
    // Skip spawning a Git child for a folder that has no `.git` entry of its
    // own. The snapshot probe forks a real `git rev-parse` process; for a
    // plain folder that is wasted work, and inside a fake-async test clock the
    // child never reports an exit code, which leaves the 2-minute timeout
    // timer pending. A `.git` entry is a directory for a normal clone and a
    // file for a linked worktree, so accept either before touching Git.
    // Only the default filesystem backend gets this precheck; an injected
    // backend (tests use fakes) keeps going straight to snapshot()/tracking().
    if (openGit == null) {
      final gitMarker = p.join(project.path, '.git');
      final isGitCheckout =
          await Directory(gitMarker).exists() || await File(gitMarker).exists();
      if (!isGitCheckout) return LocalCopyStatus(phase: _filesPhase(project));
    }
    final files = _filesPhase(project);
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

  LocalCopyPhase _filesPhase(Project project) =>
      project.placeholder || (project.isDevice && !project.filesPulled)
      ? LocalCopyPhase.partial
      : LocalCopyPhase.complete;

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
