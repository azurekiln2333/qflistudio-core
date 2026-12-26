import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qfli_studio_core/github/github_api.dart';
import 'package:qfli_studio_core/github/github_auth_controller.dart';
import 'package:qfli_studio_core/github/github_credential_store.dart';
import 'package:qfli_studio_core/host/git_host.dart';
import 'package:qfli_studio_core/host/github/github_host.dart';

import 'git_host_contract.dart';

typedef _Reply = http.Response Function(http.Request request);

http.Response _json(Object? body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: const {'content-type': 'application/json; charset=utf-8'},
);

/// Answers only the routes a test names. Anything else fails the test.
class _Server {
  final Map<String, _Reply> routes = {};
  final List<http.Request> requests = [];

  late final GitHubApi api = GitHubApi(client: MockClient(_handle));

  Future<http.Response> _handle(http.Request request) async {
    requests.add(request);
    final route = '${request.method} ${request.url.host}${request.url.path}';
    if (route == 'GET api.github.com/user') {
      return _json({'id': 7, 'login': 'octocat', 'name': 'Mona'});
    }
    final reply = routes[route];
    if (reply == null) {
      if (request.url.path == '/user/repos') return _json(<Object?>[]);
      throw StateError('unexpected request: $route');
    }
    return reply(request);
  }

  http.Request last(String path) =>
      requests.lastWhere((request) => request.url.path == path);
}

Map<String, Object?> _repositoryJson({Map<String, Object?> extra = const {}}) =>
    {
      'id': 42,
      'name': 'hello',
      'full_name': 'octocat/hello',
      'owner': {'login': 'octocat'},
      'private': true,
      'html_url': 'https://github.com/octocat/hello',
      'clone_url': 'https://github.com/octocat/hello.git',
      'default_branch': 'main',
      ...extra,
    };

Map<String, Object?> _pullJson({Map<String, Object?> extra = const {}}) => {
  'number': 5,
  'title': '加一个按钮',
  'html_url': 'https://github.com/octocat/hello/pull/5',
  'state': 'open',
  'head': {'ref': 'topic', 'sha': 'abc123'},
  'base': {'ref': 'main'},
  ...extra,
};

const _repository = HostRepository(
  hostId: 'github',
  id: '42',
  fullName: 'octocat/hello',
  cloneUrl: 'https://github.com/octocat/hello.git',
  webUrl: 'https://github.com/octocat/hello',
  isPrivate: true,
  defaultBranch: 'main',
);

const _build = HostBuild(
  repository: _repository,
  id: '900',
  name: 'ci',
  commit: 'abc123',
  state: HostBuildState.failed,
  webUrl: 'https://github.com/octocat/hello/actions/runs/900',
);

const _repo = 'api.github.com/repos/octocat/hello';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  GitHubHost hostFor(_Server server) {
    final auth = GitHubAuthController(
      clientId: 'public-test-client-id',
      credentialStore: MemoryGitHubCredentialStore(),
      api: server.api,
    );
    addTearDown(auth.dispose);
    return GitHubHost(auth: auth, api: server.api);
  }

  testGitHostContract('GitHub', () => hostFor(_Server()));

  late _Server server;
  late GitHubHost host;
  setUp(() async {
    server = _Server();
    host = hostFor(server);
    await host.signIn(HostSignInMethod.accessToken, accessToken: 'ci-token');
  });

  Matcher failsWith(HostErrorKind kind) => throwsA(
    isA<HostException>()
        .having((error) => error.kind, 'kind', kind)
        .having((error) => '$error', 'message', isNot(contains('ci-token'))),
  );

  test('shares the session of the existing GitHub controller', () async {
    expect(host.account?.login, 'octocat');
    expect(host.account?.id, '7');
    expect((await host.gitCredentials())?.token, 'ci-token');
    await host.signOut();
    expect(host.account, isNull);
    await expectLater(
      host.listRepositories(),
      failsWith(HostErrorKind.signInRequired),
    );
  });

  test('lists repositories with a cursor and the home list details', () async {
    server.routes['GET api.github.com/user/repos'] = (request) {
      final second = request.url.queryParameters['page'] == '2';
      return http.Response(
        jsonEncode([
          _repositoryJson(
            extra: {
              'fork': true,
              'size': 19,
              'pushed_at': '2026-12-26T06:00:00Z',
            },
          ),
        ]),
        200,
        headers: {
          'content-type': 'application/json',
          if (!second)
            'link': '<https://api.github.com/user/repos?page=2>; rel="next"',
        },
      );
    };
    final first = await host.listRepositories();
    final repository = first.repositories.single;
    expect(repository.id, '42');
    expect(repository.name, 'hello');
    expect(repository.isFork, isTrue);
    expect(repository.forkOf, isNull);
    expect(repository.sizeBytes, 19 * 1024);
    expect(repository.pushedAt, DateTime.utc(2026, 12, 26, 6));
    final second = await host.listRepositories(cursor: first.nextCursor);
    expect(second.nextCursor, isNull);
    await expectLater(
      host.listRepositories(cursor: 'https://evil.test/user/repos'),
      failsWith(HostErrorKind.unavailable),
    );
  });

  test('reads the fork source of one repository', () async {
    server.routes['GET $_repo'] = (_) => _json(
      _repositoryJson(
        extra: {
          'fork': true,
          'parent': {'html_url': 'https://github.com/upstream/hello'},
        },
      ),
    );
    final repository = await host.repository('octocat/hello');
    expect(repository.forkOf, 'https://github.com/upstream/hello');
    for (final name in const ['octocat', 'a/b/c', '../user', 'a/..', 'a/b?c']) {
      await expectLater(host.repository(name), throwsA(isA<HostException>()));
    }
  });

  test('creates a private repository', () async {
    server.routes['POST api.github.com/user/repos'] = (_) =>
        _json(_repositoryJson(), 201);
    await host.createRepository('hello', isPrivate: true);
    expect(jsonDecode(server.last('/user/repos').body), {
      'name': 'hello',
      'private': true,
    });
  });

  group('change requests', () {
    test('opens one on the default branch', () async {
      server.routes['GET $_repo/pulls'] = (_) => _json(<Object?>[]);
      server.routes['POST $_repo/pulls'] = (_) => _json(_pullJson(), 201);
      final change = await host.openChange(
        _repository,
        'topic',
        title: '加一个按钮',
      );
      expect(change.number, 5);
      expect(change.title, '加一个按钮');
      expect(change.headCommit, 'abc123');
      expect(change.isOpen, isTrue);
      expect(change.canMerge, isNull);
      expect(jsonDecode(server.last('/repos/octocat/hello/pulls').body), {
        'title': '加一个按钮',
        'body': '',
        'head': 'topic',
        'base': 'main',
      });
    });

    test('returns the open one instead of a second', () async {
      server.routes['GET $_repo/pulls'] = (request) {
        expect(request.url.queryParameters['head'], 'octocat:topic');
        return _json([_pullJson()]);
      };
      final change = await host.openChange(_repository, 'topic', title: 'x');
      expect(change.number, 5);
    });

    test('merges only the commit that was tried', () async {
      server.routes['GET $_repo/pulls/5'] = (_) =>
          _json(_pullJson(extra: {'mergeable': true}));
      server.routes['PUT $_repo/pulls/5/merge'] = (_) =>
          _json({'merged': true, 'sha': 'def'});
      server.routes['GET $_repo/pulls'] = (_) => _json([_pullJson()]);
      final opened = await host.openChange(_repository, 'topic', title: 'x');
      final change = await host.refreshChange(opened);
      expect(change.canMerge, isTrue);
      await host.merge(change);
      expect(
        jsonDecode(server.last('/repos/octocat/hello/pulls/5/merge').body),
        {'sha': 'abc123'},
      );
      server.routes['PUT $_repo/pulls/5/merge'] = (_) =>
          _json({'message': 'Head branch was modified'}, 409);
      await expectLater(host.merge(change), failsWith(HostErrorKind.conflict));
    });
  });

  group('builds', () {
    test('maps every status of a run', () async {
      const cases = <(String, String?, HostBuildState)>[
        ('queued', null, HostBuildState.queued),
        ('pending', null, HostBuildState.queued),
        ('in_progress', null, HostBuildState.running),
        ('waiting', null, HostBuildState.needsAction),
        ('completed', 'success', HostBuildState.passed),
        ('completed', 'failure', HostBuildState.failed),
        ('completed', 'timed_out', HostBuildState.failed),
        ('completed', 'startup_failure', HostBuildState.failed),
        ('completed', 'cancelled', HostBuildState.cancelled),
        ('completed', 'skipped', HostBuildState.skipped),
        ('completed', 'action_required', HostBuildState.needsAction),
      ];
      server.routes['GET $_repo/actions/runs'] = (request) {
        expect(request.url.queryParameters['head_sha'], 'abc123');
        return _json({
          'workflow_runs': [
            for (final (index, (status, conclusion, _)) in cases.indexed)
              {
                'id': index,
                'name': index == 0 ? null : 'ci',
                'path': '.github/workflows/ci.yml',
                'head_sha': 'abc123',
                'head_branch': 'topic',
                'status': status,
                'conclusion': conclusion,
                'html_url': 'https://github.com/octocat/hello/actions/runs/1',
              },
          ],
        });
      };
      final builds = await host.builds(_repository, 'abc123');
      expect(builds.map((build) => build.state), cases.map((item) => item.$3));
      expect(builds.first.name, '.github/workflows/ci.yml');
      expect(builds.first.isFinished, isFalse);
      expect(builds.last.isFinished, isFalse);
    });

    test('reads the end of failed logs without sending the token on', () async {
      server.routes['GET $_repo/actions/runs/900/jobs'] = (_) => _json({
        'jobs': [
          {
            'id': 1,
            'name': 'lint',
            'status': 'completed',
            'conclusion': 'success',
          },
          {
            'id': 2,
            'name': 'test',
            'status': 'completed',
            'conclusion': 'failure',
          },
        ],
      });
      server.routes['GET $_repo/actions/jobs/2/logs'] = (_) => http.Response(
        '',
        302,
        headers: const {'location': 'https://storage.test/log?sig=1'},
      );
      server.routes['GET storage.test/log'] = (_) =>
          http.Response('${'x' * 500}THE END', 200);

      final log = await host.failedLog(_build, maxBytes: 20);

      expect(log, contains('== test =='));
      expect(log, contains('THE END'));
      expect(log, isNot(contains('lint')));
      expect(log.length, lessThan(60));
      expect(server.last('/log').headers, isNot(contains('authorization')));
      expect(server.last('/log').headers, isNot(contains('Authorization')));
    });

    test('refuses a download address that is not HTTPS', () async {
      server.routes['GET $_repo/actions/artifacts/3/zip'] = (_) =>
          http.Response('', 302, headers: const {'location': 'http://a.test/'});
      await expectLater(
        host.download(
          const HostBuildFile(
            build: _build,
            id: '3',
            name: 'app',
            sizeBytes: 1,
            expired: false,
          ),
        ),
        failsWith(HostErrorKind.unavailable),
      );
    });

    test('lists and downloads the files of a build', () async {
      server.routes['GET $_repo/actions/runs/900/artifacts'] = (_) => _json({
        'artifacts': [
          {
            'id': 3,
            'name': 'app-release',
            'size_in_bytes': 5,
            'expired': false,
            'expires_at': '2027-01-01T00:00:00Z',
          },
        ],
      });
      server.routes['GET $_repo/actions/artifacts/3/zip'] = (_) =>
          http.Response(
            '',
            302,
            headers: const {'location': 'https://storage.test/zip'},
          );
      server.routes['GET storage.test/zip'] = (_) =>
          http.Response('bytes', 200);
      final file = (await host.files(_build)).single;
      expect(file.name, 'app-release');
      expect(file.expiresAt, DateTime.utc(2027));
      final download = await host.download(file);
      expect(
        utf8.decode(await download.bytes.expand((part) => part).toList()),
        'bytes',
      );
    });
  });

  test('failures keep their meaning', () async {
    const cases = <(int, HostErrorKind)>[
      (401, HostErrorKind.signInRequired),
      (403, HostErrorKind.forbidden),
      (404, HostErrorKind.notFound),
      (422, HostErrorKind.invalid),
      (429, HostErrorKind.rateLimited),
      (502, HostErrorKind.unavailable),
    ];
    for (final (status, kind) in cases) {
      server.routes['GET $_repo'] = (_) => _json({'message': 'x'}, status);
      await expectLater(host.repository('octocat/hello'), failsWith(kind));
    }
  });
}
