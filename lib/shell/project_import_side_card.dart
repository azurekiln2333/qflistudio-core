import 'package:flutter/material.dart';

import '../i18n/studio_localizations.dart';
import '../theme/qfli_tokens.dart';
import '../widgets/material_symbols.dart';
import 'side_stack_section_card.dart';

/// 右栏「导入项目」卡（纯展示）：导入进行中/刚完成时出现。
///
/// 数据与生命周期都在外层 controller（project_import_controller.dart，t9
/// 在写）；本组件只按参数渲染，不 import controller、不接 SideStack
/// （挂载接线合并时由协调方做）。
///
/// 布局（紧凑，SideStackSectionCard 同款外壳）：
/// - 标题行：「导入项目 done/total」，完成后右侧一个小叉（[onDismiss]，
///   运行中不显示）；
/// - 细进度条：品牌色、高 4、圆角 2（preview .dlb）；
/// - 运行中一行当前项（单行省略）；完成后换成一行 [summaryLine]
///   （导入/跳过/失败计数）。
/// 高度按内容自适应，不拉伸。
class ProjectImportSideCard extends StatelessWidget {
  const ProjectImportSideCard({
    super.key,
    required this.isRunning,
    required this.done,
    required this.total,
    required this.imported,
    required this.skipped,
    required this.failed,
    required this.progress,
    required this.currentItem,
    required this.summaryLine,
    this.onTap,
    this.onDismiss,
  });

  /// 进行中为 true：显示当前项、不显示小叉。
  final bool isRunning;

  /// 已处理条数 / 总条数（标题行计数）。
  final int done;
  final int total;

  /// 完成后的三类计数（summaryLine 由外层拼好，这里只渲染）。
  final int imported;
  final int skipped;
  final int failed;

  /// 0..1 的进度；细进度条的值。
  final double progress;

  /// 正在处理的那一条（运行中行，单行省略）。
  final String currentItem;

  /// 完成后的一行汇总（导入/跳过/失败计数）。
  final String summaryLine;

  /// 点卡片：重新展开导入对话框。null 时卡不可点。
  final VoidCallback? onTap;

  /// 完成后右上角小叉：收起这张卡。运行中不显示叉。
  final VoidCallback? onDismiss;

  static const ValueKey<String> cardKey = ValueKey<String>(
    'project-import-side-card',
  );
  static const ValueKey<String> dismissKey = ValueKey<String>(
    'project-import-side-card-dismiss',
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = Theme.of(context).extension<QfliTokens>();
    final scheme = theme.colorScheme;
    final l = StudioLocalizations.of(context);
    final mute = tokens?.mute ?? scheme.onSurfaceVariant;
    final title = l.isEnglish
        ? 'Import projects $done/$total'
        : '导入项目 $done/$total';
    return SideStackSectionCard(
      cardId: 'project-import',
      title: title,
      collapsed: false,
      onToggleCollapsed: null,
      collapsible: false,
      expand: false,
      trailing: !isRunning && onDismiss != null
          ? SizedBox(
              width: 24,
              height: 24,
              child: IconButton(
                key: dismissKey,
                tooltip: l.isEnglish ? 'Dismiss' : '收起',
                onPressed: onDismiss,
                padding: EdgeInsets.zero,
                iconSize: 16,
                color: mute,
                icon: const SymbolIcon(MaterialSymbols.close),
              ),
            )
          : null,
      child: InkWell(
        key: cardKey,
        borderRadius: QfliTokens.radiusAll,
        mouseCursor: onTap != null
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 细进度条（preview .dlb：品牌色、高 4、圆角 2）。
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: progress.clamp(0.0, 1.0).toDouble(),
                backgroundColor:
                    tokens?.track ?? scheme.surfaceContainerHighest,
                valueColor: AlwaysStoppedAnimation<Color>(
                  tokens?.brandGraphic ?? scheme.primary,
                ),
                minHeight: 4,
              ),
            ),
            if (isRunning && currentItem.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                currentItem,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: mute,
                  fontSize: 12.5,
                ),
              ),
            ],
            if (!isRunning && summaryLine.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                summaryLine,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: mute,
                  fontSize: 12.5,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
