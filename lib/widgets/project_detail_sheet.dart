import 'package:flutter/material.dart';

import '../models/project.dart';
import '../theme/qfli_tokens.dart';
import 'language_badge.dart';
import 'project_avatar.dart';
import 'project_card_action.dart';

/// 项目详情：手机是底部弹层，电脑是宽 480 的对话框（screens.md 第 2 节）。
///
/// [actions] 由 `ProjectCard` 传入，是项目行三个点里那份完整菜单（含八
/// 个 `ProjectCardAction` 回调值与各自的显示条件）。选择时按原枚举
/// `pop`，调用方沿用同一处分发逻辑，不复制条件、不写第二份菜单。
///
/// 「进项目」默认 pop [ProjectCardAction.open]，沿用项目行的编辑器入口。
/// 传入 [onOpenWorkbench] 时改为先关弹层、再调它：宿主在这里 push
/// `ProjectWorkbenchPage`，保留同一个编辑器实例和现有项目数据，不动
/// 编辑器动作本身。其余常用操作在弹层底部一排，点了以后同样 pop 对应
/// 枚举。取消（点外面、系统返回）返回 null。
Future<ProjectCardAction?> showProjectDetailSheet(
  BuildContext context, {
  required Project project,
  required List<PopupMenuEntry<ProjectCardAction>> actions,
  String? branch,
  VoidCallback? onOpenWorkbench,
}) {
  // 宽窗口走 480 对话框；窄窗口（手机）走底部弹层。判断用窗口宽度而不是
  // 平台，折叠屏展开、桌面窗口拖窄都各得其所。
  final width = MediaQuery.sizeOf(context).width;
  if (width >= 500) {
    return showDialog<ProjectCardAction>(
      context: context,
      builder: (context) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: _ProjectDetailBody(
            project: project,
            actions: actions,
            branch: branch,
            dialog: true,
            onOpenWorkbench: onOpenWorkbench,
          ),
        ),
      ),
    );
  }
  return showModalBottomSheet<ProjectCardAction>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: _ProjectDetailBody(
        project: project,
        actions: actions,
        branch: branch,
        dialog: false,
        onOpenWorkbench: onOpenWorkbench,
      ),
    ),
  );
}

/// 弹层与对话框共用的内容：头像行、两个大按钮、五行信息、底排操作。
class _ProjectDetailBody extends StatelessWidget {
  const _ProjectDetailBody({
    required this.project,
    required this.actions,
    required this.branch,
    required this.dialog,
    required this.onOpenWorkbench,
  });

  final Project project;
  final List<PopupMenuEntry<ProjectCardAction>> actions;
  final String? branch;

  /// true 时是 480 对话框（右上有关闭按钮）；false 时是底部弹层。
  final bool dialog;

  /// 「进项目」的工作台入口；为空时退回 pop [ProjectCardAction.open]。
  final VoidCallback? onOpenWorkbench;

  /// The 「更多」 list with the menu-only `detail` entry removed. The caller
  /// hands over the row's full menu, which carries `detail`; picking it here
  /// would pop `detail` and ask the row to open a second sheet on top of this
  /// one. Filtering it out keeps the sheet single-layered while leaving every
  /// real action and its condition untouched.
  List<PopupMenuEntry<ProjectCardAction>> get _moreActions {
    return actions
        .where(
          (entry) =>
              !(entry is PopupMenuItem<ProjectCardAction> &&
                  entry.value == ProjectCardAction.detail),
        )
        .toList();
  }

  void _pop(BuildContext context, ProjectCardAction action) {
    Navigator.of(context).pop(action);
  }

  /// 「进项目」：有工作台入口先关弹层再走它（不开新编辑器实例），否则
  /// 沿用项目行的 open 枚举，由既有分发打开同一个编辑器。
  void _enter(BuildContext context) {
    final callback = onOpenWorkbench;
    if (callback != null) {
      Navigator.of(context).pop();
      callback();
      return;
    }
    Navigator.of(context).pop(ProjectCardAction.open);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, dialog ? 16 : 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── 头像、名字、一句本机状态、收藏星 ──
            Row(
              children: [
                // 头像是第 2 步共用件 ProjectAvatar。外层套上
                // project-detail-avatar 的 key，保持详情头部的既有定位契约。
                // 当菜单支持 changeIcon 时，点击头像直接触发更换图标。
                KeyedSubtree(
                  key: const ValueKey('project-detail-avatar'),
                  child: _actionEnabled(ProjectCardAction.changeIcon) == true
                      ? Tooltip(
                          message: '设置图标',
                          child: InkWell(
                            key: const ValueKey('project-detail-avatar-picker'),
                            borderRadius: QfliTokens.radiusAll,
                            onTap: () =>
                                _pop(context, ProjectCardAction.changeIcon),
                            child: ProjectAvatar(
                              projectId: project.id,
                              name: project.name,
                              size: 48,
                              iconPath: project.iconPath,
                              projectPath: project.path,
                              language: project.language,
                            ),
                          ),
                        )
                      : ProjectAvatar(
                          projectId: project.id,
                          name: project.name,
                          size: 48,
                          iconPath: project.iconPath,
                          projectPath: project.path,
                          language: project.language,
                        ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 详情完整显示项目名：可换行、不用省略号。行上才
                          // 截断，详情里全显示（screens.md「放不下时」）。
                          Flexible(
                            child: Text(
                              project.name,
                              style: textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (project.language.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            LanguageBadge(language: project.language, size: 26),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _localStatus(project),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                // 收藏星：菜单里没有 favorite 项（调用方没接收藏回调）时
                // 不假可点，禁用并降透明度。有 favorite 项时正常切换。
                if (project.favorite)
                  IconButton(
                    tooltip: '取消收藏',
                    onPressed:
                        _actionEnabled(ProjectCardAction.favorite) != true
                        ? null
                        : () => _pop(context, ProjectCardAction.favorite),
                    icon: Icon(
                      Icons.star_rounded,
                      size: 22,
                      color: _actionEnabled(ProjectCardAction.favorite) != true
                          ? scheme.tertiary.withValues(alpha: 0.38)
                          : scheme.tertiary,
                    ),
                  )
                else
                  IconButton(
                    tooltip: '收藏',
                    onPressed:
                        _actionEnabled(ProjectCardAction.favorite) != true
                        ? null
                        : () => _pop(context, ProjectCardAction.favorite),
                    icon: Icon(
                      Icons.star_outline_rounded,
                      size: 22,
                      color: _actionEnabled(ProjectCardAction.favorite) != true
                          ? scheme.onSurfaceVariant.withValues(alpha: 0.38)
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                if (dialog)
                  IconButton(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).closeButtonTooltip,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                  ),
              ],
            ),
            const SizedBox(height: 16),

            // ── 两个大按钮：按状态变的那个 + 进项目 ──
            Row(
              children: [
                if (_primaryAction(project) case final primary?) ...[
                  Expanded(
                    child: FilledButton.icon(
                      key: const ValueKey('project-detail-primary'),
                      // 尊重调用方菜单里该项的 enabled：云端项目忙时「下载」
                      // 禁用，不假可点。
                      onPressed: primary.$4
                          ? () => _pop(context, primary.$1)
                          : null,
                      icon: Icon(primary.$2, size: 20),
                      label: Text(primary.$3),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: (_primaryAction(project) == null)
                      ? FilledButton.icon(
                          key: const ValueKey('project-detail-enter'),
                          onPressed: () => _enter(context),
                          icon: const Icon(Icons.open_in_new, size: 20),
                          label: const Text('进项目'),
                        )
                      : FilledButton.tonalIcon(
                          key: const ValueKey('project-detail-enter'),
                          onPressed: () => _enter(context),
                          icon: const Icon(Icons.open_in_new, size: 20),
                          label: const Text('进项目'),
                        ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // ── 五行：分支、大小、备份或来源、哪些设备有、最近 ──
            _InfoRow(
              icon: Icons.call_split_outlined,
              label: '分支',
              value: branch ?? '没用 Git',
            ),
            _InfoRow(
              icon: Icons.storage_outlined,
              label: '大小',
              value: _sizePlaceholder(project),
            ),
            _InfoRow(
              icon: Icons.cloud_done_outlined,
              label: '备份或来源',
              value: _source(project),
            ),
            _InfoRow(
              icon: Icons.devices_outlined,
              label: '哪些设备有',
              value: _devices(project),
            ),
            _InfoRow(
              icon: Icons.history_outlined,
              label: '最近',
              value: _timeAgo(project.lastOpenedAt),
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 4),

            // ── 底排：分享、导出、移除，再加「更多」 ──
            //
            // 「仓库网页」是缺失数据（main 里没有项目 → 仓库 URL 的映射），
            // 不虚构入口；真实 URL 接线后由调用方加进 actions 里。
            Row(
              children: [
                if (_actionEnabled(ProjectCardAction.share) case final shareOn?)
                  _BottomAction(
                    icon: Icons.share_outlined,
                    label: '分享',
                    action: ProjectCardAction.share,
                    enabled: shareOn,
                    onTap: _pop,
                  ),
                if (_actionEnabled(ProjectCardAction.export)
                    case final exportOn?)
                  _BottomAction(
                    icon: Icons.inventory_2_outlined,
                    label: '导出',
                    action: ProjectCardAction.export,
                    enabled: exportOn,
                    onTap: _pop,
                  ),
                if (_actionEnabled(ProjectCardAction.remove)
                    case final removeOn?)
                  _BottomAction(
                    icon: Icons.delete_outline,
                    label: '移除',
                    action: ProjectCardAction.remove,
                    enabled: removeOn,
                    onTap: _pop,
                  ),
                // 「更多」挂调用方传入的整份菜单（已去掉 detail，见
                // [_moreActions]）。条件与回调值都在 ProjectCard 里定过一遍，
                // 这里只负责展示和原样返回。
                Expanded(
                  child: PopupMenuButton<ProjectCardAction>(
                    key: const ValueKey('project-detail-more'),
                    tooltip: '更多操作',
                    itemBuilder: (_) => _moreActions,
                    onSelected: (action) => _pop(context, action),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.more_horiz,
                            size: 22,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '更多',
                            style: textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 按状态变的主按钮：云端项目且调用方菜单里真的有缓存项时给「下载」。
  /// 从 [actions] 反查，保证弹层显示的条件和 ProjectCard 菜单完全一致，
  /// 不凭 `isCloud` 单独猜。第四位是该项的 enabled：忙时为 false，主按钮
  /// 禁用。其余状态（推送、更新、补全历史、接过来）在 main 里还没有数据
  /// 模型，不虚构入口。
  (ProjectCardAction, IconData, String, bool)? _primaryAction(Project project) {
    if (project.isCloud && _hasAction(ProjectCardAction.cache)) {
      final enabled = _actionEnabled(ProjectCardAction.cache) ?? false;
      return (ProjectCardAction.cache, Icons.download_outlined, '下载', enabled);
    }
    return null;
  }

  bool _hasAction(ProjectCardAction value) {
    return _actionEnabled(value) != null;
  }

  /// The enabled flag of [value] in the caller menu, or null when the menu has
  /// no such entry. The bottom row reuses this so a share/export/remove button
  /// only appears when the project row would offer the same action, and stays
  /// disabled exactly when the row would disable it (e.g. a busy cloud
  /// project). This keeps the sheet's conditions identical to ProjectCard's
  /// menu instead of guessing from `isCloud` alone.
  bool? _actionEnabled(ProjectCardAction value) {
    for (final entry in actions) {
      if (entry is PopupMenuItem<ProjectCardAction> && entry.value == value) {
        return entry.enabled;
      }
    }
    return null;
  }

  /// 一句本机状态：来自真实 `Project` 字段，不编。
  String _localStatus(Project project) {
    if (project.isCloud) return '云端项目';
    if (project.isDevice) return '来自配对电脑';
    if (project.isExternalFolder) return '外部文件夹';
    return project.path;
  }

  /// 大小：main 里没有项目体积统计，如实写「—」。
  String _sizePlaceholder(Project project) => '—';

  String _source(Project project) {
    if (project.isCloud) return '云端仓库';
    if (project.isDevice) return project.deviceRoot ?? '配对电脑';
    return '本机';
  }

  String _devices(Project project) {
    if (project.isCloud) return '这台设备、云端';
    if (project.isDevice) return '这台设备、配对电脑';
    return '只有这台设备';
  }

  String _timeAgo(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return '刚刚打开过';
    if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前打开过';
    if (diff.inHours < 24) return '${diff.inHours} 小时前打开过';
    if (diff.inDays < 30) return '${diff.inDays} 天前打开过';
    if (diff.inDays < 365) return '${diff.inDays ~/ 30} 个月前打开过';
    return '${diff.inDays ~/ 365} 年前打开过';
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Icon(icon, size: 22, color: scheme.onSurfaceVariant),
          const SizedBox(width: 14),
          SizedBox(
            width: 76,
            child: Text(
              label,
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

class _BottomAction extends StatelessWidget {
  const _BottomAction({
    required this.icon,
    required this.label,
    required this.action,
    required this.onTap,
    this.enabled = true,
  });

  final IconData icon;
  final String label;
  final ProjectCardAction action;
  final void Function(BuildContext, ProjectCardAction) onTap;

  /// Mirrors the caller menu item's enabled flag (e.g. a busy cloud project's
  /// remove). A disabled action does not pop and renders dimmed.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final foreground = enabled
        ? scheme.onSurfaceVariant
        : scheme.onSurfaceVariant.withValues(alpha: 0.38);
    return Expanded(
      child: InkWell(
        borderRadius: QfliTokens.radiusAll,
        onTap: enabled ? () => onTap(context, action) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 22, color: foreground),
              const SizedBox(height: 4),
              Text(
                label,
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(color: foreground),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
