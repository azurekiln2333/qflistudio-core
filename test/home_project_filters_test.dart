// 首页筛选条（lib/widgets/home_project_filters.dart）的契约测试。对照
// screens.md §1 第 3 项：只展示有真实数据源的筛选条件，未知或无数据源的
// 条件不渲染，不发起新网络请求，不构造假数据。
//
// 测试不碰网络与磁盘：LocalCopyInspector 用注入的假实现（同步返回预置
// LocalCopyStatus），AccountProjectStore 用 LocalMemoryBackend 落内存，GitHub
// 数据源用一个只读 repositories 列表的最小假 controller。断言：
// - 有真实依据的条件（没推送 / 没下载 / 没备份 / 复刻来的 / 账号）出现且
//   数字正确；
// - 没有数据源（github / accountStore 为 null，或关联不上）时对应条件不出现；
// - 点 chips 真过滤 builder 收到的清单，再点一次恢复；
// - revision 与账号 sessionGeneration 前进时丢弃旧状态缓存重读。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/host/remote_identity.dart';
import 'package:qfli_studio_core/models/cloud_project.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/services/local_store_backend.dart';
import 'package:qfli_studio_core/widgets/home_project_filters.dart';
import 'package:qfli_studio_core/workbench/account_project.dart';
import 'package:qfli_studio_core/workbench/account_project_store.dart';
import 'package:qfli_studio_core/workbench/local_copy.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Project local(String id, String name) => Project(
    id: id,
    name: name,
    path: '/x/$name',
    createdAt: DateTime(2026),
    lastOpenedAt: DateTime(2026),
  );

  /// 同步返回预置状态的假 inspector。key 是项目 id。
  LocalCopyInspector fakeInspector(Map<String, LocalCopyStatus> statuses) =>
      _FakeInspector(statuses);

  /// 建一个内存账号项目库，并按顺序登记 content。返回库，调用方负责 dispose。
  Future<AccountProjectStore> memoryStore(
    List<AccountProjectContent> contents,
  ) async {
    final store = AccountProjectStore(
      scope: CloudProjectScope(origin: 'https://x.test', accountId: 'u1'),
      backend: LocalMemoryBackend(),
    );
    for (final content in contents) {
      await store.add(content);
    }
    return store;
  }

  Future<List<Project>> pump(
    WidgetTester tester, {
    required List<Project> projects,
    int revision = 0,
    LocalCopyInspector? inspector,
    AccountProjectStore? accountStore,
  }) async {
    final delivered = <Project>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeProjectFilters(
            projects: projects,
            revision: revision,
            inspector: inspector,
            accountStore: accountStore,
            builder: (context, filtered) {
              delivered
                ..clear()
                ..addAll(filtered);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    // 让后台 inspect 的 then 落到 setState。
    await tester.pump();
    await tester.pump();
    return delivered;
  }

  group('筛选条件可见性', () {
    testWidgets('有没推送的项目才显示「没推送」并计数', (tester) async {
      final projects = [local('a', 'Alpha'), local('b', 'Beta')];
      final inspector = fakeInspector({
        'a': const LocalCopyStatus(
          phase: LocalCopyPhase.complete,
          isRepository: true,
          unpushed: 3,
        ),
        'b': const LocalCopyStatus(
          phase: LocalCopyPhase.complete,
          isRepository: true,
          unpushed: 0,
        ),
      });
      await pump(tester, projects: projects, inspector: inspector);
      expect(find.text('没推送 1'), findsOneWidget);
    });

    testWidgets('全是 0 时不显示「没推送」', (tester) async {
      final projects = [local('a', 'Alpha')];
      final inspector = fakeInspector({
        'a': const LocalCopyStatus(
          phase: LocalCopyPhase.complete,
          isRepository: true,
          unpushed: 0,
        ),
      });
      await pump(tester, projects: projects, inspector: inspector);
      expect(find.textContaining('没推送'), findsNothing);
    });

    testWidgets('本地目录不存在算「没下载」', (tester) async {
      final projects = [local('a', 'Alpha'), local('b', 'Beta')];
      final inspector = fakeInspector({
        'a': LocalCopyStatus.notDownloaded,
        'b': const LocalCopyStatus(phase: LocalCopyPhase.complete),
      });
      await pump(tester, projects: projects, inspector: inspector);
      expect(find.text('没下载 1'), findsOneWidget);
    });

    testWidgets('没有 accountStore 时不显示「没备份 / 复刻来的」', (tester) async {
      final projects = [local('a', 'Alpha')];
      final inspector = fakeInspector({
        'a': const LocalCopyStatus(phase: LocalCopyPhase.complete),
      });
      await pump(tester, projects: projects, inspector: inspector);
      expect(find.textContaining('没备份'), findsNothing);
      expect(find.textContaining('复刻来的'), findsNothing);
    });

    testWidgets('没备份：账号项 mirrors 为空才命中，有 mirror 不命中', (tester) async {
      final projects = [local('a', 'Alpha'), local('b', 'Beta')];
      // origin 让两个本地项目关联到各自账号项（按 primary 的远端身份等值连接）。
      final inspector = fakeInspector({
        'a': LocalCopyStatus(
          phase: LocalCopyPhase.complete,
          isRepository: true,
          origin: RemoteIdentity.parse('https://github.com/me/alpha.git'),
        ),
        'b': LocalCopyStatus(
          phase: LocalCopyPhase.complete,
          isRepository: true,
          origin: RemoteIdentity.parse('https://github.com/me/beta.git'),
        ),
      });
      // Alpha：无 mirror（没备份）。Beta：有一个 mirror（已备份）。
      final store = await memoryStore([
        const AccountProjectContent(
          name: 'Alpha',
          primary: AccountRemote(
            provider: 'github',
            url: 'https://github.com/me/alpha.git',
          ),
        ),
        const AccountProjectContent(
          name: 'Beta',
          primary: AccountRemote(
            provider: 'github',
            url: 'https://github.com/me/beta.git',
          ),
          mirrors: [
            AccountRemote(
              provider: 'gitee',
              url: 'https://gitee.com/me/beta.git',
            ),
          ],
        ),
      ]);
      addTearDown(store.dispose);
      await pump(
        tester,
        projects: projects,
        inspector: inspector,
        accountStore: store,
      );
      expect(find.text('没备份 1'), findsOneWidget);
    });

    testWidgets('复刻来的：账号项 forkOf 非空才命中', (tester) async {
      final projects = [local('a', 'Alpha')];
      final inspector = fakeInspector({
        'a': LocalCopyStatus(
          phase: LocalCopyPhase.complete,
          isRepository: true,
          origin: RemoteIdentity.parse('https://github.com/me/alpha.git'),
        ),
      });
      final store = await memoryStore([
        const AccountProjectContent(
          name: 'Alpha',
          primary: AccountRemote(
            provider: 'github',
            url: 'https://github.com/me/alpha.git',
          ),
          forkOf: 'https://github.com/upstream/alpha',
        ),
      ]);
      addTearDown(store.dispose);
      await pump(
        tester,
        projects: projects,
        inspector: inspector,
        accountStore: store,
      );
      expect(find.text('复刻来的 1'), findsOneWidget);
    });

    testWidgets('本地项目关联不上账号项时，没备份与复刻都不显示（未知不算）', (tester) async {
      // 项目 origin 指向一个账号库没有的远端：catalog 关联不上。
      final projects = [local('a', 'Alpha')];
      final inspector = fakeInspector({
        'a': LocalCopyStatus(
          phase: LocalCopyPhase.complete,
          isRepository: true,
          origin: RemoteIdentity.parse('https://github.com/me/other.git'),
        ),
      });
      final store = await memoryStore([
        const AccountProjectContent(
          name: 'Alpha',
          primary: AccountRemote(
            provider: 'github',
            url: 'https://github.com/me/alpha.git',
          ),
        ),
      ]);
      addTearDown(store.dispose);
      await pump(
        tester,
        projects: projects,
        inspector: inspector,
        accountStore: store,
      );
      // 关联不上 = 未知，既不能算「没备份」也不能算「复刻」。
      expect(find.textContaining('没备份'), findsNothing);
      expect(find.textContaining('复刻来的'), findsNothing);
    });
  });

  testWidgets('状态读取失败后同一批只读一次，刷新后可重试', (tester) async {
    final projects = [local('a', 'Alpha')];
    final inspector = _UnavailableInspector();
    for (final revision in [0, 0, 1]) {
      final delivered = await pump(
        tester,
        projects: projects,
        inspector: inspector,
        revision: revision,
      );
      expect(delivered, projects);
      expect(find.byType(FilterChip), findsNothing);
      expect(inspector.calls, revision + 1);
    }
  });

  group('选中过滤与恢复', () {
    testWidgets('点「没推送」过滤到命中项目，再点恢复全集', (tester) async {
      final projects = [local('a', 'Alpha'), local('b', 'Beta')];
      final inspector = fakeInspector({
        'a': const LocalCopyStatus(
          phase: LocalCopyPhase.complete,
          isRepository: true,
          unpushed: 2,
        ),
        'b': const LocalCopyStatus(phase: LocalCopyPhase.complete),
      });
      final delivered = await pump(
        tester,
        projects: projects,
        inspector: inspector,
      );
      expect(delivered, hasLength(2));

      await tester.tap(find.text('没推送 1'));
      await tester.pump();
      expect(delivered, hasLength(1));
      expect(delivered.single.name, 'Alpha');

      await tester.tap(find.text('没推送 1'));
      await tester.pump();
      expect(delivered, hasLength(2));
    });

    testWidgets('选中项在新 revision 下不再成立时被清掉，恢复全集', (tester) async {
      final projects = [local('a', 'Alpha')];
      // 第一版有 unpushed，第二版推完变 0。
      final statuses = {
        'a': const LocalCopyStatus(
          phase: LocalCopyPhase.complete,
          isRepository: true,
          unpushed: 1,
        ),
      };
      final inspector = _FakeInspector(statuses);
      var delivered = await pump(
        tester,
        projects: projects,
        revision: 0,
        inspector: inspector,
      );
      await tester.tap(find.text('没推送 1'));
      await tester.pump();
      expect(delivered, hasLength(1));

      // 前进 revision 并改成已推送：选中项失效，恢复全集，chips 消失。
      statuses['a'] = const LocalCopyStatus(
        phase: LocalCopyPhase.complete,
        isRepository: true,
        unpushed: 0,
      );
      delivered = await pump(
        tester,
        projects: projects,
        revision: 1,
        inspector: inspector,
      );
      expect(find.textContaining('没推送'), findsNothing);
      expect(delivered, hasLength(1));
    });
  });
}

class _FakeInspector implements LocalCopyInspector {
  _FakeInspector(this.statuses);

  final Map<String, LocalCopyStatus> statuses;

  @override
  Future<LocalCopyStatus> inspect(Project project) async =>
      statuses[project.id] ?? LocalCopyStatus.notDownloaded;

  @override
  Future<Map<String, LocalCopyStatus>> inspectAll(
    Iterable<Project> projects, {
    int concurrency = 2,
    bool Function()? isCancelled,
  }) async => {
    for (final project in projects)
      project.id: statuses[project.id] ?? LocalCopyStatus.notDownloaded,
  };

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnavailableInspector extends _FakeInspector {
  _UnavailableInspector() : super(const {});
  int calls = 0;

  @override
  Future<Map<String, LocalCopyStatus>> inspectAll(
    Iterable<Project> projects, {
    int concurrency = 2,
    bool Function()? isCancelled,
  }) async {
    calls++;
    throw StateError('unavailable');
  }
}
