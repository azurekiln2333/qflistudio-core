// 电脑首页「等你」卡片区。规格：qflistudio-next 任务 12-26-workbench-ui
// design.md 第 15 条（用户 2026-12-28 已定）：每张卡宽 260–420，
// 一行放不下三张就放两张，其余换行，不许硬挤；没有等你的会话整块不显示。
//
// 数据只画 HarnessSessionInfo 真实字段：带环头像、标题、项目名、状态、
// 用时。成品画面、失败日志没有数据源，不画。没有会话时不占任何位置。
//
// 本组件只画「已经订阅并已报出」的数据：
// - 不主动订阅还没订阅的主机（不调 listenAll / ensureListening）；
// - 主机还没报的会话不画，也不编造项目名或状态；
// - 项目名只来自项目清单的真实路径匹配，匹配不到就不画项目名行。

import 'package:flutter/material.dart';

import '../harness/harness_host.dart';
import '../harness/hub/harness_hub.dart';
import '../harness/ui/hub_status.dart';
import '../models/project.dart';
import '../widgets/project_activity_sections.dart';
import '../widgets/project_avatar.dart';
import '../widgets/waiting_card.dart';
import '../widgets/workbench_tokens.dart';

/// 每张卡的最小宽度。design.md 第 15 条：260–420。
const double kDesktopWaitingCardMinWidth = 260;

/// 每张卡的最大宽度。design.md 第 15 条：260–420。
const double kDesktopWaitingCardMaxWidth = 420;

/// 卡片之间的间距。preview app.css .tri gap: 12px。
const double kDesktopWaitingCardGap = 12;

/// 电脑首页「等你」卡片区。
///
/// 跟随 [hub] 的通知重画；不主动订阅主机，所以只画「已经订阅并已报出」
/// 的数据。没有 blocked 会话时整块不显示（不占位）。
class DesktopWaitingRow extends StatelessWidget {
  const DesktopWaitingRow({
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

  /// 「去处理」：回到对应会话。为 null 时不提供该选项。
  final void Function(HarnessSessionInfo session)? onOpenSession;

  /// 「详情」：只看不回话。为 null 时不提供该选项。
  final void Function(HarnessSessionInfo session)? onOpenDetails;

  @override
  Widget build(BuildContext context) {
    // 只读取已订阅的主机，不额外发起远程连接。
    return AnimatedBuilder(
      animation: hub,
      builder: (context, _) {
        final byHost = <String, List<HarnessSessionInfo>>{
          for (final host in hub.hosts)
            if (hub.isListening(host.id)) host.id: hub.sessionsOf(host.id),
        };
        final waiting = splitProjectActivity(byHost).waiting;
        if (waiting.isEmpty) return const SizedBox.shrink();
        return LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            if (width <= 0 || !width.isFinite) return const SizedBox.shrink();
            final perRow = _cardsPerRow(width, waiting.length);
            final cardWidth = _cardWidth(width, perRow);
            return Wrap(
              key: const ValueKey('desktop-waiting-row'),
              spacing: kDesktopWaitingCardGap,
              runSpacing: kDesktopWaitingCardGap,
              children: [
                for (final session in waiting)
                  SizedBox(
                    key: ValueKey('desktop-waiting-${session.id}'),
                    width: cardWidth,
                    child: _WaitingCardTile(
                      session: session,
                      projects: projects,
                      onOpen: onOpenSession,
                      onDetails: onOpenDetails,
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  /// 每行能放几张：先放三张，放不下三张就两张，再不行就一张。
  /// 每张至少 260，加上间距。最后一张卡不足 260 时独占一行。
  static int _cardsPerRow(double width, int count) {
    const min = kDesktopWaitingCardMinWidth;
    const gap = kDesktopWaitingCardGap;
    var perRow = ((width + gap) / (min + gap)).floor();
    if (perRow < 1) perRow = 1;
    if (perRow > count) perRow = count;
    return perRow;
  }

  /// 每张卡的实际宽度：一行 perRow 张均分可用宽，夹在 260–420。
  static double _cardWidth(double width, int perRow) {
    const gap = kDesktopWaitingCardGap;
    final raw = (width - gap * (perRow - 1)) / perRow;
    return raw.clamp(kDesktopWaitingCardMinWidth, kDesktopWaitingCardMaxWidth);
  }
}

/// 一张「等你」卡：带环头像、标题、项目名与状态、用时，加两个真实选择。
class _WaitingCardTile extends StatelessWidget {
  const _WaitingCardTile({
    required this.session,
    required this.projects,
    this.onOpen,
    this.onDetails,
  });

  final HarnessSessionInfo session;
  final List<Project> projects;
  final void Function(HarnessSessionInfo session)? onOpen;
  final void Function(HarnessSessionInfo session)? onDetails;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = workbenchColors(context);
    final title = session.title.trim().isEmpty
        ? '(未命名会话)'
        : session.title.trim();
    final cwd = session.cwd?.trim();
    final matchedProject = cwd == null || cwd.isEmpty
        ? null
        : projectForCwd(cwd, projects);
    final projectLabel = activityProjectLabel(session, projects);
    final statusColor = switch (session.status) {
      HarnessSessionStatus.blocked => colors.waitText,
      HarnessSessionStatus.working => colors.runningText,
      HarnessSessionStatus.exited => colors.errorText,
      _ => theme.colorScheme.onSurfaceVariant,
    };
    final statusLabel = harnessStatusLabel(session.status);
    final updatedAt = session.updatedAt;

    final subtitle = <String>[
      if (projectLabel != null) projectLabel,
      statusLabel,
    ].join('，');

    return WaitingCard(
      title: title,
      kind: WaitingCardContentKind.options,
      leading: ProjectAvatar(
        projectId: matchedProject?.id ?? session.id,
        name: matchedProject?.name ?? title,
        size: 36,
        steps: _waitingSteps(session.status),
        iconPath: matchedProject?.iconPath,
        projectPath: matchedProject?.path,
        language: matchedProject?.language,
      ),
      body: subtitle,
      trailing: updatedAt == null ? null : harnessRelativeTime(updatedAt),
      statusColor: statusColor,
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
    );
  }

  /// 等你卡的环：停在「试用」槽位等待。其余槽位未到达。
  static List<StepStatus> _waitingSteps(HarnessSessionStatus status) {
    final steps = List<StepStatus>.filled(
      RingGeometry.count,
      StepStatus.pending,
    );
    steps[LoopStep.tryout.index] = switch (status) {
      HarnessSessionStatus.blocked => StepStatus.waiting,
      HarnessSessionStatus.working => StepStatus.running,
      HarnessSessionStatus.exited => StepStatus.failed,
      _ => StepStatus.pending,
    };
    return steps;
  }
}
