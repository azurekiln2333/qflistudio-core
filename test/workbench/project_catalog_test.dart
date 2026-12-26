import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/host/host_models.dart';
import 'package:qfli_studio_core/host/remote_identity.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/workbench/account_project.dart';
import 'package:qfli_studio_core/workbench/account_project_store.dart';
import 'package:qfli_studio_core/workbench/local_copy.dart';
import 'package:qfli_studio_core/workbench/project_catalog.dart';

AccountProjectEntry _entry(
  String name, {
  AccountRemote? primary,
  List<AccountRemote> mirrors = const [],
  String? cloud,
}) => AccountProjectEntry(
  id: AccountProject.newId(),
  content: AccountProjectContent(
    name: name,
    primary: primary,
    mirrors: mirrors,
    cloudProjectId: cloud,
  ),
);

HostRepository _repository(String id, String fullName) => HostRepository(
  hostId: 'github',
  id: id,
  fullName: fullName,
  cloneUrl: 'https://github.com/$fullName.git',
  webUrl: 'https://github.com/$fullName',
  isPrivate: false,
);

Project _folder(String name, {String? cloudId}) =>
    Project.create(name: name, path: '/projects/$name', cloudId: cloudId);

LocalCopyStatus _clone(String remote) => LocalCopyStatus(
  phase: LocalCopyPhase.complete,
  isRepository: true,
  origin: RemoteIdentity.parse(remote),
);

void main() {
  test('copies in the account, on GitHub, in the cloud and here are one', () {
    final cloud = _folder('cloud name', cloudId: 'proj_1');
    final folder = _folder('folder name');
    final result = buildProjectCatalog(
      account: [
        _entry(
          'App',
          primary: const AccountRemote(
            provider: 'github',
            url: 'https://github.com/me/app',
            repoId: '7',
          ),
          cloud: 'proj_1',
        ),
      ],
      // The repository was renamed on GitHub. Its number stayed.
      repositories: [_repository('7', 'me/new-name')],
      projects: [cloud, folder],
      statuses: {folder.id: _clone('git@github.com:me/new-name.git')},
    );
    final project = result.single;
    expect(project.name, 'App');
    expect(project.repository?.id, '7');
    expect(project.cloud?.project, same(cloud));
    expect(project.locals.single.project, same(folder));
    expect(project.onThisDevice.phase, LocalCopyPhase.complete);
  });

  test('an equal name alone joins nothing', () {
    final result = buildProjectCatalog(
      account: [_entry('app')],
      repositories: [_repository('7', 'me/app')],
      projects: [
        _folder('app', cloudId: 'proj_1'),
        _folder('app'),
      ],
    );
    expect(result, hasLength(4));
    expect(result.map((project) => project.name), everyElement('app'));
  });

  test('nothing disappears when bindings overlap', () {
    const shared = AccountRemote(
      provider: 'gitee',
      url: 'https://gitee.com/me/backup',
    );
    final first = _folder('first');
    final second = _folder('second');
    final result = buildProjectCatalog(
      account: [
        _entry('one', mirrors: const [shared]),
        _entry('two', primary: shared),
      ],
      projects: [
        first,
        second,
        _folder('cloud a', cloudId: 'proj_1'),
        _folder('cloud b', cloudId: 'proj_1'),
      ],
      statuses: {
        first.id: _clone('https://gitee.com/me/backup'),
        second.id: _clone('https://gitee.com/me/backup.git'),
      },
    );
    // The project that owns the address wins over one that only backs up to it.
    expect(result.map((project) => project.name), [
      'one',
      'two',
      'cloud a',
      'cloud b',
    ]);
    expect(result[1].locals.map((copy) => copy.project), [first, second]);
  });

  test('a project that is only elsewhere is not downloaded', () {
    final result = buildProjectCatalog(
      repositories: [_repository('7', 'me/app')],
    );
    expect(result.single.onThisDevice.phase, LocalCopyPhase.notDownloaded);
    expect(result.single.locals, isEmpty);
  });

  test('a failed copy does not hide a usable one', () {
    final good = _folder('good');
    final bad = _folder('bad');
    final result = buildProjectCatalog(
      projects: [bad, good],
      statuses: {
        bad.id: LocalCopyStatus(
          phase: LocalCopyPhase.failed,
          origin: RemoteIdentity.parse('https://github.com/me/app'),
        ),
        good.id: _clone('https://github.com/me/app'),
      },
    );
    expect(result.single.onThisDevice.phase, LocalCopyPhase.complete);
  });
}
