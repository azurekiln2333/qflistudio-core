import 'package:flutter/foundation.dart';

/// GitHub authentication state exposed to the UI.
enum GitHubAuthStatus {
  signedOut,
  loading,
  awaitingDeviceAuthorization,
  authenticated,
  error,
}

/// How the current account authenticated.
enum GitHubAuthMethod { oauthDevice, personalAccessToken }

/// Public profile returned by GitHub `GET /user`.
@immutable
class GitHubAccount {
  const GitHubAccount({
    required this.id,
    required this.login,
    this.name,
    this.avatarUrl,
  });

  final int id;
  final String login;
  final String? name;
  final String? avatarUrl;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'login': login,
    'name': name,
    'avatar_url': avatarUrl,
  };

  static GitHubAccount? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    final login = value['login'];
    if (id is! num || login is! String || login.trim().isEmpty) return null;
    return GitHubAccount(
      id: id.toInt(),
      login: login,
      name: value['name'] is String ? value['name'] as String : null,
      avatarUrl: value['avatar_url'] is String
          ? value['avatar_url'] as String
          : null,
    );
  }
}

/// Public summary of a bound GitHub account managed by the auth controller.
@immutable
class GitHubBoundAccount {
  const GitHubBoundAccount({
    required this.account,
    required this.authMethod,
    this.requiresReauth = false,
  });

  final GitHubAccount account;
  final GitHubAuthMethod authMethod;
  final bool requiresReauth;

  GitHubBoundAccount copyWith({
    GitHubAccount? account,
    GitHubAuthMethod? authMethod,
    bool? requiresReauth,
  }) => GitHubBoundAccount(
    account: account ?? this.account,
    authMethod: authMethod ?? this.authMethod,
    requiresReauth: requiresReauth ?? this.requiresReauth,
  );
}

/// Repository visible to the authenticated GitHub credential.
@immutable
class GitHubRepository {
  const GitHubRepository({
    required this.id,
    required this.name,
    required this.fullName,
    required this.ownerLogin,
    required this.isPrivate,
    required this.htmlUrl,
    required this.cloneUrl,
    this.description,
    this.defaultBranch,
    this.archived = false,
    this.isFork = false,
    this.parentHtmlUrl,
    this.sizeKb,
    this.pushedAt,
    this.language,
    this.stargazersCount,
    this.updatedAt,
  });

  final int id;
  final String name;
  final String fullName;
  final String ownerLogin;
  final bool isPrivate;
  final String htmlUrl;

  /// Clean HTTPS URL; never includes an OAuth/PAT credential.
  final String cloneUrl;

  final String? description;
  final String? defaultBranch;
  final bool archived;
  final bool isFork;

  /// Fork source. GitHub returns it only for a single repository, not in lists.
  final String? parentHtmlUrl;
  final int? sizeKb;
  final DateTime? pushedAt;
  final String? language;
  final int? stargazersCount;
  final DateTime? updatedAt;
}

/// Safe device authorization information shown to the user.
///
/// The OAuth `device_code` is deliberately not a field of this model.
@immutable
class GitHubDeviceAuthorization {
  const GitHubDeviceAuthorization({
    required this.userCode,
    required this.verificationUri,
    required this.expiresAt,
    required this.pollingInterval,
  });

  final String userCode;
  final Uri verificationUri;
  final DateTime expiresAt;
  final Duration pollingInterval;
}

/// Clone-only credential shape. Callers must keep it operation-scoped.
@immutable
class GitHubCloneCredential {
  const GitHubCloneCredential({required this.username, required this.token});

  final String username;
  final String token;

  @override
  String toString() => 'GitHubCloneCredential(redacted)';
}
