import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'qfli_tokens.dart';

enum QfliGlassRole { bar, overlay }

/// Place non-overlapping bars under a common [BackdropGroup]. Disable them
/// while a modal is visible. An overlay always samples its own backdrop.
class QfliGlass extends StatelessWidget {
  const QfliGlass({
    super.key,
    required this.role,
    required this.enabled,
    required this.child,
    this.borderRadius = BorderRadius.zero,
    this.showTopBorder = true,
    this.opacity = 1,
  });

  final QfliGlassRole role;
  final bool enabled;
  final Widget child;
  final BorderRadiusGeometry borderRadius;
  final bool showTopBorder;

  /// Fades the background independently of the controls and blur radius.
  final double opacity;

  static const double topBorderWidth = 0.75;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final bar = role == QfliGlassRole.bar;
    final tint = bar ? tokens.glassNavBg : tokens.bg;
    final alpha = bar ? tokens.glassNavOpacity : tokens.glassSheetOpacity;
    final fallback = bar ? tokens.container : tokens.bg;
    final surface = DecoratedBox(
      decoration: BoxDecoration(
        color: enabled ? tint.withValues(alpha: alpha) : fallback,
        border: showTopBorder
            ? Border(top: BorderSide(color: tokens.line, width: topBorderWidth))
            : null,
      ),
    );
    Widget background = surface;
    if (enabled) {
      final blur = ui.ImageFilter.blur(
        sigmaX: tokens.glassSigma,
        sigmaY: tokens.glassSigma,
      );
      background = bar
          ? BackdropFilter.grouped(filter: blur, child: surface)
          : BackdropFilter(filter: blur, child: surface);
    }
    return ClipRRect(
      borderRadius: borderRadius,
      child: Stack(
        children: [
          Positioned.fill(
            child: Opacity(
              opacity: opacity.clamp(0.0, 1.0),
              child: background,
            ),
          ),
          child,
        ],
      ),
    );
  }
}
