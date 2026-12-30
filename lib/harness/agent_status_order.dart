/// 会话/Agent 状态的统一排序与计数。
///
/// 工作台多处要按同一套规则给会话排序和计数：会话页（t1）、左侧栏徽标、
/// 右栏「在跑」。规则集中在这一处，避免各处排序不一致。
///
/// 排序分组（自上而下）：
///   1. 工作中（working）：正在干活，排最前。
///   2. 等你（blocked）：等人处理，次之。
///   3. 空闲（idle）：在线但没事干。
///   4. 已结束（done / exited / unknown）：垫底。
///
/// 组内按最近活动排序：`updatedAt` 新的在前，缺时间戳的按 id 稳定次序。
library;

import 'harness_host.dart';

/// 状态的分组序号，越小越靠前。
///
/// 用 `rankOf(session)` 取一个会话的序号。
int agentStatusRank(HarnessSessionStatus status) => switch (status) {
  HarnessSessionStatus.working => 0,
  HarnessSessionStatus.blocked => 1,
  HarnessSessionStatus.idle => 2,
  HarnessSessionStatus.done => 3,
  HarnessSessionStatus.exited => 4,
  HarnessSessionStatus.unknown => 4,
};

/// 一个会话的分组序号。给列表行 / 徽标直接使用，不必再 switch status。
int rankOf(HarnessSessionInfo session) => agentStatusRank(session.status);

/// 工作中的会话数（status == working）。
int workingCount(Iterable<HarnessSessionInfo> sessions) => sessions
    .where((session) => session.status == HarnessSessionStatus.working)
    .length;

/// 等你的会话数（status == blocked，需要人处理）。
int waitingCount(Iterable<HarnessSessionInfo> sessions) => sessions
    .where((session) => session.status == HarnessSessionStatus.blocked)
    .length;

/// 两个计数一次算完，避免列表遍历两遍。
({int working, int waiting}) statusCounts(
  Iterable<HarnessSessionInfo> sessions,
) {
  var working = 0;
  var waiting = 0;
  for (final session in sessions) {
    switch (session.status) {
      case HarnessSessionStatus.working:
        working++;
      case HarnessSessionStatus.blocked:
        waiting++;
      default:
    }
  }
  return (working: working, waiting: waiting);
}

/// 兼容性别名：右栏「活跃」= 工作中 + 等你。
int activeCount(Iterable<HarnessSessionInfo> sessions) {
  final counts = statusCounts(sessions);
  return counts.working + counts.waiting;
}

/// 按统一规则给会话排序：先按状态分组，组内按最近活动（新的在前）。
///
/// 返回新列表，不改入参。`updatedAt` 为 null 的会话排在同组有时间的
/// 之后；两个都没有时间戳时按 id 字典序，保证结果稳定。
List<HarnessSessionInfo> orderSessionsByStatus(
  Iterable<HarnessSessionInfo> sessions,
) {
  final list = [...sessions];
  list.sort((a, b) {
    final rank = agentStatusRank(a.status).compareTo(agentStatusRank(b.status));
    if (rank != 0) return rank;
    final at = a.updatedAt;
    final bt = b.updatedAt;
    if (at != null && bt != null) {
      final byTime = bt.compareTo(at); // 新的在前。
      if (byTime != 0) return byTime;
    } else if (at != null) {
      return -1; // 有时间的在前。
    } else if (bt != null) {
      return 1;
    }
    return a.id.compareTo(b.id);
  });
  return list;
}
