import 'package:flutter/material.dart';

import '../layout/app_form_factor.dart';
import '../theme/app_theme.dart';
import '../theme/qfli_tokens.dart';

/// Workbench presentation can evolve without changing the phone theme.
abstract final class WorkbenchTheme {
  static ThemeData from(ThemeData base, {required AppFormFactor formFactor}) {
    final desktop = formFactor == AppFormFactor.desktop;
    // Preserve a consumer's own palette when it supplies a plain ThemeData.
    final mint = base.extension<QfliTokens>() != null;
    final tokens = base.brightness == Brightness.light
        ? const QfliTokens.lightDesktop()
        : const QfliTokens.darkDesktop();
    final scheme = mint
        ? base.colorScheme.copyWith(
            surface: tokens.bgDesktop,
            surfaceContainerLow: tokens.card,
            surfaceContainer: tokens.sunk,
            onSurfaceVariant: tokens.mute,
          )
        : base.colorScheme;
    // 品牌字体收口：消费者传进来的纯 ThemeData 也统一换成 Google Sans
    // Flex + 中文系统回退。已带品牌字体的主题重复应用无副作用。
    final brandedTextTheme = BrandFonts.applyToTextTheme(base.textTheme);
    return base.copyWith(
      colorScheme: scheme,
      extensions: [
        ...base.extensions.values.where((e) => e is! QfliTokens),
        if (mint) tokens,
      ],
      // 桌面端文字按 design.md 电脑字体表收口：正文 13.5/20、说明 12.5/18、
      // 侧栏分组标题 12/550。在品牌字体之上叠字号，未列角色沿用 base。
      textTheme: desktop
          ? brandedTextTheme.copyWith(
              titleLarge: brandedTextTheme.titleLarge?.copyWith(
                fontSize: 23,
                height: 28 / 23,
                fontWeight: FontWeight.w700,
              ),
              titleSmall: brandedTextTheme.titleSmall?.copyWith(
                fontSize: 14,
                height: 20 / 14,
                fontWeight: FontWeight.w600,
              ),
              bodyLarge: brandedTextTheme.bodyLarge?.copyWith(
                fontSize: 13.5,
                height: 20 / 13.5,
              ),
              bodyMedium: brandedTextTheme.bodyMedium?.copyWith(
                fontSize: 13.5,
                height: 20 / 13.5,
              ),
              bodySmall: brandedTextTheme.bodySmall?.copyWith(
                fontSize: 12.5,
                height: 18 / 12.5,
              ),
              labelSmall: brandedTextTheme.labelSmall?.copyWith(
                fontSize: 12,
                height: 17 / 12,
                fontWeight: FontWeight.w500,
              ),
              labelLarge: brandedTextTheme.labelLarge?.copyWith(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            )
          : brandedTextTheme,
      cardTheme: base.cardTheme.copyWith(color: scheme.surfaceContainerLow),
      visualDensity: desktop ? VisualDensity.compact : VisualDensity.standard,
      materialTapTargetSize: desktop
          ? MaterialTapTargetSize.shrinkWrap
          : MaterialTapTargetSize.padded,
      scaffoldBackgroundColor: scheme.surface,
      appBarTheme: base.appBarTheme.copyWith(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
      ),
      navigationRailTheme: base.navigationRailTheme.copyWith(
        backgroundColor: scheme.surfaceContainerLow,
        indicatorColor: mint ? tokens.indicator : scheme.secondaryContainer,
        indicatorShape: QfliTokens.shape,
        minWidth: 80,
        minExtendedWidth: 80,
        labelType: NavigationRailLabelType.all,
        useIndicator: true,
        selectedIconTheme: IconThemeData(color: scheme.onSecondaryContainer),
        unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
        selectedLabelTextStyle: base.textTheme.labelMedium?.copyWith(
          color: scheme.onSurface,
        ),
        unselectedLabelTextStyle: base.textTheme.labelMedium?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      ),
      hoverColor: scheme.onSurface.withValues(alpha: 0.06),
      focusColor: scheme.onSurface.withValues(alpha: 0.10),
      highlightColor: scheme.onSurface.withValues(alpha: 0.10),
      menuButtonTheme: MenuButtonThemeData(
        style: ButtonStyle(
          // Preserve exact IDE row height instead of applying compact density
          // a second time to the explicitly sized menu items.
          visualDensity: VisualDensity.standard,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          minimumSize: WidgetStatePropertyAll(Size(64, desktop ? 34 : 48)),
          // Desktop menus stay compact (13px label, tight padding) so they
          // read like a desktop menu instead of a phone sheet; the phone
          // branch keeps the Material default label and padded target.
          textStyle: desktop
              ? WidgetStatePropertyAll(
                  base.textTheme.bodyMedium?.copyWith(fontSize: 13),
                )
              : null,
          padding: desktop
              ? const WidgetStatePropertyAll(
                  EdgeInsets.symmetric(horizontal: 10),
                )
              : null,
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.pressed) ||
                states.contains(WidgetState.focused)) {
              return scheme.onSurface.withValues(alpha: 0.10);
            }
            if (states.contains(WidgetState.hovered)) {
              return scheme.onSurface.withValues(alpha: 0.06);
            }
            return null;
          }),
          side: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.focused)
                ? BorderSide(color: scheme.primary)
                : BorderSide.none,
          ),
        ),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          // 桌面弹出菜单走弹出层表面：不透明 card + 1px line（Step 2）；
          // 半透明只配模糊，菜单不对背景采样就不透。
          backgroundColor: WidgetStatePropertyAll(tokens.card),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          padding: WidgetStatePropertyAll(
            // hover 底色与面板边缘至少留 8（工单·间距标准，仅桌面档调整）。
            desktop
                ? const EdgeInsets.symmetric(vertical: 8, horizontal: 8)
                : const EdgeInsets.symmetric(vertical: 8),
          ),
          shape: const WidgetStatePropertyAll(QfliTokens.shape),
          // 1px hairline so the desktop menu reads crisp against the surface.
          side: desktop
              ? WidgetStatePropertyAll(BorderSide(color: tokens.line))
              : null,
        ),
      ),
      popupMenuTheme: base.popupMenuTheme.copyWith(
        color: tokens.card,
        surfaceTintColor: Colors.transparent,
        // hover 底色与面板边缘至少留 8（工单·间距标准，仅桌面档调整）。
        menuPadding: desktop
            ? const EdgeInsets.symmetric(vertical: 8, horizontal: 8)
            : const EdgeInsets.symmetric(vertical: 8),
        shape: QfliTokens.shape,
      ),
      tooltipTheme: base.tooltipTheme.copyWith(
        waitDuration: const Duration(milliseconds: 500),
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: QfliTokens.radiusAll,
        ),
        textStyle: base.textTheme.bodySmall?.copyWith(
          color: scheme.onInverseSurface,
        ),
      ),
      snackBarTheme: base.snackBarTheme.copyWith(
        behavior: SnackBarBehavior.floating,
        width: 480,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: base.textTheme.bodyMedium?.copyWith(
          color: scheme.onInverseSurface,
        ),
        actionTextColor: scheme.inversePrimary,
        closeIconColor: scheme.onInverseSurface,
      ),
    );
  }
}

/// Outlines custom workbench controls without adding a second tab stop.
/// Native MD3 controls keep their own focus handling and state layers.
class WorkbenchFocusOutline extends StatefulWidget {
  const WorkbenchFocusOutline({super.key, required this.child});

  final Widget child;

  @override
  State<WorkbenchFocusOutline> createState() => _WorkbenchFocusOutlineState();
}

class _WorkbenchFocusOutlineState extends State<WorkbenchFocusOutline> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (value) => setState(() => _focused = value),
    child: Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        if (_focused)
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                key: const ValueKey('workbench-focus-outline'),
                decoration: BoxDecoration(
                  border: Border.all(
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
