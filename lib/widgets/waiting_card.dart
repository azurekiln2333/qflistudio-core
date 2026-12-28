// 等你卡：项目停下来等你时，列表里那一条只放这个。规格：
// qflistudio-next 任务 12-26-workbench-ui design.md § 核心组件 3、
// screens.md 等你条（用户 2026-12-26 已定）。
//
// 一张卡讲清三件事：什么在等（标签）、看什么（缩略内容）、怎么选（操作区）。
// 内容只有三种：画面（截图）、选项、失败日志。
//
// 状态：
// - waiting（等试/等选/没过）：主按钮亮色，其余次色；不转圈、不自己闪。
// - processing（处理中）：按钮全部置灰，主按钮变「处理中…」。
// - undoing（撤销倒计时）：合并撤销窗口 6 秒，内容收拢为一条倒计时，
//   主按钮变「撤销（N）」。
//
// 手机宽度整行宽；更宽时最长 560，跟在详情栏对齐。东西放不下时，
// 操作区整体移到内容下面，按钮不许变小、不许横滚。

import 'package:flutter/material.dart';

import 'pressable_scale.dart';
import 'workbench_tokens.dart';
import '../theme/qfli_tokens.dart';

/// 等你卡的状态。
enum WaitingCardState {
  /// 等待中：等试、等选、没过共用。主按钮亮色。
  waiting,

  /// 处理中：用户已选择，系统正在执行。按钮置灰。
  processing,

  /// 撤销倒计时：合并后的 6 秒窗口。
  undoing,
}

/// 等你卡的内容种类。
enum WaitingCardContentKind {
  /// 画面：截图或「没法自动出图」。
  screenshot,

  /// 选项：方向、分支策略等。
  options,

  /// 失败日志：关键几行 + 展开全文。
  failureLog,
}

/// 一个可选项。
class WaitingCardOption {
  const WaitingCardOption({required this.label, required this.onTap});

  /// 选项文字。
  final String label;

  /// 选择此选项。
  final VoidCallback onTap;
}

/// 等你卡。
class WaitingCard extends StatelessWidget {
  const WaitingCard({
    super.key,
    required this.title,
    required this.kind,
    this.state = WaitingCardState.waiting,
    this.body,
    this.screenshot,
    this.options = const [],
    this.failureLines = const [],
    this.onExpandFailure,
    this.undoSeconds,
    this.onUndo,
    this.onPrimary,
    this.primaryLabel,
    this.onSecondary,
    this.secondaryLabel,
    this.maxWidth = 560,
    this.leading,
    this.trailing,
    this.statusColor,
  });

  /// 等你什么：「等你试试」「选个方向」「构建没过」。
  final String title;

  /// 内容种类。
  final WaitingCardContentKind kind;

  /// 状态。
  final WaitingCardState state;

  /// 内容区的补充说明（可选）。
  final String? body;

  /// 画面内容（kind == screenshot）。由调用方提供截图 widget 或
  /// 「没法自动出图」占位。
  final Widget? screenshot;

  /// 选项列表（kind == options）。
  final List<WaitingCardOption> options;

  /// 失败日志关键几行（kind == failureLog）。
  final List<String> failureLines;

  /// 展开失败日志全文（kind == failureLog）。
  final VoidCallback? onExpandFailure;

  /// 撤销剩余秒数（state == undoing）。合并撤销窗口固定 6 秒。
  final int? undoSeconds;

  /// 撤销回调（state == undoing）。
  final VoidCallback? onUndo;

  /// 主操作（「点对了」「重新构建」「确定」）。等试卡默认「点对了」。
  final VoidCallback? onPrimary;

  /// 主操作文字。缺省按内容种类取。
  final String? primaryLabel;

  /// 次操作（「先看构建」「放后台」等）。
  final VoidCallback? onSecondary;

  /// 次操作文字。
  final String? secondaryLabel;

  /// 卡片最大宽度。手机整行宽。
  final double maxWidth;

  /// 标题行左侧的前置件（可选）。等你卡片区放带环头像。
  final Widget? leading;

  /// 标题行右侧的尾件（可选）。等你卡片区放相对时间。
  final String? trailing;

  /// 内容区状态字的颜色（可选）。缺省用 onSurfaceVariant。
  /// 等你卡片区用 waitText / runningText / errorText。
  final Color? statusColor;

  /// 撤销窗口秒数。
  static const int undoWindowSeconds = 6;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = workbenchColors(context);
    final enabled = state == WaitingCardState.waiting;

    return PressableScale(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Card(
          key: const ValueKey('waiting-card'),
          margin: EdgeInsets.zero,
          elevation: 0,
          color: scheme.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: QfliTokens.radiusAll,
            side: BorderSide(color: qfliTokens(context).line),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                child: Row(
                  children: [
                    if (leading != null) ...[
                      leading!,
                      const SizedBox(width: 10),
                    ] else ...[
                      Icon(
                        state == WaitingCardState.undoing
                            ? Icons.history
                            : Icons.hourglass_top_outlined,
                        size: 16,
                        color: colors.waitText,
                      ),
                      const SizedBox(width: 6),
                    ],
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge,
                      ),
                    ),
                    if (trailing != null) ...[
                      const SizedBox(width: 8),
                      Text(
                        trailing!,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (state == WaitingCardState.undoing)
                      _UndoBody(seconds: undoSeconds ?? undoWindowSeconds)
                    else ...[
                      if (kind == WaitingCardContentKind.screenshot &&
                          screenshot != null)
                        ClipRRect(
                          borderRadius: QfliTokens.radiusAll,
                          child: screenshot,
                        ),
                      if (kind == WaitingCardContentKind.failureLog) ...[
                        for (final line in failureLines)
                          Text(
                            line,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                              fontFamily: 'monospace',
                            ),
                          ),
                        if (onExpandFailure != null)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton(
                              onPressed: enabled ? onExpandFailure : null,
                              child: const Text('展开全文'),
                            ),
                          ),
                      ],
                      if (kind == WaitingCardContentKind.options &&
                          options.isNotEmpty)
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final option in options)
                              FilledButton.tonal(
                                onPressed: enabled ? option.onTap : null,
                                child: Text(option.label),
                              ),
                          ],
                        ),
                      if (body != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            body!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: statusColor ?? scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      if (onSecondary != null || onPrimary != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.end,
                            children: [
                              if (onSecondary != null && secondaryLabel != null)
                                OutlinedButton(
                                  onPressed: enabled ? onSecondary : null,
                                  child: Text(secondaryLabel!),
                                ),
                              if (onPrimary != null)
                                FilledButton(
                                  onPressed: enabled ? onPrimary : null,
                                  child: Text(
                                    state == WaitingCardState.processing
                                        ? '处理中…'
                                        : (primaryLabel ??
                                              _defaultPrimaryLabel),
                                  ),
                                ),
                            ],
                          ),
                        ),
                    ],
                    if (state == WaitingCardState.undoing)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Wrap(
                          spacing: 8,
                          alignment: WrapAlignment.end,
                          children: [
                            FilledButton(
                              key: const ValueKey('waiting-card-undo'),
                              onPressed: onUndo,
                              child: Text(
                                '撤销（${undoSeconds ?? undoWindowSeconds}）',
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String get _defaultPrimaryLabel => switch (kind) {
    WaitingCardContentKind.screenshot => '点对了',
    WaitingCardContentKind.options => '确定',
    WaitingCardContentKind.failureLog => '重新构建',
  };
}

class _UndoBody extends StatelessWidget {
  const _UndoBody({required this.seconds});

  final int seconds;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      '合并完成，$seconds 秒内可撤销',
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}
