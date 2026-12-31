// 在跑行：一件事正在跑时，列表里那一条只放这个。规格：qflistudio-next
// 任务 12-26-workbench-ui components.md「在跑行 RunningRow」、
// design.md § 用词表「在跑」（用户 2026-12-26 已定）。
//
// 状态与文案复用 hub_status.dart：在改 / 构建 / 排队 / 停在存好的地方 /
// 断线，由 HarnessSessionStatus 与 detail 共同表达：
// - 在改：status = working，detail 给「正在改 文件名」
// - 构建：status = working，detail 给「GitHub 正在构建」
// - 排队：status = idle，detail 给「排队」
// - 停在存好的地方：status = idle，detail 给「停在存好的地方」
// - 断线：status = exited，detail 给「断线」
//
// 组件只做展示与发出回调，不新增重试、排队或会话业务逻辑。停 / 重连 /
// 打开详情的效果由调用方处理。
//
// 结构（手机）：状态圆点 | 标题（一行）| 副标题（host · 目录 · 时间）|
// 状态字 | 动作按钮。电脑端行高 32，手机 48，与 ProjectRow 一致。

import 'package:flutter/material.dart';

import '../harness/harness_host.dart';
import '../harness/ui/hub_status.dart';
import '../theme/qfli_tokens.dart';
import 'material_symbols.dart';
import 'pressable_scale.dart';
import 'project_row.dart';
import 'workbench_tokens.dart';

/// 在跑行。
class RunningRow extends StatelessWidget {
  const RunningRow({
    super.key,
    required this.rowKey,
    required this.title,
    required this.status,
    this.detail,
    this.hostLabel,
    this.directoryLabel,
    this.updatedAt,
    this.dense = false,
    this.onTap,
    this.onStop,
    this.onReconnect,
    this.onDetails,
    this.avatar,
    this.projectLabel,
    this.elapsed,
    this.hostSymbol = MaterialSymbols.computer,
  });

  /// 行键：状态圆点与详情按钮的键都带上它，避免跨行重复。
  final String rowKey;

  /// 标题：一件事的一句话。
  final String title;

  /// 会话状态：决定圆点颜色与默认状态字。
  final HarnessSessionStatus status;

  /// 状态补充说明：「正在改 文件名」「GitHub 正在构建」「排队」
  /// 「停在存好的地方」「断线」。缺省用 harnessStatusLabel。
  final String? detail;

  /// 主机标签（「这台电脑」「GitHub」）。
  final String? hostLabel;

  /// 目录标签（basename）。
  final String? directoryLabel;

  /// 最近更新时间：副标题里给相对时间。
  final DateTime? updatedAt;

  /// 项目头像。给了就画成首页「在跑」那种行：头像、项目名、正在做的事和
  /// 用时，行尾是在哪台机器的图标；[hostLabel] 变成图标的说明。
  final Widget? avatar;

  /// 首页行：项目名。null 时用 [title] 当名字，第二行写状态字。
  final String? projectLabel;

  /// 首页行：已经跑了多久，写好的「1:40」。
  final String? elapsed;

  /// 首页行：行尾的机器图标，[MaterialSymbols] 里的名字。
  final String hostSymbol;

  /// 紧凑行高（电脑端侧栏 32；默认手机 48）。
  final bool dense;

  /// 点击行：打开这件事的详情。
  final VoidCallback? onTap;

  /// 停：取消当前在跑的事。working 时显示。
  final VoidCallback? onStop;

  /// 重连：断线后重新连上。exited 时显示。
  final VoidCallback? onReconnect;

  /// 详情：打开会话详情。始终显示（若提供）。
  final VoidCallback? onDetails;

  Widget _homeRow(BuildContext context, Widget avatar) {
    final theme = Theme.of(context);
    final tokens = qfliTokens(context);
    const metrics = ProjectRowMetrics.home;
    final host = hostLabel;
    return PressableScale(
      child: Material(
        key: ValueKey('running-row-$rowKey'),
        color: tokens.card,
        child: InkWell(
          onTap: onTap,
          overlayColor: workbenchColors(context).stateLayerOverlay,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: ProjectRow.minRowHeight,
            ),
            child: Padding(
              padding: metrics.padding,
              child: Row(
                children: [
                  ExcludeSemantics(child: avatar),
                  SizedBox(width: metrics.avatarGap),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          projectLabel ?? title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall
                              ?.copyWith(color: tokens.ink)
                              .merge(metrics.nameStyle),
                        ),
                        SizedBox(height: metrics.textGap),
                        _doing(theme, tokens, metrics),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 44,
                    child: Center(
                      child: host == null
                          ? null
                          : Tooltip(
                              message: host,
                              child: SymbolIcon(
                                hostSymbol,
                                key: ValueKey('running-row-host-$rowKey'),
                                size: 20,
                                color: tokens.mute,
                              ),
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

  /// 首页行第二行：正在做的事，后面跟用时。事情太长时截事情，用时总在。
  Widget _doing(
    ThemeData theme,
    QfliTokens tokens,
    ProjectRowMetrics metrics,
  ) {
    final style = theme.textTheme.bodySmall
        ?.copyWith(color: tokens.runningText)
        .merge(metrics.statusStyle);
    final elapsed = this.elapsed;
    return Row(
      children: [
        Flexible(
          child: Text(
            projectLabel == null ? detail ?? harnessStatusLabel(status) : title,
            key: ValueKey('running-row-subtitle-$rowKey'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
        if (elapsed != null) ...[
          const SizedBox(width: 7),
          Text(
            elapsed,
            key: ValueKey('running-row-elapsed-$rowKey'),
            maxLines: 1,
            style: style?.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final avatar = this.avatar;
    if (avatar != null) return _homeRow(context, avatar);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final height = dense ? 32.0 : 48.0;
    final statusText = detail ?? harnessStatusLabel(status);
    final subtitleParts = <String>[
      if (hostLabel != null) hostLabel!,
      if (directoryLabel != null) directoryLabel!,
      if (updatedAt != null) harnessRelativeTime(updatedAt!),
    ];
    final subtitle = subtitleParts.join(' · ');

    return PressableScale(
      child: Material(
        key: ValueKey('running-row-$rowKey'),
        color: scheme.surfaceContainerLow,
        child: InkWell(
          onTap: onTap,
          mouseCursor: onTap == null
              ? SystemMouseCursors.basic
              : SystemMouseCursors.click,
          // 按下 / 悬停底色来自唯一 QfliTokens.ink（经 stateLayerOverlay）。
          overlayColor: workbenchColors(context).stateLayerOverlay,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: height),
            child: Padding(
              padding: EdgeInsets.only(left: dense ? 10 : 12, right: 4),
              child: Row(
                children: [
                  _StatusDot(status: status, label: statusText, rowKey: rowKey),
                  SizedBox(width: dense ? 8 : 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: dense
                              ? theme.textTheme.bodySmall
                              : theme.textTheme.titleSmall,
                        ),
                        if (subtitle.isNotEmpty)
                          Text(
                            subtitle,
                            key: ValueKey('running-row-subtitle-$rowKey'),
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
                      statusText,
                      key: ValueKey('running-row-status-$rowKey'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: harnessStatusColor(scheme, status),
                      ),
                    ),
                  ),
                  if (status == HarnessSessionStatus.working && onStop != null)
                    IconButton(
                      key: ValueKey('running-row-stop-$rowKey'),
                      tooltip: '停',
                      constraints: BoxConstraints.tightFor(
                        width: height,
                        height: height,
                      ),
                      padding: EdgeInsets.zero,
                      icon: Icon(
                        Icons.stop_circle_outlined,
                        size: dense ? 16 : 20,
                        color: workbenchColors(context).errorText,
                      ),
                      onPressed: onStop,
                    )
                  else if (status == HarnessSessionStatus.exited &&
                      onReconnect != null)
                    IconButton(
                      key: ValueKey('running-row-reconnect-$rowKey'),
                      tooltip: '重连',
                      constraints: BoxConstraints.tightFor(
                        width: height,
                        height: height,
                      ),
                      padding: EdgeInsets.zero,
                      icon: Icon(
                        Icons.refresh,
                        size: dense ? 16 : 20,
                        color: scheme.primary,
                      ),
                      onPressed: onReconnect,
                    ),
                  if (onDetails != null)
                    IconButton(
                      key: ValueKey('running-row-details-$rowKey'),
                      tooltip: '详情',
                      constraints: BoxConstraints.tightFor(
                        width: height,
                        height: height,
                      ),
                      padding: EdgeInsets.zero,
                      icon: Icon(
                        Icons.info_outline,
                        size: dense ? 16 : 20,
                        color: scheme.onSurfaceVariant,
                      ),
                      onPressed: onDetails,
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

/// 状态圆点。视觉与 home_agents_tab.dart 的 _StatusDot 一致：10px 圆点，
/// 颜色取自 hub_status.dart 的固定语义色，unknown 画空心圈。
class _StatusDot extends StatelessWidget {
  const _StatusDot({
    required this.status,
    required this.label,
    required this.rowKey,
  });

  final HarnessSessionStatus status;
  final String label;
  final String rowKey;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      label: label,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: Container(
          key: ValueKey('running-row-dot-$rowKey'),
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
