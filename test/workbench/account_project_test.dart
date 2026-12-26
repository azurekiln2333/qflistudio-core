import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/workbench/account_project.dart';

AccountRemote _remote(String provider, String name) =>
    AccountRemote(provider: provider, url: 'https://$provider.test/me/$name');

void main() {
  test('an ID has the shape that the server accepts', () {
    final id = AccountProject.newId();
    expect(id, matches(AccountProject.idPattern));
    expect(AccountProject.newId(), isNot(id));
  });

  test('a project survives a round trip', () {
    final project = AccountProject(
      id: AccountProject.newId(),
      content: AccountProjectContent(
        name: '项目',
        primary: const AccountRemote(
          provider: 'github',
          url: 'https://github.com/me/app',
          repoId: '7',
        ),
        mirrors: [_remote('gitee', 'app')],
        defaultBranch: 'main',
        forkOf: 'https://github.com/upstream/app',
        cloudProjectId: 'proj_${'0' * 32}',
      ),
      version: 3,
      devices: const [
        AccountProjectDevice(
          id: 'device-1',
          name: 'Phone',
          state: AccountDeviceState.partial,
        ),
      ],
    );
    final copy = AccountProject.fromJson(project.toJson());
    expect(copy.content, project.content);
    expect(copy.version, 3);
    expect(copy.devices.single.name, 'Phone');
    for (final bad in <Object?>[
      null,
      7,
      const <String, Object?>{},
      const <String, Object?>{'id': 'x'},
    ]) {
      expect(() => AccountProject.fromJson(bad), throwsFormatException);
    }
  });

  group('mergeAccountProject', () {
    final base = AccountProjectContent(
      name: 'app',
      primary: _remote('github', 'app'),
      mirrors: [_remote('gitee', 'app')],
    );

    test('combines different fields and different platforms', () {
      final merged = mergeAccountProject(
        base: base,
        mine: AccountProjectContent(
          name: 'renamed here',
          primary: base.primary,
          mirrors: [...base.mirrors, _remote('cnb', 'app')],
        ),
        theirs: AccountProjectContent(
          name: 'app',
          primary: base.primary,
          mirrors: [...base.mirrors, _remote('gitlab', 'app')],
          defaultBranch: 'main',
        ),
      );
      expect(merged.conflicts, isEmpty);
      expect(merged.content.name, 'renamed here');
      expect(merged.content.defaultBranch, 'main');
      expect(merged.content.mirrors.map((mirror) => mirror.provider).toSet(), {
        'gitee',
        'gitlab',
        'cnb',
      });
    });

    test('a removal on one side stands', () {
      final merged = mergeAccountProject(
        base: base,
        mine: AccountProjectContent(name: 'app', primary: base.primary),
        theirs: base,
      );
      expect(merged.content.mirrors, isEmpty);
      expect(merged.conflicts, isEmpty);
    });

    test('asks when both sides changed the same address', () {
      final merged = mergeAccountProject(
        base: base,
        mine: AccountProjectContent(
          name: 'app',
          primary: base.primary,
          mirrors: [_remote('gitee', 'mine')],
        ),
        theirs: AccountProjectContent(
          name: 'app',
          primary: base.primary,
          mirrors: [_remote('gitee', 'theirs')],
        ),
      );
      expect(merged.conflicts, {AccountProjectField.mirrors});
      expect(merged.content.mirrors.single.url, endsWith('/theirs'));
    });

    test('the same change on both sides is no conflict', () {
      final changed = AccountProjectContent(
        name: 'same',
        primary: base.primary,
        mirrors: base.mirrors,
      );
      final merged = mergeAccountProject(
        base: base,
        mine: changed,
        theirs: changed,
      );
      expect(merged.content, changed);
      expect(merged.conflicts, isEmpty);
    });
  });
}
