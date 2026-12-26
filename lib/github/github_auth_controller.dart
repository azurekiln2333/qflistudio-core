import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/git_clone_service.dart';
import 'github_api.dart';
import 'github_credential_store.dart';
import 'github_models.dart';
import 'github_token_session.dart';

/// Compile-time public GitHub OAuth App client ID.
///
/// A release may omit this define. The controller then reports OAuth as
/// unavailable and leaves PAT as an explicit alternative; no client secret is
/// required or accepted.
const String qfliGitHubClientId = String.fromEnvironment(
  'QFLI_GITHUB_CLIENT_ID',
);

/// A session and the exact vault value it was read from or written as.
typedef _StoredSession = ({GitHubTokenSession session, String stored});

/// Observable auth, repository listing and clone handoff for GitHub.
///
/// Constructing this controller starts no I/O. The host explicitly calls
/// [restore] and disposes it with its page/scope. This makes a fake subclass
/// safe for picker widget tests and keeps auth from surprising app startup.
class GitHubAuthController extends ChangeNotifier {
  GitHubAuthController({
    String? clientId,
    GitHubCredentialStore? credentialStore,
    GitHubApi? api,
    Future<void> Function(Uri uri)? openBrowser,
    Future<void> Function(Duration duration)? sleep,
    DateTime Function()? clock,
  }) : clientId = clientId ?? qfliGitHubClientId,
       _credentialStore = credentialStore ?? FlutterGitHubCredentialStore(),
       _api = api ?? GitHubApi(),
       _ownsApi = api == null,
       _openBrowser = openBrowser,
       _sleep = sleep ?? Future<void>.delayed,
       _clock = clock ?? DateTime.now;

  /// Tokens this close to expiry are renewed before they are used.
  static const Duration tokenRenewalMargin = Duration(minutes: 5);

  final String clientId;
  final GitHubCredentialStore _credentialStore;
  final GitHubApi _api;
  final bool _ownsApi;
  final Future<void> Function(Uri uri)? _openBrowser;
  final Future<void> Function(Duration duration) _sleep;
  final DateTime Function() _clock;

  GitHubAuthStatus _status = GitHubAuthStatus.signedOut;
  GitHubAuthMethod? _authMethod;
  GitHubAccount? _account;
  GitHubDeviceAuthorization? _deviceAuthorization;
  String? _errorMessage;
  int? _errorStatusCode;
  GitHubTokenSession? _session;

  /// The exact vault value [_session] was read from or written as.
  String? _storedCredential;
  String? _credentialUsername;
  bool _isBusy = false;
  bool _isLoadingRepositories = false;
  bool _hasMoreRepositories = false;
  int _repositoryPage = 0;
  Uri? _nextPageUri;
  final List<GitHubRepository> _repositories = <GitHubRepository>[];
  final Set<int> _selectedIds = <int>{};
  int _generation = 0;
  int _repositoryGeneration = 0;
  bool _disposed = false;
  bool _hasConnection = false;
  Future<void>? _restoreFuture;

  String? get _accessToken => _session?.accessToken;

  GitHubAuthStatus get status => _status;

  /// Keep the repository tab available after an expired credential. Only an
  /// explicit disconnect removes the connection from the application's UI.
  bool get hasConnection => _hasConnection;
  GitHubAuthMethod? get authMethod => _authMethod;
  GitHubAccount? get account => _account;
  GitHubDeviceAuthorization? get deviceAuthorization => _deviceAuthorization;
  String? get errorMessage => _errorMessage;

  /// HTTP status for the current typed API error, when one is available.
  int? get errorStatusCode => _errorStatusCode;
  bool get isBusy => _isBusy;
  bool get isLoadingRepositories => _isLoadingRepositories;
  bool get hasMoreRepositories => _hasMoreRepositories;
  int get repositoryPage => _repositoryPage;
  List<GitHubRepository> get repositories =>
      List<GitHubRepository>.unmodifiable(_repositories);
  Set<int> get selectedRepositoryIds => Set<int>.unmodifiable(_selectedIds);

  List<GitHubRepository> get selectedRepositories =>
      List<GitHubRepository>.unmodifiable(
        _repositories.where(
          (repository) => _selectedIds.contains(repository.id),
        ),
      );

  GitHubCloneCredential? get cloneCredential {
    final token = _accessToken;
    final username = _credentialUsername;
    if (_status != GitHubAuthStatus.authenticated ||
        token == null ||
        username == null ||
        !_isCurrent(_generation)) {
      return null;
    }
    return GitHubCloneCredential(username: username, token: token);
  }

  /// [cloneCredential] after renewing an expired token.
  ///
  /// Returns null when nobody is signed in or GitHub refused the renewal. The
  /// failure is recorded like any other GitHub error.
  Future<GitHubCloneCredential?> freshCloneCredential() async {
    await _restoreFuture;
    if (_status != GitHubAuthStatus.authenticated) return null;
    final generation = _generation;
    try {
      await _renewIfExpiring();
    } on Object catch (error) {
      if (_isCurrent(generation)) {
        _recordError(error);
        _notify();
      }
      return null;
    }
    return cloneCredential;
  }

  /// Reads the vault once. The default constructor itself performs no I/O.
  Future<void> restore() => _restoreFuture ??= _restore();

  Future<void> _restore() async {
    if (_status == GitHubAuthStatus.authenticated || _disposed) return;
    final generation = _beginIntent();
    _setBusy(true, status: GitHubAuthStatus.loading);
    try {
      // A restore read must not hold the mutation queue. `disconnect()` awaits
      // that queue, so a stalled vault read would block sign-out and every
      // later credential operation in the process. The generation fence below
      // already discards a stale result, so the read needs no serialization.
      final stored = await _credentialStore.readAccessToken();
      if (!_isCurrent(generation)) return;
      if (stored == null || stored.isEmpty) {
        _clearIdentity(keepStatus: true);
        _status = GitHubAuthStatus.signedOut;
        _clearError();
        _notify();
        return;
      }
      _hasConnection = true;
      await _finishRestore(stored, generation);
    } on Object catch (error) {
      if (!_isCurrent(generation)) return;
      _clearIdentity(keepStatus: true);
      _status = GitHubAuthStatus.error;
      _recordError(error);
      _notify();
    } finally {
      if (_isCurrent(generation)) _setBusy(false);
    }
  }

  Future<void> _finishRestore(String stored, int generation) async {
    var pair = (session: GitHubTokenSession.decode(stored), stored: stored);
    final renewable = pair.session.canRefresh;
    Future<void> finish() => _finishAuthentication(
      session: pair.session,
      stored: pair.stored,
      method: renewable
          ? GitHubAuthMethod.oauthDevice
          : GitHubAuthMethod.personalAccessToken,
      persist: false,
      generation: generation,
    );
    if (renewable &&
        !pair.session.expiresWithin(_clock(), tokenRenewalMargin)) {
      try {
        return await finish();
      } on GitHubApiException catch (error) {
        // The device clock may be wrong, or GitHub ended the token early.
        if (error.statusCode != 401) rethrow;
      }
    }
    if (renewable) {
      if (!_isCurrent(generation)) return;
      pair = await _exchange(pair.session, pair.stored);
      if (!_isCurrent(generation)) return;
    }
    await finish();
  }

  /// Starts GitHub OAuth device flow and polls until a terminal result.
  Future<void> beginDeviceOAuth() async {
    if (_disposed || _isBusy) return;
    if (clientId.trim().isEmpty) {
      _status = GitHubAuthStatus.error;
      _errorMessage =
          'GitHub OAuth 尚未配置客户端 ID；请联系发布方配置 QFLI_GITHUB_CLIENT_ID，或使用 PAT。';
      _errorStatusCode = null;
      _notify();
      return;
    }
    if (!_credentialStore.isAvailable) {
      _status = GitHubAuthStatus.error;
      _errorMessage = '此平台没有可用的 GitHub 安全存储，无法安全登录。';
      _errorStatusCode = null;
      _notify();
      return;
    }
    final generation = _beginIntent();
    _clearIdentity(keepStatus: true);
    _setBusy(true, status: GitHubAuthStatus.loading);
    try {
      final privateDevice = await _api.requestDeviceCode(clientId.trim());
      if (!_isCurrent(generation)) return;
      _deviceAuthorization = GitHubDeviceAuthorization(
        userCode: privateDevice.userCode,
        verificationUri: privateDevice.verificationUri,
        expiresAt: privateDevice.expiresAt,
        pollingInterval: privateDevice.pollingInterval,
      );
      _status = GitHubAuthStatus.awaitingDeviceAuthorization;
      _clearError();
      _notify();

      // Browser failure does not invalidate the device grant. The picker keeps
      // the verification URL and user code available for copy/manual entry.
      try {
        await _openBrowser?.call(privateDevice.verificationUri);
      } on Object {
        // Deliberately do not expose platform/browser exception details.
      }

      var interval = privateDevice.pollingInterval;
      while (_isCurrent(generation) &&
          _clock().isBefore(privateDevice.expiresAt)) {
        await _sleep(interval);
        if (!_isCurrent(generation)) return;
        if (!_clock().isBefore(privateDevice.expiresAt)) break;
        final poll = await _api.pollDeviceToken(
          clientId: clientId.trim(),
          deviceCode: privateDevice.deviceCode,
        );
        if (!_isCurrent(generation)) return;
        switch (poll.status) {
          case GitHubTokenPollStatus.pending:
            continue;
          case GitHubTokenPollStatus.slowDown:
            interval += const Duration(seconds: 5);
            continue;
          case GitHubTokenPollStatus.authorized:
            final token = poll.token;
            if (token == null || token.isEmpty) {
              throw const GitHubApiException('GitHub OAuth 未返回访问凭据。');
            }
            final session = GitHubTokenSession.fromGrant(
              poll.grant ?? GitHubTokenGrant(accessToken: token),
              _clock(),
            );
            await _finishAuthentication(
              session: session,
              stored: session.encode(),
              method: GitHubAuthMethod.oauthDevice,
              persist: true,
              generation: generation,
            );
            return;
          case GitHubTokenPollStatus.denied:
            _setAuthFailureMessage(generation, '用户拒绝了 GitHub OAuth 授权。');
            return;
          case GitHubTokenPollStatus.expired:
            _setAuthFailureMessage(generation, 'GitHub OAuth 授权码已过期，请重新开始。');
            return;
          case GitHubTokenPollStatus.failed:
            _setAuthFailureMessage(
              generation,
              poll.message ?? 'GitHub OAuth 授权失败，请重试。',
            );
            return;
        }
      }
      if (_isCurrent(generation)) {
        _setAuthFailureMessage(generation, 'GitHub OAuth 授权超时，请重新开始。');
      }
    } on Object catch (error) {
      if (_isCurrent(generation)) {
        _setAuthFailure(generation, error);
      }
    } finally {
      if (_isCurrent(generation)) _setBusy(false);
    }
  }

  Future<void> cancelDeviceOAuth() async {
    if (_disposed) return;
    if (_status != GitHubAuthStatus.awaitingDeviceAuthorization &&
        _status != GitHubAuthStatus.loading) {
      return;
    }
    _invalidateIntent();
    _clearSession();
    _credentialUsername = null;
    _account = null;
    _authMethod = null;
    _deviceAuthorization = null;
    _status = GitHubAuthStatus.signedOut;
    _clearError();
    _isBusy = false;
    _clearRepositories();
    _notify();
  }

  /// Validates a PAT against `/user`; only persists after validation and only
  /// while the platform vault is usable.
  Future<void> signInWithPat(String pat) async {
    if (_disposed || _isBusy) return;
    final token = pat.trim();
    if (token.isEmpty) {
      _status = GitHubAuthStatus.error;
      _errorMessage = '请输入 GitHub Personal Access Token。';
      _errorStatusCode = null;
      _notify();
      return;
    }
    if (!_credentialStore.isAvailable) {
      _status = GitHubAuthStatus.error;
      _errorMessage = '此平台没有可用的 GitHub 安全存储，无法安全登录。';
      _errorStatusCode = null;
      _notify();
      return;
    }
    final generation = _beginIntent();
    _clearIdentity(keepStatus: true);
    _setBusy(true, status: GitHubAuthStatus.loading);
    try {
      await _finishAuthentication(
        session: GitHubTokenSession(accessToken: token),
        stored: token,
        method: GitHubAuthMethod.personalAccessToken,
        persist: true,
        generation: generation,
      );
    } on Object catch (error) {
      if (_isCurrent(generation)) {
        _clearIdentity(keepStatus: true);
        _setAuthFailure(generation, error);
      }
    } finally {
      if (_isCurrent(generation)) _setBusy(false);
    }
  }

  Future<void> _finishAuthentication({
    required GitHubTokenSession session,
    required String stored,
    required GitHubAuthMethod method,
    required bool persist,
    required int generation,
  }) async {
    final user = await _api.getAuthenticatedUser(session.accessToken);
    if (!_isCurrent(generation)) return;
    // Serialize across controller instances. A newer intent skips this write if
    // it has not started. If it was already in progress, disconnect's queued
    // delete waits behind it, so returning from disconnect guarantees removal.
    if (persist) {
      final saved = await GitHubCredentialOperations.serializedForIntent(
        generation,
        () async {
          await _credentialStore.writeAccessToken(stored);
          // Cancel/dispose can happen while native storage is awaiting. Remove
          // only this just-written value before releasing the queue slot; any
          // newer account write waits behind this cleanup and therefore wins.
          if (!GitHubCredentialOperations.isCurrent(generation) ||
              !_isCurrent(generation)) {
            await _credentialStore.deleteAccessToken();
            return false;
          }
          return true;
        },
      );
      if (saved != true || !_isCurrent(generation)) return;
    }
    if (!_isCurrent(generation)) return;
    _session = session;
    _storedCredential = stored;
    _credentialUsername = method == GitHubAuthMethod.oauthDevice
        ? user.login
        : 'x-access-token';
    _account = user;
    _hasConnection = true;
    _authMethod = method;
    _status = GitHubAuthStatus.authenticated;
    _clearError();
    _deviceAuthorization = null;
    _clearRepositories();
    _notify();
    // The picker can render the account immediately. Listing failure is kept as
    // a safe repository error and does not discard a valid authenticated user.
    unawaited(refreshRepositories());
  }

  /// Disconnects and invalidates all pending identity-bound requests.
  Future<void> disconnect() async {
    final generation = _invalidateIntent();
    _hasConnection = false;
    _isBusy = false;
    _isLoadingRepositories = false;
    _clearSession();
    _credentialUsername = null;
    _account = null;
    _authMethod = null;
    _deviceAuthorization = null;
    _clearError();
    _status = GitHubAuthStatus.signedOut;
    _clearRepositories();
    _notify();
    try {
      await GitHubCredentialOperations.serialized(
        _credentialStore.deleteAccessToken,
      );
    } on Object catch (error) {
      if (_disposed || !_isCurrent(generation)) return;
      _status = GitHubAuthStatus.error;
      _recordError(error);
      _notify();
    }
  }

  void _clearSession() {
    _session = null;
    _storedCredential = null;
  }

  Future<void> _renewIfExpiring() async {
    final session = _session;
    final expiry = session?.accessExpiresAt;
    if (session == null ||
        expiry == null ||
        !session.canRefresh ||
        !session.expiresWithin(_clock(), tokenRenewalMargin)) {
      return;
    }
    try {
      await _renewSession();
    } on Object {
      // A token with minutes left still works through a short network failure.
      if (!_clock().isBefore(expiry)) rethrow;
    }
  }

  Future<void> _renewSession() async {
    final session = _session;
    final stored = _storedCredential;
    if (session == null || stored == null) return;
    final generation = _generation;
    final next = await _exchange(session, stored);
    if (!_isCurrent(generation) || !identical(_session, session)) return;
    _session = next.session;
    _storedCredential = next.stored;
  }

  /// Renewals in flight, by stored value. GitHub accepts a refresh token once,
  /// so every use of the same pair in this process shares one exchange.
  static final Map<String, Future<_StoredSession>> _exchanges =
      <String, Future<_StoredSession>>{};

  Future<_StoredSession> _exchange(GitHubTokenSession session, String stored) =>
      _exchanges[stored] ??= _requestExchange(session, stored).whenComplete(() {
        _exchanges.remove(stored);
      });

  /// Trades the refresh token of [session] for a new pair and stores the pair.
  Future<_StoredSession> _requestExchange(
    GitHubTokenSession session,
    String stored,
  ) async {
    final refreshToken = session.refreshToken;
    if (refreshToken == null || clientId.trim().isEmpty) {
      throw const GitHubApiException.signInRequired();
    }
    final GitHubTokenGrant grant;
    try {
      grant = await _api.refreshUserToken(
        clientId: clientId.trim(),
        refreshToken: refreshToken,
      );
    } on GitHubApiException catch (error) {
      if (error.statusCode != 401) rethrow;
      // Another controller may have saved the next pair since this one read it.
      final latest = await _credentialStore.readAccessToken();
      if (latest == null || latest.isEmpty || latest == stored) rethrow;
      return (session: GitHubTokenSession.decode(latest), stored: latest);
    }
    final next = GitHubTokenSession.fromGrant(grant, _clock());
    final encoded = next.encode();
    try {
      await GitHubCredentialOperations.serialized(() async {
        // The stored pair is already dead at GitHub, so replace it even when a
        // newer intent owns the controllers. Never revive a value that a
        // sign-out removed or another account replaced.
        if (await _credentialStore.readAccessToken() != stored) return;
        await _credentialStore.writeAccessToken(encoded);
      });
      return (session: next, stored: encoded);
    } on Object {
      // The new pair still works until the app closes. Keeping the old vault
      // value here lets the next renewal replace it.
      return (session: next, stored: stored);
    }
  }

  /// Runs one request with a live token, renewing it once when GitHub says 401.
  Future<T> _withAccessToken<T>(
    Future<T> Function(String token) request,
  ) async {
    await _renewIfExpiring();
    final token = _accessToken;
    if (token == null) {
      throw const GitHubApiException.signInRequired();
    }
    try {
      return await request(token);
    } on GitHubApiException catch (error) {
      if (error.statusCode != 401 || _session?.canRefresh != true) rethrow;
      if (_accessToken == token) await _renewSession();
      final renewed = _accessToken;
      if (renewed == null || renewed == token) rethrow;
      return request(renewed);
    }
  }

  Future<void> refreshRepositories() async {
    if (_status != GitHubAuthStatus.authenticated || _session == null) return;
    final authGeneration = _generation;
    final repoGeneration = ++_repositoryGeneration;
    _isLoadingRepositories = true;
    _clearError();
    _hasMoreRepositories = false;
    _nextPageUri = null;
    _repositoryPage = 0;
    _repositories.clear();
    _selectedIds.clear();
    _notify();
    try {
      final page = await _withAccessToken(
        (token) => _api.listRepositories(token: token, page: 1),
      );
      if (!_isRepositoryRequestCurrent(authGeneration, repoGeneration)) return;
      _appendUnique(page.repositories);
      _nextPageUri = page.nextPageUri;
      _hasMoreRepositories = _nextPageUri != null;
      _repositoryPage = 1;
    } on Object catch (error) {
      if (!_isRepositoryRequestCurrent(authGeneration, repoGeneration)) return;
      _recordError(error);
    } finally {
      if (_isRepositoryRequestCurrent(authGeneration, repoGeneration)) {
        _isLoadingRepositories = false;
        _notify();
      }
    }
  }

  Future<void> loadNextRepositoryPage() async {
    final next = _nextPageUri;
    if (_status != GitHubAuthStatus.authenticated ||
        _session == null ||
        next == null ||
        _isLoadingRepositories) {
      return;
    }
    final authGeneration = _generation;
    final repoGeneration = _repositoryGeneration;
    _isLoadingRepositories = true;
    _notify();
    try {
      final page = await _withAccessToken(
        (token) => _api.listRepositories(
          token: token,
          pageUri: next,
          page: _repositoryPage + 1,
        ),
      );
      if (!_isRepositoryRequestCurrent(authGeneration, repoGeneration)) return;
      _appendUnique(page.repositories);
      _nextPageUri = page.nextPageUri;
      _hasMoreRepositories = _nextPageUri != null;
      _repositoryPage++;
      _clearError();
    } on Object catch (error) {
      if (!_isRepositoryRequestCurrent(authGeneration, repoGeneration)) return;
      _recordError(error);
    } finally {
      if (_isRepositoryRequestCurrent(authGeneration, repoGeneration)) {
        _isLoadingRepositories = false;
        _notify();
      }
    }
  }

  void setRepositorySelected(int repositoryId, bool selected) {
    if (_status != GitHubAuthStatus.authenticated ||
        !_repositories.any((repository) => repository.id == repositoryId)) {
      return;
    }
    if (selected) {
      _selectedIds.add(repositoryId);
    } else {
      _selectedIds.remove(repositoryId);
    }
    _notify();
  }

  void selectVisibleRepositories() {
    if (_status != GitHubAuthStatus.authenticated) return;
    _selectedIds.addAll(_repositories.map((repository) => repository.id));
    _notify();
  }

  void clearSelection() {
    if (_selectedIds.isEmpty) return;
    _selectedIds.clear();
    _notify();
  }

  /// Converts one selected repository to the existing clone request without
  /// putting credentials in its URL. Null means not authenticated/not selected.
  GitCloneRequest? buildCloneRequest(GitHubRepository repository) {
    final credential = cloneCredential;
    if (credential == null || !_selectedIds.contains(repository.id)) {
      return null;
    }
    final loaded = _repositories.where((item) => item.id == repository.id);
    if (loaded.isEmpty) return null;
    final confirmed = loaded.first;
    if (confirmed.cloneUrl != repository.cloneUrl ||
        confirmed.fullName != repository.fullName ||
        !_isCleanCloneUrl(confirmed.cloneUrl)) {
      return null;
    }
    return GitCloneRequest(
      url: confirmed.cloneUrl,
      name: confirmed.fullName,
      username: credential.username,
      token: credential.token,
    );
  }

  void _appendUnique(List<GitHubRepository> page) {
    final existing = _repositories.map((repo) => repo.id).toSet();
    for (final repository in page) {
      if (existing.add(repository.id)) _repositories.add(repository);
    }
  }

  bool _isRepositoryRequestCurrent(int authGeneration, int repoGeneration) =>
      !_disposed &&
      _generation == authGeneration &&
      GitHubCredentialOperations.isCurrent(authGeneration) &&
      _repositoryGeneration == repoGeneration &&
      _status == GitHubAuthStatus.authenticated;

  int _beginIntent() {
    final generation = GitHubCredentialOperations.beginIntent();
    _generation = generation;
    return generation;
  }

  int _invalidateIntent() => _beginIntent();

  bool _isCurrent(int generation) =>
      !_disposed &&
      _generation == generation &&
      GitHubCredentialOperations.isCurrent(generation);

  void _clearIdentity({required bool keepStatus}) {
    _clearSession();
    _credentialUsername = null;
    _account = null;
    _authMethod = null;
    _deviceAuthorization = null;
    _clearError();
    if (!keepStatus) _status = GitHubAuthStatus.signedOut;
    _clearRepositories();
  }

  void _clearRepositories() {
    ++_repositoryGeneration;
    _repositories.clear();
    _selectedIds.clear();
    _repositoryPage = 0;
    _nextPageUri = null;
    _hasMoreRepositories = false;
    _isLoadingRepositories = false;
  }

  void _setBusy(bool value, {GitHubAuthStatus? status}) {
    if (_disposed) return;
    _isBusy = value;
    if (status != null) _status = status;
    _notify();
  }

  void _setAuthFailure(int generation, Object error) {
    if (!_isCurrent(generation)) return;
    _clearIdentity(keepStatus: true);
    _isBusy = false;
    _status = GitHubAuthStatus.error;
    _recordError(error);
    _notify();
  }

  void _setAuthFailureMessage(int generation, String message) {
    if (!_isCurrent(generation)) return;
    _clearIdentity(keepStatus: true);
    _isBusy = false;
    _status = GitHubAuthStatus.error;
    _errorMessage = message;
    _errorStatusCode = null;
    _notify();
  }

  void _clearError() {
    _errorMessage = null;
    _errorStatusCode = null;
  }

  void _recordError(Object error) {
    _errorMessage = _safeError(error);
    _errorStatusCode = error is GitHubApiException ? error.statusCode : null;
  }

  String _safeError(Object error) {
    if (error is GitHubSecureStorageException || error is GitHubApiException) {
      return error.toString();
    }
    return 'GitHub 操作失败，请重试。';
  }

  bool _isCleanCloneUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.toLowerCase() == 'github.com' &&
        uri.userInfo.isEmpty &&
        !uri.hasQuery &&
        !uri.hasFragment;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (GitHubCredentialOperations.isCurrent(_generation)) {
      GitHubCredentialOperations.beginIntent();
    }
    ++_generation;
    ++_repositoryGeneration;
    if (_ownsApi) _api.close();
    super.dispose();
  }
}
