import 'package:flutter/material.dart';

import '../harness/harness_host.dart';
import '../harness/hub/agents_index.dart';
import '../i18n/studio_localizations.dart';
import '../layout/breakpoints.dart';
import '../theme/qfli_tokens.dart';

/// 电脑右栏：进度卡、在哪跑、线上。
///
/// 1280+ 常驻 292 宽；1100–1280 收成右上角一个「4/6」按钮，点开是浮层。
/// 右栏内容本身用纯色，不叠玻璃。
///
/// 只放有真实数据的段。「当前任务」「在哪跑」由调用方按真实数据传入；
/// 没有数据时对应段直接不显示。「线上」这期没做，不渲染。
/// 头部是固定高 40 的一行：标题省略号截断，收起按钮在 200% 缩放下也不
/// 顶破行高。
class SideStack extends StatelessWidget {
  const SideStack({
    super.key,
    required this.visible,
    required this.onToggle,
    this.running = const [],
  });

  final bool visible;
  final VoidCallback onToggle;

  /// 正在跑的会话（真实 hub 行）。空列表时两段都不显示，只留空态卡。
  final List<AgentsIndexRow> running;

  static const ValueKey<String> stackKey = ValueKey<String>('side-stack');
  static const ValueKey<String> toggleKey = ValueKey<String>(
    'side-stack-toggle',
  );

  /// 在跑的会话（working 或 blocked 等人在看）。
  static List<AgentsIndexRow> runningOf(Iterable<AgentsIndexRow> rows) => [
    for (final row in rows)
      if (row.session.status == HarnessSessionStatus.working ||
          row.session.status == HarnessSessionStatus.blocked)
        row,
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l = StudioLocalizations.of(context);
    if (!visible) {
      return Align(
        alignment: Alignment.topRight,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: IconButton(
            key: toggleKey,
            tooltip: l.isEnglish ? 'Show side panel' : '显示右栏',
            onPressed: onToggle,
            icon: const Icon(Icons.view_sidebar_outlined),
          ),
        ),
      );
    }
    final runningRows = running;
    return Container(
      key: stackKey,
      width: Breakpoints.sideStackWidth,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(left: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 40,
            child: Row(
              children: [
                const SizedBox(width: 12),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      l.isEnglish ? 'Progress' : '进度',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: l.isEnglish ? 'Hide side panel' : '收起右栏',
                  onPressed: onToggle,
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                if (runningRows.isNotEmpty) ...[
                  _Card(
                    title: l.isEnglish ? 'Running' : '在跑',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final row in runningRows)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              row.session.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  _Card(
                    title: l.isEnglish ? 'Where it runs' : '在哪跑',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final row in runningRows)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              row.hostLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                      ],
                    ),
                  ),
                ] else
                  _Card(
                    title: l.isEnglish ? 'Progress' : '进度',
                    child: Text(
                      l.isEnglish ? 'No active task' : '没有正在做的事',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: QfliTokens.radiusAll,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}
