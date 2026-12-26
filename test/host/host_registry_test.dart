import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/host/git_host.dart';
import 'package:qfli_studio_core/host/git_host_registry.dart';
import 'package:qfli_studio_core/host/plain_git_host.dart';

import 'git_host_contract.dart';

PlainGitHost _plain(String id, String url) => PlainGitHost(
  info: HostInfo(id: id, name: id, webUrl: Uri.parse(url)),
);

void main() {
  testGitHostContract('plain Git', () => _plain('git', 'https://git.test/'));

  group('RemoteIdentity', () {
    test('all addresses of one repository are equal', () {
      final expected = RemoteIdentity.parse('https://github.com/Octocat/Hello');
      for (final remote in const [
        'https://github.com/octocat/hello.git',
        'https://github.com/octocat/hello/',
        'https://someone@github.com/octocat/hello.git',
        'git@github.com:octocat/hello.git',
        'ssh://git@github.com/octocat/hello',
        'ssh://git@github.com:22/octocat/hello.git',
        ' https://GitHub.com:443/octocat/hello.git ',
      ]) {
        expect(RemoteIdentity.parse(remote), expected, reason: remote);
      }
    });

    test('keeps a web port and nested groups', () {
      expect(
        '${RemoteIdentity.parse('http://nas:3000/a/b/c')}',
        'nas:3000/a/b/c',
      );
      expect('${RemoteIdentity.parse('http://nas:80/a/b')}', 'nas/a/b');
    });

    test('rejects local paths and other text', () {
      for (final value in const [
        '',
        r'C:\work\repo',
        'C:/work/repo',
        '/srv/repo.git',
        '../repo',
        'file:///srv/repo.git',
        'https://github.com/',
        'https://github.com/a b',
      ]) {
        expect(RemoteIdentity.parse(value), isNull, reason: value);
      }
    });
  });

  group('GitHostRegistry', () {
    test('finds a host by id, remote and capability', () {
      final first = _plain('first', 'https://first.test/');
      final second = _plain('second', 'http://nas.test:3000/');
      final registry = GitHostRegistry([first, second]);
      expect(registry.byId('second'), same(second));
      expect(registry.byId('missing'), isNull);
      expect(registry.forRemote('git@first.test:a/b.git'), same(first));
      expect(registry.forRemote('http://nas.test:3000/a/b'), same(second));
      expect(registry.forRemote('https://nas.test/a/b'), isNull);
      expect(registry.supporting(HostCapability.git), [first, second]);
      expect(registry.supporting(HostCapability.builds), isEmpty);
    });

    test('refuses two hosts with one id', () {
      expect(
        () => GitHostRegistry([
          _plain('same', 'https://a.test/'),
          _plain('same', 'https://b.test/'),
        ]),
        throwsArgumentError,
      );
    });
  });

  test('a plain host keeps its token in memory only', () async {
    final host = _plain('git', 'https://git.test/');
    await expectLater(
      host.signIn(HostSignInMethod.accessToken, accessToken: ' '),
      throwsA(isA<HostException>()),
    );
    await expectLater(
      host.signIn(HostSignInMethod.deviceCode),
      throwsA(isA<HostException>()),
    );
    await host.signIn(HostSignInMethod.accessToken, accessToken: 'secret');
    expect((await host.gitCredentials())?.token, 'secret');
    expect('${host.account}', isNot(contains('secret')));
    await host.signOut();
    expect(host.account, isNull);
    expect(await host.gitCredentials(), isNull);
  });
}
