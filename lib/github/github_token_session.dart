import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'github_models.dart';

/// Token fields exactly as GitHub returned them for one exchange.
@immutable
class GitHubTokenGrant {
  const GitHubTokenGrant({
    required this.accessToken,
    this.expiresIn,
    this.refreshToken,
    this.refreshTokenExpiresIn,
  });

  final String accessToken;
  final Duration? expiresIn;
  final String? refreshToken;
  final Duration? refreshTokenExpiresIn;

  @override
  String toString() => 'GitHubTokenGrant(redacted)';
}

/// The access and refresh token pair that GitHub rotates together.
///
/// Both halves live in one vault value, so a crash can never keep a new access
/// token next to an old refresh token. A credential without a refresh token (a
/// PAT, or an app whose tokens do not expire) stays the plain string that
/// earlier versions stored and still read.
@immutable
class GitHubTokenSession {
  const GitHubTokenSession({
    required this.accessToken,
    this.refreshToken,
    this.accessExpiresAt,
    this.refreshExpiresAt,
  });

  factory GitHubTokenSession.fromGrant(GitHubTokenGrant grant, DateTime now) =>
      GitHubTokenSession(
        accessToken: grant.accessToken,
        refreshToken: grant.refreshToken,
        accessExpiresAt: _after(now, grant.expiresIn),
        refreshExpiresAt: _after(now, grant.refreshTokenExpiresIn),
      );

  /// Reads a vault value. Anything that is not a stored pair is a plain token.
  factory GitHubTokenSession.decode(String stored) {
    if (stored.startsWith('{')) {
      try {
        final json = jsonDecode(stored);
        if (json is Map && json['version'] == _version) {
          final access = json['access_token'];
          final refresh = json['refresh_token'];
          if (access is String && access.isNotEmpty) {
            return GitHubTokenSession(
              accessToken: access,
              refreshToken: refresh is String && refresh.isNotEmpty
                  ? refresh
                  : null,
              accessExpiresAt: _time(json['access_expires_at']),
              refreshExpiresAt: _time(json['refresh_expires_at']),
            );
          }
        }
      } on FormatException {
        // Fall through: an unreadable value fails sign-in like a bad token.
      }
    }
    return GitHubTokenSession(accessToken: stored);
  }

  static const int _version = 1;

  final String accessToken;
  final String? refreshToken;
  final DateTime? accessExpiresAt;
  final DateTime? refreshExpiresAt;

  bool get canRefresh => refreshToken != null;

  bool expiresWithin(DateTime now, Duration margin) {
    final expiry = accessExpiresAt;
    return expiry != null && !now.add(margin).isBefore(expiry);
  }

  String encode() => refreshToken == null
      ? accessToken
      : jsonEncode(<String, Object?>{
          'version': _version,
          'access_token': accessToken,
          'refresh_token': refreshToken,
          'access_expires_at': accessExpiresAt?.toUtc().toIso8601String(),
          'refresh_expires_at': refreshExpiresAt?.toUtc().toIso8601String(),
        });

  static DateTime? _after(DateTime now, Duration? lifetime) =>
      lifetime == null ? null : now.add(lifetime);

  static DateTime? _time(Object? value) =>
      value is String ? DateTime.tryParse(value) : null;

  @override
  String toString() => 'GitHubTokenSession(redacted)';
}

/// Persisted credential record for one bound GitHub account.
@immutable
class GitHubStoredAccount {
  const GitHubStoredAccount({
    required this.account,
    required this.authMethod,
    required this.credential,
    this.requiresReauth = false,
  });

  final GitHubAccount account;
  final GitHubAuthMethod authMethod;

  /// Encoded [GitHubTokenSession] (or plain PAT string).
  final String credential;
  final bool requiresReauth;

  GitHubTokenSession get session => GitHubTokenSession.decode(credential);

  GitHubBoundAccount toBoundAccount() => GitHubBoundAccount(
    account: account,
    authMethod: authMethod,
    requiresReauth: requiresReauth,
  );

  GitHubStoredAccount copyWith({
    GitHubAccount? account,
    GitHubAuthMethod? authMethod,
    String? credential,
    bool? requiresReauth,
  }) => GitHubStoredAccount(
    account: account ?? this.account,
    authMethod: authMethod ?? this.authMethod,
    credential: credential ?? this.credential,
    requiresReauth: requiresReauth ?? this.requiresReauth,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'account': account.toJson(),
    'auth_method': authMethod.name,
    'credential': credential,
    'requires_reauth': requiresReauth,
  };

  static GitHubStoredAccount? fromJson(Object? value) {
    if (value is! Map) return null;
    final account = GitHubAccount.fromJson(value['account']);
    final credential = value['credential'];
    if (account == null || credential is! String || credential.isEmpty) {
      return null;
    }
    final methodName = value['auth_method'];
    final method = methodName == GitHubAuthMethod.personalAccessToken.name
        ? GitHubAuthMethod.personalAccessToken
        : GitHubAuthMethod.oauthDevice;
    return GitHubStoredAccount(
      account: account,
      authMethod: method,
      credential: credential,
      requiresReauth: value['requires_reauth'] == true,
    );
  }

  @override
  String toString() =>
      'GitHubStoredAccount(id: ${account.id}, login: ${account.login}, redacted)';
}

/// Multi-account vault payload (`github.accounts.v2`).
@immutable
class GitHubStoredAccountSet {
  const GitHubStoredAccountSet({required this.accounts, this.activeAccountId});

  static const int _version = 2;

  final List<GitHubStoredAccount> accounts;
  final int? activeAccountId;

  String encode() => jsonEncode(<String, Object?>{
    'version': _version,
    'active_account_id': activeAccountId,
    'accounts': [for (final item in accounts) item.toJson()],
  });

  static GitHubStoredAccountSet? decode(String raw) {
    if (raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map || decoded['version'] != _version) return null;
      final list = decoded['accounts'];
      if (list is! List) return null;
      final accounts = <GitHubStoredAccount>[];
      final seenIds = <int>{};
      for (final item in list) {
        final parsed = GitHubStoredAccount.fromJson(item);
        if (parsed != null && seenIds.add(parsed.account.id)) {
          accounts.add(parsed);
        }
      }
      final activeRaw = decoded['active_account_id'];
      final activeId = activeRaw is num ? activeRaw.toInt() : null;
      return GitHubStoredAccountSet(
        accounts: accounts,
        activeAccountId: activeId,
      );
    } on FormatException {
      return null;
    }
  }

  @override
  String toString() =>
      'GitHubStoredAccountSet(count: ${accounts.length}, active: $activeAccountId)';
}

/// Persisted in-progress OAuth Device Flow session.
///
/// Kept in the secure vault so transient network failures or background/resume
/// transitions never discard an active `device_code` before it expires.
@immutable
class GitHubPendingDeviceSession {
  const GitHubPendingDeviceSession({
    required this.deviceCode,
    required this.userCode,
    required this.verificationUri,
    required this.expiresAt,
    required this.pollingInterval,
    required this.clientId,
  });

  static const int _version = 1;

  final String deviceCode;
  final String userCode;
  final Uri verificationUri;
  final DateTime expiresAt;
  final Duration pollingInterval;
  final String clientId;

  bool isExpired(DateTime now) => !now.isBefore(expiresAt);

  GitHubDeviceAuthorization toPublicAuthorization() =>
      GitHubDeviceAuthorization(
        userCode: userCode,
        verificationUri: verificationUri,
        expiresAt: expiresAt,
        pollingInterval: pollingInterval,
      );

  GitHubPendingDeviceSession copyWith({Duration? pollingInterval}) =>
      GitHubPendingDeviceSession(
        deviceCode: deviceCode,
        userCode: userCode,
        verificationUri: verificationUri,
        expiresAt: expiresAt,
        pollingInterval: pollingInterval ?? this.pollingInterval,
        clientId: clientId,
      );

  String encode() => jsonEncode(<String, Object?>{
    'version': _version,
    'device_code': deviceCode,
    'user_code': userCode,
    'verification_uri': verificationUri.toString(),
    'expires_at': expiresAt.toUtc().toIso8601String(),
    'polling_interval_seconds': pollingInterval.inSeconds,
    'client_id': clientId,
  });

  static GitHubPendingDeviceSession? decode(String raw) {
    if (raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map || decoded['version'] != _version) return null;
      final deviceCode = decoded['device_code'];
      final userCode = decoded['user_code'];
      final uriRaw = decoded['verification_uri'];
      final expiresRaw = decoded['expires_at'];
      final intervalRaw = decoded['polling_interval_seconds'];
      final clientId = decoded['client_id'];
      if (deviceCode is! String ||
          deviceCode.isEmpty ||
          userCode is! String ||
          userCode.isEmpty ||
          uriRaw is! String ||
          expiresRaw is! String ||
          clientId is! String ||
          clientId.isEmpty) {
        return null;
      }
      final uri = Uri.tryParse(uriRaw);
      final expiresAt = DateTime.tryParse(expiresRaw);
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.host != 'github.com' ||
          uri.path != '/login/device' ||
          expiresAt == null) {
        return null;
      }
      final seconds = intervalRaw is num && intervalRaw > 0
          ? intervalRaw.toInt()
          : 5;
      return GitHubPendingDeviceSession(
        deviceCode: deviceCode,
        userCode: userCode,
        verificationUri: uri,
        expiresAt: expiresAt,
        pollingInterval: Duration(seconds: seconds),
        clientId: clientId,
      );
    } on FormatException {
      return null;
    }
  }

  @override
  String toString() =>
      'GitHubPendingDeviceSession(userCode: $userCode, redacted)';
}
