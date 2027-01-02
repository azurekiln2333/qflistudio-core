import 'dart:async';
import 'dart:math' as math;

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

/// Observable auth, multi-account management, repository listing and clone
/// handoff for GitHub.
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

  /// Maximum backoff delay during transient network errors in Device Flow.
  static const Duration maxPollBackoff = Duration(seconds: 30);

  final String clientId;
  final GitHubCredentialStore _credentialStore;
  final GitHubApi _api;
  final bool _ownsApi;
  final Future<void> Function(Uri uri)? _openBrowser;
  final Future<void> Function(Duration duration) _sleep;
  final DateTime Function() _clock;

  GitHubAccountStore? get _accountStore {
    final store = _credentialStore;
    return store is GitHubAccountStore ? store : null;
  }

  GitHubAuthStatus _status = GitHubAuthStatus.signedOut;
  GitHubAuthMethod? _authMethod;
  GitHubAccount? _account;
  GitHubDeviceAuthorization? _deviceAuthorization;
  GitHubPendingDeviceSession? _pendingDeviceSession;
  String? _errorMessage;
  int? _errorStatusCode;
  GitHubTokenSession? _session;

  /// Multi-account records persisted in `github.accounts.v2`.
  final List<GitHubStoredAccount> _boundAccounts = <GitHubStoredAccount>[];
  int? _activeAccountId;

  /// The exact vault value [_session] was read from or written as.
  String? _storedCredential;
  String? _credentialUsername;
  bool _isBusy = false;
  bool _isDevicePolling = false;
  bool _isDeviceAuthorizationRetrying = false;
  Completer<void>? _pollWakeUp;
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
  bool get hasConnection => _hasConnection || _boundAccounts.isNotEmpty;
  GitHubAuthMethod? get authMethod => _authMethod;
  GitHubAccount? get account => _account;
  GitHubDeviceAuthorization? get deviceAuthorization => _deviceAuthorization;

  /// True while an unexpired Device Flow session is retained.
  bool get hasPendingDeviceAuthorization {
    final pending = _pendingDeviceSession;
    return pending != null && !pending.isExpired(_clock());
  }

  /// True when Device Flow polling hit a transient network error and is
  /// waiting/backing off for recovery or manual retry.
  bool get isDeviceAuthorizationRetrying => _isDeviceAuthorizationRetrying;

  /// All bound GitHub accounts. Falls back to the active [account] for legacy
  /// test subclasses that override [account] without populating [_boundAccounts].
  List<GitHubBoundAccount> get accounts {
    if (_boundAccounts.isNotEmpty) {
      return List<GitHubBoundAccount>.unmodifiable(
        _boundAccounts.map((item) => item.toBoundAccount()),
      );
    }
    final current = account;
    if (current != null &&
        (status == GitHubAuthStatus.authenticated || hasConnection)) {
      return List<GitHubBoundAccount>.unmodifiable(<GitHubBoundAccount>[
        GitHubBoundAccount(
          account: current,
          authMethod: authMethod ?? GitHubAuthMethod.oauthDevice,
          requiresReauth: status == GitHubAuthStatus.error,
        ),
      ]);
    }
    return const <GitHubBoundAccount>[];
  }

  /// Account ID currently selected as active, if any.
  int? get activeAccountId => _activeAccountId ?? account?.id;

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
      // Restore any unexpired in-progress Device Flow session first so a user
      // returning after an app restart can finish authorization directly.
      await _restorePendingDeviceSession(generation);
      if (!_isCurrent(generation)) return;

      // Try v2 multi-account vault payload first.
      final accountStore = _accountStore;
      if (accountStore != null) {
        final payload = await accountStore.readAccountsPayload();
        if (!_isCurrent(generation)) return;
        if (payload != null && payload.trim().isNotEmpty) {
          final parsed = GitHubStoredAccountSet.decode(payload);
          if (parsed != null && parsed.accounts.isNotEmpty) {
            _boundAccounts
              ..clear()
              ..addAll(parsed.accounts);
            final target =
                _findBoundAccount(parsed.activeAccountId) ??
                _boundAccounts.first;
            _activeAccountId = target.account.id;
            _hasConnection = true;
            await _restoreStoredAccount(target, generation);
            return;
          }
        }
      }

      // Legacy single-account fallback + automatic migration to v2.
      // A restore read must not hold the mutation queue. `disconnect()` awaits
      // that queue, so a stalled vault read would block sign-out and every
      // later credential operation in the process. The generation fence below
      // already discards a stale result, so the read needs no serialization.
      final stored = await _credentialStore.readAccessToken();
      if (!_isCurrent(generation)) return;
      if (stored == null || stored.isEmpty) {
        _clearIdentity(keepStatus: true, keepPendingDevice: true);
        if (_pendingDeviceSession != null &&
            !_pendingDeviceSession!.isExpired(_clock())) {
          _deviceAuthorization = _pendingDeviceSession!.toPublicAuthorization();
          _status = GitHubAuthStatus.awaitingDeviceAuthorization;
          _clearError();
          _notify();
          unawaited(resumeDeviceOAuth(immediate: false));
          return;
        }
        _status = GitHubAuthStatus.signedOut;
        _clearError();
        _notify();
        return;
      }
      _hasConnection = true;
      await _finishRestore(
        stored,
        generation,
        migrateLegacy: accountStore != null,
      );
    } on Object catch (error) {
      if (!_isCurrent(generation)) return;
      _clearIdentity(keepStatus: true, keepPendingDevice: true);
      _status = GitHubAuthStatus.error;
      _recordError(error);
      _notify();
    } finally {
      if (_isCurrent(generation)) _setBusy(false);
    }
  }

  Future<void> _restorePendingDeviceSession(int generation) async {
    final accountStore = _accountStore;
    if (accountStore == null) return;
    try {
      final raw = await accountStore.readPendingDeviceSession();
      if (!_isCurrent(generation) || raw == null || raw.isEmpty) return;
      final session = GitHubPendingDeviceSession.decode(raw);
      if (session == null || session.isExpired(_clock())) {
        unawaited(_deletePendingDeviceSessionFromVault());
        return;
      }
      _pendingDeviceSession = session;
      _deviceAuthorization = session.toPublicAuthorization();
    } on Object {
      // Best-effort pending session restore; never block account restore.
    }
  }

  Future<void> _restoreStoredAccount(
    GitHubStoredAccount target,
    int generation,
  ) async {
    try {
      await _finishRestore(
        target.credential,
        generation,
        preferredMethod: target.authMethod,
      );
    } on GitHubApiException catch (error) {
      if (!_isCurrent(generation)) return;
      if (error.statusCode == 401) {
        _markBoundAccountRequiresReauth(target.account.id, true);
        unawaited(_persistBoundAccountsBestEffort());
      }
      _clearActiveSessionOnly();
      _account = target.account;
      _authMethod = target.authMethod;
      _status = GitHubAuthStatus.error;
      _recordError(error);
      _notify();
    }
  }

  Future<void> _finishRestore(
    String stored,
    int generation, {
    GitHubAuthMethod? preferredMethod,
    bool migrateLegacy = false,
  }) async {
    var pair = (session: GitHubTokenSession.decode(stored), stored: stored);
    final renewable = pair.session.canRefresh;
    final method =
        preferredMethod ??
        (renewable
            ? GitHubAuthMethod.oauthDevice
            : GitHubAuthMethod.personalAccessToken);
    Future<void> finish() => _finishAuthentication(
      session: pair.session,
      stored: pair.stored,
      method: method,
      persist: migrateLegacy,
      migrateLegacy: migrateLegacy,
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
  ///
  /// When an unexpired pending session already exists, resumes polling that
  /// existing `device_code` instead of requesting a new code.
  Future<void> beginDeviceOAuth() => _beginDeviceOAuth(forceRestart: false);

  /// Explicitly discards the current pairing code and requests a fresh one.
  Future<void> restartDeviceOAuth() => _beginDeviceOAuth(forceRestart: true);

  Future<void> _beginDeviceOAuth({required bool forceRestart}) async {
    if (_disposed) return;
    if (!forceRestart && hasPendingDeviceAuthorization) {
      await resumeDeviceOAuth(immediate: true);
      return;
    }
    if (_isBusy && !forceRestart) return;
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
    if (forceRestart) {
      _clearPendingDeviceSessionMemory();
      unawaited(_deletePendingDeviceSessionFromVault());
    }
    final generation = _beginIntent();
    _wakePollLoop();
    if (_boundAccounts.isEmpty) {
      _clearIdentity(keepStatus: true);
    } else {
      _clearError();
      _deviceAuthorization = null;
    }
    _setBusy(true, status: GitHubAuthStatus.loading);
    try {
      final privateDevice = await _api.requestDeviceCode(clientId.trim());
      if (!_isCurrent(generation)) return;
      final pending = GitHubPendingDeviceSession(
        deviceCode: privateDevice.deviceCode,
        userCode: privateDevice.userCode,
        verificationUri: privateDevice.verificationUri,
        expiresAt: privateDevice.expiresAt,
        pollingInterval: privateDevice.pollingInterval,
        clientId: clientId.trim(),
      );
      _pendingDeviceSession = pending;
      _deviceAuthorization = pending.toPublicAuthorization();
      _isDeviceAuthorizationRetrying = false;
      _status = GitHubAuthStatus.awaitingDeviceAuthorization;
      _clearError();
      _notify();
      unawaited(_persistPendingDeviceSession(pending));

      // Browser failure does not invalidate the device grant. The UI keeps
      // the verification URL and user code available for copy/manual entry.
      try {
        await _openBrowser?.call(privateDevice.verificationUri);
      } on Object {
        // Deliberately do not expose platform/browser exception details.
      }
      if (!_isCurrent(generation)) return;

      await _pollPendingDeviceSession(generation, immediateFirstPoll: false);
    } on Object catch (error) {
      if (_isCurrent(generation)) {
        _setAuthFailure(generation, error);
      }
    } finally {
      if (_isCurrent(generation)) _setBusy(false);
    }
  }

  /// Resumes or immediately triggers a poll for the retained `device_code`.
  ///
  /// Safe to call from `AppLifecycleState.resumed` or a manual Retry button.
  Future<void> resumeDeviceOAuth({bool immediate = true}) async {
    if (_disposed) return;
    final pending = _pendingDeviceSession;
    if (pending == null) return;
    if (pending.isExpired(_clock())) {
      final generation = _generation;
      _clearPendingDeviceSessionMemory();
      unawaited(_deletePendingDeviceSessionFromVault());
      _setAuthFailureMessage(generation, 'GitHub OAuth 授权码已过期，请重新开始。');
      return;
    }
    if (_isDevicePolling) {
      if (immediate) _wakePollLoop();
      return;
    }
    final generation = _beginIntent();
    _deviceAuthorization = pending.toPublicAuthorization();
    _status = GitHubAuthStatus.awaitingDeviceAuthorization;
    _setBusy(true, status: GitHubAuthStatus.awaitingDeviceAuthorization);
    try {
      await _pollPendingDeviceSession(
        generation,
        immediateFirstPoll: immediate,
      );
    } on Object catch (error) {
      if (_isCurrent(generation)) {
        _setAuthFailure(generation, error);
      }
    } finally {
      if (_isCurrent(generation)) _setBusy(false);
    }
  }

  Future<void> _pollPendingDeviceSession(
    int generation, {
    required bool immediateFirstPoll,
  }) async {
    if (_isDevicePolling) return;
    _isDevicePolling = true;
    var consecutiveTransientErrors = 0;
    var pollImmediately = immediateFirstPoll;
    try {
      while (_isCurrent(generation)) {
        final pending = _pendingDeviceSession;
        if (pending == null) return;
        if (pending.isExpired(_clock())) {
          _clearPendingDeviceSessionMemory();
          unawaited(_deletePendingDeviceSessionFromVault());
          _setAuthFailureMessage(generation, 'GitHub OAuth 授权超时，请重新开始。');
          return;
        }

        if (!pollImmediately) {
          final waitDuration = consecutiveTransientErrors > 0
              ? _computePollBackoff(
                  pending.pollingInterval,
                  consecutiveTransientErrors,
                )
              : pending.pollingInterval;
          await _sleepOrWake(waitDuration);
          if (!_isCurrent(generation)) return;
        }
        pollImmediately = false;

        final activePending = _pendingDeviceSession;
        if (activePending == null) return;
        if (activePending.isExpired(_clock())) {
          _clearPendingDeviceSessionMemory();
          unawaited(_deletePendingDeviceSessionFromVault());
          _setAuthFailureMessage(generation, 'GitHub OAuth 授权超时，请重新开始。');
          return;
        }

        final GitHubTokenPollResult poll;
        try {
          poll = await _api.pollDeviceToken(
            clientId: activePending.clientId,
            deviceCode: activePending.deviceCode,
          );
        } on GitHubApiException catch (error) {
          if (!_isCurrent(generation)) return;
          if (error.isTransient) {
            consecutiveTransientErrors++;
            _isDeviceAuthorizationRetrying = true;
            _status = GitHubAuthStatus.awaitingDeviceAuthorization;
            _recordError(error);
            _notify();
            continue;
          }
          _clearPendingDeviceSessionMemory();
          unawaited(_deletePendingDeviceSessionFromVault());
          _setAuthFailure(generation, error);
          return;
        } on Object catch (error) {
          if (!_isCurrent(generation)) return;
          // Treat unexpected transport/socket failures during polling as
          // transient so the pairing code is never lost on network jitter.
          consecutiveTransientErrors++;
          _isDeviceAuthorizationRetrying = true;
          _status = GitHubAuthStatus.awaitingDeviceAuthorization;
          _recordError(error);
          _notify();
          continue;
        }
        if (!_isCurrent(generation)) return;

        switch (poll.status) {
          case GitHubTokenPollStatus.pending:
            if (consecutiveTransientErrors > 0 ||
                _isDeviceAuthorizationRetrying ||
                _errorMessage != null) {
              consecutiveTransientErrors = 0;
              _isDeviceAuthorizationRetrying = false;
              _clearError();
              _notify();
            }
            continue;
          case GitHubTokenPollStatus.slowDown:
            consecutiveTransientErrors = 0;
            _isDeviceAuthorizationRetrying = false;
            _clearError();
            final slowed = activePending.copyWith(
              pollingInterval:
                  activePending.pollingInterval + const Duration(seconds: 5),
            );
            _pendingDeviceSession = slowed;
            _deviceAuthorization = slowed.toPublicAuthorization();
            unawaited(_persistPendingDeviceSession(slowed));
            _notify();
            continue;
          case GitHubTokenPollStatus.authorized:
            final token = poll.token;
            if (token == null || token.isEmpty) {
              _clearPendingDeviceSessionMemory();
              unawaited(_deletePendingDeviceSessionFromVault());
              throw const GitHubApiException('GitHub OAuth 未返回访问凭据。');
            }
            _clearPendingDeviceSessionMemory();
            unawaited(_deletePendingDeviceSessionFromVault());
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
              retryUserLookupOnTransientError: true,
            );
            return;
          case GitHubTokenPollStatus.denied:
            _clearPendingDeviceSessionMemory();
            unawaited(_deletePendingDeviceSessionFromVault());
            _setAuthFailureMessage(generation, '用户拒绝了 GitHub OAuth 授权。');
            return;
          case GitHubTokenPollStatus.expired:
            _clearPendingDeviceSessionMemory();
            unawaited(_deletePendingDeviceSessionFromVault());
            _setAuthFailureMessage(generation, 'GitHub OAuth 授权码已过期，请重新开始。');
            return;
          case GitHubTokenPollStatus.failed:
            _clearPendingDeviceSessionMemory();
            unawaited(_deletePendingDeviceSessionFromVault());
            _setAuthFailureMessage(
              generation,
              poll.message ?? 'GitHub OAuth 授权失败，请重试。',
            );
            return;
        }
      }
    } finally {
      _isDevicePolling = false;
      _pollWakeUp = null;
    }
  }

  Duration _computePollBackoff(Duration baseInterval, int failureCount) {
    final shift = math.min(failureCount - 1, 4);
    final backoffSeconds = 2 << shift;
    final seconds = math.min(
      maxPollBackoff.inSeconds,
      math.max(baseInterval.inSeconds, backoffSeconds),
    );
    return Duration(seconds: seconds);
  }

  Future<void> _sleepOrWake(Duration duration) async {
    final wake = Completer<void>();
    _pollWakeUp = wake;
    try {
      await Future.any<void>(<Future<void>>[_sleep(duration), wake.future]);
    } finally {
      if (identical(_pollWakeUp, wake)) {
        _pollWakeUp = null;
      }
    }
  }

  void _wakePollLoop() {
    final wake = _pollWakeUp;
    if (wake != null && !wake.isCompleted) {
      wake.complete();
    }
  }

  Future<void> cancelDeviceOAuth() async {
    if (_disposed) return;
    if (_status != GitHubAuthStatus.awaitingDeviceAuthorization &&
        _status != GitHubAuthStatus.loading &&
        _pendingDeviceSession == null) {
      return;
    }
    _invalidateIntent();
    _wakePollLoop();
    _clearPendingDeviceSessionMemory();
    unawaited(_deletePendingDeviceSessionFromVault());
    _isBusy = false;
    _clearError();

    // If another bound account is already active, restore its state instead of
    // signing out all accounts.
    final active = _findBoundAccount(_activeAccountId);
    if (active != null && _session != null && _account != null) {
      _status = active.requiresReauth
          ? GitHubAuthStatus.error
          : GitHubAuthStatus.authenticated;
      _notify();
      return;
    }

    _clearSession();
    _credentialUsername = null;
    _account = null;
    _authMethod = null;
    _status = GitHubAuthStatus.signedOut;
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
    _wakePollLoop();
    if (_boundAccounts.isEmpty) {
      _clearIdentity(keepStatus: true);
    } else {
      _clearError();
    }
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
        if (_boundAccounts.isEmpty) {
          _clearIdentity(keepStatus: true);
        }
        _setAuthFailure(generation, error);
      }
    } finally {
      if (_isCurrent(generation)) _setBusy(false);
    }
  }

  /// Switches the active GitHub account to another bound account.
  ///
  /// Updates persisted active selection, credentials, and reloads repositories
  /// so downstream modules (GitHub tab, picker, clone) seamlessly use the new
  /// account.
  Future<void> switchAccount(int accountId) async {
    if (_disposed) return;
    final target = _findBoundAccount(accountId);
    if (target == null) return;
    if (_activeAccountId == accountId &&
        _status == GitHubAuthStatus.authenticated &&
        _account?.id == accountId) {
      return;
    }
    final generation = _beginIntent();
    _wakePollLoop();
    _isBusy = true;
    _activeAccountId = accountId;
    _clearError();
    _clearRepositories();
    _applyBoundAccount(target);
    _notify();
    try {
      final accountStore = _accountStore;
      if (accountStore != null) {
        final payload = GitHubStoredAccountSet(
          accounts: List<GitHubStoredAccount>.unmodifiable(_boundAccounts),
          activeAccountId: _activeAccountId,
        ).encode();
        await GitHubCredentialOperations.serializedForIntent(
          generation,
          () => accountStore.writeAccountsPayload(payload),
        );
      } else {
        await GitHubCredentialOperations.serializedForIntent(
          generation,
          () => _credentialStore.writeAccessToken(target.credential),
        );
      }
      if (!_isCurrent(generation)) return;
      if (target.requiresReauth) {
        _status = GitHubAuthStatus.error;
        _recordError(const GitHubApiException.signInRequired());
        _notify();
        return;
      }
      _status = GitHubAuthStatus.authenticated;
      _notify();
      unawaited(refreshRepositories());
    } on Object catch (error) {
      if (!_isCurrent(generation)) return;
      _status = GitHubAuthStatus.error;
      _recordError(error);
      _notify();
    } finally {
      if (_isCurrent(generation)) _setBusy(false);
    }
  }

  /// Unbinds a specific account by [accountId].
  ///
  /// If it was the last bound account, behaves like [disconnect]. If it was the
  /// active account and other accounts remain, automatically switches to the
  /// first remaining account.
  Future<void> removeAccount(int accountId) async {
    if (_disposed) return;
    final index = _boundAccounts.indexWhere(
      (item) => item.account.id == accountId,
    );
    if (index == -1) {
      if (_account?.id == accountId) {
        await disconnect();
      }
      return;
    }
    final wasActive =
        _activeAccountId == accountId || _account?.id == accountId;
    _boundAccounts.removeAt(index);

    if (_boundAccounts.isEmpty) {
      await disconnect();
      return;
    }

    if (wasActive) {
      final next = _boundAccounts.first;
      _activeAccountId = next.account.id;
      await switchAccount(next.account.id);
      return;
    }

    // Removing a non-active account keeps the current active account untouched.
    _notify();
    try {
      final accountStore = _accountStore;
      if (accountStore != null) {
        final payload = GitHubStoredAccountSet(
          accounts: List<GitHubStoredAccount>.unmodifiable(_boundAccounts),
          activeAccountId: _activeAccountId,
        ).encode();
        await GitHubCredentialOperations.serialized(
          () => accountStore.writeAccountsPayload(payload),
        );
      }
    } on Object catch (error) {
      if (!_disposed) {
        _recordError(error);
        _notify();
      }
    }
  }

  Future<void> _finishAuthentication({
    required GitHubTokenSession session,
    required String stored,
    required GitHubAuthMethod method,
    required bool persist,
    required int generation,
    bool migrateLegacy = false,
    bool retryUserLookupOnTransientError = false,
  }) async {
    final user = await _fetchAuthenticatedUser(
      session.accessToken,
      generation: generation,
      retryOnTransientError: retryUserLookupOnTransientError,
    );
    if (!_isCurrent(generation)) return;

    final previousAccounts = List<GitHubStoredAccount>.from(_boundAccounts);
    final previousActiveId = _activeAccountId;
    final nextAccount = GitHubStoredAccount(
      account: user,
      authMethod: method,
      credential: stored,
      requiresReauth: false,
    );
    final updatedAccounts = _withUpsertedAccount(previousAccounts, nextAccount);

    // Serialize across controller instances. A newer intent skips this write if
    // it has not started. If it was already in progress, disconnect's queued
    // delete waits behind it, so returning from disconnect guarantees removal.
    if (persist) {
      final accountStore = _accountStore;
      final saved = await GitHubCredentialOperations.serializedForIntent(
        generation,
        () async {
          if (accountStore != null) {
            final payload = GitHubStoredAccountSet(
              accounts: updatedAccounts,
              activeAccountId: user.id,
            ).encode();
            await accountStore.writeAccountsPayload(payload);
            if (migrateLegacy) {
              await accountStore.deleteAccessToken();
            }
            if (!GitHubCredentialOperations.isCurrent(generation) ||
                !_isCurrent(generation)) {
              if (previousAccounts.isEmpty) {
                await accountStore.deleteAccountsPayload();
                await accountStore.deleteAccessToken();
              } else {
                await accountStore.writeAccountsPayload(
                  GitHubStoredAccountSet(
                    accounts: previousAccounts,
                    activeAccountId: previousActiveId,
                  ).encode(),
                );
              }
              return false;
            }
            return true;
          }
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
    _boundAccounts
      ..clear()
      ..addAll(updatedAccounts);
    _activeAccountId = user.id;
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
    _clearPendingDeviceSessionMemory();
    _clearRepositories();
    _notify();
    // The picker can render the account immediately. Listing failure is kept as
    // a safe repository error and does not discard a valid authenticated user.
    unawaited(refreshRepositories());
  }

  Future<GitHubAccount> _fetchAuthenticatedUser(
    String accessToken, {
    required int generation,
    required bool retryOnTransientError,
  }) async {
    var attempts = 0;
    while (true) {
      try {
        return await _api.getAuthenticatedUser(accessToken);
      } on GitHubApiException catch (error) {
        if (!retryOnTransientError ||
            !error.isTransient ||
            attempts >= 2 ||
            !_isCurrent(generation)) {
          rethrow;
        }
        attempts++;
        await _sleep(Duration(seconds: attempts));
        if (!_isCurrent(generation)) rethrow;
      }
    }
  }

  /// Disconnects all bound accounts and invalidates all pending requests.
  Future<void> disconnect() async {
    final generation = _invalidateIntent();
    _wakePollLoop();
    _hasConnection = false;
    _isBusy = false;
    _isLoadingRepositories = false;
    _boundAccounts.clear();
    _activeAccountId = null;
    _clearSession();
    _credentialUsername = null;
    _account = null;
    _authMethod = null;
    _clearPendingDeviceSessionMemory();
    _clearError();
    _status = GitHubAuthStatus.signedOut;
    _clearRepositories();
    _notify();
    try {
      await GitHubCredentialOperations.serialized(() async {
        final accountStore = _accountStore;
        if (accountStore != null) {
          await accountStore.deleteAccountsPayload();
          await accountStore.deletePendingDeviceSession();
        }
        await _credentialStore.deleteAccessToken();
      });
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

  void _clearActiveSessionOnly() {
    _clearSession();
    _credentialUsername = null;
    _clearRepositories();
  }

  void _clearPendingDeviceSessionMemory() {
    _pendingDeviceSession = null;
    _deviceAuthorization = null;
    _isDeviceAuthorizationRetrying = false;
  }

  void _applyBoundAccount(GitHubStoredAccount storedAccount) {
    final session = storedAccount.session;
    _session = session;
    _storedCredential = storedAccount.credential;
    _credentialUsername =
        storedAccount.authMethod == GitHubAuthMethod.oauthDevice
        ? storedAccount.account.login
        : 'x-access-token';
    _account = storedAccount.account;
    _authMethod = storedAccount.authMethod;
    _hasConnection = true;
  }

  GitHubStoredAccount? _findBoundAccount(int? id) {
    if (id == null) return null;
    for (final item in _boundAccounts) {
      if (item.account.id == id) return item;
    }
    return null;
  }

  List<GitHubStoredAccount> _withUpsertedAccount(
    List<GitHubStoredAccount> current,
    GitHubStoredAccount next,
  ) {
    final list = List<GitHubStoredAccount>.from(current);
    final index = list.indexWhere((item) => item.account.id == next.account.id);
    if (index == -1) {
      list.add(next);
    } else {
      list[index] = next;
    }
    return list;
  }

  void _markBoundAccountRequiresReauth(int accountId, bool requiresReauth) {
    final index = _boundAccounts.indexWhere(
      (item) => item.account.id == accountId,
    );
    if (index == -1) return;
    _boundAccounts[index] = _boundAccounts[index].copyWith(
      requiresReauth: requiresReauth,
    );
  }

  void _updateBoundAccountCredential(int accountId, String credential) {
    final index = _boundAccounts.indexWhere(
      (item) => item.account.id == accountId,
    );
    if (index == -1) return;
    _boundAccounts[index] = _boundAccounts[index].copyWith(
      credential: credential,
      requiresReauth: false,
    );
  }

  Future<void> _persistBoundAccountsBestEffort() async {
    final accountStore = _accountStore;
    if (accountStore == null || _boundAccounts.isEmpty) return;
    try {
      final payload = GitHubStoredAccountSet(
        accounts: List<GitHubStoredAccount>.unmodifiable(_boundAccounts),
        activeAccountId: _activeAccountId,
      ).encode();
      await GitHubCredentialOperations.serialized(
        () => accountStore.writeAccountsPayload(payload),
      );
    } on Object {
      // Best-effort metadata persistence.
    }
  }

  Future<void> _persistPendingDeviceSession(
    GitHubPendingDeviceSession pending,
  ) async {
    final accountStore = _accountStore;
    if (accountStore == null) return;
    try {
      await accountStore.writePendingDeviceSession(pending.encode());
    } on Object {
      // Best-effort vault persistence; in-memory session still works.
    }
  }

  Future<void> _deletePendingDeviceSessionFromVault() async {
    final accountStore = _accountStore;
    if (accountStore == null) return;
    try {
      await accountStore.deletePendingDeviceSession();
    } on Object {
      // Best-effort cleanup.
    }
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
    final activeId = _activeAccountId;
    if (activeId != null) {
      _updateBoundAccountCredential(activeId, next.stored);
    }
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
    final accountStore = _accountStore;
    final GitHubTokenGrant grant;
    try {
      grant = await _api.refreshUserToken(
        clientId: clientId.trim(),
        refreshToken: refreshToken,
      );
    } on GitHubApiException catch (error) {
      if (error.statusCode != 401) rethrow;
      // Another controller may have saved the next pair since this one read it.
      if (accountStore != null) {
        final rawAccounts = await accountStore.readAccountsPayload();
        if (rawAccounts != null) {
          final parsed = GitHubStoredAccountSet.decode(rawAccounts);
          if (parsed != null) {
            final match = parsed.accounts.where(
              (item) => item.account.id == _activeAccountId,
            );
            if (match.isNotEmpty && match.first.credential != stored) {
              final latest = match.first.credential;
              return (
                session: GitHubTokenSession.decode(latest),
                stored: latest,
              );
            }
          }
        }
      }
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
        if (accountStore != null) {
          final rawAccounts = await accountStore.readAccountsPayload();
          if (rawAccounts != null) {
            final parsed = GitHubStoredAccountSet.decode(rawAccounts);
            if (parsed != null) {
              var replaced = false;
              final updated = <GitHubStoredAccount>[
                for (final item in parsed.accounts)
                  if (item.credential == stored)
                    (() {
                      replaced = true;
                      return item.copyWith(
                        credential: encoded,
                        requiresReauth: false,
                      );
                    })()
                  else
                    item,
              ];
              if (replaced) {
                await accountStore.writeAccountsPayload(
                  GitHubStoredAccountSet(
                    accounts: updated,
                    activeAccountId: parsed.activeAccountId,
                  ).encode(),
                );
                return;
              }
            }
          }
        }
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
  Future<T> withAccessToken<T>(Future<T> Function(String token) request) async {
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
      final page = await withAccessToken(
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
      final page = await withAccessToken(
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

  /// Converts one loaded repository to the existing clone request without
  /// putting credentials in its URL. Null means not authenticated or unknown.
  GitCloneRequest? buildCloneRequest(GitHubRepository repository) {
    final credential = cloneCredential;
    if (credential == null) {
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

  void _clearIdentity({
    required bool keepStatus,
    bool keepPendingDevice = false,
  }) {
    _clearSession();
    _credentialUsername = null;
    _account = null;
    _authMethod = null;
    if (!keepPendingDevice) {
      _clearPendingDeviceSessionMemory();
    }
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
    if (_boundAccounts.isEmpty) {
      _clearIdentity(keepStatus: true);
    } else {
      _clearPendingDeviceSessionMemory();
    }
    _isBusy = false;
    _status = _boundAccounts.isNotEmpty && _session != null
        ? GitHubAuthStatus.authenticated
        : GitHubAuthStatus.error;
    _recordError(error);
    _notify();
  }

  void _setAuthFailureMessage(int generation, String message) {
    if (!_isCurrent(generation)) return;
    if (_boundAccounts.isEmpty) {
      _clearIdentity(keepStatus: true);
    } else {
      _clearPendingDeviceSessionMemory();
    }
    _isBusy = false;
    _status = _boundAccounts.isNotEmpty && _session != null
        ? GitHubAuthStatus.authenticated
        : GitHubAuthStatus.error;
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
    _wakePollLoop();
    if (GitHubCredentialOperations.isCurrent(_generation)) {
      GitHubCredentialOperations.beginIntent();
    }
    ++_generation;
    ++_repositoryGeneration;
    if (_ownsApi) _api.close();
    super.dispose();
  }
}
