// agent_status_order 的统一排序与计数测试。
//
// 规则：工作中 → 等你 → 空闲 → 已结束；组内按最近活动（updatedAt 新的在
// 前，缺时间戳的靠后，同级按 id 稳定次序）。会话页（t1）、左侧栏徽标、
// 右栏「在跑」共用这一处。

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/agent_status_order.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';

import '../support/fake_harness_host.dart';

void main() {
  HarnessSessionInfo s(
    String id,
    HarnessSessionStatus status, {
    DateTime? updatedAt,
  }) => fakeSession(hostId: 'h', id: id, status: status, updatedAt: updatedAt);

  group('分组排序', () {
    test('工作中 → 等你 → 空闲 → 已结束', () {
      final sessions = [
        s('done1', HarnessSessionStatus.done),
        s('idle1', HarnessSessionStatus.idle),
        s('exit1', HarnessSessionStatus.exited),
        s('wait1', HarnessSessionStatus.blocked),
        s('work1', HarnessSessionStatus.working),
        s('unknown1', HarnessSessionStatus.unknown),
      ];
      final ordered = orderSessionsByStatus(sessions);
      expect(ordered.map((e) => e.id).toList(), [
        'work1',
        'wait1',
        'idle1',
        'done1',
        'exit1',
        'unknown1',
      ]);
    });

    test('组内按最近活动，新的在前；缺时间戳靠后；同级按 id 稳定', () {
      final t1 = DateTime(2026, 1, 1, 10);
      final t2 = DateTime(2026, 1, 1, 12);
      final sessions = [
        s('b-old', HarnessSessionStatus.working, updatedAt: t1),
        s('c-nodate', HarnessSessionStatus.working),
        s('a-new', HarnessSessionStatus.working, updatedAt: t2),
        s('d-nodate', HarnessSessionStatus.working),
      ];
      final ordered = orderSessionsByStatus(sessions);
      expect(ordered.map((e) => e.id).toList(), [
        'a-new', // 最新。
        'b-old', // 较早。
        'c-nodate', // 无时间戳，按 id。
        'd-nodate',
      ]);
    });
  });

  group('计数', () {
    final sessions = [
      s('w1', HarnessSessionStatus.working),
      s('w2', HarnessSessionStatus.working),
      s('b1', HarnessSessionStatus.blocked),
      s('i1', HarnessSessionStatus.idle),
      s('d1', HarnessSessionStatus.done),
    ];

    test('workingCount / waitingCount', () {
      expect(workingCount(sessions), 2);
      expect(waitingCount(sessions), 1);
    });

    test('statusCounts 一次算两个', () {
      final counts = statusCounts(sessions);
      expect(counts.working, 2);
      expect(counts.waiting, 1);
    });

    test('activeCount = 工作中 + 等你', () {
      expect(activeCount(sessions), 3);
    });

    test('空列表全 0', () {
      const empty = <HarnessSessionInfo>[];
      expect(workingCount(empty), 0);
      expect(waitingCount(empty), 0);
      expect(statusCounts(empty).working, 0);
      expect(statusCounts(empty).waiting, 0);
      expect(activeCount(empty), 0);
    });
  });

  group('rankOf', () {
    test('与 agentStatusRank 一致', () {
      for (final status in HarnessSessionStatus.values) {
        final session = s('x', status);
        expect(rankOf(session), agentStatusRank(status));
      }
    });
  });
}
