import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qfli_studio_core/github/github_api.dart';
import 'package:qfli_studio_core/github/github_auth_controller.dart';
import 'package:qfli_studio_core/github/github_credential_store.dart';
import 'package:qfli_studio_core/github/github_doh_client.dart';
import 'package:qfli_studio_core/github/github_models.dart';
import 'package:qfli_studio_core/github/github_scope.dart';
import 'package:qfli_studio_core/github/github_token_session.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/pages/git/github_accounts_page.dart';
import 'package:qfli_studio_core/pages/profile_page.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';

http.Response _json(Object? body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: const <String, String>{'content-type': 'application/json'},
);

Map<String, Object?> _repoJson(int id, String fullName) {
  final parts = fullName.split('/');
  return <String, Object?>{
    'id': id,
    'name': parts[1],
    'full_name': fullName,
    'owner': <String, Object?>{'login': parts[0]},
    'private': false,
    'html_url': 'https://github.com/$fullName',
    'clone_url': 'https://github.com/$fullName.git',
  };
}

Widget _app(Widget home) => MaterialApp(
  locale: const Locale('zh', 'CN'),
  supportedLocales: StudioLocalizations.supportedLocales,
  localizationsDelegates: const [
    StudioLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  theme: AppTheme.light,
  home: home,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  StudioProfile? previousProfile;
  setUp(() {
    previousProfile = StudioProfile.current;
    StudioProfile.current = null;
  });
  tearDown(() => StudioProfile.current = previousProfile);

  group('DoH resolver', () {
    test('parseDnsJsonAddresses extracts A/AAAA records and skips invalid', () {
      final addresses = GitHubDohResolver.parseDnsJsonAddresses(
        jsonEncode(<String, Object?>{
          'Status': 0,
          'Answer': <Object?>[
            <String, Object?>{'type': 5, 'data': 'github.com.'},
            <String, Object?>{'type': 1, 'data': '140.82.113.4'},
            <String, Object?>{'type': 1, 'data': '140.82.113.4'},
            <String, Object?>{'type': 28, 'data': '2606:50c0:8000::154'},
            <String, Object?>{'type': 1, 'data': 'not-an-ip'},
          ],
        }),
      );
      expect(addresses.map((a) => a.address).toList(), <String>[
        '140.82.113.4',
        '2606:50c0:8000::154',
      ]);
      expect(GitHubDohResolver.parseDnsJsonAddresses('broken{'), isEmpty);
    });
  });

  group('Device Flow resilience & persistence', () {
    test(
      'preserves device_code across transient network errors and completes on resume/retry without re-requesting code',
      () async {
        final store = MemoryGitHubCredentialStore();
        var deviceCodeRequests = 0;
        var pollAttempts = 0;
        final pollDeviceCodes = <String>[];
        final sleepDelays = <Duration>[];
        final resumeGate = Completer<void>();

        final api = GitHubApi(
          client: MockClient((request) async {
            if (request.url.path == '/login/device/code') {
              deviceCodeRequests++;
              return _json(<String, Object?>{
                'device_code': 'dev-code-1',
                'user_code': 'WXYZ-1234',
                'verification_uri': 'https://github.com/login/device',
                'expires_in': 900,
                'interval': 5,
              });
            }
            if (request.url.path == '/login/oauth/access_token') {
              pollAttempts++;
              pollDeviceCodes.add(request.bodyFields['device_code'] ?? '');
              if (pollAttempts == 1) {
                // Simulate mobile network drop when returning from browser.
                throw http.ClientException('Network unreachable');
              }
              if (pollAttempts == 2) {
                // Simulate transient 502 from GitHub edge.
                return _json(<String, Object?>{'message': 'Bad Gateway'}, 502);
              }
              return _json(<String, Object?>{
                'access_token': 'gho_recovered_token',
                'token_type': 'bearer',
              });
            }
            if (request.url.path == '/user') {
              return _json(<String, Object?>{'id': 10, 'login': 'alice'});
            }
            if (request.url.path == '/user/repos') {
              return _json(<Object?>[_repoJson(101, 'alice/app')]);
            }
            return _json(<String, Object?>{}, 404);
          }),
        );
        addTearDown(api.close);

        final controller = GitHubAuthController(
          clientId: 'public-client-id',
          credentialStore: store,
          api: api,
          sleep: (duration) async {
            sleepDelays.add(duration);
            if (pollAttempts >= 2 && !resumeGate.isCompleted) {
              // Hold the backoff wait until resumeDeviceOAuth wakes it up.
              await resumeGate.future;
            }
          },
        );
        addTearDown(controller.dispose);

        final flow = controller.beginDeviceOAuth();
        // Wait until the two transient failures have been observed.
        while (pollAttempts < 2) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }

        // Session is preserved (not dropped, not reset to signedOut/error).
        expect(deviceCodeRequests, 1);
        expect(controller.status, GitHubAuthStatus.awaitingDeviceAuthorization);
        expect(controller.deviceAuthorization?.userCode, 'WXYZ-1234');
        expect(controller.hasPendingDeviceAuthorization, isTrue);
        expect(controller.isDeviceAuthorizationRetrying, isTrue);
        expect(store.hasPendingDeviceSession, isTrue);

        // App returns to foreground / user taps "继续检查授权状态" -> wakes backoff immediately.
        await controller.resumeDeviceOAuth(immediate: true);
        await flow;

        expect(deviceCodeRequests, 1);
        expect(pollDeviceCodes, everyElement('dev-code-1'));
        expect(controller.status, GitHubAuthStatus.authenticated);
        expect(controller.account?.login, 'alice');
        expect(controller.deviceAuthorization, isNull);
        expect(store.hasPendingDeviceSession, isFalse);
        expect(sleepDelays.length, greaterThanOrEqualTo(2));
      },
    );

    test(
      'restores persisted pending device_code session across controller restart and clears on expired_token/access_denied',
      () async {
        final store = MemoryGitHubCredentialStore();
        final now = DateTime.utc(2027, 1, 2, 12, 0, 0);
        final persisted = GitHubPendingDeviceSession(
          deviceCode: 'persisted-dev-code',
          userCode: 'REST-5678',
          verificationUri: Uri.https('github.com', '/login/device'),
          expiresAt: now.add(const Duration(minutes: 10)),
          pollingInterval: const Duration(seconds: 5),
          clientId: 'public-client-id',
        );
        await store.writePendingDeviceSession(persisted.encode());

        var pollResponse = 'expired_token';
        final api = GitHubApi(
          client: MockClient((request) async {
            if (request.url.path == '/login/oauth/access_token') {
              expect(request.bodyFields['device_code'], 'persisted-dev-code');
              return _json(<String, Object?>{'error': pollResponse});
            }
            return _json(<String, Object?>{}, 404);
          }),
        );
        addTearDown(api.close);

        final controller = GitHubAuthController(
          clientId: 'public-client-id',
          credentialStore: store,
          api: api,
          sleep: (_) async {},
          clock: () => now,
        );
        addTearDown(controller.dispose);

        await controller.restore();
        // Let the resumed polling settle on expired_token.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(controller.status, GitHubAuthStatus.error);
        expect(controller.deviceAuthorization, isNull);
        expect(store.hasPendingDeviceSession, isFalse);

        // Now test access_denied cleanup as well.
        pollResponse = 'access_denied';
        await store.writePendingDeviceSession(persisted.encode());
        final controller2 = GitHubAuthController(
          clientId: 'public-client-id',
          credentialStore: store,
          api: api,
          sleep: (_) async {},
          clock: () => now,
        );
        addTearDown(controller2.dispose);
        await controller2.restore();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(controller2.status, GitHubAuthStatus.error);
        expect(controller2.errorMessage, contains('拒绝'));
        expect(store.hasPendingDeviceSession, isFalse);
      },
    );
  });

  group('Multi-account binding, switching, unbinding & legacy migration', () {
    test(
      'migrates legacy single-account token to v2 multi-account storage automatically',
      () async {
        final store = MemoryGitHubCredentialStore();
        await store.writeAccessToken('legacy-pat-token');
        expect(store.hasToken, isTrue);
        expect(store.hasAccountsPayload, isFalse);

        final api = GitHubApi(
          client: MockClient((request) async {
            if (request.url.path == '/user') {
              expect(
                request.headers['authorization'],
                'Bearer legacy-pat-token',
              );
              return _json(<String, Object?>{
                'id': 42,
                'login': 'legacy-user',
                'name': 'Legacy User',
              });
            }
            if (request.url.path == '/user/repos') {
              return _json(<Object?>[_repoJson(1, 'legacy-user/demo')]);
            }
            return _json(<String, Object?>{}, 404);
          }),
        );
        addTearDown(api.close);

        final controller = GitHubAuthController(
          credentialStore: store,
          api: api,
        );
        addTearDown(controller.dispose);

        await controller.restore();
        expect(controller.status, GitHubAuthStatus.authenticated);
        expect(controller.account?.login, 'legacy-user');
        expect(controller.accounts, hasLength(1));
        expect(controller.activeAccountId, 42);
        // Migrated to v2 payload and cleaned up legacy v1 key.
        expect(store.hasAccountsPayload, isTrue);
        expect(store.hasToken, isFalse);

        // Fresh controller restores directly from v2 payload.
        final controller2 = GitHubAuthController(
          credentialStore: store,
          api: api,
        );
        addTearDown(controller2.dispose);
        await controller2.restore();
        expect(controller2.status, GitHubAuthStatus.authenticated);
        expect(controller2.account?.login, 'legacy-user');
        expect(controller2.accounts, hasLength(1));
      },
    );

    test(
      'binds multiple accounts, switches active account with repos/clone credentials, and unbinds cleanly',
      () async {
        final store = MemoryGitHubCredentialStore();
        final api = GitHubApi(
          client: MockClient((request) async {
            final auth = request.headers['authorization'];
            if (request.url.path == '/user') {
              if (auth == 'Bearer pat-alice') {
                return _json(<String, Object?>{
                  'id': 1,
                  'login': 'alice',
                  'name': 'Alice',
                });
              }
              if (auth == 'Bearer pat-bob') {
                return _json(<String, Object?>{
                  'id': 2,
                  'login': 'bob',
                  'name': 'Bob',
                });
              }
            }
            if (request.url.path == '/user/repos') {
              if (auth == 'Bearer pat-alice') {
                return _json(<Object?>[_repoJson(101, 'alice/repo-a')]);
              }
              if (auth == 'Bearer pat-bob') {
                return _json(<Object?>[_repoJson(202, 'bob/repo-b')]);
              }
            }
            return _json(<String, Object?>{}, 404);
          }),
        );
        addTearDown(api.close);

        final controller = GitHubAuthController(
          credentialStore: store,
          api: api,
        );
        addTearDown(controller.dispose);

        // Bind Alice, then Bob.
        await controller.signInWithPat('pat-alice');
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(controller.accounts, hasLength(1));
        expect(controller.account?.login, 'alice');
        expect(controller.repositories.single.fullName, 'alice/repo-a');

        await controller.signInWithPat('pat-bob');
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(controller.accounts, hasLength(2));
        expect(controller.activeAccountId, 2);
        expect(controller.account?.login, 'bob');
        expect(controller.cloneCredential?.token, 'pat-bob');
        expect(controller.repositories.single.fullName, 'bob/repo-b');

        // Switch back to Alice.
        await controller.switchAccount(1);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(controller.activeAccountId, 1);
        expect(controller.account?.login, 'alice');
        expect(controller.cloneCredential?.token, 'pat-alice');
        expect(controller.repositories.single.fullName, 'alice/repo-a');
        final cloneReq = controller.buildCloneRequest(
          controller.repositories.single,
        );
        expect(cloneReq?.token, 'pat-alice');
        expect(cloneReq?.name, 'alice/repo-a');

        // Persistence keeps both accounts and Alice as active.
        final restored = GitHubAuthController(credentialStore: store, api: api);
        addTearDown(restored.dispose);
        await restored.restore();
        expect(restored.accounts, hasLength(2));
        expect(restored.activeAccountId, 1);
        expect(restored.account?.login, 'alice');

        // Unbind active account (Alice) -> automatically switches to Bob.
        await restored.removeAccount(1);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(restored.accounts, hasLength(1));
        expect(restored.activeAccountId, 2);
        expect(restored.account?.login, 'bob');
        expect(restored.cloneCredential?.token, 'pat-bob');

        // Unbind last account (Bob) -> signedOut and vault cleared.
        await restored.removeAccount(2);
        expect(restored.accounts, isEmpty);
        expect(restored.status, GitHubAuthStatus.signedOut);
        expect(store.hasAccountsPayload, isFalse);
      },
    );
  });

  group('Widget tests: auto-copy, Profile slimming & GitHubAccountsPage', () {
    testWidgets(
      'auto-copies user_code to clipboard and shows SnackBar when opening browser, and retries on lifecycle resume',
      (tester) async {
        String? copiedText;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedText = (call.arguments as Map)['text'] as String?;
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          );
        });

        final openedUrls = <String>[];
        final store = MemoryGitHubCredentialStore();
        var pollCount = 0;
        final holdBackoff = Completer<void>();

        final api = GitHubApi(
          client: MockClient((request) async {
            if (request.url.path == '/login/device/code') {
              return _json(<String, Object?>{
                'device_code': 'ui-dev-code',
                'user_code': 'COPY-9988',
                'verification_uri': 'https://github.com/login/device',
                'expires_in': 900,
                'interval': 5,
              });
            }
            if (request.url.path == '/login/oauth/access_token') {
              pollCount++;
              if (pollCount == 1) {
                throw http.ClientException('connection reset');
              }
              return _json(<String, Object?>{
                'access_token': 'gho_ui_token',
                'token_type': 'bearer',
              });
            }
            if (request.url.path == '/user') {
              return _json(<String, Object?>{'id': 77, 'login': 'octo-ui'});
            }
            return _json(<Object?>[]);
          }),
        );
        addTearDown(api.close);

        final controller = GitHubAuthController(
          clientId: 'public-client-id',
          credentialStore: store,
          api: api,
          sleep: (_) => holdBackoff.future,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _app(
            GitHubAccountsPage(
              controller: controller,
              openUrl: (url) async => openedUrls.add(url),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Start Device Flow.
        await tester.tap(find.byKey(const ValueKey('github-oauth-connect')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));

        expect(find.text('COPY-9988'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('github-open-browser')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('github-retry-poll')), findsOneWidget);

        // Tap "打开授权页面" -> auto-copies pairing code & shows SnackBar.
        copiedText = null;
        await tester.tap(find.byKey(const ValueKey('github-open-browser')));
        await tester.pump();
        expect(copiedText, 'COPY-9988');
        expect(openedUrls, <String>['https://github.com/login/device']);
        expect(find.textContaining('COPY-9988'), findsWidgets);

        // Simulate app returning to foreground (AppLifecycleState.resumed) ->
        // first poll fails with transient error, second retry succeeds!
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        expect(controller.status, GitHubAuthStatus.awaitingDeviceAuthorization);
        expect(controller.deviceAuthorization?.userCode, 'COPY-9988');

        // Tap explicit "继续检查授权状态" button to immediately complete!
        await tester.tap(find.byKey(const ValueKey('github-retry-poll')));
        await tester.pumpAndSettle();

        expect(controller.status, GitHubAuthStatus.authenticated);
        expect(controller.account?.login, 'octo-ui');
        expect(find.text('octo-ui'), findsOneWidget);
      },
    );

    testWidgets(
      'ProfileTab shows compact entry only, and GitHubAccountsPage supports bind/switch/unbind',
      (tester) async {
        final store = MemoryGitHubCredentialStore();
        final api = GitHubApi(
          client: MockClient((request) async {
            final auth = request.headers['authorization'];
            if (request.url.path == '/user') {
              if (auth == 'Bearer pat-a') {
                return _json(<String, Object?>{'id': 1, 'login': 'alice'});
              }
              return _json(<String, Object?>{'id': 2, 'login': 'bob'});
            }
            return _json(<Object?>[]);
          }),
        );
        addTearDown(api.close);

        final github = GitHubAuthController(credentialStore: store, api: api);
        final auth = AuthStore();
        final settings = SettingsStore();
        final projects = ProjectStore();
        addTearDown(github.dispose);
        addTearDown(auth.dispose);
        addTearDown(settings.dispose);
        addTearDown(projects.dispose);

        await tester.pumpWidget(
          GitHubScope(
            controller: github,
            child: _app(
              ProfileTab(auth: auth, settings: settings, store: projects),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // First-level Profile shows only the compact disconnected entry.
        expect(
          find.byKey(const ValueKey('profile-github-entry')),
          findsOneWidget,
        );
        expect(find.text('GitHub 账号'), findsOneWidget);
        expect(find.text('未连接'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('github-oauth-connect')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('github-pat')), findsNothing);

        // Tap into secondary GitHubAccountsPage and bind Alice via PAT.
        await tester.tap(find.byKey(const ValueKey('profile-github-entry')));
        await tester.pumpAndSettle();
        expect(find.text('GitHub 账号管理'), findsOneWidget);

        await tester.tap(find.text('个人访问令牌'));
        await tester.pump();
        await tester.enterText(
          find.byKey(const ValueKey('github-pat')),
          'pat-a',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('github-pat-connect')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('github-account-item-1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('github-active-badge-1')),
          findsOneWidget,
        );

        // Bind a second account (Bob).
        await tester.tap(find.byKey(const ValueKey('github-add-account')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('个人访问令牌'));
        await tester.pump();
        await tester.enterText(
          find.byKey(const ValueKey('github-pat')),
          'pat-b',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('github-pat-connect')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('github-account-item-1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('github-account-item-2')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('github-active-badge-2')),
          findsOneWidget,
        );

        // Switch active account back to Alice.
        await tester.tap(find.byKey(const ValueKey('github-switch-1')));
        await tester.pumpAndSettle();
        expect(github.activeAccountId, 1);
        expect(
          find.byKey(const ValueKey('github-active-badge-1')),
          findsOneWidget,
        );

        // Go back to ProfileTab and verify compact multi-account summary.
        Navigator.of(tester.element(find.byType(GitHubAccountsPage))).pop();
        await tester.pumpAndSettle();
        expect(find.text('alice'), findsOneWidget);
        expect(find.text('当前活跃 · 已连接 2 个账号'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('github-oauth-connect')),
          findsNothing,
        );

        // Re-enter GitHubAccountsPage and unbind Bob.
        await tester.tap(find.byKey(const ValueKey('profile-github-entry')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('github-unbind-2')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('github-unbind-confirm-2')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('github-account-item-2')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('github-account-item-1')),
          findsOneWidget,
        );
        expect(github.accounts, hasLength(1));
      },
    );
  });
}
