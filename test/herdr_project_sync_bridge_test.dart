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

    test(
      'resolves each cwd once: repeated notifications do not re-scan '
      'an excluded cwd',
      () async {
        // 被排除的路径（Temp）解析返回 null，永远进不了项目表。修复前它
        // 每次会话通知都会被重扫（约 25 次同步磁盘 IO）；修复后
        // _resolvedCwds 缓存含 null 的已解析结果，同一 cwd 只解析一次。
        final excluded = Directory(p.join(tempRoot.path, 'Temp', 'scratch'))
          ..createSync(recursive: true);
        final hub = makeHub();
        final bridge = HerdrProjectSyncBridge(
          hub: hub,
          store: store,
          settleDelay: const Duration(milliseconds: 20),
        )..start();

        final session = fakeSession(
          hostId: 'herdr',
          id: 'temp',
          cwd: excluded.path,
        );
        // 同一个被排除 cwd 反复通知：不登记，也不该反复扫盘。
        herdr.emitSessions([session]);
        await Future<void>.delayed(const Duration(milliseconds: 120));
        herdr.emitSessions([session]);
        await Future<void>.delayed(const Duration(milliseconds: 120));
        herdr.emitSessions([session]);
        await Future<void>.delayed(const Duration(milliseconds: 120));

        expect(store.projects, isEmpty);

        bridge.dispose();
        hub.dispose();
      },
    );

    test(
      'async resolution still registers a genuine project cwd only once',
      () async {
        // 走后台 isolate 异步解析的路径：真实项目目录仍能登记，且同一 cwd
        // 多次通知只解析/登记一次。
        final projectDir = makeProjectDir('async_proj');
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
        // 已解析过：再次通知不再重复登记。
        herdr.emitSessions([session]);
        await Future<void>.delayed(const Duration(milliseconds: 150));

        expect(store.projects, hasLength(1));
        expect(store.projects.single.name, 'async_proj');

        bridge.dispose();
        hub.dispose();
      },
    );

    test('a folder that becomes a project later is still added', () async {
      final folder = Directory(p.join(tempRoot.path, 'fresh', 'work'))
        ..createSync(recursive: true);
      final hub = makeHub();
      final bridge = HerdrProjectSyncBridge(
        hub: hub,
        store: store,
        settleDelay: const Duration(milliseconds: 20),
        unresolvedRetryDelay: const Duration(milliseconds: 100),
      )..start();
      herdr.emitSessions([
        fakeSession(
          hostId: 'herdr',
          id: 'fresh',
          cwd: folder.path,
          status: HarnessSessionStatus.working,
        ),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(store.projects, isEmpty);

      // agent 在空目录里建好了工程文件，下一次通知要认出来。
      File(p.join(folder.path, 'pubspec.yaml')).writeAsStringSync('name: a');
      herdr.emitSessions([
        fakeSession(
          hostId: 'herdr',
          id: 'fresh',
          cwd: folder.path,
          status: HarnessSessionStatus.done,
        ),
      ]);
      for (var i = 0; i < 100 && store.projects.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      expect(store.projects.single.name, 'work');
      bridge.dispose();
      hub.dispose();
    });
  });
}
