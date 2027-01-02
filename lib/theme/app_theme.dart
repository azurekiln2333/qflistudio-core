import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'qfli_tokens.dart';

/// Brand typeface for Latin script and digits: the bundled Google Sans Flex
/// variable font (OFL 1.1, `assets/fonts/google_sans_flex/`). CJK is not in
/// that font, so it falls back to the system fonts in the design order
/// (design.md 字体表：苹方、HarmonyOS Sans、思源黑体、微软雅黑).
abstract final class BrandFonts {
  /// Package-qualified family name, resolvable from core and consumers.
  static const family = 'packages/qfli_studio_core/GoogleSansFlex';

  /// CJK fallback families in design order, resolved on the host system.
  static const fallback = <String>[
    'PingFang SC',
    'HarmonyOS Sans SC',
    'Microsoft YaHei',
    'Noto Sans CJK SC',
  ];

  /// Returns [base] with the brand family and CJK fallback applied.
  static TextStyle apply(TextStyle base) =>
      base.copyWith(fontFamily: family, fontFamilyFallback: fallback);

  /// Applies the brand family and CJK fallback to every style in [theme].
  ///
  /// Material's default type scale adds tracking to the small roles, which
  /// spreads CJK text and figures apart. The design sets none, so every role
  /// without its own tracking gets zero.
  static TextTheme applyToTextTheme(TextTheme theme) {
    TextStyle? style(TextStyle? value) => value == null
        ? null
        : apply(value).copyWith(letterSpacing: value.letterSpacing ?? 0);
    return TextTheme(
      displayLarge: style(theme.displayLarge),
      displayMedium: style(theme.displayMedium),
      displaySmall: style(theme.displaySmall),
      headlineLarge: style(theme.headlineLarge),
      headlineMedium: style(theme.headlineMedium),
      headlineSmall: style(theme.headlineSmall),
      titleLarge: style(theme.titleLarge),
      titleMedium: style(theme.titleMedium),
      titleSmall: style(theme.titleSmall),
      bodyLarge: style(theme.bodyLarge),
      bodyMedium: style(theme.bodyMedium),
      bodySmall: style(theme.bodySmall),
      labelLarge: style(theme.labelLarge),
      labelMedium: style(theme.labelMedium),
      labelSmall: style(theme.labelSmall),
    );
  }
}

abstract final class AppTheme {
  /// Retained for consumers of QfliApp.brandSeed.
  static const brandSeed = Color(0xFF2196F3);

  // Native launch-window colours. Kept in sync with Android / iOS / OHOS.
  static const lightSurface = Color(0xFFF8F9FF);
  static const darkSurface = Color(0xFF111418);

  static final light = _build(Brightness.light);
  static final dark = _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final tokens = brightness == Brightness.light
        ? const QfliTokens.light()
        : const QfliTokens.dark();

    final scheme = ColorScheme(
      brightness: brightness,
      // design.md maps primary to the brand fill, but nearly every reader of
      // this role in lib/ paints text or an icon with it, and mint on a white
      // card has a contrast of 2.1. The role therefore carries the readable
      // green (「在跑」的字色). Secondary and tertiary are the mint graphics.
      // None of the three is a fill: solid green takes tokens.brand with
      // tokens.onBrand (white) on it, here in the component themes and in
      // every widget.
      primary: tokens.runningText,
      onPrimary: brightness == Brightness.light ? tokens.card : tokens.bg,
      primaryContainer: tokens.tonal,
      onPrimaryContainer: tokens.onTonal,
      secondary: tokens.brandGraphic,
      onSecondary: brightness == Brightness.light ? tokens.onTonal : tokens.bg,
      secondaryContainer: tokens.tonal,
      onSecondaryContainer: tokens.onTonal,
      tertiary: tokens.running,
      onTertiary: brightness == Brightness.light ? tokens.onTonal : tokens.bg,
      tertiaryContainer: tokens.tonal,
      onTertiaryContainer: tokens.onTonal,
      error: tokens.errorText,
      onError: tokens.card,
      errorContainer: tokens.tonal,
      onErrorContainer: tokens.onTonal,
      surface: tokens.bg,
      onSurface: tokens.ink,
      onSurfaceVariant: tokens.mute,
      surfaceContainerLowest: tokens.bg,
      surfaceContainerLow: tokens.card,
      surfaceContainer: tokens.sunk,
      surfaceContainerHigh: tokens.container,
      surfaceContainerHighest: tokens.container,
      outline: tokens.outline,
      outlineVariant: tokens.line,
      shadow: Colors.black,
      scrim: Colors.black,
      inverseSurface: tokens.ink,
      onInverseSurface: tokens.bg,
      inversePrimary: tokens.tonal,
      surfaceTint: Colors.transparent,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      extensions: [tokens],
      textTheme: BrandFonts.applyToTextTheme(
        // 先拿一套完整的 Material 默认字号，再用产品字号表覆盖五个键：
        // 其余键也全部带上品牌字体，不让任何文字落回 Roboto。
        ThemeData(brightness: brightness).textTheme.merge(
          const TextTheme(
            titleLarge: TextStyle(
              fontSize: 22,
              height: 28 / 22,
              fontWeight: FontWeight.w600,
            ),
            titleMedium: TextStyle(
              fontSize: 16,
              height: 22 / 16,
              fontWeight: FontWeight.w600,
            ),
            bodyLarge: TextStyle(fontSize: 16, height: 1.5),
            bodyMedium: TextStyle(fontSize: 14, height: 20 / 14),
            labelLarge: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
        ),
      ),
      appBarTheme: AppBarThemeData(
        centerTitle: false,
        backgroundColor: scheme.surface,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: brightness == Brightness.dark
              ? Brightness.light
              : Brightness.dark,
          statusBarBrightness: brightness,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surfaceContainerLow,
        shape: QfliTokens.shape,
        clipBehavior: Clip.antiAlias,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: tokens.container,
        // The phone bottom bar keeps Material's own indicator shape: the one
        // exception to the shared corner (user decision, 2026-12-31).
        indicatorColor: tokens.indicator,
        height: 68,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => BrandFonts.apply(
            TextStyle(
              fontSize: 12,
              height: 16 / 12,
              letterSpacing: 0,
              fontWeight: FontWeight.w600,
              color: states.contains(WidgetState.selected)
                  ? tokens.ink
                  : tokens.mute,
            ),
          ),
        ),
      ),
      inputDecorationTheme: const InputDecorationThemeData(
        border: OutlineInputBorder(borderRadius: QfliTokens.radiusAll),
        contentPadding: EdgeInsets.all(16),
      ),
      listTileTheme: const ListTileThemeData(
        contentPadding: EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      ),
      dialogTheme: DialogThemeData(
        shape: QfliTokens.shape,
        // 弹出层统一表面（Step 2）：card 底色 + 柔和阴影。半透明只配
        // 模糊（命令浮层 QfliPopupGlass），不模糊的层保持不透明。
        backgroundColor: tokens.card,
        surfaceTintColor: Colors.transparent,
        shadowColor: const Color(0x18000000),
        // 按钮区与内容之间留 16+（24 上间距 + 12 底）。CI 的 Flutter
        // 3.41 SDK 里 DialogThemeData 还没有 contentPadding 字段：内容
        // 内边距走 AlertDialog 默认（两侧 24、顶部 20），已在 20–24 档。
        actionsPadding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        showDragHandle: true,
        shape: QfliTokens.shapeTop,
        backgroundColor: tokens.bg,
        modalBackgroundColor: tokens.bg,
        surfaceTintColor: Colors.transparent,
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: QfliTokens.shape,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: tokens.brand,
          foregroundColor: tokens.onBrand,
          shape: QfliTokens.shape,
          elevation: 0,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: tokens.brand,
          foregroundColor: tokens.onBrand,
          shape: QfliTokens.shape,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: tokens.runningText,
          shape: QfliTokens.shape,
          side: BorderSide(color: tokens.outline),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: tokens.runningText,
          shape: QfliTokens.shape,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(shape: QfliTokens.shape),
      ),
      chipTheme: ChipThemeData(
        shape: QfliTokens.shape,
        selectedColor: tokens.tonal,
        labelStyle: TextStyle(color: tokens.onTonal),
        side: BorderSide(color: tokens.outline),
      ),
      switchTheme: SwitchThemeData(
        // iOS / 现代桌面质感：选中翠绿轨 + 纯白圆球；未选中中性灰轨。
        thumbColor: WidgetStatePropertyAll(tokens.onBrand),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return tokens.brand;
          return brightness == Brightness.light
              ? const Color(0xFFD5DAE0)
              : const Color(0xFF333942);
        }),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled) ||
              states.contains(WidgetState.error)) {
            return null;
          }
          return states.contains(WidgetState.selected) ? tokens.brand : null;
        }),
        checkColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled) ||
              states.contains(WidgetState.error)) {
            return null;
          }
          return tokens.onBrand;
        }),
      ),
      sliderTheme: SliderThemeData(
        valueIndicatorColor: tokens.brand,
        valueIndicatorTextStyle: BrandFonts.apply(
          TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: tokens.onBrand,
          ),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: tokens.brandGraphic,
        linearTrackColor: tokens.track,
        circularTrackColor: tokens.track,
      ),
      dividerTheme: DividerThemeData(
        color: tokens.line,
        thickness: 1,
        space: 1,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: QfliTokens.radiusAll,
        ),
        textStyle: TextStyle(color: scheme.onInverseSurface, fontSize: 12),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: tokens.card,
        surfaceTintColor: Colors.transparent,
        shadowColor: const Color(0x18000000),
        shape: QfliTokens.shape,
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(tokens.card),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          shadowColor: const WidgetStatePropertyAll(Color(0x18000000)),
          shape: const WidgetStatePropertyAll(QfliTokens.shape),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: tokens.brand,
        foregroundColor: tokens.onBrand,
        shape: QfliTokens.shape,
        elevation: 2,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: const WidgetStatePropertyAll(QfliTokens.shape),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return tokens.tonal;
            return null;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return tokens.onTonal;
            return tokens.mute;
          }),
          side: WidgetStatePropertyAll(BorderSide(color: tokens.outline)),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        indicator: UnderlineTabIndicator(
          borderSide: BorderSide(color: tokens.brandGraphic, width: 2),
        ),
        labelColor: tokens.ink,
        unselectedLabelColor: tokens.mute,
        dividerColor: tokens.line,
      ),
    );
  }
}
