import '../git/git_models.dart';
import 'host_models.dart';
import 'remote_identity.dart';

export 'host_models.dart';
export 'remote_identity.dart';

/// One hosting platform behind the interface that every platform shares.
///
/// An adapter declares [capabilities] and overrides the matching methods. The
/// others keep the default, which throws [HostErrorKind.unsupported]. Callers
/// check [can] and never test for a concrete platform.
abstract class GitHost {
  HostInfo get info;

  Set<HostCapability> get capabilities;

  List<HostSignInMethod> get signInMethods;

  /// Null when nobody is signed in on this device.
  HostAccount? get account;

  bool can(HostCapability capability) => capabilities.contains(capability);

  /// True when this host serves [remote].
  bool owns(RemoteIdentity remote);

  /// Signs in and returns the account. [accessToken] is required for
  /// [HostSignInMethod.accessToken] and ignored for the other methods.
  Future<HostAccount> signIn(HostSignInMethod method, {String? accessToken});

  Future<void> signOut();

  /// Credentials for one HTTPS Git operation, renewed when they expired.
  ///
  /// Read them again for each operation. Null means anonymous access.
  Future<GitCredentials?> gitCredentials() =>
      _unsupported(HostCapability.git);

  Future<HostRepositoryPage> listRepositories({String? cursor}) =>
      _unsupported(HostCapability.listRepositories);

  /// One repository with the details that lists leave out.
  Future<HostRepository> repository(String fullName) =>
      _unsupported(HostCapability.listRepositories);

  Future<HostRepository> createRepository(
    String name, {
    required bool isPrivate,
  }) => _unsupported(HostCapability.createRepository);

  /// Opens a change request for [branch], or returns the one already open.
  Future<ChangeRequest> openChange(
    HostRepository repository,
    String branch, {
    required String title,
    String body = '',
    String? baseBranch,
  }) => _unsupported(HostCapability.changeRequest);

  /// Reads the current state of [change].
  Future<ChangeRequest> refreshChange(ChangeRequest change) =>
      _unsupported(HostCapability.changeRequest);

  /// Merges [change] if its branch still ends at [ChangeRequest.headCommit].
  Future<void> merge(ChangeRequest change) =>
      _unsupported(HostCapability.merge);

  /// The builds of [commit], the newest first. Empty when none started yet.
  Future<List<HostBuild>> builds(HostRepository repository, String commit) =>
      _unsupported(HostCapability.builds);

  /// The end of the logs of all failed jobs, at most [maxBytes] for each job.
  ///
  /// The text can contain anything the build printed. Remove secrets before it
  /// leaves the device.
  Future<String> failedLog(HostBuild build, {int maxBytes = 256 * 1024}) =>
      _unsupported(HostCapability.buildLogs);

  Future<List<HostBuildFile>> files(HostBuild build) =>
      _unsupported(HostCapability.artifacts);

  Future<HostDownload> download(HostBuildFile file) =>
      _unsupported(HostCapability.artifacts);

  Future<T> _unsupported<T>(HostCapability capability) => Future<T>.error(
    HostException(
      HostErrorKind.unsupported,
      '${info.name} 不支持这个操作（${capability.name}）。',
    ),
  );
}
