import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../git/git_branch_label.dart';
import '../models/project.dart';
import '../models/cloud_project.dart';
import '../i18n/studio_localizations.dart';
import '../services/app_paths.dart';
import '../services/file_service.dart';
import 'language_badge.dart';

enum ProjectCardAction {
  open,
  reveal,
  remove,
  favorite,
  export,
  share,
  cache,
  clearCache,
}

/// 主页的项目卡片 — MD3 outlined 风格。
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
  });

  final Project project;
  final VoidCallback onOpen;
  final VoidCallback onRemove;
  final int gitRefreshRevision;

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
  bool _hovering = false;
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

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: Card(
        margin: EdgeInsets.zero,
        elevation: _hovering ? 1 : 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: _hovering
                ? scheme.outline.withValues(alpha: 0.5)
                : scheme.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onOpen,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.only(
              left: 14,
              top: 12,
              bottom: 12,
              right: 4,
            ),
            child: Row(
              children: [
                // 项目类型图标。
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: iconBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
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
                            LanguageBadge(language: project.language, size: 26),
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

                // ── 右侧菜单 ──
                PopupMenuButton<ProjectCardAction>(
                  tooltip: '更多操作',
                  icon: Icon(
                    Icons.more_vert,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                  padding: EdgeInsets.zero,
                  splashRadius: 20,
                  onSelected: (action) {
                    switch (action) {
                      case ProjectCardAction.open:
                        widget.onOpen();
                      case ProjectCardAction.reveal:
                        unawaited(
                          FileService.revealInFileManager(project.path),
                        );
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
                    }
                  },
                  itemBuilder: (context) => [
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
                    if (_canExport &&
                        widget.onExport != null &&
                        !project.isCloud)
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
                    if (widget.onShare != null &&
                        (project.isCloud || _canExport))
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
                            const Icon(
                              Icons.cleaning_services_outlined,
                              size: 20,
                            ),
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
                  ],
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
