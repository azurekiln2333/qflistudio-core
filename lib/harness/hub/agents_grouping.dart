// 全局会话页的分组与排序规则。
//
// 纯函数：输入行与项目清单，输出排好序的组。测试不需要挂界面。
//
// 两种分组（design：默认按项目，可切按状态）：
// - 按项目：用 canonicalPathKey 归一会话目录，精确命中或落在项目目录
//   子路径下的归到该项目（多级命中时取最深一级），其余归「其他」。
// - 按状态：working / blocked / idle / done / exited / unknown 各一组。
//
// 组间与组内都用 Herdr 活跃优先：工作中 → 等你 → 空闲/已完成 → 已结束/未知。

import '../harness_host.dart';
import '../../models/project.dart';
import '../../services/path_key.dart';
import 'agents_index.dart';

/// 会话列表的分组方式。
enum AgentsGrouping { project, status }

/// 一组会话：标题 + 排好序的行。
class AgentsGroup {
  const AgentsGroup({
    required this.key,
    required this.label,
    this.subtitle,
    required this.rows,
  });

  /// 组的稳定键：项目 id、状态名或 `other`。
  final String key;

  /// 组标题：项目名或状态文案。
  final String label;

  /// 副标题：按项目分组时的项目路径；其他情况为 null。
  final String? subtitle;

  /// 组内已按活跃优先排好的行。
  final List<AgentsIndexRow> rows;
}

/// Herdr 活跃优先：数字小的排前面。
int agentsActivityRank(HarnessSessionStatus status) => switch (status) {
  HarnessSessionStatus.working => 0,
  HarnessSessionStatus.blocked => 1,
  HarnessSessionStatus.idle || HarnessSessionStatus.done => 2,
  HarnessSessionStatus.exited || HarnessSessionStatus.unknown => 3,
};

/// 按状态分组时的组序：工作中 → 等你 → 空闲 → 已完成 → 已结束 → 未知。
const List<HarnessSessionStatus> agentsStatusGroupOrder = [
  HarnessSessionStatus.working,
  HarnessSessionStatus.blocked,
  HarnessSessionStatus.idle,
  HarnessSessionStatus.done,
  HarnessSessionStatus.exited,
  HarnessSessionStatus.unknown,
];

/// 「其他」组的键与标题。没匹配上任何项目的会话进这组，永远排最后。
const String agentsOtherGroupKey = 'other';

/// 行内排序：活跃优先，其次最近更新、标题、唯一键。纯函数。
int compareAgentsRowsByActivity(AgentsIndexRow a, AgentsIndexRow b) {
  final byRank = agentsActivityRank(
    a.session.status,
  ).compareTo(agentsActivityRank(b.session.status));
  if (byRank != 0) return byRank;
  final aTime = a.session.updatedAt;
  final bTime = b.session.updatedAt;
  if (aTime != null || bTime != null) {
    if (aTime == null) return 1;
    if (bTime == null) return -1;
    final byTime = bTime.compareTo(aTime);
    if (byTime != 0) return byTime;
  }
  final byTitle = a.session.title.toLowerCase().compareTo(
    b.session.title.toLowerCase(),
  );
  if (byTitle != 0) return byTitle;
  return a.rowKey.compareTo(b.rowKey);
}

/// 会话目录归到哪个项目：精确命中项目根，或落在项目目录的子路径下。
/// 多级命中时取最深的那个项目；都不命中返回 null。
Project? agentsProjectForCwd(String? cwd, List<Project> projects) {
  if (cwd == null || cwd.trim().isEmpty) return null;
  final key = canonicalPathKey(cwd);
  if (key.isEmpty) return null;
  Project? best;
  var bestLength = -1;
  for (final project in projects) {
    final root = canonicalPathKey(project.path);
    if (root.isEmpty) continue;
    final exact = key == root;
    // 归一化后 Windows 用反斜杠、POSIX 用正斜杠，两种分隔符都要认。
    final inside =
        key.length > root.length &&
        (key.startsWith('$root/') || key.startsWith('$root\\'));
    if (!exact && !inside) continue;
    if (root.length > bestLength) {
      best = project;
      bestLength = root.length;
    }
  }
  return best;
}

/// 分组并排序。返回的组按活跃优先排好，组内的行同样排好。
List<AgentsGroup> groupAgentsRows({
  required List<AgentsIndexRow> rows,
  required AgentsGrouping grouping,
  required List<Project> projects,
  required String Function(HarnessSessionStatus status) statusLabel,
  required String otherLabel,
}) {
  switch (grouping) {
    case AgentsGrouping.project:
      return _groupByProject(rows, projects, otherLabel);
    case AgentsGrouping.status:
      return _groupByStatus(rows, statusLabel);
  }
}

List<AgentsGroup> _groupByStatus(
  List<AgentsIndexRow> rows,
  String Function(HarnessSessionStatus status) statusLabel,
) {
  final byStatus = <HarnessSessionStatus, List<AgentsIndexRow>>{};
  for (final row in rows) {
    byStatus.putIfAbsent(row.session.status, () => []).add(row);
  }
  return [
    for (final status in agentsStatusGroupOrder)
      if (byStatus[status] case final group?)
        AgentsGroup(
          key: status.name,
          label: statusLabel(status),
          rows: List.unmodifiable(group..sort(compareAgentsRowsByActivity)),
        ),
  ];
}

List<AgentsGroup> _groupByProject(
  List<AgentsIndexRow> rows,
  List<Project> projects,
  String otherLabel,
) {
  final byProject = <String, List<AgentsIndexRow>>{};
  final projectById = <String, Project>{};
  final other = <AgentsIndexRow>[];
  for (final row in rows) {
    final project = agentsProjectForCwd(row.session.cwd, projects);
    if (project == null) {
      other.add(row);
      continue;
    }
    projectById[project.id] = project;
    byProject.putIfAbsent(project.id, () => []).add(row);
  }
  final groups = <AgentsGroup>[
    for (final entry in byProject.entries)
      AgentsGroup(
        key: entry.key,
        label: projectById[entry.key]!.name,
        subtitle: projectById[entry.key]!.path,
        rows: List.unmodifiable(entry.value..sort(compareAgentsRowsByActivity)),
      ),
  ];
  // 组间排序：组内最活跃的行决定组的先后，再按项目名；「其他」永远最后。
  int rankOf(AgentsGroup group) =>
      agentsActivityRank(group.rows.first.session.status);
  groups.sort((a, b) {
    final byRank = rankOf(a).compareTo(rankOf(b));
    if (byRank != 0) return byRank;
    final byName = a.label.toLowerCase().compareTo(b.label.toLowerCase());
    if (byName != 0) return byName;
    return a.key.compareTo(b.key);
  });
  if (other.isNotEmpty) {
    groups.add(
      AgentsGroup(
        key: agentsOtherGroupKey,
        label: otherLabel,
        rows: List.unmodifiable(other..sort(compareAgentsRowsByActivity)),
      ),
    );
  }
  return List.unmodifiable(groups);
}
