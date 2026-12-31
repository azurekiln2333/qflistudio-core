// Agents 面板里会话状态的统一说法与配色。
//
// 契约的 HarnessSessionStatus 只有一个来源，列表、会话视图和测试都从这里取
// 文案，避免三处各写一套。

import 'package:flutter/material.dart';

import '../../theme/qfli_tokens.dart';
import '../harness_host.dart';

/// 状态的中文说法。
String harnessStatusLabel(HarnessSessionStatus status) => switch (status) {
  HarnessSessionStatus.working => '运行中',
  HarnessSessionStatus.idle => '空闲',
  HarnessSessionStatus.done => '已完成',
  HarnessSessionStatus.blocked => '待确认',
  HarnessSessionStatus.exited => '已结束',
  HarnessSessionStatus.unknown => '未知',
};

/// 状态字的颜色，取自 design.md 的颜色表：在跑、等你、没过各用自己的字色，
/// 做完用普通字色（绿色只留给在跑），其余用弱化文字色。
Color harnessStatusColor(ColorScheme scheme, HarnessSessionStatus status) =>
    switch (status) {
      HarnessSessionStatus.working => scheme.primary,
      HarnessSessionStatus.blocked =>
        scheme.brightness == Brightness.dark
            ? const QfliTokens.dark().waitText
            : const QfliTokens.light().waitText,
      HarnessSessionStatus.exited => scheme.error,
      HarnessSessionStatus.done => scheme.onSurface,
      HarnessSessionStatus.idle => scheme.onSurfaceVariant,
      HarnessSessionStatus.unknown => scheme.onSurfaceVariant,
    };

/// 圆点取浅色这一套的图形色：等你、没过两个深浅相同，在跑就是薄荷本色。
const _dotTokens = QfliTokens.light();

/// 状态圆点配色。
///
/// 不随深浅主题变（裁定 R3）：同一个状态两边看着一样。在跑、等你、没过取自
/// design.md 的颜色表；空闲和做完表里没写，保持原来的灰和蓝。返回 null 表示
/// [HarnessSessionStatus.unknown]，界面改画空心圈。
Color? harnessStatusDotColor(HarnessSessionStatus status) => switch (status) {
  HarnessSessionStatus.blocked => _dotTokens.wait,
  HarnessSessionStatus.working => _dotTokens.running,
  HarnessSessionStatus.idle => const Color(0xFF9CA3AF),
  HarnessSessionStatus.done => const Color(0xFF3B82F6),
  HarnessSessionStatus.exited => _dotTokens.error,
  HarnessSessionStatus.unknown => null,
};

/// 圆点描边色。未知状态画空心圈，描边也用固定语义灰。
///
/// 固定语义色，不取主题色（裁定 R3）：深浅主题下同一个状态看不出区别。
Color harnessStatusDotBorderColor(
  ColorScheme scheme,
  HarnessSessionStatus status,
) => harnessStatusDotColor(status) ?? const Color(0xFF6B7280);

/// 一行状态标签：运行中转圈，其余只有文字。
///
/// 高度不到 24，按 design.md 不画底，只用字的颜色。
class HarnessStatusChip extends StatelessWidget {
  const HarnessStatusChip({
    super.key,
    required this.status,
    this.dense = false,
  });

  final HarnessSessionStatus status;

  /// 列表行里的紧凑版本：只占一行高度。
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = harnessStatusColor(scheme, status);
    final label = harnessStatusLabel(status);
    final spinner = status == HarnessSessionStatus.working;
    return Padding(
      key: ValueKey('harness-status-${status.name}'),
      padding: EdgeInsets.symmetric(
        horizontal: dense ? 6 : 8,
        vertical: dense ? 1 : 2,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (spinner) ...[
            SizedBox.square(
              dimension: dense ? 8 : 10,
              child: CircularProgressIndicator(strokeWidth: 1.6, color: color),
            ),
            SizedBox(width: dense ? 4 : 6),
          ],
          Text(
            label,
            style:
                (dense
                        ? theme.textTheme.labelSmall
                        : theme.textTheme.labelMedium)
                    ?.copyWith(color: color),
          ),
        ],
      ),
    );
  }
}

/// 相对时间：刚打开会话时给「刚刚」，更早给日期。
String harnessRelativeTime(DateTime time) {
  final delta = DateTime.now().difference(time);
  if (delta.inMinutes < 1) return '刚刚';
  if (delta.inHours < 1) return '${delta.inMinutes} 分钟前';
  if (delta.inDays < 1) return '${delta.inHours} 小时前';
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)}';
}
