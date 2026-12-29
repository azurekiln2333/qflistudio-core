import 'package:flutter/material.dart';

import '../i18n/studio_localizations.dart';
import '../layout/breakpoints.dart';
import '../models/project.dart';
import '../theme/qfli_motion.dart';
import '../theme/qfli_tokens.dart';
import 'workbench_chrome.dart';

/// 侧栏「会话」菜单项的徽标计数。
///
/// 等你（blocked）用醒目色，工作中（working）用普通次要色，都为 0 时不
/// 显示徽标。计数由接线方用 agent_status_order 的 statusCounts 算出传入。
class SidebarSessionsBadge {
  const SidebarSessionsBadge({required this.working, required this.waiting});

  /// 工作中（普通色）。
  final int working;

  /// 等你（醒目色）。
  final int waiting;

  /// 是否显示任何徽标。
  bool get isEmpty => working <= 0 && waiting <= 0;
}

/// The single 208-wide left column of the desktop shell.
///
/// Replaces the old 80dp [WorkbenchActivityRail] plus the 300-wide
/// [WorkbenchExplorer] projects page. Contents follow reference/desktop-home.png:
/// the four first-level entries (项目、会话、工具、教程), the favourite
/// projects, then 设置 and 我的 at the bottom. Window widths follow
/// design.md's four bands: 1280+ 208 labels, 720–1100 64 icons, below 720
/// the caller wraps this in a Drawer.
class WorkbenchSidebar extends StatelessWidget {
  const WorkbenchSidebar({
    super.key,
    required this.selected,
    required this.onSelected,
    this.favorites = const <Project>[],
    this.onOpenFavorite,
    this.avatarImage,
    this.accountLabel,
    this.projectCount,
    this.sessionCount,
    this.width = Breakpoints.sidebarExpandedWidth,
    this.showBrand = true,
    this.sessionsBadge,
    this.projectList = const <Project>[],
    this.currentProjectId,
    this.onOpenProject,
  });

  final WorkbenchActivity selected;
  final ValueChanged<WorkbenchActivity> onSelected;

  /// 收藏项目列表。只在「主页态」（[projectList] 为空）显示；项目态被
  /// [projectList] 切换列表取代。收藏功能不删：主区项目表的「收藏」筛选
  /// 仍可进入。
  final List<Project> favorites;

  /// 打开收藏 / 切换列表里一个项目。
  final ValueChanged<Project>? onOpenFavorite;
  final ImageProvider? avatarImage;
  final String? accountLabel;
  final int? projectCount;
  final int? sessionCount;
  final double width;
  final bool showBrand;

  /// 「会话」菜单项的徽标计数。null 或 [SidebarSessionsBadge.isEmpty] 不显示。
  final SidebarSessionsBadge? sessionsBadge;

  /// 项目态的「切换项目」列表（当前项目 + 收藏，组内按最近打开）。非空即
  /// 项目态，替换掉收藏列表；空则回退到主页态的收藏列表。左栏不放 Agents
  /// 列表（与会话页重复）。
  final List<Project> projectList;

  /// 当前打开的项目 id，用于在切换列表里高亮。
  final String? currentProjectId;

  /// 打开切换列表里一个项目。null 时退回 [onOpenFavorite]。
  final ValueChanged<Project>? onOpenProject;

  static const ValueKey<String> sidebarKey = ValueKey<String>(
    'workbench-sidebar',
  );
  static const ValueKey<String> favoriteSectionKey = ValueKey<String>(
    'workbench-sidebar-favorites',
  );
  static const ValueKey<String> brandKey = ValueKey<String>(
    'workbench-sidebar-brand',
  );

  static ValueKey<String> itemKey(WorkbenchActivity activity) =>
      ValueKey<String>('workbench-sidebar-${activity.name}');
  static ValueKey<String> favoriteKey(String projectId) =>
      ValueKey<String>('workbench-sidebar-fav-$projectId');

  static const List<WorkbenchActivity> _top = <WorkbenchActivity>[
    WorkbenchActivity.explorer,
    WorkbenchActivity.agents,
    WorkbenchActivity.tools,
    WorkbenchActivity.tutorial,
  ];

  static const double _itemHeight = 34;
  static const double _itemGap = 2;
  static const double _iconItemHeight = 44;

  /// 选中胶囊的统一动效（先用 200ms easeOutCubic，t17 的动效 token 出来后
  /// 再换成 token）。
  static const Duration pillSlideDuration = Duration(milliseconds: 200);
  static const Curve pillSlideCurve = Curves.easeOutCubic;

  bool get _iconOnly => width <= Breakpoints.sidebarCollapsedWidth + 8;

  static String labelFor(WorkbenchActivity activity, StudioLocalizations l) =>
      switch (activity) {
        WorkbenchActivity.explorer => l.isEnglish ? 'Projects' : '项目',
        WorkbenchActivity.agents =>
          l.isEnglish
              ? 'Sessions'
              : l.isTraditionalChinese
              ? '工作階段'
              : '会话',
        WorkbenchActivity.tools => l.tools,
        WorkbenchActivity.tutorial => l.tutorial,
        WorkbenchActivity.settings => WorkbenchActivityRail.settingsLabel(l),
        WorkbenchActivity.profile => l.profile,
      };

  static String tooltipFor(WorkbenchActivity activity, StudioLocalizations l) {
    final label = labelFor(activity, l);
    final keys = switch (activity) {
      WorkbenchActivity.explorer => 'Ctrl+Shift+E',
      WorkbenchActivity.agents => 'Ctrl+Shift+A',
      WorkbenchActivity.settings => 'Ctrl+,',
      _ => null,
    };
    return keys == null ? label : '$label ($keys)';
  }

  /// 打开一个项目：优先 [onOpenProject]（项目态切换列表），退回
  /// [onOpenFavorite]（主页收藏列表）。
  void _openProject(Project project) {
    final opener = onOpenProject ?? onOpenFavorite;
    opener?.call(project);
  }

  int? _countFor(WorkbenchActivity activity) => switch (activity) {
    WorkbenchActivity.explorer => projectCount,
    WorkbenchActivity.agents => sessionCount,
    _ => null,
  };

  BoxDecoration _selectedDecoration(
    BuildContext context,
    ColorScheme scheme,
    QfliTokens? tokens,
  ) {
    if (tokens == null) {
      return BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: QfliTokens.radiusAll,
      );
    }
    // 选中项是白色圆角胶囊（夜间黑），右侧灰色计数，层次靠 1px 细描边（t15）。
    return BoxDecoration(
      color: tokens.card,
      borderRadius: QfliTokens.radiusAll,
      border: Border.all(color: tokens.line, width: 0.75),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = Theme.of(context).extension<QfliTokens>();
    final l = StudioLocalizations.of(context);
    final iconOnly = _iconOnly;
    // 项目态（有切换列表）隐藏主页的收藏列表，换成精简的切换项目列表；
    // 收藏功能不删，主区项目表的「收藏」筛选仍可进入。
    final projectMode = projectList.isNotEmpty;
    final topIndex = _top.indexOf(selected);
    const slideDuration = WorkbenchSidebar.pillSlideDuration;
    const slideCurve = WorkbenchSidebar.pillSlideCurve;

    // 用 Material 而不是 Container 上色：侧栏里的 InkWell（如 profile 项）
    // 需要 Material 祖先渲染墨水效果，截图宿主不套 MaterialApp 也能过。
    return Material(
      key: sidebarKey,
      color: tokens?.bgDesktop ?? scheme.surface,
      child: SizedBox(
        width: width,
        child: SafeArea(
          right: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showBrand)
                _brand(scheme, iconOnly)
              else
                const SizedBox(height: 2),
              Expanded(
                child: ScrollConfiguration(
                  behavior: ScrollConfiguration.of(
                    context,
                  ).copyWith(scrollbars: false),
                  child: ListView(
                    padding: EdgeInsets.zero,
                    children: [
                      _buildTopNav(
                        context,
                        l: l,
                        scheme: scheme,
                        tokens: tokens,
                        iconOnly: iconOnly,
                        topIndex: topIndex,
                        slideDuration: slideDuration,
                        slideCurve: slideCurve,
                      ),
                      if (!iconOnly &&
                          !projectMode &&
                          favorites.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Text(
                            l.isEnglish ? 'Favorites' : '收藏',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color:
                                      tokens?.mute ?? scheme.onSurfaceVariant,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Column(
                          key: favoriteSectionKey,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final project in favorites)
                              _favoriteEntry(context, project, scheme, tokens),
                          ],
                        ),
                      ],
                      if (!iconOnly && projectMode) ...[
                        const SizedBox(height: 18),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Text(
                            l.isEnglish ? 'Switch project' : '切换项目',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color:
                                      tokens?.mute ?? scheme.onSurfaceVariant,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Column(
                          key: switchSectionKey,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final project in projectList)
                              _favoriteEntry(
                                context,
                                project,
                                scheme,
                                tokens,
                                selected: project.id == currentProjectId,
                                onTap: () => _openProject(project),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              _SidebarEntry(
                key: itemKey(WorkbenchActivity.settings),
                iconOnly: iconOnly,
                width: width,
                height: iconOnly ? _iconItemHeight : _itemHeight,
                selected: selected == WorkbenchActivity.settings,
                selectedDecoration: _selectedDecoration(
                  context,
                  scheme,
                  tokens,
                ),
                showOwnPill: true,
                tooltip: tooltipFor(WorkbenchActivity.settings, l),
                icon: _iconFor(
                  WorkbenchActivity.settings,
                  selected: selected == WorkbenchActivity.settings,
                ),
                label: labelFor(WorkbenchActivity.settings, l),
                tokens: tokens,
                scheme: scheme,
                onTap: () => onSelected(WorkbenchActivity.settings),
              ),
              const SizedBox(height: _itemGap),
              _avatarEntry(context, l, scheme, tokens, iconOnly),
              const SizedBox(height: 10),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopNav(
    BuildContext context, {
    required StudioLocalizations l,
    required ColorScheme scheme,
    required QfliTokens? tokens,
    required bool iconOnly,
    required int topIndex,
    required Duration slideDuration,
    required Curve slideCurve,
  }) {
    final rowStride = (iconOnly ? _iconItemHeight : _itemHeight) + _itemGap;
    final pillHeight = iconOnly ? 34.0 : _itemHeight;
    final pillTop = topIndex >= 0
        ? topIndex * rowStride + (iconOnly ? (_iconItemHeight - 34) / 2 : 0)
        : 0.0;
    return Stack(
      children: [
        if (topIndex >= 0)
          AnimatedPositioned(
            duration: slideDuration,
            curve: slideCurve,
            top: pillTop,
            left: iconOnly ? (width - 44) / 2 : 10,
            right: iconOnly ? (width - 44) / 2 : 10,
            height: pillHeight,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: _selectedDecoration(context, scheme, tokens),
              ),
            ),
          ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < _top.length; i++) ...[
              if (i > 0) const SizedBox(height: _itemGap),
              _SidebarEntry(
                key: itemKey(_top[i]),
                iconOnly: iconOnly,
                width: width,
                height: iconOnly ? _iconItemHeight : _itemHeight,
                selected: selected == _top[i],
                selectedDecoration: _selectedDecoration(
                  context,
                  scheme,
                  tokens,
                ),
                showOwnPill: false,
                tooltip: tooltipFor(_top[i], l),
                icon: _iconFor(_top[i], selected: selected == _top[i]),
                label: labelFor(_top[i], l),
                count: _countFor(_top[i]),
                badge: _top[i] == WorkbenchActivity.agents
                    ? sessionsBadge
                    : null,
                tokens: tokens,
                scheme: scheme,
                onTap: () => onSelected(_top[i]),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _brand(ColorScheme scheme, bool iconOnly) {
    if (iconOnly) {
      return SizedBox(
        key: brandKey,
        height: 56,
        child: Center(
          child: Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: scheme.primary,
              borderRadius: QfliTokens.radiusAll,
            ),
            alignment: Alignment.center,
            child: Text(
              'Q',
              style: TextStyle(
                color: scheme.onPrimary,
                fontWeight: FontWeight.w700,
                fontSize: 15,
              ),
            ),
          ),
        ),
      );
    }
    return SizedBox(
      key: brandKey,
      height: 56,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: scheme.primary,
                borderRadius: QfliTokens.radiusAll,
              ),
              alignment: Alignment.center,
              child: Text(
                'Q',
                style: TextStyle(
                  color: scheme.onPrimary,
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'QFLIStudioN',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _favoriteEntry(
    BuildContext context,
    Project project,
    ColorScheme scheme,
    QfliTokens? tokens, {
    bool selected = false,
    VoidCallback? onTap,
  }) {
    final resolvedTokens = tokens ?? qfliTokens(context);
    final hue = resolvedTokens.avatarHueForProject(project.id.hashCode.abs());
    return _SidebarHoverTile(
      key: favoriteKey(project.id),
      height: _itemHeight,
      selected: selected,
      selectedDecoration: selected
          ? _selectedDecoration(context, scheme, tokens)
          : null,
      tokens: tokens,
      scheme: scheme,
      onTap: onTap ?? () => _openProject(project),
      child: Row(
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: hue.bg,
              borderRadius: QfliTokens.radiusAll,
            ),
            alignment: Alignment.center,
            child: Text(
              project.name.isEmpty
                  ? '?'
                  : project.name.characters.first.toUpperCase(),
              style: TextStyle(
                color: hue.ink,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              project.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: tokens?.ink ?? scheme.onSurface,
                fontSize: 13.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _avatarEntry(
    BuildContext context,
    StudioLocalizations l,
    ColorScheme scheme,
    QfliTokens? tokens,
    bool iconOnly,
  ) {
    final selected = this.selected == WorkbenchActivity.profile;
    final label = l.profile;
    final initial = (accountLabel ?? '').trim();
    final avatar = avatarImage;
    Widget circle() => Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected
              ? scheme.primary
              : (tokens?.outline ?? scheme.outlineVariant),
        ),
        color: tokens?.panel ?? scheme.surfaceContainerHigh,
      ),
      clipBehavior: Clip.antiAlias,
      child: avatar != null
          ? Image(
              image: avatar,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stack) =>
                  _avatarFallback(scheme, initial),
            )
          : _avatarFallback(scheme, initial),
    );
    if (iconOnly) {
      return SizedBox(
        width: width,
        height: _iconItemHeight,
        child: Tooltip(
          message: label,
          child: InkWell(
            key: itemKey(WorkbenchActivity.profile),
            borderRadius: QfliTokens.radiusAll,
            onTap: () => onSelected(WorkbenchActivity.profile),
            child: Center(child: circle()),
          ),
        ),
      );
    }
    return _SidebarHoverTile(
      key: itemKey(WorkbenchActivity.profile),
      height: _itemHeight,
      selected: selected,
      selectedDecoration: _selectedDecoration(context, scheme, tokens),
      tokens: tokens,
      scheme: scheme,
      onTap: () => onSelected(WorkbenchActivity.profile),
      child: Row(
        children: [
          circle(),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: tokens?.ink ?? scheme.onSurface,
                fontSize: 13.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _avatarFallback(ColorScheme scheme, String initial) {
    if (initial.isEmpty) {
      return Icon(
        Icons.person_outline,
        size: 14,
        color: scheme.onSurfaceVariant,
      );
    }
    return Center(
      child: Text(
        initial.characters.first.toUpperCase(),
        style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
      ),
    );
  }

  static IconData _iconFor(
    WorkbenchActivity activity, {
    bool selected = false,
  }) => switch (activity) {
    WorkbenchActivity.explorer =>
      selected ? Icons.grid_view_rounded : Icons.grid_view_outlined,
    WorkbenchActivity.agents =>
      selected ? Icons.forum_rounded : Icons.forum_outlined,
    WorkbenchActivity.tools =>
      selected ? Icons.handyman_rounded : Icons.handyman_outlined,
    WorkbenchActivity.tutorial =>
      selected ? Icons.menu_book_rounded : Icons.menu_book_outlined,
    WorkbenchActivity.settings =>
      selected ? Icons.settings_rounded : Icons.settings_outlined,
    WorkbenchActivity.profile =>
      selected ? Icons.person_rounded : Icons.person_outline,
  };
}

class _SidebarEntry extends StatefulWidget {
  const _SidebarEntry({
    super.key,
    required this.iconOnly,
    required this.width,
    required this.height,
    required this.selected,
    required this.selectedDecoration,
    required this.showOwnPill,
    required this.tooltip,
    required this.icon,
    required this.label,
    required this.tokens,
    required this.scheme,
    required this.onTap,
    this.count,
    this.badge,
  });

  final bool iconOnly;
  final double width;
  final double height;
  final bool selected;
  final BoxDecoration selectedDecoration;
  final bool showOwnPill;
  final String tooltip;
  final IconData icon;
  final String label;
  final int? count;
  final QfliTokens? tokens;
  final ColorScheme scheme;
  final VoidCallback onTap;

  /// 「会话」项的徽标计数（等你醒目色、工作中普通色）。null 不显示。
  final SidebarSessionsBadge? badge;

  @override
  State<_SidebarEntry> createState() => _SidebarEntryState();
}

class _SidebarEntryState extends State<_SidebarEntry> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final scheme = widget.scheme;
    final selected = widget.selected;
    final activeFg = tokens?.ink ?? scheme.onSecondaryContainer;
    final normalFg = tokens?.ink ?? scheme.onSurface;
    final iconColor = selected
        ? activeFg
        : (tokens?.mute ?? scheme.onSurfaceVariant);
    final hoverColor = (tokens?.ink ?? scheme.onSurface).withValues(
      alpha: 0.05,
    );
    final tapDuration = QfliMotion.duration(context, QfliMotion.tap);

    if (widget.iconOnly) {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: SizedBox(
          width: widget.width,
          height: widget.height,
          child: Tooltip(
            message: widget.tooltip,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: Center(
                child: AnimatedContainer(
                  duration: tapDuration,
                  width: 44,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: selected && widget.showOwnPill
                      ? widget.selectedDecoration
                      : BoxDecoration(
                          color: _hover && !selected
                              ? hoverColor
                              : Colors.transparent,
                          borderRadius: QfliTokens.radiusAll,
                        ),
                  child: Icon(widget.icon, size: 19, color: iconColor),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Tooltip(
          message: widget.tooltip,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: tapDuration,
              height: widget.height,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: selected && widget.showOwnPill
                  ? widget.selectedDecoration
                  : BoxDecoration(
                      color: _hover && !selected
                          ? hoverColor
                          : Colors.transparent,
                      borderRadius: QfliTokens.radiusAll,
                    ),
              child: Row(
                children: [
                  Icon(widget.icon, size: 16, color: iconColor),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: selected ? activeFg : normalFg,
                        fontSize: 13.5,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                  if (widget.count != null && widget.count! > 0) ...[
                    const SizedBox(width: 8),
                    Text(
                      '${widget.count}',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: tokens?.mute ?? scheme.onSurfaceVariant,
                        fontSize: 12,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                  if (widget.badge != null && !widget.badge!.isEmpty) ...[
                    const SizedBox(width: 8),
                    _SessionsBadge(
                      badge: widget.badge!,
                      tokens: tokens,
                      scheme: scheme,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 「会话」徽标：等你（blocked）醒目色，工作中（working）普通次要色，
/// 各为 0 的段不显示。
class _SessionsBadge extends StatelessWidget {
  const _SessionsBadge({
    required this.badge,
    required this.tokens,
    required this.scheme,
  });

  final SidebarSessionsBadge badge;
  final QfliTokens? tokens;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final label = Theme.of(context).textTheme.labelSmall;
    const figures = [FontFeature.tabularFigures()];
    return Row(
      key: const ValueKey('sidebar-sessions-badge'),
      mainAxisSize: MainAxisSize.min,
      children: [
        if (badge.waiting > 0) ...[
          Text(
            '${badge.waiting}',
            style: label?.copyWith(
              // 等你的数量用醒目色（wait），需要人处理。
              color: tokens?.waitText ?? scheme.error,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              fontFeatures: figures,
            ),
          ),
          if (badge.working > 0) const SizedBox(width: 6),
        ],
        if (badge.working > 0)
          Text(
            '${badge.working}',
            style: label?.copyWith(
              // 工作中用普通次要色。
              color: tokens?.mute ?? scheme.onSurfaceVariant,
              fontSize: 12,
              fontFeatures: figures,
            ),
          ),
      ],
    );
  }
}

class _SidebarHoverTile extends StatefulWidget {
  const _SidebarHoverTile({
    super.key,
    required this.height,
    required this.tokens,
    required this.scheme,
    required this.onTap,
    required this.child,
    this.selected = false,
    this.selectedDecoration,
  });

  final double height;
  final QfliTokens? tokens;
  final ColorScheme scheme;
  final VoidCallback onTap;
  final Widget child;
  final bool selected;
  final BoxDecoration? selectedDecoration;

  @override
  State<_SidebarHoverTile> createState() => _SidebarHoverTileState();
}

class _SidebarHoverTileState extends State<_SidebarHoverTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final hoverColor = (widget.tokens?.ink ?? widget.scheme.onSurface)
        .withValues(alpha: 0.05);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: QfliMotion.duration(context, QfliMotion.tap),
            height: widget.height,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: widget.selected && widget.selectedDecoration != null
                ? widget.selectedDecoration
                : BoxDecoration(
                    color: _hover ? hoverColor : Colors.transparent,
                    borderRadius: QfliTokens.radiusAll,
                  ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
