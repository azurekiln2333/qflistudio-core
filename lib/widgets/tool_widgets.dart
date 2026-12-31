import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../shell/large_screen_controller.dart';
import '../theme/qfli_tokens.dart';
import 'page_styles.dart';

/// Design tokens shared by offline tool cards and detail pages.
///
/// Card heights follow the sibling `netrix` tool app; colours, type, spacing
/// and the single corner follow the workbench design. Kept in one place so the
/// grid and the details cannot drift apart.
abstract final class ToolsTheme {
  /// Horizontal page padding: tight on phones, wider on tablets.
  static double horizontalPadding(double width) =>
      width < 600 ? 16 : (width >= 1200 ? 32 : 24);

  /// 桌面屏边距（design.md 电脑列间距表：22）。
  static const double desktopPagePadding = 22;

  /// Widest the content column grows before it is centred on a large screen.
  static const double contentMaxWidth = 1000;

  /// Maximum card width for standalone inline grids. The tools browser uses
  /// the user's saved column count instead. The height matches netrix; the
  /// phone gap and padding are the design's 8 and 16.
  static const double cardMaxWidth = 360;
  static const double cardHeight = 176;
  static const double cardSpacing = 8;

  /// 桌面卡片间距与最小卡宽（design.md 间距表：卡片间距 12；网格 2–4 列自适应）。
  static const double desktopCardSpacing = 12;
  static const double desktopCardMinWidth = 280;
  static const int desktopMaxColumns = 4;

  static const double cardPadding = 16;

  /// Height of one row in the compact list.
  static const double rowHeight = 72;

  /// The card surface: flat, outlined, and tinted from the scheme so it works
  /// in light and dark without hard-coded colours.
  static BoxDecoration cardDecoration(ColorScheme scheme) => BoxDecoration(
    color: scheme.surfaceContainerLow,
    borderRadius: QfliTokens.radiusAll,
    border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.7)),
  );
}

/// A section heading: icon, title, optional subtitle and trailing action.
///
/// The same widget heads every group on the tools page, so the hierarchy is
/// identical across groups.
class ToolsSectionHeading extends StatelessWidget {
  const ToolsSectionHeading({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final desktop = LargeScreenScope.maybeOf(context) != null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(top: desktop ? 0 : 4),
          child: Icon(
            icon,
            size: desktop ? 16 : 20,
            color: qfliTokens(context).mute,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: PageText.group(context)),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(subtitle!, style: PageText.caption(context)),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// One tool tile: icon, name and a one-line description.
///
/// Layout copied from netrix's `_ToolCard`: a padded `Card`, a header row with
/// the category icon, the favourite toggle and the open button, then the title
/// and a two-line description.
///
/// The whole tile is the tap target, and it is deliberately flat rather than
/// Material-elevated so a grid of them reads as a single surface.
class ToolCard extends StatelessWidget {
  const ToolCard({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.onTap,
    this.isFavorite,
    this.onToggleFavorite,
    this.favoriteTooltip,
    this.openTooltip,
  });

  final IconData icon;
  final String title;
  final String description;
  final VoidCallback onTap;

  /// 非空时在头部右侧显示收藏按钮，与 netrix 一致。
  final bool? isFavorite;
  final VoidCallback? onToggleFavorite;
  final String? favoriteTooltip;
  final String? openTooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (LargeScreenScope.maybeOf(context) != null) {
      return _DesktopToolCard(
        icon: icon,
        title: title,
        description: description,
        onTap: onTap,
        isFavorite: isFavorite,
        onToggleFavorite: onToggleFavorite,
        favoriteTooltip: favoriteTooltip,
        openTooltip: openTooltip,
      );
    }
    return Semantics(
      button: true,
      label: title,
      child: Card(
        clipBehavior: Clip.antiAlias,
        margin: EdgeInsets.zero,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(ToolsTheme.cardPadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) => Row(
                    children: [
                      Icon(icon, color: theme.colorScheme.primary),
                      const Spacer(),
                      if (isFavorite != null && onToggleFavorite != null)
                        IconButton(
                          tooltip: favoriteTooltip,
                          onPressed: onToggleFavorite,
                          icon: Icon(
                            isFavorite! ? Icons.star : Icons.star_border,
                          ),
                        ),
                      // Narrow cards still open through the whole-card target.
                      if (constraints.maxWidth >=
                          24 + 2 * kMinInteractiveDimension)
                        IconButton(
                          tooltip: openTooltip,
                          onPressed: onTap,
                          icon: const Icon(Icons.arrow_forward_outlined),
                        ),
                    ],
                  ),
                ),
                const Spacer(),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: PageText.caption(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 桌面工具卡：tokens.card 纯色底 + 1px tokens.line 细边框 + tonal 图标容器，
/// 悬停柔和提亮（design.md：无渐变、无彩色投影，品牌色只用于小面积图标）。
class _DesktopToolCard extends StatelessWidget {
  const _DesktopToolCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.onTap,
    required this.isFavorite,
    required this.onToggleFavorite,
    required this.favoriteTooltip,
    required this.openTooltip,
  });

  final IconData icon;
  final String title;
  final String description;
  final VoidCallback onTap;
  final bool? isFavorite;
  final VoidCallback? onToggleFavorite;
  final String? favoriteTooltip;
  final String? openTooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = qfliTokens(context);
    return Semantics(
      button: true,
      label: title,
      child: Material(
        color: tokens.card,
        shape: RoundedRectangleBorder(
          borderRadius: QfliTokens.radiusAll,
          side: BorderSide(color: tokens.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: tokens.sunk,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) => Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: tokens.tonal,
                          borderRadius: QfliTokens.radiusAll,
                        ),
                        child: Icon(
                          icon,
                          size: 22,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      const Spacer(),
                      if (isFavorite != null && onToggleFavorite != null)
                        IconButton(
                          tooltip: favoriteTooltip,
                          onPressed: onToggleFavorite,
                          icon: Icon(
                            isFavorite! ? Icons.star : Icons.star_border,
                          ),
                        ),
                      if (constraints.maxWidth >=
                          24 + 2 * kMinInteractiveDimension)
                        IconButton(
                          tooltip: openTooltip,
                          onPressed: onTap,
                          icon: const Icon(Icons.arrow_forward_outlined),
                        ),
                    ],
                  ),
                ),
                const Spacer(),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: PageText.caption(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 紧密显示（compact）下的一行工具。
///
/// 布局与 netrix 的 `_ToolRow` 一致：左侧 40 宽的图标列、标题一行、
/// `英文名 · 分类` 副标题一行、收藏按钮和打开按钮。整行高 72，一组行连成
/// 一整块：[first] 和 [last] 决定哪几个角是圆的，行间的缝由调用方留。
class ToolRow extends StatelessWidget {
  const ToolRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.isFavorite,
    this.onToggleFavorite,
    this.favoriteTooltip,
    this.openTooltip,
    this.first = true,
    this.last = true,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  /// 非空时显示收藏按钮。
  final bool? isFavorite;
  final VoidCallback? onToggleFavorite;
  final String? favoriteTooltip;
  final String? openTooltip;

  /// 是不是这一组的第一行和最后一行。
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: ToolsTheme.rowHeight,
      child: Card(
        clipBehavior: Clip.antiAlias,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: PageListBlock.radius(first: first, last: last),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                SizedBox(
                  width: 40,
                  child: Icon(icon, color: theme.colorScheme.primary),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: PageText.caption(context),
                      ),
                    ],
                  ),
                ),
                if (isFavorite != null && onToggleFavorite != null)
                  IconButton(
                    tooltip: favoriteTooltip,
                    onPressed: onToggleFavorite,
                    icon: Icon(isFavorite! ? Icons.star : Icons.star_border),
                  ),
                IconButton(
                  tooltip: openTooltip,
                  onPressed: onTap,
                  icon: const Icon(Icons.arrow_forward_outlined),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 工具卡片右上角的收藏切换按钮。
///
/// netrix 的宽松显示把收藏放在卡片内部；本项目的 [ToolCard] 布局由旧测试
/// 固定，所以收藏按钮用叠加方式放在卡片右上角，不改卡片自身的几何。
class ToolFavoriteButton extends StatelessWidget {
  const ToolFavoriteButton({
    super.key,
    required this.isFavorite,
    required this.onPressed,
    this.addTooltip,
    this.removeTooltip,
  });

  final bool isFavorite;
  final VoidCallback onPressed;
  final String? addTooltip;
  final String? removeTooltip;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      visualDensity: VisualDensity.compact,
      tooltip: isFavorite ? removeTooltip : addTooltip,
      onPressed: onPressed,
      icon: Icon(isFavorite ? Icons.star : Icons.star_border),
    );
  }
}

/// A labelled result row with its own copy button.
///
/// Used by every tool page, so a value is always one tap from the clipboard.
class ResultRow extends StatelessWidget {
  const ResultRow({
    super.key,
    required this.label,
    required this.value,
    this.monospace = true,
    this.allowCopy = true,
  });

  final String label;
  final String value;
  final bool monospace;
  final bool allowCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 104,
            child: Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                fontFamily: monospace ? 'monospace' : null,
                fontSize: monospace ? 13 : null,
                height: 1.4,
              ),
            ),
          ),
          if (allowCopy)
            IconButton(
              tooltip: '复制$label',
              visualDensity: VisualDensity.compact,
              onPressed: () => Copy.copy(context, value),
              icon: const Icon(Icons.copy_all_outlined, size: 18),
            ),
        ],
      ),
    );
  }
}

/// Clipboard helper shared by the tool pages.
abstract final class Copy {
  static Future<void> copy(BuildContext context, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('已复制')));
  }
}

/// Scaffold shared by every offline tool detail page.
///
/// Keeps the app bar, the intro line and the responsive content column in one
/// place so each tool only supplies its own fields and results.
class ToolScaffold extends StatelessWidget {
  const ToolScaffold({
    super.key,
    required this.title,
    required this.description,
    required this.children,
  });

  final String title;
  final String description;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final horizontal = ToolsTheme.horizontalPadding(constraints.maxWidth);
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(horizontal, 16, horizontal, 40),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: ToolsTheme.contentMaxWidth,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      description,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 20),
                    ...children,
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Text field styled like the rest of the page.
class ToolField extends StatelessWidget {
  const ToolField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.maxLines = 1,
    this.onChanged,
    this.monospace = true,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final int maxLines;
  final ValueChanged<String>? onChanged;
  final bool monospace;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: TextField(
      controller: controller,
      maxLines: maxLines,
      onChanged: onChanged,
      style: monospace ? const TextStyle(fontFamily: 'monospace') : null,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
      ),
    ),
  );
}

/// Inline error line; renders nothing when there is no message.
class ToolError extends StatelessWidget {
  const ToolError(this.message, {super.key});

  final String? message;

  @override
  Widget build(BuildContext context) => message == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(
            message!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        );
}

/// A titled group of result rows inside an outlined surface.
class ToolResultCard extends StatelessWidget {
  const ToolResultCard({super.key, this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: QfliTokens.radiusAll,
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.7),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(title!, style: theme.textTheme.titleSmall),
            ),
          ],
          ...children,
        ],
      ),
    );
  }
}
