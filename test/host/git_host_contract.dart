import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/host/git_host.dart';

/// Rules that every host adapter follows. Run it for each new platform.
void testGitHostContract(String name, GitHost Function() create) {
  group('$name host contract', () {
    final unsupported = throwsA(
      isA<HostException>().having(
        (error) => error.kind,
        'kind',
        HostErrorKind.unsupported,
      ),
    );

    test('describes itself', () {
      final host = create();
      expect(host.info.id, matches(RegExp(r'^[a-z0-9][a-z0-9-]*$')));
      expect(host.info.name, isNotEmpty);
      expect(host.info.webUrl.scheme, anyOf('https', 'http'));
      expect(host.signInMethods, isNotEmpty);
      expect(host.signInMethods.toSet(), hasLength(host.signInMethods.length));
      final own = RemoteIdentity.parse('${host.info.webUrl}owner/repo.git');
      expect(host.owns(own!), isTrue);
      expect(
        host.owns(RemoteIdentity.parse('https://elsewhere.invalid/a/b')!),
        isFalse,
      );
    });

    test('is signed out before a sign-in', () async {
      final host = create();
      expect(host.account, isNull);
      if (host.can(HostCapability.git)) {
        expect(await host.gitCredentials(), isNull);
      }
    });

    test('refuses what it does not declare', () async {
      final host = create();
      final repository = HostRepository(
        hostId: host.info.id,
        id: '1',
        fullName: 'owner/repo',
        cloneUrl: '${host.info.webUrl}owner/repo.git',
        webUrl: '${host.info.webUrl}owner/repo',
        isPrivate: false,
        defaultBranch: 'main',
      );
      final change = ChangeRequest(
        repository: repository,
        number: 1,
        title: 'title',
        webUrl: repository.webUrl,
        branch: 'topic',
        baseBranch: 'main',
        headCommit: 'abc',
        isOpen: true,
        isMerged: false,
      );
      final build = HostBuild(
        repository: repository,
        id: '1',
        name: 'build',
        commit: 'abc',
        state: HostBuildState.failed,
        webUrl: repository.webUrl,
      );
      final file = HostBuildFile(
        build: build,
        id: '1',
        name: 'app',
        sizeBytes: 1,
        expired: false,
      );
      final calls = <HostCapability, List<Future<Object?> Function()>>{
        HostCapability.git: [host.gitCredentials],
        HostCapability.listRepositories: [
          host.listRepositories,
          () => host.repository('owner/repo'),
        ],
        HostCapability.createRepository: [
          () => host.createRepository('repo', isPrivate: true),
        ],
        HostCapability.changeRequest: [
          () => host.openChange(repository, 'topic', title: 'title'),
          () => host.refreshChange(change),
        ],
        HostCapability.merge: [() => host.merge(change)],
        HostCapability.builds: [() => host.builds(repository, 'abc')],
        HostCapability.buildLogs: [() => host.failedLog(build)],
        HostCapability.artifacts: [
          () => host.files(build),
          () => host.download(file),
        ],
      };
      expect(calls.keys.toSet(), HostCapability.values.toSet());
      for (final MapEntry(key: capability, value: actions) in calls.entries) {
        if (host.can(capability)) continue;
        for (final action in actions) {
          await expectLater(action(), unsupported, reason: capability.name);
        }
      }
    });
  });
}
