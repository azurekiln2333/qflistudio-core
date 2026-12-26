import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:qfli_studio_core/github/github_api.dart';
import 'package:qfli_studio_core/github/github_auth_controller.dart';
import 'package:qfli_studio_core/github/github_credential_store.dart';
import 'package:qfli_studio_core/github/github_models.dart';
import 'package:qfli_studio_core/github/github_token_session.dart';

const _clientId = 'public-test-client-id';

/// Earlier than the real clock: the API stamps device codes with real time.
final _start = DateTime.utc(2020, 1, 1, 12);

http.Response _json(Object? body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: const {'content-type': 'application/json'},
);

/// GitHub's token rules: 8-hour access tokens and single-use refresh tokens.
class _GitHubServer {
  _GitHubServer({this.generation = 1});

  int generation;
  int renewals = 0;
  int repositoryCalls = 0;
  bool refuseRenewal = false;
  bool offline = false;
  Completer<void>? renewalGate;
  final Completer<void> renewalStarted = Completer<void>();
  final List<Map<String, String>> renewalFields = [];

  String get access => 'access-$generation';
  String get refresh => 'refresh-$generation';

  Map<String, Object?> get grant => {
    'access_token': access,
    'expires_in': 28800,
    'refresh_token': refresh,
    'refresh_token_expires_in': 15897600,
    'token_type': 'bearer',
  };

  late final GitHubApi api = GitHubApi(client: MockClient(_handle));

  Future<http.Response> _handle(http.Request request) async {
    if (offline) throw http.ClientException('offline');
    switch (request.url.path) {
      case '/login/device/code':
        return _json({
          'device_code': 'device',
          'user_code': 'ABCD-EFGH',
          'verification_uri': 'https://github.com/login/device',
          'expires_in': 900,
          'interval': 1,
        });
      case '/login/oauth/access_token':
        final fields = request.bodyFields;
        if (fields['grant_type'] != 'refresh_token') return _json(grant);
        renewals++;
        renewalFields.add(fields);
        if (!renewalStarted.isCompleted) renewalStarted.complete();
        await renewalGate?.future;
        if (refuseRenewal || fields['refresh_token'] != refresh) {
          return _json({'error': 'bad_refresh_token'});
        }
        generation++;
        return _json(grant);
    }
    if (request.headers['authorization'] != 'Bearer $access') {
      return _json({'message': 'Bad credentials'}, 401);
    }
    if (request.url.path == '/user') {
      return _json({'id': 7, 'login': 'octocat'});
    }
    repositoryCalls++;
    return _json(<Object?>[]);
  }
}

class _Vault implements GitHubCredentialStore {
  _Vault([this.value]);

  String? value;
  bool failWrites = false;

  @override
  bool get isAvailable => true;

  @override
  Future<String?> readAccessToken() async => value;

  @override
  Future<void> writeAccessToken(String token) async {
    if (failWrites) throw const GitHubSecureStorageException('vault locked');
    value = token;
  }

  @override
  Future<void> deleteAccessToken() async => value = null;
}

/// Returns [stale] for the first read, as if a renewal landed just after it.
class _StaleOnceVault implements GitHubCredentialStore {
  _StaleOnceVault(this._vault, this._stale);

  final _Vault _vault;
  String? _stale;

  @override
  bool get isAvailable => true;

  @override
  Future<String?> readAccessToken() async {
    final stale = _stale;
    _stale = null;
    return stale ?? _vault.value;
  }

  @override
  Future<void> writeAccessToken(String token) => _vault.writeAccessToken(token);

  @override
  Future<void> deleteAccessToken() => _vault.deleteAccessToken();
}

String _stored(_GitHubServer server, {required Duration validFor}) =>
    GitHubTokenSession(
      accessToken: server.access,
      refreshToken: server.refresh,
      accessExpiresAt: _start.add(validFor),
      refreshExpiresAt: _start.add(const Duration(days: 180)),
    ).encode();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DateTime now;
  setUp(() => now = _start);

  GitHubAuthController controllerFor(
    _GitHubServer server,
    GitHubCredentialStore vault, {
    String clientId = _clientId,
  }) {
    final controller = GitHubAuthController(
      clientId: clientId,
      credentialStore: vault,
      api: server.api,
      sleep: (_) async {},
      clock: () => now,
    );
    addTearDown(controller.dispose);
    return controller;
  }

  /// Signs in and lets the background repository listing finish.
  Future<GitHubAuthController> signedIn(
    _GitHubServer server,
    _Vault vault,
  ) async {
    final controller = controllerFor(server, vault);
    await controller.beginDeviceOAuth();
    await Future<void>.delayed(const Duration(milliseconds: 1));
    expect(controller.status, GitHubAuthStatus.authenticated);
    return controller;
  }

  group('GitHubTokenSession', () {
    test('a token without a refresh token keeps the stored plain format', () {
      const session = GitHubTokenSession(accessToken: 'ghp_plain');
      expect(session.encode(), 'ghp_plain');
      final decoded = GitHubTokenSession.decode('ghp_plain');
      expect(decoded.accessToken, 'ghp_plain');
      expect(decoded.canRefresh, isFalse);
      expect(decoded.expiresWithin(_start, const Duration(days: 999)), isFalse);
    });

    test('a pair survives a round trip and never prints its tokens', () {
      final session = GitHubTokenSession(
        accessToken: 'secret-access',
        refreshToken: 'secret-refresh',
        accessExpiresAt: _start,
      );
      final decoded = GitHubTokenSession.decode(session.encode());
      expect(decoded.accessToken, 'secret-access');
      expect(decoded.refreshToken, 'secret-refresh');
      expect(decoded.accessExpiresAt, _start);
      expect(decoded.toString(), isNot(contains('secret')));
    });

    test('an unreadable value is treated as a plain token', () {
      expect(GitHubTokenSession.decode('{broken').canRefresh, isFalse);
    });
  });

  test('device sign-in stores the pair and never sends a secret', () async {
    final server = _GitHubServer();
    final vault = _Vault();
    final controller = controllerFor(server, vault);

    await controller.beginDeviceOAuth();

    expect(controller.status, GitHubAuthStatus.authenticated);
    final stored = GitHubTokenSession.decode(vault.value!);
    expect(stored.refreshToken, 'refresh-1');
    expect(stored.accessExpiresAt, _start.add(const Duration(hours: 8)));
  });

  test('restore renews an expired token and stores the new pair', () async {
    final server = _GitHubServer();
    final vault = _Vault(_stored(server, validFor: Duration.zero));
    final controller = controllerFor(server, vault);

    await controller.restore();

    expect(controller.status, GitHubAuthStatus.authenticated);
    expect(controller.authMethod, GitHubAuthMethod.oauthDevice);
    expect(controller.cloneCredential?.token, 'access-2');
    expect(GitHubTokenSession.decode(vault.value!).refreshToken, 'refresh-2');
    expect(server.renewalFields.single, {
      'client_id': _clientId,
      'grant_type': 'refresh_token',
      'refresh_token': 'refresh-1',
    });
  });

  test('restore renews when GitHub ends a token before its expiry', () async {
    final server = _GitHubServer();
    final vault = _Vault(
      GitHubTokenSession(
        accessToken: 'revoked-early',
        refreshToken: server.refresh,
        accessExpiresAt: _start.add(const Duration(hours: 7)),
      ).encode(),
    );
    final controller = controllerFor(server, vault);

    await controller.restore();

    expect(controller.status, GitHubAuthStatus.authenticated);
    expect(server.renewals, 1);
  });

  test('restore does not renew a token that is still valid', () async {
    final server = _GitHubServer();
    final vault = _Vault(_stored(server, validFor: const Duration(hours: 7)));
    final controller = controllerFor(server, vault);

    await controller.restore();

    expect(controller.cloneCredential?.token, 'access-1');
    expect(server.renewals, 0);
  });

  test(
    'a refused renewal asks for a new sign-in and keeps the entry',
    () async {
      final server = _GitHubServer()..refuseRenewal = true;
      final vault = _Vault(_stored(server, validFor: Duration.zero));
      final controller = controllerFor(server, vault);

      await controller.restore();

      expect(controller.status, GitHubAuthStatus.error);
      expect(controller.errorStatusCode, 401);
      expect(controller.hasConnection, isTrue);
      expect(controller.errorMessage, isNot(contains('refresh-1')));
    },
  );

  test('a build without a client id cannot renew and says so', () async {
    final server = _GitHubServer();
    final vault = _Vault(_stored(server, validFor: Duration.zero));
    final controller = controllerFor(server, vault, clientId: '');

    await controller.restore();

    expect(controller.errorStatusCode, 401);
    expect(server.renewals, 0);
  });

  test('a session that outlives its token renews on the next use', () async {
    final server = _GitHubServer();
    final vault = _Vault();
    final controller = await signedIn(server, vault);
    now = _start.add(const Duration(hours: 9));

    await controller.refreshRepositories();

    expect(controller.errorMessage, isNull);
    expect(server.renewals, 1);
    expect(controller.cloneCredential?.token, 'access-2');
  });

  test('concurrent uses share one renewal', () async {
    final server = _GitHubServer()..renewalGate = Completer<void>();
    final vault = _Vault();
    final controller = await signedIn(server, vault);
    now = _start.add(const Duration(hours: 9));

    final first = controller.freshCloneCredential();
    final second = controller.freshCloneCredential();
    await server.renewalStarted.future;
    server.renewalGate!.complete();

    expect((await first)?.token, 'access-2');
    expect((await second)?.token, 'access-2');
    expect(server.renewals, 1);
  });

  test('a network failure keeps a token that still has minutes left', () async {
    final server = _GitHubServer();
    final vault = _Vault();
    final controller = await signedIn(server, vault);
    server.offline = true;

    now = _start.add(const Duration(hours: 7, minutes: 58));
    expect((await controller.freshCloneCredential())?.token, 'access-1');

    now = _start.add(const Duration(hours: 8, minutes: 1));
    expect(await controller.freshCloneCredential(), isNull);
    expect(GitHubTokenSession.decode(vault.value!).refreshToken, 'refresh-1');
  });

  test(
    'a renewal that ends after sign-out does not restore the token',
    () async {
      final server = _GitHubServer()..renewalGate = Completer<void>();
      final vault = _Vault();
      final controller = await signedIn(server, vault);
      now = _start.add(const Duration(hours: 9));

      final pending = controller.freshCloneCredential();
      await server.renewalStarted.future;
      await controller.disconnect();
      server.renewalGate!.complete();

      expect(await pending, isNull);
      expect(vault.value, isNull);
      expect(controller.status, GitHubAuthStatus.signedOut);
    },
  );

  test('a renewal is stored even when another controller took over', () async {
    final server = _GitHubServer()..renewalGate = Completer<void>();
    final vault = _Vault();
    final older = await signedIn(server, vault);
    now = _start.add(const Duration(hours: 9));

    final pending = older.freshCloneCredential();
    await server.renewalStarted.future;
    final newer = controllerFor(server, vault);
    final restore = newer.restore();
    await Future<void>.delayed(Duration.zero);
    server.renewalGate!.complete();
    await pending;
    await restore;

    // Both held the same single-use refresh token, so they share one exchange.
    expect(server.renewals, 1);
    expect(newer.status, GitHubAuthStatus.authenticated);
    expect(newer.cloneCredential?.token, 'access-2');
    expect(GitHubTokenSession.decode(vault.value!).refreshToken, 'refresh-2');
  });

  test('a stale read adopts the pair that is already stored', () async {
    final server = _GitHubServer(generation: 2);
    final vault = _Vault(_stored(server, validFor: const Duration(hours: 7)));
    final stale = GitHubTokenSession(
      accessToken: 'access-1',
      refreshToken: 'refresh-1',
      accessExpiresAt: _start,
    ).encode();
    final controller = controllerFor(server, _StaleOnceVault(vault, stale));

    await controller.restore();

    expect(controller.status, GitHubAuthStatus.authenticated);
    expect(controller.cloneCredential?.token, 'access-2');
  });

  test('a vault that rejects the new pair does not end the session', () async {
    final server = _GitHubServer();
    final vault = _Vault();
    final controller = await signedIn(server, vault);
    now = _start.add(const Duration(hours: 9));
    vault.failWrites = true;
    expect((await controller.freshCloneCredential())?.token, 'access-2');

    vault.failWrites = false;
    now = now.add(const Duration(hours: 9));
    expect((await controller.freshCloneCredential())?.token, 'access-3');
    expect(GitHubTokenSession.decode(vault.value!).refreshToken, 'refresh-3');
  });

  test('a personal access token is never renewed', () async {
    final server = _GitHubServer();
    final vault = _Vault('access-1');
    final controller = controllerFor(server, vault);
    await controller.restore();
    now = _start.add(const Duration(days: 30));

    expect((await controller.freshCloneCredential())?.token, 'access-1');
    expect(controller.authMethod, GitHubAuthMethod.personalAccessToken);
    expect(server.renewals, 0);
    expect(vault.value, 'access-1');
  });
}
