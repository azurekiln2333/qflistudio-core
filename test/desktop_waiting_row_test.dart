// 电脑首页「等你」卡片区。规格：qflistudio-next 任务 12-26-workbench-ui
// design.md 第 15 条（用户 2026-12-28 已定）：
// - 每张卡宽 260–420，一行放不下三张就放两张，其余换行，不许硬挤；
// - 没有等你的会话整块不显示；
// - 数据只画 HarnessSessionInfo 真实字段，没有数据源的内容块不画。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/shell/desktop_waiting_row.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/widgets/waiting_card.dart';

import 'support/fake_harness_host.dart';

void main() {
  HarnessSessionInfo session({
    required String id,
    required String hostId,
    HarnessSessionStatus status = HarnessSessionStatus.blocked,
    String title = '会话',
    String? cwd,
    DateTime? updatedAt,
  }) {
    return HarnessSessionInfo(
      id: id,
      hostId: hostId,
      providerId: 'claude',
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

  Future<HarnessHub> pumpRow(
    WidgetTester tester, {
    required List<HarnessHost> hosts,
    List<Project> projects = const [],
    double width = 1360,
    void Function(HarnessSessionInfo session)? onOpenSession,
    void Function(HarnessSessionInfo session)? onOpenDetails,
  }) async {
    final hub = HarnessHub(hosts: hosts, desktop: true, ownsHosts: false);
    addTearDown(hub.dispose);
    hub.listenAll();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: SizedBox(
            width: width,
            child: DesktopWaitingRow(
              hub: hub,
              projects: projects,
              onOpenSession: onOpenSession,
              onOpenDetails: onOpenDetails,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    return hub;
  }

  group('没有等你的会话', () {
    testWidgets('没有任何主机时整块不显示', (tester) async {
      await pumpRow(tester, hosts: const []);
      expect(find.byKey(const ValueKey('desktop-waiting-row')), findsNothing);
      expect(find.byType(WaitingCard), findsNothing);
    });

    testWidgets('只有空闲会话时整块不显示', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(id: 's1', hostId: 'local', status: HarnessSessionStatus.idle),
        ],
      );
      await pumpRow(tester, hosts: [host]);
      expect(find.byKey(const ValueKey('desktop-waiting-row')), findsNothing);
      expect(find.byType(WaitingCard), findsNothing);
    });

    testWidgets('working 会话不进等你区', (tester) async {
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
      await pumpRow(tester, hosts: [host]);
      expect(find.byKey(const ValueKey('desktop-waiting-row')), findsNothing);
    });
  });

  group('等你卡片区', () {
    testWidgets('blocked 会话渲染为 WaitingCard，带宽在 260–420', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(id: 's1', hostId: 'local', title: '首页加上「本月还能花」'),
          session(id: 's2', hostId: 'local', title: '加一套深色外观'),
          session(id: 's3', hostId: 'local', title: '锁屏后计时不准'),
        ],
      );
      await pumpRow(tester, hosts: [host], width: 1360);
      expect(find.byKey(const ValueKey('desktop-waiting-row')), findsOneWidget);
      expect(find.byType(WaitingCard), findsNWidgets(3));

      // 1360 宽一行三张：每张 (1360 - 24) / 3 ≈ 445，夹在 420。
      for (final id in ['s1', 's2', 's3']) {
        final box = tester.renderObject<RenderBox>(
          find.byKey(ValueKey('desktop-waiting-$id')),
        );
        expect(box.size.width, greaterThanOrEqualTo(260));
        expect(box.size.width, lessThanOrEqualTo(420));
      }
    });

    testWidgets('主区 900 宽时一行两张、第三张换行', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(id: 's1', hostId: 'local'),
          session(id: 's2', hostId: 'local'),
          session(id: 's3', hostId: 'local'),
        ],
      );
      await pumpRow(tester, hosts: [host], width: 900);
      expect(find.byType(WaitingCard), findsNWidgets(3));

      final first = tester.getTopLeft(
        find.byKey(const ValueKey('desktop-waiting-s1')),
      );
      final second = tester.getTopLeft(
        find.byKey(const ValueKey('desktop-waiting-s2')),
      );
      final third = tester.getTopLeft(
        find.byKey(const ValueKey('desktop-waiting-s3')),
      );

      // 前两张同行，第三张换行。
      expect(first.dy, equals(second.dy));
      expect(third.dy, greaterThan(first.dy));
      // 前两张宽度在 260–420。
      final firstBox = tester.renderObject<RenderBox>(
        find.byKey(const ValueKey('desktop-waiting-s1')),
      );
      expect(firstBox.size.width, greaterThanOrEqualTo(260));
      expect(firstBox.size.width, lessThanOrEqualTo(420));
    });

    testWidgets('主区 520 宽时一行一张', (tester) async {
      // 规格：卡宽 260–420，放不下三张就两张，不许硬挤。按
      // floor((宽+12)/272) 算，600 宽能放两张 294 的卡；一行一张的真实
      // 阈值是 532 以下，这里用 520。
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(id: 's1', hostId: 'local'),
          session(id: 's2', hostId: 'local'),
        ],
      );
      await pumpRow(tester, hosts: [host], width: 520);

      final first = tester.getTopLeft(
        find.byKey(const ValueKey('desktop-waiting-s1')),
      );
      final second = tester.getTopLeft(
        find.byKey(const ValueKey('desktop-waiting-s2')),
      );
      expect(second.dy, greaterThan(first.dy));

      final firstBox = tester.renderObject<RenderBox>(
        find.byKey(const ValueKey('desktop-waiting-s1')),
      );
      expect(firstBox.size.width, greaterThanOrEqualTo(260));
      expect(firstBox.size.width, lessThanOrEqualTo(420));
    });

    testWidgets('卡上画标题、项目名与状态、用时', (tester) async {
      final now = DateTime.now();
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          session(
            id: 's1',
            hostId: 'local',
            title: '首页加上「本月还能花」',
            cwd: '/work/books',
            updatedAt: now.subtract(const Duration(minutes: 2)),
          ),
        ],
      );
      await pumpRow(
        tester,
        hosts: [host],
        projects: [project(path: '/work/books', name: '记账小本')],
      );

      expect(find.text('首页加上「本月还能花」'), findsOneWidget);
      expect(find.textContaining('记账小本'), findsOneWidget);
      expect(find.textContaining('待确认'), findsOneWidget);
      expect(find.textContaining('2 分钟前'), findsOneWidget);
    });

    testWidgets('没有 cwd 时不画项目名，只画状态', (tester) async {
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [session(id: 's1', hostId: 'local', title: '锁屏后计时不准')],
      );
      await pumpRow(tester, hosts: [host]);
      expect(find.text('锁屏后计时不准'), findsOneWidget);
      expect(find.textContaining('待确认'), findsOneWidget);
    });

    testWidgets('「去处理」回调带会话信息', (tester) async {
      final opened = <HarnessSessionInfo>[];
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [session(id: 's1', hostId: 'local', title: '加一套深色外观')],
      );
      await pumpRow(tester, hosts: [host], onOpenSession: opened.add);
      await tester.tap(find.text('去处理'));
      expect(opened.map((s) => s.id), ['s1']);
    });

    testWidgets('「详情」回调带会话信息', (tester) async {
      final opened = <HarnessSessionInfo>[];
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [session(id: 's1', hostId: 'local')],
      );
      await pumpRow(tester, hosts: [host], onOpenDetails: opened.add);
      await tester.tap(find.text('详情'));
      expect(opened.map((s) => s.id), ['s1']);
    });

    testWidgets('只画已订阅主机的会话，不主动订阅', (tester) async {
      final local = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
      );
      final remote = FakeHarnessHost(
        id: 'remote',
        label: '远程电脑',
        kind: HarnessHostKind.remote,
        initialSessions: [session(id: 's1', hostId: 'remote')],
      );
      // HarnessHub 只默认订阅首台主机 local；remote 未订阅时不画。
      final hub = HarnessHub(
        hosts: [local, remote],
        desktop: true,
        ownsHosts: false,
      );
      addTearDown(hub.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(body: DesktopWaitingRow(hub: hub)),
        ),
      );
      await tester.pump();
      expect(hub.isListening('remote'), isFalse);
      expect(find.byKey(const ValueKey('desktop-waiting-row')), findsNothing);
    });
  });
}
