import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../harness/agent_status_order.dart';
import '../harness/harness_host.dart';
import '../harness/hub/harness_hub.dart';
import '../harness/ui/hub_session_view.dart';
import '../harness/ui/hub_status.dart';
import '../i18n/studio_localizations.dart';
import '../models/project.dart';
import '../theme/qfli_tokens.dart';
import '../widgets/material_symbols.dart';

/// 项目态右栏的「本项目 Agent」卡主体：只列当前项目的会话。
///
/// 归属判定：会话 `cwd` 落在项目目录内（含等于项目根）。排序复用
/// [orderSessionsByStatus]（工作中 > 等你 > 空闲 > 已结束，组内按最近
/// 活动）。每行：状态点 + 名称 + 一行最近动态（状态文案，有 updatedAt
/// 再加相对时间）。空项目显示一句「这个项目还没有 Agent」，新建入口由
/// 外层有现成动作时经 [onNewSession] 传入，没有就不显示按钮。
class SideProjectAgentsCard extends StatelessWidget {
  const SideProjectAgentsCard({
    super.key,
    required this.project,
    required this.hub,
    required this.bounded,
    required this.onOpenSession,
    this.onNewSession,
  });

  final Project project;

  /// 会话来源。null 时按空列表处理（与「不放 Agents」的老行为兼容：
  /// 没接 hub 的宿主只显示空状态）。
  final HarnessHub? hub;

  /// 有界高度（外层已分上限）：内容超上限在卡内滚动。
  final bool bounded;

  /// 点一行：右栏原地切成对话态。
  final ValueChanged<HarnessSessionInfo> onOpenSession;

  /// 「新建 Agent」入口；没有现成入口时为 null，不渲染按钮。
  final VoidCallback? onNewSession;

  /// 当前项目名下的会话，按统一规则排序。
  static List<HarnessSessionInfo> sessionsOf(
    HarnessHub? hub,
    Project project,
  ) {
    final sessions = hub?.allSessions ?? const <HarnessSessionInfo>[];
    return orderSessionsByStatus(
      sessions.where((session) {
        final cwd = session.cwd;
        if (cwd == null || cwd.isEmpty) return false;
        return p.equals(cwd, project.path) ||
            p.isWithin(project.path, cwd);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = theme.extension<QfliTokens>();
    final mute = tokens?.mute ?? theme.colorScheme.onSurfaceVariant;
    final l = StudioLocalizations.of(context);
    final sessions = sessionsOf(hub, project);
    if (sessions.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            l.isEnglish ? 'No agents on this project yet' : '这个项目还没有 Agent',
            style: theme.textTheme.bodySmall?.copyWith(color: mute),
          ),
          if (onNewSession != null) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              key: const ValueKey('side-project-agents-new'),
              onPressed: onNewSession,
              icon: const SymbolIcon(MaterialSymbols.add, size: 16),
              label: Text(l.isEnglish ? 'New agent' : '新建 Agent'),
            ),
          ],
        ],
      );
    }
    return ListView(
      padding: EdgeInsets.zero,
      shrinkWrap: true,
      physics: bounded ? null : const NeverScrollableScrollPhysics(),
      children: [
        for (var i = 0; i < sessions.length; i++) ...[
          if (i > 0) const SizedBox(height: 4),
          _AgentRow(
            session: sessions[i],
            onTap: () => onOpenSession(sessions[i]),
          ),
        ],
      ],
    );
  }
}

/// 卡内一行会话：状态点 + 名称 + 一行最近动态。
class _AgentRow extends StatelessWidget {
  const _AgentRow({required this.session, required this.onTap});

  final HarnessSessionInfo session;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = theme.extension<QfliTokens>();
    final mute = tokens?.mute ?? theme.colorScheme.onSurfaceVariant;
    final l = StudioLocalizations.of(context);
    final updated = session.updatedAt;
    final subtitle = updated == null
        ? harnessStatusLabel(session.status)
        : '${harnessStatusLabel(session.status)} · ${_elapsed(l, updated)}';
    return InkWell(
      key: ValueKey('side-project-agent-${session.id}'),
      borderRadius: QfliTokens.radiusAll,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: harnessStatusDotColor(session.status) ?? mute,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    session.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens?.ink,
                      fontSize: 13.5,
                    ),
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: mute,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 最近动态的相对时间：与项目表一致用 m:ss / h:mm 之前的粗粒度文案，
  /// 这里按分钟/小时/天收敛，不引入新格式。
  static String _elapsed(StudioLocalizations l, DateTime updated) {
    final diff = DateTime.now().difference(updated);
    if (diff.isNegative || diff.inMinutes < 1) {
      return l.isEnglish ? 'just now' : '刚刚';
    }
    if (diff.inHours < 1) {
      return l.isEnglish
          ? '${diff.inMinutes} min ago'
          : '${diff.inMinutes} 分钟前';
    }
    if (diff.inDays < 1) {
      return l.isEnglish ? '${diff.inHours} h ago' : '${diff.inHours} 小时前';
    }
    return l.isEnglish ? '${diff.inDays} d ago' : '${diff.inDays} 天前';
  }
}

/// 项目态右栏的对话态：顶行返回 / 会话胶囊横排切换 / 放大到中间，主体是
/// 全仓统一的 [HubSessionView]（结构化时间线 + ComposerCard 输入框）。
///
/// 胶囊横排只列当前项目的会话（与卡同源同序），点胶囊切换
/// [onSelectSession]；「← 项目」返回卡片态（[onBack]，把选中置 null）；
/// ⤢ 放大经 [onExpand] 接到主区已有的打开会话入口，没有就不渲染。
class SideProjectSessionPane extends StatelessWidget {
  const SideProjectSessionPane({
    super.key,
    required this.project,
    required this.hub,
    required this.session,
    required this.onSelectSession,
    required this.onBack,
    this.onExpand,
  });

  final Project project;
  final HarnessHub hub;
  final HarnessSessionInfo session;
  final ValueChanged<HarnessSessionInfo> onSelectSession;
  final VoidCallback onBack;

  /// 放大到主区。找不到现成入口时传 null，不渲染按钮（报告里说明）。
  final ValueChanged<HarnessSessionInfo>? onExpand;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = theme.extension<QfliTokens>();
    final mute = tokens?.mute ?? theme.colorScheme.onSurfaceVariant;
    final l = StudioLocalizations.of(context);
    final sessions = SideProjectAgentsCard.sessionsOf(hub, project);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 32,
          child: Row(
            children: [
              InkWell(
                key: const ValueKey('side-session-back'),
                borderRadius: QfliTokens.radiusAll,
                onTap: onBack,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SymbolIcon(
                        MaterialSymbols.arrowBack,
                        size: 16,
                        color: mute,
                      ),
                      const SizedBox(width: 2),
                      Text(
                        l.isEnglish ? 'Project' : '项目',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: mute,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.zero,
                  children: [
                    for (final entry in sessions)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: ChoiceChip(
                          key: ValueKey('side-session-chip-${entry.id}'),
                          selected: entry.id == session.id,
                          onSelected: (_) => onSelectSession(entry),
                          label: Text(
                            entry.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          visualDensity: VisualDensity.compact,
                          labelStyle: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (onExpand != null)
                SizedBox(
                  width: 28,
                  height: 28,
                  child: IconButton(
                    key: const ValueKey('side-session-expand'),
                    tooltip: l.isEnglish ? 'Open in center' : '放大到中间',
                    onPressed: () => onExpand!(session),
                    padding: EdgeInsets.zero,
                    iconSize: 16,
                    color: mute,
                    icon: const SymbolIcon(MaterialSymbols.openInNew),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: HubSessionView(
            key: ValueKey('side-session-view-${session.id}'),
            hub: hub,
            session: session,
            // 嵌进窄右栏：隐藏它自己的返回/关闭与大标题，外层顶行负责。
            compact: true,
            embedded: true,
            onClose: onBack,
          ),
        ),
      ],
    );
  }
}
