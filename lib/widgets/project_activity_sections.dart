// 首页「等你 / 在跑」两段。规格：qflistudio-next 任务 12-26-workbench-ui
// screens.md 第 1 节（2026-12-26 用户已定）：
//
// - 「等你」每件一张卡：会话在等人（blocked）时进这段。卡上是会话标题、
//   所属项目名与两个真实选择：「去处理」打开会话，「详情」只看不回话。
// - 「在跑」一行一个：会话正在干活（working）时进这段。副标题是在哪台
//   机器、目录与用时；状态字复用 hub_status 的同一套说法。
// - 全部安静（没有 working 或 blocked 的会话）时两段都不显示。
// - 点卡 / 点行回到对应会话：回调给调用方 [HarnessSessionInfo]，由它打开
//   编辑器或会话面板并选中那条会话。
//
// 本组用正式共用件渲染：等你卡用 WaitingCard（kind: options，两个真实
// 选项「去处理」「详情」），在跑行用 RunningRow。两个共用件由
// qflistudio-core-formal-components-20261228 那组开发，主 agent 会合入；
// 本页只 import 它们的公开接口，不复制实现。
//
// 数据来源是已经装配好的 [HarnessHub] 与各主机已经报出的会话列表，加上
// 项目清单 [Project] 的路径。本组件只画已经拿到的数据：
//
// - 不主动订阅还没订阅的主机（不自己调 listenAll / ensureListening），
//   不引后台轮询；
// - 主机还没报的会话不画，也不编造项目名或状态；
// - 项目名只来自项目清单的真实路径匹配，匹配不到就画目录名；
// - 不做虚假构建、不做预览；没有会话时不画任何东西。

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../harness/harness_host.dart';
import '../harness/hub/harness_hub.dart';
import '../models/project.dart';
import 'project_avatar.dart';
import 'running_row.dart';
import 'waiting_card.dart';

/// 「等你」卡的主选项用词。screens.md 用词表：按钮用动词。
const String kActivityWaitingPrimaryLabel = '去处理';

/// 「等你」卡的次选项用词。
const String kActivityWaitingDetailsLabel = '详情';

/// 把会话分成「等你」与「在跑」两段要画的行。纯函数，测试与组件共用。
///
/// - blocked 进 [waiting]，按更新时间倒序（没时间的排最后，再按标题）；
/// - working 进 [running]，同一套顺序；
/// - 其余状态（idle / done / exited / unknown）不进任何一段。
///
/// 输入是「主机 id → 会话列表」的已订阅数据；没出现在 map 里的主机
/// 不画也不订阅。
class ProjectActivitySplit {
  const ProjectActivitySplit({required this.waiting, required this.running});

  final List<HarnessSessionInfo> waiting;
  final List<HarnessSessionInfo> running;

  bool get isEmpty => waiting.isEmpty && running.isEmpty;
}

/// 见 [ProjectActivitySplit]。
ProjectActivitySplit splitProjectActivity(
  Map<String, List<HarnessSessionInfo>> sessionsByHost,
) {
  final waiting = <HarnessSessionInfo>[];
  final running = <HarnessSessionInfo>[];
  for (final sessions in sessionsByHost.values) {
    for (final session in sessions) {
      switch (session.status) {
        case HarnessSessionStatus.blocked:
          waiting.add(session);
        case HarnessSessionStatus.working:
          running.add(session);
        case HarnessSessionStatus.idle:
        case HarnessSessionStatus.done:
        case HarnessSessionStatus.exited:
        case HarnessSessionStatus.unknown:
          break;
      }
    }
  }
  int compare(HarnessSessionInfo a, HarnessSessionInfo b) {
    final at = a.updatedAt;
    final bt = b.updatedAt;
    if (at == null && bt == null) {
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    }
    if (at == null) return 1;
    if (bt == null) return -1;
    final byTime = bt.compareTo(at);
    if (byTime != 0) return byTime;
    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }

  waiting.sort(compare);
  running.sort(compare);
  return ProjectActivitySplit(
    waiting: List.unmodifiable(waiting),
    running: List.unmodifiable(running),
  );
}

/// 会话目录名：有工作目录 → basename（「qflistudio-core」）；没有 → null。
/// 不编造内容。
String? activityDirectoryLabel(HarnessSessionInfo session) {
  final cwd = session.cwd?.trim();
  if (cwd == null || cwd.isEmpty) return null;
  return p.basename(cwd);
}

/// 会话所属项目的显示名：
///
/// - 工作目录命中某个项目的根目录（相等或是它的子目录）→ 项目名；
/// - 没命中但有目录 → 目录名；
/// - 没有目录 → null（调用方不画这一行，不编占位名）。
String? activityProjectLabel(
  HarnessSessionInfo session,
  List<Project> projects,
) {
  final cwd = session.cwd?.trim();
  if (cwd == null || cwd.isEmpty) return null;
  final hit = projectForCwd(cwd, projects);
  if (hit != null) return hit.name;
  return p.basename(cwd);
}

/// 会话状态折算成头像外圈的五段环：需求、改代码、构建、试用、合并。
///
/// 只有在跑或等你的会话才有环。能开跑说明需求已经给到它了，所以第一段算
/// 做完；它现在手上的是「改代码」。后面几段没有数据，留底轨，不编。
List<StepStatus>? loopStepsForSession(HarnessSessionStatus? status) {
  final current = switch (status) {
    HarnessSessionStatus.working => StepStatus.running,
    HarnessSessionStatus.blocked => StepStatus.waiting,
    _ => null,
  };
  if (current == null) return null;
  return [
    StepStatus.done,
    current,
    StepStatus.pending,
    StepStatus.pending,
    StepStatus.pending,
  ];
}

/// 找 [cwd] 命中的项目：相等，或在项目根目录下面。纯函数。
///
/// 匹配用路径前缀加分隔符判断，不做字符串包含，避免 `shop-app` 命中
/// `shop-app-old`。多个项目都命中时取路径最长的那个（最具体的根）。
Project? projectForCwd(String cwd, List<Project> projects) {
  final normalized = p.normalize(cwd);
  Project? best;
  var bestLength = -1;
  for (final project in projects) {
    final root = project.path.trim();
    if (root.isEmpty) continue;
    final normalizedRoot = p.normalize(root);
    final inside =
        normalized == normalizedRoot || p.isWithin(normalizedRoot, normalized);
    if (!inside) continue;
    if (normalizedRoot.length > bestLength) {
      best = project;
      bestLength = normalizedRoot.length;
    }
  }
  return best;
}

/// 首页「等你 / 在跑」两段。
///
/// 嵌在首页项目清单里，自己不滚：放在可滚动的父级里当一组子件。
/// 跟随 [hub] 的通知重画；不主动订阅主机，所以只画「已经订阅并已报出」
/// 的数据。两段都空时整组不占位。
class ProjectActivitySections extends StatelessWidget {
  const ProjectActivitySections({
    super.key,
    required this.hub,
    this.projects = const [],
    this.onOpenSession,
    this.onOpenDetails,
  });

  /// 会话数据的唯一来源。
  final HarnessHub hub;

  /// 项目清单：会话目录命中项目根时，卡上写项目名。
  final List<Project> projects;

  /// 点一行或卡上的「去处理」：回到对应会话。为 null 时不提供该选项。
  final void Function(HarnessSessionInfo session)? onOpenSession;

  /// 「等你」卡上的「详情」。为 null 时不提供该选项。
  final void Function(HarnessSessionInfo session)? onOpenDetails;

  @override
  Widget build(BuildContext context) {
    // 只读取已订阅的主机，打开清单不额外发起远程连接。
    return AnimatedBuilder(
      animation: hub,
      builder: (context, _) {
        // 只画已订阅的主机：本组件不负责把没在看的主机唤醒。
        final byHost = <String, List<HarnessSessionInfo>>{
          for (final host in hub.hosts)
            if (hub.isListening(host.id)) host.id: hub.sessionsOf(host.id),
        };
        final split = splitProjectActivity(byHost);
        if (split.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (split.waiting.isNotEmpty)
              _WaitingSection(
                sessions: split.waiting,
                projects: projects,
                onOpen: onOpenSession,
                onDetails: onOpenDetails,
              ),
            if (split.running.isNotEmpty)
              _RunningSection(
                sessions: split.running,
                hostLabelOf: _hostLabel,
                onOpen: onOpenSession,
              ),
          ],
        );
      },
    );
  }

  String _hostLabel(HarnessSessionInfo session) {
    final host = hub.hostById(session.hostId);
    final label = host?.label.trim() ?? '';
    return label.isEmpty ? '本机' : label;
  }
}

/// 段标题：「等你」「在跑」，右侧带数量。
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.count});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: Row(
        children: [
          Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// 「等你」段：每件一张 WaitingCard（kind: options）。
class _WaitingSection extends StatelessWidget {
  const _WaitingSection({
    required this.sessions,
    required this.projects,
    this.onOpen,
    this.onDetails,
  });

  final List<HarnessSessionInfo> sessions;
  final List<Project> projects;
  final void Function(HarnessSessionInfo session)? onOpen;
  final void Function(HarnessSessionInfo session)? onDetails;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('activity-waiting'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(title: '等你', count: sessions.length),
        for (final session in sessions)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 2),
            child: _waitingCard(session),
          ),
      ],
    );
  }

  Widget _waitingCard(HarnessSessionInfo session) {
    final title = session.title.trim().isEmpty
        ? '(未命名会话)'
        : session.title.trim();
    final projectLabel = activityProjectLabel(session, projects);
    final options = <WaitingCardOption>[
      if (onOpen != null)
        WaitingCardOption(
          label: kActivityWaitingPrimaryLabel,
          onTap: () => onOpen!(session),
        ),
      if (onDetails != null)
        WaitingCardOption(
          label: kActivityWaitingDetailsLabel,
          onTap: () => onDetails!(session),
        ),
    ];
    return KeyedSubtree(
      key: ValueKey('activity-waiting-${session.id}'),
      child: WaitingCard(
        title: title,
        kind: WaitingCardContentKind.options,
        body: projectLabel,
        options: options,
      ),
    );
  }
}

/// 「在跑」段：一行一个 RunningRow。
class _RunningSection extends StatelessWidget {
  const _RunningSection({
    required this.sessions,
    required this.hostLabelOf,
    this.onOpen,
  });

  final List<HarnessSessionInfo> sessions;
  final String Function(HarnessSessionInfo session) hostLabelOf;
  final void Function(HarnessSessionInfo session)? onOpen;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('activity-running'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(title: '在跑', count: sessions.length),
        for (final session in sessions)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: _runningRow(session),
          ),
      ],
    );
  }

  Widget _runningRow(HarnessSessionInfo session) {
    final title = session.title.trim().isEmpty
        ? '(未命名会话)'
        : session.title.trim();
    return RunningRow(
      rowKey: session.id,
      title: title,
      status: session.status,
      hostLabel: hostLabelOf(session),
      directoryLabel: activityDirectoryLabel(session),
      updatedAt: session.updatedAt,
      onTap: onOpen == null ? null : () => onOpen!(session),
    );
  }
}
