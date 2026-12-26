import 'package:flutter/foundation.dart';

import '../host/host_models.dart';
import '../host/remote_identity.dart';
import '../models/project.dart';
import 'account_project_store.dart';
import 'local_copy.dart';

/// A folder of a project on this device.
@immutable
class LocalCopy {
  const LocalCopy({required this.project, required this.status});

  final Project project;
  final LocalCopyStatus status;
}

/// One project, wherever its copies are.
///
/// The account entry, the cloud project, the repository and the folders on this
/// device are copies of the same project, not different kinds of projects.
class WorkbenchProject {
  WorkbenchProject._();

  AccountProjectEntry? _account;
  HostRepository? _repository;
  LocalCopy? _cloud;
  final List<LocalCopy> _locals = [];

  AccountProjectEntry? get account => _account;
  HostRepository? get repository => _repository;

  /// The existing cloud project with its cache on this device.
  LocalCopy? get cloud => _cloud;

  /// Folders on this device. Usually one. Two clones of a repository are two.
  List<LocalCopy> get locals => List.unmodifiable(_locals);

  String get name =>
      _account?.content.name ??
      (_locals.isNotEmpty
          ? _locals.first.project.name
          : _cloud?.project.name ?? _repository!.name);

  /// The best copy on this device. A project that exists only elsewhere is not
  /// downloaded.
  LocalCopyStatus get onThisDevice {
    // A failed copy never hides a usable one.
    int rank(LocalCopyStatus status) => switch (status.phase) {
      LocalCopyPhase.notDownloaded => 0,
      LocalCopyPhase.failed => 1,
      LocalCopyPhase.downloading => 2,
      LocalCopyPhase.partial => 3,
      LocalCopyPhase.complete => 4,
    };
    LocalCopyStatus? best;
    for (final copy in [..._locals, ?_cloud]) {
      if (best == null || rank(copy.status) > rank(best)) best = copy.status;
    }
    return best ?? LocalCopyStatus.notDownloaded;
  }

  bool get isFavorite =>
      _locals.any((copy) => copy.project.favorite) ||
      (_cloud?.project.favorite ?? false);

  /// Other devices that hold a copy, by their display name.
  List<String> devicesExcept(String deviceId) => [
    for (final device in _account?.devices ?? const [])
      if (device.id != deviceId) device.name,
  ];
}

/// Combines every known copy into one list without duplicates.
///
/// Copies belong together when an account entry binds them, when the platform
/// gives them the same repository number, or when their addresses point to the
/// same repository. An equal name alone never joins two projects. Nothing is
/// dropped: a copy without a match becomes a project of its own.
///
/// The order is stable: account projects, repositories, cloud projects and
/// folders, each in the order they came in.
List<WorkbenchProject> buildProjectCatalog({
  Iterable<AccountProjectEntry> account = const [],
  Iterable<HostRepository> repositories = const [],
  Iterable<Project> projects = const [],
  Map<String, LocalCopyStatus> statuses = const {},
}) {
  final result = <WorkbenchProject>[];
  final byKey = <Object, WorkbenchProject>{};

  void join(WorkbenchProject project, Iterable<Object?> keys) {
    for (final key in keys) {
      if (key != null) byKey.putIfAbsent(key, () => project);
    }
  }

  WorkbenchProject find(
    List<Object?> keys,
    bool Function(WorkbenchProject) fits,
  ) {
    for (final key in keys) {
      final match = key == null ? null : byKey[key];
      if (match != null && fits(match)) return match;
    }
    final created = WorkbenchProject._();
    result.add(created);
    return created;
  }

  for (final entry in account) {
    // Two entries stay two projects, even if their bindings overlap.
    final project = WorkbenchProject._().._account = entry;
    result.add(project);
    final content = entry.content;
    final primary = content.primary;
    join(project, [
      _CloudKey.of(content.cloudProjectId),
      if (primary?.repoId case final repoId?)
        _RepositoryKey(primary!.provider, repoId),
      primary?.identity,
    ]);
  }
  // Backups come last, so a repository that is a project itself keeps its name.
  for (final project in result.toList()) {
    join(project, [
      for (final mirror in project._account!.content.mirrors) mirror.identity,
    ]);
  }
  for (final repository in repositories) {
    final keys = <Object?>[
      _RepositoryKey(repository.hostId, repository.id),
      RemoteIdentity.parse(repository.cloneUrl),
    ];
    final project = find(keys, (match) => match._repository == null);
    project._repository = repository;
    join(project, keys);
  }
  final local = <Project>[];
  for (final project in projects) {
    final cloudId = project.cloudId;
    if (cloudId == null) {
      local.add(project);
      continue;
    }
    final keys = [_CloudKey.of(cloudId)];
    final match = find(keys, (match) => match._cloud == null);
    match._cloud = LocalCopy(
      project: project,
      status: statuses[project.id] ?? LocalCopyStatus.notDownloaded,
    );
    join(match, keys);
  }
  for (final project in local) {
    final status =
        statuses[project.id] ??
        const LocalCopyStatus(phase: LocalCopyPhase.complete);
    final keys = [status.origin];
    final match = find(keys, (_) => true);
    match._locals.add(LocalCopy(project: project, status: status));
    join(match, keys);
  }
  return result;
}

@immutable
class _CloudKey {
  const _CloudKey(this.id);

  static _CloudKey? of(String? id) => id == null ? null : _CloudKey(id);

  final String id;

  @override
  bool operator ==(Object other) => other is _CloudKey && other.id == id;

  @override
  int get hashCode => Object.hash(_CloudKey, id);
}

@immutable
class _RepositoryKey {
  const _RepositoryKey(this.host, this.id);

  final String host;
  final String id;

  @override
  bool operator ==(Object other) =>
      other is _RepositoryKey && other.host == host && other.id == id;

  @override
  int get hashCode => Object.hash(host, id);
}
