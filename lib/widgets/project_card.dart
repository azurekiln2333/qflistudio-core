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
import 'language_badge.dart';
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
  });

  final Project project;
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

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final project = widget.project;
    final l10n = StudioLocalizations.of(context);

    // 云端项目用 tertiary 色系区分。
    final iconBg = project.isCloud
        ? scheme.tertiaryContainer
        : scheme.primaryContainer;
    final iconFg = project.isCloud
        ? scheme.onTertiaryContainer
        : scheme.onPrimaryContainer;

    // 多选态：点行是勾选不是进详情；菜单让位。云项目不能进工作区，不可选。
    final selectable = widget.onToggleSelect != null;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: _handleTap,
        onLongPress: widget.onLongPress,
        mouseCursor: SystemMouseCursors.click,
        child: ColoredBox(
          color: widget.selectionMode && widget.selected
              ? scheme.secondaryContainer
              : const Color(0x00000000),
          child: Padding(
            padding: const EdgeInsets.only(
              left: 14,
              top: 12,
              bottom: 12,
              right: 4,
            ),
            child: Row(
              children: [
                // 项目类型图标。头像方块圆角与全应用一致：8。多选态换成勾/框。
                Container(
                  key: const ValueKey('project-avatar'),
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: widget.selectionMode && widget.selected
                        ? scheme.primary
                        : iconBg,
                    borderRadius: QfliTokens.radiusAll,
                    border: widget.selectionMode && !widget.selected
                        ? Border.all(color: scheme.outline, width: 1.5)
                        : null,
                  ),
                  child: widget.selectionMode
                      ? Icon(
                          widget.selected
                              ? Icons.check
                              : (selectable ? null : Icons.block),
                          size: 22,
                          color: widget.selected
                              ? scheme.onPrimary
                              : scheme.onSurfaceVariant,
                        )
                      : Icon(
                          project.isCloud
                              ? Icons.cloud_outlined
                              : Icons.folder_outlined,
                          size: 22,
                          color: iconFg,
                        ),
                ),
                const SizedBox(width: 14),

                // ── 中间信息 ──
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // 第一行：名称 + 收藏 + 语言
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              project.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.1,
                              ),
                            ),
                          ),
                          if (project.favorite) ...[
                            const SizedBox(width: 4),
                            Icon(
                              Icons.star_rounded,
                              size: 15,
                              color: scheme.tertiary,
                            ),
                          ],
                          if (project.language.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            // 行上语言只用字色，不画底：小标签画底会变成胶囊，
                            // 违反单一圆角（design.md）。徽章图标挪到详情。
                            Text(
                              languageLabel(project.language),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.labelSmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),

                      // 第二行：路径 + 时间
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final scale = MediaQuery.textScalerOf(
                            context,
                          ).scale(1);
                          final showOpenedAt =
                              constraints.maxWidth >= 172 && scale < 1.6;
                          return Row(
                            children: [
                              Expanded(
                                child: Tooltip(
                                  message: project.path,
                                  waitDuration: const Duration(
                                    milliseconds: 500,
                                  ),
                                  child: _LeftEllipsisText(
                                    project.path,
                                    style: textTheme.bodySmall?.copyWith(
                                      color: scheme.onSurfaceVariant.withValues(
                                        alpha: 0.7,
                                      ),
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
                                            style: textTheme.bodySmall
                                                ?.copyWith(
                                                  color:
                                                      scheme.onSurfaceVariant,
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
                                  constraints: const BoxConstraints(
                                    maxWidth: 88,
                                  ),
                                  child: Text(
                                    _timeAgo(project.lastOpenedAt),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.labelSmall?.copyWith(
                                      color: scheme.onSurfaceVariant.withValues(
                                        alpha: 0.5,
                                      ),
                                      fontSize: 10,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                      if (project.isCloud && widget.cacheStatus != null) ...[
                        const SizedBox(height: 6),
                        _CloudCacheSummary(status: widget.cacheStatus!),
                      ],
                    ],
                  ),
                ),

                // ── 右侧菜单 ── 多选态让位，不出菜单。
                if (!widget.selectionMode)
                  PopupMenuButton<ProjectCardAction>(
                  tooltip: '更多操作',
                  icon: Icon(
                    Icons.more_vert,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                  padding: EdgeInsets.zero,
                  splashRadius: 20,
                  onSelected: _dispatch,
                  itemBuilder: (context) => _menuEntries(l10n),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// R8: show the last complete manifest separately from live download progress.
class _CloudCacheSummary extends StatelessWidget {
  const _CloudCacheSummary({required this.status});
  final CloudCacheStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = StudioLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final label = switch (status.phase) {
      CloudCachePhase.notCached => l10n.cacheNotCached,
      CloudCachePhase.caching => l10n.cacheCaching,
      CloudCachePhase.cached => l10n.cacheCached,
      CloudCachePhase.failed => l10n.cacheFailed,
    };
    final downloading = status.phase == CloudCachePhase.caching;
    final counts = downloading
        ? l10n.cacheFileProgress(status.completedFiles, status.totalFiles)
        : l10n.cacheFileCount(status.fileCount);
    final bytes = _bytes(downloading ? status.downloadedBytes : status.bytes);
    final cachedAt = status.cachedAt?.toLocal();
    final time = cachedAt == null
        ? null
        : l10n.cacheTime(
            '${cachedAt.year}-${_two(cachedAt.month)}-${_two(cachedAt.day)} '
            '${_two(cachedAt.hour)}:${_two(cachedAt.minute)}',
          );
    final details = [counts, bytes, ?time].join(' · ');
    return Tooltip(
      message: [
        label,
        details,
        if (status.cachedAt != null) l10n.cacheSnapshotHint,
        if (status.error != null) status.error!,
      ].join('\n'),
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
