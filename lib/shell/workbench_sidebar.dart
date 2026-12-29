import 'package:flutter/material.dart';

import '../i18n/studio_localizations.dart';
import '../layout/breakpoints.dart';
import '../models/project.dart';
import '../theme/qfli_tokens.dart';
import 'workbench_chrome.dart';

/// The single 208-wide left column of the desktop shell.
///
/// Replaces the old 80dp [WorkbenchActivityRail] plus the 300-wide
/// [WorkbenchExplorer] projects page. Contents follow preview/index.html:
/// brand, the four first-level entries (项目、会话、工具、教程), the favourite
/// projects, then 设置 and 我的 at the bottom. Window widths follow
/// design.md's four bands: 1280+ 208 labels, 720–1100 64 icons, below 720
/// the caller wraps this in a Drawer.
class WorkbenchSidebar extends StatelessWidget {
  const WorkbenchSidebar({
    super.key,
    required this.selected,
    required this.onSelected,
    required this.favorites,
    required this.onOpenFavorite,
    this.avatarImage,
    this.accountLabel,
    this.width = Breakpoints.sidebarExpandedWidth,
    this.showBrand = true,
  });

  final WorkbenchActivity selected;
  final ValueChanged<WorkbenchActivity> onSelected;
  final List<Project> favorites;
  final ValueChanged<Project> onOpenFavorite;
  final ImageProvider? avatarImage;
  final String? accountLabel;
  final double width;
  final bool showBrand;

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

  bool get _iconOnly => width <= Breakpoints.sidebarCollapsedWidth + 8;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l = StudioLocalizations.of(context);
    final iconOnly = _iconOnly;
    return Container(
      key: sidebarKey,
      width: width,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(right: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SafeArea(
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showBrand)
              _brand(scheme, iconOnly)
            else
              const SizedBox(height: 8),
            for (final activity in _top)
              _entry(context, activity, l, scheme, iconOnly),
            if (!iconOnly && favorites.isNotEmpty) ...[
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  l.isEnglish
                      ? 'Favorites'
                      : l.isTraditionalChinese
                      ? '收藏'
                      : '收藏',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Flexible(
                child: ListView(
                  key: favoriteSectionKey,
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  children: [
                    for (final project in favorites)
                      _favoriteEntry(context, project, scheme),
                  ],
                ),
              ),
            ] else
              const Spacer(),
            _entry(context, WorkbenchActivity.settings, l, scheme, iconOnly),
            _avatarEntry(context, l, scheme, iconOnly),
            const SizedBox(height: 6),
          ],
        ),
      ),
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
            Text(
              'QFLIStudioN',
              style: TextStyle(
                color: scheme.onSurface,
                fontWeight: FontWeight.w700,
                fontSize: 15,
                letterSpacing: 0.2,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _entry(
    BuildContext context,
    WorkbenchActivity activity,
    StudioLocalizations l,
    ColorScheme scheme,
    bool iconOnly,
  ) {
    final selected = this.selected == activity;
    final label = WorkbenchActivityRail.labelFor(activity, l);
    final tooltip = WorkbenchActivityRail.tooltipFor(activity, l);
    final icon = _iconFor(activity);
    if (iconOnly) {
      return SizedBox(
        width: width,
        height: 48,
        child: Tooltip(
          message: tooltip,
          child: InkWell(
            key: itemKey(activity),
            onTap: () => onSelected(activity),
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 48,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? scheme.secondaryContainer : null,
                  borderRadius: QfliTokens.radiusAll,
                ),
                child: Icon(
                  icon,
                  size: 20,
                  color: selected
                      ? scheme.onSecondaryContainer
                      : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          key: itemKey(activity),
          borderRadius: QfliTokens.radiusAll,
          onTap: () => onSelected(activity),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: selected ? scheme.secondaryContainer : null,
              borderRadius: QfliTokens.radiusAll,
            ),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 19,
                  color: selected
                      ? scheme.onSecondaryContainer
                      : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: selected
                          ? scheme.onSecondaryContainer
                          : scheme.onSurface,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _favoriteEntry(
    BuildContext context,
    Project project,
    ColorScheme scheme,
  ) {
    final tokens = qfliTokens(context);
    final hue = tokens.avatarHueForProject(project.id.hashCode.abs());
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: InkWell(
        key: favoriteKey(project.id),
        borderRadius: QfliTokens.radiusAll,
        onTap: () => onOpenFavorite(project),
        child: SizedBox(
          height: 32,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: hue.bg,
                    borderRadius: QfliTokens.radiusAll,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    project.name.isEmpty ? '?' : project.name[0].toUpperCase(),
                    style: TextStyle(
                      color: hue.ink,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    project.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(
                      context,
                    ).textTheme.labelMedium?.copyWith(color: scheme.onSurface),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _avatarEntry(
    BuildContext context,
    StudioLocalizations l,
    ColorScheme scheme,
    bool iconOnly,
  ) {
    final selected = this.selected == WorkbenchActivity.profile;
    final label = l.profile;
    final initial = (accountLabel ?? '').trim();
    final avatar = avatarImage;
    Widget circle() => Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? scheme.primary : scheme.outlineVariant,
        ),
        color: scheme.surfaceContainerHigh,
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
        height: 48,
        child: Tooltip(
          message: label,
          child: InkWell(
            key: itemKey(WorkbenchActivity.profile),
            onTap: () => onSelected(WorkbenchActivity.profile),
            child: Center(child: circle()),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: InkWell(
        key: itemKey(WorkbenchActivity.profile),
        borderRadius: QfliTokens.radiusAll,
        onTap: () => onSelected(WorkbenchActivity.profile),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: selected ? scheme.secondaryContainer : null,
            borderRadius: QfliTokens.radiusAll,
          ),
          child: Row(
            children: [
              circle(),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: selected
                        ? scheme.onSecondaryContainer
                        : scheme.onSurface,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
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

  static IconData _iconFor(WorkbenchActivity activity) => switch (activity) {
    WorkbenchActivity.explorer => Icons.grid_view_outlined,
    WorkbenchActivity.agents => Icons.forum_outlined,
    WorkbenchActivity.tools => Icons.handyman_outlined,
    WorkbenchActivity.tutorial => Icons.menu_book_outlined,
    WorkbenchActivity.settings => Icons.settings_outlined,
    WorkbenchActivity.profile => Icons.person_outline,
  };
}
