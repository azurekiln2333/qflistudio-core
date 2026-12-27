import 'package:flutter/material.dart';

import 'qfli_tokens.dart';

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
      primary: tokens.brand,
      onPrimary: tokens.onBrand,
      primaryContainer: tokens.tonal,
      onPrimaryContainer: tokens.onTonal,
      secondary: tokens.brand,
      onSecondary: tokens.onBrand,
      secondaryContainer: tokens.tonal,
      onSecondaryContainer: tokens.onTonal,
      tertiary: tokens.running,
      onTertiary: tokens.onBrand,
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
      textTheme: const TextTheme(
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
      appBarTheme: AppBarThemeData(
        centerTitle: false,
        backgroundColor: scheme.surface,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surfaceContainerLow,
        shape: QfliTokens.shape,
        clipBehavior: Clip.antiAlias,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: tokens.container,
        indicatorShape: QfliTokens.shape,
        indicatorColor: tokens.indicator,
        labelTextStyle: WidgetStatePropertyAll(
          TextStyle(
            fontSize: 12,
            height: 16 / 12,
            fontWeight: FontWeight.w600,
            color: scheme.onSurfaceVariant,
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
        backgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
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
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return tokens.onBrand;
          return tokens.mute;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return tokens.brand;
          return tokens.track;
        }),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: tokens.brand,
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
        color: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        shape: QfliTokens.shape,
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainer),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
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
          borderSide: BorderSide(color: tokens.brand, width: 2),
        ),
        labelColor: tokens.ink,
        unselectedLabelColor: tokens.mute,
        dividerColor: tokens.line,
      ),
    );
  }
}
