// 五步条：项目到哪一步了，用五个小条讲清。规格：qflistudio-next
// 任务 12-26-workbench-ui design.md § 核心组件 4、components.md R7
// （用户 2026-12-26 已定）。
//
// 只出现两处：「等你」分组标题下、详情页头部。共用一个实现。
// 每步是一段小条（圆角矩形，不是胶囊），颜色与五段环一致：
// 完成=主色，进行中=主色呼吸（或由调度者停呼吸），等待=waitFill，
// 没过=errorFill，未到达=track。步名只字在条下方。
// 不画对号图标，不进内容层。

import 'package:flutter/material.dart';

import '../theme/qfli_tokens.dart';
import 'project_avatar.dart';
import 'workbench_tokens.dart';

/// 五步条。
class LoopSteps extends StatelessWidget {
  const LoopSteps({
    super.key,
    required this.steps,
    this.repaint,
    this.compact = false,
  });

  /// 五个工步的状态，按 [LoopStep] 顺序。
  final List<StepStatus> steps;

  /// 进行中那段的呼吸相位驱动。null 时恒为实色。
  final Animation<double>? repaint;

  /// 紧凑版（列表用）：高度减半，步名省略为单字。
  final bool compact;

  /// 五步名字。
  static const List<String> stepNames = ['需求', '改代码', '构建', '试用', '合并'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = workbenchColors(context);
    assert(steps.length == RingGeometry.count, 'steps 必须有 5 段');
    // 减弱动态效果时进行中那段实色不闪（design.md「正在做的那段环：
    // 减弱 = 实色，不闪」）。
    final effectivePhase = MediaQuery.disableAnimationsOf(context)
        ? null
        : repaint;

    final row = Row(
      key: const ValueKey('loop-steps'),
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < RingGeometry.count; i++) ...[
          if (i > 0) const SizedBox(width: 4),
          Flexible(
            child: _StepBar(
              name: stepNames[i],
              status: steps[i],
              color: _colorFor(steps[i], colors),
              compact: compact,
              textStyle: theme.textTheme.labelSmall,
              phase: effectivePhase,
            ),
          ),
        ],
      ],
    );
    // 读屏：非紧凑版步名是文字，本身可读；紧凑版只剩色块，合并为一条
    // 「当前在 某步」的语义。
    if (!compact) return row;
    final currentIndex = steps.indexWhere(
      (s) => s == StepStatus.running || s == StepStatus.waiting,
    );
    final semanticLabel = currentIndex >= 0
        ? '进度：当前在${stepNames[currentIndex]}'
        : '进度';
    return Semantics(container: true, label: semanticLabel, child: row);
  }

  Color _colorFor(StepStatus status, WorkbenchColors colors) =>
      switch (status) {
        StepStatus.done || StepStatus.running => colors.brandGraphic,
        StepStatus.waiting => colors.waitFill,
        StepStatus.failed => colors.errorFill,
        StepStatus.pending => colors.track,
      };
}

class _StepBar extends StatelessWidget {
  const _StepBar({
    required this.name,
    required this.status,
    required this.color,
    required this.compact,
    required this.textStyle,
    required this.phase,
  });

  final String name;
  final StepStatus status;
  final Color color;
  final bool compact;
  final TextStyle? textStyle;
  final Animation<double>? phase;

  @override
  Widget build(BuildContext context) {
    final running = status == StepStatus.running;
    final bar = AnimatedBuilder(
      animation: phase ?? const AlwaysStoppedAnimation(0),
      builder: (context, _) {
        final effectiveColor = running && phase != null
            ? color.withValues(alpha: RingGeometry.opacityAt(phase!.value))
            : color;
        // Flutter 将圆角限制到线条半高。
        final barHeight = compact ? 4.0 : 6.0;
        return Container(
          key: ValueKey('loop-step-bar-$name'),
          width: compact ? 18 : 28,
          height: barHeight,
          decoration: BoxDecoration(
            color: effectiveColor,
            borderRadius: QfliTokens.radiusAll,
          ),
        );
      },
    );
    if (compact) return bar;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        bar,
        const SizedBox(height: 2),
        Text(
          name,
          textAlign: TextAlign.center,
          style: textStyle?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
