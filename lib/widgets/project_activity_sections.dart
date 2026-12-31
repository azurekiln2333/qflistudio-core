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
import '../harness/ui/hub_status.dart';
import '../models/project.dart';
import '../services/app_paths.dart';
import '../theme/qfli_tokens.dart';
import 'material_symbols.dart';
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

/// [hub] 里已经订阅的主机报出的「等你」和「在跑」。没在看的主机不去唤醒。
ProjectActivitySplit projectActivityOf(HarnessHub hub) => splitProjectActivity({
  for (final host in hub.hosts)
    if (hub.isListening(host.id)) host.id: hub.sessionsOf(host.id),
});

/// 已经画在「等你」或「在跑」里的项目 id。「其他」不再重复列这些。
Set<String> activeProjectIds(
  ProjectActivitySplit split,
  List<Project> projects,
) => {
  for (final session in [...split.waiting, ...split.running])
    if (_projectOf(session, projects) case final project?) project.id,
};

Project? _projectOf(HarnessSessionInfo session, List<Project> projects) {
  final cwd = session.cwd?.trim();
  return cwd == null || cwd.isEmpty ? null : projectForCwd(cwd, projects);
}

/// 首页「等你 / 在跑」两段，加上「其他」的标题。
///
/// 嵌在首页项目清单里，自己不滚：放在可滚动的父级里当一组子件，左右边距
/// 由父级给。跟随 [hub] 的通知重画；不主动订阅主机，所以只画「已经订阅并
/// 已报出」的数据。两段都空时整组不占位，也不出「其他」标题。
class ProjectActivitySections extends StatelessWidget {
  const ProjectActivitySections({
    super.key,
    required this.hub,
    this.projects = const [],
    this.otherCount,
    this.onOpenSession,
    this.onOpenDetails,
  });

  /// 会话数据的唯一来源。
  final HarnessHub hub;

  /// 项目清单：会话目录命中项目根时，卡上写项目名。
  final List<Project> projects;

  /// 下面接着的「其他」有几个项目。null 不画这个标题。
  final int? otherCount;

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
        final split = projectActivityOf(hub);
        if (split.isEmpty) return const SizedBox.shrink();
        final others = otherCount;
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
                projects: projects,
                hub: hub,
                first: split.waiting.isEmpty,
                onOpen: onOpenSession,
              ),
            if (others != null && others > 0)
              _SectionHeader(title: '其他', count: others),
          ],
        );
      },
    );
  }
}

/// 段标题：「等你」「在跑」「其他」，右侧带数量。
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.count,
    this.first = false,
  });

  final String title;
  final int count;

  /// 最上面那一段：筛选条自己已经留了一点空，这里少留些。
  final bool first;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = qfliTokens(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(4, first ? 16 : 20, 4, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            title,
            style: theme.textTheme.titleLarge?.copyWith(
              color: tokens.ink,
              fontSize: 22,
              height: 1.27,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$count',
            style: theme.textTheme.titleMedium?.copyWith(
              color: tokens.mute,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

ProjectAvatar _avatarOf(
  HarnessSessionInfo session,
  Project? project,
  String name,
  double size,
) => ProjectAvatar(
  // 命中项目就用项目的头像，跟「其他」里那一行是同一个。
  projectId: project?.id ?? session.id,
  name: name,
  size: size,
  iconPath: project?.iconPath,
  projectPath: project?.path ?? session.cwd,
  language: project?.language,
  steps: loopStepsForSession(session.status),
);

String _titleOf(HarnessSessionInfo session) {
  final title = session.title.trim();
  return title.isEmpty ? '(未命名会话)' : title;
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
        _SectionHeader(title: '等你', count: sessions.length, first: true),
        for (final (index, session) in sessions.indexed)
          Padding(
            padding: EdgeInsets.only(
              bottom: index == sessions.length - 1 ? 0 : 8,
            ),
            child: _waitingCard(session, emphasized: index == 0),
          ),
      ],
    );
  }

  Widget _waitingCard(HarnessSessionInfo session, {required bool emphasized}) {
    final title = _titleOf(session);
    final projectLabel = activityProjectLabel(session, projects);
    final updatedAt = session.updatedAt;
    return KeyedSubtree(
      key: ValueKey('activity-waiting-${session.id}'),
      child: WaitingCard(
        title: title,
        kind: WaitingCardContentKind.options,
        density: WaitingCardDensity.phone,
        emphasized: emphasized,
        leading: _avatarOf(
          session,
          _projectOf(session, projects),
          projectLabel ?? title,
          50,
        ),
        body: projectLabel,
        status: harnessStatusLabel(session.status),
        trailing: updatedAt == null ? null : harnessRelativeTime(updatedAt),
        options: [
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
        ],
      ),
    );
  }
}

/// 「在跑」段：一整块，一行一个 RunningRow，行间留 2。
class _RunningSection extends StatelessWidget {
  const _RunningSection({
    required this.sessions,
    required this.projects,
    required this.hub,
    required this.first,
    this.onOpen,
  });

  final List<HarnessSessionInfo> sessions;
  final List<Project> projects;
  final HarnessHub hub;
  final bool first;
  final void Function(HarnessSessionInfo session)? onOpen;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('activity-running'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(title: '在跑', count: sessions.length, first: first),
        ClipRRect(
          borderRadius: QfliTokens.radiusAll,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, session) in sessions.indexed) ...[
                if (index > 0) const SizedBox(height: 2),
                _runningRow(session),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _runningRow(HarnessSessionInfo session) {
    final title = _titleOf(session);
    final projectLabel = activityProjectLabel(session, projects);
    final updatedAt = session.updatedAt;
    final elapsed = updatedAt == null
        ? null
        : DateTime.now().difference(updatedAt);
    final host = hub.hostById(session.hostId);
    final hostLabel = host?.label.trim() ?? '';
    return RunningRow(
      rowKey: session.id,
      title: title,
      status: session.status,
      avatar: _avatarOf(
        session,
        _projectOf(session, projects),
        projectLabel ?? title,
        44,
      ),
      projectLabel: projectLabel,
      elapsed: elapsed == null || elapsed.isNegative
          ? null
          : formatActivityElapsed(elapsed),
      hostLabel: hostLabel.isEmpty ? '本机' : hostLabel,
      hostSymbol: switch (host?.kind) {
        // 配对的另一台电脑；其余都在手上这台设备里跑。
        HarnessHostKind.remote => MaterialSymbols.computer,
        _ =>
          AppPaths.isDesktop
              ? MaterialSymbols.computer
              : MaterialSymbols.mobile,
      },
      directoryLabel: activityDirectoryLabel(session),
      updatedAt: updatedAt,
      onTap: onOpen == null ? null : () => onOpen!(session),
    );
  }
}

/// 格式化「已用时」为 `m:ss` 或 `h:mm`。
String formatActivityElapsed(Duration value) {
  String two(int n) => n.toString().padLeft(2, '0');
  final minutes = value.inMinutes % 60;
  if (value.inHours > 0) return '${value.inHours}:${two(minutes)}';
  return '$minutes:${two(value.inSeconds % 60)}';
}
