import 'package:flutter/material.dart';
import 'package:xterm/xterm.dart';

import '../terminal/shell/ansi.dart';
import 'qfli_tokens.dart';

/// Builds an xterm [TerminalTheme] from [qfliTokens] and [TerminalPalette]
/// for the active [ThemeData.brightness].
abstract final class QfliTerminalTheme {
  static TerminalTheme fromContext(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final tokens = qfliTokens(context);
    final palette = TerminalPalette.of(brightness);
    return TerminalTheme(
      cursor: brightness == Brightness.dark
          ? tokens.brandGraphic
          : tokens.brand,
      selection: tokens.brandGraphic.withValues(alpha: 0.30),
      foreground: palette.foreground,
      background: palette.background,
      black: palette.normal[0],
      red: palette.normal[1],
      green: palette.normal[2],
      yellow: palette.normal[3],
      blue: palette.normal[4],
      magenta: palette.normal[5],
      cyan: palette.normal[6],
      white: palette.normal[7],
      brightBlack: palette.bright[0],
      brightRed: palette.bright[1],
      brightGreen: palette.bright[2],
      brightYellow: palette.bright[3],
      brightBlue: palette.bright[4],
      brightMagenta: palette.bright[5],
      brightCyan: palette.bright[6],
      brightWhite: palette.bright[7],
      searchHitBackground: tokens.wait.withValues(alpha: 0.35),
      searchHitBackgroundCurrent: tokens.brandGraphic.withValues(alpha: 0.55),
      searchHitForeground: tokens.ink,
    );
  }
}
