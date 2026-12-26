import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/models/cloud_project.dart';
import 'package:qfli_studio_core/services/api_client.dart';
import 'package:qfli_studio_core/services/local_store_backend.dart';
import 'package:qfli_studio_core/workbench/account_project.dart';
import 'package:qfli_studio_core/workbench/account_project_store.dart';
import 'package:qfli_studio_core/workbench/project_registry_api.dart';

/// Follows the rules of `src/project-registry.js` on the account server.
class _Server implements ProjectRegistryApi {
  final Map<String, (AccountProject, int)> rows = {};
  int seq = 0;
  bool offline = false;
  bool loseNextAnswer = false;
  Set<String> refused = {};
  Future<void> Function()? beforeSave;
  int writes = 0;

  void _connect() {
    if (offline) throw ApiException('offline');
  }

  AccountProject _put(AccountProject project) {
    rows[project.id] = (project, ++seq);
    writes++;
    if (loseNextAnswer) {
      loseNextAnswer = false;
      throw ApiException('timeout');
    }
    return project;
  }

  @override
  Future<AccountProjectPage> list({String? since}) async {
    _connect();
    final from = int.tryParse(since ?? '');
    final full = from == null || from > seq;
    return AccountProjectPage(
      items: [
        for (final (project, changed) in rows.values)
          if (full ? !project.deleted : changed > from) project,
      ],
      cursor: '$seq',
      full: full,
    );
  }

  @override
  Future<AccountProject> save(
    String id,
    AccountProjectContent content, {
    required int baseVersion,
  }) async {
    await beforeSave?.call();
    _connect();
    if (refused.contains(content.name)) {
      throw ApiException('refused', statusCode: 400);
    }
    final row = rows[id]?.$1;
    if (row != null && !row.deleted && row.content == content) return row;
    if (row == null && baseVersion != 0) throw const AccountProjectMissing();
    if (row != null && row.version != baseVersion) {
      throw AccountProjectConflict(row, duplicate: false);
    }
    final identity = content.primary?.identity;
    for (final (other, _) in rows.values) {
      if (other.id != id &&
          !other.deleted &&
          identity != null &&
          other.content.primary?.identity == identity) {
        throw AccountProjectConflict(other, duplicate: true);
      }
    }
    return _put(
      AccountProject(
        id: id,
        content: content,
        version: (row?.version ?? 0) + 1,
        devices: row?.devices ?? const [],
      ),
    );
  }

  @override
  Future<void> remove(String id, {required int version}) async {
    _connect();
    final row = rows[id]?.$1;
    if (row == null) throw const AccountProjectMissing();
    if (row.version != version) {
      throw AccountProjectConflict(row, duplicate: false);
    }
    _put(
      AccountProject(
        id: id,
        content: row.content,
        version: version + 1,
        deleted: true,
      ),
    );
  }

  AccountProject _devices(String id, List<AccountProjectDevice> devices) {
    final row = rows[id]!.$1;
    return _put(
      AccountProject(
        id: id,
        content: row.content,
        version: row.version,
        devices: devices,
      ),
    );
  }

  @override
  Future<AccountProject> saveDevice(
    String id,
    AccountProjectDevice device,
  ) async {
    _connect();
    return _devices(id, [
      for (final other in rows[id]!.$1.devices)
        if (other.id != device.id) other,
      device,
    ]);
  }

  @override
  Future<AccountProject> removeDevice(String id, String deviceId) async {
    _connect();
    return _devices(id, [
      for (final other in rows[id]!.$1.devices)
        if (other.id != deviceId) other,
    ]);
  }
}

final _scope = CloudProjectScope(
  origin: 'https://server.test',
  accountId: 'user_1',
);

AccountRemote _repo(String name) =>
    AccountRemote(provider: 'github', url: 'https://github.com/me/$name');
AccountRemote _gitee(String name) =>
    AccountRemote(provider: 'gitee', url: 'https://gitee.com/me/$name');

void main() {
  late _Server server;
  setUp(() => server = _Server());

  AccountProjectStore device([LocalMemoryBackend? backend]) {
    final store = AccountProjectStore(
      scope: _scope,
      backend: backend ?? LocalMemoryBackend(),
    );
    addTearDown(store.dispose);
    return store;
  }

  test('works offline and uploads later', () async {
    final backend = LocalMemoryBackend();
    final phone = device(backend);
    server.offline = true;
    final id = await phone.add(const AccountProjectContent(name: 'offline'));
    await expectLater(phone.sync(server), throwsA(isA<ApiException>()));
    expect(phone.project(id)?.content.name, 'offline');
    expect(phone.pendingCount, 1);

    // The edit also survives a restart of the app.
    final restarted = device(backend);
    await restarted.load();
    expect(restarted.deviceId, phone.deviceId);
    server.offline = false;
    await restarted.sync(server);
    expect(restarted.pendingCount, 0);
    expect(server.rows[id]?.$1.content.name, 'offline');
  });

  test('a change on one device reaches the other one', () async {
    final phone = device();
    final computer = device();
    final id = await phone.add(const AccountProjectContent(name: 'first'));
    await phone.sync(server);
    await computer.sync(server);
    expect(computer.projects.single.id, id);

    await computer.update(id, const AccountProjectContent(name: 'second'));
    await computer.sync(server);
    await phone.sync(server);
    expect(phone.project(id)?.content.name, 'second');

    await phone.remove(id);
    expect(phone.projects, isEmpty);
    await phone.sync(server);
    await computer.sync(server);
    expect(computer.projects, isEmpty);
    expect(server.rows[id]?.$1.deleted, isTrue);
  });

  test('edits of different fields on two devices are both kept', () async {
    final phone = device();
    final computer = device();
    final id = await phone.add(
      AccountProjectContent(name: 'app', primary: _repo('app')),
    );
    await phone.sync(server);
    await computer.sync(server);
    await phone.update(
      id,
      AccountProjectContent(
        name: 'app',
        primary: _repo('app'),
        mirrors: [_gitee('app')],
      ),
    );
    await computer.update(
      id,
      AccountProjectContent(name: 'renamed', primary: _repo('app')),
    );
    await phone.sync(server);
    await computer.sync(server);
    await phone.sync(server);
    for (final store in [phone, computer]) {
      expect(store.project(id)?.content.name, 'renamed');
      expect(store.project(id)?.content.mirrors, [_gitee('app')]);
      expect(store.pendingCount, 0);
    }
  });

  group('two different answers to one question', () {
    late AccountProjectStore phone;
    late AccountProjectStore computer;
    late String id;

    setUp(() async {
      phone = device();
      computer = device();
      id = await phone.add(const AccountProjectContent(name: 'app'));
      await phone.sync(server);
      await computer.sync(server);
      await phone.update(id, const AccountProjectContent(name: 'phone'));
      await phone.sync(server);
      await computer.update(id, const AccountProjectContent(name: 'computer'));
      await computer.sync(server);
    });

    test('wait for the user and overwrite nothing', () async {
      final entry = computer.project(id)!;
      expect(entry.conflicts, {AccountProjectField.name});
      expect(entry.content.name, 'phone');
      expect(entry.mine?.name, 'computer');
      expect(server.rows[id]?.$1.content.name, 'phone');
    });

    test('stay open while other fields change', () async {
      await phone.update(
        id,
        const AccountProjectContent(name: 'phone', defaultBranch: 'main'),
      );
      await phone.sync(server);
      await computer.sync(server);
      await computer.sync(server);
      final entry = computer.project(id)!;
      expect(entry.conflicts, {AccountProjectField.name});
      expect(entry.content.defaultBranch, 'main');
      expect(entry.mine?.name, 'computer');
      expect(entry.mine?.defaultBranch, 'main');
    });

    test('keep mine uploads this device', () async {
      await computer.resolve(id, keepMine: true);
      await computer.sync(server);
      expect(computer.project(id)?.conflicts, isEmpty);
      expect(server.rows[id]?.$1.content.name, 'computer');
    });

    test('keep theirs uploads nothing', () async {
      final writes = server.writes;
      await computer.resolve(id, keepMine: false);
      await computer.sync(server);
      expect(computer.pendingCount, 0);
      expect(server.writes, writes);
    });
  });

  test('the same repository added twice becomes one project', () async {
    final phone = device();
    final computer = device();
    final first = await phone.add(
      AccountProjectContent(name: 'app', primary: _repo('app')),
    );
    await phone.sync(server);
    // The computer never read the list, so it does not know about the entry.
    final second = await computer.add(
      AccountProjectContent(
        name: 'my app',
        primary: const AccountRemote(
          provider: 'github',
          url: 'git@github.com:me/app.git',
        ),
        mirrors: [_gitee('app')],
      ),
    );
    await computer.sync(server);
    expect(computer.project(second), isNull);
    final entry = computer.project(first)!;
    expect(entry.content.name, 'app');
    expect(entry.content.primary, _repo('app'));
    expect(entry.content.mirrors, [_gitee('app')]);
    expect(entry.conflicts, isEmpty);
    expect(computer.pendingCount, 0);
    expect(server.rows.values.where((row) => !row.$1.deleted), hasLength(1));
  });

  test('a lost answer does not create a second project', () async {
    final phone = device();
    final id = await phone.add(const AccountProjectContent(name: 'app'));
    server.loseNextAnswer = true;
    await expectLater(phone.sync(server), throwsA(isA<ApiException>()));
    await phone.update(id, const AccountProjectContent(name: 'app 2'));
    await phone.sync(server);
    expect(phone.project(id)?.conflicts, isEmpty);
    expect(server.rows[id]?.$1.content.name, 'app 2');
    expect(server.rows, hasLength(1));
  });

  test('an edit during an upload is uploaded next', () async {
    final phone = device();
    final id = await phone.add(const AccountProjectContent(name: 'one'));
    server.beforeSave = () {
      server.beforeSave = null;
      return phone.update(id, const AccountProjectContent(name: 'two'));
    };
    await phone.sync(server);
    expect(server.rows[id]?.$1.content.name, 'two');
    expect(phone.pendingCount, 0);

    final other = await phone.add(const AccountProjectContent(name: 'gone'));
    server.beforeSave = () {
      server.beforeSave = null;
      return phone.remove(other);
    };
    await phone.sync(server);
    expect(phone.project(other), isNull);
    expect(server.rows[other]?.$1.deleted, isTrue);
  });

  test('an edit wins over a removal on another device', () async {
    final phone = device();
    final computer = device();
    final id = await phone.add(const AccountProjectContent(name: 'app'));
    await phone.sync(server);
    await computer.sync(server);
    await phone.remove(id);
    await phone.sync(server);
    await computer.update(id, const AccountProjectContent(name: 'still used'));
    await computer.sync(server);
    await phone.sync(server);
    expect(phone.project(id)?.content.name, 'still used');

    await computer.remove(id);
    await phone.update(id, const AccountProjectContent(name: 'edited'));
    await phone.sync(server);
    await computer.sync(server);
    expect(computer.project(id)?.content.name, 'edited');
  });

  test('a refused project does not block the others', () async {
    final phone = device();
    final bad = await phone.add(const AccountProjectContent(name: 'bad'));
    final good = await phone.add(const AccountProjectContent(name: 'good'));
    server.refused = {'bad'};
    await phone.sync(server);
    expect(server.rows.keys, [good]);
    expect(phone.project(bad)?.pending, isTrue);
  });

  test('records this device without a new project version', () async {
    final phone = device();
    final computer = device();
    final id = await phone.add(const AccountProjectContent(name: 'app'));
    Future<void> report(AccountDeviceState? state) =>
        phone.sync(server, onThisDevice: {id: ?state}, deviceName: '我的手机');
    await report(AccountDeviceState.partial);
    await report(AccountDeviceState.complete);
    final writes = server.writes;
    await report(AccountDeviceState.complete);
    expect(server.writes, writes);
    await computer.sync(server);
    final seen = computer.project(id)!;
    expect(seen.server?.version, 1);
    expect(seen.devices.single.name, '我的手机');
    expect(seen.devices.single.state, AccountDeviceState.complete);
    await report(null);
    await computer.sync(server);
    expect(computer.project(id)?.devices, isEmpty);
  });

  test('a full read drops what the server no longer has', () async {
    final phone = device();
    final kept = await phone.add(const AccountProjectContent(name: 'kept'));
    final lost = await phone.add(const AccountProjectContent(name: 'lost'));
    await phone.sync(server);
    await phone.sync(server);
    // Like a server that went back to an older backup.
    server.rows.remove(lost);
    server.seq = 0;
    await phone.sync(server);
    expect(phone.projects.map((entry) => entry.id), [kept]);
  });

  test('a token in an address is never stored or uploaded', () async {
    final backend = LocalMemoryBackend();
    final phone = device(backend);
    const secret = 'ghp_secret';
    const content = AccountProjectContent(
      name: 'app',
      primary: AccountRemote(
        provider: 'github',
        url: 'https://me:$secret@github.com/me/app.git',
      ),
      mirrors: [
        AccountRemote(
          provider: 'git',
          url: 'ssh://git:$secret@git.test:2222/me/app',
        ),
        AccountRemote(provider: 'gitee', url: 'git@gitee.com:me/app.git'),
      ],
      forkOf: 'https://$secret@github.com/up/app?token=$secret',
    );
    final id = await phone.add(content);
    expect(backend.payload, isNot(contains(secret)));
    await phone.update(id, content);
    await phone.sync(server);
    expect(backend.payload, isNot(contains(secret)));
    final stored = server.rows[id]!.$1.content;
    expect(stored.primary?.url, 'https://github.com/me/app.git');
    expect(stored.mirrors.map((mirror) => mirror.url), [
      'ssh://git@git.test:2222/me/app',
      'git@gitee.com:me/app.git',
    ]);
    expect(stored.forkOf, 'https://github.com/up/app');
  });

  test('an unreadable file starts from the server again', () async {
    final backend = LocalMemoryBackend('{"version":1,"entries":[{}]}');
    final phone = device(backend);
    await phone.load();
    expect(phone.projects, isEmpty);
    await phone.add(const AccountProjectContent(name: 'app'));
    expect(jsonDecode(backend.payload!), isA<Map<String, Object?>>());
  });
}
