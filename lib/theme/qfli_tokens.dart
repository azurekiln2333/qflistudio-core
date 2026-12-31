import 'package:flutter/material.dart';

/// A single avatar hue pair: background and text colour.
///
/// Project avatars pick one hue by project id; the same project uses the same
/// hue everywhere. Light mode uses a light background with dark text; dark
/// mode inverts to a dark background with light text. Contrast is 7+ in both
/// modes.
class QfliAvatarHue {
  const QfliAvatarHue({required this.bg, required this.ink});

  /// Avatar square background.
  final Color bg;

  /// Avatar text (project initial).
  final Color ink;

  QfliAvatarHue lerp(QfliAvatarHue other, double t) {
    return QfliAvatarHue(
      bg: Color.lerp(bg, other.bg, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
    );
  }
}

/// Design tokens for the QFLI workbench UI.
///
/// These are the values that MD3 `ColorScheme` does not have roles for. They
/// live in a `ThemeExtension` so they are reachable from `Theme.of(context)`.
///
/// The radius is the single source of truth for the whole app. Every rounded
/// rectangle in the UI uses [QfliTokens.radius] (8). The only exceptions are
/// things that are intrinsically circular (the five-segment ring, status dots,
/// radio buttons, spinners) and straight lines (progress bars, drag handles).
///
/// See `design.md` for the full rationale and the colour table.
class QfliTokens extends ThemeExtension<QfliTokens> {
  const QfliTokens._({
    required this.brand,
    required this.brandGraphic,
    required this.onBrand,
    required this.tonal,
    required this.onTonal,
    required this.indicator,
    required this.bg,
    required this.bgDesktop,
    required this.panel,
    required this.card,
    required this.sunk,
    required this.sunkDeep,
    required this.container,
    required this.ink,
    required this.mute,
    required this.line,
    required this.outline,
    required this.track,
    required this.running,
    required this.runningText,
    required this.wait,
    required this.waitText,
    required this.error,
    required this.errorText,
    required this.glassNavBg,
    required this.glassNavOpacity,
    required this.glassSheetOpacity,
    required this.glassSigma,
    required this.avatarHue25,
    required this.avatarHue55,
    required this.avatarHue85,
    required this.avatarHue150,
    required this.avatarHue200,
    required this.avatarHue235,
    required this.avatarHue290,
    required this.avatarHue340,
  });

  /// Light tokens.
  const QfliTokens.light()
    : brand = const Color(0xFF0F7E60),
      brandGraphic = const Color(0xFF1FCBA1),
      onBrand = const Color(0xFFFFFFFF),
      tonal = const Color(0xFFC9F5E8),
      onTonal = const Color(0xFF003F30),
      indicator = const Color(0xFFAEEEDB),
      bg = const Color(0xFFF0F4F2),
      bgDesktop = const Color(0xFFE3ECE9),
      panel = const Color(0xFFF4F8F6),
      card = const Color(0xFFFFFFFF),
      sunk = const Color(0xFFEEF3F2),
      sunkDeep = const Color(0xFFE2EAE7),
      container = const Color(0xFFE0E9E6),
      ink = const Color(0xFF0E1B2C),
      mute = const Color(0xFF4F5D69),
      line = const Color(0x140E1B2C),
      outline = const Color(0x330E1B2C),
      track = const Color(0x1F0E1B2C),
      running = const Color(0xFF0F7E60),
      runningText = const Color(0xFF00755A),
      wait = const Color(0xFFFFA928),
      waitText = const Color(0xFFA35200),
      error = const Color(0xFFFF5F66),
      errorText = const Color(0xFFC5303A),
      glassNavBg = const Color(0xFFF0F4F2),
      glassNavOpacity = 0.85,
      glassSheetOpacity = 0.90,
      glassSigma = 24,
      avatarHue25 = const QfliAvatarHue(
        bg: Color(0xFFFFE0DD),
        ink: Color(0xFF6E3330),
      ),
      avatarHue55 = const QfliAvatarHue(
        bg: Color(0xFFFFE4D2),
        ink: Color(0xFF6A3913),
      ),
      avatarHue85 = const QfliAvatarHue(
        bg: Color(0xFFF5E8CD),
        ink: Color(0xFF5D4300),
      ),
      avatarHue150 = const QfliAvatarHue(
        bg: Color(0xFFD8F1DC),
        ink: Color(0xFF1F542E),
      ),
      avatarHue200 = const QfliAvatarHue(
        bg: Color(0xFFCDF2F4),
        ink: Color(0xFF00555A),
      ),
      avatarHue235 = const QfliAvatarHue(
        bg: Color(0xFFD2EEFF),
        ink: Color(0xFF004E6F),
      ),
      avatarHue290 = const QfliAvatarHue(
        bg: Color(0xFFE8E6FF),
        ink: Color(0xFF483F72),
      ),
      avatarHue340 = const QfliAvatarHue(
        bg: Color(0xFFFCE0F2),
        ink: Color(0xFF653456),
      );

  /// Dark tokens.
  const QfliTokens.dark()
    : brand = const Color(0xFF128068),
      brandGraphic = const Color(0xFF1FCBA1),
      onBrand = const Color(0xFFFFFFFF),
      tonal = const Color(0xFF0F3F35),
      onTonal = const Color(0xFF9DF3DA),
      indicator = const Color(0xFF14594A),
      bg = const Color(0xFF0D131A),
      bgDesktop = const Color(0xFF0E1519),
      panel = const Color(0xFF141F24),
      card = const Color(0xFF18202A),
      sunk = const Color(0xFF1F2934),
      sunkDeep = const Color(0xFF28323E),
      container = const Color(0xFF222D38),
      ink = const Color(0xFFE9EFF4),
      mute = const Color(0xFFA0ADBA),
      line = const Color(0x14FFFFFF),
      outline = const Color(0x38FFFFFF),
      track = const Color(0x24FFFFFF),
      running = const Color(0xFF128068),
      runningText = const Color(0xFF4FDFBA),
      wait = const Color(0xFFFFA928),
      waitText = const Color(0xFFFFBD59),
      error = const Color(0xFFFF5F66),
      errorText = const Color(0xFFFF8A8E),
      glassNavBg = const Color(0xFF141C25),
      glassNavOpacity = 0.82,
      glassSheetOpacity = 0.90,
      glassSigma = 24,
      avatarHue25 = const QfliAvatarHue(
        bg: Color(0xFF462A28),
        ink: Color(0xFFFFC6C0),
      ),
      avatarHue55 = const QfliAvatarHue(
        bg: Color(0xFF442D1E),
        ink: Color(0xFFFDCCAC),
      ),
      avatarHue85 = const QfliAvatarHue(
        bg: Color(0xFF3D3119),
        ink: Color(0xFFEDD5A3),
      ),
      avatarHue150 = const QfliAvatarHue(
        bg: Color(0xFF233927),
        ink: Color(0xFFB7E5BF),
      ),
      avatarHue200 = const QfliAvatarHue(
        bg: Color(0xFF14393B),
        ink: Color(0xFFA0E6EA),
      ),
      avatarHue235 = const QfliAvatarHue(
        bg: Color(0xFF1C3645),
        ink: Color(0xFFABE0FF),
      ),
      avatarHue290 = const QfliAvatarHue(
        bg: Color(0xFF322F47),
        ink: Color(0xFFD6D0FF),
      ),
      avatarHue340 = const QfliAvatarHue(
        bg: Color(0xFF412A3A),
        ink: Color(0xFFF8C6E6),
      );

  /// Desktop tokens. The whole chrome (title bar, sidebar, side stack and
  /// the area around the main sheet) shares one opaque window colour
  /// (#F4F5F7), aligned with the qflistudio-next runner window; the main
  /// card is pure white with a hairline border, so hierarchy comes from the
  /// border and whitespace instead of shadows. Differs from phone only in
  /// bgDesktop / panel / sunk / container / mute.
  const QfliTokens.lightDesktop()
    : brand = const Color(0xFF0F7E60),
      brandGraphic = const Color(0xFF1FCBA1),
      onBrand = const Color(0xFFFFFFFF),
      tonal = const Color(0xFFC9F5E8),
      onTonal = const Color(0xFF003F30),
      indicator = const Color(0xFFAEEEDB),
      bg = const Color(0xFFF0F4F2),
      bgDesktop = const Color(0xFFF4F5F7),
      panel = const Color(0xFFF4F5F7),
      card = const Color(0xFFFFFFFF),
      sunk = const Color(0xFFEBEDF0),
      sunkDeep = const Color(0xFFDFE3E7),
      container = const Color(0xFFEBEDF0),
      ink = const Color(0xFF0E1B2C),
      mute = const Color(0xFF55636F),
      line = const Color(0x140E1B2C),
      outline = const Color(0x330E1B2C),
      track = const Color(0x1F0E1B2C),
      running = const Color(0xFF0F7E60),
      runningText = const Color(0xFF00755A),
      wait = const Color(0xFFFFA928),
      waitText = const Color(0xFFA35200),
      error = const Color(0xFFFF5F66),
      errorText = const Color(0xFFC5303A),
      glassNavBg = const Color(0xFFF0F4F2),
      glassNavOpacity = 0.85,
      glassSheetOpacity = 0.90,
      glassSigma = 24,
      avatarHue25 = const QfliAvatarHue(
        bg: Color(0xFFFFE0DD),
        ink: Color(0xFF6E3330),
      ),
      avatarHue55 = const QfliAvatarHue(
        bg: Color(0xFFFFE4D2),
        ink: Color(0xFF6A3913),
      ),
      avatarHue85 = const QfliAvatarHue(
        bg: Color(0xFFF5E8CD),
        ink: Color(0xFF5D4300),
      ),
      avatarHue150 = const QfliAvatarHue(
        bg: Color(0xFFD8F1DC),
        ink: Color(0xFF1F542E),
      ),
      avatarHue200 = const QfliAvatarHue(
        bg: Color(0xFFCDF2F4),
        ink: Color(0xFF00555A),
      ),
      avatarHue235 = const QfliAvatarHue(
        bg: Color(0xFFD2EEFF),
        ink: Color(0xFF004E6F),
      ),
      avatarHue290 = const QfliAvatarHue(
        bg: Color(0xFFE8E6FF),
        ink: Color(0xFF483F72),
      ),
      avatarHue340 = const QfliAvatarHue(
        bg: Color(0xFFFCE0F2),
        ink: Color(0xFF653456),
      );

  /// Desktop-dark tokens. One opaque window colour (#111317) for the whole
  /// chrome, aligned with the qflistudio-next runner window; the main card is
  /// pure black with a hairline border. Differs from phone in bgDesktop /
  /// panel / card / sunk / container.
  const QfliTokens.darkDesktop()
    : brand = const Color(0xFF128068),
      brandGraphic = const Color(0xFF1FCBA1),
      onBrand = const Color(0xFFFFFFFF),
      tonal = const Color(0xFF0F3F35),
      onTonal = const Color(0xFF9DF3DA),
      indicator = const Color(0xFF14594A),
      bg = const Color(0xFF0D131A),
      bgDesktop = const Color(0xFF111317),
      panel = const Color(0xFF111317),
      card = const Color(0xFF000000),
      sunk = const Color(0xFF1A1D22),
      sunkDeep = const Color(0xFF23272E),
      container = const Color(0xFF1A1D22),
      ink = const Color(0xFFE9EFF4),
      mute = const Color(0xFFA0ADBA),
      line = const Color(0x14FFFFFF),
      outline = const Color(0x38FFFFFF),
      track = const Color(0x24FFFFFF),
      running = const Color(0xFF128068),
      runningText = const Color(0xFF4FDFBA),
      wait = const Color(0xFFFFA928),
      waitText = const Color(0xFFFFBD59),
      error = const Color(0xFFFF5F66),
      errorText = const Color(0xFFFF8A8E),
      glassNavBg = const Color(0xFF141C25),
      glassNavOpacity = 0.82,
      glassSheetOpacity = 0.90,
      glassSigma = 24,
      avatarHue25 = const QfliAvatarHue(
        bg: Color(0xFF462A28),
        ink: Color(0xFFFFC6C0),
      ),
      avatarHue55 = const QfliAvatarHue(
        bg: Color(0xFF442D1E),
        ink: Color(0xFFFDCCAC),
      ),
      avatarHue85 = const QfliAvatarHue(
        bg: Color(0xFF3D3119),
        ink: Color(0xFFEDD5A3),
      ),
      avatarHue150 = const QfliAvatarHue(
        bg: Color(0xFF233927),
        ink: Color(0xFFB7E5BF),
      ),
      avatarHue200 = const QfliAvatarHue(
        bg: Color(0xFF14393B),
        ink: Color(0xFFA0E6EA),
      ),
      avatarHue235 = const QfliAvatarHue(
        bg: Color(0xFF1C3645),
        ink: Color(0xFFABE0FF),
      ),
      avatarHue290 = const QfliAvatarHue(
        bg: Color(0xFF322F47),
        ink: Color(0xFFD6D0FF),
      ),
      avatarHue340 = const QfliAvatarHue(
        bg: Color(0xFF412A3A),
        ink: Color(0xFFF8C6E6),
      );

  // -----------------------------------------------------------------------
  // Colours
  // -----------------------------------------------------------------------

  /// Brand colour: primary buttons, check marks, solid green fills.
  final Color brand;

  /// Mint graphic colour: progress rings, progress bars, hairlines.
  /// Never used behind text or icons.
  final Color brandGraphic;

  /// Text on brand colour (contrast 5.2 on light, 7.5 on dark).
  final Color onBrand;

  /// Tonal container: secondary buttons, selected filter chips.
  final Color tonal;

  /// Text on tonal container.
  final Color onTonal;

  /// Navigation-bar selected indicator.
  final Color indicator;

  /// Phone background.
  final Color bg;

  /// Desktop window background: one opaque colour shared by the title bar,
  /// sidebar, side stack and the area around the main sheet (t15: desktop
  /// frosted glass removed, aligned with the qflistudio-next runner window).
  final Color bgDesktop;

  /// Desktop right-hand panel and top input field.
  final Color panel;

  /// Cards, lists, desktop main panel (desktop: pure white / pure black with
  /// a hairline border, no heavy shadows).
  final Color card;

  /// Sunken surfaces: log backgrounds, cards inside the main panel, hover rows.
  final Color sunk;

  /// A step deeper than [sunk]: the selected-row background, kept neutral
  /// (no mint wash) so selection reads from the slightly deeper tone.
  final Color sunkDeep;

  /// Search fields, navigation bar in flat (non-glass) mode.
  final Color container;

  /// Body text.
  final Color ink;

  /// Secondary text (minimum contrast 5.2).
  final Color mute;

  /// Hairline separator.
  final Color line;

  /// Unselected filter-chip outline.
  final Color outline;

  /// Unreached ring segment, progress-track.
  final Color track;

  /// Running state graphic (ring segment, progress fill).
  final Color running;

  /// Running state text.
  final Color runningText;

  /// Waiting state graphic.
  final Color wait;

  /// Waiting state text.
  final Color waitText;

  /// Error state graphic.
  final Color error;

  /// Error state text.
  final Color errorText;

  // -----------------------------------------------------------------------
  // Avatar hues
  //
  // Project avatars pick one hue by project id; the same project uses the
  // same hue everywhere. Light mode uses a light background with dark text;
  // dark mode inverts to a dark background with light text. Contrast is 7+
  // in both modes.
  // -----------------------------------------------------------------------

  /// Avatar hue 25 (red): background and text.
  final QfliAvatarHue avatarHue25;

  /// Avatar hue 55 (orange): background and text.
  final QfliAvatarHue avatarHue55;

  /// Avatar hue 85 (yellow): background and text.
  final QfliAvatarHue avatarHue85;

  /// Avatar hue 150 (green): background and text.
  final QfliAvatarHue avatarHue150;

  /// Avatar hue 200 (cyan): background and text.
  final QfliAvatarHue avatarHue200;

  /// Avatar hue 235 (blue): background and text.
  final QfliAvatarHue avatarHue235;

  /// Avatar hue 290 (purple): background and text.
  final QfliAvatarHue avatarHue290;

  /// Avatar hue 340 (pink): background and text.
  final QfliAvatarHue avatarHue340;

  /// All avatar hues in order, for deterministic lookup by project id.
  List<QfliAvatarHue> get avatarHues => [
    avatarHue25,
    avatarHue55,
    avatarHue85,
    avatarHue150,
    avatarHue200,
    avatarHue235,
    avatarHue290,
    avatarHue340,
  ];

  /// Pick the avatar hue for a project id.
  ///
  /// The same project id always returns the same hue, so a project keeps its
  /// colour everywhere it appears.
  QfliAvatarHue avatarHueForProject(int projectId) {
    return avatarHues[projectId % avatarHues.length];
  }

  // -----------------------------------------------------------------------
  // Glass
  // -----------------------------------------------------------------------

  /// Background colour for glass navigation bars and scrolled top bars.
  final Color glassNavBg;

  /// Opacity of the glass navigation-bar background.
  final double glassNavOpacity;

  /// Opacity of the glass sheet / dialog background.
  final double glassSheetOpacity;

  /// Desktop frosted glass was removed in t15: the desktop chrome (title
  /// bar, root window background, sidebar, side stack) is always opaque
  /// `bgDesktop`, and `WindowBackdropSync` only sends `material: 'none'`.
  /// The glass tokens below still serve the mobile glass surfaces.

  /// Blur sigma for glass effects.
  final double glassSigma;

  // -----------------------------------------------------------------------
  // Radius
  // -----------------------------------------------------------------------

  /// The single corner radius for the whole app.
  ///
  /// Every rounded rectangle uses this value. Do not introduce a second
  /// radius value anywhere in `lib/`.
  static const double radius = 8;

  /// Convenience: a [BorderRadius] with all corners at [radius].
  static const BorderRadius radiusAll = BorderRadius.all(
    Radius.circular(radius),
  );

  /// Project icon square corner radius (design.md「五段环」):
  /// 8 when side >= 36, scaled proportionally as `side * 2 / 9` below 36 so
  /// small squares stay rounded squares rather than turning into circles.
  static double avatarRadius(double side) => side < 36 ? side * 2 / 9 : radius;

  /// Convenience [BorderRadius] for a project icon square of edge [side].
  static BorderRadius avatarBorderRadius(double side) {
    final avatarCorner = avatarRadius(side);
    return BorderRadius.all(Radius.circular(avatarCorner));
  }

  /// Convenience: a [BorderRadius] with only the top corners at [radius],
  /// used for bottom sheets.
  static const BorderRadius radiusTop = BorderRadius.vertical(
    top: Radius.circular(radius),
  );

  /// Convenience: a [RoundedRectangleBorder] with all corners at [radius].
  static const RoundedRectangleBorder shape = RoundedRectangleBorder(
    borderRadius: radiusAll,
  );

  /// Convenience: a [RoundedRectangleBorder] with only the top corners at
  /// [radius], used for bottom sheets.
  static const RoundedRectangleBorder shapeTop = RoundedRectangleBorder(
    borderRadius: radiusTop,
  );

  // -----------------------------------------------------------------------
  // ThemeExtension boilerplate
  // -----------------------------------------------------------------------

  @override
  QfliTokens copyWith({
    Color? brand,
    Color? brandGraphic,
    Color? onBrand,
    Color? tonal,
    Color? onTonal,
    Color? indicator,
    Color? bg,
    Color? bgDesktop,
    Color? panel,
    Color? card,
    Color? sunk,
    Color? sunkDeep,
    Color? container,
    Color? ink,
    Color? mute,
    Color? line,
    Color? outline,
    Color? track,
    Color? running,
    Color? runningText,
    Color? wait,
    Color? waitText,
    Color? error,
    Color? errorText,
    Color? glassNavBg,
    double? glassNavOpacity,
    double? glassSheetOpacity,
    double? glassSigma,
    QfliAvatarHue? avatarHue25,
    QfliAvatarHue? avatarHue55,
    QfliAvatarHue? avatarHue85,
    QfliAvatarHue? avatarHue150,
    QfliAvatarHue? avatarHue200,
    QfliAvatarHue? avatarHue235,
    QfliAvatarHue? avatarHue290,
    QfliAvatarHue? avatarHue340,
  }) {
    return QfliTokens._(
      brand: brand ?? this.brand,
      brandGraphic: brandGraphic ?? this.brandGraphic,
      onBrand: onBrand ?? this.onBrand,
      tonal: tonal ?? this.tonal,
      onTonal: onTonal ?? this.onTonal,
      indicator: indicator ?? this.indicator,
      bg: bg ?? this.bg,
      bgDesktop: bgDesktop ?? this.bgDesktop,
      panel: panel ?? this.panel,
      card: card ?? this.card,
      sunk: sunk ?? this.sunk,
      sunkDeep: sunkDeep ?? this.sunkDeep,
      container: container ?? this.container,
      ink: ink ?? this.ink,
      mute: mute ?? this.mute,
      line: line ?? this.line,
      outline: outline ?? this.outline,
      track: track ?? this.track,
      running: running ?? this.running,
      runningText: runningText ?? this.runningText,
      wait: wait ?? this.wait,
      waitText: waitText ?? this.waitText,
      error: error ?? this.error,
      errorText: errorText ?? this.errorText,
      glassNavBg: glassNavBg ?? this.glassNavBg,
      glassNavOpacity: glassNavOpacity ?? this.glassNavOpacity,
      glassSheetOpacity: glassSheetOpacity ?? this.glassSheetOpacity,
      glassSigma: glassSigma ?? this.glassSigma,
      avatarHue25: avatarHue25 ?? this.avatarHue25,
      avatarHue55: avatarHue55 ?? this.avatarHue55,
      avatarHue85: avatarHue85 ?? this.avatarHue85,
      avatarHue150: avatarHue150 ?? this.avatarHue150,
      avatarHue200: avatarHue200 ?? this.avatarHue200,
      avatarHue235: avatarHue235 ?? this.avatarHue235,
      avatarHue290: avatarHue290 ?? this.avatarHue290,
      avatarHue340: avatarHue340 ?? this.avatarHue340,
    );
  }

  @override
  QfliTokens lerp(ThemeExtension<QfliTokens>? other, double t) {
    if (other is! QfliTokens) return this;
    return QfliTokens._(
      brand: Color.lerp(brand, other.brand, t)!,
      brandGraphic: Color.lerp(brandGraphic, other.brandGraphic, t)!,
      onBrand: Color.lerp(onBrand, other.onBrand, t)!,
      tonal: Color.lerp(tonal, other.tonal, t)!,
      onTonal: Color.lerp(onTonal, other.onTonal, t)!,
      indicator: Color.lerp(indicator, other.indicator, t)!,
      bg: Color.lerp(bg, other.bg, t)!,
      bgDesktop: Color.lerp(bgDesktop, other.bgDesktop, t)!,
      panel: Color.lerp(panel, other.panel, t)!,
      card: Color.lerp(card, other.card, t)!,
      sunk: Color.lerp(sunk, other.sunk, t)!,
      sunkDeep: Color.lerp(sunkDeep, other.sunkDeep, t)!,
      container: Color.lerp(container, other.container, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      mute: Color.lerp(mute, other.mute, t)!,
      line: Color.lerp(line, other.line, t)!,
      outline: Color.lerp(outline, other.outline, t)!,
      track: Color.lerp(track, other.track, t)!,
      running: Color.lerp(running, other.running, t)!,
      runningText: Color.lerp(runningText, other.runningText, t)!,
      wait: Color.lerp(wait, other.wait, t)!,
      waitText: Color.lerp(waitText, other.waitText, t)!,
      error: Color.lerp(error, other.error, t)!,
      errorText: Color.lerp(errorText, other.errorText, t)!,
      glassNavBg: Color.lerp(glassNavBg, other.glassNavBg, t)!,
      glassNavOpacity: lerpDouble(glassNavOpacity, other.glassNavOpacity, t),
      glassSheetOpacity: lerpDouble(
        glassSheetOpacity,
        other.glassSheetOpacity,
        t,
      ),
      glassSigma: lerpDouble(glassSigma, other.glassSigma, t),
      avatarHue25: avatarHue25.lerp(other.avatarHue25, t),
      avatarHue55: avatarHue55.lerp(other.avatarHue55, t),
      avatarHue85: avatarHue85.lerp(other.avatarHue85, t),
      avatarHue150: avatarHue150.lerp(other.avatarHue150, t),
      avatarHue200: avatarHue200.lerp(other.avatarHue200, t),
      avatarHue235: avatarHue235.lerp(other.avatarHue235, t),
      avatarHue290: avatarHue290.lerp(other.avatarHue290, t),
      avatarHue340: avatarHue340.lerp(other.avatarHue340, t),
    );
  }

  static double lerpDouble(double a, double b, double t) => a + (b - a) * t;
}

/// Shorthand for `Theme.of(context).extension<QfliTokens>()`.
///
/// Embedded consumers may provide only a Material theme.
QfliTokens qfliTokens(BuildContext context) {
  final theme = Theme.of(context);
  return theme.extension<QfliTokens>() ??
      (theme.brightness == Brightness.dark
          ? const QfliTokens.dark()
          : const QfliTokens.light());
}
