import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../git/git_branch_label.dart';
import '../models/project.dart';
import '../models/cloud_project.dart';
import '../i18n/studio_localizations.dart';
import '../services/app_paths.dart';
import '../services/file_service.dart';
import '../theme/qfli_tokens.dart';
import '../workbench/local_copy.dart';
import '../workbench/local_copy_labels.dart';
import 'language_badge.dart';
import 'material_symbols.dart';
import 'project_row.dart';
import 'project_card_action.dart';
import 'project_detail_sheet.dart';

export 'project_card_action.dart' show ProjectCardAction;

/// 主页的项目行：名称、收藏、语言、本机状态与八个操作。
///
/// 视觉上是「整块列表」里的一行，不是独立卡片：没有自己的描边、阴影或
/// 外边距，圆角由外层 `ProjectListView` 的整块裁出（见 design.md「一组列表
/// 是一整块」）。头像方块的圆角与全应用一致为 8。所有操作回调与云端缓存
/// 摘要保持不变。
class ProjectCard extends StatefulWidget {
  const ProjectCard({
    super.key,
    required this.project,
    required this.onOpen,
    required this.onRemove,
    this.onToggleFavorite,
    this.onChangeIcon,
    this.onResetIcon,
    this.onExport,
    this.onShare,
    this.cacheStatus,
    this.cloudBusy = false,
    this.onCache,
    this.onClearCache,
    this.gitRefreshRevision = 0,
    this.selectionMode = false,
    this.selected = false,
    this.onToggleSelect,
    this.onLongPress,
    this.onOpenWorkbench,
    this.home = false,
    this.copyStatus,
    this.sizeLabel,
    this.onPush,
  });

  final Project project;

  /// 手机首页的行：第二行写「本机状态 · 分支 · 大小」，没推送的给「推送 N」
  /// 按钮，没下载的给下载按钮，行尾三个点出详情。路径留在长按提示里，语言
  /// 和最近打开时间在详情里。
  final bool home;

  /// 首页行：项目在这台设备上的状态。null 表示还没读到，不写状态。
  final LocalCopyStatus? copyStatus;

  /// 首页行：占多少地方。null 不写。
  final String? sizeLabel;

  /// 首页行：点「推送 N」。null 时不给按钮，状态写成文字。
  final VoidCallback? onPush;
  final VoidCallback onOpen;
  final VoidCallback onRemove;
  final int gitRefreshRevision;

  /// Whether the list is in multi-select mode. In selection mode tapping the
  /// row toggles the checkbox instead of opening the project, and the menu
  /// button is hidden in favour of the selection state.
  final bool selectionMode;

  /// Whether this row is currently selected. Only meaningful in selection mode.
  final bool selected;

  /// Toggles this row's selection. Null when the row cannot be selected (cloud
  /// projects cannot join a workspace).
  final VoidCallback? onToggleSelect;

  /// Long-press on the row; the list uses it to enter multi-select mode.
  final VoidCallback? onLongPress;

  /// Workbench entry for the detail sheet's 「进项目」. Null keeps the sheet on
  /// the row's own open action, so 进项目 opens the same editor as a tap.
  final VoidCallback? onOpenWorkbench;

  /// 本地项目压缩导出；仅在项目目录存在时显示。
  final VoidCallback? onExport;

  /// R5/R6: ZIP sharing is separate from import-compatible archive export.
  final VoidCallback? onShare;

  /// R8: C's manifest-backed state, not an existence test on project.path.
  final CloudCacheStatus? cacheStatus;
  final bool cloudBusy;
  final VoidCallback? onCache;
  final VoidCallback? onClearCache;

  /// 收藏切换回调（null 时隐藏收藏菜单项）。
  final ValueChanged<bool>? onToggleFavorite;

  /// 设置自定义项目图标回调（null 时隐藏「设置图标」菜单项）。
  final VoidCallback? onChangeIcon;

  /// 恢复默认项目图标回调（null 或未设置自定义图标时隐藏「恢复默认图标」菜单项）。
  final VoidCallback? onResetIcon;

  @override
  State<ProjectCard> createState() => _ProjectCardState();
}

class _ProjectCardState extends State<ProjectCard> with WidgetsBindingObserver {
  bool _canExport = false;
  String? _gitBranch;
  String? _gitProjectPath;
  bool? _gitWasCloud;
  int _gitRequest = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshExportAvailability());
    unawaited(_refreshGitBranch());
  }

  @override
  void didUpdateWidget(covariant ProjectCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final gitTargetChanged =
        _gitProjectPath != widget.project.path ||
        _gitWasCloud != widget.project.isCloud;
    if (gitTargetChanged ||
        oldWidget.gitRefreshRevision != widget.gitRefreshRevision) {
      if (gitTargetChanged) _gitBranch = null;
      unawaited(_refreshGitBranch());
    }
    if (oldWidget.project.path != widget.project.path ||
        oldWidget.project.isCloud != widget.project.isCloud ||
        (oldWidget.onExport == null) != (widget.onExport == null) ||
        (oldWidget.onShare == null) != (widget.onShare == null)) {
      _canExport = false;
      unawaited(_refreshExportAvailability());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshGitBranch());
    }
  }

  Future<void> _refreshGitBranch() async {
    final request = ++_gitRequest;
    final project = widget.project;
    _gitProjectPath = project.path;
    _gitWasCloud = project.isCloud;
    final branch = project.isCloud
        ? null
        : await readProjectGitBranch(project.path);
    if (!mounted || request != _gitRequest) return;
    if (_gitBranch != branch) setState(() => _gitBranch = branch);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _gitRequest++;
    super.dispose();
  }

  Future<void> _refreshExportAvailability() async {
    if ((widget.onExport == null && widget.onShare == null) ||
        widget.project.isCloud) {
      return;
    }
    final path = widget.project.path;
    final exists = await Directory(path).exists();
    if (!mounted || widget.project.path != path) return;
    setState(() => _canExport = exists);
  }

  /// Row tap. In selection mode any tap toggles the checkbox; outside it a
  /// Ctrl+click enters multi-select with this row selected (design.md 动效
  /// 表: 电脑端按住 Ctrl 点击进入多选), reusing the long-press enter
  /// callback. A plain click opens the project as before. Ctrl is read from
  /// the keyboard API, not from an outer gesture recognizer.
  void _handleTap() {
    if (widget.selectionMode) {
      widget.onToggleSelect?.call();
      return;
    }
    final ctrlPressed = HardwareKeyboard.instance.isControlPressed;
    if (ctrlPressed && widget.onToggleSelect != null) {
      // The list wires onLongPress to "enter selection with this row", so a
      // Ctrl+click reuses that entry point to select the first row.
      widget.onLongPress?.call();
      return;
    }
    widget.onOpen();
  }

  /// The row's full menu. The same entries feed both the trailing ⋯ button and
  /// the detail sheet's 「更多」 list, so the two always agree on which actions
  /// exist and which are enabled.
  List<PopupMenuEntry<ProjectCardAction>> _menuEntries(
    StudioLocalizations l10n,
  ) {
    final project = widget.project;
    return [
      if (widget.onToggleFavorite != null)
        PopupMenuItem(
          value: ProjectCardAction.favorite,
          child: Row(
            children: [
              Icon(
                project.favorite
                    ? Icons.star_rounded
                    : Icons.star_outline_rounded,
                size: 20,
              ),
              const SizedBox(width: 12),
              Text(project.favorite ? '取消收藏' : '收藏'),
            ],
          ),
        ),
      if (widget.onChangeIcon != null)
        PopupMenuItem(
          value: ProjectCardAction.changeIcon,
          child: Row(
            children: [
              const Icon(Icons.image_outlined, size: 20),
              const SizedBox(width: 12),
              Text(l10n.isEnglish ? 'Choose icon' : '设置图标'),
            ],
          ),
        ),
      if (widget.onResetIcon != null &&
          (project.iconPath?.trim().isNotEmpty ?? false))
        PopupMenuItem(
          value: ProjectCardAction.resetIcon,
          child: Row(
            children: [
              const Icon(Icons.restart_alt_rounded, size: 20),
              const SizedBox(width: 12),
              Text(l10n.isEnglish ? 'Reset icon' : '恢复默认图标'),
            ],
          ),
        ),
      const PopupMenuItem(
        value: ProjectCardAction.open,
        child: Row(
          children: [
            Icon(Icons.open_in_new, size: 20),
            SizedBox(width: 12),
            Text('打开项目'),
          ],
        ),
      ),
      if (AppPaths.isDesktop && !project.isCloud)
        const PopupMenuItem(
          value: ProjectCardAction.reveal,
          child: Row(
            children: [
              Icon(Icons.launch_outlined, size: 20),
              SizedBox(width: 12),
              Text('在资源管理器中显示'),
            ],
          ),
        ),
      if (_canExport && widget.onExport != null && !project.isCloud)
        const PopupMenuItem(
          value: ProjectCardAction.export,
          child: Row(
            children: [
              Icon(Icons.archive_outlined, size: 20),
              SizedBox(width: 12),
              Text('压缩导出项目'),
            ],
          ),
        ),
      // R5/R6: cloud sharing downloads a complete snapshot first.
      if (widget.onShare != null && (project.isCloud || _canExport))
        PopupMenuItem(
          value: ProjectCardAction.share,
          enabled: !widget.cloudBusy,
          child: Row(
            children: [
              const Icon(Icons.share_outlined, size: 20),
              const SizedBox(width: 12),
              Flexible(child: Text(l10n.shareProjectZip)),
            ],
          ),
        ),
      // R8: update/clear never alias the remote delete command.
      if (project.isCloud && widget.onCache != null)
        PopupMenuItem(
          value: ProjectCardAction.cache,
          enabled: !widget.cloudBusy,
          child: Row(
            children: [
              const Icon(Icons.download_outlined, size: 20),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  widget.cacheStatus?.cachedAt == null
                      ? l10n.cacheProject
                      : l10n.updateProjectCache,
                ),
              ),
            ],
          ),
        ),
      if (project.isCloud && widget.onClearCache != null)
        PopupMenuItem(
          value: ProjectCardAction.clearCache,
          enabled: !widget.cloudBusy,
          child: Row(
            children: [
              const Icon(Icons.cleaning_services_outlined, size: 20),
              const SizedBox(width: 12),
              Flexible(child: Text(l10n.clearProjectCache)),
            ],
          ),
        ),
      PopupMenuItem(
        value: ProjectCardAction.remove,
        enabled: !widget.cloudBusy,
        child: Row(
          children: [
            Icon(Icons.delete_outline, size: 20),
            SizedBox(width: 12),
            Text('删除'),
          ],
        ),
      ),
      const PopupMenuDivider(),
      const PopupMenuItem(
        value: ProjectCardAction.detail,
        child: Row(
          children: [
            Icon(Icons.info_outline, size: 20),
            SizedBox(width: 12),
            Text('详情'),
          ],
        ),
      ),
    ];
  }

  /// Routes one of the eight real actions to its callback. `detail` never
  /// arrives here from the dispatch path; it is handled by [_openDetails].
  void _dispatch(ProjectCardAction action) {
    final project = widget.project;
    switch (action) {
      case ProjectCardAction.open:
        widget.onOpen();
      case ProjectCardAction.reveal:
        unawaited(FileService.revealInFileManager(project.path));
      case ProjectCardAction.remove:
        widget.onRemove();
      case ProjectCardAction.favorite:
        widget.onToggleFavorite?.call(!project.favorite);
      case ProjectCardAction.changeIcon:
        widget.onChangeIcon?.call();
      case ProjectCardAction.resetIcon:
        widget.onResetIcon?.call();
      case ProjectCardAction.export:
        widget.onExport?.call();
      case ProjectCardAction.share:
        widget.onShare?.call();
      case ProjectCardAction.cache:
        widget.onCache?.call();
      case ProjectCardAction.clearCache:
        widget.onClearCache?.call();
      case ProjectCardAction.detail:
        unawaited(_openDetails());
    }
  }

  /// Independent detail entry. It shows the sheet with this row's own menu, so
  /// every action it can pop stays in sync with the ⋯ menu. A plain row tap
  /// still opens the project; only this menu item opens the sheet.
  Future<void> _openDetails() async {
    final l10n = StudioLocalizations.of(context);
    final result = await showProjectDetailSheet(
      context,
      project: widget.project,
      actions: _menuEntries(l10n),
      branch: _gitBranch,
      onOpenWorkbench: widget.onOpenWorkbench,
    );
    if (!mounted || result == null) return;
    // The sheet's own 「更多」 list contains the detail item too; picking it
    // there pops `detail`, which must not open another sheet on top.
    if (result == ProjectCardAction.detail) return;
    _dispatch(result);
  }

  /// 友好的时间距离文本。
  String _timeAgo(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
    if (diff.inHours < 24) return '${diff.inHours} 小时前';
    if (diff.inDays < 30) return '${diff.inDays} 天前';
    if (diff.inDays < 365) return '${diff.inDays ~/ 30} 个月前';
    return '${diff.inDays ~/ 365} 年前';
  }

  /// 多选态的头像槽：勾选框。非多选返回 null，行用默认 ProjectAvatar。
  Widget? _buildLeading(BuildContext context) {
    if (!widget.selectionMode) return null;
    final scheme = Theme.of(context).colorScheme;
    final tokens = qfliTokens(context);
    final selectable = widget.onToggleSelect != null;
    final size = _metrics.avatarSize;
    return Container(
      key: const ValueKey('project-avatar'),
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: widget.selected ? tokens.brand : null,
        borderRadius: QfliTokens.radiusAll,
        border: widget.selected
            ? null
            : Border.all(color: scheme.outline, width: 1.5),
      ),
      child: Icon(
        widget.selected ? Icons.check : (selectable ? null : Icons.block),
        size: 22,
        color: widget.selected ? tokens.onBrand : scheme.onSurfaceVariant,
      ),
    );
  }

  ProjectRowMetrics get _metrics =>
      widget.home ? ProjectRowMetrics.home : ProjectRowMetrics.standard;

  int get _pushCount {
    final status = widget.copyStatus;
    if (widget.onPush == null || status == null) return 0;
    return localCopyOnlyHere(status) ? 0 : status.unpushed ?? 0;
  }

  /// 首页行的第二行：本机状态 · 分支 · 大小。没推送的由旁边的按钮说。什么
  /// 都还没读到时写路径，不留空行。
  Widget _buildHomeSubtitle(BuildContext context) {
    final project = widget.project;
    final status = widget.copyStatus;
    final cache = project.isCloud ? widget.cacheStatus : null;
    final parts = [
      if (status != null && _pushCount == 0) localCopyLabel(status).$1,
      ?(_gitBranch ?? status?.branch),
      ?widget.sizeLabel,
    ];
    return Tooltip(
      message: cache == null
          ? project.path
          : _CloudCacheSummary.describe(StudioLocalizations.of(context), cache),
      // 长按留给整行的多选；鼠标停上来照样显示。
      triggerMode: TooltipTriggerMode.manual,
      waitDuration: const Duration(milliseconds: 500),
      child: Text(
        parts.isEmpty ? project.path : parts.join(' · '),
        key: const ValueKey('project-card-summary'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)
            .merge(_metrics.statusStyle),
      ),
    );
  }

  /// 首页行尾：推送或下载，再加三个点。
  Widget _buildHomeTrailing(BuildContext context) {
    final tokens = qfliTokens(context);
    final phase = widget.copyStatus?.phase;
    final canDownload =
        widget.project.isCloud &&
        widget.onCache != null &&
        (phase == LocalCopyPhase.notDownloaded ||
            phase == LocalCopyPhase.failed);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_pushCount > 0)
          SizedBox(
            height: 36,
            child: FilledButton(
              key: const ValueKey('project-card-push'),
              onPressed: widget.onPush,
              style: FilledButton.styleFrom(
                backgroundColor: tokens.tonal,
                foregroundColor: tokens.onTonal,
                elevation: 0,
                minimumSize: Size.zero,
                padding: const EdgeInsets.only(left: 10, right: 14),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SymbolIcon(MaterialSymbols.upload, size: 18),
                  const SizedBox(width: 4),
                  Text('推送 $_pushCount'),
                ],
              ),
            ),
          )
        else if (canDownload)
          IconButton(
            key: const ValueKey('project-card-download'),
            tooltip: '下载',
            constraints: const BoxConstraints.tightFor(width: 44, height: 48),
            padding: EdgeInsets.zero,
            icon: const SymbolIcon(MaterialSymbols.download, size: 22),
            color: tokens.ink,
            onPressed: widget.cloudBusy ? null : widget.onCache,
          ),
        IconButton(
          key: const ValueKey('project-card-more'),
          tooltip: '更多操作',
          constraints: const BoxConstraints.tightFor(width: 44, height: 48),
          padding: EdgeInsets.zero,
          icon: const SymbolIcon(MaterialSymbols.moreHoriz, size: 22),
          color: tokens.mute,
          onPressed: () => unawaited(_openDetails()),
        ),
      ],
    );
  }

  /// 副标题：收藏星与语言、路径/分支/时间、云端缓存摘要。保留原有所有
  /// key（call_split_outlined、cloud-cache-status、cloud-cache-time）与
  /// 截断、Tooltip、200% 不溢出的逻辑，只把原本分散在行内的几块收进
  /// ProjectRow 的 subtitle 槽。
  Widget _buildSubtitle(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final project = widget.project;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 收藏星与语言：原名字行的附属，挪到副标题顶部。行上语言只用字色，
        // 不画底（小标签画底会变胶囊，违反单一圆角）。
        if (project.favorite || project.language.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (project.favorite) ...[
                  Icon(Icons.star_rounded, size: 14, color: scheme.tertiary),
                  const SizedBox(width: 4),
                ],
                if (project.language.isNotEmpty)
                  Flexible(
                    child: Text(
                      languageLabel(project.language),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontSize: 11,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        // 路径 + 分支 / 时间。
        LayoutBuilder(
          builder: (context, constraints) {
            final scale = MediaQuery.textScalerOf(context).scale(1);
            final showOpenedAt = constraints.maxWidth >= 172 && scale < 1.6;
            return Row(
              children: [
                Expanded(
                  child: Tooltip(
                    message: project.path,
                    waitDuration: const Duration(milliseconds: 500),
                    child: _LeftEllipsisText(
                      project.path,
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                        fontSize: 11,
                      ),
                    ),
                  ),
                ),
                if (_gitBranch != null) ...[
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth * 0.5,
                    ),
                    child: Tooltip(
                      message: _gitBranch!,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.call_split_outlined,
                            size: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              _gitBranch!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ] else if (showOpenedAt) ...[
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 88),
                    child: Text(
                      _timeAgo(project.lastOpenedAt),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.5),
                        fontSize: 10,
                      ),
                    ),
                  ),
                ],
              ],
            );
          },
        ),
        // 云端缓存摘要。
        if (project.isCloud && widget.cacheStatus != null) ...[
          const SizedBox(height: 6),
          _CloudCacheSummary(status: widget.cacheStatus!),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final project = widget.project;

    // 行主体用第 2 步共用件 ProjectRow。三点直接弹详情（_openDetails），
    // 不再先出一份 PopupMenu 再点一次；八个动作与门槛由 _menuEntries 经
    // 详情弹层的「更多」与底排保留。多选态三点让位。
    return ProjectRow(
      projectId: project.id,
      name: project.name,
      iconPath: project.iconPath,
      projectPath: project.path,
      language: project.language,
      statusLabel: '',
      metrics: _metrics,
      subtitle: widget.home
          ? _buildHomeSubtitle(context)
          : _buildSubtitle(context),
      nameTrailing: widget.home && project.favorite
          ? Padding(
              padding: const EdgeInsets.only(left: 5),
              child: SymbolIcon(
                MaterialSymbols.starFill,
                size: 14,
                color: qfliTokens(context).wait,
                semanticLabel: '已收藏',
              ),
            )
          : null,
      downloadProgress:
          widget.home && widget.copyStatus?.phase == LocalCopyPhase.downloading
          ? widget.copyStatus?.progress ?? 0
          : null,
      leading: _buildLeading(context),
      selected: widget.selectionMode && widget.selected,
      onTap: _handleTap,
      onLongPress: widget.onLongPress,
      trailing: widget.selectionMode
          ? null
          : widget.home
          ? _buildHomeTrailing(context)
          : IconButton(
              key: const ValueKey('project-card-more'),
              tooltip: '更多操作',
              icon: const Icon(Icons.more_vert, size: 20),
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
              onPressed: () => unawaited(_openDetails()),
            ),
    );
  }
}

/// R8: show the last complete manifest separately from live download progress.
class _CloudCacheSummary extends StatelessWidget {
  const _CloudCacheSummary({required this.status});
  final CloudCacheStatus status;

  static String _label(StudioLocalizations l10n, CloudCacheStatus status) =>
      switch (status.phase) {
        CloudCachePhase.notCached => l10n.cacheNotCached,
        CloudCachePhase.caching => l10n.cacheCaching,
        CloudCachePhase.cached => l10n.cacheCached,
        CloudCachePhase.failed => l10n.cacheFailed,
      };

  static String _counts(StudioLocalizations l10n, CloudCacheStatus status) =>
      status.phase == CloudCachePhase.caching
      ? l10n.cacheFileProgress(status.completedFiles, status.totalFiles)
      : l10n.cacheFileCount(status.fileCount);

  static String _size(CloudCacheStatus status) => _bytes(
    status.phase == CloudCachePhase.caching
        ? status.downloadedBytes
        : status.bytes,
  );

  static String? _time(StudioLocalizations l10n, CloudCacheStatus status) {
    final cachedAt = status.cachedAt?.toLocal();
    if (cachedAt == null) return null;
    return l10n.cacheTime(
      '${cachedAt.year}-${_two(cachedAt.month)}-${_two(cachedAt.day)} '
      '${_two(cachedAt.hour)}:${_two(cachedAt.minute)}',
    );
  }

  /// 长按或悬停时给出的完整说明：状态、文件数、大小、时间和错误。
  static String describe(StudioLocalizations l10n, CloudCacheStatus status) => [
    _label(l10n, status),
    [_counts(l10n, status), _size(status), ?_time(l10n, status)].join(' · '),
    if (status.cachedAt != null) l10n.cacheSnapshotHint,
    ?status.error,
  ].join('\n');

  @override
  Widget build(BuildContext context) {
    final l10n = StudioLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final label = _label(l10n, status);
    final downloading = status.phase == CloudCachePhase.caching;
    final counts = _counts(l10n, status);
    final bytes = _size(status);
    final time = _time(l10n, status);
    return Tooltip(
      message: describe(l10n, status),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '$label · $counts · $bytes',
            key: const ValueKey('cloud-cache-status'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: status.phase == CloudCachePhase.failed
                  ? scheme.error
                  : scheme.onSurfaceVariant,
            ),
          ),
          if (time != null)
            Text(
              time,
              key: const ValueKey('cloud-cache-time'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          if (downloading) ...[
            const SizedBox(height: 4),
            LinearProgressIndicator(
              value: status.totalFiles <= 0
                  ? null
                  : (status.completedFiles / status.totalFiles).clamp(0.0, 1.0),
            ),
          ],
        ],
      ),
    );
  }

  static String _two(int value) => value.toString().padLeft(2, '0');
  static String _bytes(int count) {
    if (count < 1024) return '$count B';
    if (count < 1024 * 1024) return '${(count / 1024).toStringAsFixed(1)} KiB';
    if (count < 1024 * 1024 * 1024) {
      return '${(count / (1024 * 1024)).toStringAsFixed(1)} MiB';
    }
    return '${(count / (1024 * 1024 * 1024)).toStringAsFixed(1)} GiB';
  }
}

/// 单行文本，宽度不足时从左侧截断（保留尾部），供路径副标题使用：
/// 路径的辨识信息在后半段，原生 [TextOverflow.ellipsis] 只会截掉尾部。
class _LeftEllipsisText extends StatelessWidget {
  const _LeftEllipsisText(this.text, {this.style});

  final String text;
  final TextStyle? style;

  static const String _ellipsis = '…';

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = style ?? DefaultTextStyle.of(context).style;
    final textDirection = Directionality.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth.isFinite &&
            _widthOf(text, effectiveStyle, textDirection) >
                constraints.maxWidth) {
          return Text(
            _truncateFromStart(text, effectiveStyle, constraints.maxWidth),
            maxLines: 1,
            style: effectiveStyle,
          );
        }
        return Text(text, maxLines: 1, style: effectiveStyle);
      },
    );
  }

  double _widthOf(String value, TextStyle style, TextDirection direction) {
    final painter = TextPainter(
      text: TextSpan(text: value, style: style),
      maxLines: 1,
      textDirection: direction,
    )..layout();
    return painter.width;
  }

  String _truncateFromStart(String value, TextStyle style, double maxWidth) {
    final direction = TextDirection.ltr;
    // 二分查找最小丢弃前缀数，使「… + 后缀」不超宽。
    var lo = 0;
    var hi = value.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (_widthOf(_ellipsis + value.substring(mid), style, direction) <=
          maxWidth) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    var drop = lo;
    // 截断点推进到首个分隔符之后，省略号后从完整路径段开始；
    // 多丢弃只会更窄，不会超宽。
    for (var i = drop; i < value.length; i++) {
      if (value.codeUnitAt(i) == 0x2F || value.codeUnitAt(i) == 0x5C) {
        drop = i + 1;
        break;
      }
    }
    return _ellipsis + value.substring(drop);
  }
}
