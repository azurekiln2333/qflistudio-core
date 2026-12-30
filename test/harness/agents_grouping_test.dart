@TestOn('vm')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/agents_grouping.dart';
import 'package:qfli_studio_core/harness/hub/agents_index.dart';
import 'package:qfli_studio_core/harness/ui/hub_status.dart';
import 'package:qfli_studio_core/models/project.dart';

Project _project(String id, String name, String path) => Project(
  id: id,
  name: name,
  path: path,
  createdAt: DateTime(2026, 12, 1),
  lastOpenedAt: DateTime(2026, 12, 20),
);

AgentsIndexRow _row(
  String id, {
  String hostId = 'local',
  HarnessHostKind kind = HarnessHostKind.local,
  String hostLabel = '本机',
  HarnessSessionStatus status = HarnessSessionStatus.idle,
  String title = '会话',
  String? cwd,
  DateTime? updatedAt,
}) => AgentsIndexRow(
  session: HarnessSessionInfo(
    id: id,
    hostId: hostId,
    providerId: 'claude',
    title: title,
    status: status,
    capabilities: const {},
    cwd: cwd,
    updatedAt: updatedAt,
  ),
  hostLabel: hostLabel,
  hostKind: kind,
);

List<AgentsGroup> _groupAgents(
  List<AgentsIndexRow> rows,
  AgentsGrouping grouping,
  List<Project> projects,
) => groupAgentsRows(
  rows: rows,
  grouping: grouping,
  projects: projects,
  statusLabel: harnessStatusLabel,
  otherLabel: '其他',
);

void main() {
  group('agentsActivityRank / compareAgentsRowsByActivity', () {
    test('活跃优先：工作中 → 等你 → 空闲/已完成 → 已结束/未知', () {
      final ordered = [
        HarnessSessionStatus.working,
        HarnessSessionStatus.blocked,
        HarnessSessionStatus.idle,
        HarnessSessionStatus.done,
        HarnessSessionStatus.exited,
        HarnessSessionStatus.unknown,
      ]..sort((a, b) => agentsActivityRank(a).compareTo(agentsActivityRank(b)));
      expect(ordered, [
        HarnessSessionStatus.working,
        HarnessSessionStatus.blocked,
        HarnessSessionStatus.idle,
        HarnessSessionStatus.done,
        HarnessSessionStatus.exited,
        HarnessSessionStatus.unknown,
      ]);
    });

    test('同级按更新时间倒序，再按标题', () {
      final rows = [
        _row('old', title: '旧', updatedAt: DateTime(2026, 12, 1)),
        _row('new', title: '新', updatedAt: DateTime(2026, 12, 29)),
        _row('none', title: '没时间'),
      ]..sort(compareAgentsRowsByActivity);
      expect(rows.map((row) => row.session.id), ['new', 'old', 'none']);
    });
  });

  group('agentsProjectForCwd', () {
    final projects = [
      _project('a', '记账小本', '/home/u/ledger'),
      _project('b', '嵌套项目', '/home/u/ledger/docs'),
      _project('c', '天气墙', '/home/u/weather'),
    ];

    test('精确命中项目根', () {
      expect(agentsProjectForCwd('/home/u/ledger', projects)?.id, 'a');
    });

    test('子目录归到最深一级的项目', () {
      expect(agentsProjectForCwd('/home/u/ledger/docs/api', projects)?.id, 'b');
    });

    test('前后加斜杠与点段也能归一', () {
      expect(agentsProjectForCwd('/home/u/ledger/./src', projects)?.id, 'a');
      expect(agentsProjectForCwd('/home/u/ledger/', projects)?.id, 'a');
    });

    test('Windows 风格路径与盘符大小写归一', () {
      final windowsProjects = [_project('w', '视窗项目', r'C:\Work\Demo')];
      expect(
        agentsProjectForCwd(r'c:\work\demo\lib', windowsProjects)?.id,
        'w',
      );
    });

    test('不匹配或空目录归其他', () {
      expect(agentsProjectForCwd('/somewhere/else', projects), isNull);
      expect(agentsProjectForCwd(null, projects), isNull);
      expect(agentsProjectForCwd('  ', projects), isNull);
    });
  });

  group('groupAgentsRows 按项目', () {
    final projects = [
      _project('a', '记账小本', '/home/u/ledger'),
      _project('c', '天气墙', '/home/u/weather'),
    ];

    test('按项目分组，其他组排最后', () {
      final groups = _groupAgents(
        [
          _row('1', cwd: '/home/u/weather', status: HarnessSessionStatus.idle),
          _row('2', cwd: '/home/u/ledger', status: HarnessSessionStatus.idle),
          _row('3', cwd: '/elsewhere', status: HarnessSessionStatus.working),
        ],
        AgentsGrouping.project,
        projects,
      );
      // 组间同为 idle 时按组名排：天(U+5929) < 记(U+8BB0)，c 组在前。
      expect(groups.map((g) => g.key), ['c', 'a', agentsOtherGroupKey]);
      expect(groups[1].label, '记账小本');
      expect(groups[1].subtitle, '/home/u/ledger');
      expect(groups[2].label, '其他');
    });

    test('组间按最活跃行排序', () {
      final groups = _groupAgents(
        [
          _row('1', cwd: '/home/u/ledger', status: HarnessSessionStatus.idle),
          _row(
            '2',
            cwd: '/home/u/weather',
            status: HarnessSessionStatus.working,
          ),
        ],
        AgentsGrouping.project,
        projects,
      );
      expect(groups.map((g) => g.key), ['c', 'a']);
    });

    test('组内按活跃优先排序', () {
      final groups = _groupAgents(
        [
          _row('idle', cwd: '/home/u/ledger'),
          _row(
            'working',
            cwd: '/home/u/ledger/src',
            status: HarnessSessionStatus.working,
          ),
          _row(
            'blocked',
            cwd: '/home/u/ledger',
            status: HarnessSessionStatus.blocked,
          ),
          _row(
            'exited',
            cwd: '/home/u/ledger',
            status: HarnessSessionStatus.exited,
          ),
        ],
        AgentsGrouping.project,
        projects,
      );
      expect(groups.single.rows.map((row) => row.session.id), [
        'working',
        'blocked',
        'idle',
        'exited',
      ]);
    });
  });

  group('groupAgentsRows 按状态', () {
    test('状态组固定顺序，组内同样活跃优先', () {
      final groups = _groupAgents(
        [
          _row('e', status: HarnessSessionStatus.exited),
          _row('i', status: HarnessSessionStatus.idle),
          _row('b', status: HarnessSessionStatus.blocked),
          _row('w', status: HarnessSessionStatus.working),
          _row('u', status: HarnessSessionStatus.unknown),
          _row('d', status: HarnessSessionStatus.done),
        ],
        AgentsGrouping.status,
        const [],
      );
      expect(groups.map((g) => g.key), [
        'working',
        'blocked',
        'idle',
        'done',
        'exited',
        'unknown',
      ]);
      expect(
        groups.first.label,
        harnessStatusLabel(HarnessSessionStatus.working),
      );
    });

    test('空状态不出组', () {
      final groups = _groupAgents(
        [_row('w', status: HarnessSessionStatus.working)],
        AgentsGrouping.status,
        const [],
      );
      expect(groups.map((g) => g.key), ['working']);
    });
  });
}
