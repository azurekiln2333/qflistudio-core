@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/agents_index.dart';
import 'package:qfli_studio_core/harness/hub/agents_snapshot.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/harness/ui/home_agents_tab.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/local_store_backend.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';

import '../support/fake_harness_host.dart';

void main() {
  /// 挂载并返回布局控制器与显式清理函数。
  ///
  /// 清理必须在测试体内显式调用：addTearDown 里调用 tester.pumpWidget /
  /// tester.runAsync 会在 FakeAsync 清理后死等（10 分钟超时）。
  Future<({LargeScreenController layout, Future<void> Function() unmount})>
  mount(
    WidgetTester tester, {
    required ProjectStore projects,
    required Directory root,
    void Function(AgentsIndexRow)? onOpen,
  }) async {
    final auth = AuthStore();
    final settings = SettingsStore();
    final layout = LargeScreenController();
    final hosts = [
      FakeHarnessHost(
        id: 'local',
        label: 'Local computer',
        kind: HarnessHostKind.local,
        initialSessions: [
          fakeSession(
            hostId: 'local',
            id: 'working',
            title: '在跑的会话',
            status: HarnessSessionStatus.working,
            cwd: '${root.path}/alpha',
          ),
          fakeSession(
            hostId: 'local',
            id: 'blocked',
            title: '等你的会话',
            status: HarnessSessionStatus.blocked,
            cwd: '${root.path}/beta',
          ),
          fakeSession(
            hostId: 'local',
            id: 'other',
            title: '别处的会话',
            cwd: '/elsewhere',
          ),
        ],
      ),
    ];
    final hub = HarnessHub(hosts: hosts, desktop: AppPaths.isDesktop);
    // addTearDown 只做同步 dispose，绝不调 tester 或异步 shutdown。
    addTearDown(() {
      layout.dispose();
      settings.dispose();
      projects.dispose();
      auth.dispose();
    });
    final key = GlobalKey<HomeAgentsTabState>();
    final tab = HomeAgentsTab(
      key: key,
      auth: auth,
      store: projects,
      settings: settings,
      harnessHub: hub,
      remoteHostOpener: () async => null,
      sessionRoot: root,
      snapshotStore: AgentsSnapshotStore(backend: LocalMemoryBackend()),
      onOpenSession: onOpen ?? (_) {},
      onOpenDetails: (_) {},
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 1200,
              child: LargeScreenScope(controller: layout, child: tab),
            ),
          ),
        ),
      ),
    );
    // 只在等待后台流事件时用短 runAsync 推进真实时钟，pump 留在外面。
    await tester.runAsync(() async {
      final watch = Stopwatch()..start();
      while ((key.currentState?.rows.length ?? 0) != 3 &&
          watch.elapsed < const Duration(seconds: 5)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pump();
    await tester.runAsync(() => key.currentState!.refresh());
    await tester.pump(const Duration(seconds: 2));
    Future<void> unmount() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(hub.shutdown);
    }

    return (layout: layout, unmount: unmount);
  }

  testWidgets('桌面宽屏是 Master-Detail：选中进右列，不叠盖 centerOverlay', (tester) async {
    final root = Directory.systemTemp.createTempSync('agents-md-');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    final projects = ProjectStore(
      storageFile: File('${root.path}/projects.json'),
    );
    Directory('${root.path}/alpha').createSync();
    Directory('${root.path}/beta').createSync();
    // 真实 IO 与 Isolate 必须包 runAsync，FakeAsync 下它们不推进。
    await tester.runAsync(() async {
      await projects.load();
      await projects.addExisting('${root.path}/alpha');
      await projects.addExisting('${root.path}/beta');
    });

    AgentsIndexRow? opened;
    final mounted = await mount(
      tester,
      projects: projects,
      root: root,
      onOpen: (row) => opened = row,
    );
    final layout = mounted.layout;

    // 左列与右列占位都在；按项目分组，「其他」组排最后。
    expect(find.byKey(const ValueKey('agents-detail-empty')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('agents-grouping-toggle')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('agents-workbench-herdr')), findsNothing);
    expect(find.byTooltip('Herdr 工作区'), findsNothing);
    expect(
      find.byKey(const ValueKey('agents-workbench-refresh')),
      findsOneWidget,
    );
    expect(find.text('alpha'), findsWidgets);
    expect(find.text('beta'), findsWidgets);
    expect(find.text('其他'), findsOneWidget);

    // 选中一行：进右列详情，不走 onOpenSession，也不叠盖 centerOverlay。
    await tester.tap(find.text('在跑的会话'));
    await tester.pump();
    expect(opened, isNull);
    expect(layout.centerOverlay, isNull);
    expect(find.byKey(const ValueKey('agents-detail-empty')), findsNothing);
    expect(
      find.byKey(const ValueKey('workbench-session-view')),
      findsOneWidget,
    );

    // 换选另一行：详情跟随，仍不叠盖。
    await tester.tap(find.text('等你的会话'));
    await tester.pump();
    expect(layout.centerOverlay, isNull);
    expect(
      find.byKey(const ValueKey('workbench-session-view')),
      findsOneWidget,
    );

    // 关闭右列回到占位。
    await tester.tap(find.byKey(const ValueKey('workbench-session-close')));
    await tester.pump();
    expect(find.byKey(const ValueKey('agents-detail-empty')), findsOneWidget);
    expect(layout.centerOverlay, isNull);
    expect(tester.takeException(), isNull);
    await mounted.unmount();
  });

  testWidgets('分组切换：按项目 / 按状态', (tester) async {
    final root = Directory.systemTemp.createTempSync('agents-md-');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    final projects = ProjectStore(
      storageFile: File('${root.path}/projects.json'),
    );
    Directory('${root.path}/alpha').createSync();
    // 真实 IO 与 Isolate 必须包 runAsync，FakeAsync 下它们不推进。
    await tester.runAsync(() async {
      await projects.load();
      await projects.addExisting('${root.path}/alpha');
    });

    final mounted = await mount(tester, projects: projects, root: root);

    // 默认按项目：项目名与其他组都在。
    expect(find.text('alpha'), findsWidgets);
    expect(find.text('其他'), findsOneWidget);

    // 切成按状态：状态组出现，项目组让位。
    await tester.tap(find.byKey(const ValueKey('agents-grouping-status')));
    await tester.pump();
    expect(find.text('运行中'), findsOneWidget);
    expect(find.text('待确认'), findsOneWidget);
    expect(find.text('空闲'), findsOneWidget);
    expect(find.text('其他'), findsNothing);

    // 切回按项目。
    await tester.tap(find.byKey(const ValueKey('agents-grouping-project')));
    await tester.pump();
    expect(find.text('其他'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await mounted.unmount();
  });

  testWidgets('活跃优先排序：组内工作中最前，其他组沉底', (tester) async {
    final root = Directory.systemTemp.createTempSync('agents-md-');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    final projects = ProjectStore(
      storageFile: File('${root.path}/projects.json'),
    );
    Directory('${root.path}/alpha').createSync();
    Directory('${root.path}/beta').createSync();
    // 真实 IO 与 Isolate 必须包 runAsync，FakeAsync 下它们不推进。
    await tester.runAsync(() async {
      await projects.load();
      await projects.addExisting('${root.path}/alpha');
      await projects.addExisting('${root.path}/beta');
    });

    final mounted = await mount(tester, projects: projects, root: root);

    final working = tester.getTopLeft(find.text('在跑的会话'));
    final blocked = tester.getTopLeft(find.text('等你的会话'));
    final other = tester.getTopLeft(find.text('别处的会话'));
    // alpha 组有工作中排最前；beta 组（等你）次之；「其他」组沉底。
    expect(working.dy, lessThan(blocked.dy));
    expect(blocked.dy, lessThan(other.dy));
    await mounted.unmount();
  });

  testWidgets('Master-Detail 使用 ListView.builder 且依赖未变时不重复分组', (tester) async {
    final root = Directory.systemTemp.createTempSync('agents-md-');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    final projects = ProjectStore(
      storageFile: File('${root.path}/projects.json'),
    );
    Directory('${root.path}/alpha').createSync();
    Directory('${root.path}/beta').createSync();
    await tester.runAsync(() async {
      await projects.load();
      await projects.addExisting('${root.path}/alpha');
      await projects.addExisting('${root.path}/beta');
    });

    final mounted = await mount(tester, projects: projects, root: root);
    final listView = tester.widget<ListView>(
      find.byKey(const ValueKey('agents-list')),
    );
    expect(
      listView.childrenDelegate,
      isA<SliverChildBuilderDelegate>(),
      reason: '桌面 Master-Detail 列表必须使用 ListView.builder 按需构建',
    );

    final state = tester.state<HomeAgentsTabState>(find.byType(HomeAgentsTab));
    final initialComputes = state.masterGroupingComputeCount;
    expect(initialComputes, greaterThan(0));

    // 仅切换选中行（_detailRow 变化）：依赖未变，不应重复计算分组。
    await tester.tap(find.text('在跑的会话'));
    await tester.pump();
    await tester.tap(find.text('等你的会话'));
    await tester.pump();
    expect(
      state.masterGroupingComputeCount,
      initialComputes,
      reason: '选中态变化不应触发重复过滤与分组计算',
    );

    // 切换分组模式：应触发一次重算。
    await tester.tap(find.byKey(const ValueKey('agents-grouping-status')));
    await tester.pump();
    expect(state.masterGroupingComputeCount, initialComputes + 1);

    // 修改搜索词：应触发一次重算。
    await tester.enterText(
      find.byKey(const ValueKey('agents-workbench-search')),
      '在跑',
    );
    await tester.pump();
    expect(state.masterGroupingComputeCount, initialComputes + 2);

    await mounted.unmount();
  });
}
