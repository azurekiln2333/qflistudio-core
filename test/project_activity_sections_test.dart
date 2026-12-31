// 首页「等你 / 在跑」两段。规格：qflistudio-next 任务 12-26-workbench-ui
// screens.md 第 1 节（2026-12-26 用户已定）：
// - 「等你」每件一张卡，卡上给「去处理」「详情」两个真实选择；
// - 「在跑」一行一个，副标题是主机、目录与用时，状态字复用 hub_status；
// - 全部安静时两段都不显示；
// - 点卡 / 点行回调带会话信息，用来回到对应会话；
// - 只画当前已有数据，不引入后台轮询、不写假数据、不做虚假构建。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/widgets/project_activity_sections.dart';
import 'package:qfli_studio_core/widgets/running_row.dart';
import 'package:qfli_studio_core/widgets/waiting_card.dart';

import 'support/fake_harness_host.dart';

void main() {
  HarnessSessionInfo session({
    required String id,
    required String hostId,
    required HarnessSessionStatus status,
    String providerId = 'claude',
    String title = '会话',
    String? cwd,
    DateTime? updatedAt,
  }) {
    return HarnessSessionInfo(
      id: id,
      hostId: hostId,
      providerId: providerId,
      title: title,
      status: status,
      cwd: cwd,
      updatedAt: updatedAt,
      capabilities: const {HarnessCapability.transcript},
    );
  }

  Project project({required String path, String name = '项目'}) {
    return Project.create(name: name, path: path);
  }

  Future<HarnessHub> pumpSections(
    WidgetTester tester, {
    required List<HarnessHost> hosts,
    List<Project> projects = const [],
    void Function(HarnessSessionInfo session)? onOpenSession,
    void Function(HarnessSessionInfo session)? onOpenDetails,
  }) async {
    final hub = HarnessHub(hosts: hosts, desktop: true, ownsHosts: false);
    addTearDown(hub.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: ProjectActivitySections(
            hub: hub,
            projects: projects,
            onOpenSession: onOpenSession,
            onOpenDetails: onOpenDetails,
          ),
        ),
      ),
    );
    await tester.pump();
    return hub;
  }

  group('全部安静', () {
    testWidgets('没有任何主机与会话时两段都不显示', (tester) async {
      await pumpSections(tester, hosts: const []);
      expect(find.byKey(const ValueKey('activity-waiting')), findsNothing);
      expect(find.byKey(const ValueKey('activity-running')), findsNothing);
      expect(find.byType(ProjectActivitySections), findsOneWidget);
      expect(find.byType(WaitingCard), findsNothing);
      expect(find.byType(RunningRow), findsNothing);
    });

    testWidgets('只有空闲会话时两段都不显示', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(id: 's1', hostId: 'local', status: HarnessSessionStatus.idle),
        ],
      );
      await pumpSections(tester, hosts: [host]);
      expect(find.byKey(const ValueKey('activity-waiting')), findsNothing);
      expect(find.byKey(const ValueKey('activity-running')), findsNothing);
    });

    testWidgets('done 与 exited 不进两段', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(id: 's1', hostId: 'local', status: HarnessSessionStatus.done),
          session(
            id: 's2',
            hostId: 'local',
            status: HarnessSessionStatus.exited,
          ),
        ],
      );
      await pumpSections(tester, hosts: [host]);
      expect(find.byKey(const ValueKey('activity-waiting')), findsNothing);
      expect(find.byKey(const ValueKey('activity-running')), findsNothing);
    });
  });

  group('等你', () {
    testWidgets('blocked 会话渲染为一张 WaitingCard（kind: options）', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(
            id: 's1',
            hostId: 'local',
            status: HarnessSessionStatus.blocked,
            title: '改登录页',
          ),
        ],
      );
      await pumpSections(
        tester,
        hosts: [host],
        onOpenSession: (_) {},
        onOpenDetails: (_) {},
      );
      expect(find.byKey(const ValueKey('activity-waiting-s1')), findsOneWidget);
      final card = tester.widget<WaitingCard>(
        find.descendant(
          of: find.byKey(const ValueKey('activity-waiting-s1')),
          matching: find.byType(WaitingCard),
        ),
      );
      expect(card.kind, WaitingCardContentKind.options);
      expect(card.title, '改登录页');
      // 两个真实选择：去处理、详情。
      expect(card.options.map((o) => o.label), ['去处理', '详情']);
    });

    testWidgets('点「去处理」回调带会话信息，点「详情」回调带会话信息', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(
            id: 's1',
            hostId: 'local',
            status: HarnessSessionStatus.blocked,
            title: '改登录页',
          ),
        ],
      );
      HarnessSessionInfo? opened;
      HarnessSessionInfo? detailed;
      await pumpSections(
        tester,
        hosts: [host],
        onOpenSession: (info) => opened = info,
        onOpenDetails: (info) => detailed = info,
      );
      await tester.tap(find.text('去处理'));
      expect(opened?.id, 's1');
      expect(opened?.hostId, 'local');
      await tester.tap(find.text('详情'));
      expect(detailed?.id, 's1');
    });

    testWidgets('没给回调时不提供对应选项', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(
            id: 's1',
            hostId: 'local',
            status: HarnessSessionStatus.blocked,
          ),
        ],
      );
      await pumpSections(tester, hosts: [host]);
      expect(find.text('去处理'), findsNothing);
      expect(find.text('详情'), findsNothing);
    });

    testWidgets('多张等你卡按更新时间倒序', (tester) async {
      final now = DateTime.now();
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(
            id: 'old',
            hostId: 'local',
            status: HarnessSessionStatus.blocked,
            title: '旧的',
            updatedAt: now.subtract(const Duration(hours: 2)),
          ),
          session(
            id: 'new',
            hostId: 'local',
            status: HarnessSessionStatus.blocked,
            title: '新的',
            updatedAt: now.subtract(const Duration(minutes: 1)),
          ),
        ],
      );
      await pumpSections(tester, hosts: [host]);
      final oldY = tester
          .getTopLeft(find.byKey(const ValueKey('activity-waiting-old')))
          .dy;
      final newY = tester
          .getTopLeft(find.byKey(const ValueKey('activity-waiting-new')))
          .dy;
      expect(newY, lessThan(oldY));
    });

    testWidgets('等你卡带项目名：cwd 命中项目路径', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(
            id: 's1',
            hostId: 'local',
            status: HarnessSessionStatus.blocked,
            title: '改登录页',
            cwd: p.join('C:', 'work', 'shop-app'),
          ),
        ],
      );
      await pumpSections(
        tester,
        hosts: [host],
        projects: [
          project(path: p.join('C:', 'work', 'shop-app'), name: '记账小本'),
        ],
      );
      final card = tester.widget<WaitingCard>(find.byType(WaitingCard));
      expect(card.body, '记账小本');
    });

    testWidgets('没命中项目时画目录名，不编项目名', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(
            id: 's1',
            hostId: 'local',
            status: HarnessSessionStatus.blocked,
            title: '改登录页',
            cwd: p.join('C:', 'work', 'other'),
          ),
        ],
      );
      await pumpSections(
        tester,
        hosts: [host],
        projects: [
          project(path: p.join('C:', 'work', 'shop-app'), name: '记账小本'),
        ],
      );
      final card = tester.widget<WaitingCard>(find.byType(WaitingCard));
      expect(card.body, 'other');
    });

    testWidgets('没有目录时不画副标题，不编占位名', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(
            id: 's1',
            hostId: 'local',
            status: HarnessSessionStatus.blocked,
            title: '改登录页',
          ),
        ],
      );
      await pumpSections(tester, hosts: [host]);
      final card = tester.widget<WaitingCard>(find.byType(WaitingCard));
      expect(card.body, isNull);
    });
  });

  group('在跑', () {
    testWidgets('working 会话渲染为一行 RunningRow：项目名、在做的事、用时、在哪台', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '这台电脑',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(
            id: 's1',
            hostId: 'local',
            status: HarnessSessionStatus.working,
            title: '改登录页',
            cwd: '/home/me/qflistudio-core',
            updatedAt: DateTime.now().subtract(const Duration(minutes: 3)),
          ),
        ],
      );
      await pumpSections(tester, hosts: [host]);
      expect(find.byKey(const ValueKey('running-row-s1')), findsOneWidget);
      final row = tester.widget<RunningRow>(find.byType(RunningRow));
      expect(row.title, '改登录页');
      expect(row.status, HarnessSessionStatus.working);
      expect(row.hostLabel, '这台电脑');
      expect(row.directoryLabel, 'qflistudio-core');
      final subtitle = tester.widget<Text>(
        find.byKey(const ValueKey('running-row-subtitle-s1')),
      );
      // 没命中项目时名字用目录名，第二行是在做的事，后面跟用时。
      expect(row.projectLabel, 'qflistudio-core');
      expect(find.text('qflistudio-core'), findsOneWidget);
      expect(subtitle.data, '改登录页');
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('running-row-elapsed-s1')))
            .data,
        startsWith('3:0'),
      );
      // 在哪台机器：行尾的图标，说明是主机名。
      expect(find.byKey(const ValueKey('running-row-host-s1')), findsOneWidget);
      expect(find.byTooltip('这台电脑'), findsOneWidget);
    });

    testWidgets('没目录时不画目录段，不编造内容', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(
            id: 's1',
            hostId: 'local',
            status: HarnessSessionStatus.working,
            title: '改登录页',
          ),
        ],
      );
      await pumpSections(tester, hosts: [host]);
      final row = tester.widget<RunningRow>(find.byType(RunningRow));
      expect(row.directoryLabel, isNull);
      final subtitle = tester.widget<Text>(
        find.byKey(const ValueKey('running-row-subtitle-s1')),
      );
      expect(subtitle.data, isNot(contains('改登录页')));
    });

    testWidgets('标题为空时给占位名，不编造标题', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(
            id: 's1',
            hostId: 'local',
            status: HarnessSessionStatus.working,
            title: '  ',
            cwd: '/home/me/qflistudio-core',
          ),
        ],
      );
      await pumpSections(tester, hosts: [host]);
      final row = tester.widget<RunningRow>(find.byType(RunningRow));
      expect(row.title, '(未命名会话)');
      expect(find.text('(未命名会话)'), findsOneWidget);
      expect(find.text('qflistudio-core'), findsOneWidget);
    });

    testWidgets('点行回调带会话信息，用来回到对应会话', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(
            id: 's1',
            hostId: 'local',
            status: HarnessSessionStatus.working,
            title: '改登录页',
          ),
        ],
      );
      HarnessSessionInfo? opened;
      await pumpSections(
        tester,
        hosts: [host],
        onOpenSession: (info) => opened = info,
      );
      await tester.tap(find.byKey(const ValueKey('running-row-s1')));
      expect(opened?.id, 's1');
      expect(opened?.hostId, 'local');
    });

    testWidgets('行没给回调时不可点', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(
            id: 's1',
            hostId: 'local',
            status: HarnessSessionStatus.working,
          ),
        ],
      );
      await pumpSections(tester, hosts: [host]);
      final row = tester.widget<RunningRow>(find.byType(RunningRow));
      expect(row.onTap, isNull);
    });
  });

  group('其他', () {
    HarnessSessionInfo at(String id, HarnessSessionStatus status, String name) =>
        session(
          id: id,
          hostId: 'local',
          status: status,
          title: '改登录页',
          cwd: p.join('C:', 'work', name),
        );

    test('已经在「等你」「在跑」里的项目不再算进「其他」', () {
      final projects = [
        for (final name in ['shop-app', 'blog', 'notes'])
          project(path: p.join('C:', 'work', name), name: name),
      ];
      final split = splitProjectActivity({
        'local': [
          at('s1', HarnessSessionStatus.blocked, 'shop-app'),
          at('s2', HarnessSessionStatus.working, 'blog'),
          at('s3', HarnessSessionStatus.done, 'notes'),
        ],
      });
      final active = activeProjectIds(split, projects);
      expect(
        [
          for (final item in projects)
            if (!active.contains(item.id)) item.name,
        ],
        ['notes'],
      );
    });
  });

  group('多台主机', () {
    testWidgets('各自归到「等你」或「在跑」，不重复', (tester) async {
      final local = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(
            id: 's1',
            hostId: 'local',
            status: HarnessSessionStatus.working,
            title: '本机活',
          ),
        ],
      );
      final remote = FakeHarnessHost(
        id: 'remote',
        label: '工作室电脑',
        kind: HarnessHostKind.remote,
        initialSessions: [
          session(
            id: 's2',
            hostId: 'remote',
            status: HarnessSessionStatus.blocked,
            title: '远程等你',
          ),
          session(
            id: 's3',
            hostId: 'remote',
            status: HarnessSessionStatus.working,
            title: '远程活',
          ),
        ],
      );
      final hub = await pumpSections(tester, hosts: [local, remote]);
      hub.ensureListening(remote.id);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('activity-waiting-s2')), findsOneWidget);
      expect(find.byKey(const ValueKey('running-row-s1')), findsOneWidget);
      expect(find.byKey(const ValueKey('running-row-s3')), findsOneWidget);
    });
  });

  group('跟随 hub 刷新', () {
    testWidgets('主机后来报出 blocked 会话，等你段立刻出现', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
      );
      await pumpSections(tester, hosts: [host]);
      expect(find.byKey(const ValueKey('activity-waiting')), findsNothing);
      host.emitSessions([
        session(
          id: 's1',
          hostId: 'local',
          status: HarnessSessionStatus.blocked,
          title: '新等你',
        ),
      ]);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('activity-waiting-s1')), findsOneWidget);
    });

    testWidgets('会话从在跑变安静，在跑段消失', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(
            id: 's1',
            hostId: 'local',
            status: HarnessSessionStatus.working,
            title: '活',
          ),
        ],
      );
      await pumpSections(tester, hosts: [host]);
      expect(find.byKey(const ValueKey('running-row-s1')), findsOneWidget);
      host.emitSessions([
        session(id: 's1', hostId: 'local', status: HarnessSessionStatus.done),
      ]);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('activity-running')), findsNothing);
    });

    testWidgets('不在列表的主机不订阅、也不画', (tester) async {
      final local = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(
            id: 's1',
            hostId: 'local',
            status: HarnessSessionStatus.working,
          ),
        ],
      );
      final remote = FakeHarnessHost(
        id: 'remote',
        label: '工作室电脑',
        kind: HarnessHostKind.remote,
        initialSessions: [
          session(
            id: 's2',
            hostId: 'remote',
            status: HarnessSessionStatus.blocked,
          ),
        ],
      );
      final hub = await pumpSections(tester, hosts: [local, remote]);
      // 构造时 hub 只订阅当前主机；本组件不主动订阅其余主机。
      expect(hub.isListening('remote'), isFalse);
      expect(find.byKey(const ValueKey('activity-waiting-s2')), findsNothing);
      expect(find.byKey(const ValueKey('running-row-s1')), findsOneWidget);
    });
  });

  group('用词', () {
    testWidgets('等你段写「等你」不写「待处理」', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(
            id: 's1',
            hostId: 'local',
            status: HarnessSessionStatus.blocked,
          ),
        ],
      );
      await pumpSections(tester, hosts: [host]);
      expect(find.text('等你'), findsOneWidget);
      expect(find.text('待处理'), findsNothing);
    });

    testWidgets('在跑段写「在跑」不写「处理中」', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(
            id: 's1',
            hostId: 'local',
            status: HarnessSessionStatus.working,
          ),
        ],
      );
      await pumpSections(tester, hosts: [host]);
      expect(find.text('在跑'), findsOneWidget);
      expect(find.text('处理中'), findsNothing);
    });
  });

  group('可访问与窄屏', () {
    testWidgets('200% 文本缩放 + 360 宽下两段不溢出', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(
            id: 's1',
            hostId: 'local',
            status: HarnessSessionStatus.working,
            title: '一个非常非常长的在跑任务标题需要被省略处理才行',
            cwd: '/home/me/a-very-long-directory-name',
            updatedAt: DateTime.now().subtract(const Duration(minutes: 3)),
          ),
          session(
            id: 's2',
            hostId: 'local',
            status: HarnessSessionStatus.blocked,
            title: '一个非常非常长的等你会话标题需要被省略处理才行',
          ),
        ],
      );
      final hub = HarnessHub(hosts: [host], desktop: true, ownsHosts: false);
      addTearDown(hub.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: ProjectActivitySections(
                hub: hub,
                onOpenSession: (_) {},
                onOpenDetails: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });
}
