// 进度卡：跑一个需求时，列表里那一条只放这个。规格：qflistudio-next
// 任务 12-26-workbench-ui design.md § 核心组件 5、screens.md 手机首页
// 「在跑 · 需求」（用户 2026-12-26 已定）。
//
// 卡片内容：需求目标（一行）、五步条（R7）、当前步名与相对时间、动作。
// 进度卡不可点开；点项目行进项目。卡上动作只有「停」（在跑）或
// 「看结果」（试用/合并完成后）。
//
// 只读：卡只负责展示与发出动作回调，不修改任务状态。停 / 看结果的
// 效果由调用方处理。

import 'package:flutter/material.dart';

import 'loop_steps.dart';
import 'pressable_scale.dart';
import 'project_avatar.dart';
import 'workbench_tokens.dart';
import '../theme/qfli_tokens.dart';

/// 进度卡。
class PlanCard extends StatelessWidget {
  const PlanCard({
    super.key,
    required this.goal,
    required this.steps,
    required this.currentStepLabel,
    required this.elapsedLabel,
    this.repaint,
    this.running = true,
    this.onStop,
    this.onViewResult,
    this.maxWidth = 560,
  });

  /// 需求目标，一行省略。
  final String goal;

  /// 五个工步的状态，按 [LoopStep] 顺序。
  final List<StepStatus> steps;

  /// 当前步名与状态字（「在跑 · 构建」「等你试试」）。
  final String currentStepLabel;

  /// 相对时间（「2 分钟」「1 小时」）。由调用方格式化。
  final String elapsedLabel;

  /// 五步条的呼吸相位驱动。
  final Animation<double>? repaint;

  /// 是否仍在跑。true 显示「停」，false 显示「看结果」。
  final bool running;

  /// 停：取消当前需求。
  final VoidCallback? onStop;

  /// 看结果：跳到试用 / 合并详情。
  final VoidCallback? onViewResult;

  /// 卡片最大宽度。手机整行宽。
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = workbenchColors(context);

    return PressableScale(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Card(
          key: const ValueKey('plan-card'),
          margin: EdgeInsets.zero,
          elevation: 0,
          color: scheme.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: QfliTokens.radiusAll,
            side: BorderSide(color: qfliTokens(context).line),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  goal,
                  key: const ValueKey('plan-card-goal'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 10),
                LoopSteps(steps: steps, repaint: repaint, compact: true),
                const SizedBox(height: 8),
                LayoutBuilder(
                  builder: (context, constraints) {
                    // 文字预留一个按钮位：够宽时与按钮同行，200% 窄屏下
                    // 文字省略、按钮掉到下一行（design.md「卡片按钮上下排」）。
                    final textMaxWidth = (constraints.maxWidth - 96).clamp(
                      0.0,
                      double.infinity,
                    );
                    return Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      alignment: WrapAlignment.start,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: textMaxWidth),
                          child: Text(
                            '$currentStepLabel · $elapsedLabel',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        if (running && onStop != null)
                          TextButton(
                            key: const ValueKey('plan-card-stop'),
                            onPressed: onStop,
                            child: Text(
                              '停',
                              style: TextStyle(color: colors.errorText),
                            ),
                          )
                        else if (!running && onViewResult != null)
                          FilledButton.tonal(
                            key: const ValueKey('plan-card-view-result'),
                            onPressed: onViewResult,
                            child: const Text('看结果'),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
