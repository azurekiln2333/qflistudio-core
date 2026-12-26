import 'dart:convert';

import 'package:flutter/foundation.dart';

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
