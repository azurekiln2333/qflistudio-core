// 首页「等你 / 在跑」两段。规格：qflistudio-next 任务 12-26-workbench-ui
// screens.md 第 1 节（2026-12-26 用户已定）：
//
// - 「等你」每件一张卡：会话在等人（blocked）时进这段。卡上是会话标题、
//   所属项目名与两个按钮：「去处理」打开会话，「详情」只看不回话。
// - 「在跑」一行一个：会话正在干活（working）时进这段。第二行是正在做
//   什么和用时，右边是在哪台机器。
// - 全部安静（没有 working 或 blocked 的会话）时两段都不显示。
// - 点行回到对应会话：回调给调用方 [HarnessSessionInfo]，由它打开编辑器
//   或会话面板并选中那条会话。
//
// 数据来源是已经装配好的 [HarnessHub] 与各主机已经报出的会话列表，加上
// 项目清单 [Project] 的路径。本组件只画已经拿到的数据：
//
// - 不主动订阅还没订阅的主机（不自己调 listenAll / ensureListening），
//   不引后台轮询；
// - 主机还没报的会话不画，也不编造项目名或状态；
// - 项目名只来自项目清单的真实路径匹配，匹配不到就画目录名。
//
// 状态文案复用 `harness/ui/hub_status.dart` 的同一套说法，行布局沿用
// `HubSessionRow` 的圆角 8、行高与省略规则。两个共用件（WaitingCard /
// RunningRow）还在相邻 worktree、未合入主干，本文件不依赖它们；合入后
// 可把行内布局换成共用件，不改对外契约。

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../harness/harness_host.dart';
import '../harness/hub/harness_hub.dart';
import '../harness/ui/hub_status.dart';
import '../models/project.dart';
import '../theme/qfli_tokens.dart';

/// 「等你」段一张卡的主按钮用词。screens.md 用词表：按钮用动词。
const String kActivityWaitingPrimaryLabel = '去处理';

/// 「在跑」行第二行在标题为空、又给不出目录时的退底词。
const String kActivityRunningFallback = '正在跑';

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

/// 「在跑」第二行的「正在做什么」：
///
/// 第一行已经是会话标题，所以第二行不再重复标题：
/// 1. 有工作目录 → 目录名（「qflistudio-core」）；
/// 2. 没有目录 → [kActivityRunningFallback]（「正在跑」），不编造内容。
String activityDoingLabel(HarnessSessionInfo session) {
  final cwd = session.cwd?.trim();
  if (cwd != null && cwd.isNotEmpty) return p.basename(cwd);
  return kActivityRunningFallback;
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
        normalized == normalizedRoot ||
        p.isWithin(normalizedRoot, normalized);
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

  /// 点一行或卡上的主按钮：回到对应会话。为 null 时行不可点。
  final void Function(HarnessSessionInfo session)? onOpenSession;

  /// 「等你」卡上的次按钮「详情」。为 null 时不画次按钮。
  final void Function(HarnessSessionInfo session)? onOpenDetails;

  @override
  Widget build(BuildContext context) {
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
                hostLabelOf: _hostLabel,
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

/// 「等你」段：每件一张卡。
class _WaitingSection extends StatelessWidget {
  const _WaitingSection({
    required this.sessions,
    required this.projects,
    required this.hostLabelOf,
    this.onOpen,
    this.onDetails,
  });

  final List<HarnessSessionInfo> sessions;
  final List<Project> projects;
  final String Function(HarnessSessionInfo session) hostLabelOf;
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
            child: _WaitingCard(
              session: session,
              projectLabel: activityProjectLabel(session, projects),
              hostLabel: hostLabelOf(session),
              onOpen: onOpen == null ? null : () => onOpen!(session),
              onDetails: onDetails == null ? null : () => onDetails!(session),
            ),
          ),
      ],
    );
  }
}

/// 「等你」一张卡：状态、会话标题、项目名，按钮直接在卡上。
class _WaitingCard extends StatelessWidget {
  const _WaitingCard({
    required this.session,
    required this.projectLabel,
    required this.hostLabel,
    this.onOpen,
    this.onDetails,
  });

  final HarnessSessionInfo session;
  final String? projectLabel;
  final String hostLabel;
  final VoidCallback? onOpen;
  final VoidCallback? onDetails;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = qfliTokens(context);
    final title = session.title.trim().isEmpty
        ? '(未命名会话)'
        : session.title.trim();
    return Card(
      key: ValueKey('activity-waiting-${session.id}'),
      margin: EdgeInsets.zero,
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(QfliTokens.radius),
        side: BorderSide(color: tokens.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                HarnessStatusChip(status: session.status, dense: true),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              [
                if (projectLabel != null) projectLabel!,
                hostLabel,
                if (session.updatedAt != null)
                  harnessRelativeTime(session.updatedAt!),
              ].join(' · '),
              key: ValueKey('activity-waiting-subtitle-${session.id}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (onOpen != null || onDetails != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  children: [
                    if (onDetails != null)
                      OutlinedButton(
                        key: ValueKey(
                          'activity-waiting-details-${session.id}',
                        ),
                        onPressed: onDetails,
                        child: const Text('详情'),
                      ),
                    if (onOpen != null)
                      FilledButton(
                        key: ValueKey('activity-waiting-open-${session.id}'),
                        onPressed: onOpen,
                        child: const Text(kActivityWaitingPrimaryLabel),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 「在跑」段：一行一个。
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
          _RunningRow(
            session: session,
            hostLabel: hostLabelOf(session),
            onOpen: onOpen == null ? null : () => onOpen!(session),
          ),
      ],
    );
  }
}

/// 「在跑」一行：圆点、标题，第二行是正在做什么和用时，右边是在哪台机器。
class _RunningRow extends StatelessWidget {
  const _RunningRow({
    required this.session,
    required this.hostLabel,
    this.onOpen,
  });

  final HarnessSessionInfo session;
  final String hostLabel;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final doing = activityDoingLabel(session);
    final updatedAt = session.updatedAt;
    final subtitleParts = <String>[
      '正在改 $doing',
      if (updatedAt != null) harnessRelativeTime(updatedAt),
    ];
    final title = session.title.trim().isEmpty
        ? '(未命名会话)'
        : session.title.trim();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Material(
        key: ValueKey('activity-running-${session.id}'),
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(QfliTokens.radius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          mouseCursor: onOpen == null
              ? SystemMouseCursors.basic
              : SystemMouseCursors.click,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
              child: Row(
                children: [
                  _StatusDot(status: session.status, rowKey: session.id),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                        Text(
                          subtitleParts.join(' · '),
                          key: ValueKey(
                            'activity-running-subtitle-${session.id}',
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      hostLabel,
                      key: ValueKey('activity-running-host-${session.id}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 状态圆点：与 `HubSessionRow` 的视觉一致，颜色取 hub_status 的固定语义色。
class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.status, required this.rowKey});

  final HarnessSessionStatus status;
  final String rowKey;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final label = harnessStatusLabel(status);
    return Semantics(
      container: true,
      label: label,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: Container(
          key: ValueKey('activity-dot-$rowKey'),
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: harnessStatusDotColor(status),
            border: Border.all(
              color: harnessStatusDotBorderColor(scheme, status),
              width: 1.5,
            ),
          ),
        ),
      ),
    );
  }
}
