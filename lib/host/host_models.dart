import 'package:flutter/foundation.dart';

/// What a hosting platform can do. The UI offers only what a host declares.
enum HostCapability {
  /// Fetch, clone and push over HTTPS with [GitHost.gitCredentials].
  git,
  listRepositories,
  createRepository,

  /// Open a pull request, a merge request or the platform's equivalent.
  changeRequest,
  merge,
  builds,
  buildLogs,
  artifacts,
}

/// The ways to sign in, in the order the UI should offer them.
enum HostSignInMethod { deviceCode, accessToken, sshKey }

@immutable
class HostInfo {
  const HostInfo({required this.id, required this.name, required this.webUrl});

  /// Stable lower-case key, stored in the account project list as `provider`.
  final String id;
  final String name;
  final Uri webUrl;
}

/// The signed-in account on one host. It never holds a token.
@immutable
class HostAccount {
  const HostAccount({required this.id, required this.login, this.name});

  final String id;
  final String login;
  final String? name;
}

@immutable
class HostRepository {
  const HostRepository({
    required this.hostId,
    required this.id,
    required this.fullName,
    required this.cloneUrl,
    required this.webUrl,
    required this.isPrivate,
    this.description,
    this.defaultBranch,
    this.archived = false,
    this.isFork = false,
    this.forkOf,
    this.sizeBytes,
    this.pushedAt,
  });

  final String hostId;

  /// The platform's own number. It survives a rename and a transfer.
  final String id;

  /// Owner and name, as the platform writes them.
  final String fullName;

  /// HTTPS address without credentials.
  final String cloneUrl;
  final String webUrl;
  final bool isPrivate;
  final String? description;
  final String? defaultBranch;
  final bool archived;
  final bool isFork;

  /// Web address of the fork source. Lists leave it out, because GitHub returns
  /// it only for a single repository. Read it with [GitHost.repository].
  final String? forkOf;

  /// Size on the platform. A clone on a device can be larger.
  final int? sizeBytes;
  final DateTime? pushedAt;

  String get name => fullName.substring(fullName.lastIndexOf('/') + 1);
}

@immutable
class HostRepositoryPage {
  const HostRepositoryPage({required this.repositories, this.nextCursor});

  final List<HostRepository> repositories;

  /// Pass it to the next [GitHost.listRepositories] call. Null after the last.
  final String? nextCursor;
}

/// One proposed merge, called pull request or merge request by the platform.
@immutable
class ChangeRequest {
  const ChangeRequest({
    required this.repository,
    required this.number,
    required this.title,
    required this.webUrl,
    required this.branch,
    required this.baseBranch,
    required this.headCommit,
    required this.isOpen,
    required this.isMerged,
    this.canMerge,
  });

  final HostRepository repository;
  final int number;
  final String title;
  final String webUrl;
  final String branch;
  final String baseBranch;

  /// A merge applies to exactly this commit, the one that was built and tried.
  final String headCommit;
  final bool isOpen;
  final bool isMerged;

  /// Null while the platform still computes it.
  final bool? canMerge;
}

enum HostBuildState {
  queued,
  running,
  passed,
  failed,
  cancelled,
  skipped,

  /// The platform waits for a person, for example to approve the run.
  needsAction,
}

@immutable
class HostBuild {
  const HostBuild({
    required this.repository,
    required this.id,
    required this.name,
    required this.commit,
    required this.state,
    required this.webUrl,
    this.branch,
    this.startedAt,
    this.updatedAt,
  });

  final HostRepository repository;
  final String id;
  final String name;
  final String commit;
  final HostBuildState state;
  final String webUrl;
  final String? branch;
  final DateTime? startedAt;
  final DateTime? updatedAt;

  bool get isFinished =>
      state != HostBuildState.queued &&
      state != HostBuildState.running &&
      state != HostBuildState.needsAction;
}

/// A file that a build kept, such as an installer or a web bundle.
@immutable
class HostBuildFile {
  const HostBuildFile({
    required this.build,
    required this.id,
    required this.name,
    required this.sizeBytes,
    required this.expired,
    this.expiresAt,
  });

  final HostBuild build;
  final String id;
  final String name;
  final int sizeBytes;

  /// The platform already deleted the content.
  final bool expired;
  final DateTime? expiresAt;
}

/// A started download. Listen to [bytes] once, or cancel the subscription.
class HostDownload {
  const HostDownload({required this.bytes, this.length});

  final Stream<List<int>> bytes;
  final int? length;
}

enum HostErrorKind {
  /// The host does not declare the capability.
  unsupported,
  signInRequired,

  /// The account or the app has no permission for this repository.
  forbidden,
  notFound,

  /// The commit moved, or the change cannot be merged as it is.
  conflict,
  rateLimited,

  /// No connection, a timeout or a server error. A later retry can work.
  unavailable,
  invalid,
}

/// A host failure with a message that is safe to show. It holds no token.
class HostException implements Exception {
  const HostException(this.kind, this.message);

  final HostErrorKind kind;
  final String message;

  @override
  String toString() => message;
}
