// HerdrProjectSyncBridge 的同步测试：Herdr / 本机新会话自动登记进总项目表、
// 不污染原目录 .qfli、已扫描项目反查外部 Agent 双向全通、防抖去重、dispose
// 完整取消订阅。
//
// 本地不跑测试（brief 规定），这些用例交给云端 CI。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/services/herdr_project_sync_bridge.dart';
import 'package:qfli_studio_core/services/project_agent_matcher.dart';
import 'package:qfli_studio_core/services/project_config.dart';
import 'package:qfli_studio_core/store/project_store.dart';

import 'support/fake_harness_host.dart';

void main() {
  group('HerdrProjectSyncBridge', () {
    late Directory tempRoot;
    late ProjectStore store;
    late FakeHarnessHost herdr;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('qfli_bridge_');
      store = ProjectStore(
        storageFile: File(p.join(tempRoot.path, 'projects.json')),
      );
      await store.load();
      herdr = FakeHarnessHost(
        id: 'herdr',
        label: 'Herdr',
        kind: HarnessHostKind.local,
      );
    });

    tearDown(() async {
      store.dispose();
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    });

    HarnessHub makeHub() =>
        HarnessHub(hosts: [herdr], desktop: true, ownsHosts: false);

    /// 造一个带工程标识与源文件的真实项目目录（源文件让 detectLanguage 能
    /// 识别出语言）。
    Directory makeProjectDir(String name) {
      final dir = Directory(p.join(tempRoot.path, name))..createSync();
      File(p.join(dir.path, 'go.mod')).writeAsStringSync('module $name');
      File(p.join(dir.path, 'main.go')).writeAsStringSync('package main');
      return dir;
    }

    test('registers a new Herdr session cwd into the project store', () async {
      final projectDir = makeProjectDir('alpha');
      final hub = makeHub();
      final bridge = HerdrProjectSyncBridge(
        hub: hub,
        store: store,
        settleDelay: const Duration(milliseconds: 20),
      );
      bridge.start();

      // Herdr 在该项目目录里出现一个带 cwd 的活跃会话。
      herdr.emitSessions([
        fakeSession(
          hostId: 'herdr',
          id: 's1',
          providerId: 'herdr',
          title: 'pane 1',
          status: HarnessSessionStatus.working,
          cwd: projectDir.path,
        ),
      ]);

      // 等防抖窗口结束 + 异步登记完成。
      await Future<void>.delayed(const Duration(milliseconds: 200));

      final registered = store.projects
          .where((pr) => p.equals(pr.path, projectDir.path))
          .toList();
      expect(registered, hasLength(1));
      expect(registered.single.name, 'alpha');
      expect(registered.single.language, 'Go');

      bridge.dispose();
      hub.dispose();
    });

    test('does not write .qfli/ into the discovered directory', () async {
      final projectDir = makeProjectDir('clean_repo');
      final hub = makeHub();
      final bridge = HerdrProjectSyncBridge(
        hub: hub,
        store: store,
        settleDelay: const Duration(milliseconds: 20),
      )..start();

      herdr.emitSessions([
        fakeSession(hostId: 'herdr', id: 's1', cwd: projectDir.path),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(store.projects, hasLength(1));
      // 外部目录不被写入 .qfli/（不污染干净 Git 仓库的 git status）。
      expect(
        Directory(p.join(projectDir.path, ProjectConfig.dirName)).existsSync(),
        isFalse,
      );
      expect(
        File(ProjectConfig.configPath(projectDir.path)).existsSync(),
        isFalse,
      );

      bridge.dispose();
      hub.dispose();
    });

    test(
      'is idempotent: re-emitting the same session registers only once',
      () async {
        final projectDir = makeProjectDir('dup_proj');
        final hub = makeHub();
        final bridge = HerdrProjectSyncBridge(
          hub: hub,
          store: store,
          settleDelay: const Duration(milliseconds: 20),
        )..start();

        final session = fakeSession(
          hostId: 'herdr',
          id: 's1',
          cwd: projectDir.path,
        );
        herdr.emitSessions([session]);
        await Future<void>.delayed(const Duration(milliseconds: 150));
        // 同一个 cwd 再次刷新（会话列表重发）。
        herdr.emitSessions([session]);
        await Future<void>.delayed(const Duration(milliseconds: 150));

        expect(store.projects, hasLength(1));

        bridge.dispose();
        hub.dispose();
      },
    );

    test('skips a root already present via scan / manual add', () async {
      final projectDir = makeProjectDir('scanned_proj');
      // 用户已手动添加过该项目。
      final existing = await store.addExisting(projectDir.path);
      expect(existing.error, isNull);
      expect(store.projects, hasLength(1));
      final existingId = existing.project!.id;
      final existingLastOpened = existing.project!.lastOpenedAt;

      final hub = makeHub();
      final bridge = HerdrProjectSyncBridge(
        hub: hub,
        store: store,
        settleDelay: const Duration(milliseconds: 20),
      )..start();

      herdr.emitSessions([
        fakeSession(hostId: 'herdr', id: 's1', cwd: projectDir.path),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 150));

      // 不重复添加，且保留既有 id 与 lastOpenedAt。
      expect(store.projects, hasLength(1));
      expect(store.projects.single.id, existingId);
      expect(store.projects.single.lastOpenedAt, existingLastOpened);

      bridge.dispose();
      hub.dispose();
    });

    test('ignores sessions without a cwd or under Temp', () async {
      final tempWorktree = Directory(p.join(tempRoot.path, 'Temp', 'scratch'))
        ..createSync(recursive: true);
      final hub = makeHub();
      final bridge = HerdrProjectSyncBridge(
        hub: hub,
        store: store,
        settleDelay: const Duration(milliseconds: 20),
      )..start();

      herdr.emitSessions([
        fakeSession(hostId: 'herdr', id: 'no_cwd'),
        fakeSession(hostId: 'herdr', id: 'temp', cwd: tempWorktree.path),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 150));

      expect(store.projects, isEmpty);

      bridge.dispose();
      hub.dispose();
    });

    test(
      'registers a worktree session against its main repository project',
      () async {
        // 主仓已登记；Herdr 在 Temp 下的 worktree 里开会话。
        final mainRepo = makeProjectDir('main_repo');
        Directory(
          p.join(mainRepo.path, '.git', 'worktrees', 'wt1'),
        ).createSync(recursive: true);
        final existing = await store.addExisting(mainRepo.path);
        expect(existing.error, isNull);

        final worktree = Directory(p.join(tempRoot.path, 'Temp', 'wt1'))
          ..createSync(recursive: true);
        File(p.join(worktree.path, '.git')).writeAsStringSync(
          'gitdir: ${p.join(mainRepo.path, '.git', 'worktrees', 'wt1')}',
        );

        final hub = makeHub();
        final bridge = HerdrProjectSyncBridge(
          hub: hub,
          store: store,
          settleDelay: const Duration(milliseconds: 20),
        )..start();

        herdr.emitSessions([
          fakeSession(hostId: 'herdr', id: 'wt', cwd: worktree.path),
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 150));

        // worktree 追溯回主仓根：主仓已登记，不新增项目；会话能反查到主项目。
        expect(store.projects, hasLength(1));
        final matched = ProjectAgentMatcher.matchProjectForSession(
          worktree.path,
          store.projects,
        );
        expect(matched?.id, existing.project!.id);

        bridge.dispose();
        hub.dispose();
      },
    );

    test(
      'bidirectional: scanned project finds the external agent session',
      () async {
        // 正向：扫描加入的项目 + Herdr 在其子目录开会话 -> matchProjectForSession。
        final projectDir = makeProjectDir('bidirectional');
        final addResult = await store.addExisting(projectDir.path);
        expect(addResult.error, isNull);

        final subDir = Directory(p.join(projectDir.path, 'lib', 'src'))
          ..createSync(recursive: true);
        final session = fakeSession(
          hostId: 'herdr',
          id: 'sub',
          cwd: subDir.path,
        );

        final project = ProjectAgentMatcher.matchProjectForSession(
          subDir.path,
          store.projects,
        );
        expect(project?.id, addResult.project!.id);

        // 反向：项目反查它的全部外部会话 -> sessionsForProject。
        final reverse = ProjectAgentMatcher.sessionsForProject(
          addResult.project!,
          [session],
        );
        expect(reverse.map((s) => s.id), ['sub']);
      },
    );

    test(
      'dispose cancels the subscription and stops further registration',
      () async {
        final first = makeProjectDir('first');
        final hub = makeHub();
        final bridge = HerdrProjectSyncBridge(
          hub: hub,
          store: store,
          settleDelay: const Duration(milliseconds: 20),
        )..start();

        herdr.emitSessions([
          fakeSession(hostId: 'herdr', id: 'a', cwd: first.path),
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(store.projects, hasLength(1));

        bridge.dispose();

        // dispose 后再来新会话：不再登记。
        final second = makeProjectDir('second');
        herdr.emitSessions([
          fakeSession(hostId: 'herdr', id: 'a', cwd: first.path),
          fakeSession(hostId: 'herdr', id: 'b', cwd: second.path),
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(store.projects, hasLength(1));

        hub.dispose();
      },
    );
  });
}
