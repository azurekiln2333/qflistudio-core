import 'dart:convert';

import '../../git/git_models.dart';
import '../../github/github_api.dart';
import '../../github/github_auth_controller.dart';
import '../../github/github_models.dart';
import '../git_host.dart';

/// GitHub behind the shared host interface.
///
/// The app-wide [GitHubAuthController] stays the owner of the session, so the
/// existing connection panel, repository list and clone flow keep working on
/// the same account. This adapter adds no second sign-in and no second token.
class GitHubHost extends GitHost {
  GitHubHost({required GitHubAuthController auth, required GitHubApi api})
    : _auth = auth,
      _api = api;

  static const String hostId = 'github';

  final GitHubAuthController _auth;
  final GitHubApi _api;

  @override
  final HostInfo info = HostInfo(
    id: hostId,
    name: 'GitHub',
    webUrl: Uri.https('github.com', '/'),
  );

  @override
  Set<HostCapability> get capabilities => const {
    HostCapability.git,
    HostCapability.listRepositories,
    HostCapability.createRepository,
    HostCapability.changeRequest,
    HostCapability.merge,
    HostCapability.builds,
    HostCapability.buildLogs,
    HostCapability.artifacts,
  };

  @override
  List<HostSignInMethod> get signInMethods => const [
    HostSignInMethod.deviceCode,
    HostSignInMethod.accessToken,
  ];

  @override
  HostAccount? get account {
    final account = _auth.account;
    if (_auth.status != GitHubAuthStatus.authenticated || account == null) {
      return null;
    }
    return HostAccount(
      id: '${account.id}',
      login: account.login,
      name: account.name,
    );
  }

  @override
  bool owns(RemoteIdentity remote) => remote.host == 'github.com';

  /// The device-code step shows its code through
  /// [GitHubAuthController.deviceAuthorization], as the connection panel does.
  @override
  Future<HostAccount> signIn(
    HostSignInMethod method, {
    String? accessToken,
  }) async {
    switch (method) {
      case HostSignInMethod.deviceCode:
        await _auth.beginDeviceOAuth();
      case HostSignInMethod.accessToken:
        await _auth.signInWithPat(accessToken ?? '');
      case HostSignInMethod.sshKey:
        throw const HostException(
          HostErrorKind.unsupported,
          'GitHub 目前不支持用 SSH 密钥登录。',
        );
    }
    final signedIn = account;
    if (signedIn != null) return signedIn;
    throw HostException(
      HostErrorKind.signInRequired,
      _auth.errorMessage ?? 'GitHub 登录没有完成。',
    );
  }

  @override
  Future<void> signOut() => _auth.disconnect();

  @override
  Future<GitCredentials?> gitCredentials() async {
    final credential = await _auth.freshCloneCredential();
    return credential == null
        ? null
        : GitCredentials(
            username: credential.username,
            token: credential.token,
          );
  }

  @override
  Future<HostRepositoryPage> listRepositories({String? cursor}) =>
      _call((token) async {
        final page = await _api.listRepositories(
          token: token,
          pageUri: cursor == null ? null : Uri.parse(cursor),
        );
        return HostRepositoryPage(
          repositories: page.repositories.map(_repository).toList(),
          nextCursor: page.nextPageUri?.toString(),
        );
      });

  @override
  Future<HostRepository> repository(String fullName) => _call(
    (token) async =>
        _repository(await _api.getRepository(fullName, token: token)),
  );

  @override
  Future<HostRepository> createRepository(
    String name, {
    required bool isPrivate,
  }) => _call((token) async {
    final json = await _api.requestJson(
      'POST',
      ['user', 'repos'],
      token: token,
      body: {'name': name, 'private': isPrivate},
    );
    return _repository(_api.parseRepository(json));
  });

  @override
  Future<ChangeRequest> openChange(
    HostRepository repository,
    String branch, {
    required String title,
    String body = '',
    String? baseBranch,
  }) => _call((token) async {
    final base = baseBranch ?? repository.defaultBranch;
    if (base == null || base.isEmpty) {
      throw const HostException(HostErrorKind.invalid, '仓库没有默认分支，请指定要合入的分支。');
    }
    final pulls = _path(repository, ['pulls']);
    final owner = repository.fullName.split('/').first;
    final open = await _api.requestJson(
      'GET',
      pulls,
      token: token,
      query: {'state': 'open', 'head': '$owner:$branch', 'base': base},
    );
    if (open is List && open.isNotEmpty) {
      return _change(repository, open.first);
    }
    return _change(
      repository,
      await _api.requestJson(
        'POST',
        pulls,
        token: token,
        body: {'title': title, 'body': body, 'head': branch, 'base': base},
      ),
    );
  });

  @override
  Future<ChangeRequest> refreshChange(ChangeRequest change) => _call(
    (token) async => _change(
      change.repository,
      await _api.requestJson(
        'GET',
        _path(change.repository, ['pulls', '${change.number}']),
        token: token,
      ),
    ),
  );

  @override
  Future<void> merge(ChangeRequest change) => _call((token) async {
    final json = await _api.requestJson(
      'PUT',
      _path(change.repository, ['pulls', '${change.number}', 'merge']),
      token: token,
      body: {'sha': change.headCommit},
    );
    if (json is! Map || json['merged'] != true) {
      throw const HostException(HostErrorKind.conflict, 'GitHub 没有合并这个改动。');
    }
  });

  @override
  Future<List<HostBuild>> builds(HostRepository repository, String commit) =>
      _call((token) async {
        final json = await _api.requestJson(
          'GET',
          _path(repository, ['actions', 'runs']),
          token: token,
          query: {'head_sha': commit, 'per_page': '100'},
        );
        return [
          for (final run in _items(json, 'workflow_runs'))
            _build(repository, run),
        ];
      });

  @override
  Future<String> failedLog(HostBuild build, {int maxBytes = 256 * 1024}) =>
      _call((token) async {
        final json = await _api.requestJson(
          'GET',
          _path(build.repository, ['actions', 'runs', build.id, 'jobs']),
          token: token,
          query: {'filter': 'latest', 'per_page': '100'},
        );
        final log = StringBuffer();
        for (final job in _items(json, 'jobs')) {
          if (_state(job) != HostBuildState.failed) continue;
          final download = await _api.openDownload(
            _path(build.repository, [
              'actions',
              'jobs',
              '${_number(job, 'id')}',
              'logs',
            ]),
            token: token,
          );
          log
            ..writeln('== ${_text(job, 'name')} ==')
            ..writeln(await _tail(download.bytes, maxBytes));
        }
        return log.toString();
      });

  @override
  Future<List<HostBuildFile>> files(HostBuild build) => _call((token) async {
    final json = await _api.requestJson(
      'GET',
      _path(build.repository, ['actions', 'runs', build.id, 'artifacts']),
      token: token,
      query: {'per_page': '100'},
    );
    return [
      for (final file in _items(json, 'artifacts'))
        HostBuildFile(
          build: build,
          id: '${_number(file, 'id')}',
          name: _text(file, 'name'),
          sizeBytes: _number(file, 'size_in_bytes'),
          expired: file['expired'] == true,
          expiresAt: _time(file['expires_at']),
        ),
    ];
  });

  /// GitHub delivers every artifact as a ZIP archive.
  @override
  Future<HostDownload> download(HostBuildFile file) => _call((token) async {
    final download = await _api.openDownload(
      _path(file.build.repository, ['actions', 'artifacts', file.id, 'zip']),
      token: token,
    );
    return HostDownload(bytes: download.bytes, length: download.length);
  });

  Future<T> _call<T>(Future<T> Function(String token) request) async {
    if (account == null) {
      throw const HostException(HostErrorKind.signInRequired, '请先登录 GitHub。');
    }
    try {
      return await _auth.withAccessToken(request);
    } on GitHubApiException catch (error) {
      throw HostException(switch (error.statusCode) {
        401 => HostErrorKind.signInRequired,
        403 => HostErrorKind.forbidden,
        404 || 410 => HostErrorKind.notFound,
        405 || 409 => HostErrorKind.conflict,
        422 => HostErrorKind.invalid,
        429 => HostErrorKind.rateLimited,
        _ => HostErrorKind.unavailable,
      }, error.message);
    }
  }

  List<String> _path(HostRepository repository, List<String> rest) => [
    'repos',
    ...GitHubApi.repositorySegments(repository.fullName),
    ...rest,
  ];

  HostRepository _repository(GitHubRepository source) => HostRepository(
    hostId: hostId,
    id: '${source.id}',
    fullName: source.fullName,
    cloneUrl: source.cloneUrl,
    webUrl: source.htmlUrl,
    isPrivate: source.isPrivate,
    description: source.description,
    defaultBranch: source.defaultBranch,
    archived: source.archived,
    isFork: source.isFork,
    forkOf: source.parentHtmlUrl,
    sizeBytes: source.sizeKb == null ? null : source.sizeKb! * 1024,
    pushedAt: source.pushedAt,
  );

  ChangeRequest _change(HostRepository repository, Object? json) {
    if (json is! Map<String, dynamic>) throw _malformed;
    if (json case {
      'number': final int number,
      'title': final String title,
      'html_url': final String url,
      'state': final String state,
      'head': {'ref': final String head, 'sha': final String commit},
      'base': {'ref': final String base},
    }) {
      return ChangeRequest(
        repository: repository,
        number: number,
        title: title,
        webUrl: url,
        branch: head,
        baseBranch: base,
        headCommit: commit,
        isOpen: state == 'open',
        isMerged: json['merged'] == true || json['merged_at'] != null,
        canMerge: switch (json['mergeable']) {
          final bool value => value,
          _ => null,
        },
      );
    }
    throw _malformed;
  }

  HostBuild _build(HostRepository repository, Map<Object?, Object?> run) =>
      HostBuild(
        repository: repository,
        id: '${_number(run, 'id')}',
        // A workflow without a name is listed by its file path.
        name: _text(run, run['name'] is String ? 'name' : 'path'),
        commit: _text(run, 'head_sha'),
        state: _state(run),
        webUrl: _text(run, 'html_url'),
        branch: run['head_branch'] as String?,
        startedAt: _time(run['run_started_at']),
        updatedAt: _time(run['updated_at']),
      );

  /// Runs and jobs share the same status and conclusion words.
  static HostBuildState _state(Map<Object?, Object?> json) =>
      switch ((json['status'], json['conclusion'])) {
        ('completed', 'success' || 'neutral') => HostBuildState.passed,
        ('completed', 'cancelled' || 'stale') => HostBuildState.cancelled,
        ('completed', 'skipped') => HostBuildState.skipped,
        ('completed', 'action_required') ||
        ('waiting', _) => HostBuildState.needsAction,
        ('completed', _) => HostBuildState.failed,
        ('in_progress', _) => HostBuildState.running,
        _ => HostBuildState.queued,
      };

  static Iterable<Map<Object?, Object?>> _items(Object? json, String key) {
    final items = json is Map ? json[key] : null;
    if (items is! List) throw _malformed;
    return items.whereType<Map<Object?, Object?>>();
  }

  static int _number(Map<Object?, Object?> json, String key) =>
      switch (json[key]) {
        final int value => value,
        _ => throw _malformed,
      };

  static String _text(Map<Object?, Object?> json, String key) =>
      switch (json[key]) {
        final String value => value,
        _ => throw _malformed,
      };

  static DateTime? _time(Object? value) =>
      value is String ? DateTime.tryParse(value) : null;

  static const HostException _malformed = HostException(
    HostErrorKind.unavailable,
    'GitHub 返回了无效响应。',
  );

  /// Keeps the last [maxBytes]: a job log ends with the reason it failed.
  static Future<String> _tail(Stream<List<int>> stream, int maxBytes) async {
    var kept = <int>[];
    await for (final chunk in stream) {
      kept.addAll(chunk);
      // Trim in large steps, so a long log is not copied for each chunk.
      if (kept.length > maxBytes * 2) {
        kept = kept.sublist(kept.length - maxBytes);
      }
    }
    if (kept.length > maxBytes) kept = kept.sublist(kept.length - maxBytes);
    return utf8.decode(kept, allowMalformed: true);
  }
}
