import 'package:flutter/material.dart';

import '../theme/qfli_tokens.dart';
import 'pressable_scale.dart';
import 'project_avatar.dart';
import 'workbench_tokens.dart';

/// ProjectRow 的一个行级操作。与旧 ProjectCardAction 的八个动作一一对应，
/// 由父级把回调接进来；本组件不持有业务逻辑。
@immutable
class ProjectRowAction {
  const ProjectRowAction({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;

  /// null 表示该项当前不可用（按钮禁用）。
  final VoidCallback? onTap;
}

/// 项目行的尺寸。
@immutable
class ProjectRowMetrics {
  const ProjectRowMetrics({
    required this.avatarSize,
    required this.avatarGap,
    required this.padding,
    required this.textGap,
    this.nameStyle,
    this.statusStyle,
  });

  /// 默认尺寸。
  static const standard = ProjectRowMetrics(
    avatarSize: 40,
    avatarGap: 16,
    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    textGap: 4,
  );

  /// 手机首页：头像 44、名字 16、第二行 14（preview .rw）。行尾图标自己带
  /// 点按留白，所以右边只留 6。
  static const home = ProjectRowMetrics(
    avatarSize: 44,
    avatarGap: 14,
    padding: EdgeInsets.fromLTRB(14, 10, 6, 10),
    textGap: 1,
    nameStyle: TextStyle(
      fontSize: 16,
      height: 1.45,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
    ),
    statusStyle: TextStyle(fontSize: 14, height: 1.4),
  );

  final double avatarSize;
  final double avatarGap;
  final EdgeInsets padding;
  final double textGap;

  /// 叠在主题字样上的名字、第二行字样。null 用主题原样。
  final TextStyle? nameStyle;
  final TextStyle? statusStyle;
}

/// 项目行。
///
/// 三个内容态由调用方给的数据决定，组件内部不派生：
///   - 空 / 静态：[steps] 为 null、[downloadProgress] 为 null。
///   - 运行：[steps] 非空（环出现）。
///   - 失败：[steps] 里含 [StepStatus.failed]（环的红段）。
class ProjectRow extends StatelessWidget {
  const ProjectRow({
    super.key,
    required this.projectId,
    required this.name,
    required this.statusLabel,
    this.steps,
    this.downloadProgress,
    this.pulseRepaint,
    this.selected = false,
    this.dense = false,
    this.onTap,
    this.onLongPress,
    this.trailing,
    this.actions,
    this.onActionSelected,
    this.subtitle,
    this.leading,
    this.nameKey,
    this.iconPath,
    this.projectPath,
    this.iconImage,
    this.language,
    this.nameTrailing,
    this.metrics = ProjectRowMetrics.standard,
  });

  final String projectId;
  final String name;

  /// 用户为该项目选择的图标路径。
  final String? iconPath;

  /// 项目根目录路径，用于探测项目内应用图标。
  final String? projectPath;

  /// 直接传入的图标图片。
  final ImageProvider? iconImage;

  /// 项目主语言，用于在头像右下角贴语言吉祥物贴纸。
  final String? language;

  /// 状态字。必填；空态传空串。截断成一行。
  final String statusLabel;

  /// 副标题槽位。非 null 时替换 [statusLabel] 的 Text，给真实项目卡展示
  /// 缓存 / 分支等组合信息。组件不约束内容，只给 4 像素上间距与限宽。
  final Widget? subtitle;

  /// 头像槽位。非 null 时替换 ProjectAvatar，仅给多选打勾等场景。
  final Widget? leading;

  /// 名称 Text 的键覆写。默认 `project-row-name-$projectId`。
  final Key? nameKey;

  /// 紧跟在名字后面的小标记（例如收藏星）。名字太长时先截名字。
  final Widget? nameTrailing;

  final ProjectRowMetrics metrics;

  /// 五环。null → 静态无环。空 / 运行 / 失败三态由这份数据决定。
  final List<StepStatus>? steps;
  final double? downloadProgress;
  final Animation<double>? pulseRepaint;

  /// 多选选中态。为 true 时行底取 secondaryContainer。
  final bool selected;

  /// 桌面列表密度。仅收窄垂直内边距，不降低最小行高 72 的底线。
  final bool dense;

  final VoidCallback? onTap;

  /// 长按进入多选。为 null 时行不响应长按。
  final VoidCallback? onLongPress;

  /// 尾部单个紧凑件（例如一个 IconButton）。与 [actions] 二选一；两者都给
  /// 时 [trailing] 优先，避免一次渲染两套操作。
  final Widget? trailing;

  /// 行级操作清单（兼容旧 ProjectCardAction 的八个动作）。渲染成可换行的
  /// 行内紧凑按钮。与 [trailing] 二选一。
  final List<ProjectRowAction>? actions;

  /// 选中某个 [actions] 项后的统一回调；单项自己的 onTap 先触发。
  final ValueChanged<ProjectRowAction>? onActionSelected;

  /// 行最小高。formal-components 任务规定最小 72；dense 仅收窄内边距，
  /// 不碰这条底线。
  static const double minRowHeight = 72;

  @override
  Widget build(BuildContext context) {
    final tokens = workbenchColors(context);
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final nameStyle = textTheme.titleSmall
        ?.copyWith(fontWeight: FontWeight.w600, letterSpacing: 0.1)
        .merge(metrics.nameStyle);
    final statusStyle = textTheme.bodySmall
        ?.copyWith(color: scheme.onSurfaceVariant)
        .merge(metrics.statusStyle);

    final trailingChild = _buildTrailing();
    final wrapActions =
        trailingChild != null &&
        (MediaQuery.textScalerOf(context).scale(14) > 21 ||
            (trailing == null && actions!.length > 2));

    // 长按进入多选；行可点才可长按。
    final effectiveOnLongPress = onTap == null ? null : onLongPress;

    // 语义：名称作为行的可访问标签，选中态如实上报，供读屏与多选。
    return Semantics(
      container: true,
      selected: selected,
      child: PressableScale(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            onLongPress: effectiveOnLongPress,
            borderRadius: QfliTokens.radiusAll,
            overlayColor: tokens.stateLayerOverlay,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: minRowHeight),
              child: Ink(
                decoration: BoxDecoration(
                  color: selected
                      ? scheme.secondaryContainer
                      : Colors.transparent,
                  borderRadius: QfliTokens.radiusAll,
                ),
                child: Padding(
                  padding: dense
                      ? metrics.padding.copyWith(top: 8, bottom: 8)
                      : metrics.padding,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          leading ??
                              ExcludeSemantics(
                                child: ProjectAvatar(
                                  projectId: projectId,
                                  name: name,
                                  size: metrics.avatarSize,
                                  steps: steps,
                                  downloadProgress: downloadProgress,
                                  repaint: pulseRepaint,
                                  iconPath: iconPath,
                                  projectPath: projectPath,
                                  iconImage: iconImage,
                                  language: language,
                                  badgeGapColor: selected
                                      ? scheme.secondaryContainer
                                      : qfliTokens(context).card,
                                ),
                              ),
                          SizedBox(width: metrics.avatarGap),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        name,
                                        key:
                                            nameKey ??
                                            ValueKey(
                                              'project-row-name-$projectId',
                                            ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: nameStyle,
                                      ),
                                    ),
                                    ?nameTrailing,
                                  ],
                                ),
                                if (subtitle != null) ...[
                                  SizedBox(height: metrics.textGap),
                                  subtitle!,
                                ] else if (statusLabel.isNotEmpty) ...[
                                  SizedBox(height: metrics.textGap),
                                  Text(
                                    statusLabel,
                                    key: ValueKey(
                                      'project-row-status-$projectId',
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: statusStyle,
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (trailingChild != null && !wrapActions) ...[
                            const SizedBox(width: 8),
                            trailingChild,
                          ],
                        ],
                      ),
                      if (wrapActions)
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: trailingChild,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 尾部操作区。单个 [trailing] 原样放；[actions] 渲染成可换行的行内紧凑
  /// 按钮。两者都没有返回 null。
  Widget? _buildTrailing() {
    if (trailing != null) return trailing;
    final actionList = actions;
    if (actionList == null || actionList.isEmpty) return null;
    return _ProjectRowActions(
      projectId: projectId,
      actions: actionList,
      onActionSelected: onActionSelected,
    );
  }
}

/// 行级操作区。actions 全保留、可换行：宽度够就行内排紧凑按钮，不够时
/// Wrap 换行，整行变高不溢出。八个旧动作一个不少。
class _ProjectRowActions extends StatelessWidget {
  const _ProjectRowActions({
    required this.projectId,
    required this.actions,
    this.onActionSelected,
  });

  final String projectId;
  final List<ProjectRowAction> actions;
  final ValueChanged<ProjectRowAction>? onActionSelected;

  void _handle(ProjectRowAction action) {
    action.onTap?.call();
    onActionSelected?.call(action);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 行内直接放紧凑图标按钮；空间不足时它们换行，整行变高不溢出。
    return Wrap(
      spacing: 0,
      runSpacing: 0,
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final action in actions)
          IconButton(
            key: ValueKey('project-row-action-$projectId-${action.label}'),
            icon: Icon(action.icon, size: 20),
            tooltip: action.label,
            visualDensity: VisualDensity.compact,
            color: action.onTap != null
                ? scheme.onSurfaceVariant
                : scheme.onSurfaceVariant.withValues(alpha: 0.38),
            onPressed: action.onTap != null ? () => _handle(action) : null,
          ),
      ],
    );
  }
}
